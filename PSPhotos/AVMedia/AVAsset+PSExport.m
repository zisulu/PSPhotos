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

@protocol PSCancellableTask <NSObject>
- (void)cancel;
@end

@interface PSImageGenerationRequest : NSObject <PSCancellableTask>
@property (nonatomic) BOOL cancelled;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL starting;
@property (nonatomic, strong) AVAssetImageGenerator *generator;
@property (nonatomic, copy) dispatch_block_t cancelHandler;
@property (nonatomic, copy) dispatch_block_t cleanup;
@property (nonatomic, strong) NSMutableArray<NSValue *> *pendingTimes;
- (void)cancel;
- (BOOL)startGenerator:(AVAssetImageGenerator *)generator time:(CMTime)time result:(void (^)(UIImage *, NSError *))result;
- (BOOL)startBatchGenerator:(AVAssetImageGenerator *)generator times:(NSArray<NSValue *> *)times result:(void (^)(CMTime, UIImage *, NSError *))result;
- (NSUInteger)takeTimesMatching:(CMTime)time;
- (BOOL)hasPendingTimes;
- (NSArray<NSValue *> *)finishCancelledAndTakeTimes;
- (BOOL)finishCancelled:(BOOL *)cancelled;
@end

static char PSSystemExportKey, PSCustomExportKey, PSImageGenerationKey;

static void PSInstallTask(AVAsset *asset, const void *key, id<PSCancellableTask> task)
{
    id<PSCancellableTask> previous;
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
    id<PSCancellableTask> task;
    @synchronized (asset) {
        task = objc_getAssociatedObject(asset, key);
    }
    [task cancel];
}

@interface PSExportTask : NSObject <PSCancellableTask>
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

