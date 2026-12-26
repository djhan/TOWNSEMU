import AppKit
import Metal
import QuartzCore

/// 게스트 화면을 Metal 로 그리고 키보드 · 마우스 입력을 가상 머신에 전달하는 뷰.
final class DisplayView: NSView {
    /// GPU 가 읽는 중인 텍스처를 덮어쓰지 않기 위한 동시 처리 프레임 수.
    private static let inflightFrameCount = 3

    private let virtualMachine: TownsVirtualMachine
    private let shaders: ShaderManager
    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let metalLayer = CAMetalLayer()
    private let inflightSemaphore = DispatchSemaphore(value: inflightFrameCount)
    private var textures: [MTLTexture] = []
    private var textureIndex = 0
    /// 셰이더에 넘기는 `bgra8Unorm` 화면.
    private var shaderSourceTexture: MTLTexture?
    private var previousCommandBuffer: MTLCommandBuffer?

    /// 마지막으로 그린 게스트 화면의 픽셀 크기.
    private(set) var imageSize = CGSize.zero
    var maintainsAspectRatio = true

    /// 마우스를 창에 가두고 게스트에 전달하는 중인지 여부.
    private(set) var isMouseCaptured = false
    /// 캡처를 시작하려고 누른 버튼을 아직 떼지 않았는지 여부.
    private var isCaptureClick = false
    /// 캡처 중인 커서가 있을 게스트 화면 좌표. 이동량을 쓰지 않는 게스트 드라이버에 알려 준다.
    private var capturedLocation = CGPoint.zero
    private var pressedButtons: Set<TownsMouseButton> = []
    /// 이 시각(시스템 가동 시간) 이전의 마우스 이동은 무시한다.
    private var ignoredMotionDeadline: TimeInterval = 0
    private var scrollRemainder: CGFloat = 0
    /// 아직 전달하지 않은 1 픽셀 미만의 마우스 이동량.
    private var mouseRemainder = CGPoint.zero

