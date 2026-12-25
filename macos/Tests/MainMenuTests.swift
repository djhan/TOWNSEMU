import AppKit
import XCTest

/// 메뉴 항목을 실제로 실행해 가상 머신에 반영되는지 확인한다.
final class MainMenuTests: XCTestCase {
    private var directory: URL!
    private var application: AppDelegate!
    private var menu: NSMenu!
    private var timer: Timer?

    private var machine: TownsVirtualMachine { application.virtualMachine }

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        _ = NSApplication.shared
        application = AppDelegate()
        menu = application.makeMainMenu()
    }

    override func tearDownWithError() throws {
        if machine.isRunning {
            machine.powerOff()
            try waitUntil("stopped") { !machine.isRunning }
        }
        timer?.invalidate()
        try FileManager.default.removeItem(at: directory)
    }

    private func startMachine() throws {
        let romDirectory = try testROMDirectory()
        try machine.start(with: makeTestProfile(in: directory, romDirectory: romDirectory))
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { [machine] _ in
            machine.processInterval()
        }
        try waitUntil("running") { machine.machineState.cpuFrequency > 0 }
    }

    private struct Timeout: Error {
        let description: String
    }

    private func waitUntil(_ description: String, _ condition: () -> Bool) throws {
        let deadline = Date.now + 10
        while !condition() {
            guard .now < deadline else {
                throw Timeout(description: description)
            }
            RunLoop.main.run(until: .now + 0.005)
        }
    }

    private func item(_ path: String...) throws -> NSMenuItem {
        var current = menu!
        for title in path.dropLast() {
            current = try XCTUnwrap(current.item(withTitle: title)?.submenu, title)
        }
        return try XCTUnwrap(current.item(withTitle: path.last!), path.last!)
    }

    private func isEnabled(_ item: NSMenuItem) -> Bool {
        return (item as? ActionMenuItem)?.validateMenuItem(item) ?? true
    }

    private func isChecked(_ item: NSMenuItem) -> Bool {
        _ = isEnabled(item)
        return item.state == .on
    }

    private func choose(_ item: NSMenuItem) throws {
        XCTAssertTrue(isEnabled(item), item.title)
        let menu = try XCTUnwrap(item.menu)
        menu.performActionForItem(at: menu.index(of: item))
    }

    private func perform(_ operation: TownsFileOperation, _ url: URL) throws -> Error? {
        var result: Error??
        machine.perform(operation, at: url) { result = .some($0) }
        try waitUntil("operation \(operation.rawValue)") { result != nil }
        return result!
    }

    func testMachineItemsAreDisabledWhileStopped() throws {
        XCTAssertFalse(isEnabled(try item("System", "Pause")))
        XCTAssertFalse(isEnabled(try item("CD-ROM", "Select CD Image…")))
        XCTAssertTrue(isEnabled(try item("System", "Start Virtual Machine")))
    }

    func testRestartItemShortcut() throws {
        let restart = try item("System", "Power Off and Restart…")
        XCTAssertEqual(restart.keyEquivalent, "\u{8}")
        XCTAssertEqual(restart.keyEquivalentModifierMask, [.command, .option])
        XCTAssertFalse(isEnabled(restart))
        try startMachine()
        XCTAssertTrue(isEnabled(restart))
    }

    func testMouseCaptureItem() throws {
        let capture = try item("Devices", "Mouse Capture")
        XCTAssertEqual(capture.keyEquivalent, "m")
        XCTAssertEqual(capture.keyEquivalentModifierMask, [.command, .option])
        XCTAssertFalse(isEnabled(capture))
        try startMachine()
        XCTAssertFalse(isChecked(capture))
        try choose(capture)
        XCTAssertTrue(isChecked(capture))
        try choose(capture)
        XCTAssertFalse(isChecked(capture))
    }

    func testRadioItemsFollowMachineState() throws {
        try startMachine()
        for group in [try item("System", "CPU Frequency"), try item("System", "Keyboard Mode"),
                      try item("Devices", "Game Port 0"), try item("Devices", "Game Port 1"),
                      try item("Devices", "Auto Shot", "Game Port 1", "Button 7")] {
            let items = try XCTUnwrap(group.submenu).items.filter { !$0.isSeparatorItem }
            for item in items {
                try choose(item)
                try waitUntil("\(group.title) > \(item.title)") { isChecked(item) }
                XCTAssertEqual(items.filter(isChecked).map(\.title), [item.title])
            }
        }
    }

    func testPauseAndMemoryState() throws {
        try startMachine()
        let pause = try item("System", "Pause")
        let load = try item("System", "Load System State from Memory and Pause", "Slot 3")
        XCTAssertFalse(isEnabled(load))
        try choose(try item("System", "Save System State to Memory", "Slot 3"))
        try waitUntil("slot saved") { isEnabled(load) }
        try choose(load)
        try waitUntil("paused") { isChecked(pause) }
        try choose(pause)
        try waitUntil("resumed") { !isChecked(pause) }
    }

    /// 모든 재부팅 항목이 코어가 아는 부팅 키를 쓰고, FD 번호가 이름과 일치해야 한다.
    func testRebootItems() throws {
        try startMachine()
        let titles = try XCTUnwrap(item("System", "Reboot Virtual Machine From").submenu).items.map(\.title)
        XCTAssertEqual(Array(titles[1...4]), ["FD0", "FD1", "FD2", "FD3"])
        XCTAssertEqual(Set(titles).count, 15)
        for title in titles {
            try choose(try item("System", "Reboot Virtual Machine From", title))
        }
        RunLoop.main.run(until: .now + 0.3)
        XCTAssertTrue(machine.isRunning)
    }

    func testFloppyImages() throws {
        try startMachine()
        let protect = try item("FD1", "Write Protect")
        let eject = try item("FD1", "Eject")
        for kilobytes in [640, 720, 1232, 1440] {
            for pathExtension in ["d77", "D88", "rdd", "bin"] {
                let url = directory.appending(path: "\(kilobytes).\(pathExtension)")
                let image = try XCTUnwrap(TownsVirtualMachine.blankFloppyImage(withKilobytes: kilobytes, pathExtension: pathExtension))
                if pathExtension == "bin" {
                    XCTAssertEqual(image.count, kilobytes * 1024)
                }
                try image.write(to: url)
                XCTAssertNil(try perform(.insertFloppy1, url), url.lastPathComponent)
                try waitUntil("inserted") { isEnabled(eject) }
                try choose(protect)
                try waitUntil("protected") { isChecked(protect) }
                try choose(protect)
                try waitUntil("unprotected") { !isChecked(protect) }
                try choose(eject)
                try waitUntil("ejected") { !isEnabled(eject) }
            }
        }
    }

    func testFileOperations() throws {
        try startMachine()
        let missing = directory.appending(path: "없는 파일.iso")
        for operation in [TownsFileOperation.insertCD, .insertFloppy0, .loadState, .loadSamplingWAV, .loadEventLog] {
            XCTAssertNotNil(try perform(operation, missing), "\(operation.rawValue)")
        }
        let unwritable = URL(filePath: "/nonexistent/file")
        for operation in [TownsFileOperation.saveState, .saveScreenshot, .saveWAV, .saveVGM, .saveEventLog] {
            XCTAssertNotNil(try perform(operation, unwritable), "\(operation.rawValue)")
        }

        // 공백과 한글이 있는 경로도 그대로 전달되어야 한다.
        let stateURL = directory.appending(path: "저장 상태.TState")
        XCTAssertNil(try perform(.saveState, stateURL))
        XCTAssertNil(try perform(.loadStateAndPause, stateURL))
        try waitUntil("paused") { machine.machineState.isPaused }
        machine.sendCommand("RUN")

        let screenshotURL = directory.appending(path: "화면.png")
        XCTAssertNil(try perform(.saveScreenshot, screenshotURL))
        XCTAssertNotNil(NSImage(contentsOf: screenshotURL))

        try choose(try item("Sound", "Start WAV Capture"))
        RunLoop.main.run(until: .now + 0.5)
        let captureURL = directory.appending(path: "capture.wav")
        XCTAssertNil(try perform(.saveWAV, captureURL))
        XCTAssertGreaterThan(try Data(contentsOf: captureURL).count, 10_000)
        XCTAssertNil(try perform(.loadSamplingWAV, captureURL))
    }

    /// `.bin` 을 골라도 같은 이름의 `.cue` 로 열고, 오류 없이 트레이가 닫혀야 한다.
    func testCDBinaryOpensThroughCueSheet() throws {
        try startMachine()
        let binaryURL = directory.appending(path: "disc.bin")
        try Data(count: 2352 * 300).write(to: binaryURL)
        try "FILE \"disc.bin\" BINARY\n  TRACK 01 MODE1/2352\n    INDEX 01 00:00:00\n"
            .write(to: directory.appending(path: "disc.cue"), atomically: true, encoding: .utf8)
        machine.sendCommand("CDEJECT")
        XCTAssertNil(try perform(.insertCD, binaryURL))
        try waitUntil("inserted") { machine.machineState.cdInserted }
    }

    /// 저장하지 못한 플로피 이미지를 알리고, 저장할 수 있게 되면 스스로 저장해야 한다.
    func testUnsavedFloppyIsReportedUntilSaved() throws {
        try startMachine()
        let url = directory.appending(path: "disk.d77")
        let image = try XCTUnwrap(TownsVirtualMachine.blankFloppyImage(withKilobytes: 1232, pathExtension: "d77"))
        try image.write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: url.path)
        XCTAssertNil(try perform(.insertFloppy0, url))
        // D77 은 쓰기 방지 상태도 이미지에 저장한다.
        machine.sendCommand("FD0WP")
        try waitUntil("reported") { machine.unsavedFloppyURL?.lastPathComponent == "disk.d77" }
        machine.sendCommand("FD0EJECT")
        RunLoop.main.run(until: .now + 0.2)
        XCTAssertNotNil(machine.unsavedFloppyURL)

        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        try waitUntil("saved") { machine.unsavedFloppyURL == nil }
        XCTAssertNotEqual(try Data(contentsOf: url), image)
    }

    func testBlankHardDiskReplacesExistingFile() throws {
        let url = directory.appending(path: "disk.h0")
        try Data(repeating: 1, count: 3 << 20).write(to: url)
        try AppDelegate.writeBlankHardDisk(megabytes: 2, to: url)
        XCTAssertEqual(try Data(contentsOf: url), Data(count: 2 << 20))
    }

    func testCMOSURLFollowsProfile() throws {
        let profileURL = directory.appending(path: "Test.Tsugaru")
        try "CMOSFILE \"${profiledir}/My.DAT\"\n".write(to: profileURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(try TownsProfileDocument(contentsOf: profileURL).effectiveCMOSURL.path, directory.appending(path: "My.DAT").path)
    }

    /// 다시 시작하면 바뀐 ROM 폴더를 읽어야 한다. 코어의 `RESET` 은 처음 읽은 ROM 을 계속 쓴다.
    func testRestartLoadsChangedROMFolder() throws {
        let changedDirectory = directory.appending(path: "bios")
        try FileManager.default.copyItem(at: testROMDirectory(), to: changedDirectory)
        let dosROMURL = changedDirectory.appending(path: "FMT_DOS.ROM")
        let marker = Data("CHANGED DOS ROM!".utf8)
        var dosROM = try Data(contentsOf: dosROMURL)
        dosROM.replaceSubrange(dosROM.count - marker.count ..< dosROM.count, with: marker)
        try dosROM.write(to: dosROMURL)

        /// 게스트 메모리에 올라간 DOS ROM 의 마지막 16바이트.
        func loadedROMTail(_ name: String) throws -> Data {
            let url = directory.appending(path: name)
            machine.sendCommand("SAVEMEMDUMP \"\(url.path)\" PHYS:C207FFF0 10")
            try waitUntil(name) { (try? Data(contentsOf: url))?.count == marker.count }
            return try Data(contentsOf: url)
        }

        var stopCount = 0
        machine.didStopHandler = { [application] in
            stopCount += 1
            application?.virtualMachineDidStop()
        }
        application.settings.cmosPath = directory.appending(path: "CMOS.DAT").path
        application.settings.romPath = try testROMDirectory().path
        application.showSettings()
        application.startVirtualMachine()
        // 설정 창은 닫지 않고 가상 머신 창을 그 앞으로 가져온다.
        let orderedWindows = NSApp.orderedWindows
        let machineIndex = try XCTUnwrap(orderedWindows.firstIndex { $0 === application.windowController.window })
        let settingsIndex = try XCTUnwrap(orderedWindows.firstIndex { $0 === application.settingsWindowController.window })
        XCTAssertLessThan(machineIndex, settingsIndex)
        application.settings.romPath = changedDirectory.path
        machine.sendCommand("RESET")
        XCTAssertNotEqual(try loadedROMTail("before"), marker)

        application.restartVirtualMachine()
        try waitUntil("restarted") { stopCount == 1 }
        XCTAssertTrue(machine.isRunning)
        XCTAssertTrue(application.settings.isMachineRunning)
        XCTAssertEqual(try loadedROMTail("after"), marker)

        // 그냥 전원을 끄면 다시 시작하지 않는다.
        machine.powerOff()
        try waitUntil("stopped") { stopCount == 2 }
        XCTAssertFalse(machine.isRunning)
        XCTAssertFalse(application.settings.isMachineRunning)
    }
}
