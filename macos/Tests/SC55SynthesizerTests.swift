import XCTest

final class SC55SynthesizerTests: XCTestCase {
    private var directory: URL!
    private var userDefaults: UserDefaults!
    private var suiteName = ""

    override func setUpWithError() throws {
        suiteName = UUID().uuidString
        userDefaults = UserDefaults(suiteName: suiteName)
        directory = FileManager.default.temporaryDirectory.appending(path: suiteName)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        userDefaults.removePersistentDomain(forName: suiteName)
        try FileManager.default.removeItem(at: directory)
    }

    /// 실제 ROM 대신, 켜지자마자 잠드는 펌웨어를 만든다. 소리는 나지 않는다.
    private func writeSilentROMs() throws {
        for (name, sizes) in SC55Synthesizer.requiredROMs {
            var bytes = Data(count: sizes[0])
            bytes[2] = 1
            bytes[0x100] = 0x1a
            try bytes.write(to: directory.appending(path: name))
        }
    }

    func testReadingROMsChecksEveryFile() throws {
        XCTAssertThrowsError(try SC55Synthesizer.readROMs(in: directory)) {
            XCTAssertTrue($0.localizedDescription.contains("sc55_rom1.bin"))
        }
        try writeSilentROMs()
        XCTAssertEqual(try SC55Synthesizer.readROMs(in: directory).map(\.count), SC55Synthesizer.requiredROMs.map { $0.sizes[0] })

        let url = directory.appending(path: "sc55_waverom2.bin")
        for invalid in [Data(count: 0x100000), Data(repeating: 1, count: 0xfffff)] {
            try invalid.write(to: url)
            XCTAssertThrowsError(try SC55Synthesizer.readROMs(in: directory)) {
                XCTAssertTrue($0.localizedDescription.contains("sc55_waverom2.bin"))
            }
        }
    }

    func testSettingsPersistAndReportErrors() throws {
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        XCTAssertEqual(synthesizer.volume, 100)
        synthesizer.volume = 30
        synthesizer.romFolderPath = directory.path
        waitUntil { synthesizer.errorMessage != nil }

        try writeSilentROMs()
        let restored = SC55Synthesizer(userDefaults: userDefaults)
        XCTAssertEqual(restored.volume, 30)
        XCTAssertEqual(restored.romFolderPath, directory.path)
        synthesizer.romFolderPath = ""
        XCTAssertNil(synthesizer.errorMessage)
    }

    /// 올바른 폴더를 새로 골랐을 때만 알려야 한다.
    func testFolderChangeIsReportedOnlyForNewValidFolder() throws {
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        var changeCount = 0
        synthesizer.folderChangeHandler = { changeCount += 1 }
        synthesizer.romFolderPath = directory.path
        waitUntil { synthesizer.errorMessage != nil }
        XCTAssertEqual(changeCount, 0)

        try writeSilentROMs()
        synthesizer.romFolderPath = directory.path + "/"
        waitUntil { changeCount == 1 }
        XCTAssertNil(synthesizer.errorMessage)
        synthesizer.romFolderPath = ""

        userDefaults.set(directory.path, forKey: "SC55ROMFolder")
        let restored = SC55Synthesizer(userDefaults: userDefaults)
        restored.folderChangeHandler = { changeCount += 1 }
        RunLoop.main.run(until: .now + 0.5)
        XCTAssertEqual(changeCount, 1)
    }

    func testValidROMsAreReported() throws {
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        XCTAssertFalse(synthesizer.hasValidROMs)
        synthesizer.romFolderPath = directory.path
        waitUntil { synthesizer.errorMessage != nil }
        XCTAssertFalse(synthesizer.hasValidROMs)

        try writeSilentROMs()
        synthesizer.romFolderPath = directory.path + "/"
        waitUntil { synthesizer.hasValidROMs }
        let restored = SC55Synthesizer(userDefaults: userDefaults)
        waitUntil { restored.hasValidROMs }

        // 읽는 동안 폴더를 비우면 늦게 도착한 결과를 버린다.
        synthesizer.romFolderPath = directory.path
        synthesizer.romFolderPath = ""
        XCTAssertFalse(synthesizer.hasValidROMs)
        RunLoop.main.run(until: .now + 0.3)
        XCTAssertFalse(synthesizer.hasValidROMs)
    }

