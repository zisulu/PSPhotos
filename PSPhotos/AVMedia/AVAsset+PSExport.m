//
//  AVAsset+PSExport.m
//  PSPhotos
//
//  Created by zisu on 2019/7/28.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "AVAsset+PSExport.h"
#import "PSDefines.h"
#import "AVAsset+PSExtends.h"
#import <objc/runtime.h>
#import "AVAssetExportSession+PSExtends.h"
#import "PSAVAssetExportSession+PSExtends.h"
#import "AVAssetImageGenerator+PSExtends.h"
#import <math.h>

@interface AVAssetExportSession (PSExportInternal)
+ (void)ps_exportAsset:(AVAsset *)asset presetName:(NSString *)presetName configure:(void (^)(AVAssetExportSession *))prepare success:(void (^)(AVAssetExportSession *, NSURL *))success failure:(void (^)(AVAssetExportSession *, NSError *))failure onFinish:(void (^)(AVAssetExportSession *))finish;
@end

@interface PSAVAssetExportSession (PSExportInternal)
+ (void)ps_exportAsset:(AVAsset *)asset configure:(void (^)(PSAVAssetExportSession *))prepare success:(void (^)(PSAVAssetExportSession *, NSURL *))success failure:(void (^)(PSAVAssetExportSession *, NSError *))failure onFinish:(void (^)(PSAVAssetExportSession *))finish;
@end

@interface PSExportPreparation : NSObject
@property (nonatomic) BOOL cancelled;
@end
@implementation PSExportPreparation
@end

@interface PSImageGenerationRequest : NSObject
@property (nonatomic) BOOL cancelled;
@property (nonatomic, strong) AVAssetImageGenerator *generator;
@end
@implementation PSImageGenerationRequest
@end

@interface AVAssetImageGenerator (PSImageGenerationInternal)
+ (void)ps_generateImagesWithAsset:(AVAsset *)asset requestedTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator *))prepare success:(void (^)(AVAssetImageGenerator *, UIImage *))success failure:(void (^)(AVAssetImageGenerator *, NSError *))failure onFinish:(void (^)(AVAssetImageGenerator *))finish;
- (void)ps_generateImagesAtTimes:(NSArray<NSValue *> *)times onResult:(void (^)(AVAssetImageGenerator *, UIImage *, NSError *, BOOL))onResult;
@end

/// Dummy class for category
@interface AVAsset_PSExport : NSObject @end
@implementation AVAsset_PSExport @end

static const char PSSystemExportSessionKey = '\0';
static const char PSCustomExportSessionKey = '\0';
static const char PSExportPreparationKey = '\0';
static const char PSAVAssetImageGeneratorKey = '\0';

static BOOL PSValidMaximumSize(CGSize size)
{
    return CGSizeEqualToSize(size, CGSizeZero) ||
        (isfinite(size.width) && isfinite(size.height) && size.width > 0 && size.height > 0);
}

static NSError *PSImageParameterError(void)
{
    return [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadUnknownError userInfo:@{NSLocalizedDescriptionKey: @"Invalid image request parameters."}];
}

@implementation AVAsset (PSExport)

- (void)setASession:(AVAssetExportSession *)aSession
{
    @synchronized (self) {
        objc_setAssociatedObject(self, &PSSystemExportSessionKey, aSession, OBJC_ASSOCIATION_RETAIN);
    }
}

- (AVAssetExportSession *)aSession
{
    @synchronized (self) {
        return (AVAssetExportSession *)objc_getAssociatedObject(self, &PSSystemExportSessionKey);
    }
}

