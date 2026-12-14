//
//  PSPhotosTests.m
//  PSPhotosTests
//
//  Created by zisulu on 02/09/2020.
//  Copyright (c) 2020 zisulu. All rights reserved.
//

@import XCTest;
#import <PSPhotos/AVAsset+PSExport.h>
#import <PSPhotos/AVAssetExportSession+PSExtends.h>
#import <PSPhotos/PSAVAssetExportSession+PSExtends.h>
#import <PSPhotos/PhotosService.h>
#import <PSPhotos/PHAsset+PSExtends.h>
#import <PSPhotos/PSAssetResourceExportTask.h>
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

@interface PSAssetLocalAvailabilityTask (PSTests)
- (instancetype)initWithAsset:(PHAsset *)asset manager:(PHAssetResourceManager *)manager resources:(NSArray<PHAssetResource *> *)resources completion:(void (^)(BOOL, NSError *))completion;
@end

@interface PSAvailabilityManager : NSObject
@property (nonatomic, strong) NSMutableArray *resources;
@property (nonatomic, strong) NSMutableArray *completions;
@property (nonatomic, strong) NSMutableArray<NSNumber *> *cancelled;
@property (nonatomic) BOOL completeSynchronouslyWithReusedID;
@end
@implementation PSAvailabilityManager
- (instancetype)init
{
    if ((self = [super init])) { _resources = [NSMutableArray array]; _completions = [NSMutableArray array]; _cancelled = [NSMutableArray array]; }
    return self;
}
- (PHAssetResourceDataRequestID)requestDataForAssetResource:(PHAssetResource *)resource options:(PHAssetResourceRequestOptions *)options dataReceivedHandler:(void (^)(NSData *))data completionHandler:(void (^)(NSError *))completion
{
    NSAssert(!options.networkAccessAllowed, @"Network must be disabled");
    [self.resources addObject:resource];
    [self.completions addObject:[completion copy]];
    if (self.completeSynchronouslyWithReusedID) {
        completion(nil);
        return 1;
    }
    return (PHAssetResourceDataRequestID)self.resources.count;
}
- (void)cancelDataRequest:(PHAssetResourceDataRequestID)requestID { [self.cancelled addObject:@(requestID)]; }
@end

@interface Tests : XCTestCase

@end

@implementation Tests

- (void)testLocalAvailabilitySynchronousCallbacksWithReusedRequestID
{
    PSAvailabilityManager *manager = [PSAvailabilityManager new];
    manager.completeSynchronouslyWithReusedID = YES;
    NSArray *resources = @[(id)[self resourceWithType:PHAssetResourceTypePhoto name:@"photo"], (id)[self resourceWithType:PHAssetResourceTypePairedVideo name:@"video"]];
    XCTestExpectation *completed = [self expectationWithDescription:@"Both synchronous reads complete"];
    completed.assertForOverFulfill = YES;
    __unused PSAssetLocalAvailabilityTask *task = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSLiveTestAsset new] manager:(id)manager resources:resources completion:^(BOOL available, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertTrue(available);
        XCTAssertNil(error);
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:5];
    XCTAssertEqual(manager.resources.count, 2u);
    XCTAssertEqual(manager.cancelled.count, 0u);
}

- (void)testLocalAvailabilityReleasesManagerAfterCompletion
{
    PSAvailabilityManager *manager = [PSAvailabilityManager new];
    __weak PSAvailabilityManager *weakManager = manager;
    PSFakeResource *resource = [self resourceWithType:PHAssetResourceTypeVideo name:@"video"];
    XCTestExpectation *completed = [self expectationWithDescription:@"Read complete"];
    PSAssetLocalAvailabilityTask *task = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSVideoTestAsset new] manager:(id)manager resources:@[(id)resource] completion:^(BOOL available, NSError *error) {
        XCTAssertTrue(available);
        XCTAssertNil(error);
        [completed fulfill];
    }];
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    void (^finish)(NSError *) = manager.completions.firstObject;
    finish(nil);
    [self waitForExpectations:@[completed] timeout:5];
    manager = nil;
    XCTAssertNil(weakManager);
    XCTAssertNotNil(task);
}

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

- (void)testLocalAvailabilityChecksBothOriginalLiveResources
{
    PSAvailabilityManager *manager = [PSAvailabilityManager new];
    PSFakeResource *photo = [self resourceWithType:PHAssetResourceTypePhoto name:@"original.jpg"];
    PSFakeResource *video = [self resourceWithType:PHAssetResourceTypePairedVideo name:@"original.mov"];
    PSFakeResource *edited = [self resourceWithType:PHAssetResourceTypeFullSizePhoto name:@"edited.jpg"];
    XCTestExpectation *completed = [self expectationWithDescription:@"Both originals read"];
    completed.assertForOverFulfill = YES;
    __block BOOL returned = NO;
    PSAssetLocalAvailabilityTask *task = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSLiveTestAsset new] manager:(id)manager resources:@[(id)edited, (id)photo, (id)video] completion:^(BOOL available, NSError *error) {
        XCTAssertTrue(returned);
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertTrue(available);
        XCTAssertNil(error);
        [completed fulfill];
    }];
    returned = YES;
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    XCTAssertEqualObjects(manager.resources, (@[photo, video]));
    void (^first)(NSError *) = manager.completions[0];
    void (^second)(NSError *) = manager.completions[1];
    first(nil);
    first(nil);
    second(nil);
    [self waitForExpectations:@[completed] timeout:5];
    XCTAssertEqual(manager.cancelled.count, 0u);
}

