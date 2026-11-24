#import <Foundation/Foundation.h>
#import <Photos/Photos.h>

NS_ASSUME_NONNULL_BEGIN

FOUNDATION_EXPORT NSErrorDomain const PSAssetResourceExportErrorDomain;
/// Error userInfo key containing an error encountered while removing the temporary directory.
FOUNDATION_EXPORT NSString * const PSAssetResourceExportCleanupErrorKey;

typedef NS_ENUM(NSInteger, PSAssetResourceExportErrorCode) {
    PSAssetResourceExportErrorInvalidAsset = 1,
    PSAssetResourceExportErrorInvalidDestination,
    PSAssetResourceExportErrorResourceSelection,
    PSAssetResourceExportErrorCancelled,
};

/// An exported original resource. contentTypeIdentifier is the resource's UTI.
@interface PSAssetResourceExportResult : NSObject
@property (nonatomic, copy, readonly) NSURL *fileURL;
@property (nonatomic, readonly) PHAssetResourceType resourceType;
@property (nonatomic, copy, readonly) NSString *contentTypeIdentifier;
@end

typedef void (^PSAssetResourceExportProgressHandler)(PHAssetResourceType resourceType, double progress);
typedef void (^PSAssetResourceExportCompletion)(NSArray<PSAssetResourceExportResult *> * _Nullable results, NSError * _Nullable error);

/// Exports original bytes, without edited versions or adjustment data. The caller owns successful output.
/// The destination must be a new file or directory with an existing parent directory.
/// Completion is delivered asynchronously on the main queue exactly once, including cancellation.
/// Progress is Photos' per-resource network progress, delivered on the main queue; it is not total byte progress.
/// An abnormal process exit may leave a temporary directory beside the destination.
@interface PSAssetResourceExportTask : NSObject

/// Set before completion if removing the task's temporary directory failed, even on success.
@property (atomic, strong, readonly, nullable) NSError *cleanupError;

+ (instancetype)exportOriginalVideoForAsset:(PHAsset *)asset
                                     toURL:(NSURL *)destinationURL
                      networkAccessAllowed:(BOOL)networkAccessAllowed
                           progressHandler:(nullable PSAssetResourceExportProgressHandler)progressHandler
                                completion:(PSAssetResourceExportCompletion)completion;

+ (instancetype)exportOriginalLivePhotoForAsset:(PHAsset *)asset
                                  toDirectoryURL:(NSURL *)destinationURL
                            networkAccessAllowed:(BOOL)networkAccessAllowed
                                 progressHandler:(nullable PSAssetResourceExportProgressHandler)progressHandler
                                      completion:(PSAssetResourceExportCompletion)completion;

/// Requests cancellation. A task already committed successfully remains successful.
- (void)cancel;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;
@end

NS_ASSUME_NONNULL_END
