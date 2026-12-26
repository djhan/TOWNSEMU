# Tsugaru-MacOS 버그 수정 개발안 (Claude 위임용)

> 이 문서를 참고하여 **구현 → 빌드/단위 테스트 → 자체 코드 리뷰** 순서로 진행한다.
> 코드 리뷰에서 문제가 발견되면 수정 후 다시 빌드 및 테스트를 수행한다.

## 0. 배경 및 목표

macOS 네이티브 앱(`Tsugaru`)에서 FM TOWNS 게임(`Murder Club DX (Riverhill Soft)`, `Send Only the Movement: Off`, `SC-55` 활성화 환경) 실행 중 확인된 3가지 결함을 수정한다.

1. **오디오 간헐적 끊김**: FM/PCM/CD-DA 스트리밍 언더런, VM 재시작 시 `AVAudioEngine` 누수 누적, SC-55 버퍼 부족.
2. **마우스 커서 좌하단 미끄러짐 및 캡처 후 미표시**: 캡처 전 미초기화 변수로 인한 강제 커서 이동, 캡처 중 TBIOS 절대좌표 의존으로 인한 비-TBIOS/VRAM 오프셋 게임 미동작, AppKit 마우스 캡처 설정 보완.
3. **메인 메뉴 디스크 이미지 열기 미반영**: `CD-ROM` / `FD0` / `FD1` 메뉴 동작과 `settings` 모델 단절, 확장자 필터 누락(`.hdm` 등), 메뉴 내 현재 디스크 표시 부재, `TownsCDROM::LoadDiscImage` 상태 처리 결함, SCSI HDD 메뉴 지원.

### 코딩 및 프로젝트 규칙 (필수 준수)
- **K&R 스타일**(여는 중괄호는 같은 줄), 의미가 명확한 식별자 사용.
- Swift/ObjC++ 신규·수정 심볼에 **Xcode 마크다운 문서 주석**(한국어, `- Parameters:`, `- Returns:`, 필요 시 예제) 작성.
- 새 메서드 추가 전 기존 `extension` / 클래스에 유사 기능이 있는지 먼저 확인하고 재사용.
- **로컬라이제이션 필수**: UI 문자열을 추가·수정하면 반드시 `macos/Resources/Localizable.xcstrings`에 `ko`, `ja` 번역을 모두 추가한다(`SettingsTests.testEveryStringIsTranslated`가 모든 문자열의 `ko`/`ja` 번역과 포맷 자리표시자 일치를 검증함).
- C++ 공용 코어(`src/`) 수정은 최소 범위로 유지하며 기존 동작·테스트를 깨뜨리지 않는다.
- 작업 시 현재 Xcode에서 실행 중인 `Tsugaru` 프로세스나 기본 DerivedData를 방해하지 않는다.

---

## 1. 작업 1: 오디오 간헐적 끊김 수정

### 1-1. FM/PCM/CD-DA macOS 스트리밍 개선 및 리소스 누수 수정
- **대상 파일**: `src/externals/yssimplesound/src/macosx/yssimplesound_macosx_objc.m`
- **현상 및 원인**:
  - `YsAVAudioStreamPlayer`가 2슬롯(20ms×2 = 40ms) + 레거시 `scheduleBuffer:completionHandler:`만 사용하여 CoreAudio I/O 버퍼와 VM 스레드 지터에 즉시 언더런 발생.
  - 매 20ms마다 `AVAudioPCMBuffer`를 새로 `alloc/init` 후 해제.
  - `YsSimpleSound_OSX_DeleteAudioEngine`에서 `[enginePtr stop]` 미호출, `mixerNodePtr` 미해제.
  - `YsSimpleSound_OSX_DeleteStreamPlayer`에서 `[playerNodePtr stop]`, `[enginePtr detachNode:playerNodePtr]`, `enginePtr` `CFBridgingRelease`, `free(streamPlayer)` 누락 → VM 재시작마다 좀비 `AVAudioEngine` 및 AUHAL IOProc이 누적됨(실제 로그에서 `IOState: [0, 5]` 확인).
