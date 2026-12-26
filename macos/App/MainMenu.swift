import AppKit

/// 메인 메뉴 구성.
///
/// 가상 머신을 멈추지 않고 메뉴를 열 수 있으며, 선택 표시는 항상 가상 머신의 현재 상태를 따른다.
extension AppDelegate {
    private var state: TownsMachineState { virtualMachine.machineState }

    func makeMainMenu() -> NSMenu {
        let menus = [
            makeApplicationMenu(), makeFileMenu(), makeEditMenu(), makeSystemMenu(), makeCDMenu(),
            makeFloppyMenu(), makeHardDiskMenu(), makeDevicesMenu(), makeSoundMenu(),
            makeAutomationMenu(), makeViewMenu(), makeWindowMenu(), makeHelpMenu()
        ]
        return NSMenu(items: menus.map { .submenu($0.title, menu: $0) })
    }

    // MARK: - 항목 생성

    /// 실행 중에만 쓸 수 있는 항목.
    private func runningItem(_ title: String,
                             key: String = "",
                             modifiers: NSEvent.ModifierFlags = .command,
                             isAvailable: @escaping (TownsMachineState) -> Bool = { _ in true },
                             isChecked: @escaping (TownsMachineState) -> Bool = { _ in false },
                             handler: @escaping () -> Void) -> NSMenuItem {
        return ActionMenuItem(title,
                              key: key,
                              modifiers: modifiers,
                              isAvailable: { [unowned self] in virtualMachine.isRunning && isAvailable(state) },
                              isChecked: { [unowned self] in virtualMachine.isRunning && isChecked(state) },
                              handler: handler)
    }

    /// 코어의 텍스트 명령을 보내는 항목.
    ///
    /// ```swift
    /// // 실행 중인 가상 머신과 프로필을 함께 바꾼다.
    /// commandItem("16MHz", "FREQ 16", updateSettings: { [unowned self] in settings.cpuFrequency = 16 })
    /// ```
    ///
    /// - Parameters:
    ///   - commands: 차례로 보낼 명령.
    ///   - updateSettings: 명령을 보낸 뒤 호출된다. 프로필에도 있는 값이면 여기에서 함께 바꾼다.
    private func commandItem(_ title: String,
                             _ commands: String...,
                             isAvailable: @escaping (TownsMachineState) -> Bool = { _ in true },
                             isChecked: @escaping (TownsMachineState) -> Bool = { _ in false },
                             updateSettings: @escaping () -> Void = {}) -> NSMenuItem {
        return runningItem(title, isAvailable: isAvailable, isChecked: isChecked) { [unowned self] in
            commands.forEach(virtualMachine.sendCommand)
            updateSettings()
        }
    }

    /// 드라이브에 들어 있는 이미지의 이름을 보여 주는, 선택할 수 없는 항목.
    ///
    /// - Parameters:
    ///   - emptyTitle: 드라이브가 비어 있을 때의 제목.
    ///   - imageName: 이미지의 파일 이름. 비어 있으면 `nil` 을 돌려준다.
    private func diskNameItem(_ emptyTitle: String, imageName: @escaping () -> String?) -> NSMenuItem {
        return ActionMenuItem(emptyTitle, isAvailable: { false }, currentTitle: { imageName() ?? emptyTitle }, handler: {})
    }

    /// - Returns: 경로의 파일 이름. 경로가 비어 있으면 `nil`.
    private func fileName(from path: String) -> String? {
        return path.isEmpty ? nil : (path as NSString).lastPathComponent
    }

    // MARK: - 메뉴

