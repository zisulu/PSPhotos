//
//  AVAssetExportSession+PSExtends.h
//  PSPhotos
//
//  Created by zisu on 2019/7/1.
//  Copyright © 2019 zisu. All rights reserved.
//

#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface AVAssetExportSession (PSExtends)

/// Preparation and validation failures run inline. Export results use AVFoundation's callback queue.
/// Cancellation calls neither success nor failure. Use a unique, unused output URL for each export.
+ (void)ps_exportAsset:(AVAsset *)asset presetName:(NSString *)presetName configure:(void(^_Nullable)(AVAssetExportSession *session))prepare success:(void(^_Nullable)(AVAssetExportSession *session, NSURL *outputURL))success failure:(void(^_Nullable)(AVAssetExportSession *_Nullable session, NSError *error))failure;

@end

NS_ASSUME_NONNULL_END