- **구현 명세**:
  1. 스트리밍 링 버퍼 슬롯 수를 상수(예: `STREAM_BUFFER_COUNT = 4`, 총 80ms)로 확대하고 `PCMBufferPtr[STREAM_BUFFER_COUNT]` 배열로 관리한다.
  2. `YsAVAudioStreamPlayer`에 `atomic_int numBuffersFilled`, `atomic_uint generation`, `int nextBufferIndex`를 둔다.
  3. `YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment`는 `atomic_load(&streamPlayer->numBuffersFilled) < STREAM_BUFFER_COUNT`일 때 `1`을 반환한다.
  4. `YsSimpleSound_OSX_AddNextStreamingSegment`:
     - `nextBufferIndex` 슬롯의 기존 `AVAudioPCMBuffer`가 존재하고 `frameCapacity >= numSamplesOut`이면 재사용하고, 아니면 새로 할당하여 힙 할당 빈도를 제거한다.
     - `samplingRate == PLAYBACK_RATE`인 경우 리샘플링 밸런스 루프 없이 직접 변환하는 고속 경로를 두고, 일반 리샘플링 경로에서도 `channelSrcPtr`이 입력 버퍼 끝(`wavByteData + sizeInBytes`)을 초과하지 않도록 경계 체크한다.
     - `atomic_fetch_add(&streamPlayer->numBuffersFilled, 1)` 후 `[playerNodePtr scheduleBuffer:PCMBufferPtr completionCallbackType:AVAudioPlayerNodeCompletionDataConsumed completionHandler:^{ ... }]`를 사용한다.
     - 완료 핸들러에서 캡처한 `expectedGeneration`이 현재 `atomic_load(&streamCopy->generation)`과 일치할 때만 `numBuffersFilled`를 감소시켜 `StopStreaming` 이후 늦게 도착하는 콜백이 새 스트림 카운트를 오염시키지 않게 한다.
  5. `YsSimpleSound_OSX_StopStreaming`: `atomic_fetch_add(&streamPlayer->generation, 1)`, `[playerNodePtr stop]`, `atomic_store(&streamPlayer->numBuffersFilled, 0)`.
  6. `YsSimpleSound_OSX_DeleteStreamPlayer`:
     - `generation` 증가, `[playerNodePtr stop]`, `[enginePtr detachNode:playerNodePtr]`.
     - `playerNodePtr`, `enginePtr`, 모든 `PCMBufferPtr[i]`를 ARC/non-ARC 분기에 맞춰 정확히 해제하고 `free(streamPlayer)` 호출.
  7. `YsSimpleSound_OSX_DeleteAudioEngine`:
     - `AVAudioEngineConfigurationChangeNotification` 옵저버 제거(추가한 경우), `[enginePtr stop]`, `[enginePtr detachNode:primaryPlayerNodePtr]`.
     - `enginePtr`, `mixerNodePtr`, `primaryPlayerNodePtr`, `primaryAudioFormatPtr` 모두 누수 없이 해제 후 `free(engineInfoPtr)`.
  8. `YsSimpleSound_OSX_CreateAudioEngine`: `AVAudioEngineConfigurationChangeNotification` 옵저버를 등록해 오디오 출력 장치 변경/중단 시 엔진과 스트림 플레이어가 자동 재시작되도록 한다.

### 1-2. SC-55 MIDI 음원 버퍼 확대 및 큐 최적화
- **대상 파일**: `macos/Sound/SC55Synthesizer.swift`
- **현상 및 원인**:
  - `framesPerBuffer = 512` (64kHz에서 8ms) × 버퍼 3개 = 24ms로 마진이 좁음.
  - `pendingBytes.removeFirst(chunk.count)`가 매 청크마다 O(N) 메모리 이동 수행.
- **구현 명세**:
  1. 버퍼 개수를 `3`에서 **`6`개(총 48ms, `private static let bufferCount = 6`)**로 확대한다(`framesPerBuffer = 512`는 유지하여 8ms 응답성 확보).
  2. `pendingBytes`와 함께 `pendingReadOffset: Int`를 두고, 소비할 때는 슬라이스를 읽어 `pendingReadOffset`만 증가시키며 `pendingReadOffset >= pendingBytes.count`가 되거나 절반 이상 소비되었을 때 정리하도록 개선한다(`maximumPendingBytes` 체크는 미소비 바이트 수 `pendingBytes.count - pendingReadOffset` 기준).
  3. `stopOnWorker()`에서 `pendingBytes.removeAll()`과 `pendingReadOffset = 0`을 함께 초기화한다.

---

## 2. 작업 2: 마우스 커서 미끄러짐 및 캡처 후 미표시 수정

### 2-1. 코어 `Outside_World` 미초기화 변수 및 상태 정리
- **대상 파일**:
  - `src/towns/outside_world/outside_world.h` (60–62행)
  - `src/towns/outside_world/outside_world.cpp` (1342–1378행)