- (void)testLocalAvailabilityFailureCancelsOtherRead
{
    PSAvailabilityManager *manager = [PSAvailabilityManager new];
    NSArray *resources = @[(id)[self resourceWithType:PHAssetResourceTypePhoto name:@"photo"], (id)[self resourceWithType:PHAssetResourceTypePairedVideo name:@"video"]];
    NSError *failure = [NSError errorWithDomain:PHPhotosErrorDomain code:PHPhotosErrorNetworkAccessRequired userInfo:nil];
    XCTestExpectation *completed = [self expectationWithDescription:@"Read failed"];
    completed.assertForOverFulfill = YES;
    PSAssetLocalAvailabilityTask *task = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSLiveTestAsset new] manager:(id)manager resources:resources completion:^(BOOL available, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertFalse(available);
        XCTAssertEqualObjects(error, failure);
        [completed fulfill];
    }];
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    void (^first)(NSError *) = manager.completions[0];
    void (^second)(NSError *) = manager.completions[1];
    first(failure);
    second(nil);
    [self waitForExpectations:@[completed] timeout:5];
    XCTAssertEqualObjects(manager.cancelled, (@[@2]));
}

- (void)testLocalAvailabilityCancellationAndMissingOriginal
{
    PSAvailabilityManager *manager = [PSAvailabilityManager new];
    NSArray *resources = @[(id)[self resourceWithType:PHAssetResourceTypePhoto name:@"photo"], (id)[self resourceWithType:PHAssetResourceTypePairedVideo name:@"video"]];
    XCTestExpectation *cancelled = [self expectationWithDescription:@"Cancelled"];
    cancelled.assertForOverFulfill = YES;
    PSAssetLocalAvailabilityTask *task = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSLiveTestAsset new] manager:(id)manager resources:resources completion:^(BOOL available, NSError *error) {
        XCTAssertFalse(available);
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
        XCTAssertEqual(error.code, NSUserCancelledError);
        [cancelled fulfill];
    }];
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    [task cancel];
    [task cancel];
    [self waitForExpectations:@[cancelled] timeout:5];
    XCTAssertEqualObjects([NSSet setWithArray:manager.cancelled], ([NSSet setWithArray:@[@1, @2]]));
    for (void (^finish)(NSError *) in manager.completions) finish(nil);

    XCTestExpectation *missing = [self expectationWithDescription:@"Missing original"];
    PSAvailabilityManager *other = [PSAvailabilityManager new];
    PSAssetLocalAvailabilityTask *missingTask = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSLiveTestAsset new] manager:(id)other resources:@[resources[0]] completion:^(BOOL available, NSError *error) {
        XCTAssertFalse(available);
        XCTAssertNotNil(error);
        XCTAssertTrue(NSThread.isMainThread);
        [missing fulfill];
    }];
    XCTAssertNotNil(missingTask);
    [self waitForExpectations:@[missing] timeout:5];
    XCTAssertEqual(other.resources.count, 0u);
}

- (void)testLocalAvailabilitySelectsOriginalVideoAndRejectsDuplicates
{
    PSFakeResource *original = [self resourceWithType:PHAssetResourceTypeVideo name:@"original.mov"];
    PSFakeResource *edited = [self resourceWithType:PHAssetResourceTypeFullSizeVideo name:@"edited.mov"];
    PSAvailabilityManager *manager = [PSAvailabilityManager new];
    XCTestExpectation *completed = [self expectationWithDescription:@"Original video read"];
    PSAssetLocalAvailabilityTask *task = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSVideoTestAsset new] manager:(id)manager resources:@[(id)edited, (id)original] completion:^(BOOL available, NSError *error) {
        XCTAssertTrue(available);
        XCTAssertNil(error);
        [completed fulfill];
    }];
    dispatch_sync((dispatch_queue_t)[task valueForKey:@"queue"], ^{});
    XCTAssertEqualObjects(manager.resources, (@[original]));
    void (^finish)(NSError *) = manager.completions.firstObject;
    finish(nil);
    [self waitForExpectations:@[completed] timeout:5];

    PSAvailabilityManager *other = [PSAvailabilityManager new];
    XCTestExpectation *duplicate = [self expectationWithDescription:@"Ambiguous originals"];
    PSAssetLocalAvailabilityTask *duplicateTask = [[PSAssetLocalAvailabilityTask alloc] initWithAsset:[PSVideoTestAsset new] manager:(id)other resources:@[(id)original, (id)original] completion:^(BOOL available, NSError *error) {
        XCTAssertFalse(available);
        XCTAssertNotNil(error);
        [duplicate fulfill];
    }];
    XCTAssertNotNil(duplicateTask);
    [self waitForExpectations:@[duplicate] timeout:5];
    XCTAssertEqual(other.resources.count, 0u);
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
    return [self makeVideoFixtureWithFrameDuration:kCMTimeInvalid variable:NO];
}

