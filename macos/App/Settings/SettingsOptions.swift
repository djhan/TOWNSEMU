import Foundation

/// 선택 목록의 한 항목. `id` 는 프로필에 저장되는 코어 이름이다.
struct SettingsOption: Identifiable {
    let id: String
    let title: String

    static let models = [
        SettingsOption(id: "UNKNOWN", title: String(localized: "Unspecified")),
        SettingsOption(id: "MODEL2", title: "FM TOWNS Model 1/2"),
        SettingsOption(id: "2F", title: "FM TOWNS 1F/2F"),
        SettingsOption(id: "20F", title: "FM TOWNS 10F/20F")
    ] + ["UX", "CX", "UG", "HG", "HR", "UR", "MA", "MX", "ME", "MF", "HC"].map {
        SettingsOption(id: $0, title: $0 == "MF" ? "FM TOWNS II MF/Fresh" : "FM TOWNS II \($0)")
    } + [SettingsOption(id: "MARTY", title: "FM TOWNS Marty")]

    static let bootKeys = [
        SettingsOption(id: "NONE", title: String(localized: "None")),
        SettingsOption(id: "CD", title: String(localized: "Internal CD"))
    ] + (0..<4).map { SettingsOption(id: "F\($0)", title: "FD\($0)") }
        + (0..<5).map { SettingsOption(id: "H\($0)", title: "SCSI ID \($0)") }
        + [
            SettingsOption(id: "ICM", title: String(localized: "IC Memory Card")),
            SettingsOption(id: "DEBUG", title: String(localized: "Debug Mode")),
            SettingsOption(id: "PADA", title: String(localized: "Internal CD (by Pad A)")),
            SettingsOption(id: "PADB", title: String(localized: "FD0 (by Pad B)")),
            SettingsOption(id: "FAST", title: String(localized: "Fast Mode")),
            SettingsOption(id: "SLOW", title: String(localized: "Slow Mode"))
        ]

    static let keyboardModes = [
        SettingsOption(id: "DEFAULT", title: String(localized: "Default")),
        SettingsOption(id: "DIRECT", title: String(localized: "Direct (for Gaming)")),
        SettingsOption(id: "TRANS1", title: String(localized: "Translation 1 (for Typing on an English Keyboard, ESC→ESC+BREAK)")),
        SettingsOption(id: "TRANS2", title: String(localized: "Translation 2 (for Typing on an English Keyboard, ESC→ESC)")),
        SettingsOption(id: "TRANS3", title: String(localized: "Translation 3 (for Typing on an English Keyboard, ESC→BREAK)"))
    ]

    static let gamePortDevices = GamePortDevice.groups.joined().map { SettingsOption(id: $0.identifier, title: $0.title) }

    static let townsKeys = [SettingsOption(id: "", title: String(localized: "None"))]
        + TownsProfileDocument.townsKeyNames.map { SettingsOption(id: $0, title: $0) }

    /// 코어의 `FsStringToKeyCode` 가 인식하는 이름 중 Mac 키보드에서 입력할 수 있는 키.
    static let hostKeys = (
        ["SPACE"] + "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init) + ["ESC"] + (1...12).map { "F\($0)" }
            + ["PRINTSCRN", "CAPSLOCK", "SCROLLLOCK", "PAUSEBREAK", "BS", "TAB", "ENTER", "SHIFT", "CTRL", "ALT", "INS", "DEL",
               "HOME", "END", "PAGEUP", "PAGEDOWN", "UP", "DOWN", "LEFT", "RIGHT", "NUMLOCK", "TILDA", "MINUS", "PLUS",
               "LBRACKET", "RBRACKET", "BACKSLASH", "SEMICOLON", "SINGLEQUOTE", "COMMA", "DOT", "SLASH"]
    ).map { SettingsOption(id: $0, title: $0) }

    static let shortcutKeys = [SettingsOption(id: "", title: String(localized: "None"))] + hostKeys

    static let shortcutCommands = [
        SettingsOption(id: "", title: String(localized: "None")),
        SettingsOption(id: "QSS", title: String(localized: "Quick Screenshot")),
        SettingsOption(id: "QSS 0", title: String(localized: "Quick Page 0 Screenshot")),
        SettingsOption(id: "QSS 1", title: String(localized: "Quick Page 1 Screenshot")),
        SettingsOption(id: "QSAVE", title: String(localized: "Quick State Save")),
        SettingsOption(id: "QLOAD", title: String(localized: "Quick State Load"))
    ]

    static let applications = [SettingsOption(id: "NONE", title: String(localized: "None"))]
        + TownsProfileDocument.applicationNames.map { SettingsOption(id: $0, title: applicationTitles[$0] ?? $0) }

    private static let applicationTitles = [
        "AFTERBURNER2": "After Burner II",
        "AIRWARRIORV2": "Air Warrior V2",
        "AMARANTH3": "Amaranth III",
        "ASUKA120": "Asuka 120%",
        "BRANDISH": "Brandish",
        "DAIKOUKAIJIDAI": "Uncharted Waters (Daikoukai Jidai)",
        "DAIKOUKAIJIDAI2": "Uncharted Waters II (Daikoukai Jidai II)",
        "DRAKKEN": "Drakken",
        "DUNGEONMASTER_EN": "Dungeon Master (English)",
        "DUNGEONMASTER_JP": "Dungeon Master (Japanese)",
        "HABITAT": "Habitat",
        "LEMMINGS": "Lemmings",
        "LEMMINGS2": "Lemmings 2",
        "OPERATIONWOLF": "Operation Wolf",
        "ORGEL": "Orgel (DAPS)",
        "RASHINBAN": "Golden Compass (Ougon no Rashinban)",
        "ROCKETRANGER": "Rocket Ranger",
        "STRIKECOMMANDER": "Strike Commander",
        "SUPERDAISEN": "Super Daisenryaku",
        "ULTIMAUNDERWORLD": "Ultima Underworld",
        "WINGCOMMANDER1": "Wing Commander",
        "WINGCOMMANDER2": "Wing Commander II"
    ]

    /// 게임별 보정이 하는 일.
    static let applicationNotes = [
        "WINGCOMMANDER1": String(localized: "Mouse integration. The game reads the mouse without the Mouse BIOS, so Tsugaru has to know that it is running."),
        "WINGCOMMANDER2": String(localized: "Mouse integration. The game reads the mouse without the Mouse BIOS, so Tsugaru has to know that it is running."),
        "STRIKECOMMANDER": String(localized: "Mouse integration, which starts once you press an arrow key. The memory size is raised to at least 8 MB."),
        "SUPERDAISEN": String(localized: "Slows the CPU down to 2 MHz while the left mouse button is held, because the map scrolls too fast otherwise."),
        "LEMMINGS": String(localized: "Mouse integration. The cursor trembles a little."),
        "LEMMINGS2": String(localized: "Mouse integration. The cursor trembles a little."),
        "DAIKOUKAIJIDAI": String(localized: "Prevents missing pirates or a crash after winning a battle, replaces a busy wait with a timer, and enables keyboard shortcuts."),
        "RASHINBAN": String(localized: "Mouse integration. Also connect the mouse to game port 0."),
        "ORGEL": String(localized: "Emulates 1x CD read and seek times. Reading faster breaks the audio and freezes DAPS replays."),
        "ASUKA120": String(localized: "Disconnects the mouse, because the battle screen freezes while a mouse is connected.")
    ]
}
