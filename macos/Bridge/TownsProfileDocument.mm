#include <algorithm>
#include <map>
#include <set>
#include <type_traits>

// 코어 헤더의 경고는 앱 코드 빌드에서 제외한다.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "cpputil.h"
#include "townsdef.h"
#include "townsprofile.h"
#include "ym2612.h"
#pragma clang diagnostic pop

// Apple 헤더의 매크로가 코어 헤더의 식별자와 충돌하므로 반드시 마지막에 포함한다.
#import "TownsProfileDocument+Core.h"
#import "TownsVirtualMachine.h"

namespace {

NSString *makeString(const std::string &text) {
	// 다른 플랫폼에서 만든 프로필에는 UTF-8 이 아닌 경로가 있을 수 있다.
	return [NSString stringWithUTF8String:text.c_str()] ?: @"";
}

NSError *makeProfileError(NSString *description) {
	return [NSError errorWithDomain:TownsVirtualMachineErrorDomain
							   code:TownsVirtualMachineErrorInvalidProfile
						   userInfo:@{NSLocalizedDescriptionKey: description}];
}

/// 편집 중에만 필요한 빈 행을 없앤다.
TownsProfile withoutEmptyRows(TownsProfile profile) {
	auto &folders = profile.sharedDir;
	folders.erase(std::remove(folders.begin(), folders.end(), std::string()), folders.end());
	auto &shortcuts = profile.hostShortCutKeys;
	shortcuts.erase(std::remove_if(shortcuts.begin(), shortcuts.end(), [](const auto &shortcut) {
		return shortcut.hostKey.empty() || shortcut.hostKey == "NULL" || shortcut.cmdStr.empty();
	}), shortcuts.end());
	return profile;
}

}

NSURL *TownsSupportDirectoryURL(void) {
	NSURL *documentsURL = [NSFileManager.defaultManager URLsForDirectory:NSDocumentDirectory
															   inDomains:NSUserDomainMask].firstObject;
	return [documentsURL URLByAppendingPathComponent:@"Tsugaru_TOWNS" isDirectory:YES];
}

#define SCALAR_PROPERTY(type, getter, setter, field) \
	- (type)getter { \
		return (type)_profile.field; \
	} \
	- (void)setter:(type)value { \
		_profile.field = (std::remove_reference_t<decltype(_profile.field)>)value; \
	}

#define STRING_PROPERTY(getter, setter, field) \
	- (NSString *)getter { \
		return makeString(_profile.field); \
	} \
	- (void)setter:(NSString *)value { \
		_profile.field = value.UTF8String; \
	}

/// 코어가 이름과 번호를 서로 바꾸는 함수를 제공하는 항목.
#define NAMED_PROPERTY(getter, setter, field, toName, fromName) \
	- (NSString *)getter { \
		return makeString(toName(_profile.field)); \
	} \
	- (void)setter:(NSString *)value { \
		_profile.field = fromName(value.UTF8String); \
	}

/// 음수가 기본값을 뜻하는 음량.
#define VOLUME_PROPERTY(getter, setter, field) \
	- (NSInteger)getter { \
		return _profile.field < 0 ? TownsProfileDocument.defaultVolume : _profile.field; \
	} \
	- (void)setter:(NSInteger)value { \
		_profile.field = value == TownsProfileDocument.defaultVolume ? -1 : (int)value; \
	}

@implementation TownsProfileDocument {
	TownsProfile _profile;
	std::vector<std::string> _savedText;
}

- (instancetype)init {
	if ((self = [super init])) {
		_savedText = [self serializedText];
	}
	return self;
}