    /// 같은 폴더를 다시 고르면, 저장된 폴더를 읽은 뒤라도 ROM 이 올바를 때만 알려야 한다.
    func testConfirmingCurrentFolderReportsOnlyValidROMs() throws {
        var changeCount = 0
        func confirm(_ synthesizer: SC55Synthesizer) {
            synthesizer.folderChangeHandler = { changeCount += 1 }
            synthesizer.confirmCurrentFolder()
            RunLoop.main.run(until: .now + 0.3)
        }
        confirm(SC55Synthesizer(userDefaults: userDefaults))
        userDefaults.set(directory.path, forKey: "SC55ROMFolder")
        confirm(SC55Synthesizer(userDefaults: userDefaults))
        XCTAssertEqual(changeCount, 0)

        try writeSilentROMs()
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        waitUntil { synthesizer.hasValidROMs }
        XCTAssertEqual(changeCount, 0)
        confirm(synthesizer)
        XCTAssertEqual(changeCount, 1)
    }

    /// ROM 을 읽지 못한 채 시작하면 한 번만 알려야 한다.
    func testStartWithoutROMsReportsFailureOnce() {
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        var failureCount = 0
        synthesizer.failureHandler = { _ in failureCount += 1 }
        synthesizer.prepare()
        synthesizer.romFolderPath = directory.path
        synthesizer.prepare()
        synthesizer.prepare()
        synthesizer.send(Data([0x90, 60, 100]))
        waitUntil { failureCount > 0 }
        RunLoop.main.run(until: .now + 0.2)
        XCTAssertEqual(failureCount, 1)
    }

    /// 음원이 가끔 받지 못해도 모든 바이트가 순서대로 한 번씩 나와야 한다.
    func testMIDIQueueKeepsOrderAcrossRefusals() {
        var queue = MIDIByteQueue()
        var expected: [UInt8] = []
        var received: [UInt8] = []
        for step in 0..<5000 {
            let message = (0..<(step % 7 + 1)).map { UInt8(truncatingIfNeeded: step &* 31 &+ $0) }
            queue.append(Data(message))
            expected += message
            var budget = step % 5
            queue.consume(chunkSize: 3) { chunk in
                XCTAssertTrue((1...3).contains(chunk.count))
                guard budget > 0 else {
                    return false
                }
                budget -= 1
                received += chunk
                return true
            }
            XCTAssertEqual(queue.count, expected.count - received.count)
        }
        queue.consume(chunkSize: 1024) { received += $0; return true }
        XCTAssertEqual(queue.count, 0)
        XCTAssertEqual(received, expected)

        queue.append(Data([1, 2]))
        queue.removeAll()
        XCTAssertEqual(queue.count, 0)
    }

    /// 코어는 음원 하나를 전역 상태로 가지므로 다른 테스트와 나누지 않고 한 번에 확인한다.
    func testCoreRendersAndRejectsOverflow() throws {
        try writeSilentROMs()
        let roms = try SC55Synthesizer.readROMs(in: directory)
        XCTAssertFalse(SC55_Load(roms[0], 100, roms[1], roms[1].count, roms[2], roms[3], roms[4], roms[2].count))
        XCTAssertTrue(SC55_Load(roms[0], roms[0].count, roms[1], roms[1].count, roms[2], roms[3], roms[4], roms[2].count))
        var left = [Float](repeating: 0, count: 512)
        var right = left
        XCTAssertTrue(SC55_Render(&left, &right, left.count))
        XCTAssertTrue(left.allSatisfy { abs($0) <= 1 })
        let messages = [UInt8](repeating: 0xfe, count: 8191)
        XCTAssertTrue(SC55_Send(messages, messages.count))
        XCTAssertFalse(SC55_Send(messages, 1))
        SC55_Reset()
        XCTAssertTrue(SC55_Send(messages, 1))
    }

