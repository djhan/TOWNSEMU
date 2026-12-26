import AppKit
import UniformTypeIdentifiers

/// 파일 패널과 확인창이 필요한 메뉴 동작.
extension AppDelegate {
    static let floppyExtensions = ["d77", "d88", "rdd", "hdm", "img", "fdi", "bin", "xdf"]
    static let hardDiskExtensions = ["h0", "h1", "h2", "h3", "hd", "hdd", "hdi", "hdm", "bin"]
    static let cdExtensions = ["cue", "iso", "mds", "ccd", "bin", "img"]
    private static let maximumHardDiskMegabytes = 1024

    // MARK: - 패널

    /// 패널의 마지막 폴더는 `title` 별로 따로 기억된다.
    private func chooseFile(title: String, extensions: [String]) -> URL? {
        let panel = NSOpenPanel()
        panel.identifier = NSUserInterfaceItemIdentifier(title)
        panel.message = title
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 저장할 위치를 고른다.
    ///
    /// - Parameter accessoryView: 패널 아래에 표시할 추가 입력 항목.
    /// - Returns: 취소하면 `nil`.
    private func chooseDestination(title: String, name: String, extensions: [String], accessoryView: NSView? = nil) -> URL? {
        let panel = NSSavePanel()
        panel.identifier = NSUserInterfaceItemIdentifier(title)
        panel.message = title
        panel.nameFieldStringValue = name
        panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        panel.accessoryView = accessoryView
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// 실행 전에 확인을 받는다.
    ///
    /// - Parameters:
    ///   - cancel: 실행하지 않는 버튼의 제목.
    ///   - isDestructive: 되돌릴 수 없는 동작이면 `true`.
    /// - Returns: 사용자가 `action` 버튼을 누르면 `true`.
    private func confirm(_ message: String, information: String = "", action: String,
                         cancel: String = String(localized: "Cancel"), isDestructive: Bool = false) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = information
        alert.addButton(withTitle: action).hasDestructiveAction = isDestructive
        alert.addButton(withTitle: cancel)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// `body` 를 실행하고, 실패하면 경고창으로 알린다.
    private func reportingErrors(_ body: () throws -> Void) {
        do {
            try body()
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    /// VM 스레드에서 파일 작업을 실행하고, 실패하면 경고창으로 알린다.
    ///
    /// - Parameter url: 패널을 취소해 `nil` 이면 아무것도 하지 않는다.
    private func perform(_ operation: TownsFileOperation, at url: URL?, onSuccess: @escaping () -> Void = {}) {
        guard let url else {
            return
        }
        virtualMachine.perform(operation, at: url) { error in
            if let error {
                NSAlert(error: error).runModal()
            } else {
                onSuccess()
            }
        }
    }

    // MARK: - 프로필

    func chooseProfile() {
        if let url = chooseFile(title: String(localized: "Open Profile"), extensions: ["Tsugaru"]) {
            replaceProfile(with: url)
        }
    }

    /// 저장하지 않은 변경을 확인한 뒤 다른 프로필을 연다.
    func replaceProfile(with url: URL) {
        if confirmDiscardingChanges() {
            openProfile(at: url)
        }
    }

    /// 저장하지 않은 변경이 있으면 저장할지 묻는다.
    ///
    /// - Returns: 현재 프로필을 버려도 되면 `true`.
    func confirmDiscardingChanges() -> Bool {
        settingsWindowController.commitEditing()
        guard settings.isEdited else {
            return true
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Do you want to save the changes to the profile “\(settings.profileName)”?")
        alert.informativeText = String(localized: "Your changes will be lost if you don’t save them.")
        alert.addButton(withTitle: String(localized: "Save"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: String(localized: "Don’t Save")).hasDestructiveAction = true
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            return saveProfile()
        case .alertThirdButtonReturn:
            return true
        default:
            return false
        }
    }

    /// 현재 프로필 파일에 저장한다. 아직 파일이 없으면 위치를 묻는다.
    ///
    /// - Returns: 취소하거나 실패하면 `false`.
    @discardableResult
    func saveProfile() -> Bool {
        guard let url = settings.document.fileURL else {
            return saveProfileAs()
        }
        return saveProfile(to: url)
    }

    @discardableResult
    func saveProfileAs() -> Bool {
        guard let url = chooseDestination(title: String(localized: "Save Profile"),
                                          name: "\(settings.profileName).Tsugaru",
                                          extensions: ["Tsugaru"]) else {
            return false
        }
        return saveProfile(to: url)
    }

    /// 앱을 열 때 읽는 기본 프로필로 저장한다. 다른 내용을 덮어쓰게 되면 먼저 확인한다.
    func saveProfileAsDefault() {
        let url = Self.defaultProfileURL
        if settings.document.fileURL == url
            || !FileManager.default.fileExists(atPath: url.path)
            || confirm(String(localized: "Replace the default profile?"),
                       information: String(localized: "The current default profile will be overwritten with these settings."),
                       action: String(localized: "Replace"),
                       isDestructive: true) {
            saveProfile(to: url)
        }
    }

    @discardableResult
    private func saveProfile(to url: URL) -> Bool {
        settingsWindowController.commitEditing()
        do {
            try settings.save(to: url)
        } catch {
            NSAlert(error: error).runModal()
            return false
        }
        profileLocationDidChange()
        return true
    }

    // MARK: - 새 파일

    /// 포맷된 빈 플로피 이미지를 만든다. 형식은 고른 확장자를 따른다.
    func createFloppyImage(kilobytes: Int) {
        guard let url = chooseDestination(title: String(localized: "Create Floppy Disk Image"),
                                          name: "disk.d77",
                                          // FDI 는 헤더가 필요한 형식이라 만들 수 없다.
                                          extensions: Self.floppyExtensions.filter { $0 != "fdi" }),
              let image = TownsVirtualMachine.blankFloppyImage(withKilobytes: kilobytes, pathExtension: url.pathExtension) else {
            return
        }
        reportingErrors {
            try image.write(to: url, options: .atomic)
        }
    }

    /// 크기를 입력받아 포맷되지 않은 하드 디스크 이미지를 만든다.
    func createHardDiskImage() {
        let sizeField = NSTextField(string: "20")
        sizeField.setAccessibilityLabel(String(localized: "Size in MB"))
        sizeField.widthAnchor.constraint(equalToConstant: 60).isActive = true
        let accessoryView = NSStackView(views: [NSTextField(labelWithString: String(localized: "Size:")),
                                                sizeField,
                                                NSTextField(labelWithString: "MB (1–\(Self.maximumHardDiskMegabytes))")])
        accessoryView.edgeInsets = NSEdgeInsets(top: 8, left: 20, bottom: 8, right: 20)
        guard let url = chooseDestination(title: String(localized: "Create Hard Disk Image"),
                                          name: "harddisk.h0",
                                          extensions: Self.hardDiskExtensions,
                                          accessoryView: accessoryView) else {
            return
        }
        guard let megabytes = Int(sizeField.stringValue), (1...Self.maximumHardDiskMegabytes).contains(megabytes) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "The size must be between 1 and \(String(Self.maximumHardDiskMegabytes)) MB.")
            alert.runModal()
            return
        }
        reportingErrors {
            try Self.writeBlankHardDisk(megabytes: megabytes, to: url)
        }
    }

    /// 0 으로 채운 하드 디스크 이미지를 만든다. APFS 에서는 실제로 쓴 만큼만 공간을 차지한다.
    static func writeBlankHardDisk(megabytes: Int, to url: URL) throws {
        try Data().write(to: url)
        let file = try FileHandle(forWritingTo: url)
        try file.truncate(atOffset: UInt64(megabytes) * 1024 * 1024)
        try file.close()
    }

    func createKeyMappingFile() {
        guard let url = chooseDestination(title: String(localized: "Create Default Key Mapping File"),
                                          name: "Tsugaru_keymap.txt",
                                          extensions: ["txt"]) else {
            return
        }
        reportingErrors {
            try TownsVirtualMachine.defaultKeyMappingText.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// CMOS 파일을 휴지통으로 옮긴다. 다음 시작 때 초기 상태로 다시 만들어진다.
    func clearCMOS() {
        let url = settings.document.effectiveCMOSURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            let alert = NSAlert()
            alert.messageText = String(localized: "There is no CMOS file to clear.")
            alert.runModal()
            return
        }
        let information = String(localized: """
        CMOS stores the boot drive, drive letters and other system settings. Clearing it may fix a boot problem, \
        but you may have to configure those settings again.

        “\(url.path)” will be moved to the Trash.
        """)
        guard confirm(String(localized: "Clear CMOS RAM?"),
                      information: information,
                      action: String(localized: "Clear"),
                      isDestructive: true) else {
            return
        }
        reportingErrors {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }

    // MARK: - 가상 머신 상태

    func saveMachineState() {
        let url = chooseDestination(title: String(localized: "Save System State"), name: "state.TState", extensions: ["TState"])
        perform(.saveState, at: url) { [weak self] in self?.lastStateURL = url }
    }

    func loadMachineState(pauses: Bool) {
        let url = chooseFile(title: String(localized: "Load System State"), extensions: ["TState"])
        perform(pauses ? .loadStateAndPause : .loadState, at: url) { [weak self] in self?.lastStateURL = url }
    }

    func loadLastMachineState(pauses: Bool) {
        perform(pauses ? .loadStateAndPause : .loadState, at: lastStateURL)
    }

    func confirmPowerOff() {
        if confirm(String(localized: "Power off the virtual machine?"),
                   information: unsavedFloppyWarning ?? "",
                   action: String(localized: "Power Off"),
                   isDestructive: true) {
            virtualMachine.powerOff()
        }
    }

    /// 전원을 껐다 켜면 잃는 것을 알리고, 확인하면 다시 시작한다.
    func confirmRestart() {
        let information = String(localized: """
        The virtual machine will start again with the current settings and the disks selected in the menus. \
        Unsaved work in the virtual machine will be lost.
        """)
        if confirm(String(localized: "Power off and restart the virtual machine?"),
                   information: [information, unsavedFloppyWarning].compactMap { $0 }.joined(separator: "\n\n"),
                   action: String(localized: "Power Off and Restart"),
                   isDestructive: true) {
            restartVirtualMachine()
        }
    }

    /// 실행 중인 가상 머신을 끄고 앱을 종료할지 확인한다.
    func confirmQuit() -> Bool {
        return confirm(String(localized: "Quit Tsugaru?"),
                       information: [String(localized: "The running virtual machine will be powered off."), unsavedFloppyWarning]
                           .compactMap { $0 }.joined(separator: "\n\n"),
                       action: String(localized: "Quit"),
                       isDestructive: true)
    }

    /// 저장하지 못한 플로피 이미지가 있을 때 확인창에 덧붙일 경고.
    private var unsavedFloppyWarning: String? {
        return virtualMachine.unsavedFloppyURL.map {
            String(localized: "The changes to the floppy disk image “\($0.lastPathComponent)” could not be saved and will be lost.")
        }
    }

    func saveScreenshot() {
        perform(.saveScreenshot, at: chooseDestination(title: String(localized: "Save Screenshot"),
                                                       name: "screenshot.png",
                                                       extensions: ["png"]))
    }

    // MARK: - 디스크

    // 메뉴에서 바꾼 디스크는 설정에도 반영해, 설정 창에 표시되고 다시 시작해도 유지되게 한다.

    func insertCD() {
        insertCD(at: chooseFile(title: String(localized: "Select CD Image"), extensions: Self.cdExtensions))
    }

    /// CD 이미지를 넣는다.
    ///
    /// - Parameter url: `nil` 이면 아무것도 하지 않는다.
    func insertCD(at url: URL?) {
        perform(.insertCD, at: url) { [weak self] in
            if let self, let url {
                settings.cdPath = url.path
            }
        }
    }

    func ejectCD() {
        virtualMachine.sendCommand("CDEJECT")
        settings.cdPath = ""
    }

    func insertFloppy(drive: Int) {
        insertFloppy(at: chooseFile(title: String(localized: "Select Floppy Disk Image"), extensions: Self.floppyExtensions),
                     drive: drive)
    }

    /// 플로피 이미지를 넣는다. 쓰기 방지 설정은 새로 넣은 디스크의 상태를 따른다.
    ///
    /// - Parameters:
    ///   - url: `nil` 이면 아무것도 하지 않는다.
    ///   - drive: 드라이브 번호. 0 또는 1.
    func insertFloppy(at url: URL?, drive: Int) {
        perform(drive == 0 ? .insertFloppy0 : .insertFloppy1, at: url) { [weak self] in
            guard let self, let url else {
                return
            }
            settings.floppyPaths[drive] = url.path
            setProtectionSetting(virtualMachine.machineState.floppyWriteProtectedMask & UInt8(1 << drive) != 0, drive: drive)
        }
    }

    func ejectFloppy(drive: Int) {
        virtualMachine.sendCommand("FD\(drive)EJECT")
        settings.floppyPaths[drive] = ""
    }

    /// 넣은 플로피의 쓰기 방지를 바꾼다.
    func setFloppyProtected(_ isProtected: Bool, drive: Int) {
        virtualMachine.sendCommand("FD\(drive)\(isProtected ? "WP" : "UP")")
        setProtectionSetting(isProtected, drive: drive)
    }

    private func setProtectionSetting(_ isProtected: Bool, drive: Int) {
        if drive == 0 {
            settings.protectsFloppy0 = isProtected
        } else {
            settings.protectsFloppy1 = isProtected
        }
    }

    func selectHardDisk(device: Int) {
        if let url = chooseFile(title: String(localized: "Select Hard Disk Image"), extensions: Self.hardDiskExtensions) {
            setHardDiskPath(url.path, device: device)
        }
    }

    /// 하드 디스크 이미지를 설정에 반영한다. 실행 중에는 바꿔 끼울 수 없으므로 다시 시작할지 묻는다.
    ///
    /// - Parameters:
    ///   - path: 비어 있으면 연결을 끊는다.
    ///   - device: SCSI ID. 0–6.
    func setHardDiskPath(_ path: String, device: Int) {
        settings.hardDiskPaths[device] = path
        guard virtualMachine.isRunning else {
            return
        }
        let information = String(localized: """
        Hard disks cannot be changed while the virtual machine is running. If you restart now, unsaved work in the virtual \
        machine will be lost.
        """)
        if confirm(String(localized: "Restart the virtual machine to apply the hard disk change?"),
                   information: [information, unsavedFloppyWarning].compactMap { $0 }.joined(separator: "\n\n"),
                   action: String(localized: "Restart Now"),
                   cancel: String(localized: "Later"),
                   isDestructive: true) {
            restartVirtualMachine()
        }
    }

    // MARK: - 사운드

    func selectSamplingWAV() {
        perform(.loadSamplingWAV, at: chooseFile(title: String(localized: "Select WAV File for PCM Sampling"), extensions: ["wav"]))
    }

    func saveCapturedWAV() {
        perform(.saveWAV, at: chooseDestination(title: String(localized: "Save Captured WAV"), name: "capture.wav", extensions: ["wav"]))
    }

    func saveCapturedVGM() {
        perform(.saveVGM, at: chooseDestination(title: String(localized: "Save Captured VGM"), name: "capture.vgm", extensions: ["vgm"]))
    }

    // MARK: - 자동화

    func openEventLog() {
        perform(.loadEventLog, at: chooseFile(title: String(localized: "Open Recording"), extensions: ["evt"]))
    }

    func saveEventLog() {
        perform(.saveEventLog, at: chooseDestination(title: String(localized: "Save Recording"), name: "newevent.evt", extensions: ["evt"]))
    }

    // MARK: - 도움말

    /// 도움말 하나를 무작위로 표시하고, 시작할 때 표시할지 여부를 저장한다.
    func showTip() {
        guard let tip = TownsVirtualMachine.tips.randomElement() else {
            return
        }
        let alert = NSAlert()
        alert.messageText = String(localized: "Tip")
        // 원문은 고정 폭에 맞춰 줄을 나눠 두었으므로 문장으로 다시 잇는다.
        alert.informativeText = tip.split(separator: "\n").joined(separator: " ")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = String(localized: "Show a tip on startup")
        alert.suppressionButton?.state = TownsVirtualMachine.showsTipOnStartup ? .on : .off
        alert.runModal()
        let showsTipOnStartup = alert.suppressionButton?.state == .on
        if showsTipOnStartup != TownsVirtualMachine.showsTipOnStartup {
            TownsVirtualMachine.showsTipOnStartup = showsTipOnStartup
        }
    }
}