    private func makeApplicationMenu() -> NSMenu {
        let hideOthers = NSMenuItem(title: String(localized: "Hide Others"),
                                    action: #selector(NSApplication.hideOtherApplications(_:)),
                                    keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        return NSMenu(title: "Tsugaru", items: [
            ActionMenuItem(String(localized: "About Tsugaru")) {
                NSApp.orderFrontStandardAboutPanel(options: [
                    .credits: NSAttributedString(string: "FM TOWNS Emulator Tsugaru\nDeveloped by CaptainYS\nhttp://www.ysflight.com",
                                                 attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                                                              .foregroundColor: NSColor.labelColor])
                ])
            },
            .separator(),
            ActionMenuItem(String(localized: "Settings…"), key: ",") { [unowned self] in showSettings() },
            .separator(),
            NSMenuItem(title: String(localized: "Hide Tsugaru"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"),
            hideOthers,
            NSMenuItem(title: String(localized: "Show All"),
                       action: #selector(NSApplication.unhideAllApplications(_:)),
                       keyEquivalent: ""),
            .separator(),
            NSMenuItem(title: String(localized: "Quit Tsugaru"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        ])
    }

    private func makeFileMenu() -> NSMenu {
        let isStopped = { [unowned self] in !virtualMachine.isRunning }
        let recentItem = NSMenuItem.submenu(String(localized: "Open Recent"), [])
        recentItem.submenu?.delegate = self
        return NSMenu(title: String(localized: "File"), items: [
            ActionMenuItem(String(localized: "Open Profile…"), key: "o", isAvailable: isStopped) { [unowned self] in chooseProfile() },
            recentItem,
            ActionMenuItem(String(localized: "Reload Default Profile"), isAvailable: isStopped) { [unowned self] in
                replaceProfile(with: Self.defaultProfileURL)
            },
            .separator(),
            ActionMenuItem(String(localized: "Save Profile"), key: "s") { [unowned self] in saveProfile() },
            ActionMenuItem(String(localized: "Save Profile As…"), key: "s", modifiers: [.command, .shift]) { [unowned self] in
                saveProfileAs()
            },
            ActionMenuItem(String(localized: "Save as Default Profile…")) { [unowned self] in saveProfileAsDefault() },
            ActionMenuItem(String(localized: "Make Paths Relative to Profile Folder"),
                           isAvailable: { [unowned self] in settings.document.fileURL != nil },
                           handler: { [unowned self] in settings.makePathsRelativeToProfile() }),
            .separator(),
            .submenu(String(localized: "New"), [1232, 1440, 640, 720].map { kilobytes in
                ActionMenuItem(String(localized: "\(String(kilobytes))KB Floppy Disk Image…")) { [unowned self] in
                    createFloppyImage(kilobytes: kilobytes)
                }
            } + [
                ActionMenuItem(String(localized: "Hard Disk Image…")) { [unowned self] in createHardDiskImage() },
                .separator(),
                ActionMenuItem(String(localized: "Default Key Mapping File…")) { [unowned self] in createKeyMappingFile() }
            ]),
            .separator(),
            ActionMenuItem(String(localized: "Clear CMOS RAM…"), isAvailable: isStopped) { [unowned self] in clearCMOS() }
        ])
    }

    /// 설정 화면의 입력란에서 쓰는 표준 편집 명령.
    private func makeEditMenu() -> NSMenu {
        return NSMenu(title: String(localized: "Edit"), items: [
            NSMenuItem(title: String(localized: "Undo"), action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: String(localized: "Redo"), action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: String(localized: "Cut"), action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: String(localized: "Copy"), action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: String(localized: "Paste"), action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: String(localized: "Select All"), action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        ])
    }

    /// 시스템 메뉴의 아래쪽에 넣는 상태 저장/불러오기 항목.
    private func makeStateItems() -> [NSMenuItem] {
        let hasLastState: (TownsMachineState) -> Bool = { [unowned self] _ in lastStateURL != nil }
        /// 메모리 슬롯 0–7 의 항목을 만든다. `commands` 는 슬롯 번호로 보낼 코어 명령을 돌려준다.
        func slotItems(isAvailable: @escaping (TownsMachineState, Int) -> Bool, commands: @escaping (Int) -> [String]) -> [NSMenuItem] {
            return (0..<8).map { slot in
                runningItem(String(localized: "Slot \(slot)"), isAvailable: { isAvailable($0, slot) }) { [unowned self] in
                    commands(slot).forEach(virtualMachine.sendCommand)
                }
            }
        }
        let isSaved: (TownsMachineState, Int) -> Bool = { $0.memorySlotMask & (1 << $1) != 0 }
        return [
            runningItem(String(localized: "Save System State…")) { [unowned self] in saveMachineState() },
            runningItem(String(localized: "Load System State…")) { [unowned self] in loadMachineState(pauses: false) },
            runningItem(String(localized: "Load System State and Pause…")) { [unowned self] in loadMachineState(pauses: true) },
            .separator(),
            runningItem(String(localized: "Load Last System State"), isAvailable: hasLastState) { [unowned self] in
                loadLastMachineState(pauses: false)
            },
            runningItem(String(localized: "Load Last System State and Pause"), isAvailable: hasLastState) { [unowned self] in
                loadLastMachineState(pauses: true)
            },
            .separator(),
            .submenu(String(localized: "Save System State to Memory"),
                     slotItems(isAvailable: { _, _ in true }, commands: { ["SAVESTATEM \($0)"] })),
            .submenu(String(localized: "Load System State from Memory"),
                     slotItems(isAvailable: isSaved, commands: { ["LOADSTATEM \($0)"] })),
            .submenu(String(localized: "Load System State from Memory and Pause"),
                     slotItems(isAvailable: isSaved, commands: { ["LOADSTATEM \($0)", "PAUSE"] }))
        ]
    }

    private func makeSystemMenu() -> NSMenu {
        let bootKeys: [(title: String, key: String)] = [
            (String(localized: "Internal CD"), "CD"), ("FD0", "F0"), ("FD1", "F1"), ("FD2", "F2"), ("FD3", "F3"),
            ("SCSI ID 0", "H0"), ("SCSI ID 1", "H1"), ("SCSI ID 2", "H2"), ("SCSI ID 3", "H3"), ("SCSI ID 4", "H4"),
            (String(localized: "IC Memory Card"), "ICM"),
            (String(localized: "Debug Mode"), "DEBUG"),
            (String(localized: "Internal CD (by Pad A)"), "PADA"),
            (String(localized: "FD0 (by Pad B)"), "PADB"),
            (String(localized: "Boot Menu"), "PADAB")
        ]
        let keyboardModes: [(title: String, command: String)] = [
            (String(localized: "Direct (for Gaming)"), "DIRECT"),
            (String(localized: "Translation 1 (for Typing on an English Keyboard, ESC→ESC+BREAK)"), "TRANS1"),
            (String(localized: "Translation 2 (for Typing on an English Keyboard, ESC→ESC)"), "TRANS2"),
            (String(localized: "Translation 3 (for Typing on an English Keyboard, ESC→BREAK)"), "TRANS3")
        ]
        return NSMenu(title: String(localized: "System"), items: [
            ActionMenuItem(String(localized: "Start Virtual Machine"), key: "r",
                           isAvailable: { [unowned self] in !virtualMachine.isRunning },
                           handler: { [unowned self] in startVirtualMachine() }),
            runningItem(String(localized: "Pause"), key: "p", isChecked: { $0.isPaused }) { [unowned self] in
                virtualMachine.sendCommand(state.isPaused ? "RUN" : "PAUSE")
            },
            commandItem(String(localized: "Reset Virtual Machine"), "RESET"),
            .submenu(String(localized: "Reboot Virtual Machine From"), bootKeys.map { commandItem($0.title, "RESET \($0.key)") }),
            // `RESET` 은 바뀐 설정을 읽지 않으므로, 설정을 적용하는 재시작을 따로 둔다.
            runningItem(String(localized: "Power Off and Restart…"), key: "\u{8}", modifiers: [.command, .option]) { [unowned self] in
                confirmRestart()
            },
            runningItem(String(localized: "Power Off…")) { [unowned self] in confirmPowerOff() },
            .separator(),
            .submenu(String(localized: "CPU Frequency"), [1, 5, 8, 12, 16, 25, 33, 50, 66].map { megahertz in
                commandItem("\(megahertz)MHz", "FREQ \(megahertz)",
                            isChecked: { $0.cpuFrequency == megahertz },
                            updateSettings: { [unowned self] in settings.cpuFrequency = megahertz })
            }),
            .submenu(String(localized: "Keyboard Mode"), keyboardModes.enumerated().map { index, mode in
                commandItem(mode.title, "KEYBOARD \(mode.command)",
                            isChecked: { $0.keyboardMode == index },
                            updateSettings: { [unowned self] in settings.keyboardMode = mode.command })
            }),
            .separator(),
            runningItem(String(localized: "Save Screenshot…")) { [unowned self] in saveScreenshot() },
            commandItem(String(localized: "Print Time Balance to Console"), "PRI TIMEBALANCE"),
            .separator()
        ] + makeStateItems())
    }

    /// 디스크 이름은 실행 중에는 드라이브에 들어 있는 이미지, 정지 중에는 설정에 지정한 이미지를 보여 준다.
    private func makeCDMenu() -> NSMenu {
        return NSMenu(title: String(localized: "CD-ROM"), items: [
            diskNameItem(String(localized: "No Disc")) { [unowned self] in
                virtualMachine.isRunning ? virtualMachine.cdImageURL?.lastPathComponent : fileName(from: settings.cdPath)
            },
            .separator(),
            runningItem(String(localized: "Select CD Image…")) { [unowned self] in insertCD() },
            commandItem(String(localized: "Open and Close CD Drive"), "CDOPENCLOSE"),
            runningItem(String(localized: "Eject"), isAvailable: { $0.cdInserted }) { [unowned self] in ejectCD() },
            .separator(),
            commandItem(String(localized: "Stop CD Audio"), "CDDASTOP")
        ])
    }

    private func makeFloppyMenu() -> NSMenu {
        return NSMenu(title: "FDD", items: (0..<2).map { drive in
            .submenu(String(localized: "FDD \(drive)"), makeFloppyItems(drive: drive))
        })
    }

    /// 플로피 드라이브 하나의 항목. 디스크 이름은 CD-ROM 메뉴와 같은 방식으로 보여 준다.
    ///
    /// - Parameter drive: 드라이브 번호. 0 또는 1.
    private func makeFloppyItems(drive: Int) -> [NSMenuItem] {
        let bit = UInt8(1 << drive)
        let isInserted: (TownsMachineState) -> Bool = { $0.floppyInsertedMask & bit != 0 }
        return [
            diskNameItem(String(localized: "Empty")) { [unowned self] in
                virtualMachine.isRunning
                    ? virtualMachine.floppyImageURL(atDrive: drive)?.lastPathComponent
                    : fileName(from: settings.floppyPaths[drive])
            },
            .separator(),
            runningItem(String(localized: "Select Floppy Disk Image…")) { [unowned self] in insertFloppy(drive: drive) },
            runningItem(String(localized: "Eject"), isAvailable: isInserted) { [unowned self] in ejectFloppy(drive: drive) },
            .separator(),
            runningItem(String(localized: "Write Protect"),
                        isAvailable: isInserted,
                        isChecked: { $0.floppyWriteProtectedMask & bit != 0 }) { [unowned self] in
                setFloppyProtected(state.floppyWriteProtectedMask & bit == 0, drive: drive)
            }
        ]
    }

    /// 실행 중에는 바꿀 수 없는 장치이므로, 드라이브가 아니라 설정에 지정한 이미지를 보여 준다.
    private func makeHardDiskMenu() -> NSMenu {
        return NSMenu(title: "HDD", items: settings.hardDiskPaths.indices.map { device in
            .submenu(String(localized: "SCSI ID \(device)"), [
                diskNameItem(String(localized: "Empty")) { [unowned self] in fileName(from: settings.hardDiskPaths[device]) },
                .separator(),
                ActionMenuItem(String(localized: "Select Hard Disk Image…")) { [unowned self] in selectHardDisk(device: device) },
                ActionMenuItem(String(localized: "Eject"),
                               isAvailable: { [unowned self] in !settings.hardDiskPaths[device].isEmpty },
                               handler: { [unowned self] in setHardDiskPath("", device: device) })
            ])
        })
    }

    private func makeDevicesMenu() -> NSMenu {
        let ports = (0..<2).map { port in
            NSMenuItem.submenu(String(localized: "Game Port \(port)"), GamePortDevice.groups.enumerated().flatMap { index, group in
                (index == 0 ? [] : [.separator()]) + group.map { device in
                    commandItem(device.title, "GAMEPORT \(port) \(device.identifier)", isChecked: { [unowned self] _ in
                        virtualMachine.gamePortDevice(at: port) == device.identifier
                    }, updateSettings: { [unowned self] in
                        settings.gamePortDevices[port] = device.identifier
                    })
                }
            })
        }
        let speeds: [(title: String, interval: Int)] = [
            (String(localized: "None"), 0),
            (String(localized: "8 Shots per Second"), 125),
            (String(localized: "12 Shots per Second"), 83),
            (String(localized: "16 Shots per Second"), 63)
        ]
        let autoShot = (0..<2).map { port in
            NSMenuItem.submenu(String(localized: "Game Port \(port)"), (0..<Self.autoShotButtonCount).map { button in
                .submenu(String(localized: "Button \(button)"), speeds.map { speed in
                    commandItem(speed.title, "AUTOSHOT \(port) \(button) \(speed.interval)", isChecked: { state in
                        withUnsafeBytes(of: state.autoShotIntervals) {
                            $0.bindMemory(to: Int32.self)[port * 8 + button] == speed.interval
                        }
                    })
                })
            })
        }
        let mouseCapture = runningItem(String(localized: "Mouse Capture"),
                                       key: "m",
                                       modifiers: [.command, .option],
                                       isChecked: { [unowned self] _ in windowController.isMouseCaptured }) { [unowned self] in
            windowController.toggleMouseCapture()
        }
        return NSMenu(title: String(localized: "Devices"),
                      items: [mouseCapture, .separator()] + ports + [.separator(), .submenu(String(localized: "Auto Shot"), autoShot)])
    }

    private func makeSoundMenu() -> NSMenu {
        return NSMenu(title: String(localized: "Sound"), items: [
            runningItem(String(localized: "Select WAV File for PCM Sampling…")) { [unowned self] in selectSamplingWAV() },
            .separator(),
            commandItem(String(localized: "Start WAV Capture"), "STARTFMPCMREC", isAvailable: { !$0.capturesWAV }),
            commandItem(String(localized: "Stop WAV Capture"), "ENDFMPCMREC", isAvailable: { $0.capturesWAV }),
            runningItem(String(localized: "Save Captured WAV…")) { [unowned self] in saveCapturedWAV() },
            .separator(),
            commandItem(String(localized: "Start VGM Capture"), "STARTVGMREC", isAvailable: { !$0.capturesVGM }),
            commandItem(String(localized: "Stop VGM Capture"), "ENDVGMREC", isAvailable: { $0.capturesVGM }),
            runningItem(String(localized: "Save Captured VGM…")) { [unowned self] in saveCapturedVGM() }
        ])
    }

    private func makeAutomationMenu() -> NSMenu {
        return NSMenu(title: String(localized: "Automation"), items: [
            commandItem(String(localized: "Begin Recording"), "ENA EVENTLOG", isAvailable: { !$0.recordsEvents }),
            commandItem(String(localized: "End Recording"), "DIS EVENTLOG", isAvailable: { $0.recordsEvents }),
            commandItem(String(localized: "Make Repeat"), "DIS EVENTLOG", "MAKEREPEATEVENTLOG"),
            .separator(),
            commandItem(String(localized: "Play Back"), "DIS EVENTLOG", "PLAYEVT", isAvailable: { !$0.playsEvents }),
            commandItem(String(localized: "Stop Playback"), "STOPEVT", isAvailable: { $0.playsEvents }),
            .separator(),
            runningItem(String(localized: "Save Recording…")) { [unowned self] in saveEventLog() },
            runningItem(String(localized: "Open Recording…")) { [unowned self] in openEventLog() }
        ])
    }

    private func makeViewMenu() -> NSMenu {
        let fullScreenItem = NSMenuItem(title: String(localized: "Enter Full Screen"),
                                        action: #selector(NSWindow.toggleFullScreen(_:)),
                                        keyEquivalent: "f")
        fullScreenItem.keyEquivalentModifierMask = [.control, .command]
        return NSMenu(title: String(localized: "View"), items: [fullScreenItem])
    }

    private func makeWindowMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Window"), items: [
            NSMenuItem(title: String(localized: "Close"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"),
            NSMenuItem(title: String(localized: "Minimize"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"),
            NSMenuItem(title: String(localized: "Zoom"), action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        ])
        NSApp.windowsMenu = menu
        return menu
    }

    private func makeHelpMenu() -> NSMenu {
        let menu = NSMenu(title: String(localized: "Help"), items: [
            ActionMenuItem(String(localized: "Show Tip")) { [unowned self] in showTip() }
        ])
        NSApp.helpMenu = menu
        return menu
    }

    /// 연사를 설정할 수 있는 버튼 수. `TownsMachineState.autoShotIntervals` 의 배열 구조와 같아야 한다.
    private static let autoShotButtonCount = 8
}

// MARK: - 최근 프로필

extension AppDelegate: NSMenuDelegate {
    /// "최근 항목 열기" 를 열 때마다 목록을 새로 만든다.
    func menuNeedsUpdate(_ menu: NSMenu) {
        let isStopped = { [unowned self] in !virtualMachine.isRunning }
        let recentURLs = NSDocumentController.shared.recentDocumentURLs
        menu.items = recentURLs.map { url in
            ActionMenuItem(url.lastPathComponent, isAvailable: isStopped) { [unowned self] in replaceProfile(with: url) }
        }
        if !recentURLs.isEmpty {
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem(String(localized: "Clear Menu"), isAvailable: { !recentURLs.isEmpty }) {
            NSDocumentController.shared.clearRecentDocuments(nil)
        })
    }
}

private extension NSMenuItem {
    static func submenu(_ title: String, menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }
}
