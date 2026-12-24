//  `FsSimpleWindowConnection::WindowConnection` 중 OpenGL 에 의존하던 함수의 macOS 네이티브 구현.
//  나머지 멤버 함수는 `src/externals/connect_fssimplewindow` 의 공용 구현을 그대로 사용한다.

// 코어 헤더의 경고는 앱 코드 빌드에서 제외한다.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Weverything"
#include "fssimplewindow_connection.h"
#pragma clang diagnostic pop

void FsSimpleWindowConnection::WindowConnection::Start(void) {
	if (!winThrEx.gamePadInitialized) {
		YsGamePadInitialize();
		winThrEx.gamePadInitialized = true;
	}
}

void FsSimpleWindowConnection::WindowConnection::Stop(void) {
}

/// 새 화면을 합성하고 입력 상태를 VM 스레드와 교환한다. 메인 스레드에서 매 프레임 호출된다.
void FsSimpleWindowConnection::WindowConnection::Interval(void) {
	BaseInterval();

	auto &primary = winThrEx.primary;
	// GameController 는 앱 실행 후 비동기로 장치를 알려 주므로 개수 변화를 계속 확인한다.
	primary.gamePads.resize(YsGamePadGetNumDevices());
	PollGamePads();

	{
		std::lock_guard<std::mutex> lock(renderingLock);
		// 마우스 좌표는 게스트 화면 픽셀 단위로 전달한다.
		if (winThr.mostRecentImage.wid > 0 && winThr.mostRecentImage.hei > 0) {
			primary.winWid = winThr.mostRecentImage.wid;
			primary.winHei = winThr.mostRecentImage.hei;
		}
	}

	std::lock_guard<std::mutex> lock(deviceStateLock);
	winThr.VMClosed = shared.VMClosedFromVMThread;
	winThr.gamePadsNeedUpdate = shared.gamePadsNeedUpdate;
	if (sharedEx.readyToSend.EventEmpty()) {
		// VM 이 아직 가져가지 않은 이동량을 덮어쓰지 않도록 누적한다.
		primary.mouseMoveXY[0] += sharedEx.readyToSend.mouseMoveXY[0];
		primary.mouseMoveXY[1] += sharedEx.readyToSend.mouseMoveXY[1];
		sharedEx.readyToSend = primary;
		primary.CleanUpEvents();
	}
}

/// 화면은 `DisplayView` 가 `TownsVirtualMachine.readFrame(_:)` 으로 가져가 Metal 로 그린다.
void FsSimpleWindowConnection::WindowConnection::Render(bool) {
}