- (AVURLAsset *)makeVideoFixtureWithFrameDuration:(CMTime)duration variable:(BOOL)variable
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
    if (CMTIME_IS_NUMERIC(duration)) input.mediaTimeScale = duration.timescale;
    AVAssetWriterInputPixelBufferAdaptor *adaptor = [AVAssetWriterInputPixelBufferAdaptor
        assetWriterInputPixelBufferAdaptorWithAssetWriterInput:input sourcePixelBufferAttributes:@{
            (__bridge NSString *)kCVPixelBufferPixelFormatTypeKey: @(kCVPixelFormatType_32BGRA),
            (__bridge NSString *)kCVPixelBufferWidthKey: @(PSFixtureSize),
            (__bridge NSString *)kCVPixelBufferHeightKey: @(PSFixtureSize)
        }];
    XCTAssertTrue([writer canAddInput:input], @"Fixture writer cannot add video input: %@", writer.error);
    if (![writer canAddInput:input]) return nil;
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
    __block BOOL finishing = NO;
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
                stopped = YES;
                XCTFail(@"Could not allocate fixture frame %lld: %d, writer status: %ld, error: %@", (long long)frame, result, (long)writer.status, writer.error);
                [writer cancelWriting];
                finishWaiting();
                return;
            }
            CVPixelBufferLockBaseAddress(buffer, 0);
            memset(CVPixelBufferGetBaseAddress(buffer), frame < 30 ? 0x20 : 0xe0, CVPixelBufferGetBytesPerRow(buffer) * CVPixelBufferGetHeight(buffer));
            CMTime pts = CMTimeMake(frame, 30);
            if (CMTIME_IS_NUMERIC(duration)) {
                // Six black/white stripes identify each frame even after lossy encoding.
                for (int y = 0; y < PSFixtureSize; y++) {
                    uint8_t *row = (uint8_t *)CVPixelBufferGetBaseAddress(buffer) + y * CVPixelBufferGetBytesPerRow(buffer);
                    for (int bit = 0; bit < 6; bit++) {
                        memset(row + bit * 32, (frame & (1 << bit)) ? 224 : 32, 32);
                    }
                }
                pts = CMTimeMultiply(duration, (int32_t)(frame + (variable ? frame / 2 : 0)));
            }
            CVPixelBufferUnlockBaseAddress(buffer, 0);
            BOOL appended = [adaptor appendPixelBuffer:buffer withPresentationTime:pts];
            CVPixelBufferRelease(buffer);
            if (!appended) {
                stopped = YES;
                XCTFail(@"Could not append fixture frame %lld, writer status: %ld, error: %@", (long long)frame, (long)writer.status, writer.error);
                [writer cancelWriting];
                finishWaiting();
                return;
            }
            frame++;
        }
        if (frame == 60) {
            stopped = YES;
            finishing = YES;
            CMTime end = CMTIME_IS_NUMERIC(duration) ? CMTimeMultiply(duration, variable ? 90 : 60) : CMTimeMake(60, 30);
            [writer endSessionAtSourceTime:end];
            [input markAsFinished];
            [writer finishWritingWithCompletionHandler:^{
                finishWaiting();
            }];
        }
    }];
    XCTWaiterResult result = [XCTWaiter waitForExpectations:@[written] timeout:30];
    if (result != XCTWaiterResultCompleted) {
        @synchronized (written) {
            waiting = NO;
        }
        __block int64_t completedFrames = 0;
        __block BOOL wasFinishing = NO;
        __block BOOL wasReady = NO;
        __block AVAssetWriterStatus status;
        __block NSError *writerError;
        dispatch_sync(queue, ^{
            stopped = YES;
            completedFrames = frame;
            wasFinishing = finishing;
            wasReady = input.readyForMoreMediaData;
            status = writer.status;
            writerError = writer.error;
            if (writer.status == AVAssetWriterStatusWriting) {
                [writer cancelWriting];
            }
        });
        XCTFail(@"Fixture writer did not finish within 30 seconds (wait result: %ld, frames: %lld/60, finishing: %d, input ready: %d, status: %ld, error: %@)", (long)result, (long long)completedFrames, wasFinishing, wasReady, (long)status, writerError);
        return nil;
    }
    XCTAssertEqual(writer.status, AVAssetWriterStatusCompleted, @"%@", writer.error);
    if (writer.status != AVAssetWriterStatusCompleted) return nil;
    return [AVURLAsset URLAssetWithURL:url options:nil];
}