    init(virtualMachine: TownsVirtualMachine, shaders: ShaderManager) {
        guard let device = MTLCreateSystemDefaultDevice(), let commandQueue = device.makeCommandQueue() else {
            fatalError("Metal is not available")
        }
        self.virtualMachine = virtualMachine
        self.shaders = shaders
        self.device = device
        self.commandQueue = commandQueue
        do {
            let library = try device.makeLibrary(source: Self.shaderSource, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "displayVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "displayFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            fatalError("Metal pipeline creation failed: \(error)")
        }
        super.init(frame: .zero)
        metalLayer.device = device
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.backgroundColor = .black
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        addTrackingArea(NSTrackingArea(rect: .zero,
                                       options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func makeBackingLayer() -> CALayer {
        return metalLayer
    }

    /// 왼쪽 위를 원점으로 하는 게스트 좌표계와 맞춘다.
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        updateDrawableSize()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateDrawableSize()
    }

    /// 뷰 크기와 화면 배율에 맞춰 출력 텍스처의 크기를 바꾼다.
    private func updateDrawableSize() {
        let scale = window?.backingScaleFactor ?? 1
        metalLayer.contentsScale = scale
        metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
    }

    // MARK: - 화면

    /// 뷰 안에서 게스트 화면이 차지하는 영역(포인트).
    var imageRect: CGRect {
        return Self.imageRect(imageSize: imageSize, in: bounds.size, maintainsAspectRatio: maintainsAspectRatio)
    }

    /// 게스트 화면을 뷰 가운데에 비율을 유지하며 맞춘 영역.
    ///
    /// - Parameter maintainsAspectRatio: `false` 이면 비율을 무시하고 뷰를 채운다.
    static func imageRect(imageSize: CGSize, in viewSize: CGSize, maintainsAspectRatio: Bool) -> CGRect {
        guard maintainsAspectRatio, imageSize.width > 0, imageSize.height > 0 else {
            return CGRect(origin: .zero, size: viewSize)
        }
        let scale = min(viewSize.width / imageSize.width, viewSize.height / imageSize.height)
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: (viewSize.width - size.width) / 2,
                      y: (viewSize.height - size.height) / 2,
                      width: size.width,
                      height: size.height)
    }

    /// 가상 머신의 최신 화면을 그린다. 창이 보이지 않으면 아무것도 하지 않는다.
    func render() {
        // 가려진 창에서는 `nextDrawable()` 이 메인 스레드를 멈출 수 있다.
        guard window?.occlusionState.contains(.visible) == true else {
            return
        }
        if shaders.isActive {
            previousCommandBuffer?.waitUntilCompleted()
        }
        inflightSemaphore.wait()
        guard let texture = uploadFrame(), let drawable = metalLayer.nextDrawable(),
              let commandBuffer = commandQueue.makeCommandBuffer() else {
            inflightSemaphore.signal()
            return
        }
        let semaphore = inflightSemaphore
        commandBuffer.addCompletedHandler { _ in semaphore.signal() }
        encode(texture, to: drawable.texture, commandBuffer: commandBuffer)
        commandBuffer.present(drawable)
        commandBuffer.commit()
        previousCommandBuffer = commandBuffer
    }

    /// 선택한 셰이더로 그린다. 셰이더를 쓸 수 없으면 Sharp Bilinear 필터로 그린다.
    func encode(_ image: MTLTexture, to target: MTLTexture, commandBuffer: MTLCommandBuffer) {
        if shaders.isActive, let source = makeShaderSource(from: image, commandBuffer: commandBuffer),
           shaders.render(source: source,
                          maintainsAspectRatio: maintainsAspectRatio,
                          commandBuffer: commandBuffer,
                          pass: Self.makeRenderPass(target: target)) {
            return
        }
        let rect = Self.imageRect(imageSize: CGSize(width: image.width, height: image.height),
                                  in: CGSize(width: target.width, height: target.height),
                                  maintainsAspectRatio: maintainsAspectRatio)
        encodeSharpBilinear(image, to: target, viewport: rect, commandBuffer: commandBuffer)
    }

    /// 게스트 화면을 셰이더가 요구하는 `bgra8Unorm` 형식으로 옮긴다.
    private func makeShaderSource(from image: MTLTexture, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        if shaderSourceTexture?.width != image.width || shaderSourceTexture?.height != image.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                                                                      width: image.width,
                                                                      height: image.height,
                                                                      mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            shaderSourceTexture = device.makeTexture(descriptor: descriptor)
        }
        guard let shaderSourceTexture else {
            return nil
        }
        encodeSharpBilinear(image,
                            to: shaderSourceTexture,
                            viewport: CGRect(x: 0, y: 0, width: image.width, height: image.height),
                            commandBuffer: commandBuffer)
        return shaderSourceTexture
    }

    private static func makeRenderPass(target: MTLTexture) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        return pass
    }

    /// 대상 텍스처를 검은색으로 지우고 `viewport`(픽셀) 안에 화면을 그린다.
    private func encodeSharpBilinear(_ texture: MTLTexture,
                                     to target: MTLTexture,
                                     viewport: CGRect,
                                     commandBuffer: MTLCommandBuffer) {
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: Self.makeRenderPass(target: target)) {
            var parameters = SIMD4<Float>(Float(texture.width),
                                          Float(texture.height),
                                          max(1, Float(viewport.width) / Float(texture.width)).rounded(.down),
                                          max(1, Float(viewport.height) / Float(texture.height)).rounded(.down))
            encoder.setRenderPipelineState(pipeline)
            encoder.setViewport(MTLViewport(originX: viewport.minX.rounded(), originY: viewport.minY.rounded(),
                                            width: viewport.width.rounded(), height: viewport.height.rounded(),
                                            znear: 0, zfar: 1))
            encoder.setFragmentTexture(texture, index: 0)
            encoder.setFragmentBytes(&parameters, length: MemoryLayout.size(ofValue: parameters), index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
    }

    /// 최신 화면을 다음 텍스처에 복사한다.
    private func uploadFrame() -> MTLTexture? {
        var uploaded: MTLTexture?
        virtualMachine.readFrame { bytes, width, height in
            if textures.first?.width != width || textures.first?.height != height {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                                          width: width,
                                                                          height: height,
                                                                          mipmapped: false)
                // 이전 텍스처는 사용 중인 커맨드 버퍼가 끝날 때까지 유지한다.
                textures = (0..<Self.inflightFrameCount).compactMap { _ in device.makeTexture(descriptor: descriptor) }
                imageSize = CGSize(width: width, height: height)
            }
            guard textures.count == Self.inflightFrameCount else {
                textures = []
                return
            }
            textureIndex = (textureIndex + 1) % Self.inflightFrameCount
            let texture = textures[textureIndex]
            texture.replace(region: MTLRegionMake2D(0, 0, width, height),
                            mipmapLevel: 0,
                            withBytes: bytes,
                            bytesPerRow: width * 4)
            uploaded = texture
        }
        return uploaded
    }

