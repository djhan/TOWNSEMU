#include <filesystem>
#include <functional>
#include <map>
#include <memory>
#include <thread>
#include <pthread/qos.h>

// 코어 헤더의 경고는 앱 코드 빌드에서 제외한다.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "cpputil.h"
#include "d77.h"
#include "discimg.h"
#include "diskimg.h"
#include "fssimplewindow_connection.h"
#include "towns.h"
#include "render.h"
#include "townscommand.h"
#include "townsoptions.h"
#include "townsprofile.h"
#include "townsthread.h"
#include "townstips.h"
#include "yspngenc.h"
#pragma clang diagnostic pop

// Apple 헤더의 매크로가 코어 헤더의 식별자와 충돌하므로 반드시 마지막에 포함한다.
#import "TownsProfileDocument+Core.h"
#import "TownsVirtualMachine.h"

NSErrorDomain const TownsVirtualMachineErrorDomain = @"TownsVirtualMachineErrorDomain";

namespace {

/// 메인 스레드가 넣은 명령을 VM 스레드에서 실행하는 큐.
class CommandQueue : public TownsUIThread {
public:
	using Task = std::function<void(TownsThread &, FMTownsCommon &)>;

	struct State {
		TownsMachineState machine{};
		unsigned int gamePort[TOWNS_NUM_GAMEPORTS] = {};
		std::string unsavedFloppyPath;
		std::string cdImagePath;
		std::string floppyImagePaths[2];
	};

	void send(std::string command) {
		perform([this, command = std::move(command)](TownsThread &vmThread, FMTownsCommon &towns) {
			auto interpreted = interpreter.Interpret(command);
			interpreter.Execute(vmThread, towns, outsideWorld, sound, interpreted);
		});
	}

	void perform(Task task) {
		std::lock_guard<std::mutex> lock(uiLock);
		tasks.push(std::move(task));
	}

	State state() const {
		std::lock_guard<std::mutex> lock(uiLock);
		return lastState;
	}

	/// VM 스레드가 `uiLock` 을 잡은 상태로 호출한다.
	void ExecCommandQueue(TownsThread &vmThread, FMTownsCommon &towns, Outside_World *outsideWorld, Outside_World::Sound *sound) override {
		this->outsideWorld = outsideWorld;
		this->sound = sound;
		while (!tasks.empty()) {
			auto task = std::move(tasks.front());
			tasks.pop();
			task(vmThread, towns);
		}
		while (!outsideWorld->commandQueue.empty()) {
			auto command = interpreter.Interpret(outsideWorld->commandQueue.front());
			outsideWorld->commandQueue.pop();
			interpreter.Execute(vmThread, towns, outsideWorld, sound, command);
		}
		// 좌표에 맞추는 방식은 TBIOS 를 쓰지 않는 게임에서 커서를 멈추게 하거나 화면 밖으로 밀어낸다.
		// 프로필이나 가운데 버튼(`TOGGLE DIFFMOUSE`)으로 바뀌어도 되돌린다.
		outsideWorld->differentialMouseIntegration = true;
		updateState(vmThread, towns);
	}

private:
	void Main(TownsThread &, FMTownsCommon &, const TownsARGV &, Outside_World &) override {}

