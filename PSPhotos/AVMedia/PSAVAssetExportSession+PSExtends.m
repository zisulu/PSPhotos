//
//  PSAVAssetExportSession+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2019/7/26.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "PSAVAssetExportSession+PSExtends.h"
#import "PSDefines.h"

@interface PSAVAssetExportSession (PSExportInternal)
- (void)ps_startExportWithCompletion:(void (^)(NSURL *outputURL))handler;
@end

/// Dummy class for category
@interface PSAVAssetExportSession_PSExtends : NSObject @end
@implementation PSAVAssetExportSession_PSExtends @end

@implementation PSAVAssetExportSession (PSExtends)

+ (void)ps_exportAsset:(AVAsset *)asset configure:(void (^)(PSAVAssetExportSession *))prepare success:(void (^)(PSAVAssetExportSession *, NSURL *))success failure:(void (^)(PSAVAssetExportSession *, NSError *))failure
{
    [self ps_exportAsset:asset configure:prepare success:success failure:failure onFinish:nil];
}

+ (void)ps_exportAsset:(AVAsset *)asset configure:(void (^)(PSAVAssetExportSession *))prepare success:(void (^)(PSAVAssetExportSession *, NSURL *))success failure:(void (^)(PSAVAssetExportSession *, NSError *))failure onFinish:(void (^)(PSAVAssetExportSession *))finish
{
    PSAVAssetExportSession *exportSession = [PSAVAssetExportSession exportSessionWithAsset:asset];
    if (prepare) {
        prepare(exportSession);
    }
    [exportSession ps_startExportWithCompletion:^(NSURL *outputURL) {
        AVAssetExportSessionStatus status = exportSession.status;
        NSError *error = exportSession.error;
        if (finish) {
            finish(exportSession);
        }
        if (status == AVAssetExportSessionStatusCompleted) {
            if (success) {
                success(exportSession, outputURL);
            }
        } else if (status == AVAssetExportSessionStatusCancelled) {
            PSLog(@"视频导出取消...");
        } else {
            if (failure) {
                if (!error) {
                    NSString *errorMessage = @"由于未知原因暂不支持导出该视频";
                    error = [self ps_exportErrorWithMessage:errorMessage errorCode:PSErrorCodeExportFailed];
                }
                failure(exportSession, error);
            }
        }
    }];
}

+ (NSError *)ps_exportErrorWithMessage:(NSString *)errorMessage errorCode:(NSInteger)errorCode
{
    NSError *error = [NSError errorWithDomain:AVFoundationErrorDomain code:errorCode userInfo:@{
                                                                                                NSLocalizedDescriptionKey : errorMessage,
                                                                                                NSLocalizedFailureReasonErrorKey : errorMessage,
                                                                                                }];
    return error;
}

@end
