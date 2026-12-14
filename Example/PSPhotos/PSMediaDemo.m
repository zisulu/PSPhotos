#import "PSMediaDemo.h"
#import <PSPhotos/PSPhotos.h>
#import <PSPhotos/PSAVMedia.h>
#import <AVKit/AVKit.h>
#import <math.h>

@interface PSMediaDemoViewController ()
@property (nonatomic, strong) UITextField *albumField;
@property (nonatomic, strong) UITextField *timeField;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) UIStackView *framesStack;
@property (nonatomic, strong) UIImage *sampleImage;
@property (nonatomic, strong) NSURL *directoryURL;
@property (nonatomic, strong) NSURL *imageURL;
@property (nonatomic, strong) NSURL *videoURL;
@property (nonatomic, strong) NSURL *outputURL;
@property (nonatomic, strong) AVURLAsset *asset;
@property (nonatomic, weak) AVAssetExportSession *systemExport;
@property (nonatomic, weak) PSAVAssetExportSession *customExport;
@property (nonatomic, strong) NSTimer *progressTimer;
@property (nonatomic, strong) NSObject *operationToken;
@property (nonatomic, assign) BOOL busy;
@property (nonatomic, assign) BOOL leaving;
@property (nonatomic, assign) BOOL capturing;
@property (nonatomic, assign) BOOL exporting;
@end

@implementation PSMediaDemoViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"媒体演示";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.directoryURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *error = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:self.directoryURL withIntermediateDirectories:YES attributes:nil error:&error]) {
        self.directoryURL = nil;
    }

    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [[UIStackView alloc] init];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    self.albumField = [[UITextField alloc] init];
    self.albumField.borderStyle = UITextBorderStyleRoundedRect;
    self.albumField.placeholder = @"相册名称（留空保存到图库）";
    [stack addArrangedSubview:self.albumField];
    self.timeField = [[UITextField alloc] init];
    self.timeField.borderStyle = UITextBorderStyleRoundedRect;
    self.timeField.placeholder = @"截图时间（秒，0 到 3 之间）";
    self.timeField.text = @"1.5";
    self.timeField.keyboardType = UIKeyboardTypeDecimalPad;
    [stack addArrangedSubview:self.timeField];
    self.imageView = [[UIImageView alloc] init];
    self.imageView.contentMode = UIViewContentModeScaleAspectFit;
    self.imageView.backgroundColor = UIColor.secondarySystemBackgroundColor;
    [self.imageView.heightAnchor constraintEqualToConstant:150].active = YES;
    [stack addArrangedSubview:self.imageView];
    self.framesStack = [[UIStackView alloc] init];
    self.framesStack.axis = UILayoutConstraintAxisVertical;
    self.framesStack.spacing = 8;
    [stack addArrangedSubview:self.framesStack];
    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    [stack addArrangedSubview:self.progressView];
    self.statusLabel = [[UILabel alloc] init];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    [stack addArrangedSubview:self.statusLabel];
    NSArray<NSString *> *titles = @[@"生成示例素材", @"保存图片", @"保存图片数据", @"保存图片文件", @"保存示例视频", @"视频封面", @"指定时间截图", @"批量截图", @"系统预设导出", @"自定义导出", @"取消当前操作", @"预览导出视频", @"保存导出视频"];
    for (NSUInteger i = 0; i < titles.count; i++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
        [button setTitle:titles[i] forState:UIControlStateNormal];
        button.tag = (NSInteger)i;
        [button addTarget:self action:@selector(action:) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:button];
    }
    self.statusLabel.text = error ? error.localizedDescription : @"先生成示例素材；保存时请求相册权限。";
}

- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController || self.navigationController.isBeingDismissed || self.isBeingDismissed) {
        self.leaving = YES;
        [self cancelOperations];
    }
}

- (void)dealloc
{
    [_progressTimer invalidate];
    if (_directoryURL) [[NSFileManager defaultManager] removeItemAtURL:_directoryURL error:nil];
}

- (NSURL *)newURL:(NSString *)extension
{
    return [self.directoryURL URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:extension]];
}

