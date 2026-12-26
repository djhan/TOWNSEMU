import AppKit

/// 동작과 활성 · 선택 상태를 클로저로 지정하는 메뉴 항목.
final class ActionMenuItem: NSMenuItem, NSMenuItemValidation {
    private let handler: () -> Void
    private let isAvailable: () -> Bool
    private let isChecked: () -> Bool
    private let currentTitle: (() -> String)?

    /// - Parameters:
    ///   - isAvailable: 메뉴를 열 때마다 호출되어 활성 여부를 정한다.
    ///   - isChecked: 메뉴를 열 때마다 호출되어 체크 표시를 정한다.
    ///   - currentTitle: 메뉴를 열 때마다 호출되어 제목을 바꾼다. `nil` 이면 제목이 바뀌지 않는다.
    init(_ title: String,
         key: String = "",
         modifiers: NSEvent.ModifierFlags = .command,
         isAvailable: @escaping () -> Bool = { true },
         isChecked: @escaping () -> Bool = { false },
         currentTitle: (() -> String)? = nil,
         handler: @escaping () -> Void) {
        self.handler = handler
        self.isAvailable = isAvailable
        self.isChecked = isChecked
        self.currentTitle = currentTitle
        super.init(title: title, action: #selector(performHandler), keyEquivalent: key)
        keyEquivalentModifierMask = modifiers
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        state = isChecked() ? .on : .off
        if let currentTitle {
            title = currentTitle()
        }
        return isAvailable()
    }

    @objc private func performHandler() {
        handler()
    }
}

/// 항목 목록으로 메뉴를 만드는 편의 기능.
extension NSMenu {
    convenience init(title: String = "", items: [NSMenuItem]) {
        self.init(title: title)
        self.items = items
    }
}

extension NSMenuItem {
    /// 하위 메뉴가 있는 항목을 만든다.
    static func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = NSMenu(title: title, items: items)
        return item
    }
}
