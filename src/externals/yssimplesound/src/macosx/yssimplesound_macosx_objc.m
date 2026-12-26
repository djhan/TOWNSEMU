#import <Cocoa/Cocoa.h>
#import <AVFoundation/AVFoundation.h>
#include <stdatomic.h>
#include <time.h>



#define PLAYBACK_RATE 44100
#define PLAYBACK_CHANNELS 2
#define STREAM_RING_FRAMES 16384 // Must be a power of two.
#define STREAM_REFILL_FRAMES 1323 // 30ms.  The next 20ms segment is accepted at or below this level, therefore up to 50ms is buffered.
#define STREAM_IDLE_NANOSEC 500000000ull // The VM stops sending waves when nothing is playing.  A longer interval is not an underrun.
#define STREAM_UNDERRUN_LOG_INTERVAL_NANOSEC 1000000000ull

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

/*! Convert signed 16-bit samples of one output channel to PLAYBACK_RATE.
	firstSample+numSamplesOut must be numSamplesIn*PLAYBACK_RATE/samplingRate or less.
*/
static void YsConvertSamples(float dst[],int64_t stride,int64_t firstSample,int64_t numSamplesOut,unsigned int ch,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels)
{
	const unsigned char *channelSrcPtr=wavByteData+2*ch*(numChannels-1);
	for(int64_t i=0; i<numSamplesOut; ++i)
	{
		const int64_t outIdx=firstSample+i;
		const int64_t srcIdx=(PLAYBACK_RATE==samplingRate ? outIdx : outIdx*samplingRate/PLAYBACK_RATE);
		const unsigned char *srcPtr=channelSrcPtr+2*numChannels*srcIdx;
		int data=(srcPtr[1]<<8)|srcPtr[0];
		data=(data&0x7FFF)-(data&0x8000);
		dst[i*stride]=(float)data/32768.0f;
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

	for(unsigned int ch=0; ch<PLAYBACK_CHANNELS; ++ch)
	{
		YsConvertSamples([PCMBufferPtr floatChannelData][ch],[PCMBufferPtr stride],0,numSamplesOut,ch,wavByteData,samplingRate,numChannels);
	}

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



/*! Single-producer single-consumer ring buffer between the VM thread and the real-time audio thread.
	The render block retains this object, not the C struct, so that a late callback never touches freed memory.

	Positions only increase.  The VM thread writes writePos and discardUntilPos, and the audio thread writes readPos.
*/
@interface YsAVStreamRing : NSObject
{
@public
	float samples[PLAYBACK_CHANNELS][STREAM_RING_FRAMES];
	_Atomic uint64_t writePos;
	_Atomic uint64_t discardUntilPos; // Samples before this position are skipped.
	_Atomic uint64_t readPos;
	_Atomic uint64_t numMissingFrames; // Frames filled with silence since the last segment.
}
@end

@implementation YsAVStreamRing
@end

/*! Runs in the real-time audio thread.  Must not lock, allocate, or send an Objective-C message.
*/
static void YsRenderStream(__unsafe_unretained YsAVStreamRing *ring,BOOL *isSilence,AVAudioFrameCount numFrames,AudioBufferList *output)
{
	// discardUntilPos must be read before writePos.  Otherwise it may be ahead of writePos.
	const uint64_t discardUntilPos=atomic_load_explicit(&ring->discardUntilPos,memory_order_acquire);
	const uint64_t writePos=atomic_load_explicit(&ring->writePos,memory_order_acquire);
	uint64_t readPos=atomic_load_explicit(&ring->readPos,memory_order_relaxed);
	if(readPos<discardUntilPos)
	{
		readPos=discardUntilPos;
	}

	const uint64_t numFramesFilled=writePos-readPos;
	const uint64_t numFramesCopy=(numFramesFilled<numFrames ? numFramesFilled : numFrames);
	const uint64_t offset=readPos%STREAM_RING_FRAMES;
	const uint64_t numFramesToEnd=STREAM_RING_FRAMES-offset;
	const uint64_t numFrames1=(numFramesCopy<numFramesToEnd ? numFramesCopy : numFramesToEnd);
	for(UInt32 ch=0; ch<output->mNumberBuffers && ch<PLAYBACK_CHANNELS; ++ch)
	{
		float *dst=(float *)output->mBuffers[ch].mData;
		memcpy(dst,ring->samples[ch]+offset,numFrames1*sizeof(float));
		memcpy(dst+numFrames1,ring->samples[ch],(numFramesCopy-numFrames1)*sizeof(float));
		memset(dst+numFramesCopy,0,(numFrames-numFramesCopy)*sizeof(float));
	}
	atomic_store_explicit(&ring->readPos,readPos+numFramesCopy,memory_order_release);

	if(numFramesCopy<numFrames)
	{
		atomic_fetch_add_explicit(&ring->numMissingFrames,numFrames-numFramesCopy,memory_order_relaxed);
	}
	*isSilence=(0==numFramesCopy);
}

struct YsAVAudioStreamPlayer
{
	void *ringPtr; // YsAVStreamRing
	void *enginePtr;
	void *sourceNodePtr;

	// Underrun log.  Used only in the VM thread.
	uint64_t lastSegmentTime; // 0 if there is no preceding segment.
	uint64_t lastLogTime;
	unsigned int numUnderruns;
	uint64_t numMissingFrames;
	uint64_t maxSegmentInterval;
};

extern struct YsAVAudioStreamPlayer *YsSimpleSound_OSX_CreateStreamPlayer(struct YsAVAudioEngine *engineInfoPtr);
extern void YsSimpleSound_OSX_DeleteStreamPlayer(struct YsAVAudioStreamPlayer *streamPlayer);

extern int YsSimpleSound_OSX_StartStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer);
extern void YsSimpleSound_OSX_StopStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer);
extern int YsSimpleSound_OSX_StreamPlayerReadyToAcceptNextSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer);
extern int YsSimpleSound_OSX_AddNextStreamingSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer,long long int sizeInBytes,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels);


