//
//  AVAsset+PSExport.m
//  PSPhotos
//
//  Created by zisu on 2019/7/28.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "AVAsset+PSExport.h"
#import "PSAVAssetExportSession.h"
#import "PSDefines.h"
#import "AVAsset+PSExtends.h"
#import <dispatch/dispatch.h>
#import <math.h>
#import <errno.h>
#import <string.h>
#import <objc/runtime.h>

@interface PSImageGenerationRequest : NSObject
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL starting;
@property (nonatomic, strong) AVAssetImageGenerator *generator;
@property (nonatomic, copy) dispatch_block_t cancelHandler;
@property (nonatomic, copy) dispatch_block_t cleanup;
- (void)cancel;
- (BOOL)startGenerator:(AVAssetImageGenerator *)generator times:(NSArray<NSValue *> *)times result:(void (^)(AVAssetImageGenerator *, UIImage *, NSError *, AVAssetImageGeneratorResult, BOOL))result;
- (BOOL)finishCancelled:(BOOL *)cancelled;
@end

static char PSSystemExportKey, PSCustomExportKey, PSImageGenerationKey;

static void PSInstallTask(AVAsset *asset, const void *key, id task)
{
    id previous;
    @synchronized (asset) {
        previous = objc_getAssociatedObject(asset, key);
        objc_setAssociatedObject(asset, key, task, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    [previous cancel];
}

static void PSClearTask(AVAsset *asset, const void *key, id task)
{
    if (!asset) return;
    @synchronized (asset) {
        if (objc_getAssociatedObject(asset, key) == task) {
            objc_setAssociatedObject(asset, key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

static void PSCancelTask(AVAsset *asset, const void *key)
{
    id task;
    @synchronized (asset) {
        task = objc_getAssociatedObject(asset, key);
    }
    [task cancel];
}

@interface PSExportTask : NSObject
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL starting;
@property (nonatomic, copy) dispatch_block_t cancelSession;
@property (nonatomic, copy) dispatch_block_t cleanup;
- (void)cancel;
- (BOOL)start:(dispatch_block_t)start cancel:(dispatch_block_t)cancel;
- (BOOL)finishCancelled:(BOOL *)cancelled;
- (BOOL)finish;
@end

@implementation PSExportTask
- (void)cancel
{
    dispatch_block_t cancel = nil;
    @synchronized (self) {
        if (_cancelled || _finished) return;
        _cancelled = YES;
        if (!_starting) cancel = _cancelSession;
    }
    if (cancel) cancel();
}
- (BOOL)start:(dispatch_block_t)start cancel:(dispatch_block_t)cancel
{
    @synchronized (self) {
        if (_cancelled || _finished) return NO;
        _starting = YES;
        _cancelSession = cancel;
    }
    start();
    BOOL shouldCancel;
    @synchronized (self) {
        _starting = NO;
        shouldCancel = _cancelled && !_finished;
    }
    if (shouldCancel) cancel();
    return YES;
}
- (BOOL)finish
{
    return [self finishCancelled:NULL];
}
- (BOOL)finishCancelled:(BOOL *)cancelled
{
    dispatch_block_t cleanup;
    @synchronized (self) {
        if (_finished) return NO;
        _finished = YES;
        if (cancelled) *cancelled = _cancelled;
        _cancelSession = nil;
        cleanup = _cleanup;
        _cleanup = nil;
    }
    if (cleanup) cleanup();
    return YES;
}
@end

static NSString *PSInvalidImageTimes(NSArray<NSValue *> *times)
{
    NSString *invalidReason = times.count == 0 ? @"No image times were requested." : nil;
    for (NSValue *value in times) {
        if (![value isKindOfClass:NSValue.class] || strcmp(value.objCType, @encode(CMTime)) != 0 || !CMTIME_IS_NUMERIC(value.CMTimeValue)) {
            invalidReason = @"Image times must be numeric CMTime values.";
            break;
        }
    }
    return invalidReason;
}

__attribute__((visibility("hidden"))) void PSGenerateImages(AVAssetImageGenerator *generator, NSArray<NSValue *> *times, void (^onResult)(AVAssetImageGenerator *, UIImage *, NSError *, AVAssetImageGeneratorResult, BOOL))
{
    NSString *invalidReason = PSInvalidImageTimes(times);
    if (invalidReason) {
        NSError *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:@{NSLocalizedDescriptionKey: invalidReason}];
        dispatch_async(dispatch_get_main_queue(), ^{ onResult(generator, nil, error, AVAssetImageGeneratorFailed, YES); });
        return;
    }
    __block NSUInteger remaining = times.count;
    [generator generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime requestedTime, CGImageRef image, CMTime actualTime, AVAssetImageGeneratorResult result, NSError *error) {
        UIImage *resultImage = result == AVAssetImageGeneratorSucceeded && image ? [UIImage imageWithCGImage:image] : nil;
        if (result == AVAssetImageGeneratorCancelled) {
            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
        } else if (!resultImage && !error) {
            error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"No image was generated."}];
        }
        dispatch_async(dispatch_get_main_queue(), ^{ onResult(generator, resultImage, resultImage ? nil : error, result, --remaining == 0); });
    }];
}

@implementation PSImageGenerationRequest

- (void)cancel
{
    dispatch_block_t handler = nil;
    AVAssetImageGenerator *generator = nil;
    @synchronized (self) {
        if (_cancelled || _finished) return;
        _cancelled = YES;
        if (!_starting) generator = _generator;
        handler = _cancelHandler;
    }
    [generator cancelAllCGImageGeneration];
    if (handler) dispatch_async(dispatch_get_main_queue(), handler);
}

- (BOOL)startGenerator:(AVAssetImageGenerator *)generator times:(NSArray<NSValue *> *)times result:(void (^)(AVAssetImageGenerator *, UIImage *, NSError *, AVAssetImageGeneratorResult, BOOL))result
{
    @synchronized (self) {
        if (_cancelled || _finished) return NO;
        _generator = generator;
        _starting = YES;
    }
    PSGenerateImages(generator, times, result);
    BOOL shouldCancel;
    @synchronized (self) {
        _starting = NO;
        shouldCancel = _cancelled;
    }
    if (shouldCancel) [generator cancelAllCGImageGeneration];
    return YES;
}

- (BOOL)finishCancelled:(BOOL *)cancelled
{
    dispatch_block_t cleanup;
    @synchronized (self) {
        if (_finished) return NO;
        _finished = YES;
        if (cancelled) *cancelled = _cancelled;
        _generator = nil;
        _cancelHandler = nil;
        cleanup = _cleanup;
        _cleanup = nil;
    }
    if (cleanup) cleanup();
    return YES;
}
@end

/// Dummy class for category
@interface AVAsset_PSExport : NSObject @end
@implementation AVAsset_PSExport @end

static BOOL PSValidMaximumSize(CGSize size)
{
    return CGSizeEqualToSize(size, CGSizeZero) ||
    (isfinite(size.width) && isfinite(size.height) && size.width > 0 && size.height > 0);
}

static NSError *PSImageParameterError(void)
{
    return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnknownError userInfo:@{NSLocalizedDescriptionKey: @"Invalid image request parameters."}];
}

static NSError *PSExportCreationError(void)
{
    return [NSError errorWithDomain:AVFoundationErrorDomain code:PSErrorCodeExportFailed userInfo:@{
        NSLocalizedDescriptionKey: @"无法创建导出会话",
        NSLocalizedFailureReasonErrorKey: @"无法创建导出会话",
    }];
}

static void PSFinishExportOnMainQueue(AVAssetExportSessionStatus status, NSURL *outputURL, NSError *error, PSExportCompletion completion)
{
    if (!completion) {
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        completion(status, outputURL, error);
    });
}