	/// VM 스레드만 읽을 수 있는 값을 메뉴가 읽을 수 있도록 복사한다.
	void updateState(TownsThread &vmThread, FMTownsCommon &towns) {
		auto &machine = lastState.machine;
		machine = {};
		machine.isPaused = vmThread.GetRunMode() == TownsThread::RUNMODE_PAUSE;
		machine.cpuFrequency = (int)towns.state.currentFreq;
		switch (outsideWorld->keyboardMode) {
		case TOWNS_KEYBOARD_MODE_TRANSLATION1:
			machine.keyboardMode = 1;
			break;
		case TOWNS_KEYBOARD_MODE_TRANSLATION2:
			machine.keyboardMode = 2;
			break;
		case TOWNS_KEYBOARD_MODE_TRANSLATION3:
			machine.keyboardMode = 3;
			break;
		}
		const auto &disc = towns.cdrom.state.GetDisc();
		machine.cdInserted = disc.GetNumTracks() > 0;
		lastState.cdImagePath = machine.cdInserted ? disc.fName : "";
		for (int drive = 0; drive < 2; ++drive) {
			lastState.floppyImagePaths[drive].clear();
			if (const auto *image = towns.fdc.GetDriveImageFile(drive)) {
				machine.floppyInsertedMask |= 1 << drive;
				lastState.floppyImagePaths[drive] = image->fName;
				machine.floppyWriteProtectedMask |= image->img.WriteProtected(towns.fdc.state.drive[drive].diskIndex) << drive;
			}
		}
		lastState.unsavedFloppyPath.clear();
		// 꺼낸 디스크도 저장할 때까지 코어에 남아 있으므로 드라이브가 아니라 이미지를 확인한다.
		for (const auto &image : towns.fdc.imgFile) {
			if (image.saveFailed) {
				lastState.unsavedFloppyPath = image.fName;
				break;
			}
		}
		for (const auto &slot : towns.var.memoryStateSave) {
			if (slot.first < 32) {
				machine.memorySlotMask |= 1u << slot.first;
			}
		}
		machine.capturesWAV = towns.sound.recordFMandPCM;
		machine.capturesVGM = towns.sound.var.vgmRecordingArmed || towns.sound.var.vgmRecorder.enabled;
		machine.recordsEvents = towns.eventLog.mode == TownsEventLog::MODE_RECORDING;
		machine.playsEvents = towns.eventLog.mode == TownsEventLog::MODE_PLAYBACK;
		for (int port = 0; port < TOWNS_NUM_GAMEPORTS; ++port) {
			lastState.gamePort[port] = outsideWorld->gamePort[port];
			for (int button = 0; button < 8; ++button) {
				machine.autoShotIntervals[port * 8 + button] =
					(int)(towns.gameport.state.ports[port].autoShotInterval[button] / 1000000);
			}
		}
	}

