import AVFoundation
import Combine

/// 음원에 보낼 차례를 기다리는 MIDI 바이트.
///
/// 앞에서 꺼낼 때마다 나머지를 옮기지 않도록 읽은 위치만 기억하고, 절반 이상 읽었을 때 한 번에 정리한다.
struct MIDIByteQueue {
    private var bytes: [UInt8] = []
    private var readOffset = 0

    /// 아직 꺼내지 않은 바이트 수.
    var count: Int { bytes.count - readOffset }

    mutating func append(_ message: Data) {
        bytes += message
    }

    mutating func removeAll() {
        bytes.removeAll()
        readOffset = 0
    }

    /// 앞에서부터 순서대로 꺼낸다.
    ///
    /// - Parameters:
    ///   - chunkSize: 한 번에 넘길 최대 크기.
    ///   - send: 받지 못하면 `false` 를 돌려준다. 그 바이트는 큐에 남고, 꺼내기를 멈춘다.
    mutating func consume(chunkSize: Int, send: ([UInt8]) -> Bool) {
        while count > 0 {
            let chunk = Array(bytes[readOffset...].prefix(chunkSize))
            guard send(chunk) else {
                break
            }
            readOffset += chunk.count
        }
        if readOffset * 2 >= bytes.count {
            bytes.removeFirst(readOffset)
            readOffset = 0
        }
    }
}

/// SC-55 출력이 끊긴 횟수를 모은다. `worker` 와 오디오 완료 알림에서 함께 쓴다.
///
/// - `late`: 버퍼 하나를 만드는 시간이 그 버퍼의 재생 시간을 넘긴 횟수.
/// - `gaps`: 예약한 버퍼를 모두 재생해 소리가 비었던 횟수(실제 끊김).
final class SC55UnderrunMonitor {
    private let lock = NSLock()
    private var generation = 0
    private var scheduledCount = 0
    private var lateCount = 0
    private var gapCount = 0
    private var maximumRenderTime = 0.0
    private var lastReportTime = 0.0

    /// 재생을 새로 시작한다. 이전 `generation` 의 완료 알림은 세지 않는다.
    func restart(generation: Int) {
        lock.withLock {
            self.generation = generation
            scheduledCount = 0
        }
    }

    func bufferScheduled(renderTime: Double, duration: Double) {
        lock.withLock {
            scheduledCount += 1
            maximumRenderTime = max(maximumRenderTime, renderTime)
            if renderTime > duration {
                lateCount += 1
            }
        }
    }

    func bufferConsumed(generation: Int) {
        lock.withLock {
            guard generation == self.generation else {
                return
            }
            scheduledCount -= 1
            if scheduledCount == 0 {
                gapCount += 1
            }
        }
    }

    /// 지난 보고 뒤 끊긴 적이 있으면 콘솔에 남길 문장을 돌려준다. 최대 1초에 한 번만 보고한다.
    func report(now: Double, duration: Double) -> String? {
        return lock.withLock {
            guard now - lastReportTime >= 1 else {
                return nil
            }
            defer {
                lastReportTime = now
                lateCount = 0
                gapCount = 0
                maximumRenderTime = 0
            }
            guard lateCount > 0 || gapCount > 0 else {
                return nil
            }
            return String(format: "SC-55 underrun: late %d, gaps %d, max render %.1fms / %.1fms",
                          lateCount, gapCount, maximumRenderTime * 1000, duration * 1000)
        }
    }
}

/// 게스트의 MIDI 메시지를 Nuked SC-55 로 연주한다.
///
/// ROM 폴더와 음량은 프로필이 아니라 `UserDefaults` 에 저장하므로 모든 프로필에 함께 적용된다.
/// SC-55 코어는 전역 상태를 쓰므로 동시에 하나만 연주할 수 있고, 모든 코어 호출은 `worker` 에서만 한다.
final class SC55Synthesizer: ObservableObject {
    private static let folderDefaultsKey = "SC55ROMFolder"
    private static let volumeDefaultsKey = "SC55Volume"
    private static let framesPerBuffer = 512
    private static let sampleRate = 64000.0
    /// 미리 만들어 두는 버퍼 수. 64kHz 에서 48ms 분량이다.
    private static let bufferCount = 6
    /// 음원이 받지 못하고 밀린 메시지의 최대 크기.
    private static let maximumPendingBytes = 1 << 20

    /// 필요한 SC-55 mk1 ROM 의 이름과 허용 크기. `SC55_Load` 의 인자 순서와 같다.
    static let requiredROMs: [(name: String, sizes: [Int])] = [
        ("sc55_rom1.bin", [0x8000]),
        ("sc55_rom2.bin", [0x40000, 0x80000]),
        ("sc55_waverom1.bin", [0x100000]),
        ("sc55_waverom2.bin", [0x100000]),
        ("sc55_waverom3.bin", [0x100000])
    ]

