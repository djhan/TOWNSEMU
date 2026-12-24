#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, TownsAcceleratorCard) {
	TownsAcceleratorCardNone,
	TownsAcceleratorCardFMT3631,
	TownsAcceleratorCardFMT3632,
};

/// 메모리에서 편집하는 `.Tsugaru` 프로필. 저장하기 전에는 파일을 바꾸지 않는다.
///
/// 경로에는 `${profiledir}`, `${progdir}` 를 쓸 수 있다. 화면에서 다루지 않는 항목도 읽은 그대로 다시 저장한다.
@interface TownsProfileDocument : NSObject

/// 기본값으로 채운 프로필. 저장할 위치는 정해지지 않는다.
- (instancetype)init NS_DESIGNATED_INITIALIZER;

/// 프로필을 읽는다. 파일이 없으면 기본값을 쓰고, 처음 저장할 때 만든다.
- (nullable instancetype)initWithContentsOfURL:(NSURL *)url error:(NSError **)error;

/// 파일에 저장하고 `fileURL` 을 바꾼다. 형식상 저장할 수 없는 값(경로의 큰따옴표 등)이 있으면 파일을 건드리지 않고 실패한다.
- (BOOL)writeToURL:(NSURL *)url error:(NSError **)error;

@property (nonatomic, readonly, nullable) NSURL *fileURL;
/// 마지막으로 읽거나 저장한 뒤 바뀐 내용이 있는지 여부.
@property (nonatomic, readonly, getter=isEdited) BOOL edited;

/// 프로필과 같은 폴더에 있는 파일의 경로를 `${profiledir}` 기준으로 바꾼다.
- (void)makePathsRelativeToProfile;

/// 실제로 사용할 CMOS 파일.
@property (nonatomic, readonly) NSURL *effectiveCMOSURL;

#pragma mark - 선택할 수 있는 값

/// 가상 키로 지정할 수 있는 FM TOWNS 키 이름.
@property (class, nonatomic, readonly) NSArray<NSString *> *townsKeyNames;
/// 게임별 보정 이름. `NONE` 은 포함하지 않는다.
@property (class, nonatomic, readonly) NSArray<NSString *> *applicationNames;
@property (class, nonatomic, readonly) NSInteger defaultVolume;

#pragma mark - 본체

@property (nonatomic) BOOL startsAutomatically;
@property (nonatomic, copy) NSString *romPath;
@property (nonatomic, copy) NSString *cmosPath;
/// 코어의 기종 이름. 지정하지 않으면 `UNKNOWN`.
@property (nonatomic, copy) NSString *model;
@property (nonatomic) NSInteger cpuFrequency;
@property (nonatomic) NSInteger memoryMegabytes;
@property (nonatomic) BOOL usesFPU;
@property (nonatomic) BOOL usesHighFidelityCPU;
@property (nonatomic) BOOL pretends386DX;
/// 카드를 고르면 고해상도에 맞춰 마우스 범위도 1280×1024 로 넓힌다.
@property (nonatomic) TownsAcceleratorCard acceleratorCard;
/// 코어의 부팅 키 이름. 지정하지 않으면 `NONE`.
@property (nonatomic, copy) NSString *bootKey;
@property (nonatomic) BOOL catchesUpRealTime;

#pragma mark - 화면

/// 100 이 원래 크기인 배율(%).
@property (nonatomic) NSInteger scaling;
@property (nonatomic) BOOL fitsImageToWindow;
@property (nonatomic) BOOL maintainsAspectRatio;
/// `TownsWindowMode` 의 값.
@property (nonatomic) NSInteger windowMode;
@property (nonatomic) NSInteger windowWidth;
@property (nonatomic) NSInteger windowHeight;
@property (nonatomic) BOOL showsScanLines;
@property (nonatomic) BOOL showsDamperWire;

#pragma mark - 디스크