- (void)ps_exportWithPreset:(NSString *)presetName configure:(void (^)(AVAssetExportSession * _Nonnull))prepare success:(void (^)(AVAssetExportSession * _Nonnull, NSURL * _Nonnull))success failure:(void (^)(AVAssetExportSession * _Nullable, NSError * _Nonnull))failure
{
    __block AVAssetExportSession *preparedSession = nil;
    __block PSExportPreparation *preparation = nil;
    [AVAssetExportSession ps_exportAsset:self presetName:presetName configure:^(AVAssetExportSession * _Nonnull session) {
        @synchronized (self) {
            preparedSession = session;
            preparation = [PSExportPreparation new];
            objc_setAssociatedObject(session, &PSExportPreparationKey, preparation, OBJC_ASSOCIATION_RETAIN);
            self.aSession = session;
        }
        if (prepare) {
            prepare(session);
        }
    } success:success failure:failure onFinish:^(AVAssetExportSession *session) {
        @synchronized (self) {
            if (self.aSession == session) {
                self.aSession = nil;
            }
        }
    }];
    BOOL cancelled;
    @synchronized (self) {
        cancelled = preparation.cancelled;
        if (preparedSession) {
            objc_setAssociatedObject(preparedSession, &PSExportPreparationKey, nil, OBJC_ASSOCIATION_RETAIN);
        }
    }
    if (cancelled) {
        [preparedSession cancelExport];
    }
}

- (void)setPSession:(PSAVAssetExportSession *)pSession
{
    @synchronized (self) {
        objc_setAssociatedObject(self, &PSCustomExportSessionKey, pSession, OBJC_ASSOCIATION_RETAIN);
    }
}

- (PSAVAssetExportSession *)pSession
{
    @synchronized (self) {
        return (PSAVAssetExportSession *)objc_getAssociatedObject(self, &PSCustomExportSessionKey);
    }
}

- (void)ps_exportWithConfiguration:(void (^)(PSAVAssetExportSession * _Nonnull))prepare success:(void (^)(PSAVAssetExportSession * _Nonnull, NSURL * _Nonnull))success failure:(void (^)(PSAVAssetExportSession * _Nonnull, NSError * _Nonnull))failure
{
    __block PSAVAssetExportSession *preparedSession = nil;
    __block PSExportPreparation *preparation = nil;
    [PSAVAssetExportSession ps_exportAsset:self configure:^(PSAVAssetExportSession * _Nonnull session) {
        @synchronized (self) {
            preparedSession = session;
            preparation = [PSExportPreparation new];
            objc_setAssociatedObject(session, &PSExportPreparationKey, preparation, OBJC_ASSOCIATION_RETAIN);
            self.pSession = session;
        }
        if (prepare) {
            prepare(session);
        }
    } success:success failure:failure onFinish:^(PSAVAssetExportSession *session) {
        @synchronized (self) {
            if (self.pSession == session) {
                self.pSession = nil;
            }
        }
    }];
    BOOL cancelled;
    @synchronized (self) {
        cancelled = preparation.cancelled;
        if (preparedSession) {
            objc_setAssociatedObject(preparedSession, &PSExportPreparationKey, nil, OBJC_ASSOCIATION_RETAIN);
        }
    }
    if (cancelled) {
        [preparedSession cancelExport];
    }
}

- (void)ps_cancelExport
{
    AVAssetExportSession *systemSession;
    PSAVAssetExportSession *customSession;
    @synchronized (self) {
        systemSession = self.aSession;
        customSession = self.pSession;
        self.aSession = nil;
        self.pSession = nil;
        PSExportPreparation *systemPreparation = objc_getAssociatedObject(systemSession, &PSExportPreparationKey);
        PSExportPreparation *customPreparation = objc_getAssociatedObject(customSession, &PSExportPreparationKey);
        if (systemPreparation) {
            systemPreparation.cancelled = YES;
            systemSession = nil;
        }
        if (customPreparation) {
            customPreparation.cancelled = YES;
            customSession = nil;
        }
    }
    [systemSession cancelExport];
    [customSession cancelExport];
}