- **구현 명세**:
  1. `outside_world.h`: `int lastMx = 0, lastMy = 0, mouseStationaryCount = MOUSE_STATIONARY_COUNT;`로 명시적 초기화한다.
  2. `outside_world.cpp` `Outside_World::ProcessMouse`:
     - `int diffX = 0, diffY = 0;`로 초기화한다.
     - `if (true != towns.ControlMouse(diffX, diffY, mx, my, towns.state.tbiosVersion))`인 경우 `mouseIntegrationActive = false;`로 해제하고 `towns.DontControlMouse();`를 호출해 미지원/부팅 중 상태에서 `mouseIntegrationActive`가 무한 유지되지 않도록 한다.

### 2-2. 마우스 캡처 상태 브리지 연동 및 캡처 시 상대 이동량 전달
- **대상 파일**:
  - `macos/Bridge/TownsVirtualMachine.h`
  - `macos/Bridge/TownsVirtualMachine.mm`
  - `macos/Display/MacWindowConnection.mm`
  - `src/externals/connect_fssimplewindow/fssimplewindow_connection.cpp` (1372–1403행, 필요 여부 확인 후 최소 변경 또는 macOS 브리지 측에서 처리)
- **설계 의도**:
  - **캡처 전(`isMouseCaptured == false`)**: 호스트 커서가 에뮬레이터 창 밖/위에서 자유롭게 움직이는 상태이므로 게스트 마우스에 어떠한 이동 명령도 주입하지 않는다(`DontControlMouse()` 유지, 버튼도 미전달).
  - **캡처 중(`isMouseCaptured == true`)**: 호스트 커서가 `NSCursor.hide()`로 숨겨지므로 TBIOS 절대좌표 정렬이 불필요하며, 오히려 `Murder Club DX`처럼 TBIOS를 쓰지 않거나 VRAM 오프셋을 쓰는 게임에서 절대좌표 통합이 커서를 멈추거나 화면 밖으로 밀어낸다. 따라서 **캡처 중에는 상대 이동량(`ControlMouseByDiffDirect` 경로, 즉 실제 FM TOWNS 하드웨어 마우스와 동일한 방식)**으로 게임포트에 직접 전달한다.
  - 단, `TGMOUSE`(Windows 3.1/95 게스트 드라이버)나 기존 프로필 설정과의 호환성을 위해:
    - `TownsVirtualMachine`에 `mouseCaptured` 프로퍼티(또는 `setMouseCaptured:` 메서드)를 추가해 코어의 `outsideWorld.differentialMouseIntegration` / 캡처 상태를 안전하게 동기화한다.
    - **구체 방식**:
      - `Session` 또는 `WindowConnection`에 `bool mouseCaptured` 플래그를 두고 `deviceStateLock` 하에 전달하거나, `TownsVirtualMachine`에서 `setMouseCaptured:` 호출 시:
        - `captures == YES`: `mouseMoveXY` 초기화, VM 측에서 상대 이동 모드로 게임포트에 델타 전달 (`differentialMouseIntegration`을 캡처 중 활성화하거나, macOS 전용 분기로 캡처 전에는 `ProcessMouse`/`ProcessMouseDifferential`의 이동 주입을 건너뛰고 캡처 중에는 `ProcessMouseDifferential`을 사용).
        - `captures == NO`: `mouseMoveXY`를 `(0, 0)`으로 초기화하고 `DontControlMouse()` 상태 유지(캡처 해제 후 잔여 이동량으로 커서가 미끄러지지 않도록).
      - 참고: `TownsCommandInterpreter`의 `TOGGLE DIFFMOUSE`(가운데 클릭)와 충돌하지 않도록, 프로필의 원래 `usesDifferentialMouse` 값과 캡처 상태를 명확히 구분한다. (캡처가 활성화되면 항상 상대 이동량이 전달되므로 가운데 클릭으로 `DIFFMOUS`를 토글해 커서가 멈추는 일도 방지할 수 있다.)

### 2-3. macOS `DisplayView` 및 `EmulatorWindowController` 마우스 캡처 보완
- **대상 파일**:
  - `macos/Display/DisplayView.swift`
  - `macos/App/EmulatorWindowController.swift`