- (void)finish:(NSString *)message
{
    self.busy = NO;
    self.capturing = NO;
    self.exporting = NO;
    self.operationToken = nil;
    [self.progressTimer invalidate];
    self.progressTimer = nil;
    if (!self.leaving) self.statusLabel.text = message;
}

- (void)cancelOperations
{
    self.operationToken = nil;
    [self.progressTimer invalidate];
    self.progressTimer = nil;
    if (self.capturing) [self.asset ps_cancelScreenshot];
    if (self.exporting) {
        [self.asset ps_cancelAllExport];
    }
    for (UIView *view in self.framesStack.arrangedSubviews) {
        if ([view isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)view;
            if ([label.text hasSuffix:@"正在截图…"]) label.text = [label.text stringByReplacingOccurrencesOfString:@"正在截图…" withString:@"已取消"];
        }
    }
}

- (void)action:(UIButton *)button
{
    [self.view endEditing:YES];
    if (button.tag == 10) {
        if (!self.busy) return;
        BOOL wasCapturing = self.capturing;
        BOOL wasExporting = self.exporting;
        [self cancelOperations];
        if (wasCapturing) [self finish:@"截图已取消。"];
        else if (wasExporting) [self finish:@"导出已取消。"];
        else self.statusLabel.text = @"素材生成或保存会继续完成。";
        return;
    }
    if (self.busy) { self.statusLabel.text = @"请等待当前操作完成。"; return; }
    if (!self.directoryURL) { self.statusLabel.text = @"无法创建临时目录。"; return; }
    if (button.tag == 0) { [self generateSample]; return; }
    if (button.tag >= 1 && button.tag <= 4) { [self saveKind:button.tag]; return; }
    if (button.tag >= 5 && button.tag <= 9 && !self.asset) { self.statusLabel.text = @"请先生成示例素材。"; return; }
    if (button.tag >= 5 && button.tag <= 7) { [self screenshots:button.tag]; return; }
    if (button.tag == 8 || button.tag == 9) { [self exportCustom:button.tag == 9]; return; }
    if (!self.outputURL) { self.statusLabel.text = @"请先完成一次导出。"; return; }
    if (button.tag == 11) {
        AVPlayerViewController *player = [[AVPlayerViewController alloc] init];
        player.player = [AVPlayer playerWithURL:self.outputURL];
        [self presentViewController:player animated:YES completion:^{ [player.player play]; }];
    } else if (button.tag == 12) {
        [self saveKind:12];
    }
}

