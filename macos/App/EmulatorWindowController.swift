import AppKit

/// 에뮬레이터 창을 관리하고, 화면 주사율에 맞춰 가상 머신과 화면 · 입력을 교환한다.
final class EmulatorWindowController: NSWindowController, NSWindowDelegate {
    /// 부팅 중 순간적으로 지나가는 해상도에 창이 반응하지 않도록 기다리는 프레임 수.
    private static let stableFrameCount = 10
    private static let scaleKey = "WindowScale"
    private static let profileScaleKey = "WindowProfileScale"

    private let virtualMachine: TownsVirtualMachine
    private let synthesizer: SC55Synthesizer
    private let displayView: DisplayView
    private let statusBarView = StatusBarView()

    /// 창 제목 아래에 표시할 프로필 이름.
    var profileName = "" {
        didSet { updateSubtitle() }
    }

    private var displayLink: CADisplayLink?
    private var fallbackTimer: Timer?
    private var activity: NSObjectProtocol?
    /// 저장 실패를 이미 알린 플로피 이미지.
    private var reportedFloppyURL: URL?

    private var keepsWindowSize = false
    /// 게스트 화면 한 픽셀의 크기(포인트). 사용자가 창 크기를 바꾸면 그 배율을 따른다.
    private var scale: CGFloat = 1
    private var fittedImageSize = CGSize(width: 640, height: 480)
    private var pendingImageSize = CGSize.zero
    private var pendingFrameCount = 0

