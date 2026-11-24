//
//  PHAsset+PSExtends.h
//  PSPhotos
//
//  Created by zisu on 2019/7/1.
//  Copyright © 2019 zisu. All rights reserved.
//

#import <Photos/Photos.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import "PSAssetResourceExportTask.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PSAssetLocalAvailability) {
    PSAssetLocalAvailabilityAvailable,
    PSAssetLocalAvailabilityRequiresNetwork,
    PSAssetLocalAvailabilityFailed,
    PSAssetLocalAvailabilityCancelled,
};

@interface PHAsset (PSExtends)

/// 是否为GIF
- (BOOL)ps_isGIF;

/// 是否为PNG
- (BOOL)ps_isPNG;

/// 是否为JPEG
- (BOOL)ps_isJPEG;

/// 是否是视频
- (BOOL)ps_isVideo;

/// UTI
- (nullable NSString *)ps_UTIString;

/// 主媒体资源的文件名。无主媒体资源或文件名时返回 nil。
- (nullable NSString *)ps_fileName;

/// 异步探测当前主媒体资源能否完整地从本地读取，不访问网络。Live Photo 仅探测静态图。
/// 在主队列回调一次。系统请求返回的 error 原样传递。
/// 使用 PHAssetResourceManager.defaultManager 的 cancelDataRequest: 取消；无可探测资源时返回无效请求 ID。
- (PHAssetResourceDataRequestID)ps_requestLocalAvailabilityWithCompletion:(void (^)(PSAssetLocalAvailability availability, NSError *_Nullable error))completion;

/// 导出原始视频资源，不包含编辑结果或调整数据。目标须为不存在的文件 URL，且父目录已存在。
/// 返回的任务可用于取消；成功输出由调用方管理。允许网络访问时可能下载 iCloud 资源。
/// 进度是各资源的网络进度；进度及完成回调均在主队列执行，完成回调异步执行一次，包括取消时。
- (PSAssetResourceExportTask *)ps_exportOriginalVideoToURL:(NSURL *)destinationURL
                                     networkAccessAllowed:(BOOL)networkAccessAllowed
                                          progressHandler:(nullable PSAssetResourceExportProgressHandler)progressHandler
                                               completion:(PSAssetResourceExportCompletion)completion;

/// 导出 Live Photo 的原始图片和配对视频，不包含编辑结果或调整数据。
/// 目标须为不存在的目录 URL，且父目录已存在；成功输出由调用方管理。
/// 返回的任务可用于取消；允许网络访问时可能下载 iCloud 资源。
/// 进度是各资源的网络进度；进度及完成回调均在主队列执行，完成回调异步执行一次，包括取消时。
- (PSAssetResourceExportTask *)ps_exportOriginalLivePhotoToDirectoryURL:(NSURL *)destinationURL
                                                  networkAccessAllowed:(BOOL)networkAccessAllowed
                                                       progressHandler:(nullable PSAssetResourceExportProgressHandler)progressHandler
                                                            completion:(PSAssetResourceExportCompletion)completion;

/// 是否下载完成
+ (BOOL)ps_isDownloadFinined:(nullable NSDictionary *)info;

/// 是否在 iCloud 中
+ (BOOL)ps_isIniCloud:(nullable NSDictionary *)info;

/// 是否是低清图
+ (BOOL)ps_isDegraded:(nullable NSDictionary *)info;

/// 是否已取消
+ (BOOL)ps_isCancelled:(nullable NSDictionary *)info;

/// 错误信息
+ (nullable NSError *)ps_error:(nullable NSDictionary *)info;

/// 是否是 iCloud 同步错误
+ (BOOL)ps_isiCloudSyncError:(nullable NSError *)error;

/// 通用获取 UIImage 的方法，可自定义 PHImageRequestOptions。结果可能回调多次。
- (PHImageRequestID)ps_requestImageWithOptions:(void (^_Nullable)(PHImageRequestOptions *options))optionsHandler
                                    targetSize:(CGSize)targetSize
                                   contentMode:(PHImageContentMode)contentMode
                                  resultHandler:(void (^)(UIImage *_Nullable resultImage, NSDictionary *_Nullable info))completion;

