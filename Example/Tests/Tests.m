//
//  PSPhotosTests.m
//  PSPhotosTests
//
//  Created by zisulu on 02/09/2020.
//  Copyright (c) 2020 zisulu. All rights reserved.
//

@import XCTest;
#import <PSPhotos/AVAsset+PSExport.h>
#import <PSPhotos/AVAssetImageGenerator+PSExtends.h>
#import <PSPhotos/AVAssetExportSession+PSExtends.h>
#import <PSPhotos/PSAVAssetExportSession+PSExtends.h>
#import <PSPhotos/PhotosService.h>
#import <PSPhotos/PHAsset+PSExtends.h>
#import <PSPhotos/PSAssetResourceExportTask.h>
#import <PSPhotos/AVAudioSession+PSExtends.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <errno.h>

static const NSInteger PSFixtureSize = 64;
static char PSMainQueueKey;

static NSDictionary *PSVideoTestSettings(CGSize size)
{
    return @{
        AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(size.width),
        AVVideoHeightKey: @(size.height),
        AVVideoScalingModeKey: AVVideoScalingModeResizeAspectFill,
        AVVideoCompressionPropertiesKey: @{
            AVVideoAverageBitRateKey: @128000,
            AVVideoAverageNonDroppableFrameRateKey: @30,
            AVVideoProfileLevelKey: AVVideoProfileLevelH264BaselineAutoLevel
        }
    };
}

@interface PSPixelBufferTestDelegate : NSObject <PSAVAssetExportSessionDelegate>
@property (nonatomic) NSUInteger count;
@property (nonatomic) CMTime firstTime;
@end

@implementation PSPixelBufferTestDelegate
- (CVPixelBufferRef)exportSession:(PSAVAssetExportSession *)session processPixelBuffer:(CVPixelBufferRef)pixelBuffer elapsedTime:(CMTime)elapsedTime
{
    if (self.count == 0) self.firstTime = elapsedTime;
    self.count++;
    return pixelBuffer;
}
@end

@interface PSVideoTestAsset : PHAsset
@end

@implementation PSVideoTestAsset
- (PHAssetMediaType)mediaType
{
    return PHAssetMediaTypeVideo;
}
@end

@interface PSAssetResourceExportTask (PSTests)
- (instancetype)initWithAsset:(PHAsset *)asset destination:(NSURL *)destination livePhoto:(BOOL)livePhoto network:(BOOL)network progress:(PSAssetResourceExportProgressHandler)progress completion:(PSAssetResourceExportCompletion)completion manager:(PHAssetResourceManager *)manager resources:(NSArray<PHAssetResource *> *)resources;
@end

@interface PSLiveTestAsset : PHAsset
@end
@implementation PSLiveTestAsset
- (PHAssetMediaType)mediaType { return PHAssetMediaTypeImage; }
- (PHAssetMediaSubtype)mediaSubtypes { return PHAssetMediaSubtypePhotoLive; }
@end

@interface PSFakeResource : NSObject
@property (nonatomic) PHAssetResourceType type;
@property (nonatomic, copy) NSString *filename;
@end
@implementation PSFakeResource
- (NSString *)originalFilename { return self.filename; }
- (NSString *)uniformTypeIdentifier { return @"public.data"; }
- (UTType *)contentType API_AVAILABLE(ios(26.0)) { return UTTypeData; }
@end

@interface PSFakeResourceManager : NSObject
@property (nonatomic, copy) void (^onRequest)(PHAssetResource *, void (^)(NSData *), void (^)(NSError *));
@property (nonatomic, copy) void (^onCancel)(PHAssetResourceDataRequestID);
@end
@implementation PSFakeResourceManager
- (PHAssetResourceDataRequestID)requestDataForAssetResource:(PHAssetResource *)resource options:(PHAssetResourceRequestOptions *)options dataReceivedHandler:(void (^)(NSData *))data completionHandler:(void (^)(NSError *))completion
{
    self.onRequest(resource, data, completion);
    return 42;
}
- (void)cancelDataRequest:(PHAssetResourceDataRequestID)requestID
{
    if (self.onCancel) self.onCancel(requestID);
}
@end

@interface Tests : XCTestCase

@end

@implementation Tests

- (NSURL *)resourceTestDirectory
{
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSError *error = nil;
    XCTAssertTrue([[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&error], @"%@", error);
    [self addTeardownBlock:^{ [[NSFileManager defaultManager] removeItemAtURL:directory error:NULL]; }];
    return directory;
}

- (PSFakeResource *)resourceWithType:(PHAssetResourceType)type name:(NSString *)name
{
    PSFakeResource *resource = [PSFakeResource new];
    resource.type = type;
    resource.filename = name;
    return resource;
}

- (void)testResourceExportWritesAllChunksAndIgnoresLateCallbacks
{
    NSURL *directory = [self resourceTestDirectory];
    NSURL *output = [directory URLByAppendingPathComponent:@"video.mov"];
    PSFakeResource *resource = [self resourceWithType:PHAssetResourceTypeVideo name:@"original.mov"];
    PSFakeResourceManager *manager = [PSFakeResourceManager new];
    const uint8_t bytes[] = {0x00, 0x01, 0xff, 0x42};
    NSData *first = [NSData dataWithBytes:bytes length:sizeof(bytes)];
    NSData *second = [@"second chunk" dataUsingEncoding:NSUTF8StringEncoding];
    XCTestExpectation *completed = [self expectationWithDescription:@"Export complete"];
    completed.assertForOverFulfill = YES;
    __block void (^lateData)(NSData *);
    __block void (^lateCompletion)(NSError *);
    manager.onRequest = ^(PHAssetResource *item, void (^data)(NSData *), void (^finish)(NSError *)) {
        data(first);
        data(second);
        lateData = data;
        lateCompletion = finish;
        finish(nil);
    };
    __block NSUInteger calls = 0;
    PSAssetResourceExportTask *task = [[PSAssetResourceExportTask alloc] initWithAsset:[PSVideoTestAsset new] destination:output livePhoto:NO network:NO progress:nil completion:^(NSArray<PSAssetResourceExportResult *> *results, NSError *error) {
        calls++;
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertNil(error);
        XCTAssertEqual(results.count, 1u);
        XCTAssertEqualObjects(results.firstObject.fileURL, output);
        [completed fulfill];
    } manager:(id)manager resources:@[(id)resource]];
    [self waitForExpectations:@[completed] timeout:5];
    lateData([@"late" dataUsingEncoding:NSUTF8StringEncoding]);
    lateCompletion(nil);
    lateCompletion([NSError errorWithDomain:@"late" code:1 userInfo:nil]);
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    XCTestExpectation *drained = [self expectationWithDescription:@"Main queue drained"];
    dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
    [self waitForExpectations:@[drained] timeout:5];
    NSMutableData *expected = [first mutableCopy];
    [expected appendData:second];
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:output], expected);
    XCTAssertEqual(calls, 1u);
    XCTAssertEqualObjects([[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory.path error:NULL], (@[@"video.mov"]));
}