    /// 비어 있으면 MIDI 를 연주하지 않는다.
    @Published var romFolderPath: String {
        didSet {
            if romFolderPath != oldValue {
                userDefaults.set(romFolderPath, forKey: Self.folderDefaultsKey)
                loadROMs(isNewFolder: true)
            }
        }
    }
    /// 0–100.
    @Published var volume: Int {
        didSet {
            userDefaults.set(volume, forKey: Self.volumeDefaultsKey)
            applyVolume()
        }
    }
    @Published private(set) var errorMessage: String?
    /// 지정한 폴더의 ROM 을 모두 올바르게 읽었는지 여부. 읽는 동안에는 `false` 이며, 메인 스레드에서만 바꾼다.
    @Published private(set) var hasValidROMs = false

    /// 연주를 시작하지 못했거나 연주하다 멈추면 메인 스레드에서 호출된다.
    var failureHandler: ((String) -> Void)?

    /// 사용자가 고른 폴더의 ROM 이 모두 올바르면 메인 스레드에서 호출된다. 저장된 폴더를 다시 읽을 때는 호출하지 않는다.
    var folderChangeHandler: (() -> Void)?

    /// 가상 머신이 일시정지하면 울리던 음도 함께 멈춘다.
    var isPaused = false {
        didSet {
            if isPaused != oldValue {
                setPaused(isPaused)
            }
        }
    }

    private let userDefaults: UserDefaults

    // MARK: worker 전용 상태

    private let worker = DispatchQueue(label: "djhan.tsugaru.sc55", qos: .userInteractive)
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var buffers: [AVAudioPCMBuffer] = []
    private var configurationObserver: NSObjectProtocol?
    private var roms: Result<[[UInt8]], Error>?
    private var pendingBytes = MIDIByteQueue()
    /// 펌웨어를 미리 실행해 두어 바로 연주할 수 있는지 여부.
    private var isPrepared = false
    /// 오디오 엔진을 켜고 음원을 계속 계산하고 있는지 여부.
    private var isRunning = false
    /// 실패한 뒤 메시지가 올 때마다 다시 시작하지 않게 한다.
    private var hasFailed = false
    private var isPlayerPaused = false
    private var gain: Float = 1
    /// 멈추기 전에 예약한 버퍼의 완료 알림을 구별하는 번호.
    private var generation = 0
    let underrunMonitor = SC55UnderrunMonitor()

    /// - Parameter userDefaults: ROM 폴더와 음량을 저장할 곳.
    init(userDefaults: UserDefaults = .standard) {
        self.userDefaults = userDefaults
        romFolderPath = userDefaults.string(forKey: Self.folderDefaultsKey) ?? ""
        volume = (userDefaults.object(forKey: Self.volumeDefaultsKey) as? Int).map { min(max($0, 0), 100) } ?? 100
        applyVolume()
        if !romFolderPath.isEmpty {
            loadROMs(isNewFolder: false)
        }
    }

    deinit {
        configurationObserver.map(NotificationCenter.default.removeObserver)
    }

    // MARK: - ROM

    /// 폴더에서 ROM 을 모두 읽는다.
    ///
    /// - Throws: 파일이 없거나 크기가 다르거나 내용이 비어 있으면 이유를 설명하는 오류.
    static func readROMs(in folder: URL) throws -> [[UInt8]] {
        return try requiredROMs.map { name, sizes in
            let url = folder.appending(path: name)
            // 이름만 같은 큰 파일을 통째로 읽지 않도록 크기부터 확인한다.
            guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else {
                throw makeError(String(localized: "“\(name)” is not in the SC-55 ROM folder."))
            }
            guard sizes.contains(size) else {
                throw makeError(String(localized: "“\(name)” is not an SC-55 mk1 ROM."))
            }
            let bytes = [UInt8](try Data(contentsOf: url))
            guard sizes.contains(bytes.count), bytes.contains(where: { $0 != 0 && $0 != 0xff }) else {
                throw makeError(String(localized: "“\(name)” is not an SC-55 mk1 ROM."))
            }
            return bytes
        }
    }