static void PSFinishSessionExport(AVAssetExportSessionStatus status, NSURL *outputURL, NSError *error, PSExportCompletion completion)
{
    if (status != AVAssetExportSessionStatusCompleted && status != AVAssetExportSessionStatusCancelled) {
        status = AVAssetExportSessionStatusFailed;
    }
    if (status == AVAssetExportSessionStatusFailed && !error) {
        error = [NSError errorWithDomain:AVFoundationErrorDomain code:PSErrorCodeExportFailed userInfo:@{NSLocalizedDescriptionKey: @"导出失败"}];
    }
    PSFinishExportOnMainQueue(status, status == AVAssetExportSessionStatusCompleted ? outputURL : nil,
                              status == AVAssetExportSessionStatusFailed ? error : nil, completion);
}

static NSDictionary *PSVideoCompressSettings(CGSize targetSize, CGFloat averageBitRate, CGFloat normalFrameRate)
{
    return @{
        AVVideoCodecKey                 : AVVideoCodecTypeH264,
        AVVideoWidthKey                 : @(targetSize.width),
        AVVideoHeightKey                : @(targetSize.height),
        AVVideoScalingModeKey           : AVVideoScalingModeResizeAspectFill,
        AVVideoCompressionPropertiesKey : @{
            AVVideoAverageBitRateKey : @(averageBitRate),
            AVVideoAverageNonDroppableFrameRateKey : @(normalFrameRate),
            AVVideoProfileLevelKey   : AVVideoProfileLevelH264BaselineAutoLevel,
        },
    };
}

