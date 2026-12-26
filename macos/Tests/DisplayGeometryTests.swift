import AppKit
import Carbon.HIToolbox
import XCTest

final class DisplayGeometryTests: XCTestCase {
    private let imageSize = CGSize(width: 640, height: 480)

    /// 좌우 여백이 생기는 창에서도 화면 모서리가 게스트 좌표의 모서리와 일치해야 한다.
    func testGuestLocationExcludesLetterbox() {
        let rect = DisplayView.imageRect(imageSize: imageSize, in: CGSize(width: 1600, height: 960), maintainsAspectRatio: true)
        XCTAssertEqual(rect, CGRect(x: 160, y: 0, width: 1280, height: 960))
        XCTAssertEqual(DisplayView.guestLocation(of: CGPoint(x: 160, y: 0), imageSize: imageSize, imageRect: rect), .zero)
        XCTAssertEqual(DisplayView.guestLocation(of: CGPoint(x: 800, y: 480), imageSize: imageSize, imageRect: rect),
                       CGPoint(x: 320, y: 240))
        XCTAssertEqual(DisplayView.guestLocation(of: CGPoint(x: 1440, y: 960), imageSize: imageSize, imageRect: rect),
                       CGPoint(x: 640, y: 480))
    }

    /// 캡처 중인 커서는 창의 배율을 따르고, 1 픽셀 미만의 이동도 쌓이며, 화면 밖으로 나가지 않아야 한다.
    func testCapturedLocationStaysInsideImage() {
        let rect = CGRect(x: 160, y: 0, width: 1280, height: 960)
        func move(_ location: CGPoint, _ x: CGFloat, _ y: CGFloat) -> CGPoint {
            return DisplayView.capturedLocation(from: location, movedBy: CGPoint(x: x, y: y), imageSize: imageSize, imageRect: rect)
        }
        let start = CGPoint(x: 320, y: 240)
        XCTAssertEqual(move(start, 20, -10), CGPoint(x: 330, y: 235))
        XCTAssertEqual(move(move(start, 1, 0), 1, 0), CGPoint(x: 321, y: 240))
        XCTAssertEqual(move(start, 9999, 9999), CGPoint(x: 639, y: 479))
        XCTAssertEqual(move(start, -9999, -9999), .zero)
        XCTAssertEqual(DisplayView.capturedLocation(from: start, movedBy: .zero, imageSize: .zero, imageRect: .zero), start)
    }

    /// 이동량은 창의 배율을 따르고, 1 픽셀 미만은 양방향 모두 다음 이동에 더해져야 한다.
    func testMouseDeltaScalesAndKeepsRemainder() {
        let rect = CGRect(x: 0, y: 0, width: 1600, height: 1200)
        var remainder = CGPoint.zero
        var total = CGPoint.zero
        for _ in 0..<10 {
            let scaled = DisplayView.scaledMouseDelta(from: CGPoint(x: 1, y: -1), remainder: remainder,
                                                      imageSize: imageSize, imageRect: rect)
            XCTAssertEqual(scaled.delta.x, scaled.delta.x.rounded())
            XCTAssertLessThan(abs(scaled.remainder.x), 1)
            remainder = scaled.remainder
            total.x += scaled.delta.x
            total.y += scaled.delta.y
        }
        XCTAssertEqual(total.x + remainder.x, 4, accuracy: 0.0001)
        XCTAssertEqual(total.y + remainder.y, -4, accuracy: 0.0001)

        let unscaled = DisplayView.scaledMouseDelta(from: CGPoint(x: 3, y: -2), remainder: CGPoint(x: 0.5, y: 0),
                                                    imageSize: .zero, imageRect: .zero)
        XCTAssertEqual(unscaled.delta, CGPoint(x: 3, y: -2))
        XCTAssertEqual(unscaled.remainder, CGPoint(x: 0.5, y: 0))
    }

    func testImageFillsViewWithoutAspectRatio() {
        let rect = DisplayView.imageRect(imageSize: imageSize, in: CGSize(width: 1000, height: 500), maintainsAspectRatio: false)
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 1000, height: 500))
    }

    func testPhysicalKeysMapToTownsKeys() {
        XCTAssertEqual(KeyMap.townsKey(for: UInt16(kVK_ANSI_A)), Int(FSKEY_A))
        XCTAssertEqual(KeyMap.townsKey(for: UInt16(kVK_Escape)), Int(FSKEY_ESC))
        XCTAssertNil(KeyMap.townsKey(for: UInt16(kVK_Command)))
    }

    /// 저장한 배율은 일반 모드에서 프로필 배율이 그대로일 때만 쓰고, 다른 모드로 시작하면 버려야 한다.
    func testSavedScaleYieldsToProfileChanges() throws {
        let userDefaults = try XCTUnwrap(UserDefaults(suiteName: name))
        userDefaults.removePersistentDomain(forName: name)
        defer { userDefaults.removePersistentDomain(forName: name) }
        var settings = TownsDisplaySettings()
        settings.windowMode = .normal
        settings.scale = 1
        XCTAssertNil(EmulatorWindowController.savedScale(for: settings, in: userDefaults))

        EmulatorWindowController.saveScale(1.7, for: settings, in: userDefaults)
        XCTAssertEqual(EmulatorWindowController.savedScale(for: settings, in: userDefaults), 1.7)
        settings.scale = 2
        XCTAssertNil(EmulatorWindowController.savedScale(for: settings, in: userDefaults))

        settings.scale = 1
        settings.windowMode = .maximized
        XCTAssertNil(EmulatorWindowController.savedScale(for: settings, in: userDefaults))
        EmulatorWindowController.saveScale(1, for: settings, in: userDefaults)
        settings.windowMode = .normal
        XCTAssertNil(EmulatorWindowController.savedScale(for: settings, in: userDefaults))
    }
}
