#import "PSAssetResourceExportTask.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <errno.h>
#import <fcntl.h>
#import <stdio.h>
#import <stdlib.h>
#import <string.h>
#import <unistd.h>

NSErrorDomain const PSAssetResourceExportErrorDomain = @"PSAssetResourceExportErrorDomain";
NSString * const PSAssetResourceExportCleanupErrorKey = @"PSAssetResourceExportCleanupError";

@interface PSAssetResourceExportResult ()
@property (nonatomic, copy, readwrite) NSURL *fileURL;
@property (nonatomic, readwrite) PHAssetResourceType resourceType;
@property (nonatomic, copy, readwrite) NSString *contentTypeIdentifier;
@end
@implementation PSAssetResourceExportResult
@end

@interface PSAssetResourceExportTask ()
@property (nonatomic, strong) PHAsset *asset;
@property (nonatomic, copy) NSURL *destinationURL;
@property (nonatomic) BOOL livePhoto;
@property (nonatomic) BOOL networkAccessAllowed;
@property (nonatomic, copy, nullable) PSAssetResourceExportProgressHandler progressHandler;
@property (nonatomic, copy, nullable) PSAssetResourceExportCompletion completion;
@property (nonatomic, strong) dispatch_queue_t queue;
@property (nonatomic, strong) PHAssetResourceManager *manager;
@property (nonatomic, copy, nullable) NSArray<PHAssetResource *> *injectedResources;
@property (nonatomic, copy) NSArray<PHAssetResource *> *resources;
@property (nonatomic, strong) NSMutableArray<PSAssetResourceExportResult *> *results;
@property (nonatomic, copy, nullable) NSURL *temporaryDirectory;
@property (nonatomic) NSUInteger index;
@property (nonatomic) int fileDescriptor;
@property (nonatomic) PHAssetResourceDataRequestID requestID;
@property (nonatomic) BOOL finished;
@property (nonatomic) BOOL startingRequest;
@property (nonatomic) BOOL pendingCompletion;
@property (nonatomic, strong, nullable) NSError *pendingCompletionError;
@property (nonatomic, strong, nullable) NSError *pendingFinishError;
@property (atomic, strong, readwrite, nullable) NSError *cleanupError;
@end

@implementation PSAssetResourceExportTask

+ (instancetype)exportOriginalVideoForAsset:(PHAsset *)asset toURL:(NSURL *)destinationURL networkAccessAllowed:(BOOL)networkAccessAllowed progressHandler:(PSAssetResourceExportProgressHandler)progressHandler completion:(PSAssetResourceExportCompletion)completion
{
    return [[self alloc] initWithAsset:asset destination:destinationURL livePhoto:NO network:networkAccessAllowed progress:progressHandler completion:completion];
}

+ (instancetype)exportOriginalLivePhotoForAsset:(PHAsset *)asset toDirectoryURL:(NSURL *)destinationURL networkAccessAllowed:(BOOL)networkAccessAllowed progressHandler:(PSAssetResourceExportProgressHandler)progressHandler completion:(PSAssetResourceExportCompletion)completion
{
    return [[self alloc] initWithAsset:asset destination:destinationURL livePhoto:YES network:networkAccessAllowed progress:progressHandler completion:completion];
}

- (instancetype)initWithAsset:(PHAsset *)asset destination:(NSURL *)destination livePhoto:(BOOL)livePhoto network:(BOOL)network progress:(PSAssetResourceExportProgressHandler)progress completion:(PSAssetResourceExportCompletion)completion
{
    return [self initWithAsset:asset destination:destination livePhoto:livePhoto network:network progress:progress completion:completion manager:[PHAssetResourceManager defaultManager] resources:nil];
}

- (instancetype)initWithAsset:(PHAsset *)asset destination:(NSURL *)destination livePhoto:(BOOL)livePhoto network:(BOOL)network progress:(PSAssetResourceExportProgressHandler)progress completion:(PSAssetResourceExportCompletion)completion manager:(PHAssetResourceManager *)manager resources:(NSArray<PHAssetResource *> *)resources
{
    self = [super init];
    if (self) {
        _asset = asset;
        _destinationURL = [destination copy];
        _livePhoto = livePhoto;
        _networkAccessAllowed = network;
        _progressHandler = [progress copy];
        _completion = [completion copy];
        _queue = dispatch_queue_create("com.psphotos.resource-export", DISPATCH_QUEUE_SERIAL);
        _manager = manager;
        _injectedResources = [resources copy];
        _results = [NSMutableArray array];
        _fileDescriptor = -1;
        dispatch_async(_queue, ^{ [self start]; });
    }
    return self;
}

- (NSError *)errorWithCode:(PSAssetResourceExportErrorCode)code description:(NSString *)description
{
    return [NSError errorWithDomain:PSAssetResourceExportErrorDomain code:code userInfo:@{NSLocalizedDescriptionKey: description}];
}