    /// NP2kai 의 Sharp Bilinear 필터. 정수 배율에서는 최근접 필터와 같고, 그 외에는 픽셀 경계만 보간한다.
    ///
    /// 별도 Metal Toolchain 이 필요 없도록 런타임에 컴파일한다.
    private static let shaderSource = """
    #include <metal_stdlib>
    using namespace metal;

    struct VertexOut {
        float4 position [[position]];
        float2 uv;
    };

    vertex VertexOut displayVertex(uint vertexID [[vertex_id]]) {
        float2 position = float2((vertexID == 1) ? 3.0 : -1.0, (vertexID == 2) ? 3.0 : -1.0);
        VertexOut out;
        out.position = float4(position, 0.0, 1.0);
        out.uv = float2((position.x + 1.0) * 0.5, (1.0 - position.y) * 0.5);
        return out;
    }

    // parameters.xy: 원본 크기, parameters.zw: 정수 배율
    fragment float4 displayFragment(VertexOut in [[stage_in]],
                                    texture2d<float> source [[texture(0)]],
                                    constant float4 &parameters [[buffer(0)]]) {
        constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
        float2 texel = in.uv * parameters.xy;
        float2 texelFloor = floor(texel);
        float2 centerDistance = (texel - texelFloor) - 0.5;
        float2 regionRange = 0.5 - (0.5 / parameters.zw);
        float2 offset = ((centerDistance - clamp(centerDistance, -regionRange, regionRange)) * parameters.zw) + 0.5;
        return float4(source.sample(linearSampler, (texelFloor + offset) / parameters.xy).rgb, 1.0);
    }
    """

    // MARK: - 키보드

    override func keyDown(with event: NSEvent) {
        guard !event.modifierFlags.contains(.command) else {
            super.keyDown(with: event)
            return
        }
        if let character = KeyMap.asciiCharacter(for: event) {
            virtualMachine.typeCharacter(character)
        }
        if let key = KeyMap.townsKey(for: event.keyCode) {
            virtualMachine.keyDown(key)
        }
    }

    override func keyUp(with event: NSEvent) {
        if let key = KeyMap.townsKey(for: event.keyCode) {
            virtualMachine.keyUp(key)
        }
    }