- (void)testCompressionPreservesSourceTimingAndFrameOrder
{
    CMTime durations[] = {CMTimeMake(1, 30), CMTimeMake(1001, 30000), CMTimeMake(1001, 60000), CMTimeMake(1, 30)};
    for (int i = 0; i < 4; i++) {
        BOOL variable = i == 3;
        AVURLAsset *asset = [self makeVideoFixtureWithFrameDuration:durations[i] variable:variable];
        if (!asset) return;
        AVAssetTrack *source = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
        NSDictionary *settings = [asset ps_defaultVideoCompressSettings:1.0];
        XCTAssertEqualWithAccuracy([settings[AVVideoCompressionPropertiesKey][AVVideoAverageNonDroppableFrameRateKey] doubleValue], source.nominalFrameRate, 0.001);
        NSDictionary *limited = [asset ps_defaultVideoCompressSettings:0.99];
        XCTAssertEqualWithAccuracy([limited[AVVideoCompressionPropertiesKey][AVVideoAverageNonDroppableFrameRateKey] doubleValue], MIN(source.nominalFrameRate, 30), 0.001);
        PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
        session.outputURL = [self temporaryMovieURL];
        session.outputFileType = AVFileTypeQuickTimeMovie;
        session.videoSettings = settings;
        session.videoInputSettings = asset.ps_defaultVideoInputSettings;
        XCTestExpectation *done = [self expectationWithDescription:@"Numbered frames exported"];
        [session exportAsynchronouslyWithCompletionHandler:^{ [done fulfill]; }];
        [self waitForExpectations:@[done] timeout:15];
        XCTAssertEqual(session.status, AVAssetExportSessionStatusCompleted, @"%@", session.error);
        if (session.status != AVAssetExportSessionStatusCompleted) return;

        AVAsset *movie = [AVURLAsset URLAssetWithURL:session.outputURL options:nil];
        AVAssetTrack *track = [movie tracksWithMediaType:AVMediaTypeVideo].firstObject;
        XCTAssertNotNil(track);
        if (!track) return;
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:movie error:NULL];
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:asset.ps_defaultVideoInputSettings];
        [reader addOutput:output];
        XCTAssertTrue([reader startReading]);
        CMSampleBufferRef sample;
        int index = 0;
        while ((sample = [output copyNextSampleBuffer])) {
            double expected = (index + (variable ? index / 2 : 0)) * CMTimeGetSeconds(durations[i]);
            XCTAssertEqualWithAccuracy(CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample)), expected, 0.002);
            CVPixelBufferRef image = CMSampleBufferGetImageBuffer(sample);
            CVPixelBufferLockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
            const uint8_t *row = (const uint8_t *)CVPixelBufferGetBaseAddress(image) + 32 * CVPixelBufferGetBytesPerRow(image);
            int number = 0;
            for (int bit = 0; bit < 6; bit++) {
                if (row[bit * 32 + 16] > 128) number |= 1 << bit;
            }
            CVPixelBufferUnlockBaseAddress(image, kCVPixelBufferLock_ReadOnly);
            CFRelease(sample);
            XCTAssertEqual(number, index);
            index++;
        }
        XCTAssertEqual(index, 60, @"Timing case %d", i);
        XCTAssertEqual(reader.status, AVAssetReaderStatusCompleted);
    }
}

