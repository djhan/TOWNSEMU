#import <Foundation/Foundation.h>

@class TownsProfileDocument;

NS_ASSUME_NONNULL_BEGIN

extern NSErrorDomain const TownsVirtualMachineErrorDomain;

typedef NS_ERROR_ENUM(TownsVirtualMachineErrorDomain, TownsVirtualMachineError) {
	TownsVirtualMachineErrorAlreadyRunning = 1,
	TownsVirtualMachineErrorInvalidProfile,
	TownsVirtualMachineErrorMissingROM,
	TownsVirtualMachineErrorSetupFailed,
	TownsVirtualMachineErrorFileOperationFailed,
};

typedef NS_ENUM(NSInteger, TownsWindowMode) {
	TownsWindowModeNormal,
	TownsWindowModeMaximized,
	TownsWindowModeFullScreen,
	TownsWindowModeSpecifiedSize,
};

/// 프로필에 저장된 화면 설정.
typedef struct {
	/// 게스트 화면 한 픽셀의 크기(포인트).
	double scale;
	/// `YES` 이면 게스트 해상도가 바뀌어도 창 크기를 유지한다.
	bool keepsWindowSize;
	bool maintainsAspectRatio;
	TownsWindowMode windowMode;
	/// `windowMode` 가 `TownsWindowModeSpecifiedSize` 일 때의 화면 영역 크기.
	CGSize windowSize;
} TownsDisplaySettings;

/// 상태 표시줄에 표시할 드라이브 접근 상태와 특정 게임용 보조 정보.
typedef struct {
	bool cdBusy;
	/// 비트 n 이 켜져 있으면 해당 번호의 드라이브에 접근 중이다.
	uint8_t floppyBusyMask;
	uint8_t scsiBusyMask;
	bool showsStrikeCommanderGuide;
	bool showsRocketRangerGuide;
	int rocketRangerTiming;
	int rocketRangerSpeed;
	int rocketRangerNecessarySpeed;
	int rocketRangerPosition;
} TownsStatus;

typedef NS_ENUM(NSInteger, TownsMouseButton) {
	TownsMouseButtonLeft,
	TownsMouseButtonMiddle,
	TownsMouseButtonRight,
};

/// 메뉴의 선택 표시에 쓰는 가상 머신 설정.
typedef struct {
	bool isPaused;
	int cpuFrequency;
	/// `KEYBOARD` 명령의 모드 번호. 0 은 직접 입력, 1–3 은 번역 모드.
	int keyboardMode;
	bool cdInserted;
	/// 비트 n 은 해당 번호의 드라이브를 나타낸다.
	uint8_t floppyInsertedMask;
	uint8_t floppyWriteProtectedMask;
	/// 상태가 저장된 메모리 슬롯.
	uint32_t memorySlotMask;
	bool capturesWAV;
	bool capturesVGM;
	bool recordsEvents;
	bool playsEvents;
	/// 게임 포트별 버튼 0–7 의 연사 간격(밀리초). 0 이면 연사하지 않는다. 인덱스는 `포트 * 8 + 버튼`.
	int autoShotIntervals[16];
} TownsMachineState;

/// 결과를 확인해야 하는 파일 작업.
typedef NS_ENUM(NSInteger, TownsFileOperation) {
	TownsFileOperationInsertCD,
	TownsFileOperationInsertFloppy0,
	TownsFileOperationInsertFloppy1,
	TownsFileOperationSaveState,
	TownsFileOperationLoadState,
	TownsFileOperationLoadStateAndPause,
	TownsFileOperationSaveScreenshot,
	TownsFileOperationLoadSamplingWAV,
	TownsFileOperationSaveWAV,
	TownsFileOperationSaveVGM,
	TownsFileOperationLoadEventLog,
	TownsFileOperationSaveEventLog,
};

/// FM TOWNS 가상 머신의 수명주기를 관리하는 C++ 코어 브리지.
///
/// 에뮬레이션은 전용 스레드에서 실행되며, 이 클래스의 모든 메서드는 메인 스레드에서만 호출한다.
@interface TownsVirtualMachine : NSObject

/// 가상 머신 실행 여부. 종료 처리(CMOS · 디스크 저장)가 끝나야 `NO` 가 된다.
@property (nonatomic, readonly, getter=isRunning) BOOL running;

/// 가상 머신이 완전히 종료된 뒤 메인 스레드에서 호출된다.
@property (nonatomic, copy, nullable) void (^didStopHandler)(void);

/// 프로필의 폴더에 ROM 이 없을 때 쓰는 폴더. 처음에는 `~/Documents/Tsugaru_TOWNS/bios` 이다.
@property (nonatomic, copy) NSURL *defaultROMDirectoryURL;

