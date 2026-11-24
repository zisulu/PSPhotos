//
//  PHAsset+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2019/7/1.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "PHAsset+PSExtends.h"
#import "PSDefines.h"
#import "PhotosService.h"
#import "PHImageManager+PSExtends.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

/// Dummy class for category
@interface PHAsset_PSExtends : NSObject @end
@implementation PHAsset_PSExtends @end

static PHAssetResource *PSPrimaryAssetResource(PHAsset *asset, BOOL preferCurrent)
{
    PHAssetResourceType originalType;
    PHAssetResourceType currentType;
    switch (asset.mediaType) {
        case PHAssetMediaTypeImage:
            originalType = PHAssetResourceTypePhoto;
            currentType = PHAssetResourceTypeFullSizePhoto;
            break;
        case PHAssetMediaTypeVideo:
            originalType = PHAssetResourceTypeVideo;
            currentType = PHAssetResourceTypeFullSizeVideo;
            break;
        case PHAssetMediaTypeAudio:
            originalType = currentType = PHAssetResourceTypeAudio;
            break;
        default:
            return nil;
    }
    PHAssetResourceType preferredType = preferCurrent ? currentType : originalType;
    PHAssetResourceType fallbackType = preferCurrent ? originalType : currentType;
    PHAssetResource *fallback = nil;
    for (PHAssetResource *resource in [PHAssetResource assetResourcesForAsset:asset]) {
        if (resource.type == preferredType) {
            return resource;
        }
        if (resource.type == fallbackType && !fallback) {
            fallback = resource;
        }
    }
    return fallback;
}

@implementation PHAsset (PSExtends)

- (BOOL)ps_isGIF
{
    return self.playbackStyle == PHAssetPlaybackStyleImageAnimated;
}

- (BOOL)ps_isPNG
{
    NSString *identifier = self.ps_UTIString;
    if (identifier) {
        return [identifier isEqualToString:UTTypePNG.identifier];
    }
    return [self.ps_fileName.pathExtension.lowercaseString isEqualToString:@"png"];
}

- (BOOL)ps_isJPEG
{
    NSString *identifier = self.ps_UTIString;
    if (identifier) {
        return [identifier isEqualToString:UTTypeJPEG.identifier];
    }
    NSString *extension = self.ps_fileName.pathExtension.lowercaseString;
    return [extension isEqualToString:@"jpeg"] || [extension isEqualToString:@"jpg"];
}

- (BOOL)ps_isVideo
{
    return (self.mediaType == PHAssetMediaTypeVideo);
}

- (NSString *)ps_fileName
{
    PHAssetResource *resource = PSPrimaryAssetResource(self, NO);
    if (@available(iOS 27.0, *)) {
        return resource.filename;
    }
    // This public property is needed on iOS 15–26; iOS 27 uses filename above.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    NSString *filename = resource.originalFilename;
#pragma clang diagnostic pop
    return filename;
}

- (NSString *)ps_UTIString
{
    PHAssetResource *resource = PSPrimaryAssetResource(self, NO);
    if (@available(iOS 26.0, *)) {
        return resource.contentType.identifier;
    }
    return resource.uniformTypeIdentifier;
}

- (PHAssetResourceDataRequestID)ps_requestLocalAvailabilityWithCompletion:(void (^)(PSAssetLocalAvailability, NSError * _Nullable))completion
{
    PHAssetResource *resource = PSPrimaryAssetResource(self, YES);
    if (!resource) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSError *error = [NSError ps_errorWithMessage:@"没有可读取的主媒体资源" code:PSErrorCodeInvalid];
            completion(PSAssetLocalAvailabilityFailed, error);
        });
        return PHInvalidAssetResourceDataRequestID;
    }

    PHAssetResourceRequestOptions *options = [[PHAssetResourceRequestOptions alloc] init];
    options.networkAccessAllowed = NO;
    return [[PHAssetResourceManager defaultManager] requestDataForAssetResource:resource options:options dataReceivedHandler:^(__unused NSData *data) {
        // 探测只关注是否完整读取，不累积媒体数据。
    } completionHandler:^(NSError *error) {
        PSAssetLocalAvailability availability = error ? PSAssetLocalAvailabilityFailed : PSAssetLocalAvailabilityAvailable;
        if ([error.domain isEqualToString:PHPhotosErrorDomain]) {
            if (error.code == PHPhotosErrorNetworkAccessRequired) {
                availability = PSAssetLocalAvailabilityRequiresNetwork;
            } else if (error.code == PHPhotosErrorUserCancelled) {
                availability = PSAssetLocalAvailabilityCancelled;
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(availability, error);
        });
    }];
}

