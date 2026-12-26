import SwiftUI
import UniformTypeIdentifiers

/// 코어 이름으로 고르는 선택 목록. 목록에 없는 값이 프로필에 있으면 그대로 보여 준다.
struct OptionPicker: View {
    let title: LocalizedStringKey
    @Binding var selection: String
    let options: [SettingsOption]

    init(_ title: LocalizedStringKey, selection: Binding<String>, options: [SettingsOption]) {
        self.title = title
        _selection = selection
        self.options = options
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options) { Text(verbatim: $0.title).tag($0.id) }
            if !options.contains(where: { $0.id == selection }) {
                Text(verbatim: selection).tag(selection)
            }
        }
    }
}

/// 범위를 벗어난 값은 가장 가까운 값으로 바꾸는 정수 입력란.
struct IntegerField: View {
    let title: LocalizedStringKey
    @Binding var value: Int
    let range: ClosedRange<Int>

    init(_ title: LocalizedStringKey, value: Binding<Int>, in range: ClosedRange<Int>) {
        self.title = title
        _value = value
        self.range = range
    }

    var body: some View {
        TextField(title,
                  value: Binding(get: { value }, set: { value = min(max($0, range.lowerBound), range.upperBound) }),
                  format: .number.grouping(.never))
    }
}

/// 직접 입력하거나 패널에서 고르는 경로.
struct PathField: View {
    enum Kind {
        case file([String])
        case folder
        /// 아직 없는 파일도 지정할 수 있다.
        case destination(name: String, extensions: [String])
    }

    let title: LocalizedStringKey
    @Binding var path: String
    let kind: Kind
    var prompt = String(localized: "None")
    /// 디스크 이미지나 공유 폴더처럼 드라이브에서 꺼낼 수 있는 경로인지 여부.
    var isEjectable = false
    /// 패널에서 이미 지정된 경로를 다시 골랐을 때 호출된다.
    var onChooseSamePath: () -> Void = {}

    var body: some View {
        LabeledContent(title) {
            HStack {
                TextField(title, text: $path, prompt: Text(verbatim: prompt))
                    .labelsHidden()
                    .truncationMode(.head)
                    .help(path)
                Button("Choose…", action: choose)
                    .accessibilityHint(Text(title))
                if isEjectable {
                    Button("Eject", systemImage: "eject.fill") { path = "" }
                        .labelStyle(.iconOnly)
                        .help("Eject")
                        .disabled(path.isEmpty)
                        .accessibilityHint(Text(title))
                }
            }
        }
    }

    private func choose() {
        let panel: NSSavePanel
        switch kind {
        case .file(let extensions):
            panel = NSOpenPanel()
            panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
        case .folder:
            let openPanel = NSOpenPanel()
            openPanel.canChooseFiles = false
            openPanel.canChooseDirectories = true
            openPanel.canCreateDirectories = true
            panel = openPanel
        case .destination(let name, let extensions):
            panel = NSSavePanel()
            panel.nameFieldStringValue = path.isEmpty ? name : URL(filePath: path).lastPathComponent
            panel.allowedContentTypes = extensions.compactMap { UTType(filenameExtension: $0) }
            panel.message = String(localized: "Choosing an existing file does not change it now.")
        }
        // `${profiledir}` 같은 이름이 들어 있으면 패널의 마지막 폴더를 쓴다.
        if path.hasPrefix("/") {
            panel.directoryURL = URL(filePath: path).deletingLastPathComponent()
        }
        if panel.runModal() == .OK, let url = panel.url {
            if url.path == path {
                onChooseSamePath()
            } else {
                path = url.path
            }
        }
    }
}

/// 기본값으로 되돌릴 수 있는 음량 조절.
struct VolumeSlider: View {
    let title: LocalizedStringKey
    @Binding var volume: Int
    var maximum = 8192
    var defaultVolume = TownsProfileDocument.defaultVolume

    var body: some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { Double(volume) }, set: { volume = Int($0) }), in: 0...Double(maximum)) { Text(title) }
                    .labelsHidden()
                Text(verbatim: "\(volume)")
                    .monospacedDigit()
                    .frame(width: 44, alignment: .trailing)
                Button("Default") { volume = defaultVolume }
            }
        }
    }
}

/// 0 부터 시작하는 번호 선택 목록.
struct NumberPicker: View {
    let title: LocalizedStringKey
    @Binding var selection: Int
    let count: Int

