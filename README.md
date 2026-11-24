# PSPhotos

[![Version](https://img.shields.io/cocoapods/v/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![License](https://img.shields.io/cocoapods/l/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)
[![Platform](https://img.shields.io/cocoapods/p/PSPhotos.svg?style=flat)](https://cocoapods.org/pods/PSPhotos)

## Example

Run `pod install --project-directory=Example`, open `Example/PSPhotos.xcworkspace`, and run the `PSPhotos-Example` scheme on an iOS 15 or later device or simulator.

The home screen shows photo library authorization and links to two demos:

- **相册示例** browses albums and image/video assets, previews media, and displays resource metadata and local availability. Limited access can be managed from the permission screen.
- **音视频示例** generates a local image and short video, demonstrates saving to the photo library or a named album, captures frames, runs system and custom video exports with cancellation and preview, and offers **请求麦克风权限**.

The media demo works without existing photos. Photo access, iCloud downloads, and saving require the corresponding permission and an available photo library. A successful save guarantees the item was saved to the system library; adding it to a named album may still fail. Demo files are stored temporarily and cleaned up when the demo closes.

## Requirements

iOS 15.0 or later and Xcode 27.

## Live Photos and Original Resources

Use `ps_requestLivePhotoWithOptions:targetSize:contentMode:resultHandler:` on a `PHAsset` to request a `PHLivePhoto`. `targetSize` is in pixels; `PHImageManagerMaximumSize` is also supported. Configure network access and progress in the `PHLivePhotoRequestOptions` passed to the options handler. Photos calls the progress handler, whose `stop` pointer is valid only during that callback. Photos delivers the result and `info` unchanged: callbacks may occur synchronously before the method returns, may include degraded and final results, and have no guaranteed queue. Cancel with `PHImageManager.defaultManager`'s `cancelImageRequest:` using the returned request ID.

`ps_requestLocalAvailabilityWithCompletion:` checks whether the selected primary resource can be read completely without network access. For a Live Photo it checks only the still image, so an available result does not establish that the paired video is local or that the complete pair can be exported offline.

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

Each request completes asynchronously on the main queue exactly once, with either its image or images, or an error. Each returns a cancellation block that can be called from any queue and repeatedly without side effects. If cancellation takes effect before the result, completion receives an `NSCocoaErrorDomain` / `NSUserCancelledError` error; cancellation after completion has no effect. Requests are independent and do not cancel other screenshot requests.

These preview capabilities were inspired by SJ's design and implemented independently.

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
| `ps_requestImageWithOptions:targetSize:contentMode:onCompletion:` | `ps_requestImageWithOptions:targetSize:contentMode:resultHandler:` |
| `ps_requestImageDataWithOptions:onCompletion:` | `ps_requestImageDataWithOptions:resultHandler:` |
| `ps_requestPlayerItem:onCompletion:` | `ps_requestPlayerItemWithProgressHandler:resultHandler:` |
| `ps_requestVideoAsset:onCompletion:` | `ps_requestVideoAssetWithProgressHandler:resultHandler:` |
| `ps_requestImageWithSize:progressHandler:onCompletion:` | `ps_requestImageWithSize:progressHandler:resultHandler:` |
| `ps_requestImageData:onCompletion:` | `ps_requestImageDataWithProgressHandler:resultHandler:` |
| `ps_export:progressHandler:onCompletion:` (image) | `ps_exportImageDataToURL:progressHandler:completion:` |
| `ps_export:onPrepare:onSuccess:onFailure:` (system video export) | `ps_exportWithPreset:configure:success:failure:` |
| `ps_export:onSuccess:onFailure:` (custom video export) | `ps_exportWithConfiguration:success:failure:` |
| `+ps_exportAsset:presetName:onPrepare:onSuccess:onFailure:` | `+ps_exportAsset:presetName:configure:success:failure:` |
| `+ps_exportAsset:onPrepare:onSuccess:onFailure:` | `+ps_exportAsset:configure:success:failure:` |
| `ps_generateImagesWithTimes:onPrepare:onSuccess:onFailure:` | `ps_generateImagesWithTimes:configure:success:failure:` |
| `+ps_generatorImagesWithAsset:requestedTimes:onPrepare:onSuccess:onFailure:` | `+ps_generateImagesWithAsset:requestedTimes:configure:success:failure:` |
| `PSAVAssetExportSession.processBlock` | `PSAVAssetExportSession.progressHandler` |
| `PSAVExportSessionProcessBlock` | `PSAVExportSessionProgressHandler` |
| `exportSession:didOutputPixelBuffer:presentationTime:` | `exportSession:processPixelBuffer:elapsedTime:` |

The rename preserves callback counts, timing, queues, cancellation and error behavior from the preceding implementation. Earlier releases may have different queue behavior. In particular:

- Photos image requests may deliver multiple results. Authorization can call back synchronously when the status is already determined; a system authorization request returns on the main queue. Resource request progress callbacks run on the Photos callback queue, and their `stop` pointer is valid only during the callback. Image data export progress is dispatched to the main queue.
- Batch image generation delivers preparation and per-frame callbacks asynchronously on the main queue. `success:` and `failure:` describe individual frames, not completion of the batch. Cancelled frames do not call back; an empty batch reports one failure. Already generated frames may still be delivered after cancellation.
- System video export preparation and validation failures run inline, while export results use AVFoundation's callback queue. Custom export preparation runs inline and its result callbacks run on the export queue. The convenience export APIs call neither success nor failure on cancellation. The underlying custom session's completion runs once on its serial export queue, including cancellation; its progress and pixel-buffer callbacks use that queue too.
- Image data export can omit its completion on cancellation. Existing request IDs and cancellation mechanisms retain their behavior.
- The delegate's `elapsedTime` names the existing time relative to the start of the export range; its calculation is unchanged. `pixelBufferHandler` continues to take precedence over the delegate when both are set.

`ps_requestImageDataForAsset:options:resultHandler:`, `ps_coverImageWithCompletion:`, `ps_screenshotAtTime:completion:`, `exportAsynchronouslyWithCompletionHandler:`, `pixelBufferHandler` and its typedef retain their existing names.

### Earlier Changes

- `ps_coverImage` and `ps_screenshotAtTime:` are replaced by `ps_coverImageWithCompletion:` and `ps_screenshotAtTime:completion:`. Their completion runs asynchronously on the main queue; invoke the returned block to cancel the request.
- `ps_requestImageWithSize:progressHandler:resultHandler:` takes pixel dimensions directly. Convert view dimensions using the view's display scale before calling it, or pass `PHImageManagerMaximumSize`.
- Replace the instance method `ps_isIniCloud` with `ps_requestLocalAvailabilityWithCompletion:`. This asynchronous, cancellable probe reads the selected resource without network access; its result distinguishes local availability, network access required, cancellation and errors. The `+ps_isIniCloud:` result-dictionary helper remains available.
- `ps_fileName` uses the selected resource's `filename` on iOS 27 and later, and `originalFilename` on iOS 15 through 26. It returns `nil` if no suitable resource or filename is available.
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
