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
/// 分别请求取消调用时的系统或自定义导出。可从任意队列重复调用。
- (void)ps_cancelSystemExport;
- (void)ps_cancelCustomExport;
/// 在同一锁内取得两类导出任务快照并请求取消，不影响截图；之后安装的任务不受影响。
- (void)ps_cancelAllExport;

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

/// 按显示尺寸等比缩放至最长边不超过 960 像素。1.0 使用源帧率，其他系数的目标帧率最高 30。
/// compression 为正的有限码率系数，1.0 使用默认预算；更小的值降低码率，受最低码率限制。
/// 使用 H.264 High + CABAC；基础预算至少为输出像素数 × 目标帧率 × 0.35，再乘 compression。
/// 自动读取本地 AVURLAsset 文件大小；无法读取时按轨道信息和上述下限估算。
/// 有音轨时按 ps_defaultAudioSettings 的音频码率预留预算，无音轨时不预留音频预算。
/// 已知文件大小和有效时长时预留音频及封装预算，并设置视频码率下限；预算是估算，不保证输出小于源文件。
/// 无视频轨道或尺寸、帧率、compression 无效时返回 nil。调用前应确保轨道和时长元数据已加载。
/// 仅返回配置，不执行导出或重试；导出成功与否不取决于输出文件大小。
- (nullable NSDictionary *)ps_defaultVideoCompressSettings:(CGFloat)compression;

@end

@interface AVAsset (PSAVImageGenerator)

/// 同步生成图片，失败返回 nil；可能阻塞调用线程，建议在后台调用。
/// 每次使用独立生成器，不受 ps_cancelScreenshot 或其他截图请求影响，也不能通过该方法取消。
/// 封面在视频时长至少一秒时取第一秒，否则取第零秒；应用首选轨道变换，时间容差为零。
- (nullable UIImage *)ps_coverImage;
- (nullable UIImage *)ps_screenshotAtTime:(CMTime)time;

/// 按指定时间异步生成截图。configure 在调用线程同步执行，只能配置生成器。
/// 单帧在 iOS 16 及以上使用 generateCGImageAsynchronouslyForTime，旧系统使用单元素批量接口。
/// 完成回调始终派发到主队列且只调用一次；成功时 image 非空，失败或取消时 image 为空且 error 非空。
/// 新的截图请求会取消同一 asset 的旧请求；取消错误为 NSCocoaErrorDomain / NSUserCancelledError。
- (void)ps_screenshotAtTime:(CMTime)time configure:(void(^_Nullable)(AVAssetImageGenerator *generator))configure completionHandler:(void(^_Nullable)(UIImage *_Nullable image, NSError *_Nullable error))completionHandler;

/// 按指定时间逐帧异步生成截图。configure 在调用线程同步执行。
/// 每个 requestedTime 恰好回调一次，回调始终在主队列；成功时 image 非空且 error 为空，失败或取消时 image 为空且 error 非空。
/// 新请求或 ps_cancelScreenshot 会取消未完成的帧，并以 NSCocoaErrorDomain / NSUserCancelledError 回调这些帧。
- (void)ps_screenshotsAtTimes:(NSArray<NSValue *> *)requestedTimes configure:(void(^_Nullable)(AVAssetImageGenerator *generator))configure completionHandler:(void(^_Nullable)(CMTime requestedTime, UIImage *_Nullable image, NSError *_Nullable error))completionHandler;

/// 取消当前截图任务。重复调用无副作用；取消会为尚未回调的请求时间发送一次取消回调。
- (void)ps_cancelScreenshot;

@end

NS_ASSUME_NONNULL_END