- (BOOL)isCancelled
{
    @synchronized (self) {
        return _cancelled;
    }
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

static NSError *PSCancelledImageError(void)
{
    return [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
}

static NSError *PSImageGenerationError(void)
{
    return [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"No image was generated."}];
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

- (BOOL)startGenerator:(AVAssetImageGenerator *)generator time:(CMTime)time result:(void (^)(UIImage *, NSError *))result
{
    @synchronized (self) {
        if (_cancelled || _finished) return NO;
        _generator = generator;
        _starting = YES;
    }
    [generator generateCGImagesAsynchronouslyForTimes:@[[NSValue valueWithCMTime:time]] completionHandler:^(CMTime requestedTime, CGImageRef image, CMTime actualTime, AVAssetImageGeneratorResult resultValue, NSError *error) {
        UIImage *resultImage = resultValue == AVAssetImageGeneratorSucceeded && image ? [UIImage imageWithCGImage:image] : nil;
        if (resultValue == AVAssetImageGeneratorCancelled) error = PSCancelledImageError();
        else if (!resultImage && !error) error = PSImageGenerationError();
        dispatch_async(dispatch_get_main_queue(), ^{ result(resultImage, resultImage ? nil : error); });
    }];
    BOOL shouldCancel;
    @synchronized (self) {
        _starting = NO;
        shouldCancel = _cancelled;
    }
    if (shouldCancel) [generator cancelAllCGImageGeneration];
    return YES;
}

- (BOOL)startBatchGenerator:(AVAssetImageGenerator *)generator times:(NSArray<NSValue *> *)times result:(void (^)(CMTime, UIImage *, NSError *))result
{
    @synchronized (self) {
        if (_cancelled || _finished) return NO;
        _generator = generator;
        _starting = YES;
    }
    [generator generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime requestedTime, CGImageRef image, CMTime actualTime, AVAssetImageGeneratorResult resultValue, NSError *error) {
        UIImage *resultImage = resultValue == AVAssetImageGeneratorSucceeded && image ? [UIImage imageWithCGImage:image] : nil;
        if (resultValue == AVAssetImageGeneratorCancelled) error = PSCancelledImageError();
        else if (!resultImage && !error) error = PSImageGenerationError();
        dispatch_async(dispatch_get_main_queue(), ^{ result(requestedTime, resultImage, resultImage ? nil : error); });
    }];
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

- (NSUInteger)takeTimesMatching:(CMTime)time
{
    NSUInteger count = 0;
    @synchronized (self) {
        if (_cancelled || _finished) return 0;
        for (NSUInteger index = _pendingTimes.count; index > 0; index--) {
            NSUInteger arrayIndex = index - 1;
            NSValue *value = _pendingTimes[arrayIndex];
            if (CMTimeCompare(value.CMTimeValue, time) == 0) {
                [_pendingTimes removeObjectAtIndex:arrayIndex];
                count++;
            }
        }
    }
    return count;
}

- (BOOL)hasPendingTimes
{
    @synchronized (self) {
        return !_finished && _pendingTimes.count > 0;
    }
}

- (NSArray<NSValue *> *)finishCancelledAndTakeTimes
{
    dispatch_block_t cleanup;
    NSArray<NSValue *> *times;
    @synchronized (self) {
        if (_finished) return @[];
        _finished = YES;
        _cancelled = YES;
        times = [_pendingTimes copy] ?: @[];
        [_pendingTimes removeAllObjects];
        _generator = nil;
        _cancelHandler = nil;
        cleanup = _cleanup;
        _cleanup = nil;
    }
    if (cleanup) cleanup();
    return times;
}
@end

/// Dummy class for category
@interface AVAsset_PSExport : NSObject @end
@implementation AVAsset_PSExport @end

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
            AVVideoProfileLevelKey   : AVVideoProfileLevelH264HighAutoLevel,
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

- (void)ps_cancelAllExport
{
    id<PSCancellableTask> systemTask;
    id<PSCancellableTask> customTask;
    @synchronized (self) {
        systemTask = objc_getAssociatedObject(self, &PSSystemExportKey);
        customTask = objc_getAssociatedObject(self, &PSCustomExportKey);
    }
    [systemTask cancel];
    [customTask cancel];
}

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
    return PSVideoCompressSettings(size, ceil(bitRate), frameRate);
}

- (NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression
{
    AVAssetTrack *track = self.ps_videoAssetTrack;
    CGSize size = self.ps_videoSize;
    double frameRate = track.nominalFrameRate;
    if (!track || !isfinite(size.width) || !isfinite(size.height) || size.width < 2 || size.height < 2 ||
        !isfinite(frameRate) || frameRate < 1 || frameRate >= INT32_MAX ||
        !isfinite(compression) || compression <= 0) return nil;

    const double maxLongEdge = 960.0;
    double scale = MIN(1.0, maxLongEdge / MAX(size.width, size.height));
    CGSize target = CGSizeMake(MAX(2, floor(size.width * scale / 2) * 2),
                               MAX(2, floor(size.height * scale / 2) * 2));
    double targetFrameRate = compression == 1.0 ? frameRate : MIN(frameRate, 30.0);
    double sourceRate = track.estimatedDataRate;
    double bitRate = isfinite(sourceRate) && sourceRate > 0
    ? sourceRate * (target.width / size.width) * (target.height / size.height) * (targetFrameRate / frameRate)
    : 0;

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
    // Preserve detail even when the source file budget is too low for H.264.
    bitRate = MAX(bitRate, target.width * target.height * targetFrameRate * 0.35);
    bitRate = MAX(100000.0, MIN(bitRate * compression, (double)INT32_MAX));
    NSMutableDictionary *settings = [PSVideoCompressSettings(target, ceil(bitRate), targetFrameRate) mutableCopy];
    NSMutableDictionary *properties = [settings[AVVideoCompressionPropertiesKey] mutableCopy];
    properties[AVVideoH264EntropyModeKey] = AVVideoH264EntropyModeCABAC;
    settings[AVVideoCompressionPropertiesKey] = properties;
    return settings;
}

@end

@implementation AVAsset (PSAVImageGenerator)

- (UIImage *)ps_coverImage
{
    Float64 seconds = CMTimeGetSeconds(self.duration);
    return [self ps_screenshotAtTime:isfinite(seconds) && seconds >= 1 ? CMTimeMake(1, 1) : kCMTimeZero];
}

- (UIImage *)ps_screenshotAtTime:(CMTime)time
{
    if (!CMTIME_IS_NUMERIC(time)) return nil;
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:self];
    generator.requestedTimeToleranceBefore = kCMTimeZero;
    generator.requestedTimeToleranceAfter = kCMTimeZero;
    generator.appliesPreferredTrackTransform = YES;
    CGImageRef image = [generator copyCGImageAtTime:time actualTime:NULL error:NULL];
    if (!image) return nil;
    UIImage *result = [UIImage imageWithCGImage:image];
    CGImageRelease(image);
    return result;
}

- (void)ps_screenshotAtTime:(CMTime)time configure:(void (^)(AVAssetImageGenerator *))configure completionHandler:(void (^)(UIImage *, NSError *))completionHandler
{
    PSImageGenerationRequest *request = [PSImageGenerationRequest new];
    __weak AVAsset *asset = self;
    __weak PSImageGenerationRequest *weakRequest = request;
    request.cleanup = ^{ PSClearTask(asset, &PSImageGenerationKey, weakRequest); };
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:self];
    request.cancelHandler = ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            if ([request finishCancelled:NULL] && completionHandler) {
                completionHandler(nil, PSCancelledImageError());
            }
        });
    };
    PSInstallTask(self, &PSImageGenerationKey, request);
    generator.requestedTimeToleranceBefore = kCMTimeZero;
    generator.requestedTimeToleranceAfter = kCMTimeZero;
    generator.appliesPreferredTrackTransform = YES;
    if (configure) configure(generator);
    if (!CMTIME_IS_NUMERIC(time)) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL cancelled = NO;
            if ([request finishCancelled:&cancelled] && completionHandler) {
                completionHandler(nil, cancelled ? PSCancelledImageError() : PSImageParameterError());
            }
        });
        return;
    }
    [request startGenerator:generator time:time result:^(UIImage *image, NSError *error) {
        BOOL cancelled = NO;
        if ([request finishCancelled:&cancelled] && completionHandler) {
            completionHandler(cancelled ? nil : image, cancelled ? [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil] : error);
        }
    }];
}

