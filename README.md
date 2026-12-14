# PSPhotos

[![Version](https://img.shields.io/cocoapods/v/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![License](https://img.shields.io/cocoapods/l/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![Platform](https://img.shields.io/cocoapods/p/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)

## Example

Run `pod install --project-directory=Example`, open `Example/PSPhotos.xcworkspace`, and run the `PSPhotos-Example` scheme on an iOS 15 or later device or simulator.

The home screen shows photo library authorization and links to two demos:

- **相册示例** browses albums and image/video assets, previews media, and checks local availability on request. Limited access can be managed from the permission screen.
- **音视频示例** generates a local image and short video, demonstrates saving to the photo library or a named album, captures frames, and runs system and custom video exports with cancellation and preview.

The media demo works without existing photos. Photo access, iCloud downloads, and saving require the corresponding permission and an available photo library. A successful save guarantees the item was saved to the system library; adding it to a named album may still fail. Demo files are stored temporarily and cleaned up when the demo closes.

## Requirements

iOS 15.0 or later and Xcode 27.

## Live Photos and Original Resources

Use `PHImageManager`'s `requestLivePhotoForAsset:targetSize:contentMode:options:resultHandler:` to request a `PHLivePhoto`. `targetSize` is in pixels; `PHImageManagerMaximumSize` is also supported. Configure network access and progress in `PHLivePhotoRequestOptions`. Photos calls the progress handler, whose `stop` pointer is valid only during that callback. Photos delivers the result and `info`: callbacks may occur synchronously before the method returns, may include degraded and final results, and have no guaranteed queue. Cancel with `PHImageManager.defaultManager`'s `cancelImageRequest:` using the returned request ID.

`ps_requestLocalAvailabilityWithCompletion:` reads the complete original photo or video without network access. For a Live Photo it checks both the original photo and paired video. The returned `PSAssetLocalAvailabilityTask` cancels all outstanding reads with `cancel`. Completion runs asynchronously once on the main queue with `YES, nil` on success or `NO, error` on failure; Photos errors are passed through and cancellation uses `NSCocoaErrorDomain` / `NSUserCancelledError`. Missing or ambiguous original resources fail. Availability reflects the time of the check and can change later.

`PSAssetResourceExportTask` exports original resource bytes, without edited versions or adjustment data:

- `exportOriginalVideoForAsset:toURL:networkAccessAllowed:progressHandler:completion:` exports the original video to a file URL.
- `exportOriginalLivePhotoForAsset:toDirectoryURL:networkAccessAllowed:progressHandler:completion:` exports the original still and paired video to a directory URL. It requires exactly one resource of each original type; missing or ambiguous resources fail the export.

The equivalent `PHAsset` convenience methods are `ps_exportOriginalVideoToURL:networkAccessAllowed:progressHandler:completion:` and `ps_exportOriginalLivePhotoToDirectoryURL:networkAccessAllowed:progressHandler:completion:`.

The destination must be a new file or directory with an existing parent; existing destinations are not overwritten. Set `networkAccessAllowed` to permit Photos to download resources from iCloud. When network access is disabled, an unavailable resource can cause an error. Progress is Photos' per-resource network progress on the main queue, not total byte progress. Completion is asynchronous on the main queue exactly once, including cancellation. Retain the returned task and call `cancel` to request cancellation; a task already committed successfully remains successful. Errors may come from `PSAssetResourceExportErrorDomain`, Photos, or the filesystem.

The pair is committed only after both resources have been read successfully; failure or cancellation does not publish a partial pair at the destination. Successful results identify each file URL, resource type, and content type identifier (UTI). The caller owns successful output and is responsible for its lifecycle. Temporary files are cleaned up on completion, failure, or cancellation when possible. Check the task's `cleanupError` after completion; on failure it is also available in the error's `PSAssetResourceExportCleanupErrorKey` user-info entry. An abnormal process exit may leave a temporary directory beside the destination. This preserves the original bytes but does not independently verify checksums or validate the Live Photo pair's metadata.

## Video Preview Images

`AVAsset` provides asynchronous single-frame and batch screenshot requests. Pass numeric `CMTime` values; batch times are wrapped in `NSValue` using `valueWithCMTime:`. The optional `configure` block runs synchronously on the calling thread and only configures the generator. Set properties such as `maximumSize`, track transform and time tolerances there when needed.

```objc
[asset ps_screenshotAtTime:CMTimeMake(1, 1) configure:nil
    completionHandler:^(UIImage *image, NSError *error) {
        // Handle the image or error on the main queue.
    }];

NSArray<NSValue *> *times = @[[NSValue valueWithCMTime:CMTimeMake(1, 1)],
                             [NSValue valueWithCMTime:CMTimeMake(2, 1)]];
[asset ps_screenshotsAtTimes:times configure:^(AVAssetImageGenerator *generator) {
    generator.appliesPreferredTrackTransform = YES;
    generator.requestedTimeToleranceBefore = kCMTimeZero;
    generator.requestedTimeToleranceAfter = kCMTimeZero;
} completionHandler:^(CMTime requestedTime, UIImage *image, NSError *error) {
    // Handle each requested time; callbacks need not arrive in request order.
}];

[asset ps_cancelScreenshot];
```

The example starts a batch after the single request, so it cancels that request if still pending. Each asset has one asynchronous screenshot slot: a new request cancels the previous one, and `ps_cancelScreenshot` cancels the current request. Single-frame completion runs asynchronously on the main queue once. For a valid batch, each requested time receives one main-queue callback with an image or an error, including cancellation with `NSCocoaErrorDomain` / `NSUserCancelledError`. Track the callbacks to determine when the batch is complete. An empty batch or invalid time reports one error with `kCMTimeInvalid`. On iOS 15, single-frame generation uses the batch-based system API; iOS 16 and later use the single-frame system API.

The synchronous `ps_coverImage` and `ps_screenshotAtTime:` return `nil` on failure and may block, so call them on a background queue. They use independent generators and are unaffected by `ps_cancelScreenshot`. The cover uses one second for a duration of at least one second, and zero otherwise; the synchronous methods apply the preferred track transform and zero time tolerance.

## AVAsset Export Sessions

`AVAsset` also provides session-based export APIs:

- `ps_exportSessionWithPreset:configure:completion:` creates and starts a system `AVAssetExportSession`.
- `ps_exportSessionWithConfiguration:completion:` creates and starts a custom `PSAVAssetExportSession`.

Both methods return `void`. `configure` runs synchronously on the calling thread and must not start or cancel the session. Each asset has separate system and custom export slots: a new export cancels the previous export in the same slot. Call `ps_cancelSystemExport` or `ps_cancelCustomExport` to cancel the corresponding current export, or `ps_cancelAllExport` to request cancellation of both from a single locked snapshot. These methods do not affect image generation and can be called repeatedly from any queue; exports installed after the snapshot are unaffected. Each underlying session is single-use; do not reuse it for another export.

The completion block has the form `(AVAssetExportSessionStatus status, NSURL *outputURL, NSError *error)` and, when supplied, is called exactly once asynchronously on the main queue. The terminal status is `AVAssetExportSessionStatusCompleted`, `AVAssetExportSessionStatusFailed`, or `AVAssetExportSessionStatusCancelled`. A successful export supplies `outputURL`; failed and cancelled exports supply `nil`. Cancellation can wait for a blocking read in the underlying export to finish before the completion block is delivered.

```objc
[asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality
    configure:^(AVAssetExportSession *session) {
        session.outputURL = outputURL;
        session.outputFileType = AVFileTypeMPEG4;
    } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
        if (status == AVAssetExportSessionStatusCompleted) {
            // Use url on the main queue.
        }
    }];

// Cancel the current exports when needed.
[asset ps_cancelSystemExport];
```

The custom form has the same completion and cancellation contract:

```objc
[asset ps_exportSessionWithConfiguration:
    ^(PSAVAssetExportSession *session) {
        session.outputURL = outputURL;
        // Configure video/audio inputs or handlers here.
    } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
        // Runs asynchronously on the main queue.
    }];
[asset ps_cancelCustomExport];
```

### 视频转码、压缩和水印配置

选择原文件且无需修改格式或编辑时，直接使用可访问的源文件，或使用上文的 Photos 原始资源导出接口。源文件 URL 的有效期由提供者决定，不能保证 Photos 返回的 URL 永久可用。容器需要改变但编码兼容时，可尝试系统 `AVAssetExportPresetPassthrough`。需要转换编码时，`AVAssetExportPresetHighestQuality` 不保证指定输出编码；上传要求 H.264 时须检查导出视频轨道的实际编码。

下面的配置用于自定义 H.264 导出。高质量配置适用于兼容转码和水印；压缩配置一次计算、一次导出，最长边不超过 960。`compression` 是连续码率系数，例如 `0.375` 使用基础视频码率预算的 37.5%，不是文件大小百分比。`1.0` 使用源帧率，其他系数的目标帧率最高 30 fps。默认合成在目标帧率与源标称帧率相同时沿用源轨时间戳。压缩配置自动读取本地文件大小，并根据是否存在音轨和默认音频设置计算预算；无法读取文件大小时按轨道信息估算。如果使用自定义音频设置，实际音频码率可能与预算不同。先加载素材的轨道与时长，配置方法可能因轨道信息无效而返回 `nil`，调用方应处理该情况，不能将 `nil` 当作可用的编码配置。

```objc
// asset 为已加载轨道与时长的 AVURLAsset；outputURL 是不存在的本地文件。
BOOL compress = NO; // 用户选择压缩时设为 YES
BOOL hasAudio = [asset tracksWithMediaType:AVMediaTypeAudio].count > 0;
NSDictionary *videoSettings = compress
    ? [asset ps_defaultVideoCompressSettings:1.0] // 可传业务配置的压缩系数
    : [asset ps_defaultVideoSettings];
if (!videoSettings) {
    // 报告素材的轨道信息不可用。
    return;
}

[asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeMPEG4;
    session.shouldOptimizeForNetworkUse = YES;
    session.videoSettings = videoSettings;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    if (hasAudio) session.audioSettings = [asset ps_defaultAudioSettings];
    // 有水印时设置 session.videoComposition；尺寸须与 videoSettings 一致。
} completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
    if (status == AVAssetExportSessionStatusCompleted) {
        // 使用 url；文件大小判断属于调用方业务，不影响导出成功状态。
    } else if (status == AVAssetExportSessionStatusFailed) {
        // 根据业务决定是否尝试系统导出或 LowQuality 兜底。
    }
}];
```

压缩使用 H.264 High + CABAC。基础视频码率取文件及轨道估算值与 `输出像素数 × 目标帧率 × 0.35` 中的较大值，再乘有限正数 `compression`，最低为 100 kbps。质量下限优先于文件预算，输出可能大于源文件；导出成功时正常返回，不自动重试或删除。原视频展示大小应继续取源文件大小，兼容转码后变大的处理交由业务层决定。不要使用压缩配置进行原视频兼容转码或高质量水印。

`ps_defaultVideoSettings` 现在返回高质量 H.264 配置，返回值可为 `nil`，使用前须检查；它与旧版默认配置的尺寸、码率和画质策略不同。公开的 `ps_videoCompressSettings:averageBitRate:normalFrameRate:` 已移除：常规压缩可改用 `ps_defaultVideoCompressSettings:`，需要指定尺寸、码率或帧率时，自行构造符合 AVFoundation 要求的 `session.videoSettings` 字典，例如设置 `AVVideoCodecKey`、`AVVideoWidthKey`、`AVVideoHeightKey` 和 `AVVideoCompressionPropertiesKey`，并按需配置码率与帧率；尺寸、编码参数及 composition 画布必须相互兼容。

有音轨且需要默认 AAC 转码时，显式设置 `session.audioSettings = [asset ps_defaultAudioSettings]`；默认配置为 AAC、双声道、44.1 kHz、128 kbps。需要其他音频格式或参数时自行提供字典，`nil` 不等同于默认 AAC 配置。`ps_defaultVideoInputSettings` 指定 32 位 BGRA 像素格式，像素处理回调应按实际格式和行字节数访问缓冲区；自定义输入格式时，处理代码和输出缓冲区必须与之匹配。BGRA 可能增加内存和转换开销，也不保证保留 HDR。

水印需要重新编码，不可能保证逐像素无损；高质量配置不主动缩小视频或限制标称帧率，但画质、色彩和文件大小仍取决于素材与编码器。创建 `AVVideoCompositionCoreAnimationTool` 时，使用 composition 的 `renderSize` 作为视频画布，以视频像素坐标确定水印位置和尺寸；`UIImage.size` 是点，需结合 `image.scale` 或 `CGImage` 像素尺寸确定目标大小。调用方提供的 composition 必须自行处理源视频旋转、帧时长和画布尺寸。HDR、广色域和可变帧率视频应单独验证，自定义 H.264/BGRA 路径不保证保留 HDR 或逐帧时间戳。

例如，对已加载、含视频轨道的 `asset` 和具有 `CGImage` 的 `watermark`，可先创建以下 composition，再将其传给上面的 `session.videoComposition`：

```objc
AVMutableVideoComposition *composition =
    [AVMutableVideoComposition videoCompositionWithPropertiesOfAsset:asset];
CGSize size = composition.renderSize;
CGFloat width = CGImageGetWidth(watermark.CGImage);
CGFloat height = CGImageGetHeight(watermark.CGImage);
if (size.width <= 0 || size.height <= 0 || width <= 0 || height <= 0) {
    // 报告无效视频尺寸或水印图片。
    return;
}
CGFloat scale = MIN(1.0, size.width / 4.0 / width);
width *= scale;
height *= scale;
CALayer *parent = [CALayer layer];
CALayer *video = [CALayer layer];
CALayer *overlay = [CALayer layer];
parent.frame = CGRectMake(0, 0, size.width, size.height);
video.frame = parent.bounds;
overlay.contents = (__bridge id)watermark.CGImage;
overlay.frame = CGRectMake(MAX(0, size.width - width - 20), 8, width, height);
[parent addSublayer:video];
[parent addSublayer:overlay];
composition.animationTool = [AVVideoCompositionCoreAnimationTool
    videoCompositionCoreAnimationToolWithPostProcessingAsVideoLayer:video
                                                           inLayer:parent];
// 在 configure 块中设置 session.videoComposition = composition。
```

The former `AVAsset` convenience export methods and `aSession` and `pSession` properties have been removed. Use `ps_cancelAllExport` to request cancellation of both asset exports, or the individual cancellation methods for one type. The completion reports cancellation and always runs asynchronously on the main queue. `PSExportResult` has been replaced by `AVAssetExportSessionStatus`. Direct `PSAVAssetExportSession` APIs retain their own cancellation contracts.

## Migration

从 `0.4.0` 升级到 `0.5.0`，请参阅 [迁移指南](MIGRATION.md)。

### Async Callback Renames

The following public API changes are breaking: old selectors, property, and typedef have been removed without aliases. Callers must update and rebuild, including delegate implementations and selector checks. Class methods are marked with `+`.

| Old selector, property, or type | New selector, property, or type |
| --- | --- |
| `+requestAuthorization:` | `+requestAuthorizationWithCompletion:` |
| `+saveImage:toAlbum:onCompletion:` | `+saveImage:toAlbum:completion:` |
| `+saveImageData:isGIF:toAlbum:onCompletion:` | `+saveImageData:toAlbum:completion:` |
| `+saveImageWithURL:toAlbum:onCompletion:` | `+saveImageWithURL:toAlbum:completion:` |
| `+saveVideoWithURL:onCompletion:` | `+saveVideoWithURL:completion:` |
| `+saveVideoWithURL:toAlbum:onCompletion:` | `+saveVideoWithURL:toAlbum:completion:` |
| `+saveVideoWithURL:shouldMoveFile:toAlbum:onCompletion:` | `+saveVideoWithURL:shouldMoveFile:toAlbum:completion:` |
| `ps_requestLocalAvailability:` | `ps_requestLocalAvailabilityWithCompletion:` |
| `ps_requestImageWithOptions:targetSize:contentMode:onCompletion:` or `ps_requestImageWithOptions:targetSize:contentMode:resultHandler:` | `PHImageManager requestImageForAsset:targetSize:contentMode:options:resultHandler:` |
| `ps_requestImageDataWithOptions:onCompletion:` | `ps_requestImageDataWithOptions:resultHandler:` |
| `ps_requestPlayerItem:onCompletion:` or `ps_requestPlayerItemWithProgressHandler:resultHandler:` | `PHImageManager requestPlayerItemForVideo:options:resultHandler:` |
| `ps_requestLivePhotoWithOptions:targetSize:contentMode:resultHandler:` | `PHImageManager requestLivePhotoForAsset:targetSize:contentMode:options:resultHandler:` |
| `ps_requestVideoAsset:onCompletion:` or `ps_requestVideoAssetWithProgressHandler:resultHandler:` | `PHImageManager requestAVAssetForVideo:options:resultHandler:` |
| `ps_requestImageWithSize:progressHandler:onCompletion:` | `ps_requestImageWithSize:progressHandler:resultHandler:` |
| `ps_requestImageData:onCompletion:` | `ps_requestImageDataWithProgressHandler:resultHandler:` |
| `ps_export:progressHandler:onCompletion:` (image) | `ps_exportImageDataToURL:progressHandler:completion:` |
| `ps_export:onPrepare:onSuccess:onFailure:` or `ps_exportWithPreset:configure:success:failure:` (system video export) | `ps_exportSessionWithPreset:configure:completion:` |
| `ps_export:onSuccess:onFailure:` or `ps_exportWithConfiguration:success:failure:` (custom video export) | `ps_exportSessionWithConfiguration:completion:` |
| `aSession`, `pSession` | `ps_cancelSystemExport`, `ps_cancelCustomExport`, or `ps_cancelAllExport` on the asset |
| `ps_cancelExport` | `ps_cancelAllExport` |
| `PSExportResult` | `AVAssetExportSessionStatus` |
| `+ps_exportAsset:presetName:onPrepare:onSuccess:onFailure:` | `+ps_exportAsset:presetName:configure:success:failure:` |
| `+ps_exportAsset:onPrepare:onSuccess:onFailure:` | `+ps_exportAsset:configure:success:failure:` |
| `PSAVAssetExportSession.processBlock` | `PSAVAssetExportSession.progressHandler` |
| `PSAVExportSessionProcessBlock` | `PSAVExportSessionProgressHandler` |
| `exportSession:didOutputPixelBuffer:presentationTime:` | `exportSession:processPixelBuffer:elapsedTime:` |

Except for the AVAsset video export and screenshot changes described above, the renames preserve callback counts, timing, queues, cancellation and error behavior from the preceding implementation. Earlier releases may have different queue behavior. In particular:

For the removed `ps_requestVideoAssetWithProgressHandler:resultHandler:` convenience method, call `PHImageManager requestAVAssetForVideo:options:resultHandler:` directly. Configure `PHVideoRequestOptions` with `networkAccessAllowed = YES` and `deliveryMode = PHVideoRequestOptionsDeliveryModeHighQualityFormat`; assign the progress handler to `progressHandler` when needed.

For the removed image and Live Photo forwarding methods, create the corresponding options object and apply the same settings previously supplied in the options handler before calling `PHImageManager`. For the removed player-item method, configure `PHVideoRequestOptions` with network access enabled, high-quality delivery, and the original progress handler. Pass the asset, dimensions, content mode, and result handler to the corresponding system request; retain the returned request ID for `cancelImageRequest:`. `ps_requestImageDataWithOptions:resultHandler:` and `ps_requestImageWithSize:progressHandler:resultHandler:` remain available.

- Photos image requests may deliver multiple results. Authorization can call back synchronously when the status is already determined; a system authorization request returns on the main queue. Resource request progress callbacks run on the Photos callback queue, and their `stop` pointer is valid only during the callback. Image data export progress is dispatched to the main queue.
- For the AVAsset export methods, configuration runs inline and completion reports success, failure, or cancellation asynchronously on the main queue. The underlying custom session's completion runs once on its serial export queue, including cancellation; its progress and pixel-buffer callbacks use that queue too.
- Image data export can omit its completion on cancellation. Existing request IDs and cancellation mechanisms retain their behavior.
- The delegate's `elapsedTime` names the existing time relative to the start of the export range; its calculation is unchanged. `pixelBufferHandler` continues to take precedence over the delegate when both are set.

`ps_requestImageDataForAsset:options:resultHandler:`, `exportAsynchronouslyWithCompletionHandler:`, `pixelBufferHandler` and its typedef retain their existing names.

### Earlier Changes

- `ps_coverImage` and `ps_screenshotAtTime:` remain available synchronously. For asynchronous screenshots, use `ps_screenshotAtTime:configure:completionHandler:` or `ps_screenshotsAtTimes:configure:completionHandler:` and cancel with `ps_cancelScreenshot`.
- `ps_requestImageWithSize:progressHandler:resultHandler:` takes pixel dimensions directly. Convert view dimensions using the view's display scale before calling it, or pass `PHImageManagerMaximumSize`.
- Replace the instance method `ps_isIniCloud` with `ps_requestLocalAvailabilityWithCompletion:`. This asynchronous, cancellable probe reads all required original resources without network access and returns a BOOL and an error. The `+ps_isIniCloud:` result-dictionary helper remains available.
- The public `PHAsset` helpers `ps_fileName`, `ps_UTIString`, `ps_isPNG`, and `ps_isJPEG` remain available. They synchronously read Photos resource metadata as needed, which may affect the main thread; this metadata access does not guarantee a log. `ps_fileName` uses `filename` on iOS 27 and later and `originalFilename` on iOS 15 through 26, with an availability check. `ps_UTIString` reads the resource's content type identifier, and the PNG/JPEG helpers use that identifier with a filename-extension fallback. `ps_resourceWithType:` is public and returns exactly the first resource matching the requested type, or `nil` when none matches. The `ps_isGIF` and `ps_isVideo` APIs remain available.
- Resource request progress callbacks run on the Photos callback queue. The `stop` pointer is valid only during that callback; dispatch UI updates to the main queue.
- `ps_checkAssetPlayable:` has been removed.

## Installation

PSPhotos is available through [CocoaPods](https://cocoapods.org). To install
it, simply add the following line to your Podfile:

```ruby
pod 'PSPhotos'
```

## Author

zisu, zisulwl@163.com

## License

PSPhotos is available under the MIT license. See the LICENSE file for more info.
