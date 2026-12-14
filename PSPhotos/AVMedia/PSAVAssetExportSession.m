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

@interface PSAVAssetExportSession ()
@property (atomic, assign, readwrite) float progress;
@property (atomic, assign, readwrite) AVAssetExportSessionStatus status;
@property (nullable, atomic, strong, readwrite) NSError *error;
@property (nonatomic, copy) void (^completionHandler)(NSURL *outputURL);
@property (nonatomic, strong) NSURL *workingDirectory;
@property (nonatomic, strong) AVAssetReader *reader;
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

@implementation PSAVAssetExportSession
{
    dispatch_queue_t _exportQueue;
    // Retain the session until its single terminal callback has returned.
    PSAVAssetExportSession *_keepAlive;
    BOOL _started;
    // Transitions are synchronized with start/cancel; callbacks read on _exportQueue.
    BOOL _active;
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
    @synchronized (self) {
        if (_started) {
            [NSException raise:NSInternalInconsistencyException format:@"An export session can only be started once."];
        }
        _started = YES;
        _active = YES;
        _keepAlive = self;
        self.completionHandler = handler;
    }

    dispatch_async(_exportQueue, ^{
        self.error = nil;
        self.progress = 0;
        self.status = AVAssetExportSessionStatusWaiting;
        if (self.cancellationRequested) {
            [self completeWithStatus:AVAssetExportSessionStatusCancelled error:nil];
            return;
        }
        if (!self.outputURL.isFileURL || self.outputFileType.length == 0) {
            [self failWithError:PSExportError(@"An output file URL and file type are required.")];
            return;
        }
        if (!CMTIME_IS_NUMERIC(self.timeRange.start) ||
            (!CMTIME_IS_POSITIVE_INFINITY(self.timeRange.duration) &&
             (!CMTIME_IS_NUMERIC(self.timeRange.duration) || CMTimeCompare(self.timeRange.duration, kCMTimeZero) <= 0))) {
            [self failWithError:PSExportError(@"The export time range is invalid.")];
            return;
        }
        [self loadTracksWithVideoTracks:nil];
    });
}

- (void)loadTracksWithVideoTracks:(NSArray<AVAssetTrack *> *)videoTracks
{
    __weak typeof(self) weakSelf = self;
    dispatch_queue_t queue = _exportQueue;
    [self.asset loadTracksWithMediaType:(videoTracks ? AVMediaTypeAudio : AVMediaTypeVideo) completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
        dispatch_async(queue, ^{
            typeof(self) self = weakSelf;
            if (!self || !self->_active) {
                return;
            }
            if (self.cancellationRequested) {
                [self completeWithStatus:AVAssetExportSessionStatusCancelled error:nil];
                return;
            }
            if (error || !tracks) {
                [self failWithError:error ?: PSExportError(@"The asset tracks could not be loaded.")];
            } else if (!videoTracks) {
                [self loadTracksWithVideoTracks:tracks];
            } else {
                NSError *setupError = nil;
                @try {
                    setupError = [self prepareWithVideoTracks:videoTracks audioTracks:tracks];
                } @catch (NSException *exception) {
                    if (![exception.name isEqualToString:NSInvalidArgumentException] && ![exception.name isEqualToString:NSInternalInconsistencyException]) {
                        @throw;
                    }
                    setupError = PSExportError(exception.reason ?: @"The export configuration is invalid.");
                }
                if (setupError) {
                    [self failWithError:setupError];
                } else {
                    self.status = AVAssetExportSessionStatusExporting;
                    if (self.cancellationRequested) {
                        [self completeWithStatus:AVAssetExportSessionStatusCancelled error:nil];
                        return;
                    }
                    [self requestSamplesForVideo:YES];
                    [self requestSamplesForVideo:NO];
                    [self monitorWriting];
                }
            }
        });
    }];
}

