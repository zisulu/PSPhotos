# PSPhotos 仓库指南

本指南面向在仓库内工作的编码代理。PSPhotos 是通过 CocoaPods 分发的 iOS Objective-C 库，使用 ARC，封装系统相册及音视频处理。

## 目录与入口

| 位置 | 内容 |
| --- | --- |
| `PSPhotos/Photos/` | 相册授权、资源读取、相册查询及图片和视频保存。公共入口是 `PSPhotos.h`，服务入口是 `PhotosService.{h,m}`。 |
| `PSPhotos/AVMedia/` | AVFoundation、MediaPlayer 和 AVKit 的分类及自定义导出会话 `PSAVAssetExportSession`。公共入口是 `PSAVMedia.h`。 |
| `PSPhotos/PSDefines.h` | 公用错误枚举 `PSErrorCode` 和调试日志宏 `PSLog`。 |
| `PSPhotos.podspec`、`PSPhotosPrivate.podspec` | 两个发布规格共用源码。默认子规格 `Photos` 依赖同一 Pod 的 `AVMedia`，`AVMedia` 可单独使用。 |
| `Example/PSPhotos/` | 示例 app 的 Objective-C 源码、`PSPhotos-Info.plist` 和 `PSPhotos-Prefix.pch`。 |
| `Example/PSPhotos/Base.lproj/` | `Main.storyboard` 和 `LaunchScreen.storyboard`。 |
| `Example/PSPhotos/Images.xcassets/`、`Example/PSPhotos/en.lproj/` | app 图标配置和英文 `InfoPlist.strings`。两个 podspec 均未声明独立资源包。 |
| `Example/Tests/` | Objective-C XCTest，包括 `Tests.m`、`Tests-Info.plist`、`Tests-Prefix.pch` 和 `en.lproj/InfoPlist.strings`。 |
| `Example/PSPhotos.xcworkspace`、`Example/PSPhotos.xcodeproj` | 工作区、示例及测试 target、共享 scheme `PSPhotos-Example`。 |
| `Example/Podfile`、`Example/Podfile.lock`、`Example/Pods/` | 示例依赖定义、锁文件和已纳入版本控制的 CocoaPods 生成物。 |
| `README.md` | 安装要求和公开接口迁移说明。 |

`PSPhotos_Tests` 由 `PSPhotos_Example` 宿主运行。新增示例源码、测试文件或资源时，检查 `Example/PSPhotos.xcodeproj` 的 target membership 及相关构建阶段。库的源码收集规则见两个 podspec 中的 `source_files`。

## 环境与构建

使用 macOS、完整的 Xcode、已安装的 iOS Simulator runtime 和 CocoaPods。命令默认从仓库根目录执行。

仓库已纳入示例的 Pods 集成，验证现有代码时可先尝试直接构建。首次配置或依赖定义变动后，运行以下命令。

```sh
pod install --project-directory=Example
open Example/PSPhotos.xcworkspace
```

`Example/Podfile` 用 `:path => '../'` 引用本地源码。重新安装后检查 `Example/Podfile.lock` 和 `Example/Pods/` 的差异，仅在需要更新依赖集成时纳入相关生成变更。

先列出 scheme 可用的目的地。下文以 `iPhone 17` 为例，按实际安装的模拟器调整 `DESTINATION`。同名模拟器可用 `id=<UDID>` 精确选择。

```sh
xcodebuild -workspace Example/PSPhotos.xcworkspace \
  -scheme PSPhotos-Example -showdestinations

DESTINATION='platform=iOS Simulator,name=iPhone 17'

xcodebuild build -workspace Example/PSPhotos.xcworkspace \
  -scheme PSPhotos-Example -destination "$DESTINATION" \
  -configuration Debug CODE_SIGNING_ALLOWED=NO
```

两个 podspec、Podfile 和示例工程的最低部署目标均为 iOS `15.0`，使用 Xcode 27 构建。

## Lint 与静态分析

CocoaPods lint 验证规格和打包编译。显式传入 podspec，便于区分两个发布规格。

```sh
pod lib lint PSPhotos.podspec --allow-warnings --skip-tests
# 私有规格受影响时也检查它
pod lib lint PSPhotosPrivate.podspec --allow-warnings --skip-tests
```

排查单个子规格时可附加 `--subspec=AVMedia`。`--skip-tests` 适用于规格验证，示例 XCTest 由下节命令单独运行。

仓库未配置独立的格式化或风格 lint。需要 Clang 静态分析时可运行以下命令，并检查触及文件的编译警告。

```sh
xcodebuild analyze -workspace Example/PSPhotos.xcworkspace \
  -scheme PSPhotos-Example -destination "$DESTINATION" \
  -configuration Debug CODE_SIGNING_ALLOWED=NO
```

## 运行测试

在设置 `DESTINATION` 的同一个 shell 中运行全量 XCTest。

```sh
xcodebuild test -workspace Example/PSPhotos.xcworkspace \
  -scheme PSPhotos-Example -destination "$DESTINATION" \
  -configuration Debug CODE_SIGNING_ALLOWED=NO
```

用 `-only-testing:测试Target/测试类/测试方法` 仅运行一个方法。

