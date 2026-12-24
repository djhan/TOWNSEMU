#include <algorithm>

// 코어 헤더의 경고는 앱 코드 빌드에서 제외한다.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "cpputil.h"
#include "diskdrive.h"
#include "diskimg.h"
#include "fssimplewindow_connection.h"
#include "towns.h"
#pragma clang diagnostic pop

// Apple 헤더의 매크로가 코어 헤더의 식별자와 충돌하므로 반드시 마지막에 포함한다.
#import <XCTest/XCTest.h>
#import "TownsMIDIOutput.h"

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

@end