- (void)generateSample
{
    self.busy = YES;
    if (self.outputURL) [[NSFileManager defaultManager] removeItemAtURL:self.outputURL error:nil];
    self.outputURL = nil;
    self.progressView.progress = 0;
    self.statusLabel.text = @"正在生成示例图片和三秒视频…";
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(320, 240)];
    UIImage *sampleImage = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.systemTealColor setFill];
        UIRectFill(CGRectMake(0, 0, 320, 240));
        [@"PSPhotos 示例" drawAtPoint:CGPointMake(40, 90) withAttributes:@{NSFontAttributeName: [UIFont boldSystemFontOfSize:28], NSForegroundColorAttributeName: UIColor.whiteColor}];
    }];
    NSURL *imageURL = [self newURL:@"png"];
    NSError *error = nil;
    if (![UIImagePNGRepresentation(sampleImage) writeToURL:imageURL options:NSDataWritingAtomic error:&error]) {
        [[NSFileManager defaultManager] removeItemAtURL:imageURL error:nil];
        [self finish:error.localizedDescription];
        return;
    }
    NSURL *videoURL = [self newURL:@"mp4"];
    void (^fail)(NSString *) = ^(NSString *message) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSFileManager defaultManager] removeItemAtURL:imageURL error:nil];
            [[NSFileManager defaultManager] removeItemAtURL:videoURL error:nil];
            [self finish:message];
        });
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *writerError = nil;
        AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:videoURL fileType:AVFileTypeMPEG4 error:&writerError];
        NSDictionary *settings = @{AVVideoCodecKey: AVVideoCodecTypeH264, AVVideoWidthKey: @320, AVVideoHeightKey: @240};
        AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:settings];
        NSDictionary *attributes = @{(id)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA), (id)kCVPixelBufferWidthKey: @320, (id)kCVPixelBufferHeightKey: @240, (id)kCVPixelBufferCGImageCompatibilityKey: @YES, (id)kCVPixelBufferCGBitmapContextCompatibilityKey: @YES};
        AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:attributes];
        if (!writer || ![writer canAddInput:input]) {
            fail(writerError.localizedDescription ?: @"无法创建视频写入器。");
            return;
        }
        [writer addInput:input];
        if (![writer startWriting]) {
            fail(writer.error.localizedDescription ?: @"无法开始生成视频。");
            return;
        }
        [writer startSessionAtSourceTime:kCMTimeZero];
        dispatch_queue_t queue = dispatch_queue_create("ps.demo.writer", DISPATCH_QUEUE_SERIAL);
        __block int frame = 0;
        [input requestMediaDataWhenReadyOnQueue:queue usingBlock:^{
            while (input.readyForMoreMediaData && frame < 90) {
                CVPixelBufferRef buffer = NULL;
                CVReturn result = CVPixelBufferPoolCreatePixelBuffer(NULL, adaptor.pixelBufferPool, &buffer);
                if (result != kCVReturnSuccess || !buffer) {
                    [input markAsFinished];
                    [writer cancelWriting];
                    fail(@"无法创建视频帧。");
                    return;
                }
                CVPixelBufferLockBaseAddress(buffer, 0);
                CGColorSpaceRef colorSpace = CGColorSpaceCreateDeviceRGB();
                CGContextRef context = CGBitmapContextCreate(CVPixelBufferGetBaseAddress(buffer), 320, 240, 8, CVPixelBufferGetBytesPerRow(buffer), colorSpace, (CGBitmapInfo)kCGBitmapByteOrder32Little | (CGBitmapInfo)kCGImageAlphaPremultipliedFirst);
                CGColorSpaceRelease(colorSpace);
                if (context) {
                    CGContextSetRGBFillColor(context, (CGFloat)frame / 90.0, 0.45, 0.7, 1);
                    CGContextFillRect(context, CGRectMake(0, 0, 320, 240));
                    CGContextSetRGBFillColor(context, 1, 1, 1, 1);
                    CGContextFillEllipseInRect(context, CGRectMake(10 + frame * 3, 95, 40, 40));
                    CGContextRelease(context);
                }
                CVPixelBufferUnlockBaseAddress(buffer, 0);
                BOOL appended = context && [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(frame, 30)];
                CVPixelBufferRelease(buffer);
                if (!appended) {
                    [input markAsFinished];
                    [writer cancelWriting];
                    fail(writer.error.localizedDescription ?: @"视频帧写入失败。");
                    return;
                }
                frame++;
            }
            if (frame == 90) {
                frame++;
                [input markAsFinished];
                [writer endSessionAtSourceTime:CMTimeMake(3, 1)];
                [writer finishWritingWithCompletionHandler:^{
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (writer.status == AVAssetWriterStatusCompleted) {
                            if (self.imageURL) [[NSFileManager defaultManager] removeItemAtURL:self.imageURL error:nil];
                            if (self.videoURL) [[NSFileManager defaultManager] removeItemAtURL:self.videoURL error:nil];
                            self.sampleImage = sampleImage;
                            self.imageView.image = sampleImage;
                            self.imageURL = imageURL;
                            self.videoURL = videoURL;
                            self.asset = [AVURLAsset URLAssetWithURL:videoURL options:nil];
                            for (UIView *view in self.framesStack.arrangedSubviews) [view removeFromSuperview];
                            [self finish:@"示例素材已生成。"];
                        } else fail(writer.error.localizedDescription ?: @"视频生成失败。");
                    });
                }];
            }
        }];
    });
}

