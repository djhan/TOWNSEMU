import Foundation

/// 게임 포트에 연결할 수 있는 장치.
struct GamePortDevice {
    /// 코어의 `TownsStrToGamePortEmu` 가 인식하는 이름.
    let identifier: String
    let title: String

    /// 메뉴에서 구분선으로 나눌 묶음별 장치 목록.
    static let groups: [[GamePortDevice]] = [
        [
            GamePortDevice(identifier: "NONE", title: String(localized: "None")),
            GamePortDevice(identifier: "MOUSE", title: String(localized: "Mouse")),
            GamePortDevice(identifier: "KEY", title: String(localized: "Game Pad by Keyboard"))
        ],
        controllers { ("PHYS\($0)", String(localized: "Game Pad by Controller \($0)")) },
        controllers { ("ANA\($0)", String(localized: "Game Pad by Controller \($0) (Analog)")) },
        [GamePortDevice(identifier: "CYBERSTICK", title: String(localized: "CyberStick by Custom Assignments"))]
            + controllers { ("PHYS\($0)CYB", String(localized: "CyberStick by Controller \($0)")) },
        [
            GamePortDevice(identifier: "KEYMOUSE", title: String(localized: "Mouse by Arrow Keys")),
            GamePortDevice(identifier: "NUMPADMOUSE", title: String(localized: "Mouse by Numeric Keypad"))
        ]
            + controllers { ("PHYS\($0)MOUSE", String(localized: "Mouse by Controller \($0)")) }
            + controllers { ("ANA\($0)MOUSE", String(localized: "Mouse by Controller \($0) (Analog)")) },
        [GamePortDevice(identifier: "KEYCAPCOM", title: String(localized: "CAPCOM CPSF by Keyboard"))]
            + controllers { ("PHYS\($0)CPSF", String(localized: "CAPCOM CPSF by Controller \($0)")) },
        [GamePortDevice(identifier: "KEYPAD6", title: String(localized: "6-Button Pad by Keyboard"))]
            + controllers { ("PHYS\($0)PAD6", String(localized: "6-Button Pad by Controller \($0)")) },
        controllers { ("LIBBLE\($0)", String(localized: "Libble Rabble Pad by Controller \($0)")) }
    ]

    /// 물리 컨트롤러 0–3 에 해당하는 장치 목록을 만든다.
    ///
    /// - Parameter make: 컨트롤러 번호를 받아 `identifier` 와 `title` 을 돌려주는 클로저.
    private static func controllers(_ make: (Int) -> (String, String)) -> [GamePortDevice] {
        return (0..<4).map { index in
            let (identifier, title) = make(index)
            return GamePortDevice(identifier: identifier, title: title)
        }
    }
}