- (instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error {
	if (!(self = [self init])) {
		return nil;
	}
	_fileURL = [url copy];
	if (![NSFileManager.defaultManager fileExistsAtPath:url.path]) {
		return self;
	}
	// 읽지 못한 파일을 빈 프로필로 취급하면 저장할 때 원본을 잃는다.
	if (![NSData dataWithContentsOfURL:url options:0 error:error]) {
		return nil;
	}
	if (!_profile.Deserialize(cpputil::ReadTextFile(url.fileSystemRepresentation))) {
		if (error) {
			*error = makeProfileError(makeString(_profile.errorMsg));
		}
		return nil;
	}
	_savedText = [self serializedText];
	return self;
}

- (std::vector<std::string>)serializedText {
	return withoutEmptyRows(_profile).Serialize();
}

- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error {
	auto text = [self serializedText];
	TownsProfile restored;
	if (!restored.Deserialize(text) || restored.Serialize() != text) {
		if (error) {
			*error = makeProfileError(NSLocalizedString(@"A setting contains characters that cannot be saved, such as a quotation mark in a path.", nil));
		}
		return NO;
	}
	NSMutableData *data = [NSMutableData data];
	for (const auto &line : text) {
		[data appendBytes:line.data() length:line.size()];
		[data appendBytes:"\n" length:1];
	}
	if (![NSFileManager.defaultManager createDirectoryAtURL:url.URLByDeletingLastPathComponent
								withIntermediateDirectories:YES
												 attributes:nil
													  error:error] ||
		![data writeToURL:url options:NSDataWritingAtomic error:error]) {
		return NO;
	}
	_fileURL = [url copy];
	_savedText = std::move(text);
	return YES;
}

- (BOOL)isEdited {
	return [self serializedText] != _savedText;
}

- (NSURL *)directoryURL {
	return _fileURL.URLByDeletingLastPathComponent ?: TownsSupportDirectoryURL();
}

- (void)makePathsRelativeToProfile {
	_profile.MakeRelativePath(self.directoryURL.path.UTF8String, "${profiledir}");
}

- (TownsProfile)startParameters {
	auto profile = withoutEmptyRows(_profile);
	profile.specialPath = {
		{"progdir", NSBundle.mainBundle.resourceURL.fileSystemRepresentation},
		{"profiledir", self.directoryURL.fileSystemRepresentation},
	};
	if (profile.CMOSFName.empty()) {
		// 프로필 위치와 관계없이 기존 GUI 와 같은 파일을 공유한다.
		profile.CMOSFName = [TownsSupportDirectoryURL() URLByAppendingPathComponent:@"CMOS.DAT"].fileSystemRepresentation;
	}
	return profile;
}

- (NSURL *)effectiveCMOSURL {
	auto profile = [self startParameters];
	std::map<std::string, std::string> specialPaths(profile.specialPath.begin(), profile.specialPath.end());
	return [NSURL fileURLWithPath:makeString(cpputil::ExpandFileName(profile.CMOSFName, specialPaths))];
}

#pragma mark - 선택할 수 있는 값

+ (NSArray<NSString *> *)townsKeyNames {
	NSMutableOrderedSet<NSString *> *names = [NSMutableOrderedSet orderedSet];
	for (unsigned int code = 0; code < 256; ++code) {
		auto name = TownsKeyCodeToStr(code);
		if (TownsStrToKeyCode(name) != TOWNS_JISKEY_NULL) {
			[names addObject:makeString(name)];
		}
	}
	return names.array;
}

+ (NSArray<NSString *> *)applicationNames {
	std::set<std::string> names;
	for (unsigned int application = 0; application < TOWNS_NUM_APPSPECIFIC; ++application) {
		names.insert(TownsAppToStr(application));
	}
	names.erase(TownsAppToStr(TOWNS_APPSPECIFIC_NONE));
	NSMutableArray<NSString *> *result = [NSMutableArray array];
	for (const auto &name : names) {
		[result addObject:makeString(name)];
	}
	return result;
}

+ (NSInteger)defaultVolume {
	// RF5C68 의 기본값도 같다.
	return YM2612::WAVE_OUTPUT_AMPLITUDE_MAX_DEFAULT;
}

#pragma mark - 본체

SCALAR_PROPERTY(BOOL, startsAutomatically, setStartsAutomatically, autoStartOnLoad)
STRING_PROPERTY(romPath, setRomPath, ROMPath)
STRING_PROPERTY(cmosPath, setCmosPath, CMOSFName)
NAMED_PROPERTY(model, setModel, townsType, TownsTypeToStr, StrToTownsType)
SCALAR_PROPERTY(NSInteger, cpuFrequency, setCpuFrequency, freq)
SCALAR_PROPERTY(NSInteger, memoryMegabytes, setMemoryMegabytes, memSizeInMB)
SCALAR_PROPERTY(BOOL, usesFPU, setUsesFPU, useFPU)
SCALAR_PROPERTY(BOOL, pretends386DX, setPretends386DX, pretend386DX)
NAMED_PROPERTY(bootKey, setBootKey, bootKeyComb, TownsKeyCombToStr, TownsStrToKeyComb)
SCALAR_PROPERTY(BOOL, catchesUpRealTime, setCatchesUpRealTime, catchUpRealTime)

- (BOOL)usesHighFidelityCPU {
	return _profile.CPUFidelityLevel == i486DXCommon::HIGH_FIDELITY;
}

- (void)setUsesHighFidelityCPU:(BOOL)value {
	_profile.CPUFidelityLevel = value ? i486DXCommon::HIGH_FIDELITY : i486DXCommon::MID_FIDELITY;
}

- (TownsAcceleratorCard)acceleratorCard {
	return _profile.fmt3631 ? TownsAcceleratorCardFMT3631 : _profile.fmt3632 ? TownsAcceleratorCardFMT3632 : TownsAcceleratorCardNone;
}

- (void)setAcceleratorCard:(TownsAcceleratorCard)value {
	_profile.fmt3631 = value == TownsAcceleratorCardFMT3631;
	_profile.fmt3632 = value == TownsAcceleratorCardFMT3632;
	if (value != TownsAcceleratorCardNone) {
		_profile.mouseMaxX = 1280;
		_profile.mouseMaxY = 1024;
	}
}

#pragma mark - 화면

SCALAR_PROPERTY(NSInteger, scaling, setScaling, scaling)
SCALAR_PROPERTY(BOOL, fitsImageToWindow, setFitsImageToWindow, autoScaling)
SCALAR_PROPERTY(BOOL, maintainsAspectRatio, setMaintainsAspectRatio, maintainAspect)
SCALAR_PROPERTY(NSInteger, windowMode, setWindowMode, windowModeOnStartUp)
SCALAR_PROPERTY(NSInteger, windowWidth, setWindowWidth, windowSize[0])
SCALAR_PROPERTY(NSInteger, windowHeight, setWindowHeight, windowSize[1])
SCALAR_PROPERTY(BOOL, showsScanLines, setShowsScanLines, scanLineEffectIn15KHz)
SCALAR_PROPERTY(BOOL, showsDamperWire, setShowsDamperWire, damperWireLine)

#pragma mark - 디스크

STRING_PROPERTY(cdPath, setCdPath, cdImgFName)
SCALAR_PROPERTY(NSInteger, cdSpeed, setCdSpeed, cdSpeed)
SCALAR_PROPERTY(BOOL, protectsFloppy0, setProtectsFloppy0, fdImgWriteProtect[0])
SCALAR_PROPERTY(BOOL, protectsFloppy1, setProtectsFloppy1, fdImgWriteProtect[1])
SCALAR_PROPERTY(BOOL, usesFastSCSI, setUsesFastSCSI, fastSCSI)
STRING_PROPERTY(startupStatePath, setStartupStatePath, startUpStateFName)

- (NSArray<NSString *> *)floppyPaths {
	return @[makeString(_profile.fdImgFName[0]), makeString(_profile.fdImgFName[1])];
}

- (void)setFloppyPaths:(NSArray<NSString *> *)paths {
	for (NSUInteger drive = 0; drive < MIN(paths.count, 2); ++drive) {
		_profile.fdImgFName[drive] = paths[drive].UTF8String;
	}
}

- (NSArray<NSString *> *)hardDiskPaths {
	NSMutableArray<NSString *> *paths = [NSMutableArray array];
	for (const auto &image : _profile.scsiImg) {
		[paths addObject:makeString(image.imgFName)];
	}
	return paths;
}

- (void)setHardDiskPaths:(NSArray<NSString *> *)paths {
	for (NSUInteger device = 0; device < MIN(paths.count, TownsProfile::MAX_NUM_SCSI_DEVICES); ++device) {
		auto &image = _profile.scsiImg[device];
		image.imgFName = paths[device].UTF8String;
		image.imageType = image.imgFName.empty() ? TownsProfile::SCSIIMAGE_NONE : TownsProfile::SCSIIMAGE_HARDDISK;
	}
}

#pragma mark - 입력

SCALAR_PROPERTY(NSInteger, mouseIntegrationSpeed, setMouseIntegrationSpeed, mouseIntegrationSpeed)
SCALAR_PROPERTY(BOOL, considersVRAMOffset, setConsidersVRAMOffset, considerVRAMOffsetInMouseIntegration)
SCALAR_PROPERTY(BOOL, usesDifferentialMouse, setUsesDifferentialMouse, differentialMouseIntegration)
SCALAR_PROPERTY(NSInteger, mouseMinimumX, setMouseMinimumX, mouseMinX)
SCALAR_PROPERTY(NSInteger, mouseMinimumY, setMouseMinimumY, mouseMinY)
SCALAR_PROPERTY(NSInteger, mouseMaximumX, setMouseMaximumX, mouseMaxX)
SCALAR_PROPERTY(NSInteger, mouseMaximumY, setMouseMaximumY, mouseMaxY)
NAMED_PROPERTY(keyboardMode, setKeyboardMode, keyboardMode, TownsKeyboardModeToStr, TownsStrToKeyboardMode)
STRING_PROPERTY(keyMappingPath, setKeyMappingPath, keyMapFName)
STRING_PROPERTY(pauseKey, setPauseKey, pauseResumeKeyLabel)

- (NSArray<NSString *> *)gamePortDevices {
	return @[makeString(TownsGamePortEmuToStr(_profile.gamePort[0])), makeString(TownsGamePortEmuToStr(_profile.gamePort[1]))];
}

- (void)setGamePortDevices:(NSArray<NSString *> *)devices {
	for (NSUInteger port = 0; port < MIN(devices.count, 2); ++port) {
		_profile.gamePort[port] = TownsStrToGamePortEmu(devices[port].UTF8String);
	}
}

- (NSArray<NSNumber *> *)buttonHoldTimes {
	NSMutableArray<NSNumber *> *times = [NSMutableArray array];
	for (const auto &port : _profile.maxButtonHoldTime) {
		for (auto nanoseconds : port) {
			[times addObject:@(nanoseconds / 1000000)];
		}
	}
	return times;
}

- (void)setButtonHoldTimes:(NSArray<NSNumber *> *)times {
	for (NSUInteger index = 0; index < MIN(times.count, 4); ++index) {
		_profile.maxButtonHoldTime[index / 2][index % 2] = times[index].longLongValue * 1000000;
	}
}

- (NSArray<NSArray<NSString *> *> *)virtualKeys {
	NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
	for (const auto &key : _profile.virtualKeys) {
		[rows addObject:@[makeString(key.townsKey), @(std::max(0, key.physicalId)).stringValue, @(key.button).stringValue]];
	}
	return rows;
}

- (void)setVirtualKeys:(NSArray<NSArray<NSString *> *> *)rows {
	_profile.virtualKeys.clear();
	for (NSArray<NSString *> *row in rows) {
		_profile.virtualKeys.push_back({row[0].UTF8String, row[1].intValue, (unsigned int)row[2].intValue});
	}
}

- (NSArray<NSArray<NSString *> *> *)hostShortcuts {
	NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray array];
	for (const auto &shortcut : _profile.hostShortCutKeys) {
		[rows addObject:@[makeString(shortcut.hostKey), shortcut.ctrl ? @"1" : @"0", shortcut.shift ? @"1" : @"0", makeString(shortcut.cmdStr)]];
	}
	return rows;
}

