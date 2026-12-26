# Tsugaru-MacOS 메인 메뉴 동기화 · FDD 통합 · SC-55 MIDI 카드 보완 개발안 (Claude 위임용)

> 이 문서를 참고하여 **구현 → 빌드/단위 테스트 → 자체 코드 리뷰** 순서로 진행한다.
> 코드 리뷰에서 문제가 발견되면 수정 후 다시 빌드 및 테스트를 수행한다.

## 0. 배경 및 목표

메인 메뉴 전수 점검과 SC-55 설정 동작 확인에서 파악된 아래 3가지 항목을 개선한다.

1. **작업 A — 메인 메뉴 ↔ 설정 모델 동기화 보완**: `settings` 모델에 대응 항목이 있는데도 코어 명령만 전송하고 설정을 갱신하지 않는 3개 메뉴 그룹(`CPU Frequency`, `Keyboard Mode`, `Game Port 0 / 1`)을 동기화하고, VM 정지 중에도 `CD-ROM`/`FDD` 메뉴 상단에 설정된 이미지 파일명이 표시되도록 `HDD` 메뉴와 일관화한다.
2. **작업 B — `FD0`, `FD1` 메뉴를 `FDD` 메뉴로 통합**: 최상위 메뉴 바의 `FD0`, `FD1`을 제거하고 단일 `FDD` 메뉴(`CD-ROM | FDD | HDD`) 하위에 `FDD 0`, `FDD 1` 서브메뉴를 배치한다.
3. **작업 C — SC-55 ↔ MIDI 카드 갯수 안내 및 보완**: 유효한 SC-55 ROM이 설정되어 있는데 현재 프로필의 `MIDI Cards`가 `0`인 경우 설정 창 `Sound` 탭에 안내 문구와 원클릭 설치 버튼을 표시하고, 이미 지정된 것과 같은 폴더를 `Choose…`로 다시 선택했을 때도 `midiCardCount == 0`이면 `1`로 올려주도록 보완한다.

### 코딩 및 프로젝트 규칙 (필수 준수)
- **K&R 스타일**(여는 중괄호는 같은 줄), 의미가 명확한 식별자 사용.
- Swift/ObjC++ 신규·수정 심볼에 **Xcode 마크다운 문서 주석**(한국어, `- Parameters:`, `- Returns:`, 필요 시 예제) 작성.
- 새 메서드 추가 전 기존 `extension` / 클래스에 유사 기능이 있는지 먼저 확인하고 재사용.
- **로컬라이제이션 필수**: UI 문자열을 추가·수정하면 반드시 `macos/Resources/Localizable.xcstrings`에 `ko`, `ja` 번역을 모두 추가한다(`SettingsTests.testEveryStringIsTranslated`가 모든 문자열의 `ko`/`ja` 번역과 포맷 자리표시자 일치를 검증함).
- `SettingsTests.testEveryPaneRenders`도 통과해야 한다.
- 작업 시 현재 Xcode에서 실행 중인 `Tsugaru` 프로세스나 기본 DerivedData를 방해하지 않는다.
- 기존 `docs/fix-plan.md`는 이전 작업 이력이므로 수정하지 않는다.

---

## 1. 작업 A: 메인 메뉴 ↔ 설정 모델 동기화 보완

### 1-1. 전수 점검 결과 요약
- **미동기화 메뉴(수정 대상)**:
  1. `System > CPU Frequency` (`FREQ` 명령만 전송, `settings.cpuFrequency` 미갱신)
  2. `System > Keyboard Mode` (`KEYBOARD` 명령만 전송, `settings.keyboardMode` 미갱신)
  3. `Devices > Game Port 0 / 1` (`GAMEPORT` 명령만 전송, `settings.gamePortDevices[port]` 미갱신)
- **표시 불일치(수정 대상)**:
  - `CD-ROM`, `FDD` 메뉴의 상단 이미지 이름(`diskNameItem`)이 `virtualMachine`만 조회하므로 VM 정지 중에는 설정에 경로가 있어도 `"No Disc"` / `"Empty"`로 표시됨 (`HDD` 메뉴는 `settings.hardDiskPaths`를 표시 중).
- **이미 동기화됨 / 런타임 전용(변경 불필요)**:
  - `CD-ROM`(Select/Eject), `FD0/FD1`(Select/Eject/Write Protect), `HDD`(Select/Eject) 동작 자체는 `settings`와 동기화됨.
  - `System`(Start/Pause/Reset/Reboot From/Power Off/State/Screenshot), `Devices > Mouse Capture`, `Devices > Auto Shot`, `Sound`, `Automation`, `View`, `Window`, `Help`는 프로필 설정과 1:1 대응하지 않는 런타임 동작 또는 전역 옵션(`TsugaruOptions.txt`).

