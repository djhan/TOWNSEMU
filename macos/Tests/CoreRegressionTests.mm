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

@end