    private static func makeError(_ message: String) -> Error {
        return NSError(domain: "djhan.tsugaru.sc55", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }

    /// 폴더의 ROM 을 읽는다. 준비했거나 연주 중이면 새 ROM 으로 다시 준비하거나 시작한다.
    ///
    /// - Parameter isNewFolder: 저장된 폴더가 아니라 사용자가 새로 고른 폴더인지 여부.
    private func loadROMs(isNewFolder: Bool) {
        errorMessage = nil
        hasValidROMs = false
        worker.async { [self, path = romFolderPath] in
            let result = path.isEmpty ? nil : Result { try Self.readROMs(in: URL(filePath: (path as NSString).expandingTildeInPath)) }
            let wasPrepared = isPrepared
            let wasRunning = isRunning
            stopOnWorker()
            roms = result
            hasFailed = false
            var message: String?
            if case .failure(let error) = result {
                message = error.localizedDescription
            } else if wasRunning {
                startOnWorker()
            } else if wasPrepared {
                prepareOnWorker()
            }
            guard result != nil else {
                return
            }
            DispatchQueue.main.async { [self] in
                // 읽는 동안 다른 폴더를 골랐으면 버린다.
                guard path == romFolderPath else {
                    return
                }
                if let message {
                    errorMessage = message
                    return
                }
                // 다시 시작하다 실패했으면 `fail` 이 이미 알렸으므로 `errorMessage` 를 지우지 않는다.
                hasValidROMs = true
                if isNewFolder {
                    folderChangeHandler?()
                }
            }
        }
    }

    /// 사용자가 이미 지정된 폴더를 다시 골랐을 때 호출한다. ROM 이 올바르면 새로 고른 것처럼 `folderChangeHandler` 를 부른다.
    ///
    /// 연주가 끊기지 않도록 ROM 을 다시 읽지는 않는다.
    func confirmCurrentFolder() {
        worker.async { [self, path = romFolderPath] in
            guard case .success = roms else {
                return
            }
            DispatchQueue.main.async { [self] in
                // 확인하는 동안 다른 폴더를 골랐으면 그 폴더의 결과를 따른다.
                if path == romFolderPath {
                    folderChangeHandler?()
                }
            }
        }
    }

    // MARK: - 연주

    /// 음원이 켜져 CPU 를 쓰고 있는지 여부. `worker` 의 작업이 끝나기를 기다리므로 테스트에서만 쓴다.
    var isPlaying: Bool {
        return worker.sync { isRunning }
    }

    /// 첫 음이 늦지 않도록 펌웨어를 미리 실행해 둔다. ROM 폴더를 지정하지 않았으면 아무 일도 하지 않는다.
    ///
    /// MIDI 를 쓰지 않는 게임에서 CPU 를 쓰지 않도록, 음원은 `send(_:)` 가 연주할 메시지를 받을 때 켠다.
    func prepare() {
        worker.async { [self] in
            prepareOnWorker()
        }
    }

    /// 음원을 끄고 밀린 메시지를 버린다.
    func stop() {
        worker.async { [self] in
            stopOnWorker()
            hasFailed = false
        }
    }

    /// 완성된 MIDI 메시지를 연주한다. 어느 스레드에서나 호출할 수 있다.
    ///
    /// 꺼져 있으면 음원을 켠다. 상태 파일을 불러와 MIDI 카드가 생기면 `prepare()` 없이도 호출될 수 있다.
    func send(_ message: Data) {
        worker.async { [self] in
            if !isRunning, Self.startsPlayback(message), case .success = roms {
                startOnWorker()
            }
            guard isRunning else {
                return
            }
            guard pendingBytes.count + message.count <= Self.maximumPendingBytes else {
                fail(String(localized: "The SC-55 could not keep up with the MIDI messages."))
                return
            }
            pendingBytes.append(message)
        }
    }

    /// 꺼져 있는 음원을 켤 메시지인지 여부.
    ///
    /// 코어가 초기화할 때 보내는 정리용 메시지(CC 64 끄기, 121, 123)와 실시간 메시지는 꺼진 음원에 영향이 없으므로 제외한다.
    static func startsPlayback(_ message: Data) -> Bool {
        let bytes = [UInt8](message)
        guard let status = bytes.first, status < 0xf8 else {
            return false
        }
        guard status & 0xf0 == 0xb0, bytes.count == 3 else {
            return true
        }
        switch bytes[1] {
        case 64:
            return bytes[2] >= 64
        case 121, 123:
            return false
        default:
            return true
        }
    }

    private func setPaused(_ isPaused: Bool) {
        worker.async { [self] in
            isPlayerPaused = isPaused
            guard isRunning else {
                return
            }
            if isPaused {
                player.pause()
                return
            }
            do {
                try player.playAudio()
            } catch {
                Self.logRestartFailure(error)
            }
        }
    }

    private func applyVolume() {
        worker.async { [self, gain = Float(volume) / 100] in
            self.gain = gain
            player.volume = gain
        }
    }

    private func prepareOnWorker() {
        guard !isPrepared, !hasFailed, let roms else {
            return
        }
        do {
            let images = try roms.get()
            guard SC55_Load(images[0], images[0].count, images[1], images[1].count,
                            images[2], images[3], images[4], images[2].count) else {
                throw Self.makeError(Self.stoppedMessage)
            }
            try warmUp()
            isPrepared = true
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func startOnWorker() {
        prepareOnWorker()
        guard isPrepared, !isRunning else {
            return
        }
        do {
            try prepareEngine()
            isRunning = true
            try restartPlayback()
        } catch {
            fail(error.localizedDescription)
        }
    }

    private func stopOnWorker() {
        generation += 1
        // `player.stop()` 은 남은 버퍼의 완료 알림을 한꺼번에 보내므로 끊김으로 세지 않게 한다.
        underrunMonitor.restart(generation: generation)
        isPrepared = false
        isRunning = false
        pendingBytes.removeAll()
        if !buffers.isEmpty {
            player.stop()
            engine.stop()
        }
    }

    private static var stoppedMessage: String {
        return String(localized: "The SC-55 stopped working. Check the ROM files.")
    }

    private func fail(_ message: String) {
        stopOnWorker()
        hasFailed = true
        DispatchQueue.main.async { [self] in
            errorMessage = message
            failureHandler?(message)
        }
    }

    /// 펌웨어는 켜진 뒤 약 4초 동안 MIDI 를 무시하므로, 그만큼을 소리 없이 미리 실행한다.
    private func warmUp() throws {
        var left = [Float](repeating: 0, count: 1024)
        var right = left
        for _ in 0..<250 {
            guard SC55_Render(&left, &right, left.count) else {
                throw Self.makeError(Self.stoppedMessage)
            }
        }
    }

    /// 처음 연주할 때 한 번만 오디오 출력을 구성한다.
    private func prepareEngine() throws {
        guard buffers.isEmpty else {
            return
        }
        let format = AVAudioFormat(standardFormatWithSampleRate: Self.sampleRate, channels: 2)!
        engine.attach(player)
        try engine.connectNode(player, to: engine.mainMixerNode, format: format)
        player.volume = gain
        buffers = (0..<Self.bufferCount).map { _ in AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Self.framesPerBuffer))! }
        // 출력 장치가 바뀌면 엔진이 멈추므로 다시 시작한다.
        configurationObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                                                       object: engine, queue: nil) { [weak self] _ in
            self?.worker.async {
                guard let self, self.isRunning else {
                    return
                }
                do {
                    try self.restartPlayback()
                } catch {
                    Self.logRestartFailure(error)
                }
            }
        }
    }