- (void)testLiveResourceSecondFailureCleansAllTemporaryFiles
{
    NSURL *directory = [self resourceTestDirectory];
    NSURL *output = [directory URLByAppendingPathComponent:@"live" isDirectory:YES];
    PSFakeResource *photo = [self resourceWithType:PHAssetResourceTypePhoto name:@"photo.jpg"];
    PSFakeResource *video = [self resourceWithType:PHAssetResourceTypePairedVideo name:@"video.mov"];
    PSFakeResourceManager *manager = [PSFakeResourceManager new];
    NSError *failure = [NSError errorWithDomain:@"fixture" code:17 userInfo:nil];
    __block NSUInteger requests = 0;
    manager.onRequest = ^(PHAssetResource *item, void (^data)(NSData *), void (^finish)(NSError *)) {
        requests++;
        data([@"partial" dataUsingEncoding:NSUTF8StringEncoding]);
        finish(requests == 2 ? failure : nil);
    };
    XCTestExpectation *completed = [self expectationWithDescription:@"Second resource failed"];
    PSAssetResourceExportTask *task = [[PSAssetResourceExportTask alloc] initWithAsset:[PSLiveTestAsset new] destination:output livePhoto:YES network:NO progress:nil completion:^(NSArray *results, NSError *error) {
        XCTAssertNil(results);
        XCTAssertEqualObjects(error, failure);
        [completed fulfill];
    } manager:(id)manager resources:@[(id)photo, (id)video]];
    XCTAssertNotNil(task);
    [self waitForExpectations:@[completed] timeout:5];
    XCTAssertEqual(requests, 2u);
    XCTAssertEqual([[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory.path error:NULL].count, 0u);
}

- (void)testResourceExportDoesNotReplaceExistingDestination
{
    NSURL *directory = [self resourceTestDirectory];
    NSURL *output = [directory URLByAppendingPathComponent:@"video.mov"];
    NSData *original = [@"existing" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([original writeToURL:output atomically:YES]);
    PSFakeResourceManager *manager = [PSFakeResourceManager new];
    manager.onRequest = ^(PHAssetResource *item, void (^data)(NSData *), void (^finish)(NSError *)) {
        data([@"replacement" dataUsingEncoding:NSUTF8StringEncoding]);
        finish(nil);
    };
    XCTestExpectation *completed = [self expectationWithDescription:@"Existing destination protected"];
    PSAssetResourceExportTask *task = [[PSAssetResourceExportTask alloc] initWithAsset:[PSVideoTestAsset new] destination:output livePhoto:NO network:NO progress:nil completion:^(NSArray *results, NSError *error) {
        XCTAssertNil(results);
        XCTAssertEqualObjects(error.domain, NSPOSIXErrorDomain);
        XCTAssertEqual(error.code, EEXIST);
        [completed fulfill];
    } manager:(id)manager resources:@[(id)[self resourceWithType:PHAssetResourceTypeVideo name:@"source.mov"]]];
    XCTAssertNotNil(task);
    [self waitForExpectations:@[completed] timeout:5];
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:output], original);
    XCTAssertEqualObjects([[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory.path error:NULL], (@[@"video.mov"]));
}

- (void)testResourceCancellationDuringRequestStartAndLateCallbacks
{
    NSURL *directory = [self resourceTestDirectory];
    NSURL *output = [directory URLByAppendingPathComponent:@"video.mov"];
    PSFakeResourceManager *manager = [PSFakeResourceManager new];
    XCTestExpectation *started = [self expectationWithDescription:@"Request entered"];
    XCTestExpectation *cancelled = [self expectationWithDescription:@"Photos request cancelled"];
    XCTestExpectation *completed = [self expectationWithDescription:@"Task cancelled"];
    completed.assertForOverFulfill = YES;
    cancelled.assertForOverFulfill = YES;
    dispatch_semaphore_t releaseRequest = dispatch_semaphore_create(0);
    __block void (^lateData)(NSData *);
    __block void (^lateCompletion)(NSError *);
    manager.onRequest = ^(PHAssetResource *item, void (^data)(NSData *), void (^finish)(NSError *)) {
        lateData = data;
        lateCompletion = finish;
        data([@"partial" dataUsingEncoding:NSUTF8StringEncoding]);
        [started fulfill];
        dispatch_semaphore_wait(releaseRequest, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC));
    };
    manager.onCancel = ^(PHAssetResourceDataRequestID requestID) {
        XCTAssertEqual(requestID, 42);
        [cancelled fulfill];
    };
    __block NSUInteger calls = 0;
    PSAssetResourceExportTask *task = [[PSAssetResourceExportTask alloc] initWithAsset:[PSVideoTestAsset new] destination:output livePhoto:NO network:NO progress:nil completion:^(NSArray *results, NSError *error) {
        calls++;
        XCTAssertNil(results);
        XCTAssertEqualObjects(error.domain, PSAssetResourceExportErrorDomain);
        XCTAssertEqual(error.code, PSAssetResourceExportErrorCancelled);
        [completed fulfill];
    } manager:(id)manager resources:@[(id)[self resourceWithType:PHAssetResourceTypeVideo name:@"source.mov"]]];
    [self waitForExpectations:@[started] timeout:5];
    [task cancel];
    [task cancel];
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    dispatch_semaphore_signal(releaseRequest);
    [self waitForExpectations:@[completed, cancelled] timeout:5];
    lateData([@"late" dataUsingEncoding:NSUTF8StringEncoding]);
    lateCompletion(nil);
    [task cancel];
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    XCTestExpectation *drained = [self expectationWithDescription:@"Main queue drained"];
    dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
    [self waitForExpectations:@[drained] timeout:5];
    XCTAssertEqual(calls, 1u);
    XCTAssertEqual([[NSFileManager defaultManager] contentsOfDirectoryAtPath:directory.path error:NULL].count, 0u);
}

- (NSURL *)temporaryMovieURL
{
    NSString *filename = [NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mov"];
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:filename]];
    [self addTeardownBlock:^{
        [[NSFileManager defaultManager] removeItemAtURL:url error:NULL];
    }];
    return url;
}

- (AVURLAsset *)makeVideoFixture
{
    NSURL *url = [self temporaryMovieURL];
    NSError *error = nil;
    AVAssetWriter *writer = [AVAssetWriter assetWriterWithURL:url fileType:AVFileTypeQuickTimeMovie error:&error];
    XCTAssertNotNil(writer, @"%@", error);
    if (!writer) {
        return nil;
    }

    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo outputSettings:@{
        AVVideoCodecKey: AVVideoCodecTypeH264,
        AVVideoWidthKey: @(PSFixtureSize),
        AVVideoHeightKey: @(PSFixtureSize)
    }];
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
            (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (__bridge NSString *)kCVPixelBufferWidthKey: @(PSFixtureSize),
            (__bridge NSString *)kCVPixelBufferHeightKey: @(PSFixtureSize)
        }];
    [writer addInput:input];
    BOOL started = [writer startWriting];
    XCTAssertTrue(started, @"%@", writer.error);
    if (!started) {
        return nil;
    }
    [writer startSessionAtSourceTime:kCMTimeZero];

    XCTestExpectation *written = [self expectationWithDescription:@"Fixture written"];
    dispatch_queue_t queue = dispatch_queue_create("PSPhotos.Tests.FixtureWriter", DISPATCH_QUEUE_SERIAL);
    __block int64_t frame = 0;
    __block BOOL stopped = NO;
    __block BOOL waiting = YES;
    void (^finishWaiting)(void) = ^{
        @synchronized (written) {
            if (waiting) {
                waiting = NO;
                [written fulfill];
            }
        }
    };
    [input requestMediaDataWhenReadyOnQueue:queue usingBlock:^{
        if (stopped) return;
        while (input.readyForMoreMediaData && frame < 60) {
            CVPixelBufferRef buffer = NULL;
            CVReturn result = CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, adaptor.pixelBufferPool, &buffer);
            if (result != kCVReturnSuccess) {
                XCTFail(@"Could not allocate fixture frame: %d", result);
                [writer cancelWriting];
                finishWaiting();
                return;
            }
            CVPixelBufferLockBaseAddress(buffer, 0);
            memset(CVPixelBufferGetBaseAddress(buffer), frame < 30 ? 0x20 : 0xe0, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer));
            CVPixelBufferUnlockBaseAddress(buffer, 0);
            BOOL appended = [adaptor appendPixelBuffer:buffer withPresentationTime:CMTimeMake(frame, 30)];
            CVPixelBufferRelease(buffer);
            if (!appended) {
                XCTFail(@"Could not append fixture frame: %@", writer.error);
                [writer cancelWriting];
                finishWaiting();
                return;
            }
            frame++;
        }
        if (frame == 60) {
            [writer endSessionAtSourceTime:CMTimeMake(60, 30)];
            [input markAsFinished];
            [writer finishWritingWithCompletionHandler:^{
                finishWaiting();
            }];
        }
    }];
    XCTWaiterResult result = [XCTWaiter waitForExpectations:@[written] timeout:10];
    if (result != XCTWaiterResultCompleted) {
        @synchronized (written) {
            waiting = NO;
        }
        dispatch_sync(queue, ^{
            stopped = YES;
            if (writer.status == AVAssetWriterStatusWriting) {
                [writer cancelWriting];
            }
        });
        XCTFail(@"Fixture writer did not finish within 10 seconds (wait result: %ld, status: %ld, error: %@)", (long)result, (long)writer.status, writer.error);
        return nil;
    }
    XCTAssertEqual(writer.status, AVAssetWriterStatusCompleted, @"%@", writer.error);
    if (writer.status != AVAssetWriterStatusCompleted) return nil;
    return [AVURLAsset URLAssetWithURL:url options:nil];
}

