# 从 PSPhotos 0.4.0 迁移到 0.5.0

本文对照 Git 标签 `0.4.0`（`afa3c6a`）和当前 `0.5.0` 源码。`PSPhotos.podspec` 的版本号为 `0.5.0`，不代表对应版本已发布。首次接入请看 [README](README.md)。

## 升级前准备

1. 将使用库的应用、扩展和测试 target 的最低部署版本从 iOS 9 提升至 **iOS 15.0**，检查 Podfile 和构建设置。示例使用 Xcode 27、ARC。
2. CocoaPods 项目更新对应依赖并打开 `.xcworkspace`。默认 `Photos` 依赖 `AVMedia`；仅需要音视频能力时可单独使用 `AVMedia`。两种入口的导入方式见[安装](README.md#安装)。
3. 手动集成源码时，移除 `AVAssetImageGenerator+PSExtends.{h,m}` 的引用和编译项，加入 `PSAssetResourceExportTask.{h,m}`（Photos 模块），同步入口头及 `PSDefines.h`、`PSPhotosDefines.h`。检查 `Photos`、`UniformTypeIdentifiers`、`AVFoundation`、`MediaPlayer` 和 `AVKit` 链接。相册读写用途说明由宿主提供。
4. 旧 selector 没有兼容别名。除直接调用外，还要检查分类导入、代理实现、`@selector`、`respondsToSelector:` 和封装层，重新编译所有调用方。

## 相册与资源

### 授权和保存

以下为 [PhotosService](PSPhotos/Photos/PhotosService.h) 类方法。保存回调仍用 `NSError` 表示结果，成功为 `nil`。

| 0.4.0 | 0.5.0 |
| --- | --- |
| `requestAuthorization:` | `requestAuthorizationWithCompletion:` |
| `saveImage:toAlbum:onCompletion:` | `saveImage:toAlbum:completion:` |
| `saveImageData:isGIF:toAlbum:onCompletion:` | `saveImageData:toAlbum:completion:`，移除 `isGIF`，直接传图片数据 |
| `saveImageWithURL:toAlbum:onCompletion:` | `saveImageWithURL:toAlbum:completion:` |
| `saveVideoWithURL:toAlbum:onCompletion:` | `saveVideoWithURL:toAlbum:completion:`，仅保存到系统图库也可使用 `saveVideoWithURL:completion:` |
| `saveVideoWithURL:shouldMoveFile:toAlbum:onCompletion:` | `saveVideoWithURL:shouldMoveFile:toAlbum:completion:` |

授权状态已确定时可能同步回调；系统授权请求结束后回到主队列。完全授权和受限授权均可保存。指定相册创建或加入失败不改变已保存到系统图库的成功结果。视频默认复制，只有显式传 `shouldMoveFile:YES` 才移交源文件。`+[PHAssetCollection ps_fetchSmartAlbumUserLibrary]` 可能返回 `nil`。

### 图片、视频和播放器请求

| 0.4.0 的 PHAsset 方法 | 0.5.0 调用方式 |
| --- | --- |
| `ps_requestImageWithSize:progressHandler:onCompletion:` | `ps_requestImageWithSize:progressHandler:resultHandler:`，直接传像素尺寸 |
| `ps_requestImageDataWithOptions:onCompletion:` | `ps_requestImageDataWithOptions:resultHandler:` |
| `ps_requestImageData:onCompletion:` | `ps_requestImageDataWithProgressHandler:resultHandler:` |
| `ps_export:progressHandler:onCompletion:` | `ps_exportImageDataToURL:progressHandler:completion:`，仅用于图片数据 |
| `ps_requestImageWithOptions:targetSize:contentMode:onCompletion:` | `PHImageManager` 的 `requestImageForAsset:targetSize:contentMode:options:resultHandler:` |
| `ps_requestPlayerItem:onCompletion:` | `PHImageManager` 的 `requestPlayerItemForVideo:options:resultHandler:` |
| `ps_requestVideoAsset:onCompletion:` | `PHImageManager` 的 `requestAVAssetForVideo:options:resultHandler:` |
| `-ps_isIniCloud` | `ps_requestLocalAvailabilityWithCompletion:`，改为异步检查本地是否可读 |

视图的点尺寸要乘 `displayScale`，`PHImageManagerMaximumSize` 不变。改用系统接口时把原配置块中的设置迁到相应 options 对象。视频和播放器请求如需保持联网及高质量交付，设置 `PHVideoRequestOptions.networkAccessAllowed = YES`、`deliveryMode = PHVideoRequestOptionsDeliveryModeHighQualityFormat`，并传入进度回调。请求 Live Photo 用 `requestLivePhotoForAsset:targetSize:contentMode:options:resultHandler:`。

保留 `PHImageRequestID`，用发起请求的 `PHImageManager` 调用 `cancelImageRequest:`。Photos 可能多次交付结果，`stop` 指针只在进度回调期间有效。图片数据写出与原件导出的取消语义不同，前者在取消时可能不回调。

### 本地检查和原件导出

`-ps_isIniCloud` 不能简单替换成布尔值取反。新方法不联网，读取全部所需原始资源；`available == NO` 也可能表示资源缺失、不唯一、读取错误或取消。检查结果只反映当时状态。解析已有请求 `info` 的类方法 `+[PHAsset ps_isIniCloud:]` 仍保留。

检查任务 `PSAssetLocalAvailabilityTask` 和新增的原件导出任务 `PSAssetResourceExportTask` 均通过 `cancel` 取消，完成回调在主队列异步执行一次。原始视频导出到新文件，Live Photo 的原图与配对视频一起导出到新目录；父目录须存在，调用方管理成功输出。接口与清理规则见[本地可用性与原件导出](README.md#本地可用性与原件导出)。

## 截图

截图统一从 `AVAsset+PSExport.h` 调用。删除对 `AVAssetImageGenerator+PSExtends.h` 的直接导入。

| 0.4.0 | 0.5.0 |
| --- | --- |
| `ps_coverImage`、`ps_screenshotAtTime:` | 同步方法保留；可能阻塞，失败返回 `nil` |
| `ps_imageGenerator` | 在异步请求的 `configure` 中设置生成器，不再从 asset 取共享实例 |
| `ps_generateImagesWithTimes:onPrepare:onSuccess:onFailure:` | `ps_screenshotsAtTimes:configure:completionHandler:` |
| `+[AVAssetImageGenerator ps_generatorImagesWithAsset:requestedTimes:onPrepare:onSuccess:onFailure:]` | 改为在目标 `AVAsset` 上调用上述批量接口 |
| `ps_cancelImageGeneration` | `ps_cancelScreenshot` |

单帧可改用 `ps_screenshotAtTime:configure:completionHandler:`。iOS 15 内部使用单元素批量请求，iOS 16 起使用系统单帧接口。批量回调的首参是 `CMTime requestedTime`，不再是生成器。按请求时间匹配图片，失败和取消也要计入完成数量。不要依赖回调顺序。

同一 asset 的异步单帧和批量请求互相替换。未完成帧仍会在主队列收到 `NSCocoaErrorDomain / NSUserCancelledError`。同步调用独立，不受 `ps_cancelScreenshot` 影响。见[视频截图示例](README.md#视频截图)。

## 导出与取消

| 0.4.0 | 0.5.0 |
| --- | --- |
| `ps_export:onPrepare:onSuccess:onFailure:` | `ps_exportSessionWithPreset:configure:completion:` |
| `ps_export:onSuccess:onFailure:` | `ps_exportSessionWithConfiguration:completion:` |
| `aSession`、`pSession` | 在 `configure` 中配置会话，通过 asset 的 `ps_cancelSystemExport`、`ps_cancelCustomExport` 分别取消 |
| `ps_cancelExport` | `ps_cancelAllExport`，不取消截图 |
| `+[AVAssetExportSession ps_exportAsset:presetName:onPrepare:onSuccess:onFailure:]` | `+ps_exportAsset:presetName:configure:success:failure:` |
| `+[PSAVAssetExportSession ps_exportAsset:onPrepare:onSuccess:onFailure:]` | `+ps_exportAsset:configure:success:failure:` |
| `processBlock`、`PSAVExportSessionProcessBlock` | `progressHandler`、`PSAVExportSessionProgressHandler` |
| `exportSession:didOutputPixelBuffer:presentationTime:` | `exportSession:processPixelBuffer:elapsedTime:`，相对导出起点计时 |
| `ps_checkAssetPlayable:` | 已移除，按需使用 AVFoundation 加载并检查可播放状态 |

**迁移时先确定调用层级。** 从分开的成功、失败回调迁到 `AVAsset` 统一接口后，还要显式处理取消，避免把取消当失败重试。

| 入口 | 结果与取消 |
| --- | --- |
| `AVAsset` 两个 `ps_exportSession…` 方法 | `configure` 在调用线程同步执行；`completion` 在主队列异步执行一次。`Completed` 提供 URL，`Failed` 提供错误，`Cancelled` 两者均为 `nil` |
| 直接调用 `PSAVAssetExportSession` | 单次使用；完成、进度和像素处理在串行导出队列，取消也会完成。用 `status` 判断结果，不能用进度代替完成通知 |
| 导出会话分类的 `+ps_exportAsset…` 方法 | 保留分开的 `success`、`failure`；取消不走这两个回调。需要取消通知时优先使用 `AVAsset` 统一接口 |

系统导出与自定义导出分别管理，同一 asset 的同类新请求会取消旧请求。`ps_cancelAllExport` 仅取消调用时的两类任务，不影响后续请求。取消可能要等待底层读取结束。重新导出时使用新的输出 URL，裁剪时每次都要设置相同的 `timeRange`。像素处理仍优先使用 `pixelBufferHandler`，其次才调用 delegate。

## 视频配置

`ps_videoCompressSettings:averageBitRate:normalFrameRate:` 已移除。先加载轨道与时长，再根据用途选择配置；任意一个配置方法返回 `nil` 时都不要继续启动导出。

| 目标 | 迁移方式 |
| --- | --- |
| 兼容转码、水印 | `ps_defaultVideoSettings` 现在按源显示尺寸和标称帧率配置高质量 H.264。需要缩小视频的旧调用方应改用压缩接口 |
| 常规压缩 | `ps_defaultVideoCompressSettings:` 等比缩小、宽高取偶数、最长边不超过 960，使用 H.264 High + CABAC |
| 明确指定尺寸、码率或帧率 | 自行构造 `session.videoSettings`，保持编码参数、画布和帧时序一致 |
| 原文件或换容器 | 需要原始字节时使用原件导出；码流兼容时可尝试系统直通。`compression = 1.0` 不等同于原视频 |

- **压缩系数**：传有限正数，`0` 返回 `nil`，默认值由业务层决定。`1.0` 使用源标称帧率，其他值最高 30 fps。高帧率视频从 `0.99` 到 `1.0` 时体积可能跳增。
- **文件预算**：按像素面积和帧率折算源码率。乘系数前，基础码率至少为 `输出像素数 × 目标帧率 × 0.35`，可超过文件预算；乘系数后最低 100 kbps。输出大于源文件不属于导出失败，库不自动重试或删除。上传限制由调用方判断。
- **时序与画布**：默认合成按目标尺寸等比缩放并居中。目标帧率与源标称帧率相等时设置 `sourceTrackIDForFrameTiming`，否则按目标帧时长合成。自定义 `videoComposition` 自行处理方向、帧时序和画布。不能据此保证所有可变帧率视频逐帧时间戳完全相同。
- **音轨**：多音轨且未传 `audioMix` 时，若未启用轨道通过 `AVTrackAssociationTypeAudioFallback` 关联了输入中已启用的替代轨道，默认混音会排除该未启用轨道。单轨、无此关系的独立音轨和显式混音不应用此过滤。
- **读写设置**：`ps_defaultVideoInputSettings` 为读取端 BGRA；`ps_defaultAudioSettings` 为写入端 AAC 双声道、44.1 kHz、128 kbps。需要默认 AAC 时显式设置。自定义音频参数可能与文件预算不一致。

详见[视频导出示例](README.md#视频导出)。库不决定应用的清晰度档位、原视频按钮行为或失败回退预设。

## 升级后验证

1. 运行 `pod install --project-directory=Example`，打开 `Example/PSPhotos.xcworkspace`，选择 `PSPhotos-Example` 执行 XCTest。命令行测试见 [AGENTS.md](AGENTS.md#运行测试)。
2. 验证受限授权、目标相册不可用、GIF 保存、视频复制与移动。用有无本地原件的 Live Photo 验证禁用网络、主动取消和目标已存在的行为。
3. 验证批量截图被单帧替换、导出取消和失败重试。确认 UI 只处理当前任务的终态，重试仍保留裁剪区间。
4. 使用横竖屏、低码率、29.97/30/59.94 fps、可变帧率及替代音轨素材，核对方向、音画同步、成片大小和播放兼容性。HDR、广色域及硬件编码请在真机单独验证。