- (void)testCameraAudioFallbackExport
{
    NSString *path = NSProcessInfo.processInfo.environment[@"PS_CAMERA_MOV"];
    XCTSkipIf(!path.length, @"Set PS_CAMERA_MOV to a camera movie with an enabled audio fallback.");
    AVURLAsset *asset = [AVURLAsset URLAssetWithURL:[NSURL fileURLWithPath:path] options:nil];
    BOOL hasFallback = NO;
    for (AVAssetTrack *track in [asset tracksWithMediaType:AVMediaTypeAudio]) {
        for (AVAssetTrack *fallback in [track associatedTracksOfType:AVTrackAssociationTypeAudioFallback]) {
            if (!track.enabled && fallback.enabled) hasFallback = YES;
        }
    }
    XCTAssertTrue(hasFallback);
    NSURL *url = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingPathExtension:@"mp4"]];
    [self addTeardownBlock:^{ [NSFileManager.defaultManager removeItemAtURL:url error:NULL]; }];
    PSAVAssetExportSession *session = [PSAVAssetExportSession exportSessionWithAsset:asset];
    session.outputURL = url;
    session.outputFileType = AVFileTypeMPEG4;
    session.videoSettings = [asset ps_defaultVideoCompressSettings:1.0];
    session.videoInputSettings = asset.ps_defaultVideoInputSettings;
    session.audioSettings = asset.ps_defaultAudioSettings;
    XCTestExpectation *done = [self expectationWithDescription:@"Camera MP4 export"];
    [session exportAsynchronouslyWithCompletionHandler:^{ [done fulfill]; }];
    [self waitForExpectations:@[done] timeout:60];
    XCTAssertEqual(session.status, AVAssetExportSessionStatusCompleted, @"%@", session.error);
    if (session.status != AVAssetExportSessionStatusCompleted) return;

    AVURLAsset *movie = [AVURLAsset URLAssetWithURL:url options:nil];
    for (AVMediaType type in @[AVMediaTypeVideo, AVMediaTypeAudio]) {
        NSArray<AVAssetTrack *> *tracks = [movie tracksWithMediaType:type];
        XCTAssertEqual(tracks.count, 1u);
        if (!tracks.count) continue;
        BOOL audio = [type isEqualToString:AVMediaTypeAudio];
        CMFormatDescriptionRef format = (__bridge CMFormatDescriptionRef)tracks.firstObject.formatDescriptions.firstObject;
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(format), audio ? kAudioFormatMPEG4AAC : kCMVideoCodecType_H264);
        NSDictionary *settings = audio ? @{AVFormatIDKey: @(kAudioFormatLinearPCM), AVLinearPCMBitDepthKey: @16,
                                           AVLinearPCMIsFloatKey: @NO, AVLinearPCMIsNonInterleaved: @NO,
                                           AVLinearPCMIsBigEndianKey: @NO} : asset.ps_defaultVideoInputSettings;
        AVAssetReader *reader = [AVAssetReader assetReaderWithAsset:movie error:NULL];
        AVAssetReaderTrackOutput *output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:tracks.firstObject outputSettings:settings];
        [reader addOutput:output];
        XCTAssertTrue([reader startReading]);
        double endTime = -1;
        BOOL audible = NO;
        CMSampleBufferRef sample;
        while ((sample = [output copyNextSampleBuffer])) {
            endTime = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
            CMTime duration = CMSampleBufferGetDuration(sample);
            if (CMTIME_IS_NUMERIC(duration)) endTime += CMTimeGetSeconds(duration);
            if (audio && !audible) {
                CMBlockBufferRef buffer = CMSampleBufferGetDataBuffer(sample);
                int16_t values[1024];
                size_t length = MIN(sizeof(values), CMBlockBufferGetDataLength(buffer));
                if (CMBlockBufferCopyDataBytes(buffer, 0, length, values) == noErr) {
                    for (size_t i = 0; i < length / sizeof(int16_t); i++) {
                        if (abs(values[i]) > 32) { audible = YES; break; }
                    }
                }
            }
            CFRelease(sample);
        }
        XCTAssertEqual(reader.status, AVAssetReaderStatusCompleted, @"%@", reader.error);
        if (audio) XCTAssertTrue(audible);
        XCTAssertEqualWithAccuracy(CMTimeGetSeconds(tracks.firstObject.timeRange.duration), CMTimeGetSeconds(asset.duration), 0.1);
        XCTAssertEqualWithAccuracy(endTime, CMTimeGetSeconds(asset.duration), 0.1);
        NSLog(@"Camera MP4 %@ end=%.3f bitrate=%.0f bytes=%llu", type, endTime, tracks.firstObject.estimatedDataRate,
              [[NSFileManager.defaultManager attributesOfItemAtPath:url.path error:NULL] fileSize]);
    }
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
    XCTAssertEqualObjects(properties[AVVideoProfileLevelKey], AVVideoProfileLevelH264HighAutoLevel);
    XCTAssertEqualObjects(properties[AVVideoH264EntropyModeKey], AVVideoH264EntropyModeCABAC);
    XCTAssertGreaterThan([compressed[AVVideoWidthKey] integerValue], 0);
    XCTAssertGreaterThan([compressed[AVVideoHeightKey] integerValue], 0);
    XCTAssertLessThanOrEqual(MAX([compressed[AVVideoWidthKey] integerValue], [compressed[AVVideoHeightKey] integerValue]), 960);
    XCTAssertGreaterThan([properties[AVVideoAverageBitRateKey] doubleValue], 0);
    XCTAssertGreaterThan([properties[AVVideoAverageNonDroppableFrameRateKey] doubleValue], 0);
    XCTAssertLessThanOrEqual([properties[AVVideoAverageNonDroppableFrameRateKey] doubleValue], 30);
    AVAssetTrack *track = [asset tracksWithMediaType:AVMediaTypeVideo].firstObject;
    CGSize sourceSize = track.naturalSize;
    double sourceRate = track.estimatedDataRate;
    double expectedRate = sourceRate * ([compressed[AVVideoWidthKey] doubleValue] / sourceSize.width) *
        ([compressed[AVVideoHeightKey] doubleValue] / sourceSize.height) *
        ([properties[AVVideoAverageNonDroppableFrameRateKey] doubleValue] / track.nominalFrameRate);
    NSNumber *fixtureBytes = nil;
    [asset.URL getResourceValue:&fixtureBytes forKey:NSURLFileSizeKey error:NULL];
    double budget = fixtureBytes.doubleValue / CMTimeGetSeconds(asset.duration) * 8.0 * 0.9;
    XCTAssertGreaterThan(sourceRate, 0);
    XCTAssertGreaterThan(budget, 0);
    double qualityRate = [compressed[AVVideoWidthKey] doubleValue] * [compressed[AVVideoHeightKey] doubleValue] * 30.0 * 0.35;
    expectedRate = MAX(MIN(expectedRate, budget), qualityRate);
    XCTAssertEqualWithAccuracy([properties[AVVideoAverageBitRateKey] doubleValue], ceil(MAX(100000.0, expectedRate)), 1.0);
    for (NSNumber *value in @[@0.25, @0.375, @0.4, @0.5, @0.6, @0.73, @0.75, @0.8, @0.99]) {
        NSDictionary *reduced = [asset ps_defaultVideoCompressSettings:value.doubleValue];
        XCTAssertEqualObjects(reduced[AVVideoWidthKey], compressed[AVVideoWidthKey]);
        XCTAssertEqualObjects(reduced[AVVideoHeightKey], compressed[AVVideoHeightKey]);
        XCTAssertEqualWithAccuracy([reduced[AVVideoCompressionPropertiesKey][AVVideoAverageBitRateKey] doubleValue],
                                   ceil(MAX(100000.0, expectedRate * value.doubleValue)), 1.0);
    }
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