- (void)testVideoSettingsAndCompressedExport
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;

    NSDictionary *high = [asset ps_defaultVideoSettings];
    NSDictionary *highCompression = high[AVVideoCompressionPropertiesKey];
    XCTAssertNotNil(high);
    XCTAssertEqualObjects(high[AVVideoCodecKey], AVVideoCodecTypeH264);
    XCTAssertEqualWithAccuracy([high[AVVideoWidthKey] doubleValue], PSFixtureSize, 0.01);
    XCTAssertEqualWithAccuracy([high[AVVideoHeightKey] doubleValue], PSFixtureSize, 0.01);
    XCTAssertEqualWithAccuracy([highCompression[AVVideoAverageNonDroppableFrameRateKey] doubleValue], 30, 0.01);
    NSString *profile = highCompression[AVVideoProfileLevelKey];
    XCTAssertTrue([profile isEqualToString:AVVideoProfileLevelH264MainAutoLevel] ||
                  [profile isEqualToString:AVVideoProfileLevelH264HighAutoLevel], @"Unexpected profile: %@", profile);

    NSDictionary *compressed = [asset ps_defaultVideoCompressSettings:1.0];
    NSDictionary *properties = compressed[AVVideoCompressionPropertiesKey];
    XCTAssertNotNil(compressed);
    XCTAssertEqualObjects(compressed[AVVideoCodecKey], AVVideoCodecTypeH264);
    XCTAssertGreaterThan([compressed[AVVideoWidthKey] integerValue], 0);
    XCTAssertGreaterThan([compressed[AVVideoHeightKey] integerValue], 0);
    XCTAssertLessThanOrEqual(MAX([compressed[AVVideoWidthKey] integerValue], [compressed[AVVideoHeightKey] integerValue]), 960);
    XCTAssertGreaterThan([properties[AVVideoAverageBitRateKey] doubleValue], 0);
    XCTAssertGreaterThan([properties[AVVideoAverageNonDroppableFrameRateKey] doubleValue], 0);
    XCTAssertLessThanOrEqual([properties[AVVideoAverageNonDroppableFrameRateKey] doubleValue], 30);
    XCTAssertNil([[AVMutableComposition composition] ps_defaultVideoCompressSettings:1.0]);
    XCTAssertNil([asset ps_defaultVideoCompressSettings:0]);
    XCTAssertNil([asset ps_defaultVideoCompressSettings:NAN]);
    NSDictionary *higherRate = [asset ps_defaultVideoCompressSettings:1000.0];
    XCTAssertGreaterThan([higherRate[AVVideoCompressionPropertiesKey][AVVideoAverageBitRateKey] doubleValue],
                         [properties[AVVideoAverageBitRateKey] doubleValue]);
    if (!compressed) return;

    NSURL *outputURL = [self temporaryMovieURL];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeQuickTimeMovie;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    session.videoSettings = compressed;
    XCTestExpectation *exported = [self expectationWithDescription:@"Compressed video exported"];
    [session exportAsynchronouslyWithCompletionHandler:^{
        XCTAssertEqual(session.status, AVAssetExportSessionStatusCompleted, @"%@", session.error);
        XCTAssertNil(session.error);
        [exported fulfill];
    }];
    [self waitForExpectations:@[exported] timeout:10];
    if (session.status != AVAssetExportSessionStatusCompleted) {
        [session cancelExport];
        return;
    }
    NSNumber *outputSize = nil;
    XCTAssertTrue([outputURL getResourceValue:&outputSize forKey:NSURLFileSizeKey error:NULL]);
    XCTAssertGreaterThan(outputSize.unsignedLongLongValue, 1ull);
    AVURLAsset *output = [AVURLAsset URLAssetWithURL:outputURL options:nil];
    XCTestExpectation *loaded = [self expectationWithDescription:@"Compressed video track loaded"];
    [output loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqual(tracks.count, 1u);
        [loaded fulfill];
    }];
    [self waitForExpectations:@[loaded] timeout:10];
}

- (void)testSingleFrameRequestsCompleteOnceOnMainQueue
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Single frame requests completed"];
    [asset ps_coverImageWithCompletion:^(UIImage *image, NSError *error) {
        XCTAssertNil(error);
        XCTAssertNotNil(image);
        [asset ps_screenshotAtTime:CMTimeMake(1, 2) completion:^(UIImage *screenshot, NSError *screenshotError) {
            XCTAssertNil(screenshotError);
            XCTAssertNotNil(screenshot);
            [completed fulfill];
        }];
    }];
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testSingleScreenshotImmediateAssetCancellationCompletesOnceOnMainQueue
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Screenshot cancelled"];
    XCTestExpectation *duplicate = [self expectationWithDescription:@"Unexpected screenshot completion"];
    duplicate.inverted = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        __block BOOL called = NO;
        [asset ps_screenshotAtTime:kCMTimeZero completion:^(UIImage *image, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            if (called) {
                [duplicate fulfill];
                return;
            }
            called = YES;
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [completed fulfill];
        }];
        [asset ps_cancelImageGeneration];
        [asset ps_cancelImageGeneration];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
    [self waitForExpectations:@[duplicate] timeout:0.25];
}

- (unsigned char)brightnessOfImage:(UIImage *)image
{
    unsigned char pixel[4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(pixel, 1, 1, 8, 4, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
    CGContextDrawImage(context, CGRectMake(0, 0, 1, 1), image.CGImage);
    CGContextRelease(context);
    CGColorSpaceRelease(space);
    return pixel[0];
}

- (void)testSizedImagesAndOrderedThumbnails
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *cover = [self expectationWithDescription:@"Sized cover"];
    XCTestExpectation *frame = [self expectationWithDescription:@"Sized screenshot"];
    XCTestExpectation *batch = [self expectationWithDescription:@"Ordered thumbnails"];
    [asset ps_coverImageWithMaximumSize:CGSizeMake(24, 24) completion:^(UIImage *image, NSError *error) {
        XCTAssertNil(error);
        XCTAssertNotNil(image);
        XCTAssertLessThanOrEqual(CGImageGetWidth(image.CGImage), 24u);
        [cover fulfill];
        [asset ps_screenshotAtTime:CMTimeMake(1, 2) maximumSize:CGSizeMake(16, 16) completion:^(UIImage *image, NSError *error) {
            XCTAssertNil(error);
            XCTAssertNotNil(image);
            XCTAssertLessThanOrEqual(CGImageGetWidth(image.CGImage), 16u);
            [frame fulfill];
            [asset ps_thumbnailsInTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(2, 1)) count:2 maximumSize:CGSizeMake(20, 20) completion:^(NSArray<UIImage *> *images, NSError *error) {
                XCTAssertTrue(NSThread.isMainThread);
                XCTAssertNil(error);
                XCTAssertEqual(images.count, 2u);
                if (images.count == 2) {
                    XCTAssertLessThanOrEqual(CGImageGetWidth(images[0].CGImage), 20u);
                    XCTAssertLessThanOrEqual(CGImageGetHeight(images[1].CGImage), 20u);
                    XCTAssertLessThan([self brightnessOfImage:images[0]], [self brightnessOfImage:images[1]]);
                }
                [batch fulfill];
            }];
        }];
    }];
    [self waitForExpectations:@[cover, frame, batch] timeout:10];
}