- **구현 명세**:
  1. `EmulatorWindowController.init`: `window.acceptsMouseMovedEvents = true` 설정(메뉴 `⌥⌘M`으로 캡처를 켤 때나 워프 직후에도 `mouseMoved` 수신 보장).
  2. `DisplayView.setMouseCaptured(_:)`:
     - `captures == true`일 때 순서를 **`centerCapturedCursor()` → `CGAssociateMouseAndMouseCursorPosition(0)` → `NSCursor.hide()`**로 정리한다.
     - `centerCapturedCursor()`에서 워프 직전 `CGEventSource(stateID: .combinedSessionState)?.localEventsSuppressionInterval = 0`을 설정해 macOS의 0.25초 이벤트 억제를 제거한다.
     - `virtualMachine.setMouseCaptured(captures)`를 호출해 브리지와 캡처 상태를 동기화한다.
  3. `DisplayView.updateMouseLocation(with:)`:
     - 캡처 중에는 창 배율(`imageSize.width / imageRect.width`, `imageSize.height / imageRect.height`)을 반영한 이동량을 `mouseRemainder`에 누적하고 정수 부분을 `virtualMachine.moveMouse(byDeltaX:deltaY:)`로 전달한다(창 확대 배율이 2.5x여도 화면상 커서 이동 속도가 자연스럽고, 1픽셀 미만 미세 이동도 손실되지 않음).
     - `imageRect`가 0이면 `1:1` 이동량으로 폴백.
  4. `DisplayView.mouseUp(with:)` 및 `EmulatorWindowController.toggleMouseCapture()`:
     - 클릭 캡처와 메뉴(`⌥⌘M`) 캡처가 동일한 초기화 경로를 거치도록 정리한다.
     - 캡처 시작 시 `mouseRemainder = .zero` 초기화.
  5. `DisplayView.swift` / `DisplayGeometryTests.swift`:
     - 기존 `DisplayView.capturedLocation` 정적 헬퍼나 `DisplayGeometryTests`를 새 상대 이동량 스케일링 계산 헬퍼(예: `scaledMouseDelta(from:remainder:imageSize:imageRect:)`)에 맞춰 정리하고 테스트를 추가한다.

---

## 3. 작업 3: 메인 메뉴 디스크 이미지 열기/꺼내기/동기화 수정

### 3-1. `TownsCDROM::LoadDiscImage` 결함 수정
- **대상 파일**: `src/towns/cdrom/cdrom.cpp` (563–593행)
- **현상 및 원인**:
  - 디스크 교체 시 재생 중인 CD-DA를 정지하지 않음.
  - `state.GetDisc().Open(...)`이 실패해도 `state.discChanged = true; state.lidClosed = true; state.lidLocked = false;`가 먼저 덮어씌워짐.
- **구현 명세**:
  1. `LoadDiscImage` 시작 시 CD-DA가 재생 중이면 `StopCDDA()`를 호출한다.
  2. `state.GetDisc().Open(...)`을 먼저 실행하고, 반환값이 `DiscImage::ERROR_NOERROR`일 때만 `state.discChanged = true; state.lidClosed = true; state.lidLocked = false;`를 설정한다(실패 시 기존 상태 오염 방지).

### 3-2. 확장자 필터 보강 및 메인 메뉴 ↔ 설정 창(`settings`) 양방향 동기화
- **대상 파일**:
  - `macos/App/FileCommands.swift`
  - `macos/App/MainMenu.swift`
  - `macos/Bridge/TownsVirtualMachine.h`
  - `macos/Bridge/TownsVirtualMachine.mm`
  - `macos/Resources/Localizable.xcstrings`
