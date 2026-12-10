//
//  AVAsset+PSExport.h
//  PSPhotos
//
//  Created by zisu on 2019/7/28.
//  Copyright © 2019 zisu. All rights reserved.
//

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@class PSAVAssetExportSession;

/// 一个独立的截图请求。可从任意线程重复调用 cancel。
@interface PSImageGenerationRequest : NSObject
- (void)cancel;
@end

/// 统一导出结果：完成时提供 outputURL，失败时提供 error，取消时两者均为 nil。
typedef void (^PSExportCompletion)(AVAssetExportSessionStatus status, NSURL *_Nullable outputURL, NSError *_Nullable error);

/// 导出视频
@interface AVAsset (PSExport)

/// 创建并启动一个独立的系统导出会话。configure 在当前调用线程同步执行，不得自行启动或取消 session。
/// 返回的 session 仅用于本次导出；可直接对它调用 cancelExport。配置无效时返回未启动的 session 并回调失败。
/// 完成回调始终异步派发到主队列，取消可能要等待底层导出进入终态；导出期间会保留 session。
- (nullable AVAssetExportSession *)ps_exportSessionWithPreset:(NSString *)presetName configure:(void(^_Nullable)(AVAssetExportSession *session))configure completion:(PSExportCompletion _Nullable)completion;

/// 创建并启动一个独立的自定义导出会话。configure 在当前调用线程同步执行，不得自行启动或取消 session。
/// 返回的 session 仅用于本次导出；可直接对它调用 cancelExport。配置无效时会回调失败。
/// 完成回调始终异步派发到主队列，取消可能要等待底层导出进入终态；导出期间会保留 session。
- (nullable PSAVAssetExportSession *)ps_exportSessionWithConfiguration:(void(^_Nullable)(PSAVAssetExportSession *session))configure completion:(PSExportCompletion _Nullable)completion;

- (NSDictionary *)ps_defaultVideoInputSettings;
- (NSDictionary *)ps_defaultVideoSettings;
- (NSDictionary *)ps_defaultAudioSettings;
- (NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression;
- (NSDictionary *)ps_videoCompressSettings:(CGSize)targetSize averageBitRate:(CGFloat)averageBitRate normalFrameRate:(CGFloat)normalFrameRate;

@end

@interface AVAsset (PSAVImageGenerator)

/// 生成指定的一系列时间的截图
/// @param requestedTimes 时间数组
/// configure 在调用线程同步执行，只能配置生成器，不得启动或取消生成。
/// 逐帧结果异步派发到主队列；无效时间或空数组回调一次失败，取消的帧不回调。
/// 返回独立请求，调用 cancel 取消；已排队的结果仍可能交付。
- (PSImageGenerationRequest *)ps_generateImagesWithTimes:(NSArray<NSValue *> *)requestedTimes configure:(void(^_Nullable)(AVAssetImageGenerator *generator))configure success:(void(^_Nullable)(AVAssetImageGenerator *generator, UIImage *resultImage))success failure:(void(^_Nullable)(AVAssetImageGenerator *_Nullable generator, NSError *error))failure;

/// 视频超过一秒时取第一秒，否则取第零秒。应用首选轨道变换，时间容差为零。
/// 在主队列异步完成一次，image 和 error 恰有一个非空。
/// 从任意队列调用返回请求的 cancel 可取消本次请求，重复调用无副作用。
/// 取消先于结果生效时，error 为 NSCocoaErrorDomain / NSUserCancelledError。
- (PSImageGenerationRequest *)ps_coverImageWithCompletion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// 按指定时间截图，应用首选轨道变换，时间容差为零。回调与取消契约同封面。
- (PSImageGenerationRequest *)ps_screenshotAtTime:(CMTime)time completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// maximumSize 为 CGSizeZero 时不限制尺寸，否则宽高均须为有限正数，单位为像素。
/// 回调与取消契约同封面；无效参数异步返回错误。
- (PSImageGenerationRequest *)ps_coverImageWithMaximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;
- (PSImageGenerationRequest *)ps_screenshotAtTime:(CMTime)time maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// 在 [start, start + duration) 内等间隔取 count 帧，第一帧为 start，按时间顺序返回。
/// 区间必须在素材时长内，count 为 1...1000，采样时间必须能精确表示；尺寸规则同上。任一帧失败则整体失败。
/// 主队列异步完成一次，取消契约同封面。各请求独立，不影响其他截图请求。
- (PSImageGenerationRequest *)ps_thumbnailsInTimeRange:(CMTimeRange)timeRange count:(NSUInteger)count maximumSize:(CGSize)maximumSize completion:(void (^)(NSArray<UIImage *> *_Nullable images, NSError *_Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