- (void)ps_screenshotsAtTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator *))configure completionHandler:(void (^)(CMTime, UIImage *, NSError *))completionHandler
{
    NSArray<NSValue *> *times = [requestedTimes copy];
    PSImageGenerationRequest *request = [PSImageGenerationRequest new];
    __weak AVAsset *asset = self;
    __weak PSImageGenerationRequest *weakRequest = request;
    request.cleanup = ^{ PSClearTask(asset, &PSImageGenerationKey, weakRequest); };
    AVAssetImageGenerator *generator = [AVAssetImageGenerator assetImageGeneratorWithAsset:self];
    request.pendingTimes = [times mutableCopy];
    NSError *invalidError = PSInvalidImageTimes(times) ? PSImageParameterError() : nil;
    request.cancelHandler = ^{
        PSImageGenerationRequest *strongRequest = weakRequest;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (invalidError) {
                if ([strongRequest finishCancelled:NULL] && completionHandler) completionHandler(kCMTimeInvalid, nil, PSCancelledImageError());
                return;
            }
            NSArray<NSValue *> *remaining = [strongRequest finishCancelledAndTakeTimes];
            if (remaining.count > 0) {
                for (NSValue *value in remaining) {
                    if (completionHandler) completionHandler(value.CMTimeValue, nil, PSCancelledImageError());
                }
            }
        });
    };
    PSInstallTask(self, &PSImageGenerationKey, request);
    if (configure) configure(generator);
    if (invalidError) {
        dispatch_async(dispatch_get_main_queue(), ^{
            BOOL cancelled = NO;
            if ([request finishCancelled:&cancelled] && completionHandler) {
                completionHandler(kCMTimeInvalid, nil, cancelled ? PSCancelledImageError() : invalidError);
            }
        });
        return;
    }

    NSMutableArray<NSValue *> *generatorTimes = [NSMutableArray arrayWithCapacity:times.count];
    for (NSValue *value in times) {
        BOOL duplicate = NO;
        for (NSValue *existing in generatorTimes) {
            if (CMTimeCompare(existing.CMTimeValue, value.CMTimeValue) == 0) {
                duplicate = YES;
                break;
            }
        }
        if (!duplicate) [generatorTimes addObject:value];
    }
    void (^result)(CMTime, UIImage *, NSError *) = ^(CMTime requestedTime, UIImage *image, NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSUInteger count = [request takeTimesMatching:requestedTime];
            if (count == 0) return;
            if (completionHandler) {
                for (NSUInteger index = 0; index < count; index++) {
                    completionHandler(requestedTime, image, error);
                }
            }
            if (![request hasPendingTimes]) [request finishCancelled:NULL];
        });
    };
    if (![request startBatchGenerator:generator times:generatorTimes result:result]) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSArray<NSValue *> *remaining = [request finishCancelledAndTakeTimes];
            for (NSValue *value in remaining) {
                if (completionHandler) completionHandler(value.CMTimeValue, nil, PSCancelledImageError());
            }
        });
    }
}

- (void)ps_cancelScreenshot { PSCancelTask(self, &PSImageGenerationKey); }

@end
