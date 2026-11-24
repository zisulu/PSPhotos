//
//  PSAVAssetExportSession.m
//  PSPhotos
//
//  Created by zisu on 2019/7/23.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "PSAVAssetExportSession.h"
#import "PSDefines.h"
#import <sys/stat.h>

@interface PSAVExportTask : NSObject
@property (nonatomic, copy) NSURL *outputURL;
@property (nonatomic, copy) AVFileType outputFileType;
@property (nonatomic, copy) NSDictionary *videoInputSettings;
@property (nonatomic, copy) NSDictionary *videoSettings;
@property (nonatomic, copy) NSDictionary *audioSettings;
@property (nonatomic, strong) AVVideoComposition *videoComposition;
@property (nonatomic, strong) AVAudioMix *audioMix;
@property (nonatomic, copy) AVAudioTimePitchAlgorithm audioTimePitchAlgorithm;
@property (nonatomic, copy) NSArray *metadata;
@property (nonatomic) CMTimeRange timeRange;
@property (nonatomic) BOOL shouldOptimizeForNetworkUse;
@property (nonatomic, copy) PSAVExportSessionProgressHandler progressHandler;
@property (nonatomic, copy) PSAVExportSessionPixelBufferHandler pixelBufferHandler;
@property (nonatomic, weak) id<PSAVAssetExportSessionDelegate> delegate;
@property (nonatomic, copy) void (^completionHandler)(NSURL *outputURL);
@property (nonatomic, strong) PSAVAssetExportSession *session;
@property (nonatomic, strong) NSURL *workingDirectory;
@property (nonatomic, strong) AVAssetReader *reader;
@property (nonatomic, strong) AVAssetReader *interruptReader;
@property (nonatomic, strong) AVAssetWriter *writer;
@property (nonatomic, strong) AVAssetReaderVideoCompositionOutput *videoOutput;
@property (nonatomic, strong) AVAssetReaderAudioMixOutput *audioOutput;
@property (nonatomic, strong) AVAssetWriterInput *videoInput;
@property (nonatomic, strong) AVAssetWriterInput *audioInput;
@property (nonatomic, strong) AVAssetWriterInputPixelBufferAdaptor *adaptor;
@property (nonatomic) NSTimeInterval duration;
@property (nonatomic) BOOL videoContinuationPending;
@property (nonatomic) BOOL audioContinuationPending;
@property (nonatomic) BOOL didAppendSample;
@property (atomic) BOOL cancellationRequested;
@end

@implementation PSAVExportTask
@end

@interface PSAVAssetExportSession ()
@property (atomic, assign, readwrite) float progress;
@property (atomic, assign, readwrite) AVAssetExportSessionStatus status;
@property (nullable, atomic, strong, readwrite) NSError *error;
@end

@implementation PSAVAssetExportSession
{
    dispatch_queue_t _exportQueue;
    PSAVExportTask *_task;
    PSAVExportTask *_cancelTask;
}

static NSError *PSExportError(NSString *message)
{
    return [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorExportFailed userInfo:@{
        NSLocalizedDescriptionKey: message,
        NSLocalizedFailureReasonErrorKey: message,
    }];
}

+ (instancetype)exportSessionWithAsset:(AVAsset *)asset
{
    return [[PSAVAssetExportSession alloc] initWithAsset:asset];
}

- (instancetype)initWithAsset:(AVAsset *)asset
{
    self = [super init];
    if (self) {
        _asset = asset;
        _timeRange = CMTimeRangeMake(kCMTimeZero, kCMTimePositiveInfinity);
        _exportQueue = dispatch_queue_create("com.psphotos.asset-export", DISPATCH_QUEUE_SERIAL);
    }
    return self;
}

- (void)exportAsynchronouslyWithCompletionHandler:(void (^)(void))handler
{
    NSParameterAssert(handler != nil);
    [self ps_startExportWithCompletion:^(__unused NSURL *outputURL) {
        handler();
    }];
}