```sh
xcodebuild test -workspace Example/PSPhotos.xcworkspace \
  -scheme PSPhotos-Example -destination "$DESTINATION" \
  -configuration Debug CODE_SIGNING_ALLOWED=NO \
  -only-testing:PSPhotos_Tests/Tests/testCustomExportWritesReadableVideo
```

仅运行 `Tests` 类时使用 `-only-testing:PSPhotos_Tests/Tests`。方法名取自 Objective-C selector，示例中的 `Tests` 是类名，`PSPhotos_Tests` 是测试 target。也可在 Xcode 的 Test Navigator 直接运行类或方法。

### 编写回归测试

- 在 `Example/Tests/` 使用 `XCTestCase`，以 `test...` 命名方法。异步回调用 `XCTestExpectation` 和明确的超时。
- 测试用媒体文件使用每次运行独立的临时路径，并在测试完成后清理。需要打包的 fixture 加入测试 target 的资源构建阶段。
- 相册、iCloud、摄像头和部分媒体行为受权限、资源与设备影响。自动测试优先使用可控数据，涉及真实相册、权限提示或硬件差异时记录手工验证步骤。
- 示例 app 若开始调用受保护的媒体 API，检查 `Example/PSPhotos/PSPhotos-Info.plist` 是否具备相应的用途说明。

## Objective-C 风格

### 导入与文件组织

- `.m` 首先导入对应的 `.h`。仓库内头文件使用 `#import "Header.h"`，Apple 框架使用 `#import <Framework/Header.h>`。
- 公共头文件显式引入声明所需的依赖。仅需要类名时可用 `@class`，实现细节放在 `.m` 的 class extension 中。
- 保留 `PSPhotos.h` 和 `PSAVMedia.h` 的 `__has_include` 分支，分别支持 CocoaPods 命名空间导入和本地头文件导入。修改对外入口时检查两条分支。
- SDK 分类沿用 `类型+PSExtends.{h,m}` 等现有命名，新增分类方法使用 `ps_` 前缀以降低 selector 冲突。涉及分类加载时检查文件内已有的 dummy class 和示例链接配置。

### 格式、命名与类型

- 使用四空格缩进。方法实现的左花括号另起一行，`if`、`for` 等控制语句的左花括号与条件同行。局部格式跟随相邻代码。
- 类型、对外常量和枚举沿用 `PS` 前缀，方法和变量使用小驼峰。保留 `PhotosService` 等既有公共名称，避免无关的重命名或批量格式化。
- 使用 Objective-C 和 SDK 的具体类型，例如 `BOOL`、`NSInteger`、`CGFloat`、`CMTime` 和 `PHFetchResult<PHAsset *> *`。枚举沿用 `NS_ENUM`，集合可用轻量泛型标出元素类型。
- 公共头使用 `NS_ASSUME_NONNULL_BEGIN` 和 `NS_ASSUME_NONNULL_END`，显式标明可空的参数、返回值、block 和 block 参数。属性的 `copy`、`strong` 或 `weak` 应与所有权语义匹配。
- 注释优先记录调用契约，例如可空值、回调队列、权限要求和文件是否会被移动。公共签名与相邻文档应一起更新。

### 错误与异步行为

- 保持现有 `NSError` 回调契约。库自产错误可复用 `PSErrorDomain`、`PSErrorCode` 和 `+[NSError ps_errorWithMessage:code:]`，已有底层错误按相应 API 的契约传递。
- 调用可选 block 前先判空。一次性完成回调在成功、失败或取消等终态按契约触发，避免重复调用。Photos 的多阶段结果和导出进度遵循各自的回调语义。
- 检查快路径和异步路径的队列。`PhotosService` 的授权请求分支回到主队列，但已授权等无需弹窗的分支会直接调用 handler。改动时保留已有线程契约或明确记录变更。
- 保留指定相册创建或添加失败时仍可保存至系统相册的契约。媒体导出改动要检查取消、会话释放、临时文件所有权和失败清理。
- 新系统 API 按需用 `@available` 保护并保留旧系统路径。调试日志沿用 `PSLog`，避免把用户媒体数据写入日志。

### 模块边界

- 相册查询与读写逻辑放在 `Photos/`，通用媒体读取、处理和导出放在 `AVMedia/`。保持依赖方向为 `Photos` 到 `AVMedia`，以便单独集成 `AVMedia`。
- 修改资源请求时检查返回的 `PHImageRequestID`、取消行为以及 iCloud 资源回调。修改视频保存时检查 `shouldMoveFile` 对输入文件所有权的影响。

## 协作与交付

- 修改从 `PSPhotos/`、示例源码或测试源文件入手。依赖变更由 `Example/Podfile` 和根 podspec 驱动，`Example/Pods/` 和 `_Pods.xcodeproj` 属于生成集成。
- 修改源码收集规则、系统框架依赖或最低系统版本时，检查两个 podspec 和受影响的示例配置。部署目标升级应作为明确的兼容性变更处理。
- 改动公开接口时检查对应的头文件、实现、示例调用及两个发布规格。保留调用方依赖的错误码和回调行为，除非任务明确要求改变。
- 根据改动运行最相关的构建、lint 或 XCTest。交付时写明实际执行的命令、结果以及验证限制。