- (void)testThumbnailValidationAndCancellation
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSArray<NSValue *> *ranges = @[[NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, kCMTimeZero)],
                        [NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(3, 1))],
                        [NSValue valueWithCMTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(1, 1))]];
    for (NSUInteger i = 0; i < ranges.count; i++) {
        XCTestExpectation *invalid = [self expectationWithDescription:@"Invalid range"];
        [asset ps_thumbnailsInTimeRange:[ranges[i] CMTimeRangeValue] count:i == 2 ? 0 : 2 maximumSize:CGSizeZero completion:^(NSArray *images, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(images);
            XCTAssertNotNil(error);
            [invalid fulfill];
        }];
        [self waitForExpectations:@[invalid] timeout:10];
    }
    XCTestExpectation *invalid = [self expectationWithDescription:@"Invalid size"];
    [asset ps_coverImageWithMaximumSize:CGSizeMake(-1, 10) completion:^(UIImage *image, NSError *error) {
        XCTAssertNil(image);
        XCTAssertNotNil(error);
        [invalid fulfill];
    }];
    [self waitForExpectations:@[invalid] timeout:10];
    XCTestExpectation *cancelled = [self expectationWithDescription:@"Cancelled once"];
    cancelled.assertForOverFulfill = YES;
    [asset ps_thumbnailsInTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(2, 1)) count:20 maximumSize:CGSizeZero completion:^(NSArray *images, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertNil(images);
        XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
        XCTAssertEqual(error.code, NSUserCancelledError);
        [cancelled fulfill];
    }];
    [asset ps_cancelImageGeneration];
    [asset ps_cancelImageGeneration];
    [self waitForExpectations:@[cancelled] timeout:10];
}

- (void)testThumbnailReducibleTimeScaleAndCompletionRelease
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Reducible time scale"];
    __weak NSObject *weakMarker;
    @autoreleasepool {
        NSObject *marker = [NSObject new];
        weakMarker = marker;
        [asset ps_thumbnailsInTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(2000000000, 1000000000)) count:2 maximumSize:CGSizeZero completion:^(NSArray<UIImage *> *images, NSError *error) {
            XCTAssertNotNil(marker);
            XCTAssertNil(error);
            XCTAssertEqual(images.count, 2u);
            [completed fulfill];
        }];
    }
    [self waitForExpectations:@[completed] timeout:10];
    XCTestExpectation *drained = [self expectationWithDescription:@"Completion released"];
    dispatch_async(dispatch_get_main_queue(), ^{ [drained fulfill]; });
    [self waitForExpectations:@[drained] timeout:5];
    XCTAssertNil(weakMarker);
}

- (void)testOneSecondAssetCoverUsesFirstFrame
{
    AVURLAsset *source = [self makeVideoFixture];
    if (!source) return;
    AVMutableComposition *asset = [AVMutableComposition composition];
    NSError *insertError = nil;
    XCTAssertTrue([asset insertTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(1, 1)) ofAsset:source atTime:kCMTimeZero error:&insertError], @"%@", insertError);
    XCTestExpectation *completed = [self expectationWithDescription:@"One second cover"];
    [asset ps_coverImageWithCompletion:^(UIImage *image, NSError *error) {
        XCTAssertNil(error);
        XCTAssertNotNil(image);
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testBackgroundCancellationWinsQueuedValidation
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Cancellation wins"];
    completed.expectedFulfillmentCount = 2;
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [asset ps_coverImageWithMaximumSize:CGSizeMake(-1, 1) completion:^(UIImage *image, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [completed fulfill];
        }];
        [asset ps_thumbnailsInTimeRange:kCMTimeRangeInvalid count:0 maximumSize:CGSizeZero completion:^(NSArray<UIImage *> *images, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(images);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [completed fulfill];
        }];
        dispatch_semaphore_t cancelled = dispatch_semaphore_create(0);
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
            [asset ps_cancelImageGeneration];
            [asset ps_cancelImageGeneration];
            dispatch_semaphore_signal(cancelled);
        });
        XCTAssertEqual(dispatch_semaphore_wait(cancelled, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC)), 0L);
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testThumbnailCancellationDuringPreparationCompletesOnceOnMainQueue
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Thumbnail preparation cancelled"];
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        [asset ps_thumbnailsInTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(2, 1)) count:20 maximumSize:CGSizeZero completion:^(NSArray<UIImage *> *images, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(images);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [completed fulfill];
        }];
        [asset ps_cancelImageGeneration];
        [asset ps_cancelImageGeneration];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testImageRequestsCompleteWithoutHoldingRequest
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *cover = [self expectationWithDescription:@"Unheld cover request completes"];
    XCTestExpectation *batch = [self expectationWithDescription:@"Unheld batch request completes"];
    cover.assertForOverFulfill = YES;
    batch.assertForOverFulfill = YES;
    @autoreleasepool {
        [asset ps_coverImageWithCompletion:^(UIImage *image, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNotNil(image);
            XCTAssertNil(error);
            [cover fulfill];
            [asset ps_generateImagesWithTimes:@[[NSValue valueWithCMTime:kCMTimeZero]] configure:nil success:^(AVAssetImageGenerator *generator, UIImage *image) {
                XCTAssertTrue(NSThread.isMainThread);
                XCTAssertNotNil(image);
                [batch fulfill];
            } failure:^(AVAssetImageGenerator *generator, NSError *error) {
                XCTFail(@"Unheld batch failed: %@", error);
                [batch fulfill];
            }];
        }];
    }
    [self waitForExpectations:@[cover, batch] timeout:10];
}

- (void)testGeneratorCategoryConfiguresAsynchronouslyAndEmptyTimesFail
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[self temporaryMovieURL] options:nil];
    XCTestExpectation *completed = [self expectationWithDescription:@"Generator category empty batch fails"];
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        __block AVAssetImageGenerator *configured = nil;
        [AVAssetImageGenerator ps_generateImagesWithAsset:asset requestedTimes:@[] configure:^(AVAssetImageGenerator *generator) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(configured);
            configured = generator;
            generator.appliesPreferredTrackTransform = YES;
        } success:^(AVAssetImageGenerator *generator, UIImage *image) {
            XCTFail(@"Empty batch succeeded");
            [completed fulfill];
        } failure:^(AVAssetImageGenerator *generator, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(generator, configured);
            XCTAssertTrue(generator.appliesPreferredTrackTransform);
            XCTAssertEqualObjects(error.domain, NSPOSIXErrorDomain);
            XCTAssertEqual(error.code, EINVAL);
            [completed fulfill];
        }];
        XCTAssertNil(configured);
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:5];
}

- (void)testGeneratorCategoryCancellationDuringConfigurationSuppressesCallbacks
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[self temporaryMovieURL] options:nil];
    XCTestExpectation *configured = [self expectationWithDescription:@"Both batches cancelled during configuration"];
    configured.expectedFulfillmentCount = 2;
    XCTestExpectation *callback = [self expectationWithDescription:@"Cancelled batch must not call back"];
    callback.inverted = YES;
    for (NSArray<NSValue *> *times in @[@[], @[[NSValue valueWithCMTime:kCMTimeZero]]]) {
        [AVAssetImageGenerator ps_generateImagesWithAsset:asset requestedTimes:times configure:^(AVAssetImageGenerator *generator) {
            XCTAssertTrue(NSThread.isMainThread);
            [generator cancelAllCGImageGeneration];
            [configured fulfill];
        } success:^(AVAssetImageGenerator *generator, UIImage *image) {
            [callback fulfill];
        } failure:^(AVAssetImageGenerator *generator, NSError *error) {
            [callback fulfill];
        }];
    }
    [self waitForExpectations:@[configured] timeout:5];
    [self waitForExpectations:@[callback] timeout:0.5];
}

