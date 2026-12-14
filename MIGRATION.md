# 从 0.4.0 迁移到 0.5.0

本文对比 Git 标签 `0.4.0`（`afa3c6a`）与 `0.5.0` 的代码，包含该标签之后的接口、行为和视频配置变更。两个 podspec 的目标版本均为 `0.5.0`；实际通过 CocoaPods 使用前仍需完成对应版本的发布。

## 主要变化

- 最低支持版本从 iOS 9 提升到 iOS 15；示例工程和 podspec 均使用 iOS 15，构建要求见 [README](README.md#requirements)。
- 相册授权、保存、资源请求和媒体导出接口调整了 selector、回调或取消契约，需要修改调用代码并重新编译；保存原始图片数据时不再传入 `isGIF`。
- 新增原始视频和 Live Photo 资源导出、本地可用性探测及异步截图接口。
- 自定义视频导出会话采用单次使用的串行导出流程；默认视频配置区分高质量重编码和压缩。
- 示例应用和 XCTest 增加相册、媒体导出、资源及取消行为覆盖。Photos 子规格的系统框架依赖调整为 `Photos` 和 `UniformTypeIdentifiers`，应用自身直接使用的框架仍需自行声明。

## 导出与取消

| 0.4.0 接口 | 当前接口 |
| --- | --- |
| `ps_export:onPrepare:onSuccess:onFailure:`（系统导出） | `ps_exportSessionWithPreset:configure:completion:` |
| `ps_export:onSuccess:onFailure:`（自定义导出） | `ps_exportSessionWithConfiguration:completion:` |
| `aSession`、`pSession` | 使用 `ps_cancelSystemExport`、`ps_cancelCustomExport` 分别取消，或使用 `ps_cancelAllExport` 取消两类导出 |
| `ps_cancelExport` | `ps_cancelAllExport` |
| `processBlock`、`PSAVExportSessionProcessBlock` | `progressHandler`、`PSAVExportSessionProgressHandler` |
| `exportSession:didOutputPixelBuffer:presentationTime:` | `exportSession:processPixelBuffer:elapsedTime:` |

`AVAsset` 导出方法的 `configure` 在调用线程同步执行；`completion` 在主队列异步返回 `AVAssetExportSessionStatus`、输出 URL 和错误。成功时提供 URL，失败和取消时 URL 为 `nil`。系统导出和自定义导出各有一个任务槽，同一槽的新请求会取消旧请求。`ps_cancelSystemExport` 和 `ps_cancelCustomExport` 分别请求取消对应任务；`ps_cancelAllExport` 在同一锁内取得两类任务快照并请求取消，之后安装的任务不受影响。这些方法不影响截图，可从任意队列重复调用。

直接使用 `PSAVAssetExportSession` 时，每个会话只能启动一次；其完成、进度和像素处理回调在串行导出队列执行。取消请求可能需要等待阻塞的底层读取返回，不能依赖进度达到某个值表示导出完成。使用像素处理 block 和 delegate 时，block 优先；回调时间是相对于导出时间范围起点的时间。

## 视频配置

- `ps_defaultVideoSettings` 现在提供高质量 H.264 配置，适用于兼容转码和水印编辑；轨道尺寸或标称帧率无效时返回 `nil`。先加载轨道元数据并检查返回值。新策略不主动将最长边限制为 960 或将帧率限制为 30，但重新编码有损，文件可能变大。
- `ps_defaultVideoCompressSettings:` 的 `compression` 是连续码率系数，受最低码率限制。压缩最长边始终不超过 960 像素。`1.0` 改为使用源帧率，其他系数的目标帧率最高 30 FPS，因此高帧率素材从 `0.99` 切换到 `1.0` 时码率和体积可能明显增加。配置结合本地文件大小、时长、默认音频码率和封装余量估算码率。无法取得本地文件大小时按轨道信息估算。实际输出仍可能大于源文件；这不会被自动判定为失败，也不会自动重试。
- 压缩配置从 H.264 Baseline 改为 High + CABAC。乘 `compression` 前，基础码率至少为 `输出像素数 × 目标帧率 × 0.35`，可超过文件预算。请复核上传限制及播放兼容性。
- `ps_videoCompressSettings:averageBitRate:normalFrameRate:` 已移除。普通压缩使用 `ps_defaultVideoCompressSettings:`；需要明确指定尺寸、码率或帧率时，在调用方构造符合 AVFoundation 要求的 `videoSettings` 字典。
- `ps_defaultVideoInputSettings` 为自定义 Reader 配置 BGRA 中间像素格式；`ps_defaultAudioSettings` 为 Writer 配置 AAC、双声道、44.1 kHz、128 kbps。音频会重新编码；使用自定义音频设置时，压缩预算可能与实际输出不同。BGRA 和 H.264 路径不保证保留 HDR。
- 默认 composition 在设置目标尺寸时按目标尺寸渲染，等比缩放并居中；自定义 composition 的画布、方向和帧时长由调用方负责。默认 composition 使用固定帧时长，不保证保留可变帧率素材的逐帧时间戳。

用户选择原视频且不需要编辑或转换格式时，优先保留原文件或导出 Photos 原始资源。必须兼容转码时，应检查实际输出编码；系统 `AVAssetExportPresetHighestQuality` 不承诺指定编码。源文件大小用于原视频展示，转码后输出大小及上传限制由调用方业务判断。示例代码见 [视频转码、压缩和水印配置](README.md#视频转码压缩和水印配置)。

## 相册与资源

`PhotosService` 的授权及保存方法将 `onCompletion:` 改为 `completion:`，`saveImageData:toAlbum:completion:` 不再接收 `isGIF` 参数；授权入口改为 `requestAuthorizationWithCompletion:`。授权状态已确定时回调可能同步执行，系统授权请求后的回调在主队列。完全授权和受限授权均可保存；加入指定相册失败时，已成功保存至系统图库仍视为成功。视频默认拷贝，只有显式指定 `shouldMoveFile:YES` 才移动源文件。

`PHAsset` 的同步 `ps_isIniCloud` 被异步 `ps_requestLocalAvailabilityWithCompletion:` 取代：不访问网络，完整检查原始图片或视频，Live Photo 同时检查原始图片和配对视频。回调改为 `BOOL available, NSError *error`，主队列异步执行一次；成功为 `YES, nil`，失败保留系统错误，取消为 `NSCocoaErrorDomain` 的 `NSUserCancelledError`。原始资源缺失或不唯一时失败；检查结果可能随时间变化。返回的 `PSAssetLocalAvailabilityTask` 使用 `cancel` 取消所有读取，替代旧的系统请求 ID 和 `cancelDataRequest:`。原始视频及 Live Photo 导出使用 `ps_exportOriginalVideoToURL:networkAccessAllowed:progressHandler:completion:` 或 `ps_exportOriginalLivePhotoToDirectoryURL:networkAccessAllowed:progressHandler:completion:`。目标必须不存在且父目录已存在；成功文件由调用方管理，完成回调在主队列异步执行一次。

`ps_requestImageWithSize:progressHandler:resultHandler:` 的尺寸按像素传入 Photos；视图点尺寸需按该视图的 display scale 换算。图片请求可能多次回调；Photos 进度回调的 `stop` 指针只在该回调期间有效。已移除的图片、视频和播放器请求包装请改用相应 `PHImageManager` API。完整 selector 对照见 [README 迁移表](README.md#async-callback-renames)。

## 截图

- 同步 `ps_coverImage` 和 `ps_screenshotAtTime:` 保留，失败返回 `nil`，可能阻塞调用线程，建议在后台调用。每次同步调用使用独立生成器，不受其他截图请求或 `ps_cancelScreenshot` 影响，也无法通过该方法取消。封面时长至少一秒取第一秒，否则取第零秒。
- 异步单帧使用 `ps_screenshotAtTime:configure:completionHandler:`，批量使用 `ps_screenshotsAtTimes:configure:completionHandler:`；批量时间使用 `NSValue` 包装 `CMTime`。配置块在调用线程同步执行，回调在主队列；批量按请求时间逐帧回调，调用方需统计完成数量。
- 同一 asset 的异步截图请求共用任务槽，新请求会取消旧请求；使用 `ps_cancelScreenshot` 取消时，未完成的帧以取消错误回调。单帧在 iOS 15 使用系统批量接口，iOS 16 及以上使用系统单帧接口。参数和取消契约见 [README](README.md#video-preview-images)。

## 升级后验证

在 Xcode 中重新安装依赖并检查 target 的 iOS 版本、用途说明和调用方的回调线程。按仓库指南运行相关 XCTest，使用真实 H.264/HEVC、横竖屏、30/60 FPS、短视频和低码率素材验证转码、压缩、水印、文件大小、方向、音频及播放兼容性。HDR、可变帧率以及来自第三方应用的素材需要单独验证；已知阻塞读取不会因为本次迁移自动恢复。