    private func restartPlayback() throws {
        generation += 1
        underrunMonitor.restart(generation: generation)
        player.stop()
        if !engine.isRunning {
            try engine.start()
        }
        for buffer in buffers {
            schedule(buffer, generation: generation)
        }
        if isRunning, !isPlayerPaused {
            try player.playAudio()
        }
    }

    /// 출력 장치가 없을 때 실패한다. 장치가 생기면 구성 변경 알림을 받아 다시 시작한다.
    private static func logRestartFailure(_ error: Error) {
        NSLog("SC-55 audio restart failed: %@", error.localizedDescription)
    }

    /// 버퍼를 채워 예약하고, 재생이 끝나면 다시 채운다.
    private func schedule(_ buffer: AVAudioPCMBuffer, generation: Int) {
        guard isRunning, generation == self.generation, let channels = buffer.floatChannelData else {
            return
        }
        let duration = Double(Self.framesPerBuffer) / Self.sampleRate
        let startTime = ProcessInfo.processInfo.systemUptime
        // 음원의 수신 버퍼가 가득 차면 나머지는 다음 버퍼에서 보낸다.
        pendingBytes.consume(chunkSize: 1024) { SC55_Send($0, $0.count) }
        guard SC55_Render(channels[0], channels[1], Self.framesPerBuffer) else {
            fail(Self.stoppedMessage)
            return
        }
        buffer.frameLength = AVAudioFrameCount(Self.framesPerBuffer)
        let now = ProcessInfo.processInfo.systemUptime
        underrunMonitor.bufferScheduled(renderTime: now - startTime, duration: duration)
        if let report = underrunMonitor.report(now: now, duration: duration) {
            NSLog("%@", report)
        }
        player.scheduleBuffer(buffer, completionCallbackType: .dataConsumed) { [weak self, underrunMonitor] _ in
            underrunMonitor.bufferConsumed(generation: generation)
            self?.worker.async {
                self?.schedule(buffer, generation: generation)
            }
        }
    }
}