- (void)setHostShortcuts:(NSArray<NSArray<NSString *> *> *)rows {
	_profile.hostShortCutKeys.clear();
	for (NSArray<NSString *> *row in rows) {
		_profile.hostShortCutKeys.push_back({row[0].UTF8String, (bool)row[1].boolValue, (bool)row[2].boolValue, row[3].UTF8String});
	}
}

#pragma mark - 조종간

SCALAR_PROPERTY(NSInteger, flightStickCenterX, setFlightStickCenterX, mouseByFlightstickCenterX)
SCALAR_PROPERTY(NSInteger, flightStickCenterY, setFlightStickCenterY, mouseByFlightstickCenterY)
SCALAR_PROPERTY(NSInteger, flightStickScaleX, setFlightStickScaleX, mouseByFlightstickScaleX)
SCALAR_PROPERTY(NSInteger, flightStickScaleY, setFlightStickScaleY, mouseByFlightstickScaleY)
SCALAR_PROPERTY(NSInteger, throttleAxis, setThrottleAxis, throttleAxis)

- (BOOL)usesFlightStickMouse {
	return _profile.mouseByFlightstickAvailable;
}

- (void)setUsesFlightStickMouse:(BOOL)value {
	_profile.mouseByFlightstickAvailable = value;
	if (value) {
		self.flightStickController = self.flightStickController;
	}
}