- (NSDictionary *)ps_defaultVideoInputSettings
{
    return @{
             (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
             };
}

- (NSDictionary *)ps_defaultVideoSettings
{
    CGSize videoSize = self.ps_videoSize;
    CGFloat videoWidth = roundf(videoSize.width/16) * 16;
    CGFloat videoHeight = roundf(videoSize.height/16) * 16;
    CGFloat averageBitRate = self.ps_bitrate;
    CGFloat normalFrameRate = self.ps_normalFrameRate;
    return [self ps_videoCompressSettings:CGSizeMake(videoWidth, videoHeight) averageBitRate:averageBitRate normalFrameRate:normalFrameRate];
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

- (NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression
{
    CGSize videoSize = self.ps_videoSize;
    CGFloat videoWidth = roundf(videoSize.width/16) * 16;
    CGFloat videoHeight = roundf(videoSize.height/16) * 16;
    CGFloat maxLength = MAX(videoWidth, videoHeight);
    CGFloat minLength = MIN(videoWidth, videoHeight);
    CGFloat factor    = minLength/maxLength;
    BOOL isOverSize = (maxLength > 960.0f && minLength > 544.0f);
    if (isOverSize) {
        //视频宽高过大，需要进行裁剪，最长边设为960.0f
        if (videoWidth > videoHeight) {
            videoWidth = 960.0f;
            videoHeight = videoWidth * factor;
        } else {
            videoHeight = 960.0f;
            videoWidth = videoHeight * factor;
        }
    } else {
        //其他尺寸不做处理，不考虑异形视频
    }
    CGFloat sizePercent = 960.0f/MAX(maxLength, 960.0f);
    CGFloat normalFrameRate = self.ps_normalFrameRate;
    PSLog(@"originFrameRate:%@", @(normalFrameRate));
    CGFloat averageFrameRate = 30.0f;
    CGFloat frameRatePercent = averageFrameRate/normalFrameRate;
    PSLog(@"frameRatePercent:%@", @(frameRatePercent));
    frameRatePercent = MIN(frameRatePercent, 1.0f);
    PSLog(@"minFrameRatePercent:%@", @(frameRatePercent));
    averageFrameRate = MIN(normalFrameRate, averageFrameRate);
    averageFrameRate = ceilf(averageFrameRate);
    PSLog(@"resultFrameRate:%@", @(averageFrameRate));
    CGFloat percent = 1.0f;
    percent = percent *sizePercent *frameRatePercent *compression;
    PSLog(@"percent:%@", @(percent));
    PSLog(@"originBitRate:%@", @(self.ps_bitrate));
    CGFloat averageBitRate = self.ps_bitrate *percent;
    averageBitRate = ceilf(averageBitRate);
    PSLog(@"resultBitRate:%@", @(averageBitRate));
    return [self ps_videoCompressSettings:CGSizeMake(videoWidth, videoHeight) averageBitRate:averageBitRate normalFrameRate:averageFrameRate];
}

- (NSDictionary *)ps_videoCompressSettings:(CGSize)targetSize averageBitRate:(CGFloat)averageBitRate normalFrameRate:(CGFloat)normalFrameRate
{
    NSDictionary *videoSettings = @{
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
    return videoSettings;
}

@end

@implementation AVAsset (PSAVImageGenerator)

- (AVAssetImageGenerator *)ps_imageGenerator
{
    @synchronized (self) {
        PSImageGenerationRequest *request = objc_getAssociatedObject(self, &PSAVAssetImageGeneratorKey);
        return request.generator;
    }
}

- (void)ps_generateImagesWithTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator * _Nonnull))prepare success:(void (^)(AVAssetImageGenerator * _Nonnull, UIImage * _Nonnull))success failure:(void (^)(AVAssetImageGenerator * _Nullable, NSError * _Nonnull))failure
{
    PSImageGenerationRequest *request = [PSImageGenerationRequest new];
    @synchronized (self) {
        objc_setAssociatedObject(self, &PSAVAssetImageGeneratorKey, request, OBJC_ASSOCIATION_RETAIN);
    }
    [AVAssetImageGenerator ps_generateImagesWithAsset:self requestedTimes:requestedTimes configure:^(AVAssetImageGenerator * _Nonnull generator) {
        @synchronized (self) {
            request.generator = generator;
        }
        if (prepare) {
            prepare(generator);
        }
        BOOL cancelled;
        @synchronized (self) {
            cancelled = request.cancelled;
        }
        if (cancelled) {
            [generator cancelAllCGImageGeneration];
        }
    } success:success failure:failure onFinish:^(AVAssetImageGenerator *generator) {
        @synchronized (self) {
            if (objc_getAssociatedObject(self, &PSAVAssetImageGeneratorKey) == request) {
                objc_setAssociatedObject(self, &PSAVAssetImageGeneratorKey, nil, OBJC_ASSOCIATION_RETAIN);
            }
        }
    }];
}

- (void)ps_cancelImageGeneration
{
    AVAssetImageGenerator *generator;
    @synchronized (self) {
        PSImageGenerationRequest *request = objc_getAssociatedObject(self, &PSAVAssetImageGeneratorKey);
        request.cancelled = YES;
        generator = request.generator;
    }
    if ([NSThread isMainThread]) {
        [generator cancelAllCGImageGeneration];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            [generator cancelAllCGImageGeneration];
        });
    }
}