### 1-2. 구현 명세
- **대상 파일**: `macos/App/MainMenu.swift`
- **변경 내용**:
  1. `commandItem`을 그대로 재사용하거나, 코어 명령 전송 뒤 설정을 갱신하는 클로저를 받을 수 있도록 최소 변경한다(예: `commandItem`에 선택적 `after: (() -> Void)? = nil` 파라미터 또는 `runningItem` 활용).
  2. `System > CPU Frequency`: `FREQ \(megahertz)` 전송과 함께 `settings.cpuFrequency = megahertz` 반영.
  3. `System > Keyboard Mode`:
     - `keyboardModes` 배열에 `"DIRECT"`, `"TRANS1"`, `"TRANS2"`, `"TRANS3"`이 이미 들어 있으므로, `KEYBOARD \(mode.command)` 전송과 함께 `settings.keyboardMode = mode.command` 반영.
  4. `Devices > Game Port 0 / 1`: `GAMEPORT \(port) \(device.identifier)` 전송과 함께 `settings.gamePortDevices[port] = device.identifier` 반영.
  5. `CD-ROM` 및 `FDD` 메뉴의 `diskNameItem`:
     - 경로에서 파일명을 꺼내는 중복을 없애기 위해 작은 헬퍼(예: `fileName(from path: String) -> String?` — 빈 문자열이면 `nil`, 아니면 `(path as NSString).lastPathComponent`)를 둔다.
     - `CD-ROM`: VM 실행 중에는 `virtualMachine.cdImageURL?.lastPathComponent`, 정지 중에는 `fileName(from: settings.cdPath)`를 반환.
     - `FDD`: VM 실행 중에는 `virtualMachine.floppyImageURL(atDrive: drive)?.lastPathComponent`, 정지 중에는 `fileName(from: settings.floppyPaths[drive])`를 반환.
     - `HDD`: 기존 `settings.hardDiskPaths[device]` 표시도 같은 `fileName(from:)` 헬퍼를 재사용.

---

## 2. 작업 B: `FD0`, `FD1` 메뉴를 `FDD` 메뉴로 통합

### 2-1. 구현 명세
- **대상 파일**:
  - `macos/App/MainMenu.swift`
  - `macos/Resources/Localizable.xcstrings`
  - `macos/Tests/MainMenuTests.swift`
- **변경 내용**:
  1. `MainMenu.swift`:
     - `makeMainMenu()`의 `makeFloppyMenu(drive: 0), makeFloppyMenu(drive: 1)`를 단일 `makeFloppyMenu()`로 교체한다. 메뉴 바 순서는 **`CD-ROM | FDD | HDD`**를 유지한다.
     - `makeFloppyMenu()`는 제목이 `"FDD"`인 `NSMenu`를 반환하며, `HDD` 메뉴의 `SCSI ID 0~6` 패턴과 동일하게 `(0..<2)`로 **`FDD 0`**, **`FDD 1`** 서브메뉴(`String(localized: "FDD \(drive)")`)를 배치한다.
     - 각 `FDD \(drive)` 서브메뉴 항목 구성은 기존과 동일하게 유지한다:
       - 상단 비활성 이미지 이름 항목 (`"Empty"` 또는 파일명)
       - 구분선
       - `"Select Floppy Disk Image…"`
       - `"Eject"`
       - 구분선
       - `"Write Protect"`
     - `System > Reboot Virtual Machine From` 안의 부팅 키 제목(`"FD0"`, `"FD1"`, `"FD2"`, `"FD3"`)은 **변경하지 않는다**.
  2. `Localizable.xcstrings`:
     - `"FDD %lld"` 키를 추가하고 `ko`, `ja` 번역을 모두 `"FDD %lld"`로 등록한다.
     - `"FDD"`는 `"HDD"`와 동일하게 영문 리터럴을 쓰며, 만약 `String(localized: "FDD")`로 감쌀 경우 `"FDD"` 키의 `ko`, `ja` 번역도 함께 등록한다.
  3. `MainMenuTests.swift`:
     - 기존 `"FD0"`, `"FD1"` 최상위 메뉴 경로를 `("FDD", "FDD 0", ...)`, `("FDD", "FDD 1", ...)`로 갱신한다.
     - `testRebootItems`의 `"FD0"~"FD3"` 단언은 그대로 유지한다.

---

## 3. 작업 C: SC-55 ↔ MIDI 카드 갯수 안내 및 보완

