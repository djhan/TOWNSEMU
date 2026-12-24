import AppKit
import Combine
import SwiftUI

/// 설정 창. 저장하지 않은 변경이 있으면 닫기 버튼에 표시한다.
final class SettingsWindowController: NSWindowController {
    private var changeObserver: AnyCancellable?

    init(model: SettingsModel, shaders: ShaderManager, synthesizer: SC55Synthesizer, start: @escaping () -> Void) {
        let view = SettingsView(model: model, shaders: shaders, synthesizer: synthesizer, start: start)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 860, height: 600),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered,
                              defer: false)
        // `contentViewController` 를 쓰면 창 제목이 뷰 컨트롤러에 묶여 `navigationTitle` 이 반영되지 않는다.
        window.contentView = NSHostingView(rootView: view)
        window.contentMinSize = NSSize(width: 760, height: 440)
        window.collectionBehavior.insert(.fullScreenNone)
        super.init(window: window)
        window.center()
        windowFrameAutosaveName = "Settings"
        // `objectWillChange` 는 값이 바뀌기 전에 오므로 다음 차례에 확인한다.
        changeObserver = model.objectWillChange.receive(on: RunLoop.main).sink { [weak window, weak model] _ in
            window?.isDocumentEdited = model?.isEdited ?? false
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// 입력 중인 숫자는 포커스를 잃어야 반영되므로, 값을 쓰기 전에 편집을 끝낸다.
    func commitEditing() {
        window?.makeFirstResponder(nil)
    }
}