- **구현 명세**:
  1. **확장자 필터 보강** (`macos/App/FileCommands.swift`):
     - `floppyExtensions = ["d77", "d88", "rdd", "hdm", "img", "fdi", "bin", "xdf"]` (`hdm`, `img`, `fdi` 추가 — `Murder Club DX (User disk).hdm` 선택 가능).
     - `cdExtensions = ["cue", "iso", "mds", "ccd", "bin", "img"]` (`bin`, `img` 추가 — 코어의 동명 `.cue` 자동 매칭 활용).
     - `hardDiskExtensions`는 기존 유지 (`["h0", "h1", "h2", "h3", "hd", "hdd", "hdi", "hdm", "bin"]`).
  2. **현재 삽입된 디스크 경로 조회** (`TownsVirtualMachine`):
     - `CommandQueue::State`에 `std::string cdImagePath`와 `std::string floppyImagePaths[2]`를 복사해 두고, `TownsVirtualMachine`에 `@property (nonatomic, readonly, nullable) NSURL *cdImageURL;` 및 `- (nullable NSURL *)floppyImageURLAtDrive:(NSInteger)drive;`를 제공한다.
  3. **메인 메뉴 CD-ROM / FD0 / FD1 ↔ `settings` 동기화**:
     - `insertCD()` 성공 콜백에서 `settings.cdPath = url.path`를 갱신한다.
     - `insertFloppy(drive:)` 성공 콜백에서 `settings.floppyPaths[drive] = url.path`를 갱신한다.
     - `CD-ROM > Eject` 실행 시 `virtualMachine.sendCommand("CDEJECT")`와 함께 `settings.cdPath = ""`를 갱신한다.
     - `FD0/FD1 > Eject` 실행 시 `virtualMachine.sendCommand("FD\(drive)EJECT")`와 함께 `settings.floppyPaths[drive] = ""`를 갱신한다.
     - `FD0/FD1 > Write Protect` 토글 시 코어 명령과 함께 `settings.protectsFloppy0` / `settings.protectsFloppy1`도 동기화한다.
     - 이렇게 하면 설정 창을 열었을 때 메인 메뉴에서 바꾼 디스크가 그대로 표시되고, `Power Off and Restart…`를 실행해도 선택한 디스크가 유지된다.
     - `FileCommands.swift`의 `confirmRestart()` 안내 문구에서 "CD와 플로피가 프로필 설정으로 되돌아간다"는 오래된 설명을 실제 동작에 맞게 갱신한다(`Localizable.xcstrings`의 `ko`/`ja` 포함).
  4. **메뉴 내 현재 삽입된 디스크 표시**:
     - `CD-ROM`, `FD0`, `FD1` 메뉴 맨 위에 현재 마운트된 파일명을 보여 주는 비활성 정보 항목(예: 파일명 또는 `No Disc` / `Empty`)과 구분선을 추가한다. (`ActionMenuItem` 또는 `NSMenuDelegate` / `validateMenuItem`에서 `virtualMachine.cdImageURL?.lastPathComponent` 및 `floppyImageURL(atDrive:)`로 동적 갱신).
     - **주의**: 기존 `macos/Tests/MainMenuTests.swift`의 기존 메뉴 제목(`"Select CD Image…"`, `"Eject"`, `"Write Protect"`) 및 `testMachineItemsAreDisabledWhileStopped` 단언을 깨뜨리지 않는다.
  5. **SCSI HDD 메뉴 지원**:
     - `MainMenu`에 `HDD` 메뉴(예: `FD1` 옆 또는 `Devices` 하위)를 추가하여 `SCSI ID 0`~`6`에 대해 현재 설정된 이미지 표시 / `Select Hard Disk Image…` / `Eject`를 제공한다.
     - SCSI HDD는 FM TOWNS 코어 특성상 런타임 핫스왑이 불가하므로, VM 실행 중 변경 시 `settings.hardDiskPaths[id]`를 즉시 갱신하고 "변경 사항을 적용하려면 가상 머신을 재시작해야 합니다(지금 재시작 / 나중에)" 확인 대화상자를 표시한다. VM 정지 중에는 `settings.hardDiskPaths[id]`만 즉시 반영한다.
     - 새로 추가되는 모든 메뉴·대화상자 문자열은 `macos/Resources/Localizable.xcstrings`에 `ko`, `ja` 번역을 함께 등록한다.

---

## 4. 테스트 및 검증 계획

### 4-1. 단위 테스트 추가/수정
1. **`macos/Tests/CoreRegressionTests.mm`**:
   - `Outside_World` 생성 직후 `lastMx == 0 && lastMy == 0`이며, 이동 없는 `ProcessMouse(..., 0, 0)` 호출 시 `mouseIntegrationActive`가 `false`로 유지됨을 검증.
   - `TownsCDROM::LoadDiscImage` 실패 시 `discChanged`/`lidClosed` 상태가 오염되지 않음을 검증.
   - `YsSoundPlayer` 스트리밍 시작/세그먼트 추가/중지/종료를 여러 회 반복해도 크래시·데드락·카운터 불일치가 발생하지 않음을 검증.
2. **`macos/Tests/DisplayGeometryTests.swift`**:
   - 창 배율에 따른 상대 마우스 이동량 스케일링 및 소수점 나머지(`mouseRemainder`) 누적 정확성 검증.
3. **`macos/Tests/TownsVirtualMachineTests.swift`**:
   - 캡처 전 마우스 이동 이벤트가 게스트에 전달되지 않음을 검증.
   - `DIFFMOUS 0` 프로필에서도 마우스 캡처 후 이동 시 상대 이동량이 게스트 게임포트(`mouseMotion`)에 정상 전달됨을 검증.
   - 캡처 해제 시 버튼/이동량이 초기화됨을 검증.
