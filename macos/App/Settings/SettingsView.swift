import SwiftUI

/// 설정 화면의 항목 묶음.
enum SettingsPane: CaseIterable, Identifiable {
    case machine, display, disks, hardDisks, gamePorts, keyboard, hotKeys, flightStick
    case sound, application, sharedFolders, network, advanced

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .machine: "Machine"
        case .display: "Display"
        case .disks: "CD and Floppy Disks"
        case .hardDisks: "SCSI Hard Disks"
        case .gamePorts: "Game Ports"
        case .keyboard: "Keyboard"
        case .hotKeys: "Hot Keys"
        case .flightStick: "Flight Stick"
        case .sound: "Sound"
        case .application: "Game Support"
        case .sharedFolders: "Shared Folders"
        case .network: "Network"
        case .advanced: "Advanced"
        }
    }

    var symbolName: String {
        switch self {
        case .machine: "desktopcomputer"
        case .display: "display"
        case .disks: "opticaldisc"
        case .hardDisks: "internaldrive"
        case .gamePorts: "gamecontroller"
        case .keyboard: "keyboard"
        case .hotKeys: "command"
        case .flightStick: "airplane"
        case .sound: "speaker.wave.2"
        case .application: "puzzlepiece.extension"
        case .sharedFolders: "folder"
        case .network: "network"
        case .advanced: "gearshape.2"
        }
    }
}