- (void)testGeneratorCategoryProducesFrame
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Generator category frame"];
    completed.assertForOverFulfill = YES;
    __block AVAssetImageGenerator *configured = nil;
    [AVAssetImageGenerator ps_generateImagesWithAsset:asset requestedTimes:@[[NSValue valueWithCMTime:kCMTimeZero]] configure:^(AVAssetImageGenerator *generator) {
        XCTAssertTrue(NSThread.isMainThread);
        configured = generator;
        generator.maximumSize = CGSizeMake(24, 24);
    } success:^(AVAssetImageGenerator *generator, UIImage *image) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertEqual(generator, configured);
        XCTAssertNotNil(image);
        if (image) XCTAssertLessThanOrEqual(CGImageGetWidth(image.CGImage), 24u);
        [completed fulfill];
    } failure:^(AVAssetImageGenerator *generator, NSError *error) {
        XCTFail(@"Frame failed: %@", error);
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testBatchConfigurationIsSynchronousAndResultsAreAsynchronous
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Empty batch fails asynchronously"];
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        __block AVAssetImageGenerator *configured = nil;
        [asset ps_generateImagesWithTimes:@[] configure:^(AVAssetImageGenerator *value) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertFalse(returned);
            configured = value;
            value.appliesPreferredTrackTransform = YES;
        } success:^(AVAssetImageGenerator *value, UIImage *image) {
            XCTFail(@"Empty batch succeeded");
            [completed fulfill];
        } failure:^(AVAssetImageGenerator *value, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(value, configured);
            XCTAssertNotNil(error);
            [completed fulfill];
        }];
        XCTAssertNotNil(configured);
        XCTAssertTrue(configured.appliesPreferredTrackTransform);
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testBatchConfigurationRunsSynchronouslyOnBackgroundCallingThread
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[self temporaryMovieURL] options:nil];
    XCTestExpectation *submitted = [self expectationWithDescription:@"Background batch submitted"];
    XCTestExpectation *completed = [self expectationWithDescription:@"Empty batch fails on main"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        NSThread *callingThread = NSThread.currentThread;
        __block AVAssetImageGenerator *configured = nil;
        [asset ps_generateImagesWithTimes:@[] configure:^(AVAssetImageGenerator *value) {
            XCTAssertEqual(NSThread.currentThread, callingThread);
            XCTAssertFalse(NSThread.isMainThread);
            configured = value;
        } success:^(AVAssetImageGenerator *value, UIImage *image) {
            XCTFail(@"Empty batch succeeded");
            [completed fulfill];
        } failure:^(AVAssetImageGenerator *value, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNotNil(error);
            [completed fulfill];
        }];
        XCTAssertNotNil(configured);
        [submitted fulfill];
    });
    [self waitForExpectations:@[submitted, completed] timeout:10];
}

- (void)testNewImageRequestCancelsPreviousAndOldCompletionDoesNotClearNewRequest
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *old = [self expectationWithDescription:@"Old cover cancelled"];
    XCTestExpectation *new = [self expectationWithDescription:@"New thumbnails cancelled"];
    old.assertForOverFulfill = YES;
    new.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [asset ps_coverImageWithCompletion:^(UIImage *image, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [asset ps_cancelImageGeneration];
            [old fulfill];
        }];
        [asset ps_thumbnailsInTimeRange:CMTimeRangeMake(kCMTimeZero, CMTimeMake(2, 1)) count:20 maximumSize:CGSizeZero completion:^(NSArray<UIImage *> *images, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(images);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [new fulfill];
        }];
    });
    [self waitForExpectations:@[old, new] timeout:10];
}

- (void)testBatchReplacesSingleScreenshot
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *old = [self expectationWithDescription:@"Screenshot replaced"];
    XCTestExpectation *batch = [self expectationWithDescription:@"Replacement batch succeeded"];
    old.assertForOverFulfill = YES;
    batch.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [asset ps_screenshotAtTime:kCMTimeZero completion:^(UIImage *image, NSError *error) {
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [old fulfill];
        }];
        [asset ps_generateImagesWithTimes:@[[NSValue valueWithCMTime:kCMTimeZero]] configure:nil success:^(AVAssetImageGenerator *generator, UIImage *image) {
            XCTAssertNotNil(image);
            [batch fulfill];
        } failure:^(AVAssetImageGenerator *generator, NSError *error) {
            XCTFail(@"Replacement batch failed: %@", error);
            [batch fulfill];
        }];
    });
    [self waitForExpectations:@[old, batch] timeout:10];
}

- (void)testInvalidSingleFrameTimeCompletesAsynchronously
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Invalid time callback"];
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        [asset ps_screenshotAtTime:kCMTimeInvalid completion:^(UIImage *image, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(image);
            XCTAssertNotNil(error);
            [completed fulfill];
        }];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testMigratedPhotoSelectorsAreAvailable
{
    NSArray<NSString *> *serviceSelectors = @[
        NSStringFromSelector(@selector(requestAuthorizationWithCompletion:)),
        NSStringFromSelector(@selector(saveImage:toAlbum:completion:)),
        NSStringFromSelector(@selector(saveImageData:isGIF:toAlbum:completion:)),
        NSStringFromSelector(@selector(saveImageWithURL:toAlbum:completion:)),
        NSStringFromSelector(@selector(saveVideoWithURL:completion:)),
        NSStringFromSelector(@selector(saveVideoWithURL:toAlbum:completion:)),
        NSStringFromSelector(@selector(saveVideoWithURL:shouldMoveFile:toAlbum:completion:))
    ];
    for (NSString *name in serviceSelectors) {
        XCTAssertTrue([PhotosService respondsToSelector:NSSelectorFromString(name)], @"%@", name);
    }
    NSArray<NSString *> *assetSelectors = @[
        NSStringFromSelector(@selector(ps_requestLocalAvailabilityWithCompletion:)),
        NSStringFromSelector(@selector(ps_requestImageDataWithOptions:resultHandler:)),
        NSStringFromSelector(@selector(ps_requestImageWithSize:progressHandler:resultHandler:)),
        NSStringFromSelector(@selector(ps_requestImageDataWithProgressHandler:resultHandler:)),
        NSStringFromSelector(@selector(ps_exportImageDataToURL:progressHandler:completion:))
    ];
    for (NSString *name in assetSelectors) {
        XCTAssertTrue([PHAsset instancesRespondToSelector:NSSelectorFromString(name)], @"%@", name);
    }
    for (NSString *name in @[@"ps_requestImageWithOptions:targetSize:contentMode:resultHandler:",
                             @"ps_requestLivePhotoWithOptions:targetSize:contentMode:resultHandler:",
                             @"ps_requestPlayerItemWithProgressHandler:resultHandler:",
                             @"ps_requestVideoAssetWithProgressHandler:resultHandler:"]) {
        XCTAssertFalse([PHAsset instancesRespondToSelector:NSSelectorFromString(name)], @"%@", name);
    }
    XCTAssertTrue([PHImageManager instancesRespondToSelector:@selector(requestAVAssetForVideo:options:resultHandler:)]);
    XCTAssertTrue([AVAsset instancesRespondToSelector:@selector(ps_exportSessionWithPreset:configure:completion:)]);
    XCTAssertTrue([AVAsset instancesRespondToSelector:@selector(ps_exportSessionWithConfiguration:completion:)]);
    XCTAssertTrue([AVAssetExportSession respondsToSelector:@selector(ps_exportAsset:presetName:configure:success:failure:)]);
    XCTAssertTrue([PSAVAssetExportSession respondsToSelector:@selector(ps_exportAsset:configure:success:failure:)]);
}

