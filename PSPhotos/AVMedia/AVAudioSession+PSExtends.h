//
//  AVAudioSession+PSExtends.h
//  PSPhotos
//
//  Created by zisu on 2020/5/13.
//  Copyright © 2020 zisu. All rights reserved.
//

#import <AVFoundation/AVFoundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, PSMicrophonePermission) {
    PSMicrophonePermissionUndetermined,
    PSMicrophonePermissionDenied,
    PSMicrophonePermissionGranted,
};

@interface AVAudioSession (PSExtends)

/// 返回当前麦克风权限状态，不触发系统提示。
+ (PSMicrophonePermission)ps_microphonePermission;

/// 请求麦克风权限，结果始终异步在主队列回调一次。调用方须配置 NSMicrophoneUsageDescription。
+ (void)ps_requestMicrophonePermissionWithCompletion:(void (^)(PSMicrophonePermission permission))completion;

/// 检查当前 AVAudioSession 的 category 配置是否可以播放音频。
/// @return 当为 AVAudioSessionCategoryAmbient,AVAudioSessionCategorySoloAmbient, AVAudioSessionCategoryPlayback,
/// AVAudioSessionCategoryPlayAndRecord中的一种时为 YES, 否则为 NO。
+ (BOOL)ps_isPlayable;


/// 检查当前 AVAudioSession 的 category 配置是否可以后台播放。
/// @return 当为 AVAudioSessionCategoryPlayback,AVAudioSessionCategoryPlayAndRecord 中的一种时为 YES, 否则为 NO。
+ (BOOL)ps_canPlayInBackground;

/// 将AVAudioSession的category设为AVAudioSessionCategoryPlayback，active == YES
+ (BOOL)ps_activeBackgroundAudioSession;

/// 将AVAudioSession的category设为AVAudioSessionCategoryAmbient，active == NO
+ (BOOL)ps_deactiveBackgroundAudioSession;

+ (BOOL)ps_setCategory:(AVAudioSessionCategory)category active:(BOOL)active;

+ (BOOL)ps_setCategoryOnly:(AVAudioSessionCategory)category;

@end

NS_ASSUME_NONNULL_END