@property (nonatomic, copy) NSString *cdPath;
/// 0 은 기본 속도, 그 외에는 배속.
@property (nonatomic) NSInteger cdSpeed;
/// FD0, FD1 의 이미지. 항상 2개.
@property (nonatomic, copy) NSArray<NSString *> *floppyPaths;
@property (nonatomic) BOOL protectsFloppy0;
@property (nonatomic) BOOL protectsFloppy1;
/// SCSI ID 0–6 의 하드 디스크 이미지. 항상 7개.
@property (nonatomic, copy) NSArray<NSString *> *hardDiskPaths;
@property (nonatomic) BOOL usesFastSCSI;
@property (nonatomic, copy) NSString *startupStatePath;

#pragma mark - 입력

/// 게임 포트 0, 1 에 연결할 장치의 코어 이름. 항상 2개.
@property (nonatomic, copy) NSArray<NSString *> *gamePortDevices;
/// 버튼을 누르고 있는 최대 시간(밀리초). 0 이면 제한하지 않는다. 인덱스는 `포트 * 2 + 버튼`.
@property (nonatomic, copy) NSArray<NSNumber *> *buttonHoldTimes NS_REFINED_FOR_SWIFT;
@property (nonatomic) NSInteger mouseIntegrationSpeed;
/// 파일 형식에 항목이 없어 저장되지 않는다.
@property (nonatomic) BOOL considersVRAMOffset;
@property (nonatomic) BOOL usesDifferentialMouse;
@property (nonatomic) NSInteger mouseMinimumX;
@property (nonatomic) NSInteger mouseMinimumY;
@property (nonatomic) NSInteger mouseMaximumX;
@property (nonatomic) NSInteger mouseMaximumY;
@property (nonatomic, copy) NSString *keyboardMode;
@property (nonatomic, copy) NSString *keyMappingPath;
/// `[키 이름, 컨트롤러, 버튼]` 의 목록.
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *virtualKeys NS_REFINED_FOR_SWIFT;
@property (nonatomic, copy) NSString *pauseKey;
/// `[키 이름, Ctrl, Shift, 명령]` 의 목록. Ctrl 과 Shift 는 `0` 또는 `1`.
@property (nonatomic, copy) NSArray<NSArray<NSString *> *> *hostShortcuts NS_REFINED_FOR_SWIFT;

#pragma mark - 조종간

@property (nonatomic) BOOL usesFlightStickMouse;
@property (nonatomic) NSInteger flightStickController;
@property (nonatomic) NSInteger flightStickCenterX;
@property (nonatomic) NSInteger flightStickCenterY;
@property (nonatomic) NSInteger flightStickScaleX;
@property (nonatomic) NSInteger flightStickScaleY;
@property (nonatomic) NSInteger flightStickDeadZonePercent;
@property (nonatomic) BOOL usesThrottle;
@property (nonatomic) NSInteger throttleController;
@property (nonatomic) NSInteger throttleAxis;

#pragma mark - 사운드

@property (nonatomic) NSInteger fmVolume;
@property (nonatomic) NSInteger pcmVolume;
@property (nonatomic) BOOL usesMaximumSoundBuffer;
@property (nonatomic) NSInteger midiCardCount;

#pragma mark - 기타

@property (nonatomic, copy) NSString *application;
@property (nonatomic, copy) NSArray<NSString *> *sharedFolders;
@property (nonatomic, copy) NSString *serialForwardingAddress;
@property (nonatomic) BOOL usesLANCard;
@property (nonatomic, copy) NSString *quickScreenshotFolder;
@property (nonatomic, copy) NSString *quickStatePath;
@property (nonatomic) NSInteger screenshotCropX;
@property (nonatomic) NSInteger screenshotCropY;
@property (nonatomic) NSInteger screenshotCropWidth;
@property (nonatomic) NSInteger screenshotCropHeight;
@property (nonatomic, copy) NSString *mapExpressionX;
@property (nonatomic, copy) NSString *mapExpressionY;

@end

NS_ASSUME_NONNULL_END