- (NSError *)posixError:(int)code
{
    return [NSError errorWithDomain:NSPOSIXErrorDomain code:code userInfo:nil];
}

- (void)start
{
    if (self.finished) return;
    if (!self.asset || (self.livePhoto ? (self.asset.mediaType != PHAssetMediaTypeImage || !(self.asset.mediaSubtypes & PHAssetMediaSubtypePhotoLive)) : self.asset.mediaType != PHAssetMediaTypeVideo)) {
        [self finish:[self errorWithCode:PSAssetResourceExportErrorInvalidAsset description:@"Asset is not the expected video or Live Photo."]];
        return;
    }
    if (!self.destinationURL.isFileURL || self.destinationURL.lastPathComponent.length == 0 || [self.destinationURL.path isEqualToString:@"/"]) {
        [self finish:[self errorWithCode:PSAssetResourceExportErrorInvalidDestination description:@"Destination must be a file URL with a parent directory."]];
        return;
    }
    NSArray *all = self.injectedResources ?: [PHAssetResource assetResourcesForAsset:self.asset];
    NSMutableArray *selected = [NSMutableArray array];
    NSArray<NSNumber *> *types = self.livePhoto ? @[@(PHAssetResourceTypePhoto), @(PHAssetResourceTypePairedVideo)] : @[@(PHAssetResourceTypeVideo)];
    for (NSNumber *type in types) {
        NSArray *matches = [all filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(PHAssetResource *resource, NSDictionary *bindings) {
            (void)bindings;
            return resource.type == type.integerValue;
        }]];
        if (matches.count != 1) {
            [self finish:[self errorWithCode:PSAssetResourceExportErrorResourceSelection description:@"Expected exactly one original resource of each required type."]];
            return;
        }
        [selected addObject:matches.firstObject];
    }
    self.resources = selected;
    NSString *template = [[self.destinationURL URLByDeletingLastPathComponent].path stringByAppendingPathComponent:@".psphotos-export-XXXXXX"];
    char *path = strdup(template.fileSystemRepresentation);
    if (!path) {
        [self finish:[self posixError:ENOMEM]];
        return;
    }
    if (!mkdtemp(path)) {
        int code = errno;
        free(path);
        [self finish:[self posixError:code]];
        return;
    }
    self.temporaryDirectory = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
    free(path);
    [self readNextResource];
}

- (void)readNextResource
{
    PHAssetResource *resource = self.resources[self.index];
    NSString *name;
#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    if (@available(iOS 27.0, *)) {
        name = resource.filename;
    } else {
#endif
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        name = resource.originalFilename;
#pragma clang diagnostic pop
#if defined(__IPHONE_OS_VERSION_MAX_ALLOWED) && __IPHONE_OS_VERSION_MAX_ALLOWED >= 270000
    }