@implementation AVAsset (PSExport)

- (void)ps_exportSessionWithPreset:(NSString *)presetName configure:(void (^)(AVAssetExportSession * _Nonnull))configure completion:(PSExportCompletion)completion
{
    PSExportTask *task = [PSExportTask new];
    __weak AVAsset *asset = self;
    __weak PSExportTask *weakTask = task;
    task.cleanup = ^{ PSClearTask(asset, &PSSystemExportKey, weakTask); };
    PSInstallTask(self, &PSSystemExportKey, task);
    AVAssetExportSession *session = [AVAssetExportSession exportSessionWithAsset:self presetName:presetName];
    if (!session) {
        BOOL cancelled = NO;
        if ([task finishCancelled:&cancelled]) {
            PSFinishExportOnMainQueue(cancelled ? AVAssetExportSessionStatusCancelled : AVAssetExportSessionStatusFailed,
                                      nil, cancelled ? nil : PSExportCreationError(), completion);
        }
        return;
    }
    if (configure) {
        configure(session);
    }
    NSURL *outputURL = session.outputURL;
    if (!outputURL.isFileURL || session.outputFileType.length == 0) {
        BOOL cancelled = NO;
        if ([task finishCancelled:&cancelled]) {
            if (cancelled) {
                PSFinishSessionExport(AVAssetExportSessionStatusCancelled, nil, nil, completion);
            } else {
                PSFinishExportOnMainQueue(AVAssetExportSessionStatusFailed, nil, [NSError errorWithDomain:AVFoundationErrorDomain code:PSErrorCodeExportFailed userInfo:@{
                    NSLocalizedDescriptionKey: @"需要指定导出文件 URL 和文件类型",
                    NSLocalizedFailureReasonErrorKey: @"需要指定导出文件 URL 和文件类型",
                }], completion);
            }
        }
        return;
    }
    if (![task start:^{
        [session exportAsynchronouslyWithCompletionHandler:^{
            if ([task finish]) PSFinishSessionExport(session.status, outputURL, session.error, completion);
        }];
    } cancel:^{ [session cancelExport]; }]) {
        if ([task finish]) PSFinishSessionExport(AVAssetExportSessionStatusCancelled, nil, nil, completion);
    }
}

- (void)ps_exportSessionWithConfiguration:(void (^)(PSAVAssetExportSession * _Nonnull))configure completion:(PSExportCompletion)completion
{
    PSExportTask *task = [PSExportTask new];
    __weak AVAsset *asset = self;
    __weak PSExportTask *weakTask = task;
    task.cleanup = ^{ PSClearTask(asset, &PSCustomExportKey, weakTask); };
    PSInstallTask(self, &PSCustomExportKey, task);
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:self];
    if (!session) {
        BOOL cancelled = NO;
        if ([task finishCancelled:&cancelled]) {
            PSFinishExportOnMainQueue(cancelled ? AVAssetExportSessionStatusCancelled : AVAssetExportSessionStatusFailed,
                                      nil, cancelled ? nil : PSExportCreationError(), completion);
        }
        return;
    }
    if (configure) {
        configure(session);
    }
    NSURL *outputURL = session.outputURL;
    if (![task start:^{
        [session exportAsynchronouslyWithCompletionHandler:^{
            if ([task finish]) PSFinishSessionExport(session.status, outputURL, session.error, completion);
        }];
    } cancel:^{ [session cancelExport]; }]) {
        if ([task finish]) PSFinishSessionExport(AVAssetExportSessionStatusCancelled, nil, nil, completion);
    }
}

- (void)ps_cancelSystemExport { PSCancelTask(self, &PSSystemExportKey); }
- (void)ps_cancelCustomExport { PSCancelTask(self, &PSCustomExportKey); }

