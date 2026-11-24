//
//  AVAssetExportSession+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2019/7/1.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "AVAssetExportSession+PSExtends.h"
#import "PSDefines.h"

/// Dummy class for category
@interface AVAssetExportSession_PSExtends : NSObject @end
@implementation AVAssetExportSession_PSExtends @end

@implementation AVAssetExportSession (PSExtends)

+ (void)ps_exportAsset:(AVAsset *)asset presetName:(NSString *)presetName configure:(void (^)(AVAssetExportSession * _Nonnull))prepare success:(void (^)(AVAssetExportSession * _Nonnull, NSURL * _Nonnull))success failure:(void (^)(AVAssetExportSession * _Nullable, NSError * _Nonnull))failure
{
    [self ps_exportAsset:asset presetName:presetName configure:prepare success:success failure:failure onFinish:nil];
}

+ (void)ps_exportAsset:(AVAsset *)asset presetName:(NSString *)presetName configure:(void (^)(AVAssetExportSession *))prepare success:(void (^)(AVAssetExportSession *, NSURL *))success failure:(void (^)(AVAssetExportSession *, NSError *))failure onFinish:(void (^)(AVAssetExportSession *))finish
{
    AVAssetExportSession *exportSession = [AVAssetExportSession exportSessionWithAsset:asset presetName:presetName];
    if (!exportSession) {
        if (failure) {
            failure(nil, [self ps_exportErrorWithMessage:@"无法使用指定预设创建导出会话" errorCode:PSErrorCodeExportFailed]);
        }
        return;
    }
    if (prepare) {
        prepare(exportSession);
    }
    NSURL *outputURL = exportSession.outputURL;
    if (!outputURL.isFileURL || !exportSession.outputFileType.length) {
        if (finish) {
            finish(exportSession);
        }
        if (failure) {
            failure(exportSession, [self ps_exportErrorWithMessage:@"需要指定导出文件 URL 和文件类型" errorCode:PSErrorCodeExportFailed]);
        }
        return;
    }
    // The native session owns its output and cancellation. Keep its URL and status observable.
    [exportSession exportAsynchronouslyWithCompletionHandler:^{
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
                failure(exportSession, error ?: [self ps_exportErrorWithMessage:@"由于未知原因暂不支持导出该视频" errorCode:PSErrorCodeExportFailed]);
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
