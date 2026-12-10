# PSPhotos

[![Version](https://img.shields.io/cocoapods/v/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![License](https://img.shields.io/cocoapods/l/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![Platform](https://img.shields.io/cocoapods/p/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)

## Example

Run `pod install --project-directory=Example`, open `Example/PSPhotos.xcworkspace`, and run the `PSPhotos-Example` scheme on an iOS 15 or later device or simulator.

The home screen shows photo library authorization and links to two demos:

- **相册示例** browses albums and image/video assets, previews media, and checks local availability on request. Limited access can be managed from the permission screen.
- **音视频示例** generates a local image and short video, demonstrates saving to the photo library or a named album, captures frames, runs system and custom video exports with cancellation and preview, and offers **请求麦克风权限**.

The media demo works without existing photos. Photo access, iCloud downloads, and saving require the corresponding permission and an available photo library. A successful save guarantees the item was saved to the system library; adding it to a named album may still fail. Demo files are stored temporarily and cleaned up when the demo closes.

## Requirements

iOS 15.0 or later and Xcode 27.

## Live Photos and Original Resources

Use `PHImageManager`'s `requestLivePhotoForAsset:targetSize:contentMode:options:resultHandler:` to request a `PHLivePhoto`. `targetSize` is in pixels; `PHImageManagerMaximumSize` is also supported. Configure network access and progress in `PHLivePhotoRequestOptions`. Photos calls the progress handler, whose `stop` pointer is valid only during that callback. Photos delivers the result and `info`: callbacks may occur synchronously before the method returns, may include degraded and final results, and have no guaranteed queue. Cancel with `PHImageManager.defaultManager`'s `cancelImageRequest:` using the returned request ID.

`ps_requestLocalAvailabilityWithCompletion:` checks whether the selected primary resource can be read completely without network access. It prefers the current full-size version and falls back to the original, so availability does not guarantee that the original can be exported offline. For a Live Photo it checks only the still image, not the paired video.

`PSAssetResourceExportTask` exports original resource bytes, without edited versions or adjustment data:

- `exportOriginalVideoForAsset:toURL:networkAccessAllowed:progressHandler:completion:` exports the original video to a file URL.
- `exportOriginalLivePhotoForAsset:toDirectoryURL:networkAccessAllowed:progressHandler:completion:` exports the original still and paired video to a directory URL. It requires exactly one resource of each original type; missing or ambiguous resources fail the export.

The equivalent `PHAsset` convenience methods are `ps_exportOriginalVideoToURL:networkAccessAllowed:progressHandler:completion:` and `ps_exportOriginalLivePhotoToDirectoryURL:networkAccessAllowed:progressHandler:completion:`.

The destination must be a new file or directory with an existing parent; existing destinations are not overwritten. Set `networkAccessAllowed` to permit Photos to download resources from iCloud. When network access is disabled, an unavailable resource can cause an error. Progress is Photos' per-resource network progress on the main queue, not total byte progress. Completion is asynchronous on the main queue exactly once, including cancellation. Retain the returned task and call `cancel` to request cancellation; a task already committed successfully remains successful. Errors may come from `PSAssetResourceExportErrorDomain`, Photos, or the filesystem.

The pair is committed only after both resources have been read successfully; failure or cancellation does not publish a partial pair at the destination. Successful results identify each file URL, resource type, and content type identifier (UTI). The caller owns successful output and is responsible for its lifecycle. Temporary files are cleaned up on completion, failure, or cancellation when possible. Check the task's `cleanupError` after completion; on failure it is also available in the error's `PSAssetResourceExportCleanupErrorKey` user-info entry. An abnormal process exit may leave a temporary directory beside the destination. This preserves the original bytes but does not independently verify checksums or validate the Live Photo pair's metadata.

## Microphone Permission

`[AVAudioSession ps_microphonePermission]` reads the current `PSMicrophonePermission` without prompting. `[AVAudioSession ps_requestMicrophonePermissionWithCompletion:]` requests permission and calls its completion asynchronously on the main queue once. The implementation uses `AVAudioApplication` on iOS 17 and later and `AVAudioSession` on iOS 15 and 16. The host app must provide `NSMicrophoneUsageDescription` in its Info.plist before requesting access. In the example app, open **音视频示例** and select **请求麦克风权限**.

## Video Preview Images

`AVAsset` provides size-limited preview image requests:

- `ps_coverImageWithMaximumSize:completion:` generates a cover at one second for assets at least one second long, or at zero otherwise.
- `ps_screenshotAtTime:maximumSize:completion:` generates a frame at the requested time.
- `ps_thumbnailsInTimeRange:count:maximumSize:completion:` generates an ordered array of evenly spaced preview frames.

`maximumSize` is in pixels. Use `CGSizeZero` for no size limit; otherwise both dimensions must be finite and positive. These requests apply the preferred track transform and use zero time tolerance. Invalid parameters are reported asynchronously as errors.

For thumbnails, the sampling range is `[start, start + duration)`: sample `i` is at `start + i * duration / count`, for `i` from zero through `count - 1`. The first sample is at `start`, and the end is excluded. The range must fit within the asset duration, have a nonnegative start and positive duration, and use numeric times with epoch zero. `count` must be between 1 and 1000, and every sample time must be exactly representable. If any frame fails, the entire request fails without returning a partial array.

All screenshot methods, including the convenience cover and screenshot methods, return a `PSImageGenerationRequest *`. Retain the request and call `[request cancel]` from any queue; cancellation also covers preparation, and repeated calls have no additional effect. Each convenience request completes asynchronously on the main queue exactly once, with either its image or images, or an error. If cancellation takes effect before the result, completion receives an `NSCocoaErrorDomain` / `NSUserCancelledError` error; cancellation after completion has no effect. Requests are independent and do not cancel other screenshot requests.

These preview capabilities were inspired by SJ's design and implemented independently.

### Batch Image Generation

There are two public batch entry points. `AVAsset`'s `ps_generateImagesWithTimes:configure:success:failure:` creates, configures and starts an independent `AVAssetImageGenerator` for each batch, and returns a `PSImageGenerationRequest *`. `configure` runs synchronously on the calling thread and must only configure the generator; do not start or cancel generation inside it. Retain the returned request and call `cancel` to cancel that batch. The former `ps_imageGenerator` property and `ps_cancelImageGeneration` method are no longer available.

```objc
PSImageGenerationRequest *request = [asset ps_generateImagesWithTimes:times
    configure:^(AVAssetImageGenerator *generator) {
        generator.appliesPreferredTrackTransform = YES;
    } success:^(AVAssetImageGenerator *generator, UIImage *image) {
        // Handle an individual frame.
    } failure:^(AVAssetImageGenerator *generator, NSError *error) {
        // Handle an individual frame failure.
    }];

// Keep the request and cancel it when this batch should be cancelled.
[request cancel];
```

Per-frame callbacks are delivered asynchronously on the main queue. Cancelled frames do not call `success` or `failure`; frames already generated may still be delivered after cancellation. An empty batch reports one failure. These callbacks do not signal completion of the whole batch.

The `AVAssetImageGenerator` category also provides `+ps_generateImagesWithAsset:requestedTimes:configure:success:failure:`. It returns no request: `configure` runs asynchronously on the main queue and receives the generator. Configure it there and retain it if needed to cancel remaining frames with `cancelAllCGImageGeneration`. Calling that method inside `configure` cancels the entire batch before it starts, with no success or failure callbacks, even for an empty time array. Otherwise, per-frame callbacks run asynchronously on the main queue; cancelled frames do not call back, and already generated frames may still be delivered. An empty array reports one failure. These callbacks do not signal completion of the whole batch.

## Independent AVAsset Export Sessions

`AVAsset` also provides independent session-based export APIs:

- `ps_exportSessionWithPreset:configure:completion:` creates and starts a system `AVAssetExportSession`.
- `ps_exportSessionWithConfiguration:completion:` creates and starts a custom `PSAVAssetExportSession`.

Both methods return the session for this export, or `nil` if the session cannot be created. `configure` runs synchronously on the calling thread and must not start or cancel the session. Retain the returned session and call its `cancelExport` to request cancellation. Each session is single-use; do not reuse it for another export.

The completion block has the form `(AVAssetExportSessionStatus status, NSURL *outputURL, NSError *error)` and, when supplied, is called exactly once asynchronously on the main queue. The terminal status is `AVAssetExportSessionStatusCompleted`, `AVAssetExportSessionStatusFailed`, or `AVAssetExportSessionStatusCancelled`. A successful export supplies `outputURL`; failed and cancelled exports supply `nil`. Cancellation can wait for a blocking read in the underlying export to finish before the completion block is delivered.

```objc
AVAssetExportSession *session = [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality
    configure:^(AVAssetExportSession *session) {
        session.outputURL = outputURL;
        session.outputFileType = AVFileTypeMPEG4;
    } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
        if (status == AVAssetExportSessionStatusCompleted) {
            // Use url on the main queue.
        }
    }];

// Keep the returned session and call this when cancellation is requested.
if (session != nil) {
    [session cancelExport];
}
```

The custom form has the same completion and cancellation contract:

```objc
PSAVAssetExportSession *session = [asset ps_exportSessionWithConfiguration:
    ^(PSAVAssetExportSession *session) {
        session.outputURL = outputURL;
        // Configure video/audio inputs or handlers here.
    } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
        // Runs asynchronously on the main queue.
    }];
```

The former `AVAsset` convenience export methods, `aSession`, `pSession`, and `ps_cancelExport` have been removed. Retain and cancel each returned session directly. Unlike the former convenience methods, the new completion reports cancellation and always runs asynchronously on the main queue. `PSExportResult` has been replaced by `AVAssetExportSessionStatus`.

## Migration

### Async Callback Renames

The following public API changes are breaking: old selectors, property, and typedef have been removed without aliases. Callers must update and rebuild, including delegate implementations and selector checks. Class methods are marked with `+`.

| Old selector, property, or type | New selector, property, or type |
| --- | --- |
| `+requestAuthorization:` | `+requestAuthorizationWithCompletion:` |
| `+saveImage:toAlbum:onCompletion:` | `+saveImage:toAlbum:completion:` |
| `+saveImageData:isGIF:toAlbum:onCompletion:` | `+saveImageData:isGIF:toAlbum:completion:` |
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
| `aSession`, `pSession`, `ps_cancelExport` | Retain the returned session and call `cancelExport` |
| `PSExportResult` | `AVAssetExportSessionStatus` |
| `+ps_exportAsset:presetName:onPrepare:onSuccess:onFailure:` | `+ps_exportAsset:presetName:configure:success:failure:` |
| `+ps_exportAsset:onPrepare:onSuccess:onFailure:` | `+ps_exportAsset:configure:success:failure:` |
| `ps_generateImagesWithTimes:onPrepare:onSuccess:onFailure:` | `ps_generateImagesWithTimes:configure:success:failure:` |
| `ps_imageGenerator`, `ps_cancelImageGeneration` | Retain the request returned by `ps_generateImagesWithTimes:configure:success:failure:` and call `cancel` |
| `PSAVAssetExportSession.processBlock` | `PSAVAssetExportSession.progressHandler` |
| `PSAVExportSessionProcessBlock` | `PSAVExportSessionProgressHandler` |
| `exportSession:didOutputPixelBuffer:presentationTime:` | `exportSession:processPixelBuffer:elapsedTime:` |

Except for the AVAsset video export and batch generation changes described above, the renames preserve callback counts, timing, queues, cancellation and error behavior from the preceding implementation. Earlier releases may have different queue behavior. In particular:

For the removed `ps_requestVideoAssetWithProgressHandler:resultHandler:` convenience method, call `PHImageManager requestAVAssetForVideo:options:resultHandler:` directly. Configure `PHVideoRequestOptions` with `networkAccessAllowed = YES` and `deliveryMode = PHVideoRequestOptionsDeliveryModeHighQualityFormat`; assign the progress handler to `progressHandler` when needed.

For the removed image and Live Photo forwarding methods, create the corresponding options object and apply the same settings previously supplied in the options handler before calling `PHImageManager`. For the removed player-item method, configure `PHVideoRequestOptions` with network access enabled, high-quality delivery, and the original progress handler. Pass the asset, dimensions, content mode, and result handler to the corresponding system request; retain the returned request ID for `cancelImageRequest:`. `ps_requestImageDataWithOptions:resultHandler:` and `ps_requestImageWithSize:progressHandler:resultHandler:` remain available.

- Photos image requests may deliver multiple results. Authorization can call back synchronously when the status is already determined; a system authorization request returns on the main queue. Resource request progress callbacks run on the Photos callback queue, and their `stop` pointer is valid only during the callback. Image data export progress is dispatched to the main queue.
- The AVAsset batch image method runs configuration synchronously on the calling thread and delivers per-frame callbacks asynchronously on the main queue. `success:` and `failure:` describe individual frames, not completion of the batch. Cancelled frames do not call back; an empty batch reports one failure. Already generated frames may still be delivered after cancellation.
- For the independent AVAsset export methods, configuration runs inline and completion reports success, failure, or cancellation asynchronously on the main queue. The underlying custom session's completion runs once on its serial export queue, including cancellation; its progress and pixel-buffer callbacks use that queue too.
- Image data export can omit its completion on cancellation. Existing request IDs and cancellation mechanisms retain their behavior.
- The delegate's `elapsedTime` names the existing time relative to the start of the export range; its calculation is unchanged. `pixelBufferHandler` continues to take precedence over the delegate when both are set.

`ps_requestImageDataForAsset:options:resultHandler:`, `ps_coverImageWithCompletion:`, `ps_screenshotAtTime:completion:`, `exportAsynchronouslyWithCompletionHandler:`, `pixelBufferHandler` and its typedef retain their existing names.

### Earlier Changes

- `ps_coverImage` and `ps_screenshotAtTime:` are replaced by `ps_coverImageWithCompletion:` and `ps_screenshotAtTime:completion:`. Their completion runs asynchronously on the main queue; call `cancel` on the returned request to cancel it, including during preparation.
- `ps_requestImageWithSize:progressHandler:resultHandler:` takes pixel dimensions directly. Convert view dimensions using the view's display scale before calling it, or pass `PHImageManagerMaximumSize`.
- Replace the instance method `ps_isIniCloud` with `ps_requestLocalAvailabilityWithCompletion:`. This asynchronous, cancellable probe reads the selected resource without network access; its result distinguishes local availability, network access required, cancellation and errors. The `+ps_isIniCloud:` result-dictionary helper remains available.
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