- (NSDictionary *)ps_defaultVideoInputSettings
{
    return @{
        (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
    };
}

- (NSDictionary *)ps_defaultAudioSettings
{
    NSDictionary *audioSettings = @{
        AVFormatIDKey         : @(kAudioFormatMPEG4AAC),
        AVNumberOfChannelsKey : @(2),
        AVSampleRateKey       : @(44100),
        AVEncoderBitRateKey   : @(PSAudioBitRate_128Kbps),
    };
    return audioSettings;
}

- (NSDictionary *)ps_defaultVideoSettings
{
    AVAssetTrack *track = self.ps_videoAssetTrack;
    CGSize size = self.ps_videoSize;
    double frameRate = track.nominalFrameRate;
    if (!track || !isfinite(size.width) || !isfinite(size.height) || size.width < 1 || size.height < 1 ||
        !isfinite(frameRate) || frameRate < 1 || frameRate >= INT32_MAX) return nil;
    
    double sourceRate = track.estimatedDataRate;
    if (!isfinite(sourceRate) || sourceRate < 0) sourceRate = 0;
    double bitRate = MAX(sourceRate, size.width * size.height * frameRate * 0.12);
    if (!isfinite(bitRate) || bitRate > INT32_MAX) bitRate = INT32_MAX;
    NSMutableDictionary *settings = [PSVideoCompressSettings(size, ceil(bitRate), frameRate) mutableCopy];
    NSMutableDictionary *compression = [settings[AVVideoCompressionPropertiesKey] mutableCopy];
    compression[AVVideoProfileLevelKey] = AVVideoProfileLevelH264HighAutoLevel;
    settings[AVVideoCompressionPropertiesKey] = compression;
    return settings;
}

- (NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression
{
    AVAssetTrack *track = self.ps_videoAssetTrack;
    CGSize size = self.ps_videoSize;
    double frameRate = track.nominalFrameRate;
    if (!track || !isfinite(size.width) || !isfinite(size.height) || size.width < 2 || size.height < 2 ||
        !isfinite(frameRate) || frameRate < 1 || frameRate >= INT32_MAX ||
        !isfinite(compression) || compression <= 0) return nil;
    
    double scale = MIN(1.0, 960.0 / MAX(size.width, size.height));
    CGSize target = CGSizeMake(MAX(2, floor(size.width * scale / 2) * 2),
                               MAX(2, floor(size.height * scale / 2) * 2));
    double targetFrameRate = MIN(frameRate, 30.0);
    double sourceRate = track.estimatedDataRate;
    double bitRate = isfinite(sourceRate) && sourceRate > 0
    ? sourceRate * (target.width / size.width) * (target.height / size.height) * (targetFrameRate / frameRate) * 0.65
    : target.width * target.height * targetFrameRate * 0.08;
    
    NSNumber *sourceFileSize = nil;
    if ([self isKindOfClass:AVURLAsset.class]) {
        NSURL *url = ((AVURLAsset *)self).URL;
        if (url.isFileURL) [url getResourceValue:&sourceFileSize forKey:NSURLFileSizeKey error:nil];
    }
    double bytes = sourceFileSize.doubleValue;
    double duration = CMTimeGetSeconds(self.duration);
    if (isfinite(bytes) && bytes > 0 && isfinite(duration) && duration > 0) {
        // Reserve 10% for container overhead and estimation error, then budget output audio.
        double audioBitRate = self.ps_audioAssetTrack ? [[self ps_defaultAudioSettings][AVEncoderBitRateKey] doubleValue] : 0;
        double budget = bytes / duration * 8.0 * 0.9 - audioBitRate;
        if (isfinite(budget)) bitRate = MIN(bitRate, MAX(0, budget));
    }
    bitRate = MAX(100000.0, MIN(bitRate * compression, (double)INT32_MAX));
    return PSVideoCompressSettings(target, ceil(bitRate), targetFrameRate);
}

@end

@implementation AVAsset (PSAVImageGenerator)

- (void)ps_generateImagesWithTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator * _Nonnull))configure success:(void (^)(AVAssetImageGenerator * _Nonnull, UIImage * _Nonnull))success failure:(void (^)(AVAssetImageGenerator * _Nullable, NSError * _Nonnull))failure
{
    NSArray<NSValue *> *times = [requestedTimes copy];
    PSImageGenerationRequest *request = [PSImageGenerationRequest new];
    __weak AVAsset *asset = self;
    __weak PSImageGenerationRequest *weakRequest = request;
    request.cleanup = ^{ PSClearTask(asset, &PSImageGenerationKey, weakRequest); };
    PSInstallTask(self, &PSImageGenerationKey, request);
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:self];
    if (configure) configure(generator);
    void (^resultHandler)(AVAssetImageGenerator *, UIImage *, NSError *, AVAssetImageGeneratorResult, BOOL) = ^(AVAssetImageGenerator *imageGenerator, UIImage *image, NSError *error, AVAssetImageGeneratorResult result, BOOL finished) {
        if (finished) [request finishCancelled:NULL];
        if (image) {
            if (success) success(imageGenerator, image);
        } else if (failure && result != AVAssetImageGeneratorCancelled) {
            failure(imageGenerator, error);
        }
    };
    if (![request startGenerator:generator times:times result:resultHandler]) {
        if (PSInvalidImageTimes(times)) PSGenerateImages(generator, times, resultHandler);
        else [request finishCancelled:NULL];
    }
}

