#include "midi_interface.h"

#import "TownsMIDIOutput.h"

namespace {

void (^outputHandler)(NSData *) = nil;

/// 코어의 MIDI 출력을 앱으로 넘긴다. `null/midi_implement.cpp` 를 대신한다.
class MIDIOutput : public MIDI_Interface {
public:
	void SendCommand(const unsigned char message[]) override {
		send([NSData dataWithBytes:message length:messageLength(message[0])]);
	}

	/// - Parameter bytes: 앞뒤의 `F0` 와 `F7` 을 뺀 내용.
	void SendExclusiveCommand(const unsigned char bytes[], int length) override {
		NSMutableData *message = [NSMutableData dataWithCapacity:length + 2];
		const unsigned char start = 0xf0, end = 0xf7;
		[message appendBytes:&start length:1];
		[message appendBytes:bytes length:length];
		[message appendBytes:&end length:1];
		send(message);
	}

private:
	static NSUInteger messageLength(unsigned char status) {
		switch (status) {
		case 0xf1:
		case 0xf3:
			return 2;
		case 0xf2:
			return 3;
		}
		if (status >= 0xf0) {
			return 1;
		}
		return (status & 0xe0) == 0xc0 ? 2 : 3;
	}

	static void send(NSData *message) {
		if (outputHandler) {
			outputHandler(message);
		}
	}
};

}

MIDI_Interface *MIDI_Interface::Create() {
	return new MIDIOutput;
}

void MIDI_Interface::Delete(MIDI_Interface *interface) {
	delete static_cast<MIDIOutput *>(interface);
}

void TownsSetMIDIOutputHandler(void (^handler)(NSData *)) {
	outputHandler = [handler copy];
}