### 3-1. 현상 및 원인
- SC-55 ROM 폴더는 앱 전역(`UserDefaults`)에 저장되지만 MIDI 카드 갯수(`MIDICARD`)는 프로필(`.Tsugaru`)별로 저장된다.
- 현재 `SC55Synthesizer.romFolderPath`의 `didSet`이 `romFolderPath != oldValue`일 때만 `loadROMs(isNewFolder: true)`를 호출해 `folderChangeHandler`를 실행한다.
- 따라서 아래와 같은 경우 SC-55 ROM이 유효하게 설정되어 있어도 `MIDI Cards`가 `0`으로 남아 있다:
  1. 이전에 SC-55 폴더를 지정한 뒤 프로필을 저장하지 않고 앱을 다시 실행한 경우.
  2. 이미 지정된 것과 같은 폴더를 `Choose…`로 다시 선택한 경우.
  3. `MIDICARD 0`인 다른 프로필을 새로 연 경우.
- 일부 게임은 MIDI 카드가 설치되어 있으면 오동작할 수 있으므로, 앱 시작 시 저장된 프로필의 `MIDICARD 0`을 자동으로 덮어쓰지는 않는다.

### 3-2. 구현 명세
- **대상 파일**:
  - `macos/Sound/SC55Synthesizer.swift`
  - `macos/App/Settings/SettingsFields.swift`
  - `macos/App/Settings/SettingsView.swift`
  - `macos/Resources/Localizable.xcstrings`
- **변경 내용**:
  1. `SC55Synthesizer.swift`:
     - `@Published private(set) var hasValidROMs = false`를 추가한다.
     - `loadROMs(isNewFolder:)`에서 경로가 비어 있으면 메인 스레드(또는 `didSet`)에서 즉시 `hasValidROMs = false`로 내린다.
     - ROM 읽기 결과가 돌아오면 메인 스레드에서 `guard path == romFolderPath else { return }` 확인 후 `.success`이면 `hasValidROMs = true`, `.failure`이면 `hasValidROMs = false`로 갱신한다.
     - `func confirmCurrentFolder()` 메서드를 추가한다(또는 동등한 이름):
       - 이미 설정된 폴더를 사용자가 `Choose…`로 다시 선택했을 때 호출한다.
       - `worker.async`에서 현재 `roms`가 `.success`인지 확인하고, 성공 상태이면 메인 스레드에서 `folderChangeHandler?()`를 호출한다.
       - **주의**: 저장된 폴더를 앱 시작 시 자동 재로드할 때(`loadROMs(isNewFolder: false)`)는 여전히 `folderChangeHandler`를 호출하지 않아야 한다(`SC55SynthesizerTests.testFolderChangeIsReportedOnlyForNewValidFolder` 의도 유지).
  2. `SettingsFields.swift`:
     - `PathField`에 선택적 콜백 `var onChooseSamePath: (() -> Void)? = nil`(또는 `onChoose: ((URL) -> Void)?`)을 추가한다. `Choose…` 패널에서 `.OK`로 선택된 `url.path`가 기존 `path`와 동일할 때에도 호출될 수 있게 한다.
     - `SynthesizerSection`에 `@Binding var midiCardCount: Int`를 추가한다.
     - `SC-55 ROM Folder`의 `PathField`에서 같은 폴더를 다시 선택한 경우 `synthesizer.confirmCurrentFolder()`를 호출한다.
     - `synthesizer.hasValidROMs && midiCardCount == 0`일 때 `ErrorLabel` 또는 `LabeledContent`/안내 뷰로 다음을 표시한다:
       - 안내 문구: 예) `No MIDI card is installed, so the SC-55 cannot be used.`
       - 원클릭 버튼: 예) `Install 1 MIDI Card` — 클릭 시 `midiCardCount = 1`로 설정한다.
  3. `SettingsView.swift`:
     - `sound` 섹션의 `SynthesizerSection(synthesizer: synthesizer)` 호출부를 `SynthesizerSection(synthesizer: synthesizer, midiCardCount: $model.midiCardCount)`로 갱신한다.
  4. `Localizable.xcstrings`:
     - 새로 추가한 안내 문구와 버튼 제목 키의 `ko`, `ja` 번역을 모두 추가한다.

---

## 4. 테스트 및 검증 계획

### 4-1. 단위 테스트 추가/수정
1. **`macos/Tests/MainMenuTests.swift`**:
   - 플로피 메뉴 경로를 `("FDD", "FDD 0", ...)`, `("FDD", "FDD 1", ...)`로 갱신한다.
   - `FDD` 최상위 메뉴가 단일 항목으로 존재하고 하위 메뉴 제목이 `["FDD 0", "FDD 1"]`인지, 메뉴 바에 `"FD0"` / `"FD1"` 최상위 메뉴가 더 이상 없는지 검증한다.
   - `System > CPU Frequency`, `System > Keyboard Mode`, `Devices > Game Port 0`, `Devices > Game Port 1` 선택 시 코어 상태와 `application.settings`(`cpuFrequency`, `keyboardMode`, `gamePortDevices`)가 함께 갱신되는지 검증한다.
   - VM 정지 중에도 `settings.cdPath`와 `settings.floppyPaths[0/1]`이 비어 있지 않으면 `CD-ROM`, `FDD > FDD 0/1` 상단 비활성 항목에 해당 파일명이 표시되는지 검증한다.
