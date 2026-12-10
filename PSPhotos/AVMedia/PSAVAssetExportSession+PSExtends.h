//
//  PSAVAssetExportSession+PSExtends.h
//  PSPhotos
//
//  Created by zisu on 2019/7/26.
//  Copyright © 2019 zisu. All rights reserved.
//

#if __has_include(<PSPhotos/PSAVAssetExportSession.h>)
#import <PSPhotos/PSAVAssetExportSession.h>
#else
#import "PSAVAssetExportSession.h"
#endif

NS_ASSUME_NONNULL_BEGIN

@interface PSAVAssetExportSession (PSExtends)

/// Preparation runs inline. Success and failure run on the export queue. Cancellation calls neither.
+ (void)ps_exportAsset:(AVAsset *)asset configure:(void(^_Nullable)(PSAVAssetExportSession *session))prepare success:(void(^_Nullable)(PSAVAssetExportSession *session, NSURL *outputURL))success failure:(void(^_Nullable)(PSAVAssetExportSession *session, NSError *error))failure;

@end

NS_ASSUME_NONNULL_END
