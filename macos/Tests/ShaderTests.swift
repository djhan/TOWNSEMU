import AppKit
import Metal
import XCTest

final class ShaderTests: XCTestCase {
    private var directory: URL!
    private var userDefaults: UserDefaults!
    private let device = MTLCreateSystemDefaultDevice()!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "shader tests \(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        userDefaults = UserDefaults(suiteName: name)
        userDefaults.removePersistentDomain(forName: name)
    }

    override func tearDownWithError() throws {
        userDefaults.removePersistentDomain(forName: name)
        try FileManager.default.removeItem(at: directory)
    }

    private func makeTexture(_ format: MTLPixelFormat, width: Int, height: Int) throws -> MTLTexture {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = [.shaderRead, .renderTarget]
        descriptor.storageMode = .shared
        return try XCTUnwrap(device.makeTexture(descriptor: descriptor))
    }

    /// 왼쪽 위는 빨강, 오른쪽 위는 초록, 왼쪽 아래는 파랑, 오른쪽 아래는 흰색인 게스트 화면.
    private func makeImage(width: Int, height: Int) throws -> MTLTexture {
        let texture = try makeTexture(.rgba8Unorm, width: width, height: height)
        var pixels = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                switch (x < width / 2, y < height / 2) {
                case (true, true): pixels += [255, 0, 0, 255]
                case (false, true): pixels += [0, 255, 0, 255]
                case (true, false): pixels += [0, 0, 255, 255]
                case (false, false): pixels += [255, 255, 255, 255]
                }
            }
        }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: pixels, bytesPerRow: width * 4)
        return texture
    }

    private func render(_ images: [MTLTexture], with view: DisplayView, width: Int = 1600, height: Int = 960) throws -> [UInt8] {
        let target = try makeTexture(.bgra8Unorm, width: width, height: height)
        let queue = try XCTUnwrap(device.makeCommandQueue())
        for image in images {
            let commandBuffer = try XCTUnwrap(queue.makeCommandBuffer())
            view.encode(image, to: target, commandBuffer: commandBuffer)
            commandBuffer.commit()
            commandBuffer.waitUntilCompleted()
            XCTAssertNil(commandBuffer.error)
        }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        target.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        return pixels
    }

    /// 중심 주변 영역의 평균 색(빨강, 초록, 파랑).
    private func averageColor(_ pixels: [UInt8], x: Int, y: Int, width: Int = 1600, radius: Int = 40) -> [Int] {
        var sum = [0, 0, 0]
        for row in (y - radius)..<(y + radius) {
            for column in (x - radius)..<(x + radius) {
                let offset = (row * width + column) * 4
                for channel in 0..<3 {
                    sum[channel] += Int(pixels[offset + 2 - channel])
                }
            }
        }
        return sum.map { $0 / (4 * radius * radius) }
    }

    private func load(_ presetPath: String) throws -> ShaderManager {
        let shaders = ShaderManager(userDefaults: userDefaults)
        shaders.presetPath = presetPath
        waitUntilLoaded(shaders)
        return shaders
    }

    private func waitUntilLoaded(_ shaders: ShaderManager) {
        let deadline = Date.now + 60
        while shaders.isLoading, .now < deadline {
            RunLoop.main.run(until: .now + 0.005)
        }
        XCTAssertFalse(shaders.isLoading)
    }

    private func savePicture(_ pixels: [UInt8], name: String) throws {
        guard let path = ProcessInfo.processInfo.environment["TSUGARU_SNAPSHOT_DIR"] else {
            return
        }
        var rgba = pixels
        for offset in stride(from: 0, to: rgba.count, by: 4) {
            rgba.swapAt(offset, offset + 2)
            rgba[offset + 3] = 255
        }
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1600, pixelsHigh: 960, bitsPerSample: 8,
                                                    samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                    colorSpaceName: .deviceRGB, bytesPerRow: 6400, bitsPerPixel: 32))
        bitmap.bitmapData?.update(from: rgba, count: rgba.count)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(filePath: path).appending(path: "shader-\(name).png"))
    }

    /// 기본 프리셋이 모두 컴파일되고, 색과 방향과 좌우 여백이 맞아야 한다.
    func testBundledPresetsRender() throws {
        let presetPaths = ShaderManager.presetPaths(in: ShaderManager.bundledDirectoryURL)
        XCTAssertEqual(presetPaths.count, 8)
        let image = try makeImage(width: 640, height: 480)
        for presetPath in presetPaths + [""] {
            let start = Date.now
            let shaders = try load(presetPath)
            print("shader \(presetPath): loaded in \(Date.now.timeIntervalSince(start)) s")
            XCTAssertNil(shaders.errorMessage, presetPath)
            XCTAssertEqual(shaders.isActive, !presetPath.isEmpty)
            let pixels = try render([image, image], with: DisplayView(virtualMachine: TownsVirtualMachine(), shaders: shaders))
            try savePicture(pixels, name: presetPath.isEmpty ? "none" : URL(filePath: presetPath).lastPathComponent)

            let red = averageColor(pixels, x: 480, y: 240)
            let green = averageColor(pixels, x: 1120, y: 240)
            let blue = averageColor(pixels, x: 480, y: 720)
            let white = averageColor(pixels, x: 1120, y: 720)
            XCTAssertTrue(red[0] > 40 && red[0] > 2 * red[1] && red[0] > 2 * red[2], "\(presetPath) \(red)")
            XCTAssertTrue(green[1] > 40 && green[1] > 2 * green[0] && green[1] > 2 * green[2], "\(presetPath) \(green)")
            XCTAssertTrue(blue[2] > 40 && blue[2] > 2 * blue[0] && blue[2] > 2 * blue[1], "\(presetPath) \(blue)")
            XCTAssertGreaterThan(try XCTUnwrap(white.min()), 40, "\(presetPath) \(white)")
            for x in [80, 1520] {
                XCTAssertEqual(averageColor(pixels, x: x, y: 480), [0, 0, 0], presetPath)
            }
        }
    }

    func testPresetsAreGroupedByFolder() {
        let groups = ShaderManager.groupedByFolder(["crt/a.slangp", "crt/presets/4K/b.slangp", "crt/z.slangp", "root.slangp"])
        XCTAssertEqual(groups.map(\.folder), ["", "crt", "crt/presets/4K"])
        XCTAssertEqual(groups.map(\.presetPaths), [["root.slangp"], ["crt/a.slangp", "crt/z.slangp"], ["crt/presets/4K/b.slangp"]])
    }

    func testShaderFillsViewWithoutAspectRatio() throws {
        let view = DisplayView(virtualMachine: TownsVirtualMachine(), shaders: try load("handheld/lcd3x.slangp"))
        view.maintainsAspectRatio = false
        let pixels = try render([try makeImage(width: 640, height: 480)], with: view)
        XCTAssertGreaterThan(averageColor(pixels, x: 80, y: 240)[0], 40)
    }

    /// 비율이 같은 해상도로 바뀐 뒤의 화면이 처음부터 그 해상도였던 화면과 같아야 한다.
    func testResolutionChangeWithSameAspectRatio() throws {
        let presetPath = "pixel-art-scaling/sharp-bilinear-2x-prescale.slangp"
        let large = try makeImage(width: 1024, height: 768)
        let small = try makeImage(width: 321, height: 241)
        let smallAspect = try makeImage(width: 642, height: 482)
        let changed = DisplayView(virtualMachine: TownsVirtualMachine(), shaders: try load(presetPath))
        let fresh = DisplayView(virtualMachine: TownsVirtualMachine(), shaders: try load(presetPath))
        XCTAssertEqual(try render([large, smallAspect, small], with: changed), try render([small], with: fresh))
    }

    /// 이전 프레임을 쓰는 셰이더도 색이 바뀌지 않아야 한다.
    func testHistoryShaderReceivesCompatibleFormat() throws {
        let source = """
        #version 450
        layout(std140, set = 0, binding = 0) uniform UBO { mat4 MVP; } global;
        #pragma stage vertex
        layout(location = 0) in vec4 Position;
        layout(location = 1) in vec2 TexCoord;
        layout(location = 0) out vec2 vTexCoord;
        void main() { gl_Position = global.MVP * Position; vTexCoord = TexCoord; }
        #pragma stage fragment
        layout(location = 0) in vec2 vTexCoord;
        layout(location = 0) out vec4 FragColor;
        layout(set = 0, binding = 2) uniform sampler2D Source;
        layout(set = 0, binding = 3) uniform sampler2D OriginalHistory1;
        void main() { FragColor = 0.5 * (texture(Source, vTexCoord) + texture(OriginalHistory1, vTexCoord)); }
        """
        try source.write(to: directory.appending(path: "history pass.slang"), atomically: true, encoding: .utf8)
        let presetURL = directory.appending(path: "history.slangp")
        try "shaders = 1\nshader0 = \"history pass.slang\"\nscale_type0 = viewport\n".write(to: presetURL, atomically: true, encoding: .utf8)

        let filterChain = try ShaderManager.makeFilterChain(presetURL: presetURL)
        let shaders = ShaderManager(userDefaults: userDefaults, filterChain: filterChain)
        let image = try makeImage(width: 640, height: 480)
        let pixels = try render([image, image, image], with: DisplayView(virtualMachine: TownsVirtualMachine(), shaders: shaders))
        let red = averageColor(pixels, x: 480, y: 240)
        XCTAssertTrue(red[0] > 240 && red[1] < 10 && red[2] < 10, "\(red)")
    }

    /// 실패한 프리셋은 저장하지 않고, 기존 필터로 그려야 한다.
    func testFailureFallsBackAndIsNotSaved() throws {
        let shaders = try load("crt/crt-lottes.slangp")
        XCTAssertTrue(shaders.isActive)
        shaders.presetPath = "missing.slangp"
        waitUntilLoaded(shaders)
        XCTAssertFalse(shaders.isActive)
        XCTAssertNotNil(shaders.errorMessage)

        let restored = ShaderManager(userDefaults: userDefaults)
        XCTAssertEqual(restored.presetPath, "crt/crt-lottes.slangp")
        waitUntilLoaded(restored)
        XCTAssertTrue(restored.isActive)
        restored.presetPath = ""
        XCTAssertFalse(restored.isActive)
        XCTAssertEqual(ShaderManager(userDefaults: userDefaults).presetPath, "")
    }

    /// 연달아 고르면 마지막에 고른 프리셋만 남고, 읽는 중에 끄면 꺼진 채로 있어야 한다.
    func testLastOfRapidSelectionsWins() throws {
        let shaders = ShaderManager(userDefaults: userDefaults)
        for presetPath in ["crt/crt-royale.slangp", "missing.slangp", "crt/crt-geom.slangp", "handheld/lcd3x.slangp"] {
            shaders.presetPath = presetPath
        }
        waitUntilLoaded(shaders)
        XCTAssertTrue(shaders.isActive)
        XCTAssertNil(shaders.errorMessage)
        XCTAssertEqual(ShaderManager(userDefaults: userDefaults).presetPath, "handheld/lcd3x.slangp")

        shaders.presetPath = "crt/crt-geom.slangp"
        shaders.presetPath = ""
        RunLoop.main.run(until: .now + 1)
        XCTAssertFalse(shaders.isActive)
        XCTAssertFalse(shaders.isLoading)
    }

    func testPresetNormalization() throws {
        let baseDirectory = directory.appending(path: "base")
        try FileManager.default.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
        try """
        shaders = 1 # comment
        shader0 = "sub dir\\pass.slang"
        filter_linear0 = 1
        textures = "MASK;LUT"
        MASK = mask.png
        LUT = lut.png
        MASK_linear = "0"
        1invalid = 3
        GAMMA = 2.4
        """.write(to: baseDirectory.appending(path: "base.slangp"), atomically: true, encoding: .utf8)
        let url = directory.appending(path: "child.slangp")
        try "#reference \"base/base.slangp\"\n// comment\nGAMMA = \"1.8\"\nLUT = \"own.png\"\n"
            .write(to: url, atomically: true, encoding: .utf8)
        let root = directory.standardizedFileURL.absoluteString
        XCTAssertEqual(try ShaderPreset.normalizedText(contentsOf: url).components(separatedBy: "\n"), [
            "GAMMA = \"1.8\"",
            "LUT = \"\(root)own.png\"",
            "MASK = \"\(root)base/mask.png\"",
            "MASK_linear = \"false\"",
            "filter_linear0 = \"true\"",
            "shader0 = \"\(root)base/sub%20dir/pass.slang\"",
            "shaders = \"1\"",
            "textures = \"MASK;LUT\""
        ])
    }
}
