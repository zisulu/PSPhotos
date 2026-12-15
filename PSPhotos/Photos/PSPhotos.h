//
//  PSPhotos.h
//  PSPhotos
//
//  Created by zisu on 2020/2/9.
//  Copyright © 2020 zisu. All rights reserved.
//

#ifndef PSPhotos_h
#define PSPhotos_h

#import <Foundation/Foundation.h>

#if __has_include(<PSPhotos/PSPhotos.h>)

#import <PSPhotos/PSDefines.h>
#import <PSPhotos/PSPhotosDefines.h>
#import <PSPhotos/PhotosService.h>
#import <PSPhotos/PSAssetResourceExportTask.h>
#import <PSPhotos/PHAsset+PSExtends.h>
#import <PSPhotos/PHImageManager+PSExtends.h>
#import <PSPhotos/PHAssetCollection+PSExtends.h>

#else

#if __has_include("../PSDefines.h")
#import "../PSDefines.h"
#else
#import "PSDefines.h"
#endif
#import "PSPhotosDefines.h"
#import "PhotosService.h"
#import "PSAssetResourceExportTask.h"
#import "PHAsset+PSExtends.h"
#import "PHImageManager+PSExtends.h"
#import "PHAssetCollection+PSExtends.h"

#endif

#endif /* PSPhotos_h */
