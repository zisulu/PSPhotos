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

@interface PSAssetLocalAvailabilityTask ()
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) PHAssetResourceManager *manager;
@property (nonatomic, strong) NSMutableDictionary<NSUUID *, NSNumber *> *requests;
@property (nonatomic, copy) void (^completion)(BOOL, NSError *);
@property (nonatomic) NSUInteger remaining;
@property (nonatomic) BOOL finished;
- (instancetype)initWithAsset:(PHAsset *)asset manager:(PHAssetResourceManager *)manager resources:(nullable NSArray<PHAssetResource *> *)resources completion:(void (^)(BOOL, NSError *))completion;
@end

@implementation PSAssetLocalAvailabilityTask
- (instancetype)initWithAsset:(PHAsset *)asset manager:(PHAssetResourceManager *)manager resources:(NSArray<PHAssetResource *> *)resources completion:(void (^)(BOOL, NSError *))completion
{
    self = [super init];
    if (self) {
        _queue = dispatch_queue_create("com.psphotos.local-availability", DISPATCH_QUEUE_SERIAL);
        _manager = manager;
        _requests = [NSMutableDictionary dictionary];
        _completion = [completion copy];
        dispatch_async(_queue, ^{
            NSArray *all = resources ?: [PHAssetResource assetResourcesForAsset:asset];
            NSArray *types;
            if (asset.mediaType == PHAssetMediaTypeImage) {
                types = (asset.mediaSubtypes & PHAssetMediaSubtypePhotoLive) ? @[@(PHAssetResourceTypePhoto), @(PHAssetResourceTypePairedVideo)] : @[@(PHAssetResourceTypePhoto)];
            } else if (asset.mediaType == PHAssetMediaTypeVideo) {
                types = @[@(PHAssetResourceTypeVideo)];
            } else {
                types = @[];
            }
            NSMutableArray *selected = [NSMutableArray array];
            for (NSNumber *type in types) {
                NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(PHAssetResource *resource, NSDictionary *bindings) {
                    return resource.type == type.integerValue;
                }];
                NSArray *matches = [all filteredArrayUsingPredicate:predicate];
                if (matches.count != 1) break;
                [selected addObject:matches.firstObject];
            }
            if (!types.count || selected.count != types.count) {
                [self finish:[NSError ps_errorWithMessage:@"缺少或存在多个原始媒体资源" code:PSErrorCodeInvalid]];
                return;
            }
            self.remaining = selected.count;
            PHAssetResourceRequestOptions *options = [PHAssetResourceRequestOptions new];
            options.networkAccessAllowed = NO;
            for (PHAssetResource *resource in selected) {
                NSUUID *token = [NSUUID UUID];
                PHAssetResourceDataRequestID requestID = [self.manager requestDataForAssetResource:resource options:options dataReceivedHandler:^(__unused NSData *data) {
                } completionHandler:^(NSError *error) {
                    dispatch_async(self.queue, ^{
                        if (self.finished || !self.requests[token]) return;
                        [self.requests removeObjectForKey:token];
                        if (error) [self finish:error];
                        else if (--self.remaining == 0) [self finish:nil];
                    });
                }];
                if (requestID == PHInvalidAssetResourceDataRequestID) {
                    [self finish:[NSError ps_errorWithMessage:@"无法启动原始资源读取" code:PSErrorCodeInvalid]];
                    return;
                }
                self.requests[token] = @(requestID);
            }
        });
    }
    return self;
}

- (void)finish:(NSError *)error
{
    if (self.finished) return;
    self.finished = YES;
    for (NSNumber *request in self.requests.allValues) {
        [self.manager cancelDataRequest:request.intValue];
    }
    [self.requests removeAllObjects];
    self.manager = nil;
    void (^completion)(BOOL, NSError *) = self.completion;
    self.completion = nil;
    dispatch_async(dispatch_get_main_queue(), ^{ completion(error == nil, error); });
}

- (void)cancel
{
    dispatch_async(self.queue, ^{
        [self finish:[NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil]];
    });
}
@end

@implementation PHAsset (PSExtends)

- (nullable PHAssetResource *)ps_primaryResourcePreferCurrent:(BOOL)preferCurrent
{
    PHAssetResourceType originalType;
    PHAssetResourceType currentType;
    switch (self.mediaType) {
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
    for (PHAssetResource *resource in [PHAssetResource assetResourcesForAsset:self]) {
        if (resource.type == preferredType) return resource;
        if (resource.type == fallbackType && !fallback) fallback = resource;
    }
    return fallback;
}

- (nullable PHAssetResource *)ps_resourceWithType:(PHAssetResourceType)type
{
    for (PHAssetResource *resource in [PHAssetResource assetResourcesForAsset:self]) {
        if (resource.type == type) {
            return resource;
        }
    }
    return nil;
}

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
    PHAssetResource *resource = [self ps_primaryResourcePreferCurrent:NO];
#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        return resource.filename;
    }
#endif
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return resource.originalFilename;
#pragma clang diagnostic pop
}

- (NSString *)ps_UTIString
{
    PHAssetResource *resource = [self ps_primaryResourcePreferCurrent:NO];
    if (@available(iOS 26.0, *)) {
        return resource.contentType.identifier;
    }
    return resource.uniformTypeIdentifier;
}

- (PSAssetLocalAvailabilityTask *)ps_requestLocalAvailabilityWithCompletion:(void (^)(BOOL, NSError * _Nullable))completion
{
    return [[PSAssetLocalAvailabilityTask alloc] initWithAsset:self manager:[PHAssetResourceManager defaultManager] resources:nil completion:completion];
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

- (PHImageRequestID)ps_requestImageDataWithOptions:(void (^)(PHImageRequestOptions * _Nonnull))optionsHandler resultHandler:(void (^)(NSData * _Nullable, NSString * _Nullable, UIImageOrientation, NSDictionary * _Nullable))completion
{
    PHImageRequestOptions *requestOptions = [[PHImageRequestOptions alloc] init];
    if (optionsHandler) {
        optionsHandler(requestOptions);
    }
    return [[PHImageManager defaultManager] ps_requestImageDataForAsset:self options:requestOptions resultHandler:completion];
}

@end

@implementation PHAsset (PSConvenience)

- (PHImageRequestID)ps_requestImageWithSize:(CGSize)targetSize
                            progressHandler:(nullable PHAssetImageProgressHandler)progressHandler
                               resultHandler:(nonnull void (^)(UIImage * _Nullable, NSDictionary * _Nullable))completion
{
    PHImageRequestOptions *options = [[PHImageRequestOptions alloc] init];
    options.networkAccessAllowed = YES;
    if (!CGSizeEqualToSize(targetSize, PHImageManagerMaximumSize)) {
        options.resizeMode = PHImageRequestOptionsResizeModeFast;
    }
    options.progressHandler = progressHandler;
    return [[PHImageManager defaultManager] requestImageForAsset:self targetSize:targetSize contentMode:PHImageContentModeAspectFill options:options resultHandler:completion];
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
