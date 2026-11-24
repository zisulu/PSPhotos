//
//  AVPlayer+PSExtends.m
//  PSPhotos
//
//  Created by zisu on 2019/7/1.
//  Copyright © 2019 zisu. All rights reserved.
//

#import "AVPlayer+PSExtends.h"
#import <AVKit/AVKit.h>

/// Dummy class for category
@interface AVPlayer_PSExtends : NSObject @end
@implementation AVPlayer_PSExtends @end

@implementation AVPlayer (PSExtends)

- (BOOL)ps_isPlaying
{
    return self.timeControlStatus == AVPlayerTimeControlStatusPlaying;
}

+ (BOOL)ps_isPictureInPictureSupported
{
    return [AVPictureInPictureController isPictureInPictureSupported];
}

@end