/*! Discard samples that are not played yet.
*/
static void YsResetStreamPlayer(struct YsAVAudioStreamPlayer *streamPlayer)
{
	YsAVStreamRing *ring=YSOBJC_GET(YsAVStreamRing *,streamPlayer->ringPtr);
	atomic_store_explicit(&ring->discardUntilPos,atomic_load_explicit(&ring->writePos,memory_order_relaxed),memory_order_release);
	streamPlayer->lastSegmentTime=0;
}

static bool YsStreamRingAcceptsSegment(__unsafe_unretained YsAVStreamRing *ring)
{
	const uint64_t writePos=atomic_load_explicit(&ring->writePos,memory_order_relaxed);
	const uint64_t discardUntilPos=atomic_load_explicit(&ring->discardUntilPos,memory_order_relaxed);
	const uint64_t readPos=atomic_load_explicit(&ring->readPos,memory_order_acquire);
	// The audio thread may be still copying discarded samples.  They must not be overwritten until readPos moves.
	return writePos-(readPos<discardUntilPos ? discardUntilPos : readPos)<=STREAM_REFILL_FRAMES &&
	       writePos-readPos<=STREAM_RING_FRAMES/2;
}

/*! Log underruns at most once in a second.
	If the interval between waves is much longer than 20ms, the VM thread was late.  Otherwise the audio side was.
*/
static void YsLogUnderrun(struct YsAVAudioStreamPlayer *streamPlayer)
{
	YsAVStreamRing *ring=YSOBJC_GET(YsAVStreamRing *,streamPlayer->ringPtr);
	const uint64_t now=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
	const uint64_t numMissingFrames=atomic_exchange_explicit(&ring->numMissingFrames,0,memory_order_relaxed);
	const uint64_t interval=now-streamPlayer->lastSegmentTime;
	if(0!=numMissingFrames && 0!=streamPlayer->lastSegmentTime && interval<STREAM_IDLE_NANOSEC)
	{
		++streamPlayer->numUnderruns;
		streamPlayer->numMissingFrames+=numMissingFrames;
		if(streamPlayer->maxSegmentInterval<interval)
		{
			streamPlayer->maxSegmentInterval=interval;
		}
	}
	streamPlayer->lastSegmentTime=now;

	if(0!=streamPlayer->numUnderruns && STREAM_UNDERRUN_LOG_INTERVAL_NANOSEC<=now-streamPlayer->lastLogTime)
	{
		NSLog(@"FM/PCM/CD-DA underrun: %u time(s), %.1fms of silence, %.1fms max wave interval",
		      streamPlayer->numUnderruns,
		      (double)streamPlayer->numMissingFrames*1000.0/PLAYBACK_RATE,
		      (double)streamPlayer->maxSegmentInterval/1000000.0);
		streamPlayer->lastLogTime=now;
		streamPlayer->numUnderruns=0;
		streamPlayer->numMissingFrames=0;
		streamPlayer->maxSegmentInterval=0;
	}
}

