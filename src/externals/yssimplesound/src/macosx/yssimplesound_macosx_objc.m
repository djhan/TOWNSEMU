#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>
#include <stdatomic.h>



#define PLAYBACK_RATE 44100
#define PLAYBACK_CHANNELS 2
#define STREAM_BUFFER_COUNT 4 // 20ms per buffer.  80ms in total.

/* C structs hold Objective-C objects as void *.
   YSOBJC_TRANSFER takes over an object just made by alloc, YSOBJC_RETAIN keeps an object owned by somebody else,
   and YSOBJC_RELEASE gives up either of them.
*/
#if !__has_feature(objc_arc)
#define YSOBJC_GET(type,ptr) ((type)(ptr))
#define YSOBJC_TRANSFER(obj) ((void *)(obj))
#define YSOBJC_RETAIN(obj) ((void *)[(obj) retain])
#define YSOBJC_RELEASE(ptr) [(id)(ptr) release]
#else
#define YSOBJC_GET(type,ptr) ((__bridge type)(ptr))
#define YSOBJC_TRANSFER(obj) ((void *)CFBridgingRetain(obj))
#define YSOBJC_RETAIN(obj) ((void *)CFBridgingRetain(obj))
#define YSOBJC_RELEASE(ptr) CFBridgingRelease(ptr)
#endif

/*! Counter shared with blocks that run in other threads.
	A block retains the counter, not the C struct, so that a late block never touches a freed struct.
	To ignore late blocks, replace the counter with a new one.
*/
@interface YsAVCounter : NSObject
{
@public
	atomic_int value;
}
@end

@implementation YsAVCounter
@end

struct YsAVAudioEngine
{
	void *enginePtr;
	void *mixerNodePtr;
	void *primaryPlayerNodePtr;
	void *primaryAudioFormatPtr;
	void *configurationChangeCounterPtr;
	void *configurationObserverPtr;
};

extern struct YsAVAudioEngine *YsSimpleSound_OSX_CreateAudioEngine(void);
extern void YsSimpleSound_OSX_DeleteAudioEngine(struct YsAVAudioEngine *engine);

static void YsStartEngine(AVAudioEngine *enginePtr)
{
	NSError *err=nil;
	if(YES!=[enginePtr startAndReturnError:&err])
	{
		printf("Error %ld\n",(long)[err code]);
		printf("%s\n",[[err localizedDescription] UTF8String]);
	}
}

/*! Convert signed 16-bit samples to PLAYBACK_RATE.  Number of output samples must be numSamplesIn*PLAYBACK_RATE/samplingRate or less.
*/
static void YsFillPCMBuffer(AVAudioPCMBuffer *PCMBufferPtr,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels)
{
	const int64_t numSamplesOut=[PCMBufferPtr frameLength];
	const int64_t stride=[PCMBufferPtr stride];
	for(unsigned int ch=0; ch<PLAYBACK_CHANNELS; ++ch)
	{
		const unsigned char *channelSrcPtr=wavByteData+2*ch*(numChannels-1);
		float *dstPtr=[PCMBufferPtr floatChannelData][ch];
		for(int64_t i=0; i<numSamplesOut; ++i)
		{
			const int64_t srcIdx=(PLAYBACK_RATE==samplingRate ? i : i*samplingRate/PLAYBACK_RATE);
			const unsigned char *srcPtr=channelSrcPtr+2*numChannels*srcIdx;
			int data=(srcPtr[1]<<8)|srcPtr[0];
			data=(data&0x7FFF)-(data&0x8000);
			dstPtr[i*stride]=(float)data/32768.0f;
		}
	}
}

struct YsAVAudioEngine *YsSimpleSound_OSX_CreateAudioEngine(void)
{
	struct YsAVAudioEngine *engineInfoPtr=(struct YsAVAudioEngine *)malloc(sizeof(struct YsAVAudioEngine));

