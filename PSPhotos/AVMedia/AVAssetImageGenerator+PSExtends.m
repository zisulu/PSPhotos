//
//  AVAssetImageGenerator+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2020/12/31.
//  Copyright © 2020 zisu. All rights reserved.
//

#import "AVAssetImageGenerator+PSExtends.h"

extern void PSGenerateImages(AVAssetImageGenerator *generator, NSArray<NSValue *> *times, void (^onResult)(AVAssetImageGenerator *, UIImage *, NSError *, AVAssetImageGeneratorResult, BOOL));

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
    @synchronized (self) {
        if (self.preparing) {
            self.cancelledDuringPrepare = YES;
        }
        [super cancelAllCGImageGeneration];
    }
}
@end

@implementation AVAssetImageGenerator (PSExtends)

+ (void)ps_generateImagesWithAsset:(AVAsset *)asset requestedTimes:(NSArray<NSValue *> *)requestedTimes configure:(void (^)(AVAssetImageGenerator *))prepare success:(void (^)(AVAssetImageGenerator *, UIImage *))success failure:(void (^)(AVAssetImageGenerator *, NSError *))failure
{
    NSArray<NSValue *> *times = [requestedTimes copy];
    dispatch_async(dispatch_get_main_queue(), ^{
        PSBatchImageGenerator *generator = [[PSBatchImageGenerator alloc] initWithAsset:asset];
        generator.preparing = YES;
        if (prepare) {
            prepare(generator);
        }
        @synchronized (generator) {
            generator.preparing = NO;
            if (generator.cancelledDuringPrepare) {
                return;
            }
            PSGenerateImages(generator, times, ^(AVAssetImageGenerator *imageGenerator, UIImage *image, NSError *error, AVAssetImageGeneratorResult result, BOOL finished) {
                if (image) {
                    if (success) success(imageGenerator, image);
                } else if (failure && result != AVAssetImageGeneratorCancelled) {
                    failure(imageGenerator, error);
                }
            });
        }
    });
}

@end