- (void)ps_startExportWithCompletion:(void (^)(NSURL *outputURL))handler
{
    PSAVExportTask *task = [PSAVExportTask new];
    task.outputURL = self.outputURL;
    task.outputFileType = self.outputFileType;
    task.videoInputSettings = self.videoInputSettings;
    task.videoSettings = self.videoSettings;
    task.audioSettings = self.audioSettings;
    task.videoComposition = self.videoComposition;
    task.audioMix = self.audioMix;
    task.audioTimePitchAlgorithm = self.audioTimePitchAlgorithm;
    task.metadata = self.metadata;
    task.timeRange = self.timeRange;
    task.shouldOptimizeForNetworkUse = self.shouldOptimizeForNetworkUse;
    task.progressHandler = self.progressHandler;
    task.pixelBufferHandler = self.pixelBufferHandler;
    task.delegate = self.delegate;
    task.completionHandler = handler;

    @synchronized (self) {
        _cancelTask = task;
    }

    dispatch_async(_exportQueue, ^{
        if (self->_task) {
            [self completeTask:self->_task status:AVAssetExportSessionStatusCancelled error:nil];
        }
        // Keep a standalone session alive until its terminal callback.
        task.session = self;
        self->_task = task;
        self.error = nil;
        self.progress = 0;
        self.status = AVAssetExportSessionStatusWaiting;
        if (task.cancellationRequested) {
            [self completeTask:task status:AVAssetExportSessionStatusCancelled error:nil];
            return;
        }
        if (!task.outputURL.isFileURL || task.outputFileType.length == 0) {
            [self failTask:task error:PSExportError(@"An output file URL and file type are required.")];
            return;
        }
        if (!CMTIME_IS_NUMERIC(task.timeRange.start) ||
            (!CMTIME_IS_POSITIVE_INFINITY(task.timeRange.duration) &&
             (!CMTIME_IS_NUMERIC(task.timeRange.duration) || CMTimeCompare(task.timeRange.duration, kCMTimeZero) <= 0))) {
            [self failTask:task error:PSExportError(@"The export time range is invalid.")];
            return;
        }
        [self loadTracksForTask:task videoTracks:nil];
    });
}

- (void)loadTracksForTask:(PSAVExportTask *)task videoTracks:(NSArray<AVAssetTrack *> *)videoTracks
{
    __weak typeof(self) weakSelf = self;
    __weak PSAVExportTask *weakTask = task;
    dispatch_queue_t queue = _exportQueue;
    [self.asset loadTracksWithMediaType:(videoTracks ? AVMediaTypeAudio : AVMediaTypeVideo) completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
        dispatch_async(queue, ^{
            typeof(self) self = weakSelf;
            PSAVExportTask *task = weakTask;
            if (!self || !task || self->_task != task) {
                return;
            }
            if (error || !tracks) {
                [self failTask:task error:error ?: PSExportError(@"The asset tracks could not be loaded.")];
            } else if (!videoTracks) {
                [self loadTracksForTask:task videoTracks:tracks];
            } else {
                NSError *setupError = nil;
                @try {
                    setupError = [self prepareTask:task videoTracks:videoTracks audioTracks:tracks];
                } @catch (NSException *exception) {
                    if (![exception.name isEqualToString:NSInvalidArgumentException] && ![exception.name isEqualToString:NSInternalInconsistencyException]) {
                        @throw;
                    }
                    setupError = PSExportError(exception.reason ?: @"The export configuration is invalid.");
                }
                if (setupError) {
                    [self failTask:task error:setupError];
                } else {
                    self.status = AVAssetExportSessionStatusExporting;
                    if (task.cancellationRequested) {
                        [self completeTask:task status:AVAssetExportSessionStatusCancelled error:nil];
                        return;
                    }
                    [self requestSamplesForTask:task video:YES];
                    [self requestSamplesForTask:task video:NO];
                    [self monitorWritingForTask:task];
                }
            }
        });
    }];
}

