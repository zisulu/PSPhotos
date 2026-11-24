//
//  AVAssetImageGenerator+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2020/12/31.
//  Copyright © 2020 zisu. All rights reserved.
//

#import "AVAssetImageGenerator+PSExtends.h"
#import <errno.h>
#import <string.h>

/// Dummy class for category
@interface AVAssetImageGenerator_PSExtends : NSObject @end
@implementation AVAssetImageGenerator_PSExtends @end

@interface PSBatchImageGenerator : AVAssetImageGenerator
@property (nonatomic) BOOL preparing;
@property (nonatomic) BOOL cancelledDuringPrepare;
@end

@implementation PSBatchImageGenerator
- (void)cancelAllCGImageGeneration
{
    if (self.preparing) {
        self.cancelledDuringPrepare = YES;
    }
    [super cancelAllCGImageGeneration];
}
@end

@implementation AVAssetImageGenerator (PSExtends)

- (void)ps_generateImagesAtTimes:(NSArray<NSValue *> *)times onResult:(void (^)(AVAssetImageGenerator *, UIImage *, NSError *, BOOL))onResult
{
    NSString *invalidReason = times.count == 0 ? @"No image times were requested." : nil;
    for (NSValue *value in times) {
        if (![value isKindOfClass:NSValue.class] || strcmp(value.objCType, @encode(CMTime)) != 0 || !CMTIME_IS_NUMERIC(value.CMTimeValue)) {
            invalidReason = @"Image times must be numeric CMTime values.";
            break;
        }
    }
    if (invalidReason) {
        NSError *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EINVAL userInfo:@{NSLocalizedDescriptionKey: invalidReason}];
        dispatch_async(dispatch_get_main_queue(), ^{
            onResult(self, nil, error, YES);
        });
        return;
    }

    __block NSUInteger remaining = times.count;
    [self generateCGImagesAsynchronouslyForTimes:times completionHandler:^(CMTime requestedTime, CGImageRef image, CMTime actualTime, AVAssetImageGeneratorResult result, NSError *error) {
        // The SDK lends the CGImage only for this callback. UIImage retains it across the queue hop.
        UIImage *resultImage = result == AVAssetImageGeneratorSucceeded && image ? [UIImage imageWithCGImage:image] : nil;
        if (result == AVAssetImageGeneratorCancelled) {
            error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSUserCancelledError userInfo:nil];
        } else if (!resultImage && !error) {
            error = [NSError errorWithDomain:AVFoundationErrorDomain code:AVErrorUnknown userInfo:@{NSLocalizedDescriptionKey: @"No image was generated."}];
        }
        // The handler keeps the generator alive. Count every SDK result on the main queue.
        dispatch_async(dispatch_get_main_queue(), ^{
            onResult(self, resultImage, resultImage ? nil : error, --remaining == 0);
        });
    }];
}

+ (void)ps_generateImagesWithAsset:(AVAsset *)asset requestedTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator *))prepare success:(void (^)(AVAssetImageGenerator *, UIImage *))success failure:(void (^)(AVAssetImageGenerator *, NSError *))failure
{
    [self ps_generateImagesWithAsset:asset requestedTimes:requestedTimes configure:prepare success:success failure:failure onFinish:nil];
}

+ (void)ps_generateImagesWithAsset:(AVAsset *)asset requestedTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator *))prepare success:(void (^)(AVAssetImageGenerator *, UIImage *))success failure:(void (^)(AVAssetImageGenerator *, NSError *))failure onFinish:(void (^)(AVAssetImageGenerator *))finish
{
    NSArray<NSValue *> *times = [requestedTimes copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        PSBatchImageGenerator *generator = [[PSBatchImageGenerator alloc] initWithAsset:asset];
        generator.preparing = YES;
        if (prepare) {
            prepare(generator);
        }
        generator.preparing = NO;
        if (generator.cancelledDuringPrepare) {
            if (finish) {
                finish(generator);
            }
            return;
        }
        [generator ps_generateImagesAtTimes:times onResult:^(AVAssetImageGenerator *generator, UIImage *image, NSError *error, BOOL finished) {
            if (finished && finish) {
                finish(generator);
            }
            if (image) {
                if (success) {
                    success(generator, image);
                }
            } else if (failure && !(error.code == NSUserCancelledError && [error.domain isEqualToString:NSCocoaErrorDomain])) {
                failure(generator, error);
            }
        }];
    });
}

@end
