//
//  AVAssetImageGenerator+PSExtends.h
//  PSPhotos
//
//  Created by zisu on 2020/12/31.
//  Copyright © 2020 zisu. All rights reserved.
//

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AVAssetImageGenerator (PSExtends)

/// 生成指定的一系列时间的截图
/// @param asset 视频
/// @param requestedTimes 时间数组
/// 准备和逐帧结果均异步派发到主队列。在 prepare 内配置生成器，或保留它以取消剩余帧。
/// 可在 prepare 内取消整个批次；取消的帧不回调，空数组回调一次失败。
+ (void)ps_generateImagesWithAsset:(AVAsset *)asset requestedTimes:(NSArray<NSValue *> *)requestedTimes configure:(void(^_Nullable)(AVAssetImageGenerator *generator))prepare success:(void(^_Nullable)(AVAssetImageGenerator *generator, UIImage *resultImage))success failure:(void(^_Nullable)(AVAssetImageGenerator *_Nullable generator, NSError *error))failure;

@end

NS_ASSUME_NONNULL_END