- (NSError *)prepareTask:(PSAVExportTask *)task videoTracks:(NSArray<AVAssetTrack *> *)videoTracks audioTracks:(NSArray<AVAssetTrack *> *)audioTracks
{
    if (videoTracks.count == 0 && audioTracks.count == 0) {
        return PSExportError(@"The asset has no audio or video tracks.");
    }

    struct stat info;
    if (lstat(task.outputURL.fileSystemRepresentation, &info) == 0) {
        return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:@{NSURLErrorKey: task.outputURL}];
    }

    NSError *error = nil;
    NSURL *directory = [[task.outputURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&error]) {
        return error ?: PSExportError(@"The export working directory could not be created.");
    }
    task.workingDirectory = directory;
    NSURL *workingURL = [directory URLByAppendingPathComponent:task.outputURL.lastPathComponent isDirectory:NO];
    task.reader = [AVAssetReader assetReaderWithAsset:self.asset error:&error];
    if (!task.reader) {
        return error ?: PSExportError(@"The asset reader could not be created.");
    }
    task.writer = [AVAssetWriter assetWriterWithURL:workingURL fileType:task.outputFileType error:&error];
    if (!task.writer) {
        return error ?: PSExportError(@"The asset writer could not be created.");
    }

    task.reader.timeRange = task.timeRange;
    task.writer.shouldOptimizeForNetworkUse = task.shouldOptimizeForNetworkUse;
    task.writer.metadata = task.metadata;
    CMTime assetDuration = self.asset.duration;
    task.duration = CMTimeGetSeconds(CMTIME_IS_NUMERIC(task.timeRange.duration) ? task.timeRange.duration : CMTimeSubtract(assetDuration, task.timeRange.start));

    if (videoTracks.count > 0) {
        task.videoOutput = [AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:videoTracks videoSettings:task.videoInputSettings];
        task.videoOutput.alwaysCopiesSampleData = NO;
        task.videoOutput.videoComposition = task.videoComposition ?: [self buildDefaultVideoCompositionWithTrack:videoTracks.firstObject settings:task.videoSettings duration:assetDuration];
        if (![task.reader canAddOutput:task.videoOutput]) {
            return PSExportError(@"The video output could not be added to the reader.");
        }
        [task.reader addOutput:task.videoOutput];

        NSDictionary *videoSettings = task.videoSettings;
        NSDictionary *compression = videoSettings[AVVideoCompressionPropertiesKey];
        NSNumber *legacyFrameRate = compression[AVVideoAverageNonDroppableFrameRateKey];
        if ([videoSettings[AVVideoCodecKey] isEqual:AVVideoCodecTypeH264] && legacyFrameRate) {
            // Older callers supplied this key to set the composition's frame rate.
            NSMutableDictionary *writerCompression = [compression mutableCopy];
            [writerCompression removeObjectForKey:AVVideoAverageNonDroppableFrameRateKey];
            if (!writerCompression[AVVideoExpectedSourceFrameRateKey] && legacyFrameRate.doubleValue > 0) {
                writerCompression[AVVideoExpectedSourceFrameRateKey] = legacyFrameRate;
            }
            NSMutableDictionary *writerSettings = [videoSettings mutableCopy];
            writerSettings[AVVideoCompressionPropertiesKey] = writerCompression;
            videoSettings = writerSettings;
        }
        task.videoInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
        if (![task.writer canAddInput:task.videoInput]) {
            return PSExportError(@"The video input could not be added to the writer.");
        }
        [task.writer addInput:task.videoInput];
        if (task.pixelBufferHandler || [task.delegate respondsToSelector:@selector(exportSession:processPixelBuffer:elapsedTime:)]) {
            id pixelFormat = task.videoInputSettings[(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey] ?: @(kCVPixelFormatType_32BGRA);
            CGSize size = task.videoOutput.videoComposition.renderSize;
            NSDictionary *attributes = @{
                (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: pixelFormat,
                (__bridge NSString *)kCVPixelBufferWidthKey: @(size.width),
                (__bridge NSString *)kCVPixelBufferHeightKey: @(size.height),
                @"IOSurfaceOpenGLESTextureCompatibility": @YES,
                @"IOSurfaceOpenGLESFBOCompatibility": @YES,
            };
            task.adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:task.videoInput sourcePixelBufferAttributes:attributes];
        }
    }

    if (audioTracks.count > 0) {
        task.audioOutput = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:audioTracks audioSettings:nil];
        task.audioOutput.audioTimePitchAlgorithm = task.audioTimePitchAlgorithm ?: AVAudioTimePitchAlgorithmSpectral;
        task.audioOutput.alwaysCopiesSampleData = NO;
        task.audioOutput.audioMix = task.audioMix;
        if (![task.reader canAddOutput:task.audioOutput]) {
            return PSExportError(@"The audio output could not be added to the reader.");
        }
        [task.reader addOutput:task.audioOutput];
        task.audioInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:task.audioSettings];
        if (![task.writer canAddInput:task.audioInput]) {
            return PSExportError(@"The audio input could not be added to the writer.");
        }
        [task.writer addInput:task.audioInput];
    }

    if (![task.writer startWriting] || ![task.reader startReading]) {
        return task.writer.error ?: task.reader.error ?: PSExportError(@"The asset reader or writer could not start.");
    }
    @synchronized (self) {
        if (task.cancellationRequested) {
            [task.reader cancelReading];
        } else {
            task.interruptReader = task.reader;
        }
    }
    [task.writer startSessionAtSourceTime:task.timeRange.start];
    return nil;
}