/// 请求 Live Photo，targetSize 以像素传给 Photos，也可使用 PHImageManagerMaximumSize。
/// optionsHandler 可配置网络访问和进度；进度回调由 Photos 调用，stop 仅在回调期间有效。
/// 结果和 info 由 Photos 原样交付，可能在方法返回前同步回调，也可能多次回调低清和最终结果；不保证结果回调队列。
/// 使用 PHImageManager.defaultManager 的 cancelImageRequest: 和返回的请求 ID 取消。
- (PHImageRequestID)ps_requestLivePhotoWithOptions:(void (^_Nullable)(PHLivePhotoRequestOptions *options))optionsHandler
                                        targetSize:(CGSize)targetSize
                                       contentMode:(PHImageContentMode)contentMode
                                     resultHandler:(void (^)(PHLivePhoto *_Nullable livePhoto, NSDictionary *_Nullable info))completion;

/// 通用获取 imageData 的方法，可自定义 PHImageRequestOptions。结果可能回调多次。
- (PHImageRequestID)ps_requestImageDataWithOptions:(void (^_Nullable)(PHImageRequestOptions *options))optionsHandler
                                      resultHandler:(void(^)(NSData *_Nullable imageData, NSString *_Nullable dataUTI, UIImageOrientation orientation, NSDictionary *_Nullable info))completion;

/**
 获取视频，可能会请求网络。进度回调在 Photos 的串行队列执行，stop 仅在回调期间有效。
 */
- (PHImageRequestID)ps_requestPlayerItemWithProgressHandler:(nullable PHAssetVideoProgressHandler)progressHandler resultHandler:(void (^)(AVPlayerItem * __nullable playerItem, NSDictionary *__nullable info))completion;
/// 进度回调与 ps_requestPlayerItemWithProgressHandler:resultHandler: 使用相同的队列和 stop 契约。
- (PHImageRequestID)ps_requestVideoAssetWithProgressHandler:(nullable PHAssetVideoProgressHandler)progressHandler resultHandler:(void (^)(AVAsset *__nullable asset, AVAudioMix *__nullable audioMix, NSDictionary *__nullable info))completion;

@end

@interface PHAsset (PSConvenience)

/// 获取图片，可能会请求网络。targetSize 现在按像素直接传给 Photos，也可使用 PHImageManagerMaximumSize。
/// 从视图的点尺寸换算时使用该视图的 traitCollection.displayScale。
/// 进度回调在 Photos 的串行队列执行，stop 仅在回调期间有效。
/// 结果可能回调多次。
- (PHImageRequestID)ps_requestImageWithSize:(CGSize)targetSize
                            progressHandler:(nullable PHAssetImageProgressHandler)progressHandler
                               resultHandler:(void (^)(UIImage *_Nullable resultImage, NSDictionary *_Nullable info))completion;

/// 获取图片元数据，可能会请求网络。进度回调在 Photos 的串行队列执行，stop 仅在回调期间有效。结果可能回调多次。
- (PHImageRequestID)ps_requestImageDataWithProgressHandler:(nullable PHAssetImageProgressHandler)progressHandler
                                             resultHandler:(void(^)(NSData *_Nullable imageData, NSString *_Nullable dataUTI, UIImageOrientation orientation, NSDictionary *_Nullable info))completion;

/// 基于 ps_requestImageDataWithProgressHandler:resultHandler: 获取图片，并且存储到指定沙盒地址。
/// 低清结果或取消且没有错误时不调用 completion。
- (void)ps_exportImageDataToURL:(NSURL *_Nullable)fileURL progressHandler:(void (^)(CGFloat progress))progressHandler
                     completion:(void(^)(NSURL *__nullable fileURL, NSDictionary *__nullable info, NSError *__nullable error))completion;

@end

NS_ASSUME_NONNULL_END
