// 브리지 안에서만 쓰는 C++ 인터페이스. `townsprofile.h` 를 먼저 포함해야 한다.
#import "TownsProfileDocument.h"

@interface TownsProfileDocument (Core)

/// 가상 머신에 넘길 설정. CMOS 경로와 `${이름}` 의 실제 폴더를 채운다.
- (TownsProfile)startParameters;

@end

/// 기존 GUI 와 공유하는 `~/Documents/Tsugaru_TOWNS` 폴더.
NSURL *TownsSupportDirectoryURL(void);