- (void)saveKind:(NSInteger)kind
{
    NSURL *url = kind == 3 ? self.imageURL : (kind == 4 ? self.videoURL : self.outputURL);
    if ((kind <= 2 && !self.sampleImage) || (kind >= 3 && !url)) { self.statusLabel.text = @"请先生成相应素材。"; return; }
    NSString *album = [self.albumField.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!album.length) album = nil;
    self.busy = YES;
    self.statusLabel.text = @"正在请求相册权限…";
    [PhotosService requestAuthorizationWithCompletion:^(PHAuthorizationStatus status) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.leaving) { [self finish:@"已离开页面。"]; return; }
            if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) {
                [self finish:@"未获得相册权限，请在设置中允许访问。"];
                return;
            }
            self.statusLabel.text = @"正在保存…";
            void (^completion)(NSError *) = ^(NSError *error) {
                dispatch_async(dispatch_get_main_queue(), ^{ [self finish:error ? error.localizedDescription : @"已保存到系统图库；指定相册不可用时可能仅保存到图库。"]; });
            };
            if (kind == 1) [PhotosService saveImage:self.sampleImage toAlbum:album completion:completion];
            else if (kind == 2) [PhotosService saveImageData:UIImagePNGRepresentation(self.sampleImage) toAlbum:album completion:completion];
            else if (kind == 3) [PhotosService saveImageWithURL:url toAlbum:album completion:completion];
            else [PhotosService saveVideoWithURL:url shouldMoveFile:NO toAlbum:album completion:completion];
        });
    }];
}

- (void)screenshots:(NSInteger)kind
{
    double seconds = 0;
    if (kind == 6) {
        NSScanner *scanner = [NSScanner scannerWithString:self.timeField.text ?: @""];
        if (![scanner scanDouble:&seconds] || !scanner.isAtEnd || !isfinite(seconds) || seconds < 0 || seconds >= 3) {
            self.statusLabel.text = @"请输入 0 到 3 之间的时间（不含 3）。";
            return;
        }
    }
    self.busy = YES;
    self.capturing = YES;
    NSObject *operationToken = [NSObject new];
    self.operationToken = operationToken;
    self.statusLabel.text = @"正在截图…";
    if (kind == 7) {
        NSArray<NSNumber *> *times = @[@0.5, @1.5, @2.5];
        for (UIView *view in self.framesStack.arrangedSubviews) [view removeFromSuperview];
        for (NSNumber *time in times) {
            UILabel *label = [[UILabel alloc] init];
            label.numberOfLines = 0;
            label.text = [NSString stringWithFormat:@"%.1f 秒：正在截图…", time.doubleValue];
            [self.framesStack addArrangedSubview:label];
            UIImageView *frameView = [[UIImageView alloc] init];
            frameView.contentMode = UIViewContentModeScaleAspectFit;
            [frameView.heightAnchor constraintEqualToConstant:150].active = YES;
            frameView.hidden = YES;
            [self.framesStack addArrangedSubview:frameView];
        }
        NSMutableArray<NSValue *> *requestedTimes = [NSMutableArray arrayWithCapacity:times.count];
        for (NSNumber *time in times) [requestedTimes addObject:[NSValue valueWithCMTime:CMTimeMakeWithSeconds(time.doubleValue, 600)]];
        __block NSUInteger completed = 0;
        __block NSUInteger failures = 0;
        [self.asset ps_screenshotsAtTimes:requestedTimes configure:^(AVAssetImageGenerator *generator) {
            generator.appliesPreferredTrackTransform = YES;
            generator.requestedTimeToleranceBefore = kCMTimeZero;
            generator.requestedTimeToleranceAfter = kCMTimeZero;
        } completionHandler:^(CMTime requestedTime, UIImage *image, NSError *error) {
            if (self.operationToken != operationToken) return;
            NSUInteger index = [requestedTimes indexOfObjectPassingTest:^BOOL(NSValue *value, NSUInteger idx, BOOL *stop) {
                return CMTimeCompare(value.CMTimeValue, requestedTime) == 0;
            }];
            if (index == NSNotFound) { [self finish:error.localizedDescription ?: @"批量截图失败。"]; return; }
            UILabel *label = (UILabel *)self.framesStack.arrangedSubviews[index * 2];
            UIImageView *frameView = (UIImageView *)self.framesStack.arrangedSubviews[index * 2 + 1];
            if (image) {
                frameView.image = image;
                frameView.hidden = NO;
                label.text = [NSString stringWithFormat:@"%.1f 秒：完成", times[index].doubleValue];
            } else {
                failures++;
                label.text = [NSString stringWithFormat:@"%.1f 秒：%@", times[index].doubleValue, error.localizedDescription ?: @"截图失败"];
            }
            completed++;
            self.statusLabel.text = [NSString stringWithFormat:@"批量截图 %lu/%lu，失败 %lu", (unsigned long)completed, (unsigned long)times.count, (unsigned long)failures];
            if (completed == times.count) [self finish:self.statusLabel.text];
        }];
    } else if (kind == 5) {
        AVAsset *asset = self.asset;
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            UIImage *image = [asset ps_coverImage];
            dispatch_async(dispatch_get_main_queue(), ^{
                if (self.operationToken != operationToken) return;
                if (image) self.imageView.image = image;
                [self finish:image ? @"截图完成。" : @"封面生成失败。"];
            });
        });
    } else {
        [self.asset ps_screenshotAtTime:CMTimeMakeWithSeconds(seconds, 600) configure:nil completionHandler:^(UIImage *image, NSError *error) {
            if (self.operationToken != operationToken) return;
            if (image) self.imageView.image = image;
            [self finish:error ? error.localizedDescription : @"截图完成。"];
        }];
    }
}

