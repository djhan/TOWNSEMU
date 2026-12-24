#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 게스트가 보낸 완성된 MIDI 메시지를 받을 곳을 지정한다. 모든 MIDI 카드와 포트의 메시지를 함께 받는다.
///
/// `handler` 는 VM 스레드에서 호출되므로 바로 돌아와야 한다. 가상 머신을 시작하기 전에 지정할 것.
FOUNDATION_EXPORT void TownsSetMIDIOutputHandler(void (^_Nullable handler)(NSData *message));

NS_ASSUME_NONNULL_END