- (void)monitorWritingForTask:(PSAVExportTask *)task
{
    __weak typeof(self) weakSelf = self;
    __weak PSAVExportTask *weakTask = task;
    // A writer that fails under backpressure may stop making readiness callbacks.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), _exportQueue, ^{
        typeof(self) self = weakSelf;
        PSAVExportTask *task = weakTask;
        if (!self || !task || self->_task != task || task.cancellationRequested || (!task.videoInput && !task.audioInput)) {
            return;
        }
        if (task.writer.status != AVAssetWriterStatusWriting || task.reader.status == AVAssetReaderStatusFailed || task.reader.status == AVAssetReaderStatusCancelled) {
            [self failTask:task error:task.writer.error ?: task.reader.error];
        } else {
            [self monitorWritingForTask:task];
        }
    });
}

- (void)requestSamplesForTask:(PSAVExportTask *)task video:(BOOL)video
{
    AVAssetWriterInput *input = video ? task.videoInput : task.audioInput;
    __weak typeof(self) weakSelf = self;
    __weak PSAVExportTask *weakTask = task;
    [input requestMediaDataWhenReadyOnQueue:_exportQueue usingBlock:^{
        typeof(self) self = weakSelf;
        PSAVExportTask *task = weakTask;
        if (self && task && self->_task == task && !(video ? task.videoContinuationPending : task.audioContinuationPending)) {
            [self encodeSamplesForTask:task video:video];
        }
    }];
}

- (void)encodeSamplesForTask:(PSAVExportTask *)task video:(BOOL)video
{
    AVAssetWriterInput *input = video ? task.videoInput : task.audioInput;
    AVAssetReaderOutput *output = video ? (AVAssetReaderOutput *)task.videoOutput : task.audioOutput;
    if (!input || task.cancellationRequested) {
        return;
    }
    for (NSUInteger i = 0; i < 16; i++) {
        @autoreleasepool {
            if (task.writer.status != AVAssetWriterStatusWriting || task.reader.status == AVAssetReaderStatusFailed || task.reader.status == AVAssetReaderStatusCancelled) {
                [self failTask:task error:task.writer.error ?: task.reader.error];
                return;
            }
            if (!input.isReadyForMoreMediaData) {
                return;
            }

            CMSampleBufferRef sample = [output copyNextSampleBuffer];
            if (task.cancellationRequested) {
                if (sample) CFRelease(sample);
                [self completeTask:task status:AVAssetExportSessionStatusCancelled error:nil];
                return;
            }
            if (!sample) {
                if (task.reader.status == AVAssetReaderStatusFailed || task.reader.status == AVAssetReaderStatusCancelled || task.writer.status != AVAssetWriterStatusWriting) {
                    [self failTask:task error:task.reader.error ?: task.writer.error];
                    return;
                }
                [input markAsFinished];
                if (video) {
                    task.videoInput = nil;
                } else {
                    task.audioInput = nil;
                }
                if (!task.videoInput && !task.audioInput) {
                    [self finishWritingForTask:task];
                }
                return;
            }

            CMTime timestamp = CMSampleBufferGetPresentationTimeStamp(sample);
            CMTime elapsed = CMTimeSubtract(timestamp, task.timeRange.start);
            if (video) {
                double fraction = CMTimeGetSeconds(elapsed) / task.duration;
                if (isfinite(fraction) && task.duration > 0) {
                    self.progress = MAX(self.progress, (float)MIN(1.0, fraction));
                }
                if (!task.cancellationRequested && task.progressHandler) {
                    task.progressHandler(self, self.progress);
                }
            }
            if (task.cancellationRequested) {
                CFRelease(sample);
                return;
            }

            BOOL appended;
            id<PSAVAssetExportSessionDelegate> delegate = task.delegate;
            if (video && (task.pixelBufferHandler || [delegate respondsToSelector:@selector(exportSession:processPixelBuffer:elapsedTime:)])) {
                CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sample);
                if (pixelBuffer) {
                    pixelBuffer = task.pixelBufferHandler ? task.pixelBufferHandler(self, pixelBuffer, elapsed) :
                        [delegate exportSession:self processPixelBuffer:pixelBuffer elapsedTime:elapsed];
                }
                if (task.cancellationRequested) {
                    CFRelease(sample);
                    return;
                }
                appended = pixelBuffer && [task.adaptor appendPixelBuffer:pixelBuffer withPresentationTime:timestamp];
            } else {
                appended = [input appendSampleBuffer:sample];
            }
            CFRelease(sample);
            if (!appended) {
                [self failTask:task error:task.writer.error ?: task.reader.error ?: PSExportError(@"A media sample could not be written.")];
                return;
            }
            task.didAppendSample = YES;
        }
    }

    // Yield for cancel and the other input, even if AVFoundation remains ready.
    if (video) {
        task.videoContinuationPending = YES;
    } else {
        task.audioContinuationPending = YES;
    }
    dispatch_async(_exportQueue, ^{
        if (self->_task != task) {
            return;
        }
        if (video) {
            task.videoContinuationPending = NO;
        } else {
            task.audioContinuationPending = NO;
        }
        [self encodeSamplesForTask:task video:video];
    });
}