    /// 준비하거나 정리용 메시지를 받은 것만으로는 켜지지 않고, 연주할 메시지를 받아야 켜져야 한다.
    func testPlaybackStartsOnlyWithMusicalMessage() throws {
        try writeSilentROMs()
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        synthesizer.failureHandler = { XCTFail($0) }
        synthesizer.volume = 0
        synthesizer.romFolderPath = directory.path
        synthesizer.prepare()
        for message in [[0xb0, 0x40, 0], [0xb0, 0x7b, 0], [0xbf, 0x79, 0x40], [0xf8], [0xfe]] as [[UInt8]] {
            synthesizer.send(Data(message))
        }
        XCTAssertFalse(synthesizer.isPlaying)
        // 준비한 뒤 ROM 폴더를 바꿔도 켜지지 않아야 한다.
        synthesizer.romFolderPath = directory.path + "/"
        XCTAssertFalse(synthesizer.isPlaying)

        for message in [[0x90, 60, 100], [0xc0, 1], [0xb0, 7, 100], [0xb0, 64, 127], [0xf0, 0x41, 0xf7]] as [[UInt8]] {
            XCTAssertTrue(SC55Synthesizer.startsPlayback(Data(message)))
        }
        XCTAssertFalse(SC55Synthesizer.startsPlayback(Data()))
        synthesizer.send(Data([0xc0, 1]))
        XCTAssertTrue(synthesizer.isPlaying)
        synthesizer.stop()
        XCTAssertFalse(synthesizer.isPlaying)
    }

    /// 버퍼가 바닥났거나 계산이 늦었을 때만, 최대 1초에 한 번 보고해야 한다.
    func testUnderrunIsReportedOnlyWhenAudioStarves() {
        let monitor = SC55UnderrunMonitor()
        monitor.restart(generation: 1)
        monitor.bufferScheduled(renderTime: 0.002, duration: 0.008)
        monitor.bufferScheduled(renderTime: 0.002, duration: 0.008)
        monitor.bufferConsumed(generation: 1)
        XCTAssertNil(monitor.report(now: 10, duration: 0.008))

        monitor.bufferConsumed(generation: 1)
        monitor.bufferScheduled(renderTime: 0.0124, duration: 0.008)
        XCTAssertNil(monitor.report(now: 10.5, duration: 0.008))
        XCTAssertEqual(monitor.report(now: 11, duration: 0.008), "SC-55 underrun: late 1, gaps 1, max render 12.4ms / 8.0ms")
        XCTAssertNil(monitor.report(now: 12, duration: 0.008))

        // 다시 시작하기 전에 예약한 버퍼의 완료 알림은 세지 않는다.
        monitor.restart(generation: 2)
        monitor.bufferScheduled(renderTime: 0.002, duration: 0.008)
        monitor.bufferConsumed(generation: 1)
        XCTAssertNil(monitor.report(now: 13, duration: 0.008))
    }

    /// 연주를 멈출 때 한꺼번에 오는 완료 알림은 끊김이 아니다.
    func testStoppingIsNotReportedAsUnderrun() throws {
        try writeSilentROMs()
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        synthesizer.volume = 0
        synthesizer.romFolderPath = directory.path
        synthesizer.prepare()
        synthesizer.send(Data([0x90, 60, 100]))
        waitUntil { synthesizer.isPlaying }
        RunLoop.main.run(until: .now + 0.5)
        _ = synthesizer.underrunMonitor.report(now: 1e12, duration: 0.008)
        synthesizer.stop()
        RunLoop.main.run(until: .now + 0.3)
        XCTAssertNil(synthesizer.underrunMonitor.report(now: 2e12, duration: 0.008))
    }

    /// 실제 오디오 출력으로 연주, 일시정지, 폴더 변경, 정지를 해도 실패하지 않아야 한다.
    func testPlaybackLifecycle() throws {
        try writeSilentROMs()
        let synthesizer = SC55Synthesizer(userDefaults: userDefaults)
        synthesizer.failureHandler = { XCTFail($0) }
        synthesizer.volume = 0
        synthesizer.romFolderPath = directory.path
        synthesizer.prepare()
        synthesizer.send(Data([0x90, 60, 100]))
        synthesizer.isPaused = true
        synthesizer.isPaused = false
        synthesizer.romFolderPath = directory.path + "/"
        synthesizer.stop()
        synthesizer.send(Data([0x80, 60, 0]))
        RunLoop.main.run(until: .now + 1)
        synthesizer.stop()
        // 코어는 전역 상태를 쓰므로, 다음 테스트가 시작하기 전에 `worker` 의 작업이 끝나야 한다.
        XCTAssertFalse(synthesizer.isPlaying)
        RunLoop.main.run(until: .now + 0.2)
        XCTAssertNil(synthesizer.errorMessage)
    }

    private func waitUntil(_ condition: () -> Bool, line: UInt = #line) {
        let deadline = Date.now + 10
        while !condition(), Date.now < deadline {
            RunLoop.main.run(until: .now + 0.02)
        }
        XCTAssertTrue(condition(), line: line)
    }
}