- (void)exportCustom:(BOOL)custom
{
    NSDictionary *videoSettings = custom ? [self.asset ps_defaultVideoSettings] : nil;
    if (custom && !videoSettings) {
        self.statusLabel.text = @"视频轨道信息不可用，无法导出。";
        return;
    }
    NSURL *url = [self newURL:@"mp4"];
    self.busy = YES;
    self.exporting = YES;
    NSObject *operationToken = [NSObject new];
    self.operationToken = operationToken;
    if (self.outputURL) [[NSFileManager defaultManager] removeItemAtURL:self.outputURL error:nil];
    self.outputURL = nil;
    self.progressView.progress = 0;
    self.statusLabel.text = @"正在导出…";
    if (custom) {
        [self.asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
            self.customExport = session;
            session.outputURL = url;
            session.outputFileType = AVFileTypeMPEG4;
            session.videoSettings = videoSettings;
        } completion:^(AVAssetExportSessionStatus status, NSURL *outputURL, NSError *error) {
            if (self.operationToken != operationToken) { [[NSFileManager defaultManager] removeItemAtURL:url error:nil]; return; }
            [self exportFinished:status error:error URL:outputURL ?: url];
        }];
    } else {
        [self.asset ps_exportSessionWithPreset:AVAssetExportPresetMediumQuality configure:^(AVAssetExportSession *session) {
            self.systemExport = session;
            session.outputURL = url;
            session.outputFileType = AVFileTypeMPEG4;
        } completion:^(AVAssetExportSessionStatus status, NSURL *outputURL, NSError *error) {
            if (self.operationToken != operationToken) { [[NSFileManager defaultManager] removeItemAtURL:url error:nil]; return; }
            [self exportFinished:status error:error URL:outputURL ?: url];
        }];
    }
    __weak typeof(self) weakSelf = self;
    self.progressTimer = [NSTimer scheduledTimerWithTimeInterval:0.1 repeats:YES block:^(NSTimer *timer) {
        typeof(self) self = weakSelf;
        if (!self) { [timer invalidate]; return; }
        self.progressView.progress = custom ? self.customExport.progress : self.systemExport.progress;
    }];
}

- (void)exportFinished:(AVAssetExportSessionStatus)status error:(NSError *)error URL:(NSURL *)url
{
    if (status == AVAssetExportSessionStatusCompleted) {
        self.outputURL = url;
        self.progressView.progress = 1;
        [self finish:@"导出完成，可以预览或保存。"];
    } else {
        [[NSFileManager defaultManager] removeItemAtURL:url error:nil];
        [self finish:status == AVAssetExportSessionStatusCancelled ? @"导出已取消。" : (error.localizedDescription ?: @"导出失败。")];
    }
}

@end
