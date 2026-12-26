#include <algorithm>

// 코어 헤더의 경고는 앱 코드 빌드에서 제외한다.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "cpputil.h"
#include "diskdrive.h"
#include "diskimg.h"
#include "fssimplewindow_connection.h"
#include "towns.h"
#include "yssimplesound.h"
#pragma clang diagnostic pop

// Apple 헤더의 매크로가 코어 헤더의 식별자와 충돌하므로 반드시 마지막에 포함한다.
#import <AVFoundation/AVFoundation.h>
#import <XCTest/XCTest.h>
#import "TownsMIDIOutput.h"

struct YsAVAudioEngine;
struct YsAVAudioStreamPlayer;
extern "C" {
YsAVAudioEngine *YsSimpleSound_OSX_CreateAudioEngine(void);
void YsSimpleSound_OSX_DeleteAudioEngine(YsAVAudioEngine *engine);
YsAVAudioStreamPlayer *YsSimpleSound_OSX_CreateStreamPlayer(YsAVAudioEngine *engine);
void YsSimpleSound_OSX_DeleteStreamPlayer(YsAVAudioStreamPlayer *player);
int YsSimpleSound_OSX_StartStreaming(YsAVAudioEngine *engine, YsAVAudioStreamPlayer *player);
int YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment(YsAVAudioEngine *engine, YsAVAudioStreamPlayer *player);
int YsSimpleSound_OSX_AddNextStreamingSegment(YsAVAudioEngine *engine, YsAVAudioStreamPlayer *player, long long int size,
											  const unsigned char wave[], unsigned int samplingRate, unsigned int channels);
}

/// `YsAVAudioEngine` 의 첫 번째 멤버인 `AVAudioEngine`.
static AVAudioEngine *audioEngine(YsAVAudioEngine *engine) {
	return (__bridge AVAudioEngine *)*(void **)engine;
}

/// 공용 코어에서 고친 버그가 되살아나지 않는지 확인한다.
@interface CoreRegressionTests : XCTestCase
@end

@implementation CoreRegressionTests {
	NSURL *_directory;
}