    /// Ctrl+Tab 처럼 AppKit 이 가로채는 조합도 게스트에 전달한다. ⌘ 조합은 메뉴 단축키로 남겨 둔다.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self,
              event.modifierFlags.contains(.control),
              !event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
    }

    override func flagsChanged(with event: NSEvent) {
        let modifiers: [(NSEvent.ModifierFlags, Int)] = [
            (.shift, FSKEY_SHIFT), (.control, FSKEY_CTRL), (.option, FSKEY_ALT), (.capsLock, FSKEY_CAPSLOCK)
        ]
        for (flag, key) in modifiers where event.modifierFlags.contains(flag) != pressedModifiers.contains(flag) {
            if event.modifierFlags.contains(flag) {
                pressedModifiers.insert(flag)
                virtualMachine.keyDown(key)
            } else {
                pressedModifiers.remove(flag)
                virtualMachine.keyUp(key)
            }
        }
    }

    private var pressedModifiers: NSEvent.ModifierFlags = []

    /// 창이 포커스를 잃으면 눌린 키와 마우스 캡처를 모두 해제한다.
    func releaseInput() {
        pressedModifiers = []
        isCaptureClick = false
        setMouseCaptured(false)
        virtualMachine.releaseAllInput()
    }

    // MARK: - 마우스

    /// 뷰 좌표를 게스트 화면 픽셀 좌표로 변환한다.
    static func guestLocation(of point: CGPoint, imageSize: CGSize, imageRect: CGRect) -> CGPoint {
        guard imageRect.width > 0, imageRect.height > 0 else {
            return .zero
        }
        return CGPoint(x: (point.x - imageRect.minX) * imageSize.width / imageRect.width,
                       y: (point.y - imageRect.minY) * imageSize.height / imageRect.height)
    }

    /// 캡처 중인 게스트 좌표를 마우스 이동량만큼 옮긴다. 게스트 화면 밖으로는 나가지 않는다.
    ///
    /// - Parameter delta: 화면에서 움직인 거리(포인트). 창의 배율에 맞춰 게스트 픽셀로 바꾼다.
    static func capturedLocation(from location: CGPoint, movedBy delta: CGPoint, imageSize: CGSize, imageRect: CGRect) -> CGPoint {
        guard imageRect.width > 0, imageRect.height > 0 else {
            return location
        }
        return CGPoint(x: min(max(location.x + delta.x * imageSize.width / imageRect.width, 0), max(imageSize.width - 1, 0)),
                       y: min(max(location.y + delta.y * imageSize.height / imageRect.height, 0), max(imageSize.height - 1, 0)))
    }

    /// 마우스 이동량을 창의 배율에 맞춰 게스트 픽셀로 바꾼다.
    ///
    /// ```swift
    /// // 2배로 확대한 창에서 3포인트 움직이면 1픽셀을 전달하고 0.5픽셀을 남긴다.
    /// let (delta, remainder) = DisplayView.scaledMouseDelta(from: CGPoint(x: 3, y: 0), remainder: .zero,
    ///                                                       imageSize: imageSize, imageRect: imageRect)
    /// ```
    ///
    /// - Parameters:
    ///   - movement: 화면에서 움직인 거리(포인트).
    ///   - remainder: 지난번에 전달하지 못한 1 픽셀 미만의 이동량.
    ///   - imageSize: 게스트 화면의 픽셀 크기.
    ///   - imageRect: 뷰 안에서 게스트 화면이 차지하는 영역. 비어 있으면 배율을 적용하지 않는다.
    /// - Returns: 전달할 정수 이동량과, 다음번에 더할 나머지.
    static func scaledMouseDelta(from movement: CGPoint, remainder: CGPoint,
                                 imageSize: CGSize, imageRect: CGRect) -> (delta: CGPoint, remainder: CGPoint) {
        let hasImage = imageSize.width > 0 && imageSize.height > 0 && imageRect.width > 0 && imageRect.height > 0
        let x = remainder.x + movement.x * (hasImage ? imageSize.width / imageRect.width : 1)
        let y = remainder.y + movement.y * (hasImage ? imageSize.height / imageRect.height : 1)
        let delta = CGPoint(x: x.rounded(.towardZero), y: y.rounded(.towardZero))
        return (delta, CGPoint(x: x - delta.x, y: y - delta.y))
    }

    /// 캡처 중일 때만 마우스의 이동량을 전달한다.
    private func updateMouseLocation(with event: NSEvent) {
        guard isMouseCaptured, event.timestamp >= ignoredMotionDeadline else {
            return
        }
        let movement = CGPoint(x: event.deltaX, y: event.deltaY)
        let scaled = Self.scaledMouseDelta(from: movement, remainder: mouseRemainder, imageSize: imageSize, imageRect: imageRect)
        mouseRemainder = scaled.remainder
        virtualMachine.moveMouse(byDeltaX: Int(scaled.delta.x), deltaY: Int(scaled.delta.y))
        moveCapturedLocation(by: movement)
    }

    /// 이동량을 쓰지 않는 게스트 드라이버에 알려 줄 좌표를 옮긴다.
    private func moveCapturedLocation(by movement: CGPoint) {
        capturedLocation = Self.capturedLocation(from: capturedLocation, movedBy: movement, imageSize: imageSize, imageRect: imageRect)
        virtualMachine.moveMouse(to: capturedLocation)
    }

    override func mouseMoved(with event: NSEvent) { updateMouseLocation(with: event) }
    override func mouseDragged(with event: NSEvent) { updateMouseLocation(with: event) }
    override func rightMouseDragged(with event: NSEvent) { updateMouseLocation(with: event) }
    override func otherMouseDragged(with event: NSEvent) { updateMouseLocation(with: event) }

    /// 캡처 중이 아니면 게스트에 전달하지 않고, 화면 안에서 버튼을 뗄 때 캡처를 시작한다.
    override func mouseDown(with event: NSEvent) {
        guard isMouseCaptured else {
            isCaptureClick = true
            return
        }
        setButton(.left, pressed: true)
    }

    override func mouseUp(with event: NSEvent) {
        guard isCaptureClick else {
            setButton(.left, pressed: false)
            return
        }
        isCaptureClick = false
        let point = convert(event.locationInWindow, from: nil)
        guard !isMouseCaptured, virtualMachine.isRunning, window?.isKeyWindow == true, bounds.contains(point) else {
            return
        }
        setMouseCaptured(true)
    }

    override func rightMouseDown(with event: NSEvent) { setButton(.right, pressed: true) }
    override func rightMouseUp(with event: NSEvent) { setButton(.right, pressed: false) }
    override func otherMouseDown(with event: NSEvent) { setButton(.middle, pressed: true) }
    override func otherMouseUp(with event: NSEvent) { setButton(.middle, pressed: false) }

    /// 캡처 중에 누른 버튼만 전달하고, 뗄 때도 전달했던 버튼만 놓는다.
    private func setButton(_ button: TownsMouseButton, pressed: Bool) {
        if pressed {
            guard isMouseCaptured else {
                return
            }
            pressedButtons.insert(button)
        } else if pressedButtons.remove(button) == nil {
            return
        }
        virtualMachine.setMouseButton(button, pressed: pressed)
    }

    override func scrollWheel(with event: NSEvent) {
        // 트랙패드는 작은 이동량을 연속으로 보내므로 한 줄 높이만큼 모아서 전달한다.
        let lineHeight: CGFloat = event.hasPreciseScrollingDeltas ? 16 : 1
        scrollRemainder += event.scrollingDeltaY
        while abs(scrollRemainder) >= lineHeight {
            let key = scrollRemainder > 0 ? FSKEY_WHEELUP : FSKEY_WHEELDOWN
            virtualMachine.keyDown(key)
            virtualMachine.keyUp(key)
            scrollRemainder -= scrollRemainder > 0 ? lineHeight : -lineHeight
        }
    }

    /// 마우스 캡처를 켜거나 끈다. 캡처하는 동안 호스트 커서를 숨기고 창 가운데에 고정한다.
    func setMouseCaptured(_ captures: Bool) {
        guard isMouseCaptured != captures else {
            return
        }
        isMouseCaptured = captures
        mouseRemainder = .zero
        virtualMachine.isMouseCaptured = captures
        if captures {
            if let window {
                capturedLocation = Self.guestLocation(of: convert(window.mouseLocationOutsideOfEventStream, from: nil),
                                                      imageSize: imageSize, imageRect: imageRect)
                moveCapturedLocation(by: .zero)
            }
            centerCapturedCursor()
            CGAssociateMouseAndMouseCursorPosition(0)
            NSCursor.hide()
        } else {
            CGAssociateMouseAndMouseCursorPosition(1)
            // 버튼을 누른 채 해제하면 뗌 이벤트가 전달되지 않으므로 여기서 놓는다.
            pressedButtons.forEach { setButton($0, pressed: false) }
            NSCursor.unhide()
        }
    }

    /// 클릭이 다른 창으로 가지 않도록, 숨긴 호스트 커서를 화면 영역 가운데로 옮긴다.
    func centerCapturedCursor() {
        guard isMouseCaptured, NSApp.isActive, let window, let primaryScreen = NSScreen.screens.first else {
            return
        }
        let center = window.convertPoint(toScreen: convert(CGPoint(x: bounds.midX, y: bounds.midY), to: nil))
        // 커서를 옮긴 뒤 0.25초 동안 마우스 이벤트가 막히지 않게 한다.
        CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0
        CGWarpMouseCursorPosition(CGPoint(x: center.x, y: primaryScreen.frame.maxY - center.y))
        // 커서를 옮긴 거리가 다음 이벤트의 이동량에 섞여 들어올 수 있다.
        ignoredMotionDeadline = ProcessInfo.processInfo.systemUptime + 0.025
    }
}