2. **`macos/Tests/SC55SynthesizerTests.swift`**:
   - 유효한 ROM 폴더 설정 시 `hasValidROMs`가 `true`가 되고, 잘못된 폴더나 빈 경로에서는 `false`가 되는지 검증한다.
   - `confirmCurrentFolder()` 호출 시 유효한 ROM이면 `folderChangeHandler`가 호출되고, 무효한 ROM이나 빈 경로면 호출되지 않는지 검증한다.
   - 기존 `testFolderChangeIsReportedOnlyForNewValidFolder`가 그대로 통과하는지 검증한다(저장된 폴더 자동 복원 시 `folderChangeHandler` 미호출).
3. **`macos/Tests/SettingsTests.swift`**:
   - `testEveryStringIsTranslated` 통과 확인(모든 신규 문자열 `ko`/`ja` 번역 및 포맷 자리표시자 일치).
   - `testEveryPaneRenders` 통과 확인(`Sound` 탭 렌더링 정상).

### 4-2. 빌드 및 테스트 실행 명령
> **주의**: 사용자가 Xcode에서 `Tsugaru`를 실행 중일 수 있으므로, 기존 Xcode DerivedData를 덮어쓰지 않도록 별도 `-derivedDataPath`로 테스트를 실행한다.

```bash
xcodebuild test \
  -project Tsugaru.xcodeproj \
  -scheme Tsugaru \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/tsugaru-test-derived
```

### 4-3. 수동 실기 검증 시나리오 (사용자 확인 항목)
1. 메뉴 바가 `CD-ROM | FDD | HDD`로 표시되고 `FDD` 안에 `FDD 0`, `FDD 1` 서브메뉴가 있는지 확인한다.
2. VM 실행 중 `System > CPU Frequency`, `System > Keyboard Mode`, `Devices > Game Port 0/1`을 변경한 뒤 설정 창(`⌘,`)에 즉시 반영되고, `Power Off and Restart…` 후에도 유지되는지 확인한다.
3. VM 정지 상태에서 설정 창에 지정한 CD/FD 이미지 파일명이 `CD-ROM` / `FDD > FDD 0·1` 상단 항목에 표시되는지 확인한다.
4. `Sound` 설정에서 SC-55 ROM이 이미 지정되어 있고 `MIDI Cards`가 `0`일 때 안내 문구와 `Install 1 MIDI Card` 버튼이 보이며, 버튼 클릭 또는 같은 폴더 재선택으로 `1`로 바뀌는지 확인한다.

---

## 5. 코드 리뷰 체크리스트 (Claude 자체 리뷰 기준)

구현 및 테스트 완료 후 아래 항목을 전수 점검하고 문제가 발견되면 수정 후 재테스트한다.

- [ ] **설정 동기화 일관성**: `CPU Frequency`, `Keyboard Mode`, `Game Port 0/1` 변경 시 코어 명령 전송과 `settings` 갱신이 모두 수행되며, `MainMenu`의 `CD-ROM`/`FDD`/`HDD` 상단 이미지명 표시가 정지 중·실행 중 모두 일관되게 동작하는가?
- [ ] **메뉴 경로 및 기존 동작 회귀 방지**: 최상위 메뉴에서 `FD0`/`FD1`이 제거되고 `FDD > FDD 0/1`로 정리되었으며, `System > Reboot Virtual Machine From`의 `"FD0"~"FD3"`은 그대로 유지되는가?
- [ ] **SC-55 상태 관리 및 스레드 안전성**: `hasValidROMs`는 항상 메인 스레드에서만 갱신되며, 비동기 로드 중 다른 폴더로 바꿨을 때(`path != romFolderPath`) 이전 결과를 버리는가? `confirmCurrentFolder()`가 `worker`에서 `roms`를 안전하게 읽고 메인 스레드에서 콜백을 호출하는가?
- [ ] **자동 복원 동작 보존**: 앱 시작 시 저장된 프로필의 `MIDICARD 0`을 자동으로 덮어쓰지 않으며, `testFolderChangeIsReportedOnlyForNewValidFolder`의 기존 계약을 깨뜨리지 않는가?
- [ ] **로컬라이제이션 및 코딩 규칙**: 신규 UI 문자열이 모두 `Localizable.xcstrings`에 `ko`/`ja`로 번역되어 있고, K&R 스타일·Xcode 마크다운 주석·명확한 식별자 규칙을 지켰는가?
- [ ] **전체 테스트 통과**: `xcodebuild test` 전체 스위트가 경고/실패 없이 통과했는가?