- (dispatch_block_t)ps_coverImageWithCompletion:(void (^)(UIImage *, NSError *))completion
{
    return [self ps_requestImageAtTime:kCMTimeZero useCoverTime:YES maximumSize:CGSizeZero completion:completion];
}

- (dispatch_block_t)ps_screenshotAtTime:(CMTime)time completion:(void (^)(UIImage *, NSError *))completion
{
    return [self ps_requestImageAtTime:time useCoverTime:NO maximumSize:CGSizeZero completion:completion];
}

- (dispatch_block_t)ps_coverImageWithMaximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *, NSError *))completion
{
    return [self ps_requestImageAtTime:kCMTimeZero useCoverTime:YES maximumSize:maximumSize completion:completion];
}

- (dispatch_block_t)ps_screenshotAtTime:(CMTime)time maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *, NSError *))completion
{
    return [self ps_requestImageAtTime:time useCoverTime:NO maximumSize:maximumSize completion:completion];
}

- (dispatch_block_t)ps_requestImageAtTime:(CMTime)time useCoverTime:(BOOL)useCoverTime maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *, NSError *))completion
{
    // Completion doubles as the pending state. All reads and writes are on the main queue.
    __block void (^pendingCompletion)(UIImage *, NSError *) = [completion copy];
    __block AVAssetImageGenerator *generator = nil;
    PSImageGenerationRequest *state = [PSImageGenerationRequest new];
    void (^finish)(UIImage *, NSError *) = ^(UIImage *image, NSError *error) {
        @synchronized (state) {
            if (state.cancelled) {
                image = nil;
                error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
            }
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
        [generator ps_generateImagesAtTimes:@[[NSValue valueWithCMTime:requestedTime]] onResult:^(AVAssetImageGenerator *imageGenerator, UIImage *image, NSError *error, BOOL finished) {
            finish(image, error);
        }];
    };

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

    return [^{
        @synchronized (state) {
            state.cancelled = YES;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (pendingCompletion) {
                [generator cancelAllCGImageGeneration];
                finish(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
            }
        });
    } copy];
}

- (dispatch_block_t)ps_thumbnailsInTimeRange:(CMTimeRange)timeRange count:(NSUInteger)count maximumSize:(CGSize)maximumSize completion:(void (^)(NSArray<UIImage *> *, NSError *))completion
{
    __block void (^pending)(NSArray<UIImage *> *, NSError *) = [completion copy];
    __block AVAssetImageGenerator *generator = nil;
    PSImageGenerationRequest *state = [PSImageGenerationRequest new];
    NSMutableArray<UIImage *> *images = [NSMutableArray array];
    void (^finish)(NSArray<UIImage *> *, NSError *) = ^(NSArray<UIImage *> *result, NSError *error) {
        @synchronized (state) {
            if (state.cancelled) {
                result = nil;
                error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
            }
        }
        void (^callback)(NSArray<UIImage *> *, NSError *) = pending;
        pending = nil;
        generator = nil;
        if (callback) callback(result, error);
    };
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
                    [generator ps_generateImagesAtTimes:@[[NSValue valueWithCMTime:time]] onResult:^(AVAssetImageGenerator *imageGenerator, UIImage *image, NSError *frameError, BOOL finished) {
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
    return [^{
        @synchronized (state) {
            state.cancelled = YES;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (pending) {
                [generator cancelAllCGImageGeneration];
                finish(nil, [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]);
            }
        });
    } copy];
}

@end