- (void)ps_coverImageWithCompletion:(void (^)(UIImage *, NSError *))completion
{
    [self ps_requestImageAtTime:kCMTimeZero useCoverTime:YES maximumSize:CGSizeZero completion:completion];
}

- (void)ps_screenshotAtTime:(CMTime)time completion:(void (^)(UIImage *, NSError *))completion
{
    [self ps_requestImageAtTime:time useCoverTime:NO maximumSize:CGSizeZero completion:completion];
}

- (void)ps_coverImageWithMaximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *, NSError *))completion
{
    [self ps_requestImageAtTime:kCMTimeZero useCoverTime:YES maximumSize:maximumSize completion:completion];
}

- (void)ps_screenshotAtTime:(CMTime)time maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *, NSError *))completion
{
    [self ps_requestImageAtTime:time useCoverTime:NO maximumSize:maximumSize completion:completion];
}

- (PSImageGenerationRequest *)ps_requestImageAtTime:(CMTime)time useCoverTime:(BOOL)useCoverTime maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *, NSError *))completion
{
    // Completion doubles as the pending state. All reads and writes are on the main queue.
    __block void (^pendingCompletion)(UIImage *, NSError *) = [completion copy];
    __block AVAssetImageGenerator *generator = nil;
    PSImageGenerationRequest *state = [PSImageGenerationRequest new];
    void (^finish)(UIImage *, NSError *) = ^(UIImage *image, NSError *error) {
        BOOL cancelled = NO;
        if (![state finishCancelled:&cancelled]) return;
        if (cancelled) {
            image = nil;
            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
        }
        void (^callback)(UIImage *, NSError *) = pendingCompletion;
        pendingCompletion = nil;
        generator = nil;
        if (callback) {
            callback(image, error);
        }
    };
    void (^generate)(CMTime) = ^(CMTime requestedTime) {
        if (!pendingCompletion) {
            return;
        }
        if (!PSValidMaximumSize(maximumSize)) {
            finish(nil, PSImageParameterError());
            return;
        }
        generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:self];
        generator.maximumSize = maximumSize;
        generator.requestedTimeToleranceBefore = kCMTimeZero;
        generator.requestedTimeToleranceAfter = kCMTimeZero;
        generator.appliesPreferredTrackTransform = YES;
        [state startGenerator:generator times:@[[NSValue valueWithCMTime:requestedTime]] result:^(AVAssetImageGenerator *imageGenerator, UIImage *image, NSError *error, AVAssetImageGeneratorResult result, BOOL finished) {
            finish(image, error);
        }];
    };
    
    state.cancelHandler = ^{ finish(nil, nil); };
    __weak AVAsset *asset = self;
    __weak PSImageGenerationRequest *weakState = state;
    state.cleanup = ^{ PSClearTask(asset, &PSImageGenerationKey, weakState); };
    PSInstallTask(self, &PSImageGenerationKey, state);
    if (useCoverTime) {
        NSString *durationKey = @"duration";
        [self loadValuesAsynchronouslyForKeys:@[durationKey] completionHandler:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!pendingCompletion) {
                    return;
                }
                NSError *error = nil;
                if ([self statusOfValueForKey:durationKey error:&error] != AVKeyValueStatusLoaded) {
                    finish(nil, error ?: [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"The asset duration could not be loaded."}]);
                    return;
                }
                Float64 seconds = CMTimeGetSeconds(self.duration);
                generate(seconds > 1 ? CMTimeMake(1, 1) : kCMTimeZero);
            });
        }];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            generate(time);
        });
    }
    
    return state;
}