    init(_ title: LocalizedStringKey, selection: Binding<Int>, count: Int) {
        self.title = title
        _selection = selection
        self.count = count
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(0..<max(count, selection + 1), id: \.self) { Text(verbatim: "\($0)").tag($0) }
        }
    }
}

/// 설정 항목 아래에 표시하는 오류나 주의 사항.
struct ErrorLabel: View {
    let message: String

    var body: some View {
        Label {
            Text(verbatim: message).lineLimit(6).textSelection(.enabled)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
        }
    }
}

/// 바로 적용되는 SC-55 음원 설정.
struct SynthesizerSection: View {
    @ObservedObject var synthesizer: SC55Synthesizer
    /// 현재 프로필의 MIDI 카드 수. 음원 설정과 달리 프로필마다 다르다.
    @Binding var midiCardCount: Int

    var body: some View {
        Section {
            PathField(title: "SC-55 ROM Folder", path: $synthesizer.romFolderPath, kind: .folder,
                      onChooseSamePath: synthesizer.confirmCurrentFolder)
            if let errorMessage = synthesizer.errorMessage {
                ErrorLabel(message: errorMessage)
            }
            // MIDI 카드가 있으면 동작하지 않는 게임이 있으므로 자동으로 바꾸지 않고 알리기만 한다.
            if synthesizer.hasValidROMs, midiCardCount == 0 {
                HStack {
                    ErrorLabel(message: String(localized: "No MIDI card is installed, so the SC-55 cannot be used."))
                    Spacer()
                    Button("Install 1 MIDI Card") { midiCardCount = 1 }
                }
            }
            VolumeSlider(title: "SC-55 Volume", volume: $synthesizer.volume, maximum: 100, defaultVolume: 100)
        } footer: {
            Text("""
            To play MIDI music, install at least one MIDI card and choose a folder that contains the SC-55 mk1 ROM files: \
            sc55_rom1.bin, sc55_rom2.bin and sc55_waverom1.bin to sc55_waverom3.bin. \
            These settings apply immediately and to every profile.
            """)
        }
    }
}

/// 화면에 바로 적용되는 셰이더 선택 항목.
struct ShaderSection: View {
    @ObservedObject var shaders: ShaderManager

    var body: some View {
        Section {
            LabeledContent {
                Menu {
                    Toggle("None", isOn: isSelected(""))
                    ForEach(ShaderManager.groupedByFolder(shaders.presetPaths), id: \.folder) { group in
                        if group.folder.isEmpty {
                            presetItems(group.presetPaths)
                        } else {
                            Menu { presetItems(group.presetPaths) } label: { Text(verbatim: group.folder) }
                        }
                    }
                } label: {
                    if shaders.presetPath.isEmpty {
                        Text("None")
                    } else {
                        Text(verbatim: (shaders.presetPath as NSString).deletingPathExtension)
                    }
                }
                .fixedSize()
            } label: {
                HStack {
                    Text("Shader")
                    if shaders.isLoading {
                        ProgressView().controlSize(.small)
                    }
                }
            }
            if let errorMessage = shaders.errorMessage {
                ErrorLabel(message: errorMessage)
            }
            Button("Open Shader Folder", action: openUserDirectory)
        } footer: {
            Text("""
            The shader applies immediately and to every profile. To add shaders, copy RetroArch Slang presets (.slangp) \
            and the files they use into the shader folder.
            """)
        }
        .onAppear(perform: shaders.reloadPresetPaths)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            shaders.reloadPresetPaths()
        }
    }

    private func presetItems(_ presetPaths: [String]) -> some View {
        ForEach(presetPaths, id: \.self) { presetPath in
            Toggle(isOn: isSelected(presetPath)) {
                Text(verbatim: URL(filePath: presetPath).deletingPathExtension().lastPathComponent)
            }
        }
    }

    /// 선택한 프리셋에만 체크 표시를 한다. 이미 선택한 항목을 다시 골라도 해제하지 않는다.
    private func isSelected(_ presetPath: String) -> Binding<Bool> {
        return Binding(get: { shaders.presetPath == presetPath }, set: { _ in shaders.presetPath = presetPath })
    }

    /// 셰이더 폴더가 없으면 만든 뒤 Finder 에서 연다.
    private func openUserDirectory() {
        let url = ShaderManager.userDirectoryURL
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            NSWorkspace.shared.open(url)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
