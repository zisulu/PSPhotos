//
//  AVAudioSession+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2020/5/13.
//  Copyright © 2020 zisu. All rights reserved.
//

#import "AVAudioSession+PSExtends.h"
#import "PSDefines.h"

/// Dummy class for category
@interface AVAudioSession_PSExtends : NSObject @end
@implementation AVAudioSession_PSExtends @end

@implementation AVAudioSession (PSExtends)

+ (PSMicrophonePermission)ps_microphonePermission
{
    if (@available(iOS 17.0, *)) {
        switch (AVAudioApplication.sharedInstance.recordPermission) {
            case AVAudioApplicationRecordPermissionGranted: return PSMicrophonePermissionGranted;
            case AVAudioApplicationRecordPermissionDenied: return PSMicrophonePermissionDenied;
            case AVAudioApplicationRecordPermissionUndetermined: return PSMicrophonePermissionUndetermined;
        }
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        switch (AVAudioSession.sharedInstance.recordPermission) {
            case AVAudioSessionRecordPermissionGranted: return PSMicrophonePermissionGranted;
            case AVAudioSessionRecordPermissionDenied: return PSMicrophonePermissionDenied;
            case AVAudioSessionRecordPermissionUndetermined: return PSMicrophonePermissionUndetermined;
        }
#pragma clang diagnostic pop
    }
    return PSMicrophonePermissionUndetermined;
}

+ (void)ps_requestMicrophonePermissionWithCompletion:(void (^)(PSMicrophonePermission))completion
{
    void (^handler)(BOOL) = ^(BOOL granted) {
        dispatch_async(dispatch_get_main_queue(), ^{
            completion(granted ? PSMicrophonePermissionGranted : PSMicrophonePermissionDenied);
        });
    };
    if (@available(iOS 17.0, *)) {
        [AVAudioApplication requestRecordPermissionWithCompletionHandler:handler];
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        [AVAudioSession.sharedInstance requestRecordPermission:handler];
#pragma clang diagnostic pop
    }
}

+ (BOOL)ps_isPlayable
{
    BOOL isPlayable = NO;
    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    AVAudioSessionCategory category = audioSession.category;
    if (category == AVAudioSessionCategoryAmbient
        || category == AVAudioSessionCategorySoloAmbient
        || category == AVAudioSessionCategoryPlayback
        || category == AVAudioSessionCategoryPlayAndRecord) {
        isPlayable = YES;
    }
    return isPlayable;
}

+ (BOOL)ps_canPlayInBackground
{
    BOOL canPlayInBackground = NO;
    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    AVAudioSessionCategory category = audioSession.category;
    if (category == AVAudioSessionCategoryPlayback
        || category == AVAudioSessionCategoryPlayAndRecord) {
        canPlayInBackground = YES;
    }
    return canPlayInBackground;
}

+ (BOOL)ps_activeBackgroundAudioSession
{
    return [self ps_setCategory:AVAudioSessionCategoryPlayback active:YES];
}

+ (BOOL)ps_deactiveBackgroundAudioSession
{
    return [self ps_setCategory:AVAudioSessionCategoryAmbient active:NO];
}

+ (BOOL)ps_setCategory:(AVAudioSessionCategory)category active:(BOOL)active
{
    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (![audioSession.category isEqualToString:category]) {
        if (![audioSession setCategory:category error:&error]) {
            PSLog(@"setCategory:%@ error:%@", category, error);
            return NO;
        }
    }
    if (active) {
        if (![audioSession setActive:YES error:&error]) {
            PSLog(@"setActive:YES error:%@", error);
            return NO;
        }
    } else {
        if (![audioSession setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:&error]) {
            PSLog(@"setActive:NO withOptions:AVAudioSessionSetActiveOptionNotifyOthersOnDeactivation error:%@", error);
            return NO;
        }
    }
    return YES;
}

+ (BOOL)ps_setCategoryOnly:(AVAudioSessionCategory)category
{
    AVAudioSession *audioSession = [AVAudioSession sharedInstance];
    NSError *error = nil;
    if (![audioSession.category isEqualToString:category]) {
        if (![audioSession setCategory:category error:&error]) {
            PSLog(@"setCategory:%@ error:%@", category, error);
            return NO;
        }
    }
    return YES;
}

@end