- (void)testSynchronousScreenshotsUseRequestedFrame
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Synchronous screenshots"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        UIImage *dark = [asset ps_screenshotAtTime:CMTimeMake(1, 2)];
        UIImage *light = [asset ps_screenshotAtTime:CMTimeMake(3, 2)];
        UIImage *cover = [asset ps_coverImage];
        XCTAssertNotNil(dark);
        XCTAssertNotNil(light);
        XCTAssertNotNil(cover);
        if (dark && light && cover) {
            XCTAssertLessThan([self brightnessOfImage:dark], [self brightnessOfImage:light]);
            XCTAssertGreaterThan([self brightnessOfImage:cover], [self brightnessOfImage:dark]);
        }
        XCTAssertNil([asset ps_screenshotAtTime:kCMTimeInvalid]);
        [completed fulfill];
    });
    [self waitForExpectations:@[completed] timeout:15];
}

// This exercises the iOS 15 single-element batch fallback when run on iOS 15.
- (void)testSingleScreenshotConfigurationAndCompletion
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Single screenshot"];
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        NSThread *thread = NSThread.currentThread;
        __block BOOL configured = NO;
        [asset ps_screenshotAtTime:CMTimeMake(1, 2) configure:^(AVAssetImageGenerator *generator) {
            XCTAssertEqual(NSThread.currentThread, thread);
            configured = YES;
            generator.maximumSize = CGSizeMake(16, 16);
        } completionHandler:^(UIImage *image, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(error);
            XCTAssertNotNil(image);
            if (image) {
                XCTAssertLessThanOrEqual(CGImageGetWidth(image.CGImage), 16u);
                XCTAssertLessThanOrEqual(CGImageGetHeight(image.CGImage), 16u);
            }
            [completed fulfill];
        }];
        XCTAssertTrue(configured);
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testBatchScreenshotsReturnEachRequestedFrame
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSArray *times = @[[NSValue valueWithCMTime:CMTimeMake(1, 2)], [NSValue valueWithCMTime:CMTimeMake(3, 2)]];
    NSMutableDictionary *images = [NSMutableDictionary dictionary];
    XCTestExpectation *completed = [self expectationWithDescription:@"Both screenshots"];
    completed.expectedFulfillmentCount = times.count;
    completed.assertForOverFulfill = YES;
    [asset ps_screenshotsAtTimes:times configure:^(AVAssetImageGenerator *generator) {
        generator.maximumSize = CGSizeMake(20, 20);
    } completionHandler:^(CMTime requestedTime, UIImage *image, NSError *error) {
        XCTAssertTrue(NSThread.isMainThread);
        XCTAssertNil(error);
        XCTAssertNotNil(image);
        NSValue *key = [NSValue valueWithCMTime:requestedTime];
        XCTAssertTrue([times containsObject:key]);
        XCTAssertNil(images[key]);
        if (image) {
            XCTAssertLessThanOrEqual(CGImageGetWidth(image.CGImage), 20u);
            XCTAssertLessThanOrEqual(CGImageGetHeight(image.CGImage), 20u);
            images[key] = image;
        }
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:10];
    if (images[times[0]] && images[times[1]]) {
        XCTAssertLessThan([self brightnessOfImage:images[times[0]]], [self brightnessOfImage:images[times[1]]]);
    }
}