    init(virtualMachine: TownsVirtualMachine, shaders: ShaderManager, synthesizer: SC55Synthesizer) {
        self.virtualMachine = virtualMachine
        self.synthesizer = synthesizer
        displayView = DisplayView(virtualMachine: virtualMachine, shaders: shaders)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480 + StatusBarView.height),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered,
                              defer: false)
        window.title = "Tsugaru"
        window.backgroundColor = .black
        window.contentMinSize = NSSize(width: 320, height: 240 + StatusBarView.height)
        window.collectionBehavior.insert(.fullScreenPrimary)
        window.acceptsMouseMovedEvents = true
        super.init(window: window)

        let contentView = NSView()
        for view in [displayView, statusBarView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(view)
            view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor).isActive = true
            view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            displayView.topAnchor.constraint(equalTo: contentView.topAnchor),
            displayView.bottomAnchor.constraint(equalTo: statusBarView.topAnchor),
            statusBarView.heightAnchor.constraint(equalToConstant: StatusBarView.height),
            statusBarView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ])
        window.contentView = contentView
        displayView.isHidden = true
        window.initialFirstResponder = displayView
        window.delegate = self
        window.center()
        windowFrameAutosaveName = "Emulator"
        updateSubtitle()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - 가상 머신

    /// 프로필의 화면 설정을 적용하고 화면 갱신을 시작한다.
    func virtualMachineDidStart() {
        let settings = virtualMachine.displaySettings
        displayView.maintainsAspectRatio = settings.maintainsAspectRatio
        keepsWindowSize = settings.keepsWindowSize
        let savedScale = Self.savedScale(for: settings, in: .standard)
        scale = savedScale ?? max(0.5, settings.scale)
        Self.saveScale(scale, for: settings, in: .standard)
        fittedImageSize = CGSize(width: 640, height: 480)
        if savedScale == nil {
            applyWindowMode(settings)
        }
        updateSubtitle()
        displayView.isHidden = false
        window?.makeFirstResponder(displayView)

        // 메뉴를 여는 동안에도 멈추지 않도록 `.common` 모드에 등록한다.
        let link = displayView.displayLink(target: self, selector: #selector(displayLinkDidFire(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        displayLink = link

        // 창이 가려지면 디스플레이 링크가 멈추므로, 종료 처리와 입력 교환은 타이머로도 보장한다.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            guard let self else {
                return
            }
            virtualMachine.processInterval()
            synthesizer.isPaused = virtualMachine.machineState.isPaused
            reportUnsavedFloppyIfNeeded()
        }
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer

        activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                         reason: "Emulation")
    }

    /// 화면 갱신을 멈추고 마우스 캡처와 절전 방지를 해제한다.
    func virtualMachineDidStop() {
        displayLink?.invalidate()
        displayLink = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        activity.map(ProcessInfo.processInfo.endActivity)
        activity = nil
        displayView.setMouseCaptured(false)
        // 전원을 끈 뒤 마지막 화면이 남지 않게 한다.
        displayView.isHidden = true
        updateStatusBar()
        updateSubtitle()
    }

    /// 매 프레임 가상 머신과 상태를 교환하고 화면을 그린다.
    @objc private func displayLinkDidFire(_ link: CADisplayLink) {
        virtualMachine.processInterval()
        guard virtualMachine.isRunning else {
            return
        }
        displayView.render()
        updateStatusBar()
        fitWindowToImageIfNeeded()
    }

    /// 플로피 이미지를 저장하지 못하면 한 번만 알린다. 저장에 성공한 뒤 다시 실패하면 또 알린다.
    private func reportUnsavedFloppyIfNeeded() {
        let url = virtualMachine.unsavedFloppyURL
        guard url != reportedFloppyURL else {
            return
        }
        reportedFloppyURL = url
        guard let url, let window else {
            return
        }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = String(localized: "The changes to the floppy disk image “\(url.lastPathComponent)” could not be saved.")
        alert.informativeText = String(localized: """
        Check the free space and permissions of “\(url.deletingLastPathComponent().path)”. Tsugaru keeps trying, but the changes \
        will be lost if you change the disk or power off before it succeeds.
        """)
        alert.beginSheetModal(for: window)
    }

    private func updateStatusBar() {
        statusBarView.update(status: virtualMachine.status,
                             imageRect: displayView.imageRect,
                             imageSize: displayView.imageSize)
    }

    private func updateSubtitle() {
        let status = virtualMachine.isRunning ? String(localized: "Running") : String(localized: "Stopped")
        window?.subtitle = "\(profileName) — \(status)"
    }

    // MARK: - 마우스 캡처

    var isMouseCaptured: Bool { displayView.isMouseCaptured }

    /// 마우스 캡처를 켜거나 끈다. 다른 창이 앞에 있으면 에뮬레이터 창을 먼저 활성화한다.
    func toggleMouseCapture() {
        if !isMouseCaptured {
            // 커서를 숨기면 경고나 파일 선택 창을 클릭할 수 없다.
            guard NSApp.modalWindow == nil, window?.attachedSheet == nil else {
                return
            }
            window?.makeKeyAndOrderFront(nil)
        }
        displayView.setMouseCaptured(!isMouseCaptured)
    }

    // MARK: - 창 크기

    /// 지난번 창의 배율. 창 크기를 프로필에 맞춰야 하면 `nil` 을 돌려준다.
    ///
    /// 창 모드가 일반이 아니거나, 저장한 뒤 프로필의 배율이 바뀌었으면 프로필 설정이 우선한다.
    static func savedScale(for settings: TownsDisplaySettings, in userDefaults: UserDefaults) -> CGFloat? {
        let savedScale = userDefaults.double(forKey: scaleKey)
        guard settings.windowMode == .normal, savedScale > 0,
              userDefaults.double(forKey: profileScaleKey) == settings.scale else {
            return nil
        }
        return savedScale
    }

    /// 배율을 기준이 된 프로필 배율과 함께 저장한다. 일반 모드가 아니면 다음 일반 모드에서 프로필 크기로 시작하게 한다.
    static func saveScale(_ scale: CGFloat, for settings: TownsDisplaySettings, in userDefaults: UserDefaults) {
        userDefaults.set(scale, forKey: scaleKey)
        userDefaults.set(settings.windowMode == .normal ? settings.scale : 0, forKey: profileScaleKey)
    }

    /// 프로필에 지정한 창 모드를 적용한다. 이미 전체 화면이면 그대로 둔다.
    private func applyWindowMode(_ settings: TownsDisplaySettings) {
        guard let window, !window.styleMask.contains(.fullScreen) else {
            return
        }
        switch settings.windowMode {
        case .fullScreen:
            window.toggleFullScreen(nil)
        case .maximized:
            if !window.isZoomed {
                window.zoom(nil)
            }
        case .specifiedSize:
            resizeWindow(displaySize: settings.windowSize)
        default:
            resizeWindow(displaySize: CGSize(width: fittedImageSize.width * scale, height: fittedImageSize.height * scale))
        }
    }

    /// 게스트 해상도가 바뀌면 현재 배율을 유지하도록 창 크기를 맞춘다.
    private func fitWindowToImageIfNeeded() {
        let imageSize = displayView.imageSize
        guard imageSize.width > 0, imageSize != fittedImageSize else {
            pendingFrameCount = 0
            return
        }
        if pendingImageSize != imageSize {
            pendingImageSize = imageSize
            pendingFrameCount = 0
        }
        pendingFrameCount += 1
        guard pendingFrameCount >= Self.stableFrameCount else {
            return
        }
        pendingFrameCount = 0
        fittedImageSize = imageSize
        guard let window, !keepsWindowSize, !window.isZoomed, !window.styleMask.contains(.fullScreen) else {
            return
        }
        resizeWindow(displaySize: CGSize(width: imageSize.width * scale, height: imageSize.height * scale))
    }

    /// 화면 영역이 지정한 크기가 되도록 창 크기를 바꾼다. 화면보다 크면 비율을 유지하며 줄인다.
    private func resizeWindow(displaySize: CGSize) {
        guard let window, let visibleFrame = (window.screen ?? NSScreen.main)?.visibleFrame else {
            return
        }
        let chrome = window.frameRect(forContentRect: .zero).height + StatusBarView.height
        let ratio = min(1, visibleFrame.width / displaySize.width, (visibleFrame.height - chrome) / displaySize.height)
        let size = NSSize(width: (displaySize.width * ratio).rounded(.down),
                          height: (displaySize.height * ratio).rounded(.down) + chrome)
        // 창의 가로 중심과 위쪽 가장자리를 유지하되 화면 밖으로 나가지 않게 한다.
        let x = min(max(window.frame.midX - size.width / 2, visibleFrame.minX), visibleFrame.maxX - size.width)
        let y = min(max(window.frame.maxY - size.height, visibleFrame.minY), visibleFrame.maxY - size.height)
        window.setFrame(NSRect(origin: NSPoint(x: x, y: y), size: size), display: true)
    }

    // MARK: - NSWindowDelegate

    /// 창을 닫으면 앱이 종료되므로, 종료를 취소할 수 있도록 창 대신 앱의 종료 절차를 시작한다.
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(nil)
        return false
    }

    /// 사용자가 정한 창 크기를 배율로 기억해, 게스트 해상도가 바뀌어도 유지한다.
    func windowDidEndLiveResize(_ notification: Notification) {
        // 전체 화면으로 전환할 때도 호출되지만, 그 배율은 창의 배율이 아니다.
        guard window?.styleMask.contains(.fullScreen) == false else {
            return
        }
        // 시작하기 전에는 게스트 화면이 없으므로 부팅 해상도를 기준으로 한다.
        let imageSize = displayView.imageSize.width > 0 ? displayView.imageSize : fittedImageSize
        scale = DisplayView.imageRect(imageSize: imageSize, in: displayView.bounds.size,
                                      maintainsAspectRatio: displayView.maintainsAspectRatio).width / imageSize.width
        UserDefaults.standard.set(scale, forKey: Self.scaleKey)
    }

    func windowDidResize(_ notification: Notification) {
        displayView.centerCapturedCursor()
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        displayView.centerCapturedCursor()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        displayView.centerCapturedCursor()
    }

    func windowDidResignKey(_ notification: Notification) {
        displayView.releaseInput()
    }
}
