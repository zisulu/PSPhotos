//
//  PhotosService.h
//  PSPhotos
//
//  Created by zisu on 2018/11/22.
//  Copyright © 2018年 zisu. All rights reserved.
//

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <Photos/Photos.h>
#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXTERN NSString * const PSErrorDomain;
FOUNDATION_EXTERN NSString * const PSBundleNameKey;
FOUNDATION_EXTERN NSString * const PSBundleDisplayNameKey;
FOUNDATION_EXPORT NSString * const PSPhotoLibraryUsageDescriptionKey;

@interface PhotosService : NSObject

/// 临时文件存储目录，不设置默认存在NSTemporaryDirectory()
@property (nonatomic, copy) NSString *cacheDirectory;

+ (PhotosService *)service;

/// 随机生成的文件名，尽量保证不重复，由当前时间戳+随机数组合而成
+ (NSString *)uniqueRandomFileName;

/// 请求相册读写权限。已经确定状态时同步回调，请求系统授权后在主队列回调。
+ (void)requestAuthorizationWithCompletion:(void (^_Nullable)(PHAuthorizationStatus status))handler;

/// 清除内部缓存
+ (void)clearCaches;

@end

@interface PhotosService (Photo)

// 完全授权和受限授权均可保存。无法加入指定相册时，系统图库保存仍算成功。

/// 保存图片到指定相册，如果指定相册创建失败，则直接保存到系统相册
/// @param image 图片
/// @param albumName 相册名称，不传则只保存到相机胶卷
/// @param completion 完成
+ (void)saveImage:(UIImage *)image toAlbum:(NSString *__nullable)albumName completion:(void (^__nullable)(NSError *__nullable error))completion;

/// 保存图片到指定相册，如果指定相册创建失败，则直接保存到系统相册
/// @param imageData 图片元数据
/// @param isGIF 是否为GIF
/// @param albumName 相册名称，不传则只保存到相机胶卷
/// @param completion 完成
+ (void)saveImageData:(NSData *)imageData isGIF:(BOOL)isGIF toAlbum:(NSString *__nullable)albumName completion:(void (^__nullable)(NSError *__nullable error))completion;

/// 保存图片到指定相册，如果指定相册创建失败，则直接保存到系统相册
/// @param fileURL 图片的沙盒路径
/// @param albumName 相册名称，不传则只保存到相机胶卷
/// @param completion 完成
+ (void)saveImageWithURL:(NSURL *)fileURL toAlbum:(NSString *__nullable)albumName completion:(void (^__nullable)(NSError *__nullable error))completion;

@end

@interface PhotosService (Video)

/// 拷贝视频到系统图库。
+ (void)saveVideoWithURL:(NSURL *)fileURL completion:(void (^_Nullable)(NSError *_Nullable error))completion;

/// 保存视频到指定相册，如果指定相册创建失败，则直接保存到系统相册
/// 完全授权和受限授权均可保存。默认拷贝视频，无法加入指定相册时仍视为保存成功。
/// @param fileURL 视频的沙盒路径
/// @param albumName 相册名称，不传则只保存到相机胶卷
/// @param completion 完成
+ (void)saveVideoWithURL:(NSURL *)fileURL toAlbum:(NSString *__nullable)albumName completion:(void (^__nullable)(NSError *__nullable error))completion;

/**
 保存视频到指定相册，如果指定相册创建失败，则直接保存到系统相册

 @param fileURL 视频的沙盒路径
 @param shouldMoveFile 移动视频而非拷贝
 @param albumName 相册名称，不传则只保存到相机胶卷
 @param completion 完成
*/
+ (void)saveVideoWithURL:(NSURL *)fileURL shouldMoveFile:(BOOL)shouldMoveFile toAlbum:(NSString *__nullable)albumName completion:(void (^__nullable)(NSError *__nullable error))completion;

@end

@interface PhotosService (System)

/// 是否获得完整相册读写权限。受限授权请使用 ps_isAlbumLimited 判断。
+ (BOOL)ps_isAlbumAuthorized;
+ (BOOL)ps_isAlbumLimited;
+ (PHAuthorizationStatus)ps_albumAuthorizationStatus;
+ (BOOL)ps_isCameraAuthorized;
+ (AVAuthorizationStatus)ps_cameraAuthorizationStatus;

/// info.plist
+ (NSDictionary *)ps_infoDictionary;

/// 去手机设置
+ (void)ps_openPhoneSettings;

@end

@interface NSError (PhotosService)

+ (NSError *)ps_errorWithMessage:(NSString *)errorMessage code:(NSInteger)code;

@end

NS_ASSUME_NONNULL_END
