import AppKit

/// 앱 수명주기와 가상 머신 시작/종료를 연결한다.
final class AppDelegate: NSObject, NSApplicationDelegate {
    let virtualMachine = TownsVirtualMachine()
    let settings = SettingsModel()
    let shaders = ShaderManager()
    let synthesizer = SC55Synthesizer()
    private var isTerminating = false
    private var isRestarting = false

    lazy var windowController = EmulatorWindowController(virtualMachine: virtualMachine, shaders: shaders,
                                                                 synthesizer: synthesizer)
    lazy var settingsWindowController = SettingsWindowController(model: settings, shaders: shaders,
                                                                 synthesizer: synthesizer) { [unowned self] in
        virtualMachine.isRunning ? confirmRestart() : startVirtualMachine()
    }

    /// 마지막으로 저장하거나 불러온 상태 파일.
    var lastStateURL: URL?

    static let defaultProfileURL = URL.documentsDirectory.appending(path: "Tsugaru_TOWNS/Tsugaru_Default.Tsugaru")

    /// 첫 번째 실행 인자로 받은 프로필, 없으면 기존 GUI 와 같은 기본 프로필.
    private static let initialProfileURL: URL = {
        if let path = CommandLine.arguments.dropFirst().first, !path.hasPrefix("-") {
            return URL(fileURLWithPath: path)
        }
        return defaultProfileURL
    }()

    // MARK: - NSApplicationDelegate

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = makeMainMenu()
        virtualMachine.didStopHandler = { [weak self] in
            self?.virtualMachineDidStop()
        }
        TownsSetMIDIOutputHandler { [synthesizer] message in
            synthesizer.send(message)
        }
        synthesizer.folderChangeHandler = { [settings] in
            // MIDI 카드가 없으면 게스트가 음원을 쓸 수 없다.
            if settings.midiCardCount == 0 {
                settings.midiCardCount = 1
            }
        }
        synthesizer.failureHandler = { message in
            let alert = NSAlert()
            alert.messageText = String(localized: "MIDI music cannot be played.")
            alert.informativeText = message
            alert.runModal()
        }
        windowController.showWindow(nil)
        NSApp.activate()
        if !openProfile(at: Self.initialProfileURL) {
            windowController.profileName = settings.profileName
        }
        if !virtualMachine.isRunning {
            showSettings()
            if TownsVirtualMachine.showsTipOnStartup {
                showTip()
            }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        return true
    }

    /// 실행 중이면 CMOS 와 디스크 이미지 저장이 끝날 때까지 앱 종료를 미룬다.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard isTerminating || confirmDiscardingChanges() else {
            return .terminateCancel
        }
        guard virtualMachine.isRunning else {
            return .terminateNow
        }
        guard isTerminating || confirmQuit() else {
            return .terminateCancel
        }
        // 확인하는 동안 게스트가 스스로 전원을 껐을 수 있다.
        guard virtualMachine.isRunning else {
            return .terminateNow
        }
        isTerminating = true
        virtualMachine.powerOff()
        return .terminateLater
    }

    // MARK: - 가상 머신

    /// 프로필을 바꾸고, 자동 시작이 설정된 프로필이면 바로 시작한다.
    ///
    /// - Returns: 프로필을 읽지 못하면 오류를 표시하고 `false` 를 돌려준다. 이때 현재 프로필은 그대로 남는다.
    @discardableResult
    func openProfile(at url: URL) -> Bool {
        do {
            try settings.load(from: url)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
        profileLocationDidChange()
        if settings.startsAutomatically {
            startVirtualMachine()
        }
        return true
    }

    /// 프로필을 새로 열거나 다른 위치에 저장한 뒤 창 제목과 최근 항목을 맞춘다.
    func profileLocationDidChange() {
        windowController.profileName = settings.profileName
        if let url = settings.document.fileURL, url != Self.defaultProfileURL {
            NSDocumentController.shared.noteNewRecentDocumentURL(url)
        }
    }

    /// 설정 창을 앞으로 가져온다.
    func showSettings() {
        settingsWindowController.showWindow(nil)
        settingsWindowController.window?.makeKeyAndOrderFront(nil)
    }

    /// 현재 설정으로 가상 머신을 시작한다. 저장하지 않은 변경도 적용된다.
    func startVirtualMachine() {
        settingsWindowController.commitEditing()
        do {
            try virtualMachine.start(with: settings.document)
        } catch {
            // 코어가 준비하면서 보낸 메시지 때문에 음원이 켜졌을 수 있다.
            if !virtualMachine.isRunning {
                synthesizer.stop()
            }
            presentStartError(error)
            return
        }
        if settings.midiCardCount > 0 {
            synthesizer.start()
        }
        settings.isMachineRunning = true
        settingsWindowController.close()
        windowController.virtualMachineDidStart()
        windowController.window?.makeKeyAndOrderFront(nil)
    }

    /// 전원을 끄고 현재 설정으로 다시 시작한다. 코어의 `RESET` 과 달리 ROM 과 프로필을 새로 읽는다.
    func restartVirtualMachine() {
        // 확인하는 동안 게스트가 스스로 전원을 껐을 수 있다.
        guard virtualMachine.isRunning else {
            startVirtualMachine()
            return
        }
        isRestarting = true
        virtualMachine.powerOff()
    }

    /// 가상 머신이 완전히 종료된 뒤 호출된다. 앱 종료나 재시작을 미뤄 두었으면 이어서 처리한다.
    func virtualMachineDidStop() {
        let restarts = isRestarting
        isRestarting = false
        settings.isMachineRunning = false
        synthesizer.stop()
        windowController.virtualMachineDidStop()
        if isTerminating {
            NSApp.reply(toApplicationShouldTerminate: true)
        } else if restarts {
            startVirtualMachine()
        }
    }

    /// 시작 오류를 표시한다. ROM 이 없으면 폴더를 선택해 다시 시도할 수 있다.
    private func presentStartError(_ error: Error) {
        let alert = NSAlert(error: error)
        guard (error as? TownsVirtualMachineError)?.code == .missingROM else {
            alert.runModal()
            return
        }
        alert.addButton(withTitle: String(localized: "Choose ROM Folder…"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else {
            return
        }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let directory = panel.url else {
            return
        }
        settings.romPath = directory.path
        startVirtualMachine()
    }
}