- (void)checkResourceExportWithAsset:(PHAsset *)asset destination:(NSURL *)destination livePhoto:(BOOL)livePhoto cancel:(BOOL)cancel expectedError:(PSAssetResourceExportErrorCode)expectedError
{
    dispatch_queue_set_specific(dispatch_get_main_queue(), &PSMainQueueKey, &PSMainQueueKey, NULL);
    XCTestExpectation *completed = [self expectationWithDescription:@"Resource export completed"];
    XCTestExpectation *duplicate = [self expectationWithDescription:@"Unexpected resource export completion"];
    duplicate.inverted = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        __block BOOL called = NO;
        PSAssetResourceExportCompletion completion = ^(NSArray<PSAssetResourceExportResult *> *results, NSError *error) {
            XCTAssertTrue(dispatch_get_specific(&PSMainQueueKey) == &PSMainQueueKey);
            XCTAssertTrue(returned, @"Completion must be asynchronous");
            if (called) {
                [duplicate fulfill];
                return;
            }
            called = YES;
            XCTAssertNil(results);
            XCTAssertEqualObjects(error.domain, PSAssetResourceExportErrorDomain);
            XCTAssertTrue(error.code == expectedError || (cancel && error.code == PSAssetResourceExportErrorCancelled), @"%@", error);
            [completed fulfill];
        };
        PSAssetResourceExportTask *task = livePhoto
            ? [PSAssetResourceExportTask exportOriginalLivePhotoForAsset:asset toDirectoryURL:destination networkAccessAllowed:NO progressHandler:nil completion:completion]
            : [PSAssetResourceExportTask exportOriginalVideoForAsset:asset toURL:destination networkAccessAllowed:NO progressHandler:nil completion:completion];
        XCTAssertNotNil(task);
        if (cancel) {
            [task cancel];
            [task cancel];
        }
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:5];
    [self waitForExpectations:@[duplicate] timeout:0.25];
    dispatch_queue_set_specific(dispatch_get_main_queue(), &PSMainQueueKey, NULL, NULL);
}

- (void)testResourceExportRejectsInvalidDestinations
{
    PHAsset *asset = [PSVideoTestAsset new];
    [self checkResourceExportWithAsset:asset destination:[NSURL URLWithString:@"https://example.com/video.mov"] livePhoto:NO cancel:NO expectedError:PSAssetResourceExportErrorInvalidDestination];
    [self checkResourceExportWithAsset:asset destination:[NSURL fileURLWithPath:@"/"] livePhoto:NO cancel:NO expectedError:PSAssetResourceExportErrorInvalidDestination];
}

- (void)testResourceExportRejectsWrongAssetTypesWithoutChangingExistingFile
{
    NSURL *destination = [self temporaryMovieURL];
    NSData *original = [@"existing user data" dataUsingEncoding:NSUTF8StringEncoding];
    XCTAssertTrue([original writeToURL:destination atomically:YES]);
    [self checkResourceExportWithAsset:[PSVideoTestAsset new] destination:destination livePhoto:YES cancel:NO expectedError:PSAssetResourceExportErrorInvalidAsset];
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:destination], original);
    [self checkResourceExportWithAsset:(PHAsset *)nil destination:destination livePhoto:NO cancel:NO expectedError:PSAssetResourceExportErrorInvalidAsset];
    XCTAssertEqualObjects([NSData dataWithContentsOfURL:destination], original);
}

- (void)testResourceExportRepeatedCancellationCompletesOnce
{
    [self checkResourceExportWithAsset:[PSVideoTestAsset new] destination:[NSURL URLWithString:@"https://example.com/video.mov"] livePhoto:NO cancel:YES expectedError:PSAssetResourceExportErrorInvalidDestination];
}

- (void)testMicrophonePermissionAPIIsAvailableWithoutRequestingPermission
{
    XCTAssertTrue([AVAudioSession respondsToSelector:@selector(ps_microphonePermission)]);
    XCTAssertTrue([AVAudioSession respondsToSelector:@selector(ps_requestMicrophonePermissionWithCompletion:)]);
    PSMicrophonePermission permission = [AVAudioSession ps_microphonePermission];
    XCTAssertTrue(permission == PSMicrophonePermissionUndetermined || permission == PSMicrophonePermissionDenied || permission == PSMicrophonePermissionGranted);
    XCTAssertNotEqual(PSMicrophonePermissionUndetermined, PSMicrophonePermissionDenied);
    XCTAssertNotEqual(PSMicrophonePermissionDenied, PSMicrophonePermissionGranted);
    XCTAssertNotEqual(PSMicrophonePermissionUndetermined, PSMicrophonePermissionGranted);
}

- (void)testBatchGeneratorDeliversEachImageAndReportsInvalidBatch
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *images = [self expectationWithDescription:@"Three batch images"];
    images.expectedFulfillmentCount = 3;
    images.assertForOverFulfill = YES;
    XCTestExpectation *failure = [self expectationWithDescription:@"Empty batch fails"];
    failure.assertForOverFulfill = YES;
    NSArray *times = @[[NSValue valueWithCMTime:kCMTimeZero],
                       [NSValue valueWithCMTime:CMTimeMake(1, 2)],
                       [NSValue valueWithCMTime:CMTimeMake(1, 1)]];
    [asset ps_generateImagesWithTimes:times configure:nil success:^(AVAssetImageGenerator *generator, UIImage *image) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertNotNil(image);
        [images fulfill];
    } failure:^(AVAssetImageGenerator *generator, NSError *error) {
        XCTFail(@"Batch frame failed: %@", error);
    }];
    [self waitForExpectations:@[images] timeout:10];
    [asset ps_generateImagesWithTimes:@[] configure:nil success:^(AVAssetImageGenerator *generator, UIImage *image) {
        XCTFail(@"Empty batch produced an image");
    } failure:^(AVAssetImageGenerator *generator, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertNotNil(error);
        [failure fulfill];
    }];
    [self waitForExpectations:@[failure] timeout:10];
}