	std::queue<Task> tasks;
	TownsCommandInterpreter interpreter;
	State lastState;
	Outside_World *outsideWorld = nullptr;
	Outside_World::Sound *sound = nullptr;
};

/// VM 스레드에서 파일 작업을 실행한다.
///
/// 코어의 텍스트 명령은 실패를 표준 출력에만 남기므로 같은 함수를 직접 호출해 결과를 얻는다.
/// - Returns: 실패 원인. 성공하면 빈 문자열이고, 원인을 알 수 없으면 `"?"` 이다.
std::string performFileOperation(TownsFileOperation operation, const std::string &path, TownsThread &vmThread, FMTownsCommon &towns) {
	bool succeeded = false;
	switch (operation) {
	case TownsFileOperationInsertCD: {
		auto errorCode = towns.cdrom.LoadDiscImage(path);
		return errorCode == DiscImage::ERROR_NOERROR ? "" : DiscImage::ErrorCodeToText(errorCode);
	}
	case TownsFileOperationInsertFloppy0:
	case TownsFileOperationInsertFloppy1:
		succeeded = towns.fdc.LoadD77orRDDorRAW((unsigned int)(operation - TownsFileOperationInsertFloppy0), path.c_str(), towns.state.townsTime, false);
		break;
	case TownsFileOperationSaveState:
		succeeded = towns.SaveState(path);
		break;
	case TownsFileOperationLoadState:
	case TownsFileOperationLoadStateAndPause:
		succeeded = towns.LoadState(path);
		if (succeeded && operation == TownsFileOperationLoadStateAndPause) {
			vmThread.SetRunMode(TownsThread::RUNMODE_PAUSE);
		}
		break;
	case TownsFileOperationSaveScreenshot: {
		TownsRender render;
		towns.RenderQuiet(render, towns.crtc.state.ShowPage(0), towns.crtc.state.ShowPage(1));
		if (towns.var.scrnShotWid != 0 && towns.var.scrnShotHei != 0) {
			render.Crop(towns.var.scrnShotX0, towns.var.scrnShotY0, towns.var.scrnShotWid, towns.var.scrnShotHei);
		}
		render.MakeOpaque();
		auto image = render.GetImage();
		YsRawPngEncoder encoder;
		succeeded = encoder.EncodeToFile(path.c_str(), image.wid, image.hei, 8, 6, image.rgba) == YSOK;
		break;
	}
	case TownsFileOperationLoadSamplingWAV:
		succeeded = towns.sound.LoadWav(path);
		break;
	case TownsFileOperationSaveWAV:
		towns.sound.EndRecording();
		succeeded = towns.sound.SaveRecording(path);
		break;
	case TownsFileOperationSaveVGM:
		towns.sound.EndVGMRecording();
		towns.sound.TrimVGMRecording();
		succeeded = towns.sound.SaveVGMRecording(path);
		break;
	case TownsFileOperationLoadEventLog:
		towns.eventLog.mode = TownsEventLog::MODE_NONE;
		succeeded = towns.eventLog.LoadEventLog(path);
		break;
	case TownsFileOperationSaveEventLog:
		towns.eventLog.mode = TownsEventLog::MODE_NONE;
		succeeded = towns.eventLog.SaveEventLog(path);
		break;
	}
	return succeeded ? "" : "?";
}

using WindowConnection = FsSimpleWindowConnection::WindowConnection;

/// 실행 중인 가상 머신 하나가 소유하는 코어 객체 묶음.
struct Session {
	FsSimpleWindowConnection outsideWorld;
	WindowConnection *window = static_cast<WindowConnection *>(outsideWorld.CreateWindowInterface());
	CommandQueue commandQueue;
	TownsThread townsThread;
	std::shared_ptr<FMTownsCommon> towns;
	std::function<void(Outside_World::Sound *)> mainLoop;
	std::thread vmThread;
	TownsDisplaySettings displaySettings{};
	/// 누름이 VM 에 전달되기 전에 들어와 미뤄 둔 버튼 놓기. 인덱스는 `TownsMouseButton`.
	bool deferredReleases[3] = {};
	bool mouseCaptured = false;

	/// 메인 스레드 전용 입력 상태. `Interval` 이 VM 스레드로 넘긴다.
	FsSimpleWindowConnection::DeviceAndEvent &input() {
		return window->winThrEx.primary;
	}

	void setMouseButton(int button, bool pressed) {
		static const int pressEvents[] = {FSMOUSEEVENT_LBUTTONDOWN, FSMOUSEEVENT_MBUTTONDOWN, FSMOUSEEVENT_RBUTTONDOWN};
		static const int releaseEvents[] = {FSMOUSEEVENT_LBUTTONUP, FSMOUSEEVENT_MBUTTONUP, FSMOUSEEVENT_RBUTTONUP};
		// VM 은 마지막 버튼 상태만 보므로, 한 프레임 안의 짧은 클릭(트랙패드 탭)이 사라지지 않게 한다.
		if (!pressed) {
			for (const auto &event : input().mouseEvents) {
				if (event.evt == pressEvents[button]) {
					deferredReleases[button] = true;
					return;
				}
			}
		}
		deferredReleases[button] = false;
		auto &mouse = input().lastKnownMouse;
		int *const states[] = {&mouse.lb, &mouse.mb, &mouse.rb};
		*states[button] = pressed;
		mouse.evt = pressed ? pressEvents[button] : releaseEvents[button];
		input().mouseEvents.push_back(mouse);
	}

	void setMouseCaptured(bool captured) {
		mouseCaptured = captured;
		std::fill(std::begin(input().mouseMoveXY), std::end(input().mouseMoveXY), 0);
		std::lock_guard<std::mutex> lock(window->deviceStateLock);
		auto &pending = window->sharedEx.readyToSend.mouseMoveXY;
		std::fill(std::begin(pending), std::end(pending), 0);
	}