#endif
    name = [[name stringByReplacingOccurrencesOfString:@"\\" withString:@"/"] lastPathComponent];
    NSCharacterSet *unsafe = [NSCharacterSet controlCharacterSet];
    name = [[name componentsSeparatedByCharactersInSet:unsafe] componentsJoinedByString:@"_"];
    if (name.length == 0 || [name isEqualToString:@"/"] || [name isEqualToString:@"."] || [name isEqualToString:@".."]) name = @"resource";
    if (self.results.count && [self.results.firstObject.fileURL.lastPathComponent caseInsensitiveCompare:name] == NSOrderedSame) {
        NSString *extension = name.pathExtension;
        name = [NSString stringWithFormat:@"%@-%@%@", name.stringByDeletingPathExtension, NSUUID.UUID.UUIDString, extension.length ? [@"." stringByAppendingString:extension] : @""];
    }
    NSURL *fileURL = [self.temporaryDirectory URLByAppendingPathComponent:name isDirectory:NO];
    self.fileDescriptor = open(fileURL.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (self.fileDescriptor < 0) {
        [self finish:[self posixError:errno]];
        return;
    }
    NSString *identifier;
    if (@available(iOS 26.0, *)) {
        identifier = resource.contentType.identifier;
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        identifier = resource.uniformTypeIdentifier;
#pragma clang diagnostic pop
    }
    PSAssetResourceExportResult *result = [PSAssetResourceExportResult new];
    result.fileURL = fileURL;
    result.resourceType = resource.type;
    result.contentTypeIdentifier = identifier ?: @"";
    [self.results addObject:result];
    __block BOOL reading = YES;
    __block BOOL requestCompleted = NO;
    self.startingRequest = YES;
    PHAssetResourceRequestOptions *options = [PHAssetResourceRequestOptions new];
    options.networkAccessAllowed = self.networkAccessAllowed;
    options.progressHandler = ^(double progress) {
        dispatch_async(self.queue, ^{
            if (self.finished || !reading || !self.progressHandler) return;
            PSAssetResourceExportProgressHandler handler = self.progressHandler;
            dispatch_async(dispatch_get_main_queue(), ^{ handler(resource.type, progress); });
        });
    };
    // Starting outside the state queue also permits Photos to invoke a callback synchronously.
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
    __block BOOL shouldStart;
    dispatch_sync(self.queue, ^{ shouldStart = !self.finished; });
    if (!shouldStart) {
        dispatch_async(self.queue, ^{
            self.startingRequest = NO;
            NSError *error = self.pendingFinishError;
            self.finished = NO;
            [self finish:error];
        });
        return;
    }
    PHAssetResourceDataRequestID requestID = [self.manager requestDataForAssetResource:resource options:options dataReceivedHandler:^(NSData *data) {
        dispatch_sync(self.queue, ^{
            if (self.finished || !reading) return;
            const uint8_t *bytes = data.bytes;
            NSUInteger remaining = data.length;
            while (remaining) {
                ssize_t written = write(self.fileDescriptor, bytes, remaining);
                if (written < 0 && errno == EINTR) continue;
                if (written <= 0) {
                    NSError *error = [self posixError:written == 0 ? EIO : errno];
                    PHAssetResourceDataRequestID requestID = self.requestID;
                    if (requestID != PHInvalidAssetResourceDataRequestID) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ [self.manager cancelDataRequest:requestID]; });
                    [self finish:error];
                    return;
                }
                bytes += written;
                remaining -= (NSUInteger)written;
            }
        });
    } completionHandler:^(NSError *error) {
        dispatch_async(self.queue, ^{
            requestCompleted = YES;
            if (self.finished || !reading) return;
            reading = NO;
            if (self.startingRequest) {
                self.pendingCompletion = YES;
                self.pendingCompletionError = error;
                return;
            }
            [self completeResource:error];
        });
    }];
    dispatch_async(self.queue, ^{
        self.startingRequest = NO;
        if (self.finished) {
            if (!requestCompleted && requestID != PHInvalidAssetResourceDataRequestID) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ [self.manager cancelDataRequest:requestID]; });
            NSError *error = self.pendingFinishError;
            self.finished = NO;
            [self finish:error];
        } else if (self.pendingCompletion) {
            NSError *error = self.pendingCompletionError;
            self.pendingCompletion = NO;
            self.pendingCompletionError = nil;
            [self completeResource:error];
        } else {
            self.requestID = requestID;
        }
    });
    });
}

- (void)completeResource:(NSError *)error
{
    self.requestID = PHInvalidAssetResourceDataRequestID;
    if (error) {
        [self finish:error];
        return;
    }
    int fd = self.fileDescriptor;
    self.fileDescriptor = -1;
    if (close(fd) != 0) {
        [self finish:[self posixError:errno]];
        return;
    }
    self.index++;
    if (self.index < self.resources.count) {
        [self readNextResource];
        return;
    }
    NSURL *source = self.livePhoto ? self.temporaryDirectory : self.results.firstObject.fileURL;
    if (renamex_np(source.fileSystemRepresentation, self.destinationURL.fileSystemRepresentation, RENAME_EXCL) != 0) {
        [self finish:[self posixError:errno]];
        return;
    }
    for (PSAssetResourceExportResult *item in self.results) {
        item.fileURL = self.livePhoto ? [self.destinationURL URLByAppendingPathComponent:item.fileURL.lastPathComponent] : self.destinationURL;
    }
    if (self.livePhoto) self.temporaryDirectory = nil;
    [self finish:nil];
}

- (void)cancel
{
    dispatch_async(self.queue, ^{
        if (self.finished) return;
        PHAssetResourceDataRequestID requestID = self.requestID;
        if (requestID != PHInvalidAssetResourceDataRequestID) dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{ [self.manager cancelDataRequest:requestID]; });
        [self finish:[self errorWithCode:PSAssetResourceExportErrorCancelled description:@"Export cancelled."]];
    });
}

- (void)finish:(NSError *)error
{
    if (self.finished) return;
    self.finished = YES;
    if (self.startingRequest) {
        self.pendingFinishError = error;
        return;
    }
    if (self.fileDescriptor >= 0) {
        close(self.fileDescriptor);
        self.fileDescriptor = -1;
    }
    if (self.temporaryDirectory) {
        NSError *cleanupError = nil;
        if (![[NSFileManager defaultManager] removeItemAtURL:self.temporaryDirectory error:&cleanupError]) {
            self.cleanupError = cleanupError;
            if (error && cleanupError) {
                NSMutableDictionary *userInfo = [error.userInfo mutableCopy];
                userInfo[PSAssetResourceExportCleanupErrorKey] = cleanupError;
                error = [NSError errorWithDomain:error.domain code:error.code userInfo:userInfo];
            }
        }
    }
    PSAssetResourceExportCompletion completion = self.completion;
    NSArray *results = error ? nil : [self.results copy];
    self.completion = nil;
    self.progressHandler = nil;
    if (completion) dispatch_async(dispatch_get_main_queue(), ^{ completion(results, error); });
}
@end