- (NSError *)prepareWithVideoTracks:(NSArray<AVAssetTrack *> *)videoTracks audioTracks:(NSArray<AVAssetTrack *> *)audioTracks
{
    if (videoTracks.count == 0 && audioTracks.count == 0) {
        return PSExportError(@"The asset has no audio or video tracks.");
    }

    struct stat info;
    if (lstat(self.outputURL.fileSystemRepresentation, &info) == 0) {
        return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileWriteFileExistsError userInfo:@{NSURLErrorKey: self.outputURL}];
    }

    NSError *error = nil;
    NSURL *directory = [[self.outputURL URLByDeletingLastPathComponent] URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&error]) {
        return error ?: PSExportError(@"The export working directory could not be created.");
    }
    self.workingDirectory = directory;
    NSURL *workingURL = [directory URLByAppendingPathComponent:self.outputURL.lastPathComponent isDirectory:NO];
    self.reader = [AVAssetReader assetReaderWithAsset:self.asset error:&error];
    if (!self.reader) {
        return error ?: PSExportError(@"The asset reader could not be created.");
    }
    self.writer = [AVAssetWriter assetWriterWithURL:workingURL fileType:self.outputFileType error:&error];
    if (!self.writer) {
        return error ?: PSExportError(@"The asset writer could not be created.");
    }

    self.reader.timeRange = self.timeRange;
    self.writer.shouldOptimizeForNetworkUse = self.shouldOptimizeForNetworkUse;
    self.writer.metadata = self.metadata;
    CMTime assetDuration = self.asset.duration;
    self.duration = CMTimeGetSeconds(CMTIME_IS_NUMERIC(self.timeRange.duration) ? self.timeRange.duration : CMTimeSubtract(assetDuration, self.timeRange.start));

    if (videoTracks.count > 0) {
        self.videoOutput = [AVAssetReaderVideoCompositionOutput assetReaderVideoCompositionOutputWithVideoTracks:videoTracks videoSettings:self.videoInputSettings];
        self.videoOutput.alwaysCopiesSampleData = NO;
        self.videoOutput.videoComposition = self.videoComposition ?: [self buildDefaultVideoCompositionWithTrack:videoTracks.firstObject settings:self.videoSettings duration:assetDuration];
        if (![self.reader canAddOutput:self.videoOutput]) {
            return PSExportError(@"The video output could not be added to the reader.");
        }
        [self.reader addOutput:self.videoOutput];

        NSDictionary *videoSettings = self.videoSettings;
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
        self.videoInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:videoSettings];
        if (![self.writer canAddInput:self.videoInput]) {
            return PSExportError(@"The video input could not be added to the writer.");
        }
        [self.writer addInput:self.videoInput];
        if (self.pixelBufferHandler || [self.delegate respondsToSelector:@selector(exportSession:processPixelBuffer:elapsedTime:)]) {
            id pixelFormat = self.videoInputSettings[(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey] ?: @(kCVPixelFormatType_32BGRA);
            CGSize size = self.videoOutput.videoComposition.renderSize;
            NSDictionary *attributes = @{
                (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: pixelFormat,
                (__bridge NSString *)kCVPixelBufferWidthKey: @(size.width),
                (__bridge NSString *)kCVPixelBufferHeightKey: @(size.height),
                @"IOSurfaceOpenGLESTextureCompatibility": @YES,
                @"IOSurfaceOpenGLESFBOCompatibility": @YES,
            };
            self.adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:self.videoInput sourcePixelBufferAttributes:attributes];
        }
    }

    if (audioTracks.count > 1 && !self.audioMix) {
        // A camera's disabled spatial track and its enabled fallback carry the same audio.
        NSMutableArray<AVAssetTrack *> *mixTracks = [audioTracks mutableCopy];
        for (AVAssetTrack *track in audioTracks) {
            if (track.enabled) continue;
            for (AVAssetTrack *fallback in [track associatedTracksOfType:AVTrackAssociationTypeAudioFallback]) {
                if (fallback.enabled && [audioTracks containsObject:fallback]) {
                    PSLog(@"Using enabled audio fallback %d for disabled track %d", fallback.trackID, track.trackID);
                    [mixTracks removeObject:track];
                    break;
                }
            }
        }
        audioTracks = mixTracks;
    }
    if (audioTracks.count > 0) {
        self.audioOutput = [AVAssetReaderAudioMixOutput assetReaderAudioMixOutputWithAudioTracks:audioTracks audioSettings:nil];
        self.audioOutput.audioTimePitchAlgorithm = self.audioTimePitchAlgorithm ?: AVAudioTimePitchAlgorithmSpectral;
        self.audioOutput.alwaysCopiesSampleData = NO;
        self.audioOutput.audioMix = self.audioMix;
        if (![self.reader canAddOutput:self.audioOutput]) {
            return PSExportError(@"The audio output could not be added to the reader.");
        }
        [self.reader addOutput:self.audioOutput];
        self.audioInput = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeAudio outputSettings:self.audioSettings];
        if (![self.writer canAddInput:self.audioInput]) {
            return PSExportError(@"The audio input could not be added to the writer.");
        }
        [self.writer addInput:self.audioInput];
    }

    if (![self.writer startWriting] || ![self.reader startReading]) {
        return self.writer.error ?: self.reader.error ?: PSExportError(@"The asset reader or writer could not start.");
    }
    [self.writer startSessionAtSourceTime:self.timeRange.start];
    return nil;
}