	AVAudioEngine *enginePtr=[[AVAudioEngine alloc] init];
	AVAudioMixerNode *mixerNodePtr=[enginePtr mainMixerNode];
	AVAudioPlayerNode *primaryPlayerNodePtr=[[AVAudioPlayerNode alloc] init];
	AVAudioFormat *primaryAudioFormatPtr=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:PLAYBACK_RATE channels:PLAYBACK_CHANNELS];
	YsAVCounter *configurationChangeCounterPtr=[[YsAVCounter alloc] init];

	[enginePtr attachNode:primaryPlayerNodePtr];
	[enginePtr connect:primaryPlayerNodePtr to:mixerNodePtr format:primaryAudioFormatPtr];

	// The engine stops when the output device changes.  This block runs in an arbitrary thread, therefore it only leaves a note.
	// The thread that plays the sound restarts the engine in YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment.
	id observerPtr=[[NSNotificationCenter defaultCenter] addObserverForName:AVAudioEngineConfigurationChangeNotification object:enginePtr queue:nil usingBlock:^(NSNotification *notification){
		atomic_store(&configurationChangeCounterPtr->value,1);
	}];

	YsStartEngine(enginePtr);

	engineInfoPtr->enginePtr=YSOBJC_TRANSFER(enginePtr);
	engineInfoPtr->mixerNodePtr=YSOBJC_RETAIN(mixerNodePtr);
	engineInfoPtr->primaryPlayerNodePtr=YSOBJC_TRANSFER(primaryPlayerNodePtr);
	engineInfoPtr->primaryAudioFormatPtr=YSOBJC_TRANSFER(primaryAudioFormatPtr);
	engineInfoPtr->configurationChangeCounterPtr=YSOBJC_TRANSFER(configurationChangeCounterPtr);
	engineInfoPtr->configurationObserverPtr=YSOBJC_RETAIN(observerPtr);

	return engineInfoPtr;
}

void YsSimpleSound_OSX_DeleteAudioEngine(struct YsAVAudioEngine *engineInfoPtr)
{
	AVAudioEngine *enginePtr=YSOBJC_GET(AVAudioEngine *,engineInfoPtr->enginePtr);

	[[NSNotificationCenter defaultCenter] removeObserver:YSOBJC_GET(id,engineInfoPtr->configurationObserverPtr)];
	[enginePtr stop];
	[enginePtr detachNode:YSOBJC_GET(AVAudioPlayerNode *,engineInfoPtr->primaryPlayerNodePtr)];

	YSOBJC_RELEASE(engineInfoPtr->configurationObserverPtr);
	YSOBJC_RELEASE(engineInfoPtr->configurationChangeCounterPtr);
	YSOBJC_RELEASE(engineInfoPtr->primaryAudioFormatPtr);
	YSOBJC_RELEASE(engineInfoPtr->primaryPlayerNodePtr);
	YSOBJC_RELEASE(engineInfoPtr->mixerNodePtr);
	YSOBJC_RELEASE(engineInfoPtr->enginePtr);

	free(engineInfoPtr);
}

struct YsAVSound
{
	void *bufferCounterPtr; // YsAVCounter
	uint64_t samplingRate;

#if !__has_feature(objc_arc)
    AVAudioEngine *enginePtr;

    AVAudioPlayerNode *playerNodePtr;
    AVAudioPCMBuffer *PCMBufferPtr;
    AVAudioFormat *audioFormatPtr;
#else
	void *enginePtr;

	void *playerNodePtr;
	void *PCMBufferPtr;
	void *audioFormatPtr;
#endif
};


extern struct YsAVSound *YsSimpleSound_OSX_CreateSound(struct YsAVAudioEngine *engineInfoPtr,long long int sizeInBytes,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels);
extern void YsSimpleSound_OSX_DeleteSound(struct YsAVSound *ptr);
extern void YsSimpleSound_OSX_PlayOneShot(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);
extern void YsSimpleSound_OSX_PlayBackground(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);
extern void YsSimpleSound_OSX_SetVolume(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr,float vol);
extern void YsSimpleSound_OSX_Stop(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);
extern void YsSimpleSound_OSX_Pause(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);
extern void YsSimpleSound_OSX_Resume(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);
extern bool YsSimpleSound_OSX_IsPlaying(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);
extern double YsSimpleSound_OSX_GetCurrentPosition(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr);


struct YsAVSound *YsSimpleSound_OSX_CreateSound(struct YsAVAudioEngine *engineInfoPtr,long long int sizeInBytes,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels)
{
	int64_t numSamplesIn=(sizeInBytes/2)/numChannels;
	int64_t numSamplesOut=numSamplesIn;
	numSamplesOut*=PLAYBACK_RATE;
	numSamplesOut/=samplingRate;


    /* According to https://developer.apple.com/documentation/avfoundation/avaudioformat/1390416-initstandardformatwithsamplerate?language=objc
       the returned format always uses AVAudioPCMFormatFloat32.
    */
    AVAudioFormat *audioFormatPtr=[[AVAudioFormat alloc] initStandardFormatWithSampleRate:PLAYBACK_RATE channels:PLAYBACK_CHANNELS];