- (void)setUp {
	_directory = [NSFileManager.defaultManager.temporaryDirectory URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
	[NSFileManager.defaultManager createDirectoryAtURL:_directory withIntermediateDirectories:YES attributes:nil error:nil];
}

- (void)tearDown {
	[NSFileManager.defaultManager removeItemAtURL:_directory error:nil];
}

- (std::string)pathForName:(NSString *)name {
	return [_directory URLByAppendingPathComponent:name].fileSystemRepresentation;
}

- (void)testFullPathNameWithEmptyDirectory {
	XCTAssertEqual(cpputil::MakeFullPathName("", "a.txt"), "a.txt");
	XCTAssertEqual(cpputil::MakeFullPathName("dir", "a.txt"), "dir/a.txt");
	XCTAssertEqual(cpputil::MakeFullPathName("dir/", "a.txt"), "dir/a.txt");
}

/// 저장에 실패한 플로피 이미지는 수정된 상태로 남아, 저장할 수 있게 되면 다시 저장되어야 한다.
- (void)testFailedFloppySaveIsRetried {
	auto blank = Get1232KBFloppyDiskImage();
	auto sourcePath = [self pathForName:@"source.bin"];
	XCTAssertTrue(cpputil::WriteBinaryFile(sourcePath, blank.size(), blank.data()));

	DiskDrive::ImageFile image;
	XCTAssertTrue(image.LoadRAW(sourcePath));
	const std::vector<unsigned char> sector(1024, 0x5a);
	XCTAssertTrue(image.img.WriteSector(0, 0, 0, 1, sector.size(), sector.data()));
	XCTAssertTrue(image.img.IsModified());

	image.fName = [self pathForName:@"missing/disk.bin"];
	image.SaveIfModified();
	XCTAssertTrue(image.img.IsModified());

	image.fName = [self pathForName:@"disk.bin"];
	image.SaveIfModified();
	XCTAssertFalse(image.img.IsModified());
	auto saved = cpputil::ReadBinaryFile(image.fName);
	XCTAssertEqual(saved.size(), blank.size());
	XCTAssertEqual(std::count(saved.begin(), saved.begin() + 1024, 0x5a), 1024);
}

/// 재생한 RUN · SELECT 가 방향 입력이 아니라 해당 버튼으로 전달되어야 한다.
- (void)testEventPlaybackOfRunAndSelect {
	auto towns = std::make_unique<FMTownsTemplate<i486DXDefaultFidelity>>();
	const auto &port = towns->gameport.state.ports[0];
	const std::pair<const char *, const bool *> buttons[] = {{"RUN", &port.run}, {"SEL", &port.pause}};
	for (const auto &button : buttons) {
		auto path = [self pathForName:@"pad.evt"];
		cpputil::WriteTextFile(path, {std::string("EVT PAD0") + button.first + "DOWN", "T 0ms",
									  std::string("EVT PAD0") + button.first + "UP", "T 0ms"});
		XCTAssertTrue(towns->eventLog.LoadEventLog(path));
		towns->eventLog.BeginPlayback();
		towns->eventLog.Interval(*towns);
		XCTAssertTrue(*button.second, @"%s", button.first);
		XCTAssertFalse(port.left || port.right || port.up || port.down, @"%s", button.first);
		towns->eventLog.Interval(*towns);
		XCTAssertFalse(*button.second, @"%s", button.first);
	}
}

/// 긴 SysEx 와 메시지 중간의 실시간 메시지가 뒤따르는 메시지를 망가뜨리지 않아야 한다.
- (void)testMIDIMessages {
	NSMutableArray<NSData *> *messages = [NSMutableArray array];
	TownsSetMIDIOutputHandler(^(NSData *message) {
		[messages addObject:message];
	});
	auto towns = std::make_unique<FMTownsTemplate<i486DXDefaultFidelity>>();
	auto &card = towns->midi.state.cards[0];
	auto received = [&](std::vector<unsigned char> bytes) {
		[messages removeAllObjects];
		for (auto byte : bytes) {
			card.ByteSentFromVM(0, byte);
		}
		std::vector<std::vector<unsigned char>> result;
		for (NSData *message in messages) {
			auto start = (const unsigned char *)message.bytes;
			result.emplace_back(start, start + message.length);
		}
		return result;
	};
	using Messages = std::vector<std::vector<unsigned char>>;

	std::vector<unsigned char> exclusive(300, 0x11);
	exclusive.front() = 0xf0;
	exclusive.back() = 0xf7;
	XCTAssertTrue(received(exclusive) == Messages{exclusive});
	auto interrupted = exclusive;
	interrupted.insert(interrupted.begin() + 100, 0xf8);
	XCTAssertTrue(received(interrupted) == (Messages{{0xf8}, exclusive}));

	// 상태 바이트 없는 데이터는 버린다.
	XCTAssertTrue(received(std::vector<unsigned char>(40, 0x22)).empty());
	XCTAssertTrue(received({0x90, 60, 0xf8, 100, 62, 0xfe, 101}) == (Messages{{0xf8}, {0x90, 60, 100}, {0xfe}, {0x90, 62, 101}}));
	XCTAssertTrue(received({0xc1, 5, 6, 0xf6, 7, 0xe0, 1, 2}) == (Messages{{0xc1, 5}, {0xc1, 6}, {0xf6}, {0xe0, 1, 2}}));
	XCTAssertTrue(received({0xf0, 1, 0x90, 60, 100}) == (Messages{{0x90, 60, 100}}));

	// 리셋하면 켜진 카드에만 모든 음 끄기를 보내고, 받다 만 SysEx 는 버린다.
	received({0xf0, 1});
	[messages removeAllObjects];
	towns->midi.Reset();
	XCTAssertEqual(messages.count, 0u);
	XCTAssertTrue(received({0x90, 60, 100}).size() == 1);
	towns->midi.EnableCards(1);
	[messages removeAllObjects];
	towns->midi.Reset();
	XCTAssertEqual(messages.count, 2u * 16 * 3);
	TownsSetMIDIOutputHandler(nil);
}

/// 마우스가 움직이지 않았거나 게스트의 좌표를 알 수 없으면 게스트의 커서를 움직이지 않아야 한다.
- (void)testMouseIntegrationStaysInactiveWithoutCoordinate {
	auto towns = std::make_unique<FMTownsTemplate<i486DXDefaultFidelity>>();
	auto &port = towns->gameport.state.ports[1];
	port.device = TownsGamePort::MOUSE;
	FsSimpleWindowConnection outsideWorld;
	XCTAssertEqual(outsideWorld.lastMx, 0);
	XCTAssertEqual(outsideWorld.lastMy, 0);
	outsideWorld.ProcessMouse(*towns, 0, 0, 0, 0, 0);
	XCTAssertFalse(outsideWorld.mouseIntegrationActive);

	port.mouseMotion.Set(5, 5);
	outsideWorld.ProcessMouse(*towns, 0, 0, 0, 100, 100);
	XCTAssertFalse(outsideWorld.mouseIntegrationActive);
	XCTAssertEqual(port.mouseMotion.x(), 0);
	XCTAssertEqual(port.mouseMotion.y(), 0);
}

/// 이미지를 열지 못하면 드라이브의 상태가 그대로 남고, 열면 재생 중이던 CD 오디오가 멈춰야 한다.
- (void)testDiscImageChangesStateOnlyWhenLoaded {
	auto towns = std::make_unique<FMTownsTemplate<i486DXDefaultFidelity>>();
	auto &cdrom = towns->cdrom;
	auto &state = cdrom.state;
	state.discChanged = false;
	state.lidClosed = false;
	state.lidLocked = true;
	XCTAssertNotEqual(cdrom.LoadDiscImage([self pathForName:@"missing.iso"]), (unsigned int)DiscImage::ERROR_NOERROR);
	XCTAssertFalse(state.discChanged);
	XCTAssertFalse(state.lidClosed);
	XCTAssertTrue(state.lidLocked);

	const std::vector<unsigned char> sectors(2352 * 300);
	auto isoPath = [self pathForName:@"disc.iso"];
	XCTAssertTrue(cpputil::WriteBinaryFile(isoPath, 2048 * 300, sectors.data()));
	for (auto audioState : {TownsCDROM::CDDA_PLAYING, TownsCDROM::CDDA_PAUSED}) {
		state.CDDAState = audioState;
		XCTAssertEqual(cdrom.LoadDiscImage(isoPath), (unsigned int)DiscImage::ERROR_NOERROR);
		XCTAssertNotEqual(state.CDDAState, (unsigned int)audioState);
		XCTAssertTrue(state.discChanged);
		XCTAssertTrue(state.lidClosed);
		XCTAssertFalse(state.lidLocked);
	}
}

/// 프로필에 지정한 `.img` 도 메뉴에서 고를 때처럼 같은 이름의 `.cue` 로 열려야 한다.
- (void)testDiscImageOpensIMGThroughCueSheet {
	const std::vector<unsigned char> sectors(2352 * 300);
	auto imagePath = [self pathForName:@"disc.img"];
	XCTAssertTrue(cpputil::WriteBinaryFile(imagePath, sectors.size(), sectors.data()));
	cpputil::WriteTextFile([self pathForName:@"disc.cue"],
						   {"FILE \"disc.img\" BINARY", "  TRACK 01 MODE1/2352", "    INDEX 01 00:00:00"});
	DiscImage disc;
	XCTAssertEqual(disc.Open(imagePath), (unsigned int)DiscImage::ERROR_NOERROR);
	XCTAssertEqual(disc.fName, [self pathForName:@"disc.cue"]);
}

/// 스트리밍을 여러 번 시작하고 멈춰도, 늦게 도착한 완료 알림 때문에 버퍼 수가 어긋나지 않아야 한다.
- (void)testStreamingRestartsRepeatedly {
	const std::vector<unsigned char> silence(882 * 4);
	for (int session = 0; session < 3; ++session) {
		YsSoundPlayer player;
		YsSoundPlayer::Stream stream;
		player.Start();
		for (int round = 0; round < 5; ++round) {
			player.StartStreaming(stream);
			// 버퍼 네 개를 채운 뒤에는 재생한 만큼만 더 받는다. 300ms 에는 20ms 버퍼 15개와 여유분이 들어간다.
			int acceptedCount = 0;
			auto deadline = CFAbsoluteTimeGetCurrent() + 0.3;
			while (CFAbsoluteTimeGetCurrent() < deadline) {
				// 재생 속도가 다르면 변환하면서 입력의 끝을 넘어 읽지 않아야 한다.
				YsSoundPlayer::SoundData wave;
				auto samples = silence;
				wave.CreateFromSigned16bitStereo(round % 2 ? 48000 : 44100, samples);
				if (player.StreamPlayerReadyToAcceptNextNumSample(stream, 882) == YSTRUE) {
					XCTAssertEqual(player.AddNextStreamingSegment(stream, wave), YSOK);
					++acceptedCount;
				}
				usleep(500);
			}
			if (acceptedCount == 0) {
				XCTSkip(@"No audio output");
			}
			XCTAssertGreaterThan(acceptedCount, 4);
			XCTAssertLessThan(acceptedCount, 30);
			player.StopStreaming(stream);
		}
		player.End();
	}
}

/// 출력 장치가 바뀌어 엔진이 멈추면 다시 시작하고, 지우면 엔진이 남지 않아야 한다.
- (void)testAudioEngineRestartsAndIsReleased {
	__weak AVAudioEngine *weakEngine = nil;
	@autoreleasepool {
		auto *engine = YsSimpleSound_OSX_CreateAudioEngine();
		auto *player = YsSimpleSound_OSX_CreateStreamPlayer(engine);
		weakEngine = audioEngine(engine);
		XCTAssertNotNil(weakEngine);
		YsSimpleSound_OSX_StartStreaming(engine, player);
		const std::vector<unsigned char> silence(44100 / 50 * 4);
		auto fill = [&] {
			int count = 0;
			while (count < 100 && YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment(engine, player)) {
				YsSimpleSound_OSX_AddNextStreamingSegment(engine, player, silence.size(), silence.data(), 44100, 2);
				++count;
			}
			return count;
		};
		// 출력 장치가 없는 환경에서는 해제만 확인한다.
		if (audioEngine(engine).isRunning) {
			XCTAssertGreaterThanOrEqual(fill(), 4);
			[audioEngine(engine) stop];
			[NSNotificationCenter.defaultCenter postNotificationName:AVAudioEngineConfigurationChangeNotification
															  object:audioEngine(engine)];
			XCTAssertGreaterThanOrEqual(fill(), 4);
			XCTAssertTrue(audioEngine(engine).isRunning);
			usleep(200000);
			XCTAssertGreaterThan(fill(), 0);
		}
		// 코어는 엔진을 먼저 지운다.
		YsSimpleSound_OSX_DeleteAudioEngine(engine);
		YsSimpleSound_OSX_DeleteStreamPlayer(player);
	}
	for (int attempt = 0; attempt < 100 && weakEngine; ++attempt) {
		usleep(10000);
	}
	XCTAssertNil(weakEngine);
}

@end