/// 설정 창의 내용. 왼쪽에서 묶음을 고르고, 아래에서 가상 머신을 시작하거나 다시 시작한다.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel
    let shaders: ShaderManager
    let synthesizer: SC55Synthesizer
    @State var pane = SettingsPane.machine
    let start: () -> Void

    var body: some View {
        NavigationSplitView {
            List(SettingsPane.allCases, selection: Binding($pane)) { pane in
                Label(pane.title, systemImage: pane.symbolName)
            }
            .navigationSplitViewColumnWidth(210)
        } detail: {
            VStack(spacing: 0) {
                Form { SettingsPaneContent(model: model, shaders: shaders, synthesizer: synthesizer, pane: pane) }
                    .formStyle(.grouped)
                Divider()
                footer
            }
            .navigationTitle(pane.title)
            .navigationSubtitle(Text(verbatim: model.profileName))
        }
    }

    private var footer: some View {
        VStack(alignment: .leading) {
            if model.isMachineRunning {
                Text("""
                The shader and SC-55 settings apply immediately. Other changes apply only after you power off and start again. \
                Resetting or rebooting does not apply them.
                """)
                    .foregroundStyle(.secondary)
            }
            HStack {
                Toggle("Start automatically when this profile is opened", isOn: $model.startsAutomatically)
                Spacer()
                Button(model.isMachineRunning ? "Power Off and Restart…" : "Start", action: start)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding()
    }
}

/// 선택한 묶음의 입력 항목.
struct SettingsPaneContent: View {
    @ObservedObject var model: SettingsModel
    let shaders: ShaderManager
    let synthesizer: SC55Synthesizer
    let pane: SettingsPane

    var body: some View {
        switch pane {
        case .machine: machine
        case .display: display
        case .disks: disks
        case .hardDisks: hardDisks
        case .gamePorts: gamePorts
        case .keyboard: keyboard
        case .hotKeys: hotKeys
        case .flightStick: flightStick
        case .sound: sound
        case .application: application
        case .sharedFolders: sharedFolders
        case .network: network
        case .advanced: advanced
        }
    }

    @ViewBuilder private var machine: some View {
        Section {
            PathField(title: "ROM Folder", path: $model.romPath, kind: .folder, prompt: "~/Documents/Tsugaru_TOWNS/bios")
            PathField(title: "CMOS File",
                      path: $model.cmosPath,
                      kind: .destination(name: "CMOS.DAT", extensions: ["dat", "bin"]),
                      prompt: "~/Documents/Tsugaru_TOWNS/CMOS.DAT")
        } footer: {
            Text("Leave a path blank to use the default location.")
        }
        Section {
            OptionPicker("Model", selection: $model.model, options: SettingsOption.models)
            IntegerField("Memory (MB)", value: $model.memoryMegabytes, in: 1...64)
            Picker("Windows Accelerator Card", selection: $model.acceleratorCard) {
                Text("None").tag(TownsAcceleratorCard.none)
                Text(verbatim: "FMT-3631 (Power 9000)").tag(TownsAcceleratorCard.FMT3631)
                Text(verbatim: "FMT-3632 (Power 9100)").tag(TownsAcceleratorCard.FMT3632)
            }
            OptionPicker("Boot From", selection: $model.bootKey, options: SettingsOption.bootKeys)
        }
        Section {
            IntegerField("CPU Speed (MHz)", value: $model.cpuFrequency, in: 1...200)
            Toggle("80387 FPU", isOn: $model.usesFPU)
            Toggle("Pretend to Be an 80386DX (for TownsOS V2.1 L10 etc.)", isOn: $model.pretends386DX)
            Toggle("High-Fidelity CPU", isOn: $model.usesHighFidelityCPU)
        } header: {
            Text("CPU")
        } footer: {
            Text("""
            Too high a speed slows the virtual machine down. Windows 3.1, Windows 95, Linux and OSASK need the high-fidelity CPU, \
            which is slower. TownsOS, DOS 6 and most games do not.
            """)
        }
    }

    @ViewBuilder private var display: some View {
        Section {
            Picker("Window", selection: $model.windowMode) {
                Text("Normal").tag(TownsWindowMode.normal.rawValue)
                Text("Maximized").tag(TownsWindowMode.maximized.rawValue)
                Text("Full Screen").tag(TownsWindowMode.fullScreen.rawValue)
                Text("Specified Size").tag(TownsWindowMode.specifiedSize.rawValue)
            }
            if model.windowMode == TownsWindowMode.specifiedSize.rawValue {
                IntegerField("Width", value: $model.windowWidth, in: 64...8192)
                IntegerField("Height", value: $model.windowHeight, in: 64...8192)
            }
            IntegerField("Scale (%)", value: $model.scaling, in: 50...1000)
            Toggle("Keep the Window Size and Fit the Image to It", isOn: $model.fitsImageToWindow)
            Toggle("Maintain Aspect Ratio", isOn: $model.maintainsAspectRatio)
        }
        Section {
            Toggle("Scan Lines (15 kHz Screen Modes Only)", isOn: $model.showsScanLines)
            Toggle("Damper Wire Lines", isOn: $model.showsDamperWire)
        }
        ShaderSection(shaders: shaders)
    }

    @ViewBuilder private var disks: some View {
        Section("CD-ROM") {
            PathField(title: "CD Image", path: $model.cdPath, kind: .file(AppDelegate.cdExtensions), isEjectable: true)
            Picker("Speed", selection: $model.cdSpeed) {
                Text("Default").tag(0)
                ForEach(1...max(8, model.cdSpeed), id: \.self) { Text(verbatim: "\($0)x").tag($0) }
            }
        }
        Section("Floppy Disks") {
            PathField(title: "FD0", path: $model.floppyPaths[0], kind: .file(AppDelegate.floppyExtensions), isEjectable: true)
            Toggle("Write-Protect FD0", isOn: $model.protectsFloppy0)
            PathField(title: "FD1", path: $model.floppyPaths[1], kind: .file(AppDelegate.floppyExtensions), isEjectable: true)
            Toggle("Write-Protect FD1", isOn: $model.protectsFloppy1)
        }
        Section {
            PathField(title: "System State", path: $model.startupStatePath, kind: .file(["TState"]))
        } footer: {
            Text("The virtual machine starts from this saved state. Leave it blank to start normally.")
        }
    }

    @ViewBuilder private var hardDisks: some View {
        Section {
            ForEach(model.hardDiskPaths.indices, id: \.self) { device in
                PathField(title: "SCSI ID \(device)",
                          path: $model.hardDiskPaths[device],
                          kind: .file(AppDelegate.hardDiskExtensions),
                          isEjectable: true)
            }
        }
        Section {
            Toggle("Fast SCSI", isOn: $model.usesFastSCSI)
        } footer: {
            Text("Hard disks work faster, but some software may not be compatible.")
        }
    }

    @ViewBuilder private var gamePorts: some View {
        ForEach(0..<2) { port in
            Section("Game Port \(port)") {
                OptionPicker("Device", selection: $model.gamePortDevices[port], options: SettingsOption.gamePortDevices)
                ForEach(0..<2) { button in
                    IntegerField("Maximum Hold Time of Button \(button) (ms)",
                                 value: $model.buttonHoldTimes[port * 2 + button],
                                 in: 0...2000)
                }
            }
        }
        Section {
        } footer: {
            Text("""
            Some games select an unwanted menu item unless the button is released quickly. The button is released automatically \
            after the maximum hold time. 0 means no limit.
            """)
        }
        Section {
            Slider(value: Binding(get: { Double(model.mouseIntegrationSpeed) }, set: { model.mouseIntegrationSpeed = Int($0) }),
                   in: 32...256) {
                Text("Speed")
            } minimumValueLabel: {
                Text("Slow")
            } maximumValueLabel: {
                Text("Fast")
            }
            Toggle("Consider VRAM Offset (Not Saved in the Profile)", isOn: $model.considersVRAMOffset)
            Toggle("Send Only the Movement (Try This if the Cursor Does Not Move)", isOn: $model.usesDifferentialMouse)
            IntegerField("Minimum X", value: $model.mouseMinimumX, in: 0...4095)
            IntegerField("Minimum Y", value: $model.mouseMinimumY, in: 0...4095)
            IntegerField("Maximum X", value: $model.mouseMaximumX, in: 0...4095)
            IntegerField("Maximum Y", value: $model.mouseMaximumY, in: 0...4095)
        } header: {
            Text("Mouse Integration")
        } footer: {
            Text("Try a slower speed if the mouse cursor jumps around.")
        }
    }

    @ViewBuilder private var keyboard: some View {
        Section {
            OptionPicker("Keyboard Mode", selection: $model.keyboardMode, options: SettingsOption.keyboardModes)
            PathField(title: "Key Mapping File", path: $model.keyMappingPath, kind: .file(["txt"]))
        } footer: {
            Text("Choose File > New > Default Key Mapping File to create a template.")
        }
        Section {
            ForEach(model.virtualKeys.indices, id: \.self) { row in
                // 한 행에 선택 목록을 여러 개 두면 폼이 이름표 폭을 늘리므로 이름표를 따로 그린다.
                LabeledContent("Key \(row + 1)") {
                    HStack {
                        OptionPicker("Key \(row + 1)", selection: $model.virtualKeys[row].key, options: SettingsOption.townsKeys)
                        Text("Controller").accessibilityHidden(true)
                        NumberPicker("Controller", selection: $model.virtualKeys[row].controller, count: 8)
                        Text("Button").accessibilityHidden(true)
                        NumberPicker("Button", selection: $model.virtualKeys[row].button, count: 16)
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        } header: {
            Text("Keys on Controller Buttons")
        }
    }

    @ViewBuilder private var hotKeys: some View {
        Section {
            OptionPicker("Pause and Resume", selection: $model.pauseKey, options: SettingsOption.hostKeys)
            ForEach(model.hostShortcutRows.indices, id: \.self) { row in
                HStack {
                    OptionPicker("Key \(row + 1)", selection: $model.hostShortcutRows[row].key, options: SettingsOption.shortcutKeys)
                    Toggle(isOn: $model.hostShortcutRows[row].usesControl) { Text(verbatim: "Ctrl") }
                        .toggleStyle(.checkbox)
                    Toggle(isOn: $model.hostShortcutRows[row].usesShift) { Text(verbatim: "Shift") }
                        .toggleStyle(.checkbox)
                    OptionPicker("Action", selection: $model.hostShortcutRows[row].command, options: SettingsOption.shortcutCommands)
                        .labelsHidden()
                }
            }
        }
        Section {
            PathField(title: "Quick Screenshot Folder", path: $model.quickScreenshotFolder, kind: .folder)
            PathField(title: "Quick State File",
                      path: $model.quickStatePath,
                      kind: .destination(name: "quick.TState", extensions: ["TState"]))
        }
    }

    @ViewBuilder private var flightStick: some View {
        Section {
            Toggle("Control the Mouse with a Flight Stick", isOn: $model.usesFlightStickMouse)
            Group {
                NumberPicker("Controller", selection: $model.flightStickController, count: 8)
                IntegerField("Center X", value: $model.flightStickCenterX, in: 0...4095)
                IntegerField("Center Y", value: $model.flightStickCenterY, in: 0...4095)
                IntegerField("Scale X", value: $model.flightStickScaleX, in: -4096...4096)
                IntegerField("Scale Y", value: $model.flightStickScaleY, in: -4096...4096)
                IntegerField("Dead Zone (%)", value: $model.flightStickDeadZonePercent, in: 0...100)
            }
            .disabled(!model.usesFlightStickMouse)
            LabeledContent("Recommended Settings") {
                Menu("Apply") {
                    Button("Wing Commander") { applyFlightStickPreset(centerY: 135, application: "WINGCOMMANDER1") }
                    Button("Wing Commander II") { applyFlightStickPreset(centerY: 135, application: "WINGCOMMANDER2") }
                    Button("Strike Commander") { applyFlightStickPreset(centerY: 200, application: "STRIKECOMMANDER") }
                }
                .fixedSize()
            }
        } footer: {
            Text("""
            Lets you fly with a flight stick in games that are controlled by mouse, such as Wing Commander and Strike Commander. \
            Also choose the game in Game Support if it does not read the mouse through TBIOS.
            """)
        }
        Section {
            Toggle("Use the Throttle for Strike Commander and Wing Commander", isOn: $model.usesThrottle)
            Group {
                NumberPicker("Controller", selection: $model.throttleController, count: 8)
                NumberPicker("Axis", selection: $model.throttleAxis, count: 8)
            }
            .disabled(!model.usesThrottle)
        } footer: {
            Text("The throttle position is sent as the keys 1 to 9 and 0.")
        }
    }

    /// 게임별 권장값을 채운다.
    ///
    /// - Parameter application: 함께 선택할 게임의 코어 이름.
    private func applyFlightStickPreset(centerY: Int, application: String) {
        model.usesFlightStickMouse = true
        model.flightStickCenterX = 320
        model.flightStickCenterY = centerY
        model.flightStickScaleX = 400
        model.flightStickScaleY = 300
        model.application = application
    }

    @ViewBuilder private var sound: some View {
        Section {
            VolumeSlider(title: "FM Volume", volume: $model.fmVolume)
            VolumeSlider(title: "PCM Volume", volume: $model.pcmVolume)
            Toggle("Maximum Double Buffering", isOn: $model.usesMaximumSoundBuffer)
        }
        Section {
            NumberPicker("MIDI Cards", selection: $model.midiCardCount, count: 5)
        } footer: {
            Text("Some games do not work when a MIDI card is installed.")
        }
        SynthesizerSection(synthesizer: synthesizer, midiCardCount: $model.midiCardCount)
    }

    @ViewBuilder private var application: some View {
        Section {
            OptionPicker("Game", selection: $model.application, options: SettingsOption.applications)
        } footer: {
            Text(verbatim: SettingsOption.applicationNotes[model.application] ?? "")
        }
    }

    @ViewBuilder private var sharedFolders: some View {
        Section {
            ForEach(model.sharedFolderRows.indices, id: \.self) { row in
                PathField(title: "Folder \(row + 1)", path: $model.sharedFolderRows[row], kind: .folder, isEjectable: true)
            }
        } footer: {
            Text("""
            Run TGDRV.COM from the utility disk (TsugaruUtil.D77) in the virtual machine to see these folders as drives. \
            Software in the virtual machine can change the files in them. Towns MENU V1.1 cannot show the drives.
            """)
        }
    }

    @ViewBuilder private var network: some View {
        Section {
            TextField("Forward RS-232C To", text: $model.serialForwardingAddress, prompt: Text(verbatim: "192.168.0.10:23"))
            Toggle("LAN Card (Ratoc REX-3586, Experimental)", isOn: $model.usesLANCard)
        } footer: {
            Text("""
            Nothing is encrypted, and the operating systems of the FM TOWNS do not meet today's security standards. \
            Never send sensitive or personal information. Turning off shared folders is recommended while the LAN card is in use. \
            The LAN state is not included in saved system states.
            """)
        }
    }

    @ViewBuilder private var advanced: some View {
        Section {
            Toggle("Catch Up with Real Time (Turn Off for Chase H.Q.)", isOn: $model.catchesUpRealTime)
        }
        Section {
            IntegerField("X", value: $model.screenshotCropX, in: 0...4095)
            IntegerField("Y", value: $model.screenshotCropY, in: 0...4095)
            IntegerField("Width", value: $model.screenshotCropWidth, in: 0...4096)
            IntegerField("Height", value: $model.screenshotCropHeight, in: 0...4096)
        } header: {
            Text("Screenshot Area")
        } footer: {
            Text("The whole screen is saved if the width or height is 0.")
        }
        Section {
            TextField("X", text: $model.mapExpressionX, prompt: Text(verbatim: "WORD:0x7082F4"))
            TextField("Y", text: $model.mapExpressionY, prompt: Text(verbatim: "WORD:0x7082F6"))
        } header: {
            Text("Map Location")
        } footer: {
            Text("""
            If you know the physical memory address of the map coordinates, they are added to the file names of quick screenshots. \
            WORD:0x7082F4 reads a word at that address.
            """)
        }
    }
}
