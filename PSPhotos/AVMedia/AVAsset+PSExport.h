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

/// 统一导出结果：完成时提供 outputURL，失败时提供 error，取消时两者均为 nil。
typedef void (^PSExportCompletion)(AVAssetExportSessionStatus status, NSURL *_Nullable outputURL, NSError *_Nullable error);

/// 导出视频
@interface AVAsset (PSExport)

/// 创建并启动系统导出。同一 asset 的新系统导出会取消旧请求；configure 同步执行，不得自行启动或取消 session。
/// 完成回调始终异步派发到主队列，取消可能要等待底层导出进入终态；导出期间会保留 session。
- (void)ps_exportSessionWithPreset:(NSString *)presetName configure:(void(^_Nullable)(AVAssetExportSession *session))configure completion:(PSExportCompletion _Nullable)completion;

/// 创建并启动自定义导出。同一 asset 的新自定义导出会取消旧请求；configure 同步执行，不得自行启动或取消 session。
/// 完成回调始终异步派发到主队列，取消可能要等待底层导出进入终态；导出期间会保留 session。
- (void)ps_exportSessionWithConfiguration:(void(^_Nullable)(PSAVAssetExportSession *session))configure completion:(PSExportCompletion _Nullable)completion;
- (void)ps_cancelSystemExport;
- (void)ps_cancelCustomExport;

/// 自定义导出的视频读取配置，指定 32 位 BGRA 像素格式。
/// 用于 PSAVAssetExportSession.videoInputSettings，适合逐帧像素处理及水印、压缩等转码场景；不是输出视频编码配置。
/// BGRA 是中间像素格式，可能产生颜色转换和额外内存开销，不保证保留 HDR。
- (NSDictionary *)ps_defaultVideoInputSettings;

/// 自定义导出的音频编码配置：AAC、双声道、44.1 kHz、128 kbps。
/// 用于 PSAVAssetExportSession.audioSettings，可与默认视频转码或压缩配置配合使用。
/// 音频会重新编码，可能改变源音频的声道数、采样率和音质；压缩配置使用此默认码率估算音频预算。
- (NSDictionary *)ps_defaultAudioSettings;

/// 用于水印或兼容转码的 H.264 编码配置，采用轨道显示尺寸和标称帧率，不主动缩小或限制帧率。
/// 使用源视频码率和尺寸、帧率估算较高码率；这是有损重新编码，不保证画质或文件大小。
/// 无视频轨道或尺寸、帧率无效时返回 nil。调用前应确保轨道元数据已加载。
/// 默认视频合成按标称帧率生成固定帧时长；可变帧率素材不保证保留原始时间戳。
- (nullable NSDictionary *)ps_defaultVideoSettings;

/// 一次性计算 H.264 压缩配置：按显示尺寸等比缩放至最长边不超过 960 像素，帧率最高 30。
/// compression 为正的有限码率系数，1.0 使用默认预算；更小的值降低码率，受最低码率限制。
/// 自动读取本地 AVURLAsset 文件大小；无法读取时仅按轨道码率估算。
/// 有音轨时按 ps_defaultAudioSettings 的音频码率预留预算，无音轨时不预留音频预算。
/// 已知文件大小和有效时长时预留音频及封装预算，并设置视频码率下限；预算是估算，不保证输出小于源文件。
/// 无视频轨道或尺寸、帧率、compression 无效时返回 nil。调用前应确保轨道和时长元数据已加载。
/// 仅返回配置，不执行导出或重试；导出成功与否不取决于输出文件大小。
- (nullable NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression;

@end

@interface AVAsset (PSAVImageGenerator)

/// 生成指定的一系列时间的截图
/// @param requestedTimes 时间数组
/// configure 在调用线程同步执行，只能配置生成器，不得启动或取消生成。
/// 逐帧结果异步派发到主队列；无效时间或空数组回调一次失败，取消的帧不回调。
/// 同一 asset 的截图请求共用一个任务，新请求取消旧请求；已排队的结果仍可能交付。
- (void)ps_generateImagesWithTimes:(NSArray<NSValue *> *)requestedTimes configure:(void(^_Nullable)(AVAssetImageGenerator *generator))configure success:(void(^_Nullable)(AVAssetImageGenerator *generator, UIImage *resultImage))success failure:(void(^_Nullable)(AVAssetImageGenerator *_Nullable generator, NSError *error))failure;

/// 视频超过一秒时取第一秒，否则取第零秒。应用首选轨道变换，时间容差为零。
/// 在主队列异步完成一次，image 和 error 恰有一个非空。
/// 可从任意队列调用 ps_cancelImageGeneration，重复调用无副作用。
/// 取消先于结果生效时，error 为 NSCocoaErrorDomain / NSUserCancelledError。
- (void)ps_coverImageWithCompletion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// 按指定时间截图，应用首选轨道变换，时间容差为零。回调与取消契约同封面。
- (void)ps_screenshotAtTime:(CMTime)time completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// maximumSize 为 CGSizeZero 时不限制尺寸，否则宽高均须为有限正数，单位为像素。
/// 回调与取消契约同封面；无效参数异步返回错误。
- (void)ps_coverImageWithMaximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;
- (void)ps_screenshotAtTime:(CMTime)time maximumSize:(CGSize)maximumSize completion:(void (^)(UIImage *_Nullable image, NSError *_Nullable error))completion;

/// 在 [start, start + duration) 内等间隔取 count 帧，第一帧为 start，按时间顺序返回。
/// 区间必须在素材时长内，count 为 1...1000，采样时间必须能精确表示；尺寸规则同上。任一帧失败则整体失败。
/// 主队列异步完成一次，取消契约同封面。
- (void)ps_thumbnailsInTimeRange:(CMTimeRange)timeRange count:(NSUInteger)count maximumSize:(CGSize)maximumSize completion:(void (^)(NSArray<UIImage *> *_Nullable images, NSError *_Nullable error))completion;
- (void)ps_cancelImageGeneration;

@end

NS_ASSUME_NONNULL_END