	void processInterval() {
		window->Interval();
		if (!input().mouseEvents.empty()) {
			return;
		}
		for (int button = 0; button < 3; ++button) {
			if (deferredReleases[button]) {
				setMouseButton(button, false);
			}
		}
	}

	~Session() {
		towns.reset();
		outsideWorld.DeleteWindowInterface(window);
	}

	template <class CPUCLASS>
	void makeMachine() {
		// FMTownsCommon 에는 가상 소멸자가 없으므로 실제 타입의 deleter 를 기억하는 shared_ptr 를 쓴다.
		auto machine = std::make_shared<FMTownsTemplate<CPUCLASS>>();
		towns = machine;
		mainLoop = [this, pointer = machine.get()](Outside_World::Sound *sound) {
			townsThread.VMMainLoop(pointer, &outsideWorld, sound, window, &commandQueue);
		};
	}

	void run() {
		window->ClearVMClosedFlag();
		townsThread.SetRunMode(TownsThread::RUNMODE_RUN);
		vmThread = std::thread([this] {
			// 기본 우선순위에서는 시스템이 바쁠 때 CPU 를 빼앗겨 소리가 끊긴다.
			pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
			auto *sound = outsideWorld.CreateSound();
			townsThread.VMStart(towns.get(), &outsideWorld, &commandQueue);
			mainLoop(sound);
			townsThread.VMEnd(towns.get(), &outsideWorld, &commandQueue);
			outsideWorld.DeleteSound(sound);
		});
	}
};

/// - Returns: 경로가 비어 있으면 `nil`.
NSURL *makeFileURL(const std::string &path) {
	return path.empty() ? nil : [NSURL fileURLWithFileSystemRepresentation:path.c_str() isDirectory:NO relativeToURL:nil];
}

NSError *makeError(TownsVirtualMachineError code, NSString *description) {
	return [NSError errorWithDomain:TownsVirtualMachineErrorDomain
							   code:code
						   userInfo:@{NSLocalizedDescriptionKey: description}];
}

std::string optionsPath() {
	return [TownsSupportDirectoryURL() URLByAppendingPathComponent:@"TsugaruOptions.txt"].fileSystemRepresentation;
}

TownsOptions loadOptions() {
	TownsOptions options;
	options.Deserialize(cpputil::ReadTextFile(optionsPath()));
	return options;
}

TownsDisplaySettings makeDisplaySettings(const TownsProfile &profile) {
	TownsDisplaySettings settings{};
	settings.scale = profile.scaling / 100.0;
	settings.keepsWindowSize = profile.autoScaling;
	settings.maintainsAspectRatio = profile.maintainAspect;
	settings.windowSize = CGSizeMake(profile.windowSize[0], profile.windowSize[1]);
	switch (profile.windowModeOnStartUp) {
	case TownsStartParameters::WINDOW_MAXIMIZE:
		settings.windowMode = TownsWindowModeMaximized;
		break;
	case TownsStartParameters::WINDOW_FULLSCREEN:
		settings.windowMode = TownsWindowModeFullScreen;
		break;
	case TownsStartParameters::WINDOW_SPECIFY_SIZE:
		settings.windowMode = TownsWindowModeSpecifiedSize;
		break;
	default:
		settings.windowMode = TownsWindowModeNormal;
		break;
	}
	return settings;
}

std::vector<std::string> missingROMFiles(const std::string &directory, const std::map<std::string, std::string> &specialPaths) {
	std::vector<std::string> missing;
	for (auto name : {"FMT_DIC.ROM", "FMT_DOS.ROM", "FMT_FNT.ROM", "FMT_SYS.ROM"}) {
		auto path = cpputil::ExpandFileName(cpputil::MakeFullPathName(directory, name), specialPaths);
		std::error_code ignored;
		if (!std::filesystem::is_regular_file(path, ignored)) {
			missing.push_back(name);
		}
	}
	return missing;
}

}