- (void)ps_thumbnailsInTimeRange:(CMTimeRange)timeRange count:(NSUInteger)count maximumSize:(CGSize)maximumSize completion:(void (^)(NSArray<UIImage *> *, NSError *))completion
{
    __block void (^pending)(NSArray<UIImage *> *, NSError *) = [completion copy];
    __block AVAssetImageGenerator *generator = nil;
    PSImageGenerationRequest *state = [PSImageGenerationRequest new];
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    void (^finish)(NSArray<UIImage *> *, NSError *) = ^(NSArray<UIImage *> *result, NSError *error) {
        BOOL cancelled = NO;
        if (![state finishCancelled:&cancelled]) return;
        if (cancelled) {
            result = nil;
            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
        }
        void (^callback)(NSArray<UIImage *> *, NSError *) = pending;
        pending = nil;
        generator = nil;
        if (callback) callback(result, error);
    };
    state.cancelHandler = ^{ finish(nil, nil); };
    __weak AVAsset *asset = self;
    __weak PSImageGenerationRequest *weakState = state;
    state.cleanup = ^{ PSClearTask(asset, &PSImageGenerationKey, weakState); };
    PSInstallTask(self, &PSImageGenerationKey, state);
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!pending) return;
        CMTime end = CMTimeRangeGetEnd(timeRange);
        if (!PSValidMaximumSize(maximumSize) || count == 0 || count > 1000 ||
            !CMTIME_IS_NUMERIC(timeRange.start) || !CMTIME_IS_NUMERIC(timeRange.duration) ||
            timeRange.start.epoch != 0 || timeRange.duration.epoch != 0 ||
            CMTimeCompare(timeRange.start, kCMTimeZero) < 0 || CMTimeCompare(timeRange.duration, kCMTimeZero) <= 0 || !CMTIME_IS_NUMERIC(end)) {
            finish(nil, PSImageParameterError());
            return;
        }
        [self loadValuesAsynchronouslyForKeys:@[@"duration"] completionHandler:^{
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!pending) return;
                NSError *error = nil;
                if ([self statusOfValueForKey:@"duration" error:&error] != AVKeyValueStatusLoaded) {
                    finish(nil, error ?: PSImageParameterError());
                    return;
                }
                CMTime duration = self.duration;
                if (!CMTIME_IS_NUMERIC(duration) || duration.epoch != 0 || CMTimeCompare(end, duration) > 0) {
                    finish(nil, PSImageParameterError());
                    return;
                }
                generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:self];
                generator.maximumSize = maximumSize;
                generator.appliesPreferredTrackTransform = YES;
                generator.requestedTimeToleranceBefore = kCMTimeZero;
                generator.requestedTimeToleranceAfter = kCMTimeZero;
                __block __weak void (^weakNext)(void) = nil;
                void (^next)(void) = ^{
                    if (!pending) return;
                    if (images.count == count) {
                        finish([images copy], nil);
                        return;
                    }
                    CMTime offset = CMTimeMultiplyByRatio(timeRange.duration, (int32_t)images.count, (int32_t)count);
                    CMTime time = CMTimeAdd(timeRange.start, offset);
                    if (!CMTIME_IS_NUMERIC(time) || CMTIME_HAS_BEEN_ROUNDED(offset) || CMTIME_HAS_BEEN_ROUNDED(time) || CMTimeCompare(time, end) >= 0) {
                        finish(nil, PSImageParameterError());
                        return;
                    }
                    void (^advance)(void) = weakNext;
                    [state startGenerator:generator times:@[[NSValue valueWithCMTime:time]] result:^(AVAssetImageGenerator *imageGenerator, UIImage *image, NSError *frameError, AVAssetImageGeneratorResult result, BOOL finished) {
                        if (!pending) return;
                        if (!image || frameError) {
                            [generator cancelAllCGImageGeneration];
                            finish(nil, frameError ?: PSImageParameterError());
                            return;
                        }
                        [images addObject:image];
                        if (advance) advance();
                    }];
                };
                weakNext = next;
                next();
            });
        }];
    });
}

- (void)ps_cancelImageGeneration { PSCancelTask(self, &PSImageGenerationKey); }

@end