- (NSInteger)flightStickController {
	return std::max(0, _profile.mouseByFlightstickPhysicalId);
}

- (void)setFlightStickController:(NSInteger)value {
	_profile.mouseByFlightstickPhysicalId = (int)value;
}

- (NSInteger)flightStickDeadZonePercent {
	return lroundf(_profile.mouseByFlightstickZeroZoneX * 100);
}

- (void)setFlightStickDeadZonePercent:(NSInteger)value {
	_profile.mouseByFlightstickZeroZoneX = _profile.mouseByFlightstickZeroZoneY = value / 100.0f;
}

- (BOOL)usesThrottle {
	return _profile.throttlePhysicalId >= 0;
}

- (void)setUsesThrottle:(BOOL)value {
	_profile.throttlePhysicalId = value ? (int)self.throttleController : -1;
	// 스로틀을 쓰지 않는 프로필을 읽으면 축 번호가 -1 이다.
	_profile.throttleAxis = _profile.throttleAxis < 0 ? 2 : _profile.throttleAxis;
}

- (NSInteger)throttleController {
	return std::max(0, _profile.throttlePhysicalId);
}

- (void)setThrottleController:(NSInteger)value {
	_profile.throttlePhysicalId = (int)value;
}

#pragma mark - 사운드

VOLUME_PROPERTY(fmVolume, setFmVolume, fmVol)
VOLUME_PROPERTY(pcmVolume, setPcmVolume, pcmVol)
SCALAR_PROPERTY(BOOL, usesMaximumSoundBuffer, setUsesMaximumSoundBuffer, maximumSoundDoubleBuffering)
SCALAR_PROPERTY(NSInteger, midiCardCount, setMidiCardCount, nMidiCards)