@implementation TownsVirtualMachine {
	std::unique_ptr<Session> _session;
}

- (instancetype)init {
	if ((self = [super init])) {
		_defaultROMDirectoryURL = [TownsSupportDirectoryURL() URLByAppendingPathComponent:@"bios"];
	}
	return self;
}

- (void)dealloc {
	if (_session) {
		_session->commandQueue.send("Q");
		_session->vmThread.join();
	}
}

- (BOOL)isRunning {
	return _session != nullptr;
}

- (BOOL)startWithProfile:(TownsProfileDocument *)document error:(NSError **)error {
	auto fail = [error](TownsVirtualMachineError code, NSString *description) {
		if (error) {
			*error = makeError(code, description);
		}
		return NO;
	};

	if (_session) {
		return fail(TownsVirtualMachineErrorAlreadyRunning,
					NSLocalizedString(@"The virtual machine is already running.", nil));
	}

	auto profile = [document startParameters];
	const std::map<std::string, std::string> specialPaths(profile.specialPath.begin(), profile.specialPath.end());
	if (profile.ROMPath.empty() || !missingROMFiles(profile.ROMPath, specialPaths).empty()) {
		profile.ROMPath = self.defaultROMDirectoryURL.fileSystemRepresentation;
	}
	if (document.cmosPath.length == 0) {
		[NSFileManager.defaultManager createDirectoryAtURL:TownsSupportDirectoryURL() withIntermediateDirectories:YES attributes:nil error:nil];
	}

	auto missing = missingROMFiles(profile.ROMPath, specialPaths);
	if (!missing.empty()) {
		NSMutableArray<NSString *> *names = [NSMutableArray array];
		for (const auto &name : missing) {
			[names addObject:@(name.c_str())];
		}
		return fail(TownsVirtualMachineErrorMissingROM,
					[NSString stringWithFormat:NSLocalizedString(@"Missing ROM files: %@", nil),
											   [names componentsJoinedByString:@", "]]);
	}

	auto session = std::make_unique<Session>();
	if (i486DXCommon::HIGH_FIDELITY == profile.CPUFidelityLevel) {
		session->makeMachine<i486DXHighFidelity>();
	} else {
		session->makeMachine<i486DXDefaultFidelity>();
	}
	if (!FMTownsCommon::Setup(*session->towns, &session->outsideWorld, session->window, profile)) {
		// 코어가 이유를 남기지 않는 경우(Marty 전용 ROM 이 없을 때 등)도 있다.
		NSString *reason = [NSString stringWithUTF8String:session->towns->vmAbortReason.c_str()];
		return fail(TownsVirtualMachineErrorSetupFailed,
					reason.length > 0 ? reason : NSLocalizedString(@"The virtual machine could not be set up. Check that the ROM folder has the files for the selected model.", nil));
	}

	session->displaySettings = makeDisplaySettings(profile);
	// 마우스는 배율을 적용한 게스트 좌표로 전달하므로 코어가 다시 배율을 적용하지 않게 한다.
	session->window->shared.scalingX = session->outsideWorld.scalingX = 100;
	session->window->shared.scalingY = session->outsideWorld.scalingY = 100;
	session->window->Start();
	session->run();
	_session = std::move(session);
	return YES;
}

- (void)sendCommand:(NSString *)command {
	if (_session) {
		_session->commandQueue.send(command.UTF8String);
	}
}

- (void)powerOff {
	[self sendCommand:@"Q"];
}

- (void)processInterval {
	if (!_session) {
		return;
	}
	_session->processInterval();
	if (!_session->window->CheckVMClosed()) {
		return;
	}
	_session->vmThread.join();
	_session->window->Stop();
	_session.reset();
	if (self.didStopHandler) {
		self.didStopHandler();
	}
}