4. **`macos/Tests/MainMenuTests.swift`**:
   - `CD-ROM`, `FD0`, `FD1` 삽입/꺼내기/쓰기 방지 변경 시 `application.settings`와 `virtualMachine.cdImageURL` / `floppyImageURL(atDrive:)`가 동기화됨을 검증.
   - `.hdm` 1232KB 플로피 이미지가 `AppDelegate.floppyExtensions`에 포함되고 실제로 `FD0`/`FD1`에 삽입 가능함을 검증.
   - HDD 메뉴 항목이 `settings.hardDiskPaths`를 올바르게 갱신함을 검증.
5. **`macos/Tests/SC55SynthesizerTests.swift`**:
   - 대량 MIDI 메시지 전송 후에도 읽기 오프셋 큐가 누락·크래시 없이 정상 소비됨을 검증.
6. **`macos/Tests/SettingsTests.swift`**:
   - `testEveryStringIsTranslated` 통과 확인(모든 신규 문자열 `ko`/`ja` 번역 검증).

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
1. `Murder Club DX` 실행(CD 이미지 + `Murder Club DX (User disk).hdm` 플로피, `Send Only the Movement: Off`, `SC-55` 켜짐).
2. 부팅 및 게임 진행 중 BGM/효과음(FM/PCM/CD-DA/SC-55)이 간헐적으로 끊기지 않는지 확인; VM을 2~3회 `Power Off and Restart…` 후에도 좀비 오디오 스트림이 누적되지 않는지 확인.
3. 마우스 캡처 전 화면에서 게스트 커서가 좌하단 구석으로 미끄러지지 않는지 확인.
4. 화면 클릭 및 `⌥⌘M` 단축키로 마우스 캡처 후 게스트 커서가 즉시 움직이고 클릭이 정상 동작하는지, `⌥⌘M` 해제 시 호스트 커서가 정상 복귀하는지 확인.
5. 메인 메뉴 `CD-ROM`, `FD0`, `FD1`, `HDD`에서 이미지를 열고 꺼낼 때 메뉴 표시 및 설정 창(`⌘,`)에 즉시 반영되고, `Power Off and Restart…` 후에도 유지되는지 확인.

---

## 5. 코드 리뷰 체크리스트 (Claude 자체 리뷰 기준)

구현 및 테스트 완료 후 아래 항목을 전수 점검하고 문제가 발견되면 수정 후 재테스트한다.

- [ ] **스레드 안전성**: `yssimplesound_macosx_objc.m`에서 VM 스레드(`AddNextStreamingSegment`, `StopStreaming`)와 CoreAudio 완료 콜백 스레드 간 `numBuffersFilled`, `generation`, `PCMBufferPtr` 접근에 데이터 레이스나 use-after-free가 없는가? (`StopStreaming` 및 `DeleteStreamPlayer` 호출 시 비행 중인 completion handler가 해제된 `streamPlayer`를 참조하지 않는지 반드시 확인 — 필요 시 weak/retained 래퍼 객체 사용!)
- [ ] **메모리 관리**: `yssimplesound_macosx_objc.m`의 ARC(`__has_feature(objc_arc)`) 및 non-ARC 분기 모두에서 `CFBridgingRetain`/`CFBridgingRelease` 쌍이 정확히 일치하며 `free()` 누락이 없는가?
- [ ] **오디오 장치 변경 복구**: `AVAudioEngineConfigurationChangeNotification` 콜백이 해제된 `engineInfoPtr`를 역참조하지 않도록 `DeleteAudioEngine`에서 옵저버를 먼저 제거하는가?
- [ ] **마우스 캡처 경계 조건**: 창 포커스 상실(`windowDidResignKey`), 전체 화면 전환, 모달 대화상자 표시 시 `CGAssociateMouseAndMouseCursorPosition(1)`과 `NSCursor.unhide()`가 누락 없이 복구되어 호스트 커서가 갇히지 않는가?
- [ ] **로컬라이제이션 및 코딩 규칙**: 모든 신규 문자열이 `Localizable.xcstrings`에 `ko`/`ja`로 번역되어 있고, K&R 스타일·Xcode 마크다운 주석·명확한 식별자 규칙을 지켰는가?
- [ ] **전체 테스트 통과**: `xcodebuild test` 전체 스위트가 경고/실패 없이 통과했는가?