- (PSAssetResourceExportTask *)ps_exportOriginalVideoToURL:(NSURL *)destinationURL
                                     networkAccessAllowed:(BOOL)networkAccessAllowed
                                          progressHandler:(PSAssetResourceExportProgressHandler)progressHandler
                                               completion:(PSAssetResourceExportCompletion)completion
{
    return [PSAssetResourceExportTask exportOriginalVideoForAsset:self toURL:destinationURL networkAccessAllowed:networkAccessAllowed progressHandler:progressHandler completion:completion];
}

- (PSAssetResourceExportTask *)ps_exportOriginalLivePhotoToDirectoryURL:(NSURL *)destinationURL
                                                  networkAccessAllowed:(BOOL)networkAccessAllowed
                                                       progressHandler:(PSAssetResourceExportProgressHandler)progressHandler
                                                            completion:(PSAssetResourceExportCompletion)completion
{
    return [PSAssetResourceExportTask exportOriginalLivePhotoForAsset:self toDirectoryURL:destinationURL networkAccessAllowed:networkAccessAllowed progressHandler:progressHandler completion:completion];
}

+ (BOOL)ps_isDownloadFinined:(NSDictionary *)info
{
    BOOL downloadFinined = (![self ps_isDegraded:info] && ![self ps_isCancelled:info] && ![self ps_error:info]);
    return downloadFinined;
}

+ (BOOL)ps_isIniCloud:(NSDictionary *)info
{
    return [[info objectForKey:PHImageResultIsInCloudKey] boolValue];
}

+ (BOOL)ps_isDegraded:(NSDictionary *)info
{
    return [[info objectForKey:PHImageResultIsDegradedKey] boolValue];
}

+ (BOOL)ps_isCancelled:(NSDictionary *)info
{
    return [[info objectForKey:PHImageCancelledKey] boolValue];
}

+ (NSError *)ps_error:(NSDictionary *)info
{
    return [info objectForKey:PHImageErrorKey];
}

+ (BOOL)ps_isiCloudSyncError:(NSError *)error
{
    if (!error) return NO;
    if ([error.domain isEqualToString:@"CKErrorDomain"]
        || [error.domain isEqualToString:@"CloudPhotoLibraryErrorDomain"]) {
        return YES;
    }
    return NO;
}

- (PHImageRequestID)ps_requestImageWithOptions:(void (^)(PHImageRequestOptions * _Nonnull))optionsHandler
                                    targetSize:(CGSize)targetSize
                                   contentMode:(PHImageContentMode)contentMode
                                  resultHandler:(void (^)(UIImage * _Nullable, NSDictionary * _Nullable))completion
{
    PHImageRequestOptions *requestOptions = [[PHImageRequestOptions alloc] init];
    if (optionsHandler) {
        optionsHandler(requestOptions);
    }
    return [[PHImageManager defaultManager] requestImageForAsset:self targetSize:targetSize contentMode:contentMode options:requestOptions resultHandler:completion];
}

- (PHImageRequestID)ps_requestLivePhotoWithOptions:(void (^)(PHLivePhotoRequestOptions * _Nonnull))optionsHandler
                                        targetSize:(CGSize)targetSize
                                       contentMode:(PHImageContentMode)contentMode
                                     resultHandler:(void (^)(PHLivePhoto * _Nullable, NSDictionary * _Nullable))completion
{
    PHLivePhotoRequestOptions *requestOptions = [[PHLivePhotoRequestOptions alloc] init];
    if (optionsHandler) {
        optionsHandler(requestOptions);
    }
    return [[PHImageManager defaultManager] requestLivePhotoForAsset:self targetSize:targetSize contentMode:contentMode options:requestOptions resultHandler:completion];
}

- (PHImageRequestID)ps_requestImageDataWithOptions:(void (^)(PHImageRequestOptions * _Nonnull))optionsHandler resultHandler:(void (^)(NSData * _Nullable, NSString * _Nullable, UIImageOrientation, NSDictionary * _Nullable))completion
{
    PHImageRequestOptions *requestOptions = [[PHImageRequestOptions alloc] init];
    if (optionsHandler) {
        optionsHandler(requestOptions);
    }
    return [[PHImageManager defaultManager] ps_requestImageDataForAsset:self options:requestOptions resultHandler:completion];
}