- (void)checkPixelBufferDelegateWithBlock:(BOOL)useBlock
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = [self temporaryMovieURL];
    session.outputFileType = AVFileTypeQuickTimeMovie;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    session.videoSettings = PSVideoTestSettings(CGSizeMake(PSFixtureSize, PSFixtureSize));
    session.timeRange = CMTimeRangeMake(CMTimeMake(1, 2), CMTimeMake(1, 1));
    PSPixelBufferTestDelegate *delegate = [PSPixelBufferTestDelegate new];
    session.delegate = delegate;
    __block NSUInteger blockCount = 0;
    __block CMTime firstBlockTime = kCMTimeInvalid;
    if (useBlock) {
        session.pixelBufferHandler = ^CVPixelBufferRef(PSAVAssetExportSession *exportSession, CVPixelBufferRef buffer, CMTime elapsedTime) {
            if (blockCount == 0) firstBlockTime = elapsedTime;
            blockCount++;
            return buffer;
        };
    }
    XCTestExpectation *completed = [self expectationWithDescription:@"Pixel buffer export completed"];
    [session exportAsynchronouslyWithCompletionHandler:^{
        XCTAssertEqual(session.status, AVAssetExportSessionStatusCompleted, @"%@", session.error);
        if (useBlock) {
            XCTAssertGreaterThan(blockCount, 0u);
            XCTAssertEqual(delegate.count, 0u);
            XCTAssertTrue(CMTIME_IS_NUMERIC(firstBlockTime));
            XCTAssertEqualWithAccuracy(CMTimeGetSeconds(firstBlockTime), 0.0, 0.1);
        } else {
            XCTAssertGreaterThan(delegate.count, 0u);
            XCTAssertTrue(CMTIME_IS_NUMERIC(delegate.firstTime));
            XCTAssertEqualWithAccuracy(CMTimeGetSeconds(delegate.firstTime), 0.0, 0.1);
        }
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testCustomExportCallsPixelBufferDelegate
{
    [self checkPixelBufferDelegateWithBlock:NO];
}

- (void)testCustomExportPrefersPixelBufferBlockOverDelegate
{
    [self checkPixelBufferDelegateWithBlock:YES];
}

- (void)testCustomExportResizesPixelBuffersAndOutput
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    const NSInteger targetSize = PSFixtureSize / 2;
    NSURL *outputURL = [self temporaryMovieURL];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeQuickTimeMovie;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    session.videoSettings = PSVideoTestSettings(CGSizeMake(targetSize, targetSize));
    __block NSUInteger frameCount = 0;
    session.pixelBufferHandler = ^CVPixelBufferRef(PSAVAssetExportSession *exportSession, CVPixelBufferRef buffer, CMTime elapsedTime) {
        XCTAssertEqual(CVPixelBufferGetWidth(buffer), (size_t)targetSize);
        XCTAssertEqual(CVPixelBufferGetHeight(buffer), (size_t)targetSize);
        frameCount++;
        return buffer;
    };
    XCTestExpectation *exported = [self expectationWithDescription:@"Resized video exported"];
    [session exportAsynchronouslyWithCompletionHandler:^{
        XCTAssertEqual(session.status, AVAssetExportSessionStatusCompleted, @"%@", session.error);
        XCTAssertNil(session.error);
        XCTAssertGreaterThan(frameCount, 0u);
        [exported fulfill];
    }];
    [self waitForExpectations:@[exported] timeout:10];
    if (session.status != AVAssetExportSessionStatusCompleted) {
        [session cancelExport];
        return;
    }
    AVURLAsset *output = [AVURLAsset URLAssetWithURL:outputURL options:nil];
    XCTestExpectation *loaded = [self expectationWithDescription:@"Resized video track loaded"];
    [output loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqual(tracks.count, 1u);
        if (tracks.count == 1) {
            CGSize size = tracks.firstObject.naturalSize;
            XCTAssertEqualWithAccuracy(size.width, targetSize, 0.01);
            XCTAssertEqualWithAccuracy(size.height, targetSize, 0.01);
        }
        [loaded fulfill];
    }];
    [self waitForExpectations:@[loaded] timeout:10];
}

- (void)testCustomExportWritesReadableVideo
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) {
        return;
    }

    NSURL *outputURL = [self temporaryMovieURL];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeQuickTimeMovie;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    session.videoSettings = PSVideoTestSettings(CGSizeMake(PSFixtureSize, PSFixtureSize));

    XCTestExpectation *exported = [self expectationWithDescription:@"Video exported"];
    exported.assertForOverFulfill = YES;
    [session exportAsynchronouslyWithCompletionHandler:^{
        XCTAssertEqual(session.status, AVAssetExportSessionStatusCompleted, @"%@", session.error);
        XCTAssertNil(session.error);
        [exported fulfill];
    }];
    [self waitForExpectations:@[exported] timeout:10];
    if (session.status != AVAssetExportSessionStatusCompleted) {
        [session cancelExport];
        return;
    }

    AVURLAsset *output = [AVURLAsset URLAssetWithURL:outputURL options:nil];
    XCTestExpectation *loaded = [self expectationWithDescription:@"Exported video track loaded"];
    [output loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
        XCTAssertNil(error);
        XCTAssertEqual(tracks.count, 1u);
        [loaded fulfill];
    }];
    [self waitForExpectations:@[loaded] timeout:10];
}

- (void)testCustomExportCancellationCompletesOnceAndCleansOutput
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;

    NSURL *outputURL = [self temporaryMovieURL];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeQuickTimeMovie;
    session.videoInputSettings = [asset ps_defaultVideoInputSettings];
    session.videoSettings = PSVideoTestSettings(CGSizeMake(PSFixtureSize, PSFixtureSize));
    XCTestExpectation *completed = [self expectationWithDescription:@"Cancelled export completed"];
    completed.assertForOverFulfill = YES;
    session.progressHandler = ^(PSAVAssetExportSession *exportSession, float progress) {
        [exportSession cancelExport];
        [exportSession cancelExport];
    };
    [session exportAsynchronouslyWithCompletionHandler:^{
        XCTAssertEqual(session.status, AVAssetExportSessionStatusCancelled);
        XCTAssertNil(session.error);
        XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:outputURL.path]);
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)checkExportReplacementAndCancellationForSystem:(BOOL)system
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSURL *firstURL = [self temporaryMovieURL];
    NSURL *secondURL = [self temporaryMovieURL];
    dispatch_semaphore_t firstEntered = dispatch_semaphore_create(0);
    dispatch_semaphore_t secondEntered = dispatch_semaphore_create(0);
    dispatch_semaphore_t releaseFirst = dispatch_semaphore_create(0);
    dispatch_semaphore_t releaseSecond = dispatch_semaphore_create(0);
    XCTestExpectation *old = [self expectationWithDescription:@"Replaced export completed"];
    XCTestExpectation *new = [self expectationWithDescription:@"Replacement export cancelled"];
    old.assertForOverFulfill = YES;
    new.assertForOverFulfill = YES;
    void (^start)(NSURL *, dispatch_semaphore_t, dispatch_semaphore_t, XCTestExpectation *) = ^(NSURL *url, dispatch_semaphore_t entered, dispatch_semaphore_t release, XCTestExpectation *completed) {
        PSExportCompletion completion = ^(AVAssetExportSessionStatus status, NSURL *output, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(status, AVAssetExportSessionStatusCancelled);
            XCTAssertNil(output);
            XCTAssertNil(error);
            [completed fulfill];
        };
        if (system) {
            [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality configure:^(AVAssetExportSession *session) {
                session.outputURL = url;
                session.outputFileType = AVFileTypeQuickTimeMovie;
                dispatch_semaphore_signal(entered);
                dispatch_semaphore_wait(release, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
            } completion:completion];
        } else {
            [asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
                session.outputURL = url;
                session.outputFileType = AVFileTypeQuickTimeMovie;
                dispatch_semaphore_signal(entered);
                dispatch_semaphore_wait(release, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
            } completion:completion];
        }
    };
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ start(firstURL, firstEntered, releaseFirst, old); });
    XCTAssertEqual(dispatch_semaphore_wait(firstEntered, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0L);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ start(secondURL, secondEntered, releaseSecond, new); });
    XCTAssertEqual(dispatch_semaphore_wait(secondEntered, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0L);
    dispatch_semaphore_signal(releaseFirst);
    [self waitForExpectations:@[old] timeout:10];
    if (system) {
        [asset ps_cancelSystemExport];
        [asset ps_cancelSystemExport];
    } else {
        [asset ps_cancelCustomExport];
        [asset ps_cancelCustomExport];
    }
    dispatch_semaphore_signal(releaseSecond);
    [self waitForExpectations:@[new] timeout:10];
}

- (void)testSystemExportReplacementKeepsNewTaskCancellable
{
    [self checkExportReplacementAndCancellationForSystem:YES];
}

- (void)testCustomExportReplacementKeepsNewTaskCancellable
{
    [self checkExportReplacementAndCancellationForSystem:NO];
}

