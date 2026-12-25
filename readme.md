# Tsugaru for macOS

<p align="center">
  <img src="./tsugaru_icon.png" width="256" height="256">
</p>

# 진정한 언어로 씌어진 해설

**Tsugaru for macOS** 는 맥용 FM TOWNS / Marty 에뮬레이터입니다. 이 앱은 CaptainYS의 [TOWNSEMU (Tsugaru)](https://github.com/captainys/TOWNSEMU)에서 포크되었으며, macOS 네이티브 지원을 위해 수정된 부분이 있습니다.

## 기능

* Apple Silicon 네이티브 지원 및 Metal 기반 화면 렌더링 (기본 Sharp Bilinear 필터 내장)
* 네이티브 앱 아이콘 (고양이귀! 고양이귀! 고양이귀! 소리질러!!!!)
* 네이티브 macOS UI (AppKit 메뉴바, SwiftUI 설정 창, 한국어/영어/일본어 지원, 창 크기·위치 자동 저장)
* 가상 머신을 멈추지 않고 메뉴바에서 프로필, CD-ROM / FD0·FD1, 상태 저장/불러오기(파일 및 메모리 슬롯 0–7), CPU 주파수, 게임 포트/연사, WAV·VGM 캡처, 자동화 등 각종 기능 제어 가능
* Metal 기반 GLSlang (RetroArch Slang `.slangp`) 셰이더 지원 (`OpenEmuShaders` 연동, 기본 프리셋 8종 내장, 실행 중 즉시 적용)
* 내장 Roland SC-55 음원 지원 ([Nuked SC-55](https://github.com/nukeykt/Nuked-SC55) 기반, 실행 중 즉시 적용)

## 동작사양

macOS 27.2 이상에서 실행 가능합니다.

## 사용법

### 실행

이 프로젝트를 clone 한 다음 Xcode에서 `Tsugaru.xcodeproj`를 열고 빌드하면 됩니다(`OpenEmuShaders`는 Swift Package Manager로 자동 다운로드되며, 파일을 추가/삭제해 프로젝트를 다시 생성해야 할 때는 `xcodegen generate`를 실행하세요). 또는 릴리즈된 앱을 다운로드받아 더블클릭해서 실행해도 됩니다. 어느 쪽이 좋냐고요? 다함께 차차차!

### ROM과 CMOS

실제 FM TOWNS 하드웨어에서 추출한 ROM 이미지를 사용하면 가장 좋지만, 실기가 없는 경우 CaptainYS의 무료 호환 ROM([FreeTOWNS](http://ysflight.com/FM/towns/FreeTOWNS/e.html))을 사용할 수 있습니다.

기본 경로는 다음과 같으며, `Tsugaru > Settings… (⌘,)` 의 `Machine` 탭에서 변경할 수 있습니다.

* ROM 폴더: `~/Documents/Tsugaru_TOWNS/bios`
* CMOS 파일: `~/Documents/Tsugaru_TOWNS/CMOS.DAT`
* 기본 프로필: `~/Documents/Tsugaru_TOWNS/Tsugaru_Default.Tsugaru`

오디오 트랙이 포함된 CD 이미지는 `.MDS` 또는 `.CCD` 형식을 권장합니다. (`.CUE` 형식은 `PREGAP` 해석 차이로 인해 권장되지 않습니다.)

### 각종 설정

`Tsugaru > Settings… (⌘,)` 에서 기종(FM TOWNS / Marty), 메모리, CPU 속도, High-Fidelity CPU(Windows 3.1/95, Linux 등 구동 시 필요), Windows 가속기 카드(`FMT-3631` / `FMT-3632`), CD-ROM/FD/SCSI HDD, 공유 폴더(`TGDRV.COM`), 네트워크 등을 설정할 수 있습니다. 
**셰이더와 SC-55 설정은 실행 중 즉시 적용**되며, 그 외 설정은 `System > Power Off and Restart…` (`Option+Command+Delete`)로 재시작해야 적용됩니다. 단순 리셋/재부팅으로는 설정 변경이 적용되지 않습니다.

#### 셰이더 (GLSlang Shader)

`Settings > Display > Shader` 에서 Metal 기반 RetroArch Slang(`.slangp`) 셰이더를 선택해 실행 중 즉시 적용할 수 있으며, 선택한 셰이더는 모든 프로필에 공통으로 적용됩니다.

기본으로 다음 8종의 프리셋이 내장되어 있습니다.

* `crt-aperture`, `crt-easymode`, `crt-geom`, `crt-lottes`, `crt-royale`, `zfast-crt`, `lcd3x`, `sharp-bilinear-2x-prescale`

`Open Shader Folder` 버튼을 누르거나 `~/Library/Application Support/Tsugaru/shaders` 폴더에 `.slangp` 프리셋과 해당 프리셋이 참조하는 파일들을 복사하면 사용자 셰이더를 자유롭게 추가할 수 있습니다.

#### SC-55 MIDI 음원

YosAwed 씨의 [MPX68K](https://github.com/YosAwed/MPX68K) 및 NP2kai-MacOS를 거쳐 연동한 [Nuked SC-55](https://github.com/nukeykt/Nuked-SC55) 음원을 내장했습니다(64 kHz 스테레오 출력).

`Settings > Sound` 에서 `MIDI Cards`를 1 이상으로 설정하고, `SC-55 ROM Folder`에서 아래 5개의 **SC-55 mk1** ROM 파일이 들어 있는 폴더를 선택하면 즉시 MIDI 음악을 재생할 수 있습니다. (폴더를 선택할 때 `MIDI Cards`가 0이면 자동으로 1로 설정되며, `SC-55 Volume`은 0–100 범위에서 조절할 수 있습니다.)

| File | Required size |
| --- | --- |
| `sc55_rom1.bin` | 32,768 bytes |
| `sc55_rom2.bin` | 262,144 or 524,288 bytes |
| `sc55_waverom1.bin` | 1,048,576 bytes |
| `sc55_waverom2.bin` | 1,048,576 bytes |
| `sc55_waverom3.bin` | 1,048,576 bytes |

#### 입력 및 마우스 캡처

`Settings > Game Ports` 에서 게임패드, 마우스 통합 속도, 차분 마우스 모드(`Send Only the Movement`) 등을 설정할 수 있으며, `Settings > Flight Stick` 에서는 Wing Commander / Strike Commander용 비행 조이스틱 → 마우스 변환 및 스로틀 설정을 지원합니다.

에뮬레이터 창 내부를 클릭하면 마우스 캡처가 시작됩니다. 캡처를 해제하거나 다시 전환하려면 `Command+Option+M` (`Devices > Mouse Capture`)을 누르세요.

### 라이선스

Tsugaru 원본 소스는 3-Clause BSD License로 배포됩니다. macOS 네이티브 앱(`Tsugaru.xcodeproj`)은 GPL-2.0-or-later 라이선스인 Nuked SC-55(`src/externals/nuked-sc55`)를 포함하고 있으므로, 해당 앱의 바이너리는 GPL 조건에 따라 배포되어야 합니다.

### 기타

AI가 없었다면 제가 이렇게까지 만들진 못했을 겁니다. 궁금한 점이 있으시다면 저한테 묻는 대신 AI에게 물어보시기 바랍니다 (빵긋).

---

# English

**Tsugaru for macOS** is an FM TOWNS / Marty emulator for Mac. This app is forked from CaptainYS's [TOWNSEMU (Tsugaru)](https://github.com/captainys/TOWNSEMU) and includes modifications for native macOS support.

## Features

* Native Apple Silicon support and Metal-based rendering (with built-in Sharp Bilinear filter by default)
* Native app icon (Cat ears! Cat ears! Cat ears! Scream it out!!!!)
* Native macOS UI (AppKit menu bar, SwiftUI Settings window, English / Korean / Japanese localization, automatic window size and position persistence)
* Control profiles, CD-ROM / FD0 & FD1, save/load states (files and memory slots 0–7), CPU frequency, game ports/auto-shot, WAV & VGM capture, automation, and more directly from the menu bar without stopping the virtual machine
* Metal-based GLSlang (RetroArch Slang `.slangp`) shader support (powered by `OpenEmuShaders`, 8 built-in presets, applied immediately while running)
* Built-in Roland SC-55 synthesizer support (based on [Nuked SC-55](https://github.com/nukeykt/Nuked-SC55), applied immediately while running)

## Specification

Runs on macOS 27.2 or later.

## Usage

### Running

Clone this project, open `Tsugaru.xcodeproj` in Xcode, and build it (`OpenEmuShaders` is resolved automatically via Swift Package Manager; if you add or remove files and need to regenerate the project, run `xcodegen generate`). Alternatively, download a released app and double-click to run it. Which one is better? I don't know!

### ROM and CMOS

You can get the best experience by extracting ROM images from actual FM TOWNS hardware. If you do not own the hardware, you can use CaptainYS's free compatible ROM ([FreeTOWNS](http://ysflight.com/FM/towns/FreeTOWNS/e.html)).

The default paths are as follows, and you can change them in `Tsugaru > Settings… (⌘,)` under the `Machine` tab.

* ROM folder: `~/Documents/Tsugaru_TOWNS/bios`
* CMOS file: `~/Documents/Tsugaru_TOWNS/CMOS.DAT`
* Default profile: `~/Documents/Tsugaru_TOWNS/Tsugaru_Default.Tsugaru`

For CD images with audio tracks, `.MDS` or `.CCD` is strongly recommended. (`.CUE` is not recommended due to ambiguity in `PREGAP` interpretation.)

### Settings

In `Tsugaru > Settings… (⌘,)`, you can configure the machine model (FM TOWNS / Marty), memory, CPU speed, High-Fidelity CPU (required for Windows 3.1/95, Linux, etc.), Windows accelerator card (`FMT-3631` / `FMT-3632`), CD-ROM/FD/SCSI HDD, shared folders (`TGDRV.COM`), network, and more. **Shader and SC-55 settings apply immediately while running**, while other changes apply only after restarting via `System > Power Off and Restart…` (`Option+Command+Delete`). A simple reset or reboot does not apply them.

#### Shaders (GLSlang Shader)

Under `Settings > Display > Shader`, you can select Metal-based RetroArch Slang (`.slangp`) shaders and apply them immediately while running. The selected shader applies globally across all profiles.

The following 8 presets are bundled by default:

* `crt-aperture`, `crt-easymode`, `crt-geom`, `crt-lottes`, `crt-royale`, `zfast-crt`, `lcd3x`, `sharp-bilinear-2x-prescale`

To add your own shaders, click `Open Shader Folder` or copy `.slangp` presets and the files they reference into `~/Library/Application Support/Tsugaru/shaders`.

#### SC-55 MIDI Synthesizer

Built-in [Nuked SC-55](https://github.com/nukeykt/Nuked-SC55) emulation (imported from YosAwed's [MPX68K](https://github.com/YosAwed/MPX68K) by way of NP2kai-MacOS) renders stereo audio at 64 kHz.

Under `Settings > Sound`, set `MIDI Cards` to 1 or higher and select the folder containing the five **SC-55 mk1** ROM files below in `SC-55 ROM Folder` to play MIDI music immediately. (Choosing a valid folder automatically sets `MIDI Cards` to 1 if it was 0, and `SC-55 Volume` can be adjusted from 0 to 100.)

| File | Required size |
| --- | --- |
| `sc55_rom1.bin` | 32,768 bytes |
| `sc55_rom2.bin` | 262,144 or 524,288 bytes |
| `sc55_waverom1.bin` | 1,048,576 bytes |
| `sc55_waverom2.bin` | 1,048,576 bytes |
| `sc55_waverom3.bin` | 1,048,576 bytes |

#### Input and Mouse Capture

Under `Settings > Game Ports`, you can configure gamepads, mouse integration speed, and differential mouse mode (`Send Only the Movement`). Under `Settings > Flight Stick`, you can set up flight stick-to-mouse translation and throttle mapping for Wing Commander and Strike Commander.

Clicking inside the emulator window starts mouse capture. To release or toggle mouse capture, press `Command+Option+M` (`Devices > Mouse Capture`).

### License

The original Tsugaru source code is licensed under the 3-Clause BSD License. Because the native macOS app (`Tsugaru.xcodeproj`) includes Nuked SC-55 (`src/externals/nuked-sc55`), which is licensed under GPL-2.0-or-later, binaries of that app must be distributed under the terms of the GPL.

### Miscellaneous

Without AI, I wouldn't have been able to build this far. If you have any questions, please ask AI instead of me (grin).

---

# 日本語

**Tsugaru for macOS** はMac向けのFM TOWNS / Martyエミュレータです。このアプリはCaptainYS氏の [TOWNSEMU (Tsugaru)](https://github.com/captainys/TOWNSEMU) からフォークされており、macOSネイティブ対応のための修正が加えられています。

## 機能

* Apple Silicon ネイティブ対応および Metal ベースの画面レンダリング（デフォルトで Sharp Bilinear フィルタ内蔵）
* ネイティブアプリアイコン（猫耳！猫耳！猫耳！叫べぇぇぇ！！！！）
* ネイティブ macOS UI（AppKit メニューバー、SwiftUI 設定ウィンドウ、日本語/英語/韓国語対応、ウィンドウサイズ・位置の自動保存）
* 仮想マシンを止めずにメニューバーからプロファイル、CD-ROM / FD0・FD1、ステートセーブ/ロード（ファイルおよびメモリスロット 0–7）、CPU 周波数、ゲームポート/連射、WAV・VGM キャプチャ、自動化などの各種機能を制御可能
* Metal ベースの GLSlang（RetroArch Slang `.slangp`）シェーダー対応（`OpenEmuShaders` 連携、デフォルトプリセット8種内蔵、実行中に即時適用）
* 内蔵 Roland SC-55 音源対応（[Nuked SC-55](https://github.com/nukeykt/Nuked-SC55) ベース、実行中に即時適用）

## 動作仕様

macOS 27.2 以降で動作します。

## 使い方

### 実行

このプロジェクトを clone したあと、Xcode で `Tsugaru.xcodeproj` を開いてビルドすれば OK です（`OpenEmuShaders` は Swift Package Manager 経由で自動的に取得されます。ファイルの追加・削除によりプロジェクトを再生成する必要がある場合は `xcodegen generate` を実行してください）。または、リリースされているアプリをダウンロードしてダブルクリックで実行しても構いません。どちらが良いかって？バラライカ！

### ROMとCMOS

実機の FM TOWNS ハードウェアから抜き出した ROM イメージを使うのが最も高い再現性を出せます。実機を所有していない場合は、CaptainYS 氏のフリー互換 ROM（[FreeTOWNS](http://ysflight.com/FM/towns/FreeTOWNS/j.html)）を使うことができます。

デフォルトのパスは以下の通りで、`Tsugaru > Settings… (⌘,)` の `Machine` タブで変更できます。

* ROM フォルダ: `~/Documents/Tsugaru_TOWNS/bios`
* CMOS ファイル: `~/Documents/Tsugaru_TOWNS/CMOS.DAT`
* デフォルトプロファイル: `~/Documents/Tsugaru_TOWNS/Tsugaru_Default.Tsugaru`

オーディオトラックを含む CD イメージは `.MDS` または `.CCD` 形式を推奨します（`.CUE` 形式は `PREGAP` の解釈が曖昧なため推奨されません）。

### 各種設定

`Tsugaru > Settings… (⌘,)` から、機種（FM TOWNS / Marty）、メモリ、CPU 速度、High-Fidelity CPU（Windows 3.1/95、Linux などの実行に必要）、Windows アクセラレータカード（`FMT-3631` / `FMT-3632`）、CD-ROM/FD/SCSI HDD、共有フォルダ（`TGDRV.COM`）、ネットワークなどを設定できます。**シェーダーと SC-55 の設定は実行中に即時適用**され、それ以外の設定は `System > Power Off and Restart…`（`Option+Command+Delete`）で再起動すると適用されます。通常のリセット・リブートでは適用されません。

#### シェーダー (GLSlang Shader)

`Settings > Display > Shader` から Metal ベースの RetroArch Slang（`.slangp`）シェーダーを選択して実行中に即時適用できます。選択したシェーダーはすべてのプロファイルに共通して適用されます。

デフォルトで以下の8種類のプリセットが内蔵されています。

* `crt-aperture`, `crt-easymode`, `crt-geom`, `crt-lottes`, `crt-royale`, `zfast-crt`, `lcd3x`, `sharp-bilinear-2x-prescale`

`Open Shader Folder` ボタンを押すか、`~/Library/Application Support/Tsugaru/shaders` フォルダに `.slangp` プリセットと参照されるファイルをコピーすることで、カスタムシェーダーを自由に追加できます。

#### SC-55 MIDI音源

YosAwed 氏の [MPX68K](https://github.com/YosAwed/MPX68K) および NP2kai-MacOS を経由して連携した [Nuked SC-55](https://github.com/nukeykt/Nuked-SC55) 音源を内蔵しています（64 kHz ステレオ出力）。

`Settings > Sound` で `MIDI Cards` を1以上に設定し、`SC-55 ROM Folder` で以下5つの **SC-55 mk1** 用 ROM ファイルが入ったフォルダを選択すると、すぐに MIDI 音楽を再生できます（フォルダ選択時に `MIDI Cards` が0の場合は自動的に1に設定され、`SC-55 Volume` は 0–100 の範囲で調整できます）。

| File | Required size |
| --- | --- |
| `sc55_rom1.bin` | 32,768 bytes |
| `sc55_rom2.bin` | 262,144 or 524,288 bytes |
| `sc55_waverom1.bin` | 1,048,576 bytes |
| `sc55_waverom2.bin` | 1,048,576 bytes |
| `sc55_waverom3.bin` | 1,048,576 bytes |

#### 入力とマウスキャプチャ

`Settings > Game Ports` ではゲームパッド、マウス統合速度、差分マウスモード（`Send Only the Movement`）などを設定でき、`Settings > Flight Stick` では Wing Commander / Strike Commander 向けのフライトスティック→マウス変換やスロットル設定に対応しています。

エミュレータウィンドウ内をクリックするとマウスキャプチャが開始されます。キャプチャを解除・切り替えるには `Command+Option+M`（`Devices > Mouse Capture`）を押してください。

### ライセンス

Tsugaru 本体のソースコードは 3-Clause BSD License で提供されています。macOS ネイティブアプリ（`Tsugaru.xcodeproj`）には GPL-2.0-or-later ライセンスの Nuked SC-55（`src/externals/nuked-sc55`）が含まれているため、このアプリのバイナリは GPL の条件に従って配布される必要があります。

### その他

AIがなかったらここまで作れなかったと思います。気になることがあれば、私に聞く代わりにAIに聞いてみてください（ニッコリ）。