- (AVMutableVideoComposition *)buildDefaultVideoCompositionWithTrack:(AVAssetTrack *)videoTrack settings:(NSDictionary *)settings duration:(CMTime)assetDuration
{
    AVMutableVideoComposition *composition = [AVMutableVideoComposition videoComposition];
    NSDictionary *compression = settings[AVVideoCompressionPropertiesKey];
    NSNumber *frameRate = compression[AVVideoAverageNonDroppableFrameRateKey] ?: compression[AVVideoExpectedSourceFrameRateKey];
    double trackFrameRate = 30;
    if (frameRate) {
        trackFrameRate = frameRate.doubleValue;
    } else if (!settings || compression) {
        trackFrameRate = videoTrack.nominalFrameRate;
    }
    composition.frameDuration = CMTimeMake(1, isfinite(trackFrameRate) && trackFrameRate >= 1 && trackFrameRate < INT32_MAX ? (int32_t)trackFrameRate : 30);
    CGSize targetSize = CGSizeMake([settings[AVVideoWidthKey] floatValue], [settings[AVVideoHeightKey] floatValue]);
    CGSize naturalSize = videoTrack.naturalSize;
    CGAffineTransform transform = videoTrack.preferredTransform;

    // Preserve the original orientation corrections for rotated source tracks.
    CGRect transformedRect = CGRectApplyAffineTransform((CGRect){{0, 0}, naturalSize}, transform);
    transform.tx -= transformedRect.origin.x;
    transform.ty -= transformedRect.origin.y;
    if (transform.ty == -560) {
        transform.ty = 0;
    }
    if (transform.tx == -560) {
        transform.tx = 0;
    }
    CGFloat angle = atan2(transform.b, transform.a) * 180 / M_PI;
    if (angle == 90 || angle == -90) {
        naturalSize = CGSizeMake(naturalSize.height, naturalSize.width);
    }
    if (angle == 90 && transform.tx == 0) {
        transform.tx = naturalSize.width;
    }
    if (angle == -90 && transform.ty == 0) {
        transform.ty = naturalSize.height;
    }

    composition.renderSize = naturalSize;
    if (targetSize.width > 0 && targetSize.height > 0 && naturalSize.width > 0 && naturalSize.height > 0) {
        CGFloat xRatio = targetSize.width / naturalSize.width;
        CGFloat yRatio = targetSize.height / naturalSize.height;
        CGFloat ratio = MIN(xRatio, yRatio);
        CGFloat x = (targetSize.width - naturalSize.width * ratio) / 2;
        CGFloat y = (targetSize.height - naturalSize.height * ratio) / 2;
        CGAffineTransform matrix = CGAffineTransformMakeTranslation(x / xRatio, y / yRatio);
        transform = CGAffineTransformConcat(transform, CGAffineTransformScale(matrix, ratio / xRatio, ratio / yRatio));
    }

    AVMutableVideoCompositionInstruction *instruction = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
    instruction.timeRange = CMTimeRangeMake(kCMTimeZero, assetDuration);
    AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:videoTrack];
    [layer setTransform:transform atTime:kCMTimeZero];
    instruction.layerInstructions = @[layer];
    composition.instructions = @[instruction];
    return composition;
}

