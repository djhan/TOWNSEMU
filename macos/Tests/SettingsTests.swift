import AppKit
import SwiftUI
import XCTest

final class SettingsTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: directory)
    }

    /// 바꾼 값이 저장했다가 다시 읽어도 같아야 한다.
    private func assertPersists<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<TownsProfileDocument, Value>,
                                                  _ value: Value,
                                                  line: UInt = #line) throws {
        let profile = TownsProfileDocument()
        XCTAssertNotEqual(profile[keyPath: keyPath], value, "기본값과 다른 값으로 확인해야 한다", line: line)
        profile[keyPath: keyPath] = value
        XCTAssertEqual(profile[keyPath: keyPath], value, line: line)
        XCTAssertTrue(profile.isEdited, line: line)
        let url = directory.appending(path: "Test.Tsugaru")
        try profile.write(to: url)
        XCTAssertFalse(profile.isEdited, line: line)
        XCTAssertEqual(try TownsProfileDocument(contentsOf: url)[keyPath: keyPath], value, line: line)
    }

    func testEverySettingPersists() throws {
        for keyPath in [\TownsProfileDocument.romPath, \.cmosPath, \.cdPath, \.startupStatePath, \.keyMappingPath,
                        \.quickScreenshotFolder, \.quickStatePath] {
            try assertPersists(keyPath, "/내 폴더/file name.bin")
        }
        for keyPath in [\TownsProfileDocument.startsAutomatically, \.usesFPU, \.usesHighFidelityCPU, \.pretends386DX,
                        \.fitsImageToWindow, \.showsScanLines, \.protectsFloppy0, \.protectsFloppy1, \.usesFastSCSI,
                        \.usesDifferentialMouse, \.usesFlightStickMouse, \.usesThrottle, \.usesMaximumSoundBuffer, \.usesLANCard] {
            try assertPersists(keyPath, true)
        }
        for keyPath in [\TownsProfileDocument.catchesUpRealTime, \.maintainsAspectRatio, \.showsDamperWire] {
            try assertPersists(keyPath, false)
        }
        for keyPath in [\TownsProfileDocument.cpuFrequency, \.memoryMegabytes, \.scaling, \.cdSpeed, \.mouseIntegrationSpeed,
                        \.mouseMinimumX, \.mouseMinimumY, \.mouseMaximumX, \.mouseMaximumY, \.flightStickController,
                        \.flightStickCenterX, \.flightStickCenterY, \.flightStickScaleX, \.flightStickScaleY,
                        \.flightStickDeadZonePercent, \.fmVolume, \.pcmVolume, \.midiCardCount,
                        \.screenshotCropX, \.screenshotCropY, \.screenshotCropWidth, \.screenshotCropHeight] {
            try assertPersists(keyPath, 7)
        }
        try assertPersists(\.windowMode, TownsWindowMode.fullScreen.rawValue)
        try assertPersists(\.acceleratorCard, .FMT3632)
        try assertPersists(\.floppyPaths, ["/a b.d77", "/c.d77"])
        try assertPersists(\.hardDiskPaths, ["", "/a b.h0", "", "", "", "", "/c.h0"])
        try assertPersists(\.gamePortDevices, ["CYBERSTICK", "PHYS3CPSF"])
        try assertPersists(\.buttonHoldTimes, [1, 20, 300, 2000])
        try assertPersists(\.sharedFolders, ["/a b", "/c"])
        try assertPersists(\.serialForwardingAddress, "192.168.0.10:23")
        try assertPersists(\.mapExpressionX, "WORD:0x7082F4")
        try assertPersists(\.mapExpressionY, "WORD:0x7082F6")
    }

    /// 선택 목록의 모든 항목을 코어가 알아보고 저장할 수 있어야 한다.
    func testEveryOptionPersists() throws {
        let lists: [(ReferenceWritableKeyPath<TownsProfileDocument, String>, [SettingsOption])] = [
            (\.model, SettingsOption.models), (\.bootKey, SettingsOption.bootKeys), (\.keyboardMode, SettingsOption.keyboardModes),
            (\.application, SettingsOption.applications), (\.pauseKey, SettingsOption.hostKeys),
            (\.gamePortDevices[0], SettingsOption.gamePortDevices)
        ]
        for (keyPath, options) in lists {
            XCTAssertEqual(Set(options.map(\.id)).count, options.count)
            let defaultValue = TownsProfileDocument()[keyPath: keyPath]
            XCTAssertTrue(options.contains { $0.id == defaultValue }, defaultValue)
            for option in options where option.id != defaultValue {
                try assertPersists(keyPath, option.id)
            }
        }
        XCTAssertGreaterThan(SettingsOption.townsKeys.count, 80)
    }

    func testRowsPersistWithoutEmptyRows() throws {
        let url = directory.appending(path: "Rows.Tsugaru")
        let profile = TownsProfileDocument()
        XCTAssertEqual(profile.virtualKeys.count, 20)
        XCTAssertEqual(profile.hostShortcutRows.count, 8)
        profile.virtualKeys[3] = VirtualKey(key: "SPACE", controller: 2, button: 15)
        profile.hostShortcutRows[2] = HostShortcut(key: "F9", usesControl: true, usesShift: false, command: "QSS 1")
        profile.hostShortcutRows[5].key = "F10"
        profile.sharedFolderRows[1] = "/공유 폴더"
        try profile.write(to: url)
        XCTAssertFalse(profile.isEdited)

        let restored = try TownsProfileDocument(contentsOf: url)
        XCTAssertEqual(restored.virtualKeys[0], VirtualKey(key: "SPACE", controller: 2, button: 15))
        XCTAssertEqual(restored.hostShortcutRows[0], HostShortcut(key: "F9", usesControl: true, usesShift: false, command: "QSS 1"))
        XCTAssertEqual(restored.hostShortcutRows[1], HostShortcut())
        XCTAssertEqual(restored.sharedFolders, ["/공유 폴더"])
    }

    /// 읽지 못한 프로필이나 저장할 수 없는 값 때문에 기존 파일을 잃으면 안 된다.
    func testFailuresKeepExistingFile() throws {
        let url = directory.appending(path: "Test.Tsugaru")
        try Data("NEWKEYWORD 1\n".utf8).write(to: url)
        let model = SettingsModel()
        model.memoryMegabytes = 8
        XCTAssertThrowsError(try model.load(from: url))
        XCTAssertEqual(model.memoryMegabytes, 8)
        XCTAssertNil(model.document.fileURL)

        model.cdPath = "/a\"b.cue"
        XCTAssertThrowsError(try model.save(to: url))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "NEWKEYWORD 1\n")
        XCTAssertTrue(model.isEdited)
    }

    func testPathsBecomeRelativeToProfile() throws {
        let model = SettingsModel()
        try model.load(from: directory.appending(path: "New.Tsugaru"))
        XCTAssertFalse(model.isEdited)
        model.cdPath = directory.appending(path: "cd/game.cue").path
        model.romPath = "/elsewhere"
        model.makePathsRelativeToProfile()
        XCTAssertEqual(model.cdPath, "${profiledir}/cd/game.cue")
        XCTAssertEqual(model.romPath, "/elsewhere")
    }

    /// 창 제목에 선택한 묶음이, 부제목에 프로필 이름이 나와야 한다.
    func testWindowTitleFollowsPane() throws {
        _ = NSApplication.shared
        let controller = SettingsWindowController(model: SettingsModel(), shaders: ShaderManager(), synthesizer: SC55Synthesizer(), start: {})
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        RunLoop.main.run(until: .now + 0.2)
        XCTAssertEqual(window.title, "Machine")
        XCTAssertEqual(window.subtitle, "Untitled")
    }

    /// 모든 문자열이 번역되어 있고, 값이 들어갈 자리의 종류와 순서가 원문과 같아야 한다.
    func testEveryStringIsTranslated() throws {
        let url = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../Resources/Localizable.xcstrings")
        let catalog = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try XCTUnwrap(catalog["strings"] as? [String: [String: Any]])
        XCTAssertGreaterThan(strings.count, 200)
        func placeholders(_ text: String) -> [Substring] {
            return text.matches(of: /%(lld|@)/).map(\.output.0)
        }
        for (key, entry) in strings {
            let localizations = entry["localizations"] as? [String: [String: [String: String]]]
            for language in ["ko", "ja"] {
                let value = try XCTUnwrap(localizations?[language]?["stringUnit"]?["value"], "\(language): \(key)")
                XCTAssertFalse(value.isEmpty, "\(language): \(key)")
                XCTAssertEqual(placeholders(value), placeholders(key), "\(language): \(key)")
            }
        }
    }

    /// 모든 화면을 실제로 그려 본다. 환경 변수 `TSUGARU_SNAPSHOT_DIR` 을 지정하면 그림을 남긴다.
    func testEveryPaneRenders() throws {
        _ = NSApplication.shared
        let snapshotDirectory = ProcessInfo.processInfo.environment["TSUGARU_SNAPSHOT_DIR"].map { URL(filePath: $0) }
        for (index, pane) in SettingsPane.allCases.enumerated() {
            let view = NSHostingView(rootView: SettingsView(model: SettingsModel(), shaders: ShaderManager(), synthesizer: SC55Synthesizer(), pane: pane, start: {}))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 700),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = view
            window.layoutIfNeeded()
            RunLoop.main.run(until: .now + 0.05)
            let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: image)
            if let snapshotDirectory {
                try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    .write(to: snapshotDirectory.appending(path: "\(index)-\(pane).png"))
            }
            window.close()
        }
    }
}