- (void)testBatchScreenshotsCompleteDuplicateTimesIndependently
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    CMTime duplicateTime = CMTimeMake(1, 2);
    NSArray *times = @[[NSValue valueWithCMTime:duplicateTime],
                       [NSValue valueWithCMTime:duplicateTime],
                       [NSValue valueWithCMTime:CMTimeMake(3, 2)]];
    XCTestExpectation *completed = [self expectationWithDescription:@"Duplicate screenshots"];
    completed.expectedFulfillmentCount = times.count;
    completed.assertForOverFulfill = YES;
    NSMutableArray<NSValue *> *returnedTimes = [NSMutableArray array];
    [asset ps_screenshotsAtTimes:times configure:nil completionHandler:^(CMTime time, UIImage *image, NSError *error) {
        XCTAssertNil(error);
        XCTAssertNotNil(image);
        [returnedTimes addObject:[NSValue valueWithCMTime:time]];
        [completed fulfill];
    }];
    [self waitForExpectations:@[completed] timeout:10];
    XCTAssertEqual(returnedTimes.count, times.count);
    NSUInteger duplicateCount = 0;
    for (NSValue *value in returnedTimes) {
        if (CMTimeCompare(value.CMTimeValue, duplicateTime) == 0) duplicateCount++;
    }
    XCTAssertEqual(duplicateCount, 2u);
}

- (void)testScreenshotCancellationCompletesEachFrameOnce
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSArray *times = @[[NSValue valueWithCMTime:kCMTimeZero], [NSValue valueWithCMTime:CMTimeMake(1, 2)]];
    NSMutableSet *seen = [NSMutableSet set];
    XCTestExpectation *completed = [self expectationWithDescription:@"Screenshots cancelled"];
    completed.expectedFulfillmentCount = times.count;
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        [asset ps_screenshotsAtTimes:times configure:nil completionHandler:^(CMTime time, UIImage *image, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            NSValue *key = [NSValue valueWithCMTime:time];
            XCTAssertTrue([times containsObject:key]);
            XCTAssertFalse([seen containsObject:key]);
            [seen addObject:key];
            [completed fulfill];
        }];
        [asset ps_cancelScreenshot];
        [asset ps_cancelScreenshot];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
    XCTAssertEqual(seen.count, times.count);
}

- (void)testBatchReplacesSingleScreenshot
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *old = [self expectationWithDescription:@"Single screenshot replaced"];
    XCTestExpectation *replacement = [self expectationWithDescription:@"Replacement screenshot"];
    old.assertForOverFulfill = YES;
    replacement.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        [asset ps_screenshotAtTime:kCMTimeZero configure:nil completionHandler:^(UIImage *image, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [old fulfill];
        }];
        [asset ps_screenshotsAtTimes:@[[NSValue valueWithCMTime:CMTimeMake(1, 2)]] configure:nil completionHandler:^(CMTime time, UIImage *image, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(CMTimeCompare(time, CMTimeMake(1, 2)), 0);
            XCTAssertNotNil(image);
            XCTAssertNil(error);
            [replacement fulfill];
        }];
    });
    [self waitForExpectations:@[old, replacement] timeout:10];
}

- (void)testInvalidSingleScreenshotCompletesAsynchronously
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Invalid screenshot time"];
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        [asset ps_screenshotAtTime:kCMTimeInvalid configure:nil completionHandler:^(UIImage *image, NSError *error) {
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

- (void)testInvalidBatchCancellationCompletesOnce
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    XCTestExpectation *completed = [self expectationWithDescription:@"Invalid batch cancellation"];
    completed.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        __block BOOL returned = NO;
        [asset ps_screenshotsAtTimes:@[] configure:nil completionHandler:^(CMTime time, UIImage *image, NSError *error) {
            XCTAssertTrue(returned);
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertTrue(CMTIME_IS_INVALID(time));
            XCTAssertNil(image);
            XCTAssertEqualObjects(error.domain, NSCocoaErrorDomain);
            XCTAssertEqual(error.code, NSUserCancelledError);
            [completed fulfill];
        }];
        [asset ps_cancelScreenshot];
        [asset ps_cancelScreenshot];
        returned = YES;
    });
    [self waitForExpectations:@[completed] timeout:10];
}

- (void)testRepeatedBatchScreenshotsReleaseCompletionCapture
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    __weak NSObject *weakMarker;
    for (NSUInteger index = 0; index < 20; index++) {
        XCTestExpectation *completed = [self expectationWithDescription:@"Repeated screenshot"];
        completed.assertForOverFulfill = YES;
        @autoreleasepool {
            NSObject *marker = [NSObject new];
            weakMarker = marker;
            [asset ps_screenshotsAtTimes:@[[NSValue valueWithCMTime:CMTimeMake(1, 2)]] configure:nil completionHandler:^(CMTime time, UIImage *image, NSError *error) {
                XCTAssertNotNil(marker);
                XCTAssertNil(error);
                XCTAssertNotNil(image);
                [completed fulfill];
            }];
        }
        [self waitForExpectations:@[completed] timeout:10];
        XCTAssertNil(weakMarker);
    }
}