struct YsAVAudioStreamPlayer *YsSimpleSound_OSX_CreateStreamPlayer(struct YsAVAudioEngine *engineInfoPtr)
{
	AVAudioEngine *enginePtr=YSOBJC_GET(AVAudioEngine *,engineInfoPtr->enginePtr);
	AVAudioFormat *audioFormatPtr=YSOBJC_GET(AVAudioFormat *,engineInfoPtr->primaryAudioFormatPtr);
	YsAVStreamRing *ring=[[YsAVStreamRing alloc] init];
	AVAudioSourceNode *sourceNodePtr=[[AVAudioSourceNode alloc] initWithFormat:audioFormatPtr renderBlock:^OSStatus(BOOL *isSilence,const AudioTimeStamp *timestamp,AVAudioFrameCount numFrames,AudioBufferList *output){
		YsRenderStream(ring,isSilence,numFrames,output);
		return noErr;
	}];
	[enginePtr attachNode:sourceNodePtr];
	[enginePtr connect:sourceNodePtr to:YSOBJC_GET(AVAudioMixerNode *,engineInfoPtr->mixerNodePtr) format:audioFormatPtr];

	struct YsAVAudioStreamPlayer *streamPlayer=(struct YsAVAudioStreamPlayer *)calloc(1,sizeof(struct YsAVAudioStreamPlayer));
	streamPlayer->ringPtr=YSOBJC_TRANSFER(ring);
	streamPlayer->enginePtr=YSOBJC_RETAIN(enginePtr); // May be deleted after YsAVAudioEngine.
	streamPlayer->sourceNodePtr=YSOBJC_TRANSFER(sourceNodePtr);
	return streamPlayer;
}

void YsSimpleSound_OSX_DeleteStreamPlayer(struct YsAVAudioStreamPlayer *streamPlayer)
{
	[YSOBJC_GET(AVAudioEngine *,streamPlayer->enginePtr) detachNode:YSOBJC_GET(AVAudioSourceNode *,streamPlayer->sourceNodePtr)];

	YSOBJC_RELEASE(streamPlayer->sourceNodePtr);
	YSOBJC_RELEASE(streamPlayer->ringPtr);
	YSOBJC_RELEASE(streamPlayer->enginePtr);
	free(streamPlayer);
}

/*! The source node plays whatever is in the ring buffer while the engine is running.  Nothing needs to be started.
*/
int YsSimpleSound_OSX_StartStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer)
{
	return NULL!=streamPlayer;
}

void YsSimpleSound_OSX_StopStreaming(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer)
{
	if(NULL!=streamPlayer)
	{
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
	}

	// The VM makes the next wave as soon as it is accepted.  If the engine is not running, nothing should be accepted or the VM runs ahead.
	return YsStreamRingAcceptsSegment(YSOBJC_GET(YsAVStreamRing *,streamPlayer->ringPtr)) && YES==[enginePtr isRunning];
}

int YsSimpleSound_OSX_AddNextStreamingSegment(struct YsAVAudioEngine *engineInfoPtr,struct YsAVAudioStreamPlayer *streamPlayer,long long int sizeInBytes,const unsigned char wavByteData[],unsigned int samplingRate,unsigned int numChannels)
{
	if(NULL==streamPlayer || 0==samplingRate || 0==numChannels)
	{
		return 0;
	}

	YsAVStreamRing *ring=YSOBJC_GET(YsAVStreamRing *,streamPlayer->ringPtr);
	const int64_t numSamplesOut=(sizeInBytes/2)/numChannels*PLAYBACK_RATE/samplingRate;
	if(numSamplesOut<=0 || STREAM_RING_FRAMES/2<numSamplesOut || true!=YsStreamRingAcceptsSegment(ring))
	{
		return 0;
	}

	const uint64_t writePos=atomic_load_explicit(&ring->writePos,memory_order_relaxed);
	const int64_t offset=writePos%STREAM_RING_FRAMES;
	const int64_t numSamplesToEnd=STREAM_RING_FRAMES-offset;
	const int64_t numSamples1=(numSamplesOut<numSamplesToEnd ? numSamplesOut : numSamplesToEnd);
	for(unsigned int ch=0; ch<PLAYBACK_CHANNELS; ++ch)
	{
		YsConvertSamples(ring->samples[ch]+offset,1,0,numSamples1,ch,wavByteData,samplingRate,numChannels);
		YsConvertSamples(ring->samples[ch],1,numSamples1,numSamplesOut-numSamples1,ch,wavByteData,samplingRate,numChannels);
	}
	atomic_store_explicit(&ring->writePos,writePos+numSamplesOut,memory_order_release);
	YsLogUnderrun(streamPlayer);
	return 1;
}
