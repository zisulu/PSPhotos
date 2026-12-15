# PSPhotos

[![Version](https://img.shields.io/cocoapods/v/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![License](https://img.shields.io/cocoapods/l/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![Platform](https://img.shields.io/cocoapods/p/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)

PSPhotos 是一个 Objective-C 库，封装系统相册读写、原始资源导出、视频截图和音视频转码。已有项目请先看 [0.4.0 → 0.5.0 迁移指南](MIGRATION.md)。

## 安装

当前源码要求 iOS 15.0 及以上、ARC，兼容 Xcode 26 和 27 SDK。通过 CocoaPods 选择一种接入方式：

```ruby
platform :ios, '15.0'
pod 'PSPhotos'           # 默认 Photos，包含 AVMedia 依赖
# pod 'PSPhotos/AVMedia' # 只需要截图、播放或转码时，改用这一行
```

安装后打开应用的 `.xcworkspace`。`Photos` 依赖 `AVMedia`，两个模块的入口头文件分开导入：

```objc
#import <PSPhotos/PSPhotos.h>  // 仅接入 AVMedia 时省略
#import <PSPhotos/PSAVMedia.h>
```

要验证尚未发布的源码，可参考 [Example/Podfile](Example/Podfile) 使用本地 `:path`。仓库根目录运行：

```sh
pod install --project-directory=Example
open Example/PSPhotos.xcworkspace
```

选择 `PSPhotos-Example`。相册示例演示授权、受限访问、相册浏览及本地可用性检查；音视频示例可生成测试素材，演示保存、截图、导出和取消，无需预先准备相册内容。

### Swift Package Manager

在 Xcode 的 Add Package Dependencies 中添加 `https://github.com/zisulu/PSPhotos.git`，选择 `PSPhotos` 产品可使用相册功能及其音视频依赖；只需要音视频功能时选择 `PSAVMedia`。通过版本号接入需要对应版本标签已发布；开发期间可选择包含更改的分支或本地包。

Objective-C 中分别使用 `@import PSPhotos;` 和 `@import PSAVMedia;`；Swift 中使用 `import PSPhotos` 和 `import PSAVMedia`。仅使用音视频功能时只需导入 `PSAVMedia`。相册用途说明仍需由宿主应用提供。

## 相册授权与保存

使用 [PhotosService](PSPhotos/Photos/PhotosService.h) 的读写授权接口前，在应用的 `Info.plist` 中填写 `NSPhotoLibraryUsageDescription`。授权状态已确定时可能在调用线程同步回调；需要系统弹窗时，结果回到主队列。不要假设回调一定异步。

```objc
[PhotosService requestAuthorizationWithCompletion:^(PHAuthorizationStatus status) {
    if (status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited) {
        // 受限授权只能浏览用户允许访问的资源。
    }
}];
```

`ps_isAlbumAuthorized` 仅表示完整授权；判断受限访问用 `ps_isAlbumLimited`。两种状态均可保存。`toAlbum:nil` 只保存至系统图库；指定相册创建或加入失败时，已保存至系统图库仍算成功。

| 输入 | PhotosService 类方法 | 注意事项 |
| --- | --- | --- |
| `UIImage` | `saveImage:toAlbum:completion:` | 保存解码后的图像 |
| 图片数据 | `saveImageData:toAlbum:completion:` | GIF 等需要保留原始数据时直接传 `NSData` |
| 本地图片 | `saveImageWithURL:toAlbum:completion:` | 传入可读文件 URL |
| 本地视频 | `saveVideoWithURL:completion:` 或 `saveVideoWithURL:toAlbum:completion:` | 默认复制文件 |
| 可移交的视频文件 | `saveVideoWithURL:shouldMoveFile:toAlbum:completion:` | 仅在后续不再依赖源路径时传 `YES` |

保存回调的 `NSError` 为 `nil` 表示成功。参数或权限检查可能提前返回；更新界面前确认在主线程。

## 图片请求与原始资源

### 缩略图和图片数据

[PHAsset 分类](PSPhotos/Photos/PHAsset+PSExtends.h) 的 `ps_requestImageWithSize:progressHandler:resultHandler:` 使用 `AspectFill`，允许访问网络。尺寸单位是**像素**，例如 60 点的视图在 3 倍屏上请求 180 像素；`PHImageManagerMaximumSize` 直接传入，不再乘比例。

```objc
CGFloat scale = imageView.traitCollection.displayScale;
CGSize points = imageView.bounds.size;
CGSize pixels = CGSizeMake(points.width * scale, points.height * scale);
PHImageRequestID requestID = [photo ps_requestImageWithSize:pixels progressHandler:nil
    resultHandler:^(UIImage *image, NSDictionary *info) {
        if (!image || [PHAsset ps_isCancelled:info]) return;
        dispatch_async(dispatch_get_main_queue(), ^{
            imageView.image = image;
        });
    }];
```

Photos 可能在方法返回前或分阶段交付结果。可通过 `[PHAsset ps_isDegraded:info]` 判断预览图。列表复用时核对资源标识，并用 `[[PHImageManager defaultManager] cancelImageRequest:requestID]` 取消旧请求。进度回调的 `stop` 指针只在该次回调内有效。

- `ps_requestImageDataWithProgressHandler:resultHandler:` 允许联网，对 GIF 请求原始版本；需要自行选择版本或禁用网络时用 `ps_requestImageDataWithOptions:resultHandler:`。
- `ps_exportImageDataToURL:progressHandler:completion:` 将图片数据写入本地，URL 为 `nil` 时自动生成路径。进度在主队列；取消或只收到低清结果时可能不调用完成回调。
- `ps_fileName`、`ps_UTIString`、`ps_isPNG`、`ps_isJPEG` 等元数据查询可能同步读取资源信息。`ps_resourceWithType:` 返回首个匹配资源，找不到时返回 `nil`。
- 请求可播放的 Live Photo、视频或播放器对象，直接使用 `PHImageManager` 和对应的请求选项，见[请求接口对照](MIGRATION.md#相册与资源)。

### 本地可用性与原件导出

| 目标 | PHAsset 方法 | 返回任务 |
| --- | --- | --- |
| 不联网检查完整原件 | `ps_requestLocalAvailabilityWithCompletion:` | `PSAssetLocalAvailabilityTask` |
| 导出原始视频文件 | `ps_exportOriginalVideoToURL:networkAccessAllowed:progressHandler:completion:` | `PSAssetResourceExportTask` |
| 导出 Live Photo 原图与配对视频 | `ps_exportOriginalLivePhotoToDirectoryURL:networkAccessAllowed:progressHandler:completion:` | `PSAssetResourceExportTask` |

本地检查会读取完整资源，Live Photo 需要两份资源都可用。成功返回 `YES, nil`，失败返回 `NO, error`，取消错误为 `NSCocoaErrorDomain / NSUserCancelledError`。结果只反映检查时刻，不能保证之后仍在本地。

[原件导出](PSPhotos/Photos/PSAssetResourceExportTask.h) 保留原始字节，不包含编辑版本或调整数据，也不转换编码。视频目标是新文件，Live Photo 目标是新目录，父目录必须存在。原件缺失或匹配不唯一时失败。允许联网后可从 iCloud 下载；主队列进度是每份资源的网络进度，不是总字节进度。

两类任务均可调用 `cancel`，完成回调在主队列异步执行一次。Live Photo 两份资源读取成功后才一起交付，不单独校验配对元数据。每个结果包含 `fileURL`、`resourceType` 和 `contentTypeIdentifier`。成功后的文件由调用方管理，稍后取消不会撤销已提交的结果。临时目录清理失败可查看 `cleanupError`，失败回调的错误信息中也可查 `PSAssetResourceExportCleanupErrorKey`。进程异常退出可能留下临时目录。

## 视频截图

[AVAsset 截图接口](PSPhotos/AVMedia/AVAsset+PSExport.h) 支持同步和异步调用。同步 `ps_coverImage` 在时长至少一秒时取第 1 秒，否则取第 0 秒；`ps_screenshotAtTime:` 取指定时间。两者应用轨道方向、使用零时间容差，失败返回 `nil`。同步调用可能阻塞，请放在后台队列。

异步单帧示例：

```objc
[asset ps_screenshotAtTime:kCMTimeZero configure:nil
    completionHandler:^(UIImage *image, NSError *error) {
        // 主队列回调一次；失败或取消时 image 为 nil。
    }];
```

需要多张缩略图时改用一次批量请求，不要循环调用单帧接口：

```objc
NSArray<NSValue *> *times = @[[NSValue valueWithCMTime:kCMTimeZero],
                             [NSValue valueWithCMTime:CMTimeMake(1, 1)]];
[asset ps_screenshotsAtTimes:times configure:^(AVAssetImageGenerator *generator) {
    generator.appliesPreferredTrackTransform = YES;
    generator.maximumSize = CGSizeMake(320, 320);
} completionHandler:^(CMTime requestedTime, UIImage *image, NSError *error) {
    // 根据 requestedTime 匹配位置，不能用回调顺序作为帧序号。
}];
```

`configure` 在调用线程同步执行。有效批次的每个时间在主队列回调一次，失败和取消也计入完成数量；空数组或无效时间返回一次 `kCMTimeInvalid` 和错误。同一 `AVAsset` 的异步单帧与批量请求互相替换。新请求或 `ps_cancelScreenshot` 会让未完成帧收到 `NSUserCancelledError`，不影响同步截图或视频导出。

## 视频导出

先选处理方式，再设置输出文件。`AVAsset` 的系统和自定义导出都需要独立、尚不存在的本地输出 URL；重试时也应使用新路径并重新设置裁剪区间。

| 需求 | 选择 | 结果 |
| --- | --- | --- |
| 保留 Photos 原件字节 | `PHAsset` 原件导出 | 不转码，不应用相册编辑 |
| 只换容器，现有码流兼容 | `AVAssetExportPresetPassthrough` | 尽量直通，不会把 HEVC 自动转换为 H.264 |
| 由系统完成高质量转码 | `AVAssetExportPresetHighestQuality` | 系统决定输出尺寸、帧率和码率 |
| 按源显示尺寸转 H.264、加水印 | `ps_defaultVideoSettings` | 按标称帧率配置，不主动缩小 |
| 控制尺寸和目标视频码率 | `ps_defaultVideoCompressSettings:` | H.264 High + CABAC，最长边不超过 960 |

### 系统导出

```objc
[asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality
    configure:^(AVAssetExportSession *session) {
        session.outputURL = outputURL;
        session.outputFileType = AVFileTypeMPEG4;
        session.shouldOptimizeForNetworkUse = YES;
    } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
        if (status == AVAssetExportSessionStatusCompleted) {
            // 如上传协议要求 H.264，可用输出 AVURLAsset 的 ps_isVideoCodecH264 核实。
        } else if (status == AVAssetExportSessionStatusFailed) {
            // 处理 error。取消不进入此分支。
        }
    }];
```

### 视频转码、压缩和水印配置

先加载素材的轨道和时长。无视频轨道、显示尺寸或标称帧率无效时，两个视频配置方法都可能返回 `nil`。示例中的 `0.8` 是调用方选择的系数，不是库默认值。

```objc
NSDictionary *settings = [asset ps_defaultVideoCompressSettings:0.8];
if (!settings) {
    // 提示配置不可用，不启动本次导出。
    return;
}

[asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeMPEG4;
    session.shouldOptimizeForNetworkUse = YES;
    session.videoSettings = settings;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    if (asset.ps_audioAssetTrack) session.audioSettings = [asset ps_defaultAudioSettings];
} completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
    if (status == AVAssetExportSessionStatusCompleted) {
        // 检查成片和业务大小限制，再决定是否上传。
    } else if (status == AVAssetExportSessionStatusFailed) {
        // 处理 error，库不会自动改用低质量预设。
    }
}];
```

**原尺寸转码**：把上例的配置改为 `[asset ps_defaultVideoSettings]`。目标视频码率取有效源码率与 `源显示像素数 × 标称帧率 × 0.12` 的较大值。重新编码有损，文件可能变大。

**压缩**：`compression` 必须是有限正数；`0` 返回 `nil`。`1.0` 表示使用完整基础预算和源标称帧率，仍会缩放，不是原文件直传。其他系数的目标帧率最高为 30 fps。`0.375` 等小数按实际值计算，不是输出文件占原片的比例。

1. 按显示尺寸等比缩小，最长边不超过 960，不放大，宽高向下取偶数。目标帧率等于源标称帧率时，默认合成使用源视频轨道提供帧时序；变帧率素材的实际平均帧率可能不同。
2. 参考码率为 `源视频码率 × 目标面积 / 源面积 × 目标帧率 / 源帧率`。本地文件大小与时长可用时，再与 `文件字节数 × 8 / 时长秒数 × 0.9 − 音频预留` 取较小值。有音轨时按默认 128000 bps 预留，无音轨不预留。
3. 基础码率取参考值和 `目标像素数 × 目标帧率 × 0.35` 的较大值。源码率无效时使用后者。乘 `compression` 后限制在 `100000` 至 `INT32_MAX` bps，向上取整。质量下限优先于文件预算，实际大小不保证小于原片。

**音频与颜色**：`ps_defaultAudioSettings` 显式配置 AAC、双声道、44.1 kHz、128 kbps；自定义音频参数不会自动改变压缩预算。多音轨且未设置 `audioMix` 时，仅排除有已启用替代轨道且替代轨道也在输入中的未启用音轨。`ps_defaultVideoInputSettings` 是读取端的 32 位 BGRA 中间格式，不是输出编码；处理像素时使用实际行字节数，单独验证 HDR、广色域和内存占用。

**水印**：使用原尺寸配置，在 `configure` 中设置 `session.videoComposition`。自定义合成需自行处理方向、帧时长和画布，使 `renderSize` 与输出设置一致。以下示例假设 `watermark` 是具有 `CGImage` 的 `UIImage`，以像素为单位放置水印：

```objc
AVMutableVideoComposition *composition =
    [AVMutableVideoComposition videoCompositionWithPropertiesOfAsset:asset];
CGSize size = composition.renderSize;
CGImageRef image = watermark.CGImage;
if (!image || size.width <= 0 || size.height <= 0) return;
CGFloat width = MIN(CGImageGetWidth(image), size.width / 4.0);
CGFloat height = width * CGImageGetHeight(image) / CGImageGetWidth(image);
CALayer *parent = [CALayer layer];
CALayer *video = [CALayer layer];
CALayer *overlay = [CALayer layer];
parent.frame = (CGRect){CGPointZero, size};
video.frame = parent.bounds;
overlay.contents = (__bridge id)image;
overlay.frame = CGRectMake(MAX(0, size.width - width - 20), 8, width, height);
[parent addSublayer:video];
[parent addSublayer:overlay];
composition.animationTool = [AVVideoCompositionCoreAnimationTool
    videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayer:video inLayer:parent];
// 在自定义导出的 configure 块中设置 session.videoComposition = composition。
```

### 回调与取消

`AVAsset` 两个导出入口创建并启动会话。`configure` 同步执行，只设置参数，不自行启动或取消。`completion` 在主队列异步执行一次：成功提供 URL，失败提供错误，取消时两者均为 `nil`。以 `status` 判断终态，不要以进度判断成功。

同一 `AVAsset` 分别管理系统导出和自定义导出。同类新请求取消旧请求，两类互不替换。`ps_cancelSystemExport`、`ps_cancelCustomExport` 分别取消对应任务；`ps_cancelAllExport` 只取消调用时取得的两类任务，不影响之后启动的任务或截图。可以从任意队列重复请求取消，底层读取阻塞时可能延迟完成。

直接使用 [PSAVAssetExportSession](PSPhotos/AVMedia/PSAVAssetExportSession.h) 时，每个实例只启动一次，完成、进度及像素处理回调在串行导出队列执行。`pixelBufferHandler` 优先于 delegate，`elapsedTime` 从导出区间起点计算。不同层级的取消通知见[迁移指南](MIGRATION.md#导出与取消)。

## 作者与许可

zisu，zisulwl@163.com。采用 [MIT 许可证](LICENSE)。
