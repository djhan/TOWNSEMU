import Combine
import Foundation
import Metal
import OpenEmuShaders

/// 셰이더 프리셋을 찾아 컴파일하고 게스트 화면에 적용한다.
///
/// 선택한 프리셋은 프로필이 아니라 `UserDefaults` 에 저장하므로 모든 프로필에 함께 적용된다.
final class ShaderManager: ObservableObject {
    private static let defaultsKey = "ShaderPreset"
    static let bundledDirectoryURL = Bundle(for: ShaderManager.self).resourceURL!.appending(path: "shaders")
    /// 사용자가 프리셋을 추가하는 폴더. 같은 이름의 기본 프리셋보다 우선한다.
    static let userDirectoryURL = URL.applicationSupportDirectory.appending(path: "Tsugaru/shaders")

    /// `shaders` 폴더 기준의 프리셋 경로. 비어 있으면 셰이더를 쓰지 않는다.
    @Published var presetPath: String {
        didSet {
            if presetPath != oldValue {
                load()
            }
        }
    }
    @Published private(set) var presetPaths: [String] = []
    @Published private(set) var isLoading = false
    @Published private(set) var errorMessage: String?

    private let userDefaults: UserDefaults
    private let loadingQueue = DispatchQueue(label: "djhan.tsugaru.shader", qos: .userInitiated)
    /// 마지막으로 요청한 컴파일 작업.
    private var loadingWork: DispatchWorkItem?
    private var filterChain: FilterChain?

    /// 셰이더로 그릴 수 있는지 여부. 읽는 중이거나 실패했으면 `false` 일 수 있다.
    var isActive: Bool { filterChain != nil }

    /// - Parameters:
    ///   - userDefaults: 선택한 프리셋을 저장할 곳.
    ///   - filterChain: 프리셋 대신 처음부터 사용할 셰이더. 테스트에서 쓴다.
    init(userDefaults: UserDefaults = .standard, filterChain: FilterChain? = nil) {
        self.userDefaults = userDefaults
        self.filterChain = filterChain
        presetPath = userDefaults.string(forKey: Self.defaultsKey) ?? ""
        if !presetPath.isEmpty {
            load()
        }
    }

    // MARK: - 프리셋

    /// 기본 폴더와 사용자 폴더에서 프리셋 목록을 다시 읽는다.
    func reloadPresetPaths() {
        let paths = Self.presetPaths(in: Self.bundledDirectoryURL) + Self.presetPaths(in: Self.userDirectoryURL)
        presetPaths = Set(paths).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// 폴더와 하위 폴더에 있는 모든 `.slangp` 의 상대 경로.
    static func presetPaths(in directory: URL) -> [String] {
        let paths = FileManager.default.enumerator(atPath: directory.path)?.compactMap { $0 as? String } ?? []
        return paths.filter { $0.lowercased().hasSuffix(".slangp") }
    }

    /// 프리셋을 들어 있는 폴더별로 묶는다. 폴더에 없는 프리셋은 `folder` 가 비어 있는 첫 묶음이 된다.
    static func groupedByFolder(_ presetPaths: [String]) -> [(folder: String, presetPaths: [String])] {
        return Dictionary(grouping: presetPaths) { ($0 as NSString).deletingLastPathComponent }
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { (folder: $0.key, presetPaths: $0.value) }
    }

    /// 컴파일하는 동안 화면이 멈추지 않도록 다른 스레드에서 읽고, 끝나면 교체한다.
    private func load() {
        errorMessage = nil
        // 연달아 고르면 아직 시작하지 않은 이전 컴파일은 건너뛴다.
        loadingWork?.cancel()
        guard !presetPath.isEmpty else {
            filterChain = nil
            isLoading = false
            userDefaults.removeObject(forKey: Self.defaultsKey)
            return
        }
        isLoading = true
        let work = DispatchWorkItem { [weak self, presetPath] in
            let result = Result { try Self.makeFilterChain(presetPath: presetPath) }
            DispatchQueue.main.async {
                self?.didLoad(result, presetPath: presetPath)
            }
        }
        loadingWork = work
        loadingQueue.async(execute: work)
    }

    /// 컴파일 결과를 적용한다. 실패하면 셰이더 없이 그리고 `errorMessage` 를 표시한다.
    private func didLoad(_ result: Result<FilterChain, Error>, presetPath: String) {
        // 읽는 동안 다른 프리셋을 골랐으면 버린다.
        guard presetPath == self.presetPath else {
            return
        }
        isLoading = false
        switch result {
        case .success(let filterChain):
            self.filterChain = filterChain
            // 문제가 있는 프리셋 때문에 앱을 열 때마다 실패하지 않도록 성공한 뒤에 저장한다.
            userDefaults.set(presetPath, forKey: Self.defaultsKey)
        case .failure(let error):
            filterChain = nil
            errorMessage = error.localizedDescription
        }
    }

    private static func makeFilterChain(presetPath: String) throws -> FilterChain {
        guard let url = [userDirectoryURL, bundledDirectoryURL].map({ $0.appending(path: presetPath) })
            .first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: presetPath])
        }
        return try makeFilterChain(presetURL: url)
    }

    /// 프리셋을 컴파일한다. 처음에는 오래 걸릴 수 있으며, 중간 결과는 캐시 폴더에 남는다.
    static func makeFilterChain(presetURL: URL) throws -> FilterChain {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw CocoaError(.featureUnsupported)
        }
        let normalizedURL = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).slangp")
        try ShaderPreset.normalizedText(contentsOf: presetURL).write(to: normalizedURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: normalizedURL) }

        let options = ShaderCompilerOptions()
        // OpenEmuShaders 가 Metal 4 의 언어 버전을 모르므로 지원하는 버전을 지정한다.
        options.languageVersion = .version2_4
        options.cacheDir = .cachesDirectory.appending(path: "djhan.tsugaru/shaders")
        let filterChain = try FilterChain(device: device)
        try filterChain.setShader(fromURL: normalizedURL, options: options)
        // 480 줄 화면을 인터레이스로 오인해 화면이 떨리지 않게 한다.
        for name in ["interlace_detect", "interlace_detect_toggle"] {
            filterChain.setValue(0, forParameterName: name)
        }
        return filterChain
    }

    // MARK: - 렌더링

    /// 셰이더를 적용해 그린다.
    ///
    /// 셰이더의 매개변수 버퍼는 하나뿐이므로 이전 커맨드 버퍼가 끝난 뒤에 호출해야 한다.
    ///
    /// - Parameter source: `bgra8Unorm` 텍스처. 이전 프레임을 쓰는 셰이더는 다른 형식을 복사하지 못한다.
    /// - Returns: 적용할 셰이더가 없어 아무것도 그리지 않았으면 `false`.
    func render(source: MTLTexture,
                maintainsAspectRatio: Bool,
                commandBuffer: MTLCommandBuffer,
                pass: MTLRenderPassDescriptor) -> Bool {
        guard let filterChain, let target = pass.colorAttachments[0].texture else {
            return false
        }
        let size = CGSize(width: source.width, height: source.height)
        let targetSize = CGSize(width: target.width, height: target.height)
        filterChain.setSourceRect(CGRect(origin: .zero, size: size), aspect: maintainsAspectRatio ? size : targetSize)
        filterChain.drawableSize = targetSize
        filterChain.render(sourceTexture: source, commandBuffer: commandBuffer, renderPassDescriptor: pass)
        return true
    }
}
