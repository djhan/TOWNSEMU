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

    func testImageFillsViewWithoutAspectRatio() {
        let rect = DisplayView.imageRect(imageSize: imageSize, in: CGSize(width: 1000, height: 500), maintainsAspectRatio: false)
        XCTAssertEqual(rect, CGRect(x: 0, y: 0, width: 1000, height: 500))
    }

    func testPhysicalKeysMapToTownsKeys() {
        XCTAssertEqual(KeyMap.townsKey(for: UInt16(kVK_ANSI_A)), Int(FSKEY_A))
        XCTAssertEqual(KeyMap.townsKey(for: UInt16(kVK_Escape)), Int(FSKEY_ESC))
        XCTAssertNil(KeyMap.townsKey(for: UInt16(kVK_Command)))
    }
}