- (void)testMigratedPhotoSelectorsAreAvailable
{
    NSArray<NSString *> *serviceSelectors = @[
        NSStringFromSelector(@selector(requestAuthorizationWithCompletion:)),
        NSStringFromSelector(@selector(saveImage:toAlbum:completion:)),
        NSStringFromSelector(@selector(saveImageData:toAlbum:completion:)),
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
    [asset ps_cancelAllExport];
    [asset ps_cancelAllExport];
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

- (void)checkExportCancellationIsolationForSystem:(BOOL)cancelSystem
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSURL *systemURL = [self temporaryMovieURL];
    NSURL *customURL = [self temporaryMovieURL];
    dispatch_semaphore_t entered = dispatch_semaphore_create(0);
    dispatch_semaphore_t release = dispatch_semaphore_create(0);
    XCTestExpectation *system = [self expectationWithDescription:@"System export finished"];
    XCTestExpectation *custom = [self expectationWithDescription:@"Custom export finished"];
    system.assertForOverFulfill = YES;
    custom.assertForOverFulfill = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [asset ps_exportSessionWithPreset:AVAssetExportPresetHighestQuality configure:^(AVAssetExportSession *session) {
            session.outputURL = systemURL;
            session.outputFileType = AVFileTypeQuickTimeMovie;
            dispatch_semaphore_signal(entered);
            dispatch_semaphore_wait(release, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
        } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(status, cancelSystem ? AVAssetExportSessionStatusCancelled : AVAssetExportSessionStatusCompleted, @"%@", error);
            XCTAssertEqualObjects(url, cancelSystem ? nil : systemURL);
            XCTAssertNil(error);
            [system fulfill];
        }];
    });
    XCTAssertEqual(dispatch_semaphore_wait(entered, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0L);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
            session.outputURL = customURL;
            session.outputFileType = AVFileTypeQuickTimeMovie;
            session.videoInputSettings = [asset ps_defaultVideoInputSettings];
            session.videoSettings = PSVideoTestSettings(CGSizeMake(PSFixtureSize, PSFixtureSize));
            dispatch_semaphore_signal(entered);
            dispatch_semaphore_wait(release, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC));
        } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
            XCTAssertTrue(NSThread.isMainThread);
            XCTAssertEqual(status, cancelSystem ? AVAssetExportSessionStatusCompleted : AVAssetExportSessionStatusCancelled, @"%@", error);
            XCTAssertEqualObjects(url, cancelSystem ? customURL : nil);
            XCTAssertNil(error);
            [custom fulfill];
        }];
    });
    XCTAssertEqual(dispatch_semaphore_wait(entered, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0L);
    if (cancelSystem) {
        [asset ps_cancelSystemExport];
        [asset ps_cancelSystemExport];
    } else {
        [asset ps_cancelCustomExport];
        [asset ps_cancelCustomExport];
    }
    dispatch_semaphore_signal(release);
    dispatch_semaphore_signal(release);
    [self waitForExpectations:@[system, custom] timeout:20];
}

- (void)testCancelSystemExportLeavesCustomExportRunning
{
    [self checkExportCancellationIsolationForSystem:YES];
}

- (void)testCancelCustomExportLeavesSystemExportRunning
{
    [self checkExportCancellationIsolationForSystem:NO];
}

- (void)testCancellingBothExportsLeavesImageRunning
{
    AVURLAsset *asset = [self makeVideoFixture];
    if (!asset) return;
    NSURL *systemURL = [self temporaryMovieURL];
    NSURL *customURL = [self temporaryMovieURL];
    dispatch_semaphore_t entered = dispatch_semaphore_create(0);
    dispatch_semaphore_t release = dispatch_semaphore_create(0);
    XCTestExpectation *system = [self expectationWithDescription:@"System export cancelled"];
    XCTestExpectation *custom = [self expectationWithDescription:@"Custom export cancelled"];
    XCTestExpectation *image = [self expectationWithDescription:@"Image completed"];
    system.assertForOverFulfill = YES;
    custom.assertForOverFulfill = YES;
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
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        [asset ps_exportSessionWithConfiguration:^(PSAVAssetExportSession *session) {
            session.outputURL = customURL;
            session.outputFileType = AVFileTypeQuickTimeMovie;
            dispatch_semaphore_signal(entered);
            dispatch_semaphore_wait(release, dispatch_time(DISPATCH_TIME_NOW, 10 * NSEC_PER_SEC));
        } completion:^(AVAssetExportSessionStatus status, NSURL *url, NSError *error) {
            XCTAssertEqual(status, AVAssetExportSessionStatusCancelled);
            XCTAssertNil(url);
            XCTAssertNil(error);
            [custom fulfill];
        }];
    });
    XCTAssertEqual(dispatch_semaphore_wait(entered, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC)), 0L);
    [asset ps_screenshotAtTime:kCMTimeZero configure:nil completionHandler:^(UIImage *result, NSError *error) {
        XCTAssertNotNil(result);
        XCTAssertNil(error);
        [image fulfill];
    }];
    dispatch_apply(10, dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^(size_t index) {
        [asset ps_cancelAllExport];
    });
    dispatch_semaphore_signal(release);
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
            [asset ps_cancelAllExport];
            [asset ps_cancelAllExport];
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
        [asset ps_cancelAllExport];
        [asset ps_cancelAllExport];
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