    AVAudioPCMBuffer *PCMBufferPtr=[[AVAudioPCMBuffer alloc] initWithPCMFormat:audioFormatPtr frameCapacity:numSamplesOut];
    [PCMBufferPtr setFrameLength:numSamplesOut];

	YsFillPCMBuffer(PCMBufferPtr,wavByteData,samplingRate,numChannels);

    AVAudioPlayerNode *playerNodePtr=[[AVAudioPlayerNode alloc] init];

#if !__has_feature(objc_arc)
    AVAudioEngine *enginePtr=(AVAudioEngine *)engineInfoPtr->enginePtr;
    AVAudioMixerNode *mixerNodePtr=(AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
#else
	AVAudioEngine *enginePtr=(__bridge AVAudioEngine *)engineInfoPtr->enginePtr;
	AVAudioMixerNode *mixerNodePtr=(__bridge AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
#endif

    [enginePtr attachNode:playerNodePtr];
    [enginePtr connect:playerNodePtr to:mixerNodePtr format:audioFormatPtr];


	struct YsAVSound *snd=NULL;
	snd=(struct YsAVSound *)malloc(sizeof(struct YsAVSound));
	snd->playerNodePtr=nil;
	snd->PCMBufferPtr=nil;
	snd->audioFormatPtr=nil;
	snd->bufferCounterPtr=YSOBJC_TRANSFER([[YsAVCounter alloc] init]);
	snd->samplingRate=samplingRate;

#if !__has_feature(objc_arc)
	snd->enginePtr=[enginePtr retain];
	snd->playerNodePtr=playerNodePtr;
	snd->PCMBufferPtr=PCMBufferPtr;
	snd->audioFormatPtr=audioFormatPtr;
#else
	snd->enginePtr=(void*)CFBridgingRetain(enginePtr);
	snd->playerNodePtr=(void*)CFBridgingRetain(playerNodePtr);
	snd->PCMBufferPtr=(void*)CFBridgingRetain(PCMBufferPtr);
	snd->audioFormatPtr=(void*)CFBridgingRetain(audioFormatPtr);
#endif

	return snd;
}

void YsSimpleSound_OSX_DeleteSound(struct YsAVSound *ptr)
{
#if !__has_feature(objc_arc)
    AVAudioEngine *enginePtr=ptr->enginePtr;
	AVAudioPlayerNode *playerNodePtr=ptr->playerNodePtr;
#else
	AVAudioEngine *enginePtr=(__bridge AVAudioEngine *)ptr->enginePtr;
	AVAudioPlayerNode *playerNodePtr=(__bridge AVAudioPlayerNode *)ptr->playerNodePtr;
#endif

	[enginePtr detachNode:playerNodePtr];

#if !__has_feature(objc_arc)
	[ptr->playerNodePtr release];
	[ptr->PCMBufferPtr release];
	[ptr->audioFormatPtr release];
	[ptr->enginePtr release];
#else
	CFBridgingRelease(ptr->playerNodePtr);
	CFBridgingRelease(ptr->PCMBufferPtr);
	CFBridgingRelease(ptr->audioFormatPtr);
	CFBridgingRelease(ptr->enginePtr);
#endif
	YSOBJC_RELEASE(ptr->bufferCounterPtr);
	free(ptr);
}

/* For future reference.  Lambda in Objective-C.  Another failure of Objective-C.
void (^YsAVPlayerCompletion)()=^()
{
	printf("Objective-C go to hell.\n");
};
See also http://fuckingblocksyntax.com/
*/

void YsSimpleSound_OSX_PlayOneShot(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
	if(nil!=ptr)
	{
#if !__has_feature(objc_arc)
	    AVAudioEngine *enginePtr=(AVAudioEngine *)engineInfoPtr->enginePtr;
	    AVAudioMixerNode *mixerNodePtr=(AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		AVAudioPlayerNode *playerNodePtr=ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=ptr->PCMBufferPtr;
#else
		AVAudioEngine *enginePtr=(__bridge AVAudioEngine *)engineInfoPtr->enginePtr;
		AVAudioMixerNode *mixerNodePtr=(__bridge AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		AVAudioPlayerNode *playerNodePtr=(__bridge AVAudioPlayerNode *)ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=(__bridge AVAudioPCMBuffer *)ptr->PCMBufferPtr;
#endif
		if(0<[PCMBufferPtr frameLength] && YES==[enginePtr isRunning]) // play throws an exception if the engine is not running.
		{
			[playerNodePtr play];
			/* The following line won't give an error, but not useful.
			[playerNodePtr scheduleBuffer:PCMBufferPtr completionHandler:YsAVPlayerCompletion()]; 
			*/

			YsAVCounter *bufferCounterPtr=YSOBJC_GET(YsAVCounter *,ptr->bufferCounterPtr);
			atomic_fetch_add(&bufferCounterPtr->value,1);
			[playerNodePtr scheduleBuffer:PCMBufferPtr completionHandler:^{
				atomic_fetch_sub(&bufferCounterPtr->value,1);
			}];
		}
	}
}

void YsSimpleSound_OSX_PlayBackground(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
	if(nil!=ptr)
	{
#if !__has_feature(objc_arc)
	    AVAudioEngine *enginePtr=(AVAudioEngine *)engineInfoPtr->enginePtr;
	    AVAudioMixerNode *mixerNodePtr=(AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		AVAudioPlayerNode *playerNodePtr=ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=ptr->PCMBufferPtr;
#else
		AVAudioEngine *enginePtr=(__bridge AVAudioEngine *)engineInfoPtr->enginePtr;
		AVAudioMixerNode *mixerNodePtr=(__bridge AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		AVAudioPlayerNode *playerNodePtr=(__bridge AVAudioPlayerNode *)ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=(__bridge AVAudioPCMBuffer *)ptr->PCMBufferPtr;
#endif

		if(0<[PCMBufferPtr frameLength] && YES==[enginePtr isRunning]) // play throws an exception if the engine is not running.
		{
			[playerNodePtr play];
			atomic_fetch_add(&YSOBJC_GET(YsAVCounter *,ptr->bufferCounterPtr)->value,1);
			[playerNodePtr scheduleBuffer:PCMBufferPtr atTime:nil options:AVAudioPlayerNodeBufferLoops completionHandler:^{
				/* How can I write a captured variable correctly? ->

				Surprise!  Surprise!
				According to:
					https://www.mikeash.com/pyblog/friday-qa-2011-06-03-objective-c-blocks-vs-c0x-lambdas-fight.html
				automatic reference counting does not apply to the captured variables.
				Sounds like I cannot stop the player simply by [playerNodePtr stop];
				*/
			}];
		}
	}
}

void YsSimpleSound_OSX_SetVolume(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr,float vol)
{
	if(nil!=ptr)
	{
	}
}

void YsSimpleSound_OSX_Stop(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
	if(nil!=ptr)
	{
#if !__has_feature(objc_arc)
	    AVAudioEngine *enginePtr=(AVAudioEngine *)engineInfoPtr->enginePtr;
	    AVAudioMixerNode *mixerNodePtr=(AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		__block AVAudioPlayerNode *playerNodePtr=ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=ptr->PCMBufferPtr;
#else
		AVAudioEngine *enginePtr=(__bridge AVAudioEngine *)engineInfoPtr->enginePtr;
		AVAudioMixerNode *mixerNodePtr=(__bridge AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		__block AVAudioPlayerNode *playerNodePtr=(__bridge AVAudioPlayerNode *)ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=(__bridge AVAudioPCMBuffer *)ptr->PCMBufferPtr;
#endif

		[playerNodePtr stop];
		// Apparently stop method also invokes the completionHandler.
		YSOBJC_RELEASE(ptr->bufferCounterPtr);
		ptr->bufferCounterPtr=YSOBJC_TRANSFER([[YsAVCounter alloc] init]);
	}
}

void YsSimpleSound_OSX_Pause(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
}

void YsSimpleSound_OSX_Resume(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
}

bool YsSimpleSound_OSX_IsPlaying(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
	if(nil!=ptr)
	{
#if !__has_feature(objc_arc)
		AVAudioPlayerNode *playerNodePtr=ptr->playerNodePtr;
#else
		AVAudioPlayerNode *playerNodePtr=(__bridge AVAudioPlayerNode *)ptr->playerNodePtr;
#endif
		// if(YES==[playerNodePtr isPlaying])  <- It didn't help.
		if(0<atomic_load(&YSOBJC_GET(YsAVCounter *,ptr->bufferCounterPtr)->value))
		{
			return true;
		}
	}
	return false;
}

double YsSimpleSound_OSX_GetCurrentPosition(struct YsAVAudioEngine *engineInfoPtr,struct YsAVSound *ptr)
{
	if(nil!=ptr)
	{
#if !__has_feature(objc_arc)
	    AVAudioEngine *enginePtr=(AVAudioEngine *)engineInfoPtr->enginePtr;
	    AVAudioMixerNode *mixerNodePtr=(AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		__block AVAudioPlayerNode *playerNodePtr=ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=ptr->PCMBufferPtr;
#else
		AVAudioEngine *enginePtr=(__bridge AVAudioEngine *)engineInfoPtr->enginePtr;
		AVAudioMixerNode *mixerNodePtr=(__bridge AVAudioMixerNode *)engineInfoPtr->mixerNodePtr;
		__block AVAudioPlayerNode *playerNodePtr=(__bridge AVAudioPlayerNode *)ptr->playerNodePtr;
		AVAudioPCMBuffer *PCMBufferPtr=(__bridge AVAudioPCMBuffer *)ptr->PCMBufferPtr;
#endif

		AVAudioTime *t=[playerNodePtr playerTimeForNodeTime:[playerNodePtr lastRenderTime]];
		uint64_t samplePos=[t sampleTime];

		return (double)samplePos/(double)PLAYBACK_RATE;
	}
	return 0.0;
}



struct YsAVAudioStreamPlayer
{
	int nextBufferIndex;
	int isStreaming;
	void *numBuffersFilledPtr; // YsAVCounter.  Incremented in the VM thread, decremented in the audio completion handler.

	void *enginePtr;
	void *playerNodePtr;
	void *PCMBufferPtr[STREAM_BUFFER_COUNT];
};

extern struct YsAVAudioStreamPlayer *YsSimpleSound_OSX_CreateStreamPlayer(struct YsAVAudioEngine *engineInfoPtr);
extern void YsSimpleSound_OSX_DeleteStreamPlayer(struct YsAVAudioStreamPlayer *streamPlayer);

extern int YsSimpleSound_OSX_StartStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer);
extern void YsSimpleSound_OSX_StopStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer);
extern int YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer);
extern int YsSimpleSound_OSX_AddNextStreamingSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer,long long int sizeInBytes,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels);


/*! Stop the player and discard scheduled buffers.
*/
static void YsResetStreamPlayer(struct YsAVAudioStreamPlayer *streamPlayer)
{
	// Apparently stop method also invokes the completionHandler, which may come late.  Let it decrement the old counter.
	YSOBJC_RELEASE(streamPlayer->numBuffersFilledPtr);
	streamPlayer->numBuffersFilledPtr=YSOBJC_TRANSFER([[YsAVCounter alloc] init]);
	[YSOBJC_GET(AVAudioPlayerNode *,streamPlayer->playerNodePtr) stop];
}

struct YsAVAudioStreamPlayer *YsSimpleSound_OSX_CreateStreamPlayer(struct YsAVAudioEngine *engineInfoPtr)
{
	AVAudioEngine *enginePtr=YSOBJC_GET(AVAudioEngine *,engineInfoPtr->enginePtr);
	AVAudioPlayerNode *playerNodePtr=[[AVAudioPlayerNode alloc] init];
	[enginePtr attachNode:playerNodePtr];
	[enginePtr connect:playerNodePtr
					to:YSOBJC_GET(AVAudioMixerNode *,engineInfoPtr->mixerNodePtr)
				format:YSOBJC_GET(AVAudioFormat *,engineInfoPtr->primaryAudioFormatPtr)];

	struct YsAVAudioStreamPlayer *streamPlayer=(struct YsAVAudioStreamPlayer *)calloc(1,sizeof(struct YsAVAudioStreamPlayer));
	streamPlayer->numBuffersFilledPtr=YSOBJC_TRANSFER([[YsAVCounter alloc] init]);
	streamPlayer->enginePtr=YSOBJC_RETAIN(enginePtr); // May be deleted after YsAVAudioEngine.
	streamPlayer->playerNodePtr=YSOBJC_TRANSFER(playerNodePtr);
	return streamPlayer;
}

void YsSimpleSound_OSX_DeleteStreamPlayer(struct YsAVAudioStreamPlayer *streamPlayer)
{
	AVAudioPlayerNode *playerNodePtr=YSOBJC_GET(AVAudioPlayerNode *,streamPlayer->playerNodePtr);
	[playerNodePtr stop];
	[YSOBJC_GET(AVAudioEngine *,streamPlayer->enginePtr) detachNode:playerNodePtr];

	for(int i=0; i<STREAM_BUFFER_COUNT; ++i)
	{
		if(NULL!=streamPlayer->PCMBufferPtr[i])
		{
			YSOBJC_RELEASE(streamPlayer->PCMBufferPtr[i]);
		}
	}
	YSOBJC_RELEASE(streamPlayer->numBuffersFilledPtr);
	YSOBJC_RELEASE(streamPlayer->playerNodePtr);
	YSOBJC_RELEASE(streamPlayer->enginePtr);
	free(streamPlayer);
}

int YsSimpleSound_OSX_StartStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer)
{
	if(NULL!=streamPlayer)
	{
		streamPlayer->isStreaming=1;
		// play throws an exception if the engine is not running.  It will start when an output device becomes available.
		if(YES==[YSOBJC_GET(AVAudioEngine *,engineInfoPtr->enginePtr) isRunning])
		{
			[YSOBJC_GET(AVAudioPlayerNode *,streamPlayer->playerNodePtr) play];
		}
		return 1;
	}
	return 0;
}

void YsSimpleSound_OSX_StopStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer)
{
	if(NULL!=streamPlayer)
	{
		streamPlayer->isStreaming=0;
		YsResetStreamPlayer(streamPlayer);
	}
}

int YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer)
{
	AVAudioEngine *enginePtr=YSOBJC_GET(AVAudioEngine *,engineInfoPtr->enginePtr);
	if(0!=atomic_exchange(&YSOBJC_GET(YsAVCounter *,engineInfoPtr->configurationChangeCounterPtr)->value,0))
	{
		YsResetStreamPlayer(streamPlayer);
		if(YES!=[enginePtr isRunning])
		{
			YsStartEngine(enginePtr);
		}
		if(0!=streamPlayer->isStreaming)
		{
			YsSimpleSound_OSX_StartStreaming(engineInfoPtr,streamPlayer);
		}
	}

	// The VM makes the next wave as soon as it is accepted.  If the engine is not running, nothing should be accepted or the VM runs ahead.
	if(atomic_load(&YSOBJC_GET(YsAVCounter *,streamPlayer->numBuffersFilledPtr)->value)<STREAM_BUFFER_COUNT && YES==[enginePtr isRunning])
	{
		return 1;
	}
	return 0;
}

int YsSimpleSound_OSX_AddNextStreamingSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer,long long int sizeInBytes,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels)
{
	if(NULL==streamPlayer || 0==samplingRate || 0==numChannels)
	{
		return 0;
	}

	YsAVCounter *numBuffersFilledPtr=YSOBJC_GET(YsAVCounter *,streamPlayer->numBuffersFilledPtr);
	const int64_t numSamplesOut=(sizeInBytes/2)/numChannels*PLAYBACK_RATE/samplingRate;
	if(STREAM_BUFFER_COUNT<=atomic_load(&numBuffersFilledPtr->value) || 0==numSamplesOut)
	{
		return 0;
	}

	void **slotPtr=&streamPlayer->PCMBufferPtr[streamPlayer->nextBufferIndex];
	if(NULL==*slotPtr || [YSOBJC_GET(AVAudioPCMBuffer *,*slotPtr) frameCapacity]<numSamplesOut)
	{
		if(NULL!=*slotPtr)
		{
			YSOBJC_RELEASE(*slotPtr);
		}
		*slotPtr=YSOBJC_TRANSFER([[AVAudioPCMBuffer alloc] initWithPCMFormat:YSOBJC_GET(AVAudioFormat *,engineInfoPtr->primaryAudioFormatPtr) frameCapacity:(AVAudioFrameCount)numSamplesOut]);
	}
	streamPlayer->nextBufferIndex=(streamPlayer->nextBufferIndex+1)%STREAM_BUFFER_COUNT;

	AVAudioPCMBuffer *PCMBufferPtr=YSOBJC_GET(AVAudioPCMBuffer *,*slotPtr);
	[PCMBufferPtr setFrameLength:(AVAudioFrameCount)numSamplesOut];
	YsFillPCMBuffer(PCMBufferPtr,wavByteData,samplingRate,numChannels);

	atomic_fetch_add(&numBuffersFilledPtr->value,1);
	[YSOBJC_GET(AVAudioPlayerNode *,streamPlayer->playerNodePtr) scheduleBuffer:PCMBufferPtr completionCallbackType:AVAudioPlayerNodeCompletionDataConsumed completionHandler:^(AVAudioPlayerNodeCompletionCallbackType callbackType){
		atomic_fetch_sub(&numBuffersFilledPtr->value,1);
	}];
	return 1;
}
