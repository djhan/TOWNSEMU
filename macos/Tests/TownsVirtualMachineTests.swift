import XCTest

final class TownsVirtualMachineTests: XCTestCase {
    /// ROM 이 없으면 시작하지 않고 누락된 파일을 알려야 한다.
    func testStartWithoutROMReportsMissingFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let machine = TownsVirtualMachine()
        machine.defaultROMDirectoryURL = directory
        XCTAssertThrowsError(try machine.start(with: makeTestProfile(in: directory, romDirectory: directory))) { error in
            XCTAssertEqual((error as? TownsVirtualMachineError)?.code, .missingROM)
            XCTAssertTrue(error.localizedDescription.contains("FMT_SYS.ROM"))
        }
        XCTAssertFalse(machine.isRunning)
    }

    /// 코어가 이유를 남기지 않는 실패도 설명이 있는 오류로 알려야 한다.
    func testSetupFailureHasDescription() throws {
        let romDirectory = try testROMDirectory()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        for name in ["FMT_DIC.ROM", "FMT_DOS.ROM", "FMT_FNT.ROM", "FMT_SYS.ROM"] {
            try FileManager.default.copyItem(at: romDirectory.appending(path: name), to: directory.appending(path: name))
        }
        let profile = makeTestProfile(in: directory, romDirectory: directory)
        profile.model = "MARTY"
        let machine = TownsVirtualMachine()
        XCTAssertThrowsError(try machine.start(with: profile)) { error in
            XCTAssertEqual((error as? TownsVirtualMachineError)?.code, .setupFailed)
            XCTAssertFalse(error.localizedDescription.isEmpty)
        }
        XCTAssertFalse(machine.isRunning)
    }

    /// ROM 이 있으면 실제로 시작 · 종료하고 CMOS 가 저장되는지 확인한다.
    func testStartAndPowerOffSavesCMOS() throws {
        let romDirectory = try testROMDirectory()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let cmosURL = directory.appending(path: "CMOS.DAT")
        let profile = makeTestProfile(in: directory, romDirectory: romDirectory)

        let machine = TownsVirtualMachine()
        // 두 번째 시작은 종료 후 재시작이 되는지 확인한다.
        for _ in 0..<2 {
            let stopped = expectation(description: "stopped")
            machine.didStopHandler = { stopped.fulfill() }
            try machine.start(with: profile)
            XCTAssertTrue(machine.isRunning)
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
                machine.processInterval()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { machine.powerOff() }
            wait(for: [stopped], timeout: 15)
            timer.invalidate()
            XCTAssertFalse(machine.isRunning)
            let cmos = try Data(contentsOf: cmosURL)
            XCTAssertEqual(cmos.count, 8192)
            try FileManager.default.removeItem(at: cmosURL)
        }
    }

    /// 뷰가 받은 키 · 마우스 이벤트가 게스트까지 도달하는지 코어의 이벤트 기록으로 확인한다.
    func testViewInputReachesGuest() throws {
        let romDirectory = try testROMDirectory()
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let logURL = directory.appending(path: "input.evt")

        let machine = TownsVirtualMachine()
        let stopped = expectation(description: "stopped")
        machine.didStopHandler = { stopped.fulfill() }
        try machine.start(with: makeTestProfile(in: directory, romDirectory: romDirectory))
        let view = DisplayView(virtualMachine: machine, shaders: ShaderManager())
        view.frame = NSRect(x: 0, y: 0, width: 640, height: 480)
        let window = KeyWindow(contentRect: view.frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { view.setMouseCaptured(false) }
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60.0, repeats: true) { _ in
            machine.processInterval()
        }
        RunLoop.main.run(until: .now + 2)
        machine.sendCommand("ENA EVENTLOG")
        RunLoop.main.run(until: .now + 0.2)

        // 한글 입력 소스에서 A 키를 누른 것과 같은 이벤트.
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [], timestamp: 0,
                                                       windowNumber: 0, context: nil, characters: "ㅁ",
                                                       charactersIgnoringModifiers: "ㅁ", isARepeat: false, keyCode: 0))
            type == .keyDown ? view.keyDown(with: event) : view.keyUp(with: event)
        }
        func click(_ types: NSEvent.EventType...) throws {
            for type in types {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: 10, y: 10), modifierFlags: [],
                                                             timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
                                                             clickCount: 1, pressure: 1))
                type == .leftMouseDown ? view.mouseDown(with: event) : view.mouseUp(with: event)
            }
        }
        // 첫 클릭은 캡처만 시작하고 게스트에 전달하지 않는다.
        try click(.leftMouseDown, .leftMouseUp)
        XCTAssertTrue(view.isMouseCaptured)
        RunLoop.main.run(until: .now + 0.3)
        // 한 프레임 안에 끝나는 짧은 클릭.
        try click(.leftMouseDown, .leftMouseUp)
        RunLoop.main.run(until: .now + 0.3)
        // 버튼을 누른 채 캡처를 해제해도 버튼이 눌린 채로 남지 않아야 한다.
        try click(.leftMouseDown)
        RunLoop.main.run(until: .now + 0.3)
        view.releaseInput()
        XCTAssertFalse(view.isMouseCaptured)
        try click(.leftMouseUp)
        XCTAssertFalse(view.isMouseCaptured)
        RunLoop.main.run(until: .now + 1)
        machine.sendCommand("DIS EVENTLOG")
        machine.sendCommand("SAVEEVT \"\(logURL.path)\"")
        machine.powerOff()
        wait(for: [stopped], timeout: 15)
        timer.invalidate()

        let log = try String(contentsOf: logURL, encoding: .utf8)
        // JIS 배열 A 키(1E)의 누름과 놓음.
        XCTAssertTrue(log.contains("KEYCODE B0 1E"), log)
        XCTAssertTrue(log.contains("KEYCODE A0 1E"), log)
        XCTAssertEqual(log.components(separatedBy: "EVT LBUTTONDOWN").count - 1, 2, log)
        XCTAssertEqual(log.components(separatedBy: "EVT LBUTTONUP").count - 1, 2, log)
    }
}

/// 테스트 중에는 앱이 활성화되지 않으므로 항상 키 윈도우로 보이게 한다.
private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
}

/// 사용자의 CMOS 를 건드리지 않도록 임시 폴더를 쓰는 프로필.
func makeTestProfile(in directory: URL, romDirectory: URL) -> TownsProfileDocument {
    let profile = TownsProfileDocument()
    profile.cmosPath = directory.appending(path: "CMOS.DAT").path
    profile.romPath = romDirectory.path
    return profile
}

/// 테스트에 사용할 ROM 폴더. 환경 변수 `TSUGARU_TEST_ROM_DIR` 이 없으면 앱의 기본 폴더를 쓴다.
///
/// - Throws: ROM 이 없으면 테스트를 건너뛰도록 `XCTSkip` 을 던진다.
func testROMDirectory() throws -> URL {
    let directory = ProcessInfo.processInfo.environment["TSUGARU_TEST_ROM_DIR"].map { URL(filePath: $0) }
        ?? URL.documentsDirectory.appending(path: "Tsugaru_TOWNS/bios")
    guard FileManager.default.fileExists(atPath: directory.appending(path: "FMT_SYS.ROM").path) else {
        throw XCTSkip("No ROM files in \(directory.path)")
    }
    return directory
}