- (void)monitorWriting
{
    __weak typeof(self) weakSelf = self;
    // A writer that fails under backpressure may stop making readiness callbacks.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 4), _exportQueue, ^{
        typeof(self) self = weakSelf;
        if (!self || !self->_active || self.cancellationRequested || (!self.videoInput && !self.audioInput)) {
            return;
        }
        if (self.writer.status != AVAssetWriterStatusWriting || self.reader.status == AVAssetReaderStatusFailed || self.reader.status == AVAssetReaderStatusCancelled) {
            [self failWithError:self.writer.error ?: self.reader.error];
        } else {
            [self monitorWriting];
        }
    });
}

- (void)requestSamplesForVideo:(BOOL)video
{
    AVAssetWriterInput *input = video ? self.videoInput : self.audioInput;
    __weak typeof(self) weakSelf = self;
    [input requestMediaDataWhenReadyOnQueue:_exportQueue usingBlock:^{
        typeof(self) self = weakSelf;
        if (self && self->_active && !(video ? self.videoContinuationPending : self.audioContinuationPending)) {
            [self encodeSamplesForVideo:video];
        }
    }];
}

- (void)encodeSamplesForVideo:(BOOL)video
{
    AVAssetWriterInput *input = video ? self.videoInput : self.audioInput;
    AVAssetReaderOutput *output = video ? (AVAssetReaderOutput *)self.videoOutput : self.audioOutput;
    if (!input || self.cancellationRequested) {
        return;
    }
    for (NSUInteger i = 0; i < 16; i++) {
        @autoreleasepool {
            if (self.writer.status != AVAssetWriterStatusWriting || self.reader.status == AVAssetReaderStatusFailed || self.reader.status == AVAssetReaderStatusCancelled) {
                [self failWithError:self.writer.error ?: self.reader.error];
                return;
            }
            if (!input.isReadyForMoreMediaData) {
                return;
            }

            CMSampleBufferRef sample = [output copyNextSampleBuffer];
            if (self.cancellationRequested) {
                if (sample) CFRelease(sample);
                [self completeWithStatus:AVAssetExportSessionStatusCancelled error:nil];
                return;
            }
            if (!sample) {
                if (self.reader.status == AVAssetReaderStatusFailed || self.reader.status == AVAssetReaderStatusCancelled || self.writer.status != AVAssetWriterStatusWriting) {
                    [self failWithError:self.reader.error ?: self.writer.error];
                    return;
                }
                [input markAsFinished];
                if (video) {
                    self.videoInput = nil;
                } else {
                    self.audioInput = nil;
                }
                if (!self.videoInput && !self.audioInput) {
                    [self finishWriting];
                }
                return;
            }

            CMTime timestamp = CMSampleBufferGetPresentationTimeStamp(sample);
            CMTime elapsed = CMTimeSubtract(timestamp, self.timeRange.start);
            if (video) {
                double fraction = CMTimeGetSeconds(elapsed) / self.duration;
                if (isfinite(fraction) && self.duration > 0) {
                    self.progress = MAX(self.progress, (float)MIN(1.0, fraction));
                }
                if (!self.cancellationRequested && self.progressHandler) {
                    self.progressHandler(self, self.progress);
                }
            }
            if (self.cancellationRequested) {
                CFRelease(sample);
                return;
            }

            BOOL appended;
            id<PSAVAssetExportSessionDelegate> delegate = self.delegate;
            if (video && (self.pixelBufferHandler || [delegate respondsToSelector:@selector(exportSession:processPixelBuffer:elapsedTime:)])) {
                CVPixelBufferRef pixelBuffer = CMSampleBufferGetImageBuffer(sample);
                if (pixelBuffer) {
                    pixelBuffer = self.pixelBufferHandler ? self.pixelBufferHandler(self, pixelBuffer, elapsed) :
                        [delegate exportSession:self processPixelBuffer:pixelBuffer elapsedTime:elapsed];
                }
                if (self.cancellationRequested) {
                    CFRelease(sample);
                    return;
                }
                appended = pixelBuffer && [self.adaptor appendPixelBuffer:pixelBuffer withPresentationTime:timestamp];
            } else {
                appended = [input appendSampleBuffer:sample];
            }
            CFRelease(sample);
            if (!appended) {
                PSLog(@"%@ append failed at %.3fs, reader %ld, writer %ld, error %ld/%ld", video ? @"Video" : @"Audio",
                      CMTimeGetSeconds(timestamp), (long)self.reader.status, (long)self.writer.status,
                      (long)self.writer.error.code, (long)[(NSError *)self.writer.error.userInfo[NSUnderlyingErrorKey] code]);
                [self failWithError:self.writer.error ?: self.reader.error ?: PSExportError(@"A media sample could not be written.")];
                return;
            }
            self.didAppendSample = YES;
        }
    }

    // Yield for cancel and the other input, even if AVFoundation remains ready.
    if (video) {
        self.videoContinuationPending = YES;
    } else {
        self.audioContinuationPending = YES;
    }
    dispatch_async(_exportQueue, ^{
        if (!self->_active) {
            return;
        }
        if (video) {
            self.videoContinuationPending = NO;
        } else {
            self.audioContinuationPending = NO;
        }
        [self encodeSamplesForVideo:video];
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
    if (!isfinite(trackFrameRate) || trackFrameRate < 1 || trackFrameRate >= INT32_MAX) {
        trackFrameRate = 30;
    }
    composition.frameDuration = CMTimeMakeWithSeconds(1.0 / trackFrameRate, 600000);
    // Preserve sample timing when no frame-rate conversion was requested.
    if (trackFrameRate == videoTrack.nominalFrameRate) {
        composition.sourceTrackIDForFrameTiming = videoTrack.trackID;
    }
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
        composition.renderSize = targetSize;
        CGAffineTransform matrix = CGAffineTransformMake(ratio, 0, 0, ratio, x, y);
        transform = CGAffineTransformConcat(transform, matrix);
    }

    AVMutableVideoCompositionInstruction *instruction = [AVMutableVideoCompositionInstruction videoCompositionInstruction];
    instruction.timeRange = CMTimeRangeMake(kCMTimeZero, assetDuration);
    AVMutableVideoCompositionLayerInstruction *layer = [AVMutableVideoCompositionLayerInstruction videoCompositionLayerInstructionWithAssetTrack:videoTrack];
    [layer setTransform:transform atTime:kCMTimeZero];
    instruction.layerInstructions = @[layer];
    composition.instructions = @[instruction];
    return composition;
}

- (void)finishWriting
{
    if (!self.didAppendSample) {
        [self failWithError:PSExportError(@"The export time range contains no media samples.")];
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_queue_t queue = _exportQueue;
    [self.writer finishWritingWithCompletionHandler:^{
        dispatch_async(queue, ^{
            typeof(self) self = weakSelf;
            if (!self || !self->_active) {
                return;
            }
            if (self.cancellationRequested) {
                return;
            }
            if (self.writer.status != AVAssetWriterStatusCompleted || self.reader.status == AVAssetReaderStatusFailed) {
                [self failWithError:self.writer.error ?: self.reader.error];
                return;
            }
            [self completeWithStatus:AVAssetExportSessionStatusCompleted error:nil];
        });
    }];
}

- (void)failWithError:(NSError *)error
{
    [self completeWithStatus:AVAssetExportSessionStatusFailed error:error ?: PSExportError(@"The asset could not be exported.")];
}

- (void)completeWithStatus:(AVAssetExportSessionStatus)status error:(NSError *)error
{
    @synchronized (self) {
        if (!_active) {
            return;
        }
        if (self.cancellationRequested) {
            status = AVAssetExportSessionStatusCancelled;
            error = nil;
        } else if (status == AVAssetExportSessionStatusCompleted &&
                   renamex_np(self.writer.outputURL.fileSystemRepresentation, self.outputURL.fileSystemRepresentation, RENAME_EXCL) != 0) {
            status = AVAssetExportSessionStatusFailed;
            error = [NSError errorWithDomain:NSPOSIXErrorDomain code:errno userInfo:@{NSURLErrorKey: self.outputURL}];
        }
        _active = NO;
    }
    if (self.reader.status == AVAssetReaderStatusReading) {
        [self.reader cancelReading];
    }
    if (self.writer.status == AVAssetWriterStatusWriting) {
        [self.writer cancelWriting];
    }
    if (self.workingDirectory) {
        NSError *cleanupError = nil;
        if (![[NSFileManager defaultManager] removeItemAtURL:self.workingDirectory error:&cleanupError]) {
            PSLog(@"Export temporary directory cleanup failed: %@", cleanupError.domain);
        }
    }
    self.adaptor = nil;
    self.videoInput = nil;
    self.audioInput = nil;
    self.videoOutput = nil;
    self.audioOutput = nil;
    self.reader = nil;
    self.writer = nil;
    self.workingDirectory = nil;
    self.error = error;
    if (status == AVAssetExportSessionStatusCompleted) {
        self.progress = 1;
    }
    self.status = status;
    void (^handler)(NSURL *) = self.completionHandler;
    self.completionHandler = nil;
    handler(self.outputURL);
    _keepAlive = nil;
}

- (void)cancelExport
{
    @synchronized (self) {
        if (!_active || self.cancellationRequested) {
            return;
        }
        self.cancellationRequested = YES;
    }
    dispatch_async(_exportQueue, ^{
        [self completeWithStatus:AVAssetExportSessionStatusCancelled error:nil];
    });
}

@end
