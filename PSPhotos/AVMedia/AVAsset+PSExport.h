//
//  AVAsset+PSExport.h
//  PSPhotos
//
//  Created by zisu on 2019/7/28.
//  Copyright © 2019 zisu. All rights reserved.
//

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>

NS_ASSUME_NONNULL_BEGIN

@class PSAVAssetExportSession;

/// 导出视频
@interface AVAsset (PSExport)

/// 方便调用取消导出，成功，失败，取消都会被置为nil
@property (nullable, nonatomic, strong, readonly) AVAssetExportSession *aSession;

/// 方便调用取消导出，成功，失败，取消都会被置为nil
@property (nullable, nonatomic, strong, readonly) PSAVAssetExportSession *pSession;

- (void)ps_exportWithPreset:(NSString *)presetName configure:(void(^)(AVAssetExportSession *session))prepare success:(void(^_Nullable)(AVAssetExportSession *session, NSURL *outputURL))success failure:(void(^_Nullable)(AVAssetExportSession *_Nullable session, NSError *error))failure;

- (void)ps_exportWithConfiguration:(void(^)(PSAVAssetExportSession *session))prepare success:(void(^_Nullable)(PSAVAssetExportSession *session, NSURL *outputURL))success failure:(void(^_Nullable)(PSAVAssetExportSession *session, NSError *error))failure;

- (void)ps_cancelExport;

- (NSDictionary *)ps_defaultVideoInputSettings;
- (NSDictionary *)ps_defaultVideoSettings;
- (NSDictionary *)ps_defaultAudioSettings;
- (NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression;
- (NSDictionary *)ps_videoCompressSettings:(CGSize)targetSize averageBitRate:(CGFloat)averageBitRate normalFrameRate:(CGFloat)normalFrameRate;

@end

@interface AVAsset (PSAVImageGenerator)

/// 最近提交的批量截图生成器，准备前为 nil，最后一帧处理完毕时清除。单帧请求独立管理。
@property (nullable, nonatomic, strong, readonly) AVAssetImageGenerator *ps_imageGenerator;

/// 生成指定的一系列时间的截图
/// @param requestedTimes 时间数组
/// 准备和逐帧结果均异步派发到主队列。取消的帧不回调，空数组回调一次失败。
/// 多个批次可以并行，旧批次继续交付结果，但不会清除新批次的生成器。
- (void)ps_generateImagesWithTimes:(NSArray<NSValue *> *)requestedTimes configure:(void(^_Nullable)(AVAssetImageGenerator *generator))prepare success:(void(^_Nullable)(AVAssetImageGenerator *generator, UIImage *resultImage))success failure:(void(^_Nullable)(AVAssetImageGenerator *_Nullable generator, NSError *error))failure;

/// 取消调用时最近提交的批量请求，包括尚未准备的请求；实际取消在主队列执行。已生成的帧仍可能交付。
- (void)ps_cancelImageGeneration;

/// 视频超过一秒时取第一秒，否则取第零秒。应用首选轨道变换，时间容差为零。
/// 在主队列异步完成一次，image 和 error 恰有一个非空。
/// 从任意队列调用返回的 block 可取消本次请求，重复调用无副作用。
/// 取消先于结果生效时，error 为 NSCocoaErrorDomain / NSUserCancelledError。
- (dispatch_block_t)ps_coverImageWithCompletion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// 按指定时间截图，应用首选轨道变换，时间容差为零。回调与取消契约同封面。
- (dispatch_block_t)ps_screenshotAtTime:(CMTime)time completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// maximumSize 为 CGSizeZero 时不限制尺寸，否则宽高均须为有限正数，单位为像素。
/// 回调与取消契约同封面；无效参数异步返回错误。
- (dispatch_block_t)ps_coverImageWithMaximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;
- (dispatch_block_t)ps_screenshotAtTime:(CMTime)time maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// 在 [start, start + duration) 内等间隔取 count 帧，第一帧为 start，按时间顺序返回。
/// 区间必须在素材时长内，count 为 1...1000，采样时间必须能精确表示；尺寸规则同上。任一帧失败则整体失败。
/// 主队列异步完成一次，取消契约同封面。各请求独立，不影响其他截图请求。
- (dispatch_block_t)ps_thumbnailsInTimeRange:(CMTimeRange)timeRange count:(NSUInteger)count maximumSize:(CGSize)maximumSize completion:(void (^)(NSArray<UIImage *> *_Nullable images, NSError *_Nullable error))completion;

@end

NS_ASSUME_NONNULL_END