/// 프로필로 가상 머신을 시작한다. 시작한 뒤에 프로필을 바꿔도 실행 중인 가상 머신에는 영향이 없다.
///
/// - Returns: 시작에 성공하면 `YES`.
- (BOOL)startWithProfile:(TownsProfileDocument *)document error:(NSError **)error NS_SWIFT_NAME(start(with:));

/// 코어 명령 문자열(`RESET`, `CDLOAD ...` 등)을 전송한다. 실행 중이 아니면 무시한다.
- (void)sendCommand:(NSString *)command;

/// 전원을 끈다. 종료가 완료되면 `didStopHandler` 가 호출된다.
- (void)powerOff;

/// 화면 · 입력 상태를 가상 머신과 교환하고 종료 여부를 확인한다. 실행 중에는 매 프레임 호출해야 한다.
- (void)processInterval;

#pragma mark - 메뉴 동작

@property (nonatomic, readonly) TownsMachineState machineState;

/// 게임 포트에 연결된 장치의 코어 이름(예: `MOUSE`, `PHYS0`). 실행 중이 아니면 `nil`.
- (nullable NSString *)gamePortDeviceAtIndex:(NSInteger)port;

/// 변경 내용을 저장하지 못한 플로피 이미지. 코어가 계속 다시 시도하며, 성공하면 `nil` 이 된다.
@property (nonatomic, readonly, nullable) NSURL *unsavedFloppyURL;

/// VM 스레드에서 파일 작업을 실행한다.
///
/// - Parameter completion: 메인 스레드에서 호출된다. 성공하면 `error` 는 `nil` 이다.
///   작업 전에 가상 머신이 종료되면 호출되지 않는다.
- (void)performFileOperation:(TownsFileOperation)operation
					   atURL:(NSURL *)url
				  completion:(void (^)(NSError *_Nullable error))completion
	NS_SWIFT_NAME(perform(_:at:completion:));

/// 포맷된 빈 플로피 디스크 이미지를 만든다.
///
/// - Parameters:
///   - kilobytes: 640, 720, 1232, 1440 중 하나.
///   - pathExtension: `d77`, `d88`, `rdd` 이면 해당 형식으로, 그 외에는 섹터만 담은 형식으로 만든다.
+ (nullable NSData *)blankFloppyImageWithKilobytes:(NSInteger)kilobytes
									 pathExtension:(NSString *)pathExtension;

@property (class, nonatomic, readonly) NSString *defaultKeyMappingText;
@property (class, nonatomic, readonly) NSArray<NSString *> *tips;

/// 앱을 시작할 때 도움말을 표시할지 여부. 기존 GUI 와 같은 `TsugaruOptions.txt` 에 저장한다.
@property (class, nonatomic) BOOL showsTipOnStartup;

#pragma mark - 화면

/// 시작한 프로필의 화면 설정.
@property (nonatomic, readonly) TownsDisplaySettings displaySettings;

@property (nonatomic, readonly) TownsStatus status;

/// 가장 최근 화면을 RGBA8 로 전달한다. 아직 화면이 없으면 호출하지 않는다.
///
/// - Parameter handler: `bytes` 는 블록 안에서만 유효하다.
- (void)readFrameWithHandler:(void (NS_NOESCAPE ^)(const void *bytes, NSInteger width, NSInteger height))handler
	NS_SWIFT_NAME(readFrame(_:));

#pragma mark - 입력

/// 게스트가 호스트 마우스 커서 표시를 허용하는지 여부.
@property (nonatomic, readonly) BOOL showsMouseCursor;

/// 마우스를 창에 가두고 이동량만 전달해야 하는지 여부.
@property (nonatomic, readonly) BOOL capturesMouse;

/// - Parameter key: `FSKEY_*` 키코드. 키 반복도 그대로 전달한다.
- (void)keyDown:(NSInteger)key;
- (void)keyUp:(NSInteger)key;

/// 번역 키보드 모드에서 사용할 ASCII 문자를 전달한다.
- (void)typeCharacter:(unichar)character;

/// 창이 포커스를 잃어 key up 을 받지 못할 때 모든 키와 버튼을 놓는다.
- (void)releaseAllInput;

/// - Parameter location: 게스트 화면의 픽셀 좌표. 왼쪽 위가 원점이다.
- (void)moveMouseTo:(CGPoint)location;
- (void)moveMouseByDeltaX:(NSInteger)deltaX deltaY:(NSInteger)deltaY;
- (void)setMouseButton:(TownsMouseButton)button pressed:(BOOL)pressed;

@end

NS_ASSUME_NONNULL_END