- (void)testCancellingSystemExportLeavesCustomExportAndImageRunning
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSURL *systemURL = [self temporaryMovieURL];
    NSURL *customURL = [self temporaryMovieURL];
    dispatch_semaphore_t entered = dispatch_semaphore_create(0);
    dispatch_semaphore_t release = dispatch_semaphore_create(0);
    XCTestExpectation *system = [self expectationWithDescription:@"System export cancelled"];
    XCTestExpectation *custom = [self expectationWithDescription:@"Custom export completed"];
    XCTestExpectation *image = [self expectationWithDescription:@"Image completed"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality configure:^(AVAssetExportSession *session) {
            session.outputURL = systemURL;
            session.outputFileType = AVFileTypeQuickTimeMovie;
            dispatch_semaphore_signal(entered);
            dispatch_semaphore_wait(release, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
            XCTAssertEqual(status, AVAssetExportSessionStatusCancelled);
            [system fulfill];
        }];
    });
    XCTAssertEqual(dispatch_semaphore_wait(entered, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0L);
    [asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
        session.outputURL = customURL;
        session.outputFileType = AVFileTypeQuickTimeMovie;
        session.videoInputSettings = [asset ps_defaultVideoInputSettings];
        session.videoSettings = PSVideoTestSettings(CGSizeMake(PSFixtureSize, PSFixtureSize));
    } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
        XCTAssertEqual(status, AVAssetExportSessionStatusCompleted, @"%@", error);
        XCTAssertEqualObjects(url, customURL);
        [custom fulfill];
    }];
    [asset ps_coverImageWithCompletion:^(UIImage *result, NSError *error) {
        XCTAssertNotNil(result);
        XCTAssertNil(error);
        [image fulfill];
    }];
    [asset ps_cancelSystemExport];
    dispatch_semaphore_signal(release);
    [self waitForExpectations:@[system, custom, image] timeout:15];
}

- (void)testIndependentExportInvalidConfigurationsFailAsynchronously
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *system = [self expectationWithDescription:@"Invalid system export"];
    XCTestExpectation *custom = [self expectationWithDescription:@"Invalid custom export"];
    system.assertForOverFulfill = YES;
    custom.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        void (^completion)(AVAssetExportSessionStatus, NSURL *, NSError *) = ^(AVAssetExportSessionStatus result, NSURL *url, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(result, AVAssetExportSessionStatusFailed);
            XCTAssertNil(url);
            XCTAssertNotNil(error);
        };
        [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality configure:nil completion:^(AVAssetExportSessionStatus result, NSURL *url, NSError *error) {
            completion(result, url, error);
            [system fulfill];
        }];
        [asset ps_exportSessionWithConfiguration:nil completion:^(AVAssetExportSessionStatus result, NSURL *url, NSError *error) {
            completion(result, url, error);
            [custom fulfill];
        }];
        returned = YES;
    });
    [self waitForExpectations:@[system, custom] timeout:10];
}

- (void)testSystemExportCancelledDuringConfigurationWithInvalidOutputCompletesOnce
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"System export cancelled during configuration"];
    XCTestExpectation *duplicate = [self expectationWithDescription:@"Unexpected system export completion"];
    duplicate.inverted = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        __block BOOL configured = NO;
        __block BOOL called = NO;
        [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality configure:^(AVAssetExportSession *session) {
            configured = YES;
            [asset ps_cancelSystemExport];
            [asset ps_cancelSystemExport];
        } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            if (called) {
                [duplicate fulfill];
                return;
            }
            called = YES;
            XCTAssertTrue(configured);
            XCTAssertEqual(status, AVAssetExportSessionStatusCancelled);
            XCTAssertNil(url);
            XCTAssertNil(error);
            [completed fulfill];
        }];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
    [self waitForExpectations:@[duplicate] timeout:0.25];
}

- (void)testIndependentCustomExportImmediateCancellation
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[self temporaryMovieURL] options:nil];
    NSURL *outputURL = [self temporaryMovieURL];
    XCTestExpectation *completed = [self expectationWithDescription:@"Independent export cancelled"];
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        [asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *configured) {
            configured.outputURL = outputURL;
            configured.outputFileType = AVFileTypeQuickTimeMovie;
        } completion:^(AVAssetExportSessionStatus result, NSURL *url, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertTrue(result == AVAssetExportSessionStatusCancelled || result == AVAssetExportSessionStatusFailed);
            XCTAssertNil(url);
            if (result == AVAssetExportSessionStatusCancelled) {
                XCTAssertNil(error);
            } else {
                XCTAssertNotNil(error);
            }
            XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:outputURL.path]);
            [completed fulfill];
        }];
        [asset ps_cancelCustomExport];
        [asset ps_cancelCustomExport];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testIndependentSessionsExportConcurrently
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSURL *systemURL = [self temporaryMovieURL];
    NSURL *customURL = [self temporaryMovieURL];
    XCTestExpectation *system = [self expectationWithDescription:@"Independent system export"];
    XCTestExpectation *custom = [self expectationWithDescription:@"Independent custom export"];
    system.assertForOverFulfill = YES;
    custom.assertForOverFulfill = YES;
    [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality configure:^(AVAssetExportSession *session) {
        session.outputURL = systemURL;
        session.outputFileType = AVFileTypeQuickTimeMovie;
    } completion:^(AVAssetExportSessionStatus result, NSURL *url, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertEqual(result, AVAssetExportSessionStatusCompleted, @"%@", error);
        XCTAssertEqualObjects(url, systemURL);
        XCTAssertNil(error);
        [system fulfill];
    }];
    [asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
        session.outputURL = customURL;
        session.outputFileType = AVFileTypeQuickTimeMovie;
        session.videoInputSettings = [asset ps_defaultVideoInputSettings];
        session.videoSettings = PSVideoTestSettings(CGSizeMake(PSFixtureSize, PSFixtureSize));
    } completion:^(AVAssetExportSessionStatus result, NSURL *url, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertEqual(result, AVAssetExportSessionStatusCompleted, @"%@", error);
        XCTAssertEqualObjects(url, customURL);
        XCTAssertNil(error);
        [custom fulfill];
    }];
    [self waitForExpectations:@[system, custom] timeout:15];
    for (NSURL *url in @[systemURL, customURL]) {
        AVURLAsset *output = [AVURLAsset URLAssetWithURL:url options:nil];
        XCTestExpectation *loaded = [self expectationWithDescription:@"Exported track loaded"];
        [output loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *error) {
            XCTAssertNil(error);
            XCTAssertEqual(tracks.count, 1u);
            [loaded fulfill];
        }];
        [self waitForExpectations:@[loaded] timeout:10];
    }
}

- (void)testCustomExportRejectsSecondStartWithoutReplacingFirstCompletion
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[self temporaryMovieURL] options:nil];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    XCTestExpectation *completed = [self expectationWithDescription:@"First export completed"];
    completed.assertForOverFulfill = YES;
    XCTestExpectation *unexpected = [self expectationWithDescription:@"Second export callback"];
    unexpected.inverted = YES;
    @synchronized (session) {
        [session exportAsynchronouslyWithCompletionHandler:^{
            XCTAssertEqual(session.status, AVAssetExportSessionStatusFailed);
            XCTAssertEqualObjects(session.error.domain, AVFoundationErrorDomain);
            XCTAssertEqual(session.error.code, AVErrorExportFailed);
            [completed fulfill];
        }];
        XCTAssertThrowsSpecificNamed([session exportAsynchronouslyWithCompletionHandler:^{
            [unexpected fulfill];
        }], NSException, NSInternalInconsistencyException);
    }
    [self waitForExpectations:@[completed] timeout:10];
    [self waitForExpectations:@[unexpected] timeout:0.25];
}

- (void)testCustomExportImmediateCancellationCompletesOnce
{
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[self temporaryMovieURL] options:nil];
    NSURL *outputURL = [self temporaryMovieURL];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = outputURL;
    session.outputFileType = AVFileTypeQuickTimeMovie;
    XCTestExpectation *completed = [self expectationWithDescription:@"Immediately cancelled export completed"];
    completed.assertForOverFulfill = YES;
    @synchronized (session) {
        [session exportAsynchronouslyWithCompletionHandler:^{
            XCTAssertEqual(session.status, AVAssetExportSessionStatusCancelled);
            XCTAssertNil(session.error);
            XCTAssertFalse([[NSFileManager defaultManager] fileExistsAtPath:outputURL.path]);
            [completed fulfill];
        }];
        [session cancelExport];
        [session cancelExport];
    }
    [self waitForExpectations:@[completed] timeout:10];
    [session cancelExport];
    XCTAssertEqual(session.status, AVAssetExportSessionStatusCancelled);
}

@end