- (void)finishWritingForTask:(PSAVExportTask *)task
{
    if (!task.didAppendSample) {
        [self failTask:task error:PSExportError(@"The export time range contains no media samples.")];
        return;
    }
    __weak typeof(self) weakSelf = self;
    __weak PSAVExportTask *weakTask = task;
    dispatch_queue_t queue = _exportQueue;
    [task.writer finishWritingWithCompletionHandler:^{
        dispatch_async(queue, ^{
            typeof(self) self = weakSelf;
            PSAVExportTask *task = weakTask;
            if (!self || !task || self->_task != task) {
                return;
            }
            if (task.cancellationRequested) {
                return;
            }
            if (task.writer.status != AVAssetWriterStatusCompleted || task.reader.status == AVAssetReaderStatusFailed) {
                [self failTask:task error:task.writer.error ?: task.reader.error];
                return;
            }
            [self completeTask:task status:AVAssetExportSessionStatusCompleted error:nil];
        });
    }];
}

- (void)failTask:(PSAVExportTask *)task error:(NSError *)error
{
    [self completeTask:task status:AVAssetExportSessionStatusFailed error:error ?: PSExportError(@"The asset could not be exported.")];
}

- (void)completeTask:(PSAVExportTask *)task status:(AVAssetExportSessionStatus)status error:(NSError *)error
{
    @synchronized (self) {
        if (_task != task) {
            return;
        }
        if (task.cancellationRequested) {
            status = AVAssetExportSessionStatusCancelled;
            error = nil;
        } else if (status == AVAssetExportSessionStatusCompleted &&
                   renamex_np(task.writer.outputURL.fileSystemRepresentation, task.outputURL.fileSystemRepresentation, RENAME_EXCL) != 0) {
            status = AVAssetExportSessionStatusFailed;
            error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSURLErrorKey: task.outputURL}];
        }
        _task = nil;
        task.interruptReader = nil;
        if (_cancelTask == task) {
            _cancelTask = nil;
        }
    }
    if (task.reader.status == AVAssetReaderStatusReading) {
        [task.reader cancelReading];
    }
    if (task.writer.status == AVAssetWriterStatusWriting) {
        [task.writer cancelWriting];
    }
    if (task.workingDirectory) {
        NSError *cleanupError = nil;
        if (![[NSFileManager defaultManager] removeItemAtURL:task.workingDirectory error:&cleanupError]) {
            PSLog(@"Export temporary directory cleanup failed: %@", cleanupError.domain);
        }
    }
    self.error = error;
    if (status == AVAssetExportSessionStatusCompleted) {
        self.progress = 1;
    }
    self.status = status;
    void (^handler)(NSURL *) = task.completionHandler;
    task.completionHandler = nil;
    task.session = nil;
    handler(task.outputURL);
}

- (void)cancelExport
{
    PSAVExportTask *task;
    @synchronized (self) {
        task = _cancelTask;
        if (!task || task.cancellationRequested) {
            return;
        }
        task.cancellationRequested = YES;
        // The reader is published only after startReading; cancellation must not
        // wait for copyNextSampleBuffer on the export queue.
        if (task.interruptReader) {
            [task.interruptReader cancelReading];
        }
    }
    dispatch_async(_exportQueue, ^{
        [self completeTask:task status:AVAssetExportSessionStatusCancelled error:nil];
    });
}

@end