#pragma mark - 기타

NAMED_PROPERTY(application, setApplication, appSpecificSetting, TownsAppToStr, TownsStrToApp)
STRING_PROPERTY(serialForwardingAddress, setSerialForwardingAddress, RS232CtoTCPAddr)
SCALAR_PROPERTY(BOOL, usesLANCard, setUsesLANCard, enableLAN)
STRING_PROPERTY(quickScreenshotFolder, setQuickScreenshotFolder, quickScrnShotDir)
STRING_PROPERTY(quickStatePath, setQuickStatePath, quickStateSaveFName)
SCALAR_PROPERTY(NSInteger, screenshotCropX, setScreenshotCropX, scrnShotX0)
SCALAR_PROPERTY(NSInteger, screenshotCropY, setScreenshotCropY, scrnShotY0)
SCALAR_PROPERTY(NSInteger, screenshotCropWidth, setScreenshotCropWidth, scrnShotWid)
SCALAR_PROPERTY(NSInteger, screenshotCropHeight, setScreenshotCropHeight, scrnShotHei)
STRING_PROPERTY(mapExpressionX, setMapExpressionX, mapXYExpression[0])
STRING_PROPERTY(mapExpressionY, setMapExpressionY, mapXYExpression[1])

- (NSArray<NSString *> *)sharedFolders {
	NSMutableArray<NSString *> *folders = [NSMutableArray array];
	for (const auto &folder : _profile.sharedDir) {
		[folders addObject:makeString(folder)];
	}
	return folders;
}

- (void)setSharedFolders:(NSArray<NSString *> *)folders {
	_profile.sharedDir.clear();
	for (NSString *folder in folders) {
		_profile.sharedDir.push_back(folder.UTF8String);
	}
}

@end