- (PHImageRequestID)ps_requestPlayerItemWithProgressHandler:(PHAssetVideoProgressHandler)progressHandler resultHandler:(nonnull void (^)(AVPlayerItem * _Nullable, NSDictionary * _Nullable))completion
{
    PHVideoRequestOptions *requestOptions = [[PHVideoRequestOptions alloc] init];
    requestOptions.networkAccessAllowed = YES;
    requestOptions.deliveryMode = PHVideoRequestOptionsDeliveryModeHighQualityFormat;
    requestOptions.progressHandler = progressHandler;
    return [[PHImageManager defaultManager] requestPlayerItemForVideo:self options:requestOptions resultHandler:completion];
}

- (PHImageRequestID)ps_requestVideoAssetWithProgressHandler:(PHAssetVideoProgressHandler)progressHandler resultHandler:(nonnull void (^)(AVAsset * _Nullable, AVAudioMix * _Nullable, NSDictionary * _Nullable))completion
{
    PHVideoRequestOptions *requestOptions = [[PHVideoRequestOptions alloc] init];
    requestOptions.networkAccessAllowed = YES;
    requestOptions.deliveryMode = PHVideoRequestOptionsDeliveryModeHighQualityFormat;
    requestOptions.progressHandler = progressHandler;
    return [[PHImageManager defaultManager] requestAVAssetForVideo:self options:requestOptions resultHandler:completion];
}

@end

@implementation PHAsset (PSConvenience)

- (PHImageRequestID)ps_requestImageWithSize:(CGSize)targetSize
                            progressHandler:(nullable PHAssetImageProgressHandler)progressHandler
                               resultHandler:(nonnull void (^)(UIImage * _Nullable, NSDictionary * _Nullable))completion
{
    return [self ps_requestImageWithOptions:^(PHImageRequestOptions * _Nonnull options) {
        options.networkAccessAllowed = YES;
        if (!CGSizeEqualToSize(targetSize, PHImageManagerMaximumSize)) {
            options.resizeMode = PHImageRequestOptionsResizeModeFast;
        }
        options.progressHandler = progressHandler;
    } targetSize:targetSize contentMode:PHImageContentModeAspectFill resultHandler:completion];
}

- (PHImageRequestID)ps_requestImageDataWithProgressHandler:(PHAssetImageProgressHandler)progressHandler
                                             resultHandler:(nonnull void (^)(NSData * _Nullable, NSString * _Nullable, UIImageOrientation, NSDictionary * _Nullable))completion
{
    return [self ps_requestImageDataWithOptions:^(PHImageRequestOptions * _Nonnull options) {
        options.networkAccessAllowed = YES;
        if ([self ps_isGIF]) {
            options.version = PHImageRequestOptionsVersionOriginal;
        }
        options.progressHandler = progressHandler;
    } resultHandler:completion];
}

- (void)ps_exportImageDataToURL:(NSURL *)fileURL progressHandler:(void (^)(CGFloat))progressHandler
                     completion:(void (^)(NSURL * _Nullable, NSDictionary * _Nullable, NSError * _Nullable))completion
{
    if (!fileURL) {
        NSString *extension = @"png";
        if (self.ps_isGIF) {
            extension = @"gif";
        } else if (self.ps_isJPEG) {
            extension = @"jpg";
        }
        NSString *fileName = [NSString stringWithFormat:@"%@.%@", [PhotosService uniqueRandomFileName], extension];
        NSString *filePath = [[PhotosService service].cacheDirectory stringByAppendingPathComponent:fileName];
        fileURL = [NSURL fileURLWithPath:filePath];
    }
    [self ps_requestImageDataWithProgressHandler:^(double progress, NSError * _Nullable error, BOOL * _Nonnull stop, NSDictionary * _Nullable info) {
        if (progressHandler) {
            dispatch_async(dispatch_get_main_queue(), ^{
                progressHandler(progress);
            });
        }
    } resultHandler:^(NSData * _Nullable imageData, NSString * _Nullable dataUTI, UIImageOrientation orientation, NSDictionary * _Nullable info) {
        BOOL isDownloadFinined = [PHAsset ps_isDownloadFinined:info];
        if (imageData && isDownloadFinined) {
            dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
                NSError *aError = nil;
                [imageData writeToURL:fileURL options:NSDataWritingAtomic error:&aError];
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (!aError) {
                        if (completion) {
                            completion(fileURL, info, nil);
                        }
                    } else {
                        if (completion) {
                            completion(nil, info, aError);
                        }
                    }
                });
            });
        } else {
            NSError *error = [PHAsset ps_error:info];
            if (error) {
                if (completion) {
                    completion(nil, info, error);
                }
            } else {
                /// 这里可能是低清图或者被取消之类的，不作回调
            }
        }
    }];
}

@end
