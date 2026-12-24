import Combine
import Foundation

/// 설정 화면과 메뉴가 함께 편집하는 프로필.
///
/// `TownsProfileDocument` 의 속성을 그대로 읽고 쓸 수 있으며, 바꾸면 화면이 갱신된다.
@dynamicMemberLookup
final class SettingsModel: ObservableObject {
    @Published private(set) var document = TownsProfileDocument()
    @Published var isMachineRunning = false

    var isEdited: Bool { document.isEdited }

    var profileName: String {
        return document.fileURL?.deletingPathExtension().lastPathComponent ?? String(localized: "Untitled")
    }

    subscript<Value>(dynamicMember keyPath: ReferenceWritableKeyPath<TownsProfileDocument, Value>) -> Value {
        get { document[keyPath: keyPath] }
        set {
            objectWillChange.send()
            document[keyPath: keyPath] = newValue
        }
    }

    /// 프로필을 바꾼다. 읽지 못하면 현재 프로필을 그대로 둔다.
    func load(from url: URL) throws {
        document = try TownsProfileDocument(contentsOf: url)
    }

    func save(to url: URL) throws {
        objectWillChange.send()
        try document.write(to: url)
    }

    /// 프로필 폴더 안의 경로를 `${profiledir}` 기준으로 바꿔, 폴더를 옮겨도 쓸 수 있게 한다.
    func makePathsRelativeToProfile() {
        objectWillChange.send()
        document.makePathsRelativeToProfile()
    }
}

/// 컨트롤러 버튼에 지정한 FM TOWNS 키. `key` 가 비어 있으면 쓰지 않는 행이다.
struct VirtualKey: Equatable {
    var key = ""
    var controller = 0
    var button = 0
}

/// 호스트 키에 지정한 코어 명령. `key` 나 `command` 가 비어 있으면 쓰지 않는 행이다.
struct HostShortcut: Equatable {
    var key = ""
    var usesControl = false
    var usesShift = false
    var command = ""
}

/// 브리지가 문자열 배열로 주고받는 목록을 Swift 타입으로 바꾼다.
extension TownsProfileDocument {
    private static let hostShortcutCount = 8
    private static let sharedFolderCount = 4

    var buttonHoldTimes: [Int] {
        get { __buttonHoldTimes.map(\.intValue) }
        set { __buttonHoldTimes = newValue.map { NSNumber(value: $0) } }
    }

    var virtualKeys: [VirtualKey] {
        get { __virtualKeys.map { VirtualKey(key: $0[0], controller: Int($0[1]) ?? 0, button: Int($0[2]) ?? 0) } }
        set { __virtualKeys = newValue.map { [$0.key, String($0.controller), String($0.button)] } }
    }

    /// 화면에 항상 같은 수의 행이 보이도록 빈 행을 채운 목록. 빈 행은 저장되지 않는다.
    var hostShortcutRows: [HostShortcut] {
        get {
            __hostShortcuts.map {
                HostShortcut(key: $0[0], usesControl: $0[1] == "1", usesShift: $0[2] == "1", command: $0[3])
            }.padded(to: Self.hostShortcutCount, with: HostShortcut())
        }
        set {
            __hostShortcuts = newValue.map { [$0.key, $0.usesControl ? "1" : "0", $0.usesShift ? "1" : "0", $0.command] }
        }
    }

    var sharedFolderRows: [String] {
        get { sharedFolders.padded(to: Self.sharedFolderCount, with: "") }
        set { sharedFolders = newValue }
    }
}

private extension Array {
    /// 뒤에 `element` 를 채워 최소 `count` 개로 만든다.
    func padded(to count: Int, with element: Element) -> [Element] {
        return self + Array(repeating: element, count: Swift.max(0, count - self.count))
    }
}