#pragma mark - 메뉴 동작

- (TownsMachineState)machineState {
	return _session ? _session->commandQueue.state().machine : TownsMachineState{};
}

- (NSString *)gamePortDeviceAtIndex:(NSInteger)port {
	if (!_session || port < 0 || port >= TOWNS_NUM_GAMEPORTS) {
		return nil;
	}
	return @(TownsGamePortEmuToStr(_session->commandQueue.state().gamePort[port]).c_str());
}

- (NSURL *)unsavedFloppyURL {
	return _session ? makeFileURL(_session->commandQueue.state().unsavedFloppyPath) : nil;
}

- (NSURL *)cdImageURL {
	return _session ? makeFileURL(_session->commandQueue.state().cdImagePath) : nil;
}

- (NSURL *)floppyImageURLAtDrive:(NSInteger)drive {
	if (!_session || drive < 0 || drive >= 2) {
		return nil;
	}
	return makeFileURL(_session->commandQueue.state().floppyImagePaths[drive]);
}

- (void)performFileOperation:(TownsFileOperation)operation
					   atURL:(NSURL *)url
				  completion:(void (^)(NSError *))completion {
	if (!_session) {
		return;
	}
	std::string path = url.fileSystemRepresentation;
	_session->commandQueue.perform([operation, path, completion, name = url.lastPathComponent](TownsThread &vmThread, FMTownsCommon &towns) {
		auto reason = performFileOperation(operation, path, vmThread, towns);
		NSError *error = nil;
		if (!reason.empty()) {
			NSString *description = [NSString stringWithFormat:NSLocalizedString(@"“%@” could not be read or written.", nil), name];
			NSMutableDictionary *userInfo = [@{NSLocalizedDescriptionKey: description} mutableCopy];
			if (reason != "?") {
				userInfo[NSLocalizedRecoverySuggestionErrorKey] = @(reason.c_str());
			}
			error = [NSError errorWithDomain:TownsVirtualMachineErrorDomain
										code:TownsVirtualMachineErrorFileOperationFailed
									userInfo:userInfo];
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			completion(error);
		});
	});
}

+ (NSData *)blankFloppyImageWithKilobytes:(NSInteger)kilobytes pathExtension:(NSString *)pathExtension {
	std::vector<unsigned char> image;
	switch (kilobytes) {
	case 640:
		image = Get640KBFloppyDiskImage();
		break;
	case 720:
		image = Get720KBFloppyDiskImage();
		break;
	case 1232:
		image = Get1232KBFloppyDiskImage();
		break;
	case 1440:
		image = Get1440KBFloppyDiskImage();
		break;
	default:
		return nil;
	}
	NSString *format = pathExtension.lowercaseString;
	if ([@[@"d77", @"d88", @"rdd"] containsObject:format]) {
		D77File disk;
		disk.SetRawBinary(image);
		image = [format isEqualToString:@"rdd"] ? disk.MakeRDDImage() : disk.MakeD77Image();
	}
	return image.empty() ? nil : [NSData dataWithBytes:image.data() length:image.size()];
}

+ (NSString *)defaultKeyMappingText {
	std::string text;
	for (const auto &line : FsSimpleWindowConnection().MakeDefaultKeyMappingText()) {
		text += line + "\n";
	}
	return @(text.c_str());
}

+ (NSArray<NSString *> *)tips {
	NSMutableArray<NSString *> *tips = [NSMutableArray array];
	for (const auto &tip : TownsTips::GetTips()) {
		[tips addObject:@(tip.c_str())];
	}
	return tips;
}

+ (BOOL)showsTipOnStartup {
	return loadOptions().showTips;
}

+ (void)setShowsTipOnStartup:(BOOL)showsTipOnStartup {
	auto options = loadOptions();
	options.showTips = showsTipOnStartup;
	cpputil::WriteTextFile(optionsPath(), options.Serialize());
}

#pragma mark - 화면

- (TownsDisplaySettings)displaySettings {
	return _session ? _session->displaySettings : TownsDisplaySettings{};
}

- (TownsStatus)status {
	TownsStatus status{};
	if (!_session) {
		return status;
	}
	std::lock_guard<std::mutex> lock(_session->window->renderingLock);
	const auto &info = _session->window->sharedEx.statusBarInfo;
	status.cdBusy = info.cdAccessLamp;
	for (int drive = 0; drive < 4; ++drive) {
		status.floppyBusyMask |= info.fdAccessLamp[drive] << drive;
	}
	for (int device = 0; device < 6; ++device) {
		status.scsiBusyMask |= info.scsiAccessLamp[device] << device;
	}
	status.showsStrikeCommanderGuide = info.strikeCommanderSpecial;
	status.showsRocketRangerGuide = info.rocketRangerSpecial;
	status.rocketRangerTiming = info.rocketRangerTiming;
	status.rocketRangerSpeed = info.rocketRangerSpeed;
	status.rocketRangerNecessarySpeed = info.rocketRangerNecessarySpeed;
	status.rocketRangerPosition = info.rocketRangerPosition;
	return status;
}

- (void)readFrameWithHandler:(void (NS_NOESCAPE ^)(const void *, NSInteger, NSInteger))handler {
	if (!_session) {
		return;
	}
	std::lock_guard<std::mutex> lock(_session->window->renderingLock);
	const auto &image = _session->window->winThr.mostRecentImage;
	if (image.wid > 0 && image.hei > 0 && image.rgba.size() >= (size_t)image.wid * image.hei * 4) {
		handler(image.rgba.data(), image.wid, image.hei);
	}
}

#pragma mark - 입력

- (BOOL)isMouseCaptured {
	return _session && _session->mouseCaptured;
}

- (void)setMouseCaptured:(BOOL)mouseCaptured {
	if (_session) {
		_session->setMouseCaptured(mouseCaptured);
	}
}

- (void)keyDown:(NSInteger)key {
	if (_session && key > FSKEY_NULL && key < FSKEY_NUM_KEYCODE) {
		_session->input().keyCode.push_back((unsigned int)key);
		_session->input().keyState[key] = 1;
	}
}

- (void)keyUp:(NSInteger)key {
	if (_session && key > FSKEY_NULL && key < FSKEY_NUM_KEYCODE) {
		_session->input().keyState[key] = 0;
	}
}

- (void)typeCharacter:(unichar)character {
	if (_session && character >= ' ' && character < 0x7f) {
		_session->input().charCode.push_back(character);
	}
}

- (void)releaseAllInput {
	if (!_session) {
		return;
	}
	auto &input = _session->input();
	std::fill(std::begin(input.keyState), std::end(input.keyState), 0);
	const int states[] = {input.lastKnownMouse.lb, input.lastKnownMouse.mb, input.lastKnownMouse.rb};
	for (int button = 0; button < 3; ++button) {
		if (states[button]) {
			_session->setMouseButton(button, false);
		}
	}
}

- (void)moveMouseTo:(CGPoint)location {
	if (_session) {
		auto &mouse = _session->input().lastKnownMouse;
		mouse.mx = (int)floor(location.x);
		mouse.my = (int)floor(location.y);
		_session->commandQueue.perform([x = mouse.mx, y = mouse.my](TownsThread &, FMTownsCommon &towns) {
			towns.NotifyLastKnownHostMousePosition(x, y);
		});
	}
}

- (void)moveMouseByDeltaX:(NSInteger)deltaX deltaY:(NSInteger)deltaY {
	if (self.mouseCaptured) {
		_session->input().mouseMoveXY[0] += (int)deltaX;
		_session->input().mouseMoveXY[1] += (int)deltaY;
	}
}

- (void)setMouseButton:(TownsMouseButton)button pressed:(BOOL)pressed {
	if (_session) {
		_session->setMouseButton((int)button, pressed);
	}
}

@end
