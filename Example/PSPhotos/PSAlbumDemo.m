#import "PSAlbumDemo.h"
#import <PSPhotos/PSPhotos.h>
#import <AVKit/AVKit.h>
#import <PhotosUI/PhotosUI.h>

static PHFetchOptions *PSDemoFetchOptions(PSMediaType type)
{
    PHFetchOptions *options = [PHFetchOptions new];
    if (type == PSMediaTypeAll) {
        options.predicate = [NSPredicate predicateWithFormat:@"mediaType == %d OR mediaType == %d", PHAssetMediaTypeImage, PHAssetMediaTypeVideo];
    } else {
        options.predicate = [NSPredicate predicateWithFormat:@"mediaType == %ld", (long)type];
    }
    options.sortDescriptors = @[[NSSortDescriptor sortDescriptorWithKey:@"creationDate" ascending:NO]];
    return options;
}

static PHAssetResource *PSDemoVideoResource(PHAsset *asset)
{
    PHAssetResource *fullSizeVideo = nil;
    for (PHAssetResource *resource in [PHAssetResource assetResourcesForAsset:asset]) {
        if (resource.type == PHAssetResourceTypeVideo) return resource;
        if (resource.type == PHAssetResourceTypeFullSizeVideo && !fullSizeVideo) fullSizeVideo = resource;
    }
    return fullSizeVideo;
}

static NSString *PSDemoResourceFilename(PHAssetResource *resource)
{
    if (!resource) return nil;
    if (@available(iOS 27.0, *)) {
        return resource.filename;
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return resource.originalFilename;
#pragma clang diagnostic pop
}

// Request ownership and state are confined to the main thread.
@interface PSDemoImageRequest : NSObject
@property (nonatomic, assign) PHImageRequestID requestID;
- (void)cancel;
- (void)finish;
@end

@implementation PSDemoImageRequest
- (instancetype)init
{
    self = [super init];
    if (self) _requestID = PHInvalidImageRequestID;
    return self;
}
- (void)cancel
{
    PHImageRequestID requestID = self.requestID;
    self.requestID = PHInvalidImageRequestID;
    if (requestID != PHInvalidImageRequestID) [[PHImageManager defaultManager] cancelImageRequest:requestID];
}
- (void)finish
{
    self.requestID = PHInvalidImageRequestID;
}
- (void)dealloc
{
    [self cancel];
}
@end

@interface PSDemoAssetCell : UICollectionViewCell
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, copy) NSString *representedIdentifier;
@property (nonatomic, strong) PSDemoImageRequest *request;
- (void)cancelRequest;
@end

@implementation PSDemoAssetCell
- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        _imageView = [[UIImageView alloc] initWithFrame:self.contentView.bounds];
        _imageView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _imageView.contentMode = UIViewContentModeScaleAspectFill;
        _imageView.clipsToBounds = YES;
        _imageView.backgroundColor = UIColor.secondarySystemBackgroundColor;
        [self.contentView addSubview:_imageView];
        _imageView.image = [UIImage systemImageNamed:@"photo"];
        _imageView.tintColor = UIColor.tertiaryLabelColor;
    }
    return self;
}
- (void)cancelRequest
{
    [self.request cancel];
    self.request = nil;
    self.representedIdentifier = nil;
}
- (void)prepareForReuse
{
    [super prepareForReuse];
    [self cancelRequest];
    self.imageView.image = [UIImage systemImageNamed:@"photo"];
}
- (void)dealloc
{
    [_request cancel];
}
@end

@interface PSDemoDetailController : UIViewController
- (instancetype)initWithAsset:(PHAsset *)asset;
@end

@interface PSDemoAssetsController : UICollectionViewController <UICollectionViewDelegateFlowLayout>
- (instancetype)initWithAlbum:(PHAssetCollection *)album type:(PSMediaType)type;
@end

@interface PSAlbumDemoViewController () <UITableViewDataSource, UITableViewDelegate, PHPhotoLibraryChangeObserver>
@property (nonatomic, strong) UITableView *tableView;
@property (nonatomic, strong) UISegmentedControl *filter;
@property (nonatomic, strong) UILabel *statusLabel;
@property (nonatomic, strong) UIButton *actionButton;
@property (nonatomic, copy) NSArray<PHAssetCollection *> *albums;
@property (nonatomic, copy) NSArray<NSNumber *> *albumCounts;
@property (nonatomic, assign) BOOL refreshing;
@property (nonatomic, assign) BOOL refreshPending;
@end

@implementation PSAlbumDemoViewController
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"相册";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.filter = [[UISegmentedControl alloc] initWithItems:@[@"全部", @"图片", @"视频"]];
    self.filter.selectedSegmentIndex = 0;
    [self.filter addTarget:self action:@selector(refresh) forControlEvents:UIControlEventValueChanged];
    self.statusLabel = [UILabel new];
    self.statusLabel.numberOfLines = 0;
    self.statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    self.actionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.actionButton addTarget:self action:@selector(authorizationAction) forControlEvents:UIControlEventTouchUpInside];
    self.tableView = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    self.tableView.dataSource = self;
    self.tableView.delegate = self;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[self.filter, self.statusLabel, self.actionButton, self.tableView]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 8;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [stack.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [stack.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]
    ]];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[PHPhotoLibrary sharedPhotoLibrary] registerChangeObserver:self];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[PHPhotoLibrary sharedPhotoLibrary] unregisterChangeObserver:self];
}
- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    if (self.view.window) [self refresh];
}
- (void)photoLibraryDidChange:(PHChange *)changeInstance
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.view.window) [self refresh];
    });
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refresh];
}
- (PSMediaType)selectedType
{
    return self.filter.selectedSegmentIndex == 1 ? PSMediaTypeImage : (self.filter.selectedSegmentIndex == 2 ? PSMediaTypeVideo : PSMediaTypeAll);
}
- (void)refresh
{
    PHAuthorizationStatus status = [PhotosService ps_albumAuthorizationStatus];
    BOOL allowed = status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusLimited;
    self.filter.enabled = allowed;
    self.actionButton.hidden = status == PHAuthorizationStatusAuthorized || status == PHAuthorizationStatusRestricted;
    if (status == PHAuthorizationStatusNotDetermined) {
        self.statusLabel.text = @"需要相册读取权限才能浏览资源。";
        [self.actionButton setTitle:@"请求访问权限" forState:UIControlStateNormal];
    } else if (status == PHAuthorizationStatusLimited) {
        self.statusLabel.text = @"当前仅可访问选中的照片和视频。";
        [self.actionButton setTitle:@"管理选中的照片" forState:UIControlStateNormal];
    } else if (status == PHAuthorizationStatusAuthorized) {
        self.statusLabel.text = @"已获得完整相册访问权限。";
    } else if (status == PHAuthorizationStatusRestricted) {
        self.statusLabel.text = @"相册访问受系统限制。";
    } else {
        self.statusLabel.text = @"相册访问被拒绝，可在设置中更改。";
        [self.actionButton setTitle:@"打开设置" forState:UIControlStateNormal];
    }
    self.albums = @[];
    self.albumCounts = @[];
    [self.tableView reloadData];
    if (self.refreshing) { self.refreshPending = YES; return; }
    if (!allowed) return;
    self.refreshing = YES;
    PSMediaType type = [self selectedType];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableArray<PHAssetCollection *> *albums = [NSMutableArray array];
        NSMutableArray<NSNumber *> *counts = [NSMutableArray array];
        for (PHAssetCollection *album in [PHAssetCollection ps_fetchAlbums:type]) {
            NSUInteger count = [PHAsset fetchAssetsInAssetCollection:album options:PSDemoFetchOptions(type)].count;
            if (count == 0) continue;
            [albums addObject:album];
            [counts addObject:@(count)];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.refreshing = NO;
            if (self.refreshPending) { self.refreshPending = NO; [self refresh]; return; }
            PHAuthorizationStatus currentStatus = [PhotosService ps_albumAuthorizationStatus];
            if (currentStatus != status) { [self refresh]; return; }
            self.albums = albums;
            self.albumCounts = counts;
            if (albums.count == 0) self.statusLabel.text = [self.statusLabel.text stringByAppendingString:@"\n没有符合条件的相册。"];
            [self.tableView reloadData];
        });
    });
}
- (void)authorizationAction
{
    PHAuthorizationStatus status = [PhotosService ps_albumAuthorizationStatus];
    if (status == PHAuthorizationStatusNotDetermined) {
        __weak typeof(self) weakSelf = self;
        [PhotosService requestAuthorizationWithCompletion:^(__unused PHAuthorizationStatus result) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf refresh]; });
        }];
    } else if (status == PHAuthorizationStatusLimited) {
        [[PHPhotoLibrary sharedPhotoLibrary] presentLimitedLibraryPickerFromViewController:self completionHandler:^(__unused NSArray<NSString *> *identifiers) {
            dispatch_async(dispatch_get_main_queue(), ^{ [self refresh]; });
        }];
    } else if (status == PHAuthorizationStatusDenied) {
        [PhotosService ps_openPhoneSettings];
    }
}
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return self.albums.count; }
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"album"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"album"];
    PHAssetCollection *album = self.albums[indexPath.row];
    NSUInteger count = self.albumCounts[indexPath.row].unsignedIntegerValue;
    cell.textLabel.text = album.localizedTitle ?: @"未命名相册";
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 个资源", (unsigned long)count];
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}
- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    [self.navigationController pushViewController:[[PSDemoAssetsController alloc] initWithAlbum:self.albums[indexPath.row] type:[self selectedType]] animated:YES];
}
@end

@interface PSDemoAssetsController () <PHPhotoLibraryChangeObserver>
@property (nonatomic, strong) PHAssetCollection *album;
@property (nonatomic, assign) PSMediaType type;
@property (nonatomic, strong) PHFetchResult<PHAsset *> *assets;
@property (nonatomic, assign) BOOL refreshing;
@property (nonatomic, assign) BOOL refreshPending;
@end

@implementation PSDemoAssetsController
- (instancetype)initWithAlbum:(PHAssetCollection *)album type:(PSMediaType)type
{
    UICollectionViewFlowLayout *layout = [UICollectionViewFlowLayout new];
    layout.minimumInteritemSpacing = 2;
    layout.minimumLineSpacing = 2;
    self = [super initWithCollectionViewLayout:layout];
    if (self) { _album = album; _type = type; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = self.album.localizedTitle;
    self.collectionView.backgroundColor = UIColor.systemBackgroundColor;
    [self.collectionView registerClass:PSDemoAssetCell.class forCellWithReuseIdentifier:@"asset"];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(applicationDidBecomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [[PHPhotoLibrary sharedPhotoLibrary] registerChangeObserver:self];
}
- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [[PHPhotoLibrary sharedPhotoLibrary] unregisterChangeObserver:self];
}
- (void)applicationDidBecomeActive:(NSNotification *)notification
{
    if (self.view.window) [self refresh];
}
- (void)photoLibraryDidChange:(PHChange *)changeInstance
{
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.view.window) [self refresh];
    });
}
- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refresh];
}
- (void)refresh
{
    PHAuthorizationStatus status = [PhotosService ps_albumAuthorizationStatus];
    self.assets = nil;
    [self.collectionView reloadData];
    if (self.refreshing) { self.refreshPending = YES; return; }
    if (status != PHAuthorizationStatusAuthorized && status != PHAuthorizationStatusLimited) return;
    self.refreshing = YES;
    PHAssetCollection *album = self.album;
    PSMediaType type = self.type;
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        PHFetchResult<PHAsset *> *assets = [PHAsset fetchAssetsInAssetCollection:album options:PSDemoFetchOptions(type)];
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) return;
            self.refreshing = NO;
            if (self.refreshPending) { self.refreshPending = NO; [self refresh]; return; }
            if ([PhotosService ps_albumAuthorizationStatus] != status) { [self refresh]; return; }
            self.assets = assets;
            [self.collectionView reloadData];
        });
    });
}
- (NSInteger)collectionView:(UICollectionView *)collectionView numberOfItemsInSection:(NSInteger)section { return self.assets.count; }
- (CGSize)collectionView:(UICollectionView *)collectionView layout:(UICollectionViewLayout *)layout sizeForItemAtIndexPath:(NSIndexPath *)indexPath
{
    CGFloat width = floor((collectionView.bounds.size.width - 4) / 3.0);
    return CGSizeMake(width, width);
}
- (UICollectionViewCell *)collectionView:(UICollectionView *)collectionView cellForItemAtIndexPath:(NSIndexPath *)indexPath
{
    PSDemoAssetCell *cell = [collectionView dequeueReusableCellWithReuseIdentifier:@"asset" forIndexPath:indexPath];
    [cell cancelRequest];
    cell.imageView.image = [UIImage systemImageNamed:@"photo"];
    PHAsset *asset = self.assets[indexPath.item];
    NSString *identifier = asset.localIdentifier;
    cell.representedIdentifier = identifier;
    PSDemoImageRequest *request = [PSDemoImageRequest new];
    cell.request = request;
    CGSize points = [self collectionView:collectionView layout:collectionView.collectionViewLayout sizeForItemAtIndexPath:indexPath];
    CGFloat scale = cell.traitCollection.displayScale;
    CGSize pixels = CGSizeMake(ceil(points.width * scale), ceil(points.height * scale));
    __weak PSDemoAssetCell *weakCell = cell;
    PHImageRequestOptions *options = [PHImageRequestOptions new];
    options.resizeMode = PHImageRequestOptionsResizeModeFast;
    options.networkAccessAllowed = YES;
    request.requestID = [[PHImageManager defaultManager] requestImageForAsset:asset targetSize:pixels contentMode:PHImageContentModeAspectFill options:options resultHandler:^(UIImage *image, NSDictionary *info) {
        dispatch_async(dispatch_get_main_queue(), ^{
            PSDemoAssetCell *current = weakCell;
            if (current.request != request) return;
            if ([current.representedIdentifier isEqualToString:identifier] && image && ![PHAsset ps_isCancelled:info] && ![PHAsset ps_error:info]) current.imageView.image = image;
            if (![PHAsset ps_isDegraded:info] || [PHAsset ps_isCancelled:info] || [PHAsset ps_error:info]) {
                [request finish];
                current.request = nil;
            }
        });
    }];
    return cell;
}
- (void)collectionView:(UICollectionView *)collectionView didEndDisplayingCell:(UICollectionViewCell *)cell forItemAtIndexPath:(NSIndexPath *)indexPath
{
    [(PSDemoAssetCell *)cell cancelRequest];
}
- (void)collectionView:(UICollectionView *)collectionView didSelectItemAtIndexPath:(NSIndexPath *)indexPath
{
    [self.navigationController pushViewController:[[PSDemoDetailController alloc] initWithAsset:self.assets[indexPath.item]] animated:YES];
}
@end

@interface PSDemoDetailController ()
@property (nonatomic, strong) PHAsset *asset;
@property (nonatomic, strong) UIImageView *imageView;
@property (nonatomic, strong) PHLivePhotoView *livePhotoView;
@property (nonatomic, strong) UILabel *availabilityLabel;
@property (nonatomic, strong) UIButton *availabilityButton;
@property (nonatomic, strong) UILabel *progressLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIButton *loadButton;
@property (nonatomic, strong) UIButton *cancelButton;
@property (nonatomic, assign) PHAssetResourceDataRequestID availabilityID;
@property (nonatomic, strong) PSDemoImageRequest *request;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, strong) UIButton *cancelExportButton;
@property (nonatomic, strong) UILabel *exportLabel;
@property (nonatomic, strong) UIProgressView *exportProgressView;
@property (nonatomic, strong) PSAssetResourceExportTask *exportTask;
@property (nonatomic, strong) NSMutableArray<NSURL *> *exportDirectories;
@property (nonatomic, strong) NSURL *activeExportDirectory;
@property (nonatomic, assign) BOOL leaving;
@end

@implementation PSDemoDetailController
- (void)dealloc
{
    [_request cancel];
}
- (instancetype)initWithAsset:(PHAsset *)asset
{
    self = [super initWithNibName:nil bundle:nil];
    if (self) { _asset = asset; _availabilityID = PHInvalidAssetResourceDataRequestID; _exportDirectories = [NSMutableArray array]; }
    return self;
}
- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"资源详情";
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    UIStackView *stack = [UIStackView new];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 12;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:stack];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:safe.topAnchor], [scroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor], [scroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [stack.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32]
    ]];
    UILabel *metadata = [UILabel new];
    metadata.numberOfLines = 0;
    metadata.text = [NSString stringWithFormat:@"类型：%@", self.asset.ps_isVideo ? @"视频" : @"图片"];
    [stack addArrangedSubview:metadata];
    self.availabilityLabel = [UILabel new];
    self.availabilityLabel.numberOfLines = 0;
    self.availabilityLabel.text = @"本地可用性：未检查";
    [stack addArrangedSubview:self.availabilityLabel];
    self.availabilityButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.availabilityButton setTitle:@"检查本地可用性" forState:UIControlStateNormal];
    [self.availabilityButton addTarget:self action:@selector(checkLocalAvailability) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.availabilityButton];
    BOOL live = (self.asset.mediaSubtypes & PHAssetMediaSubtypePhotoLive) != 0;
    if (live) {
        self.livePhotoView = [PHLivePhotoView new];
        self.livePhotoView.contentMode = UIViewContentModeScaleAspectFit;
        self.livePhotoView.backgroundColor = UIColor.secondarySystemBackgroundColor;
        [self.livePhotoView.heightAnchor constraintEqualToAnchor:self.livePhotoView.widthAnchor multiplier:0.75].active = YES;
        [stack addArrangedSubview:self.livePhotoView];
        UIButton *playButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [playButton setTitle:@"播放 Live Photo" forState:UIControlStateNormal];
        [playButton addTarget:self action:@selector(playLivePhoto) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:playButton];
    } else {
        self.imageView = [UIImageView new];
        self.imageView.contentMode = UIViewContentModeScaleAspectFit;
        self.imageView.backgroundColor = UIColor.secondarySystemBackgroundColor;
        [self.imageView.heightAnchor constraintEqualToAnchor:self.imageView.widthAnchor multiplier:0.75].active = YES;
        [stack addArrangedSubview:self.imageView];
    }
    self.progressLabel = [UILabel new];
    self.progressLabel.numberOfLines = 0;
    [stack addArrangedSubview:self.progressLabel];
    self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
    [stack addArrangedSubview:self.progressView];
    self.loadButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.loadButton setTitle:self.asset.ps_isVideo ? @"加载并播放视频" : (live ? @"加载 Live Photo" : @"加载图片预览") forState:UIControlStateNormal];
    [self.loadButton addTarget:self action:@selector(startLoading) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.loadButton];
    self.cancelButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.cancelButton setTitle:@"取消加载" forState:UIControlStateNormal];
    [self.cancelButton addTarget:self action:@selector(cancelLoading) forControlEvents:UIControlEventTouchUpInside];
    [stack addArrangedSubview:self.cancelButton];
    self.cancelButton.enabled = NO;
    if (live || self.asset.ps_isVideo) {
        self.exportButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [self.exportButton setTitle:live ? @"导出 Live Photo 原始配对" : @"导出原始视频" forState:UIControlStateNormal];
        [self.exportButton addTarget:self action:@selector(startExport) forControlEvents:UIControlEventTouchUpInside];
        [stack addArrangedSubview:self.exportButton];
        self.cancelExportButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [self.cancelExportButton setTitle:@"取消导出" forState:UIControlStateNormal];
        [self.cancelExportButton addTarget:self action:@selector(cancelExport) forControlEvents:UIControlEventTouchUpInside];
        self.cancelExportButton.enabled = NO;
        [stack addArrangedSubview:self.cancelExportButton];
        self.exportProgressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        [stack addArrangedSubview:self.exportProgressView];
        self.exportLabel = [UILabel new];
        self.exportLabel.numberOfLines = 0;
        self.exportLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        [stack addArrangedSubview:self.exportLabel];
    }
}
- (void)checkLocalAvailability
{
    if (self.availabilityID != PHInvalidAssetResourceDataRequestID) return;
    self.availabilityButton.enabled = NO;
    self.availabilityLabel.text = @"本地可用性：正在检查当前版本";
    __weak typeof(self) weakSelf = self;
    self.availabilityID = [self.asset ps_requestLocalAvailabilityWithCompletion:^(PSAssetLocalAvailability availability, NSError *error) {
        typeof(self) self = weakSelf;
        if (!self || self.leaving) return;
        self.availabilityID = PHInvalidAssetResourceDataRequestID;
        self.availabilityButton.enabled = YES;
        NSArray *labels = @[@"主资源可完整读取", @"主资源需要网络", @"检查失败", @"已取消"];
        NSString *label = availability >= 0 && (NSUInteger)availability < labels.count ? labels[availability] : @"未知";
        self.availabilityLabel.text = [NSString stringWithFormat:@"本地可用性：%@%@\n优先检查当前版本，不代表原始资源可离线导出。", label, error && availability == PSAssetLocalAvailabilityFailed ? [NSString stringWithFormat:@"（%@）", error.localizedDescription] : @""];
    }];
}
- (void)startLoading
{
    [self cancelLoading];
    PSDemoImageRequest *request = [PSDemoImageRequest new];
    self.request = request;
    self.loading = YES;
    self.loadButton.enabled = NO;
    self.cancelButton.enabled = YES;
    self.progressView.progress = 0;
    self.progressLabel.text = @"正在加载…";
    __weak typeof(self) weakSelf = self;
    void (^progress)(double, NSError *, BOOL *, NSDictionary *) = ^(double value, __unused NSError *error, __unused BOOL *stop, __unused NSDictionary *info) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self || self.request != request || !self.loading) return;
            self.progressView.progress = value;
            self.progressLabel.text = [NSString stringWithFormat:@"加载进度：%.0f%%", value * 100];
        });
    };
    if (self.asset.ps_isVideo) {
        PHVideoRequestOptions *options = [PHVideoRequestOptions new];
        options.networkAccessAllowed = YES;
        options.deliveryMode = PHVideoRequestOptionsDeliveryModeHighQualityFormat;
        options.progressHandler = progress;
        request.requestID = [[PHImageManager defaultManager] requestPlayerItemForVideo:self.asset options:options resultHandler:^(AVPlayerItem *item, NSDictionary *info) {
            dispatch_async(dispatch_get_main_queue(), ^{
                typeof(self) self = weakSelf;
                if (!self || self.request != request || !self.loading) return;
                [self finishLoading:info success:item != nil];
                if (item && ![PHAsset ps_isCancelled:info] && ![PHAsset ps_error:info]) {
                    AVPlayerViewController *player = [AVPlayerViewController new];
                    player.player = [AVPlayer playerWithPlayerItem:item];
                    [self presentViewController:player animated:YES completion:^{ [player.player play]; }];
                }
            });
        }];
    } else if (self.livePhotoView) {
        CGSize points = self.livePhotoView.bounds.size;
        CGFloat scale = self.view.traitCollection.displayScale;
        CGSize pixels = CGSizeMake(ceil(points.width * scale), ceil(points.height * scale));
        PHLivePhotoRequestOptions *options = [PHLivePhotoRequestOptions new];
        options.networkAccessAllowed = YES;
        options.progressHandler = progress;
        request.requestID = [[PHImageManager defaultManager] requestLivePhotoForAsset:self.asset targetSize:pixels contentMode:PHImageContentModeAspectFit options:options resultHandler:^(PHLivePhoto *livePhoto, NSDictionary *info) {
            dispatch_async(dispatch_get_main_queue(), ^{
                typeof(self) self = weakSelf;
                if (!self || self.request != request || !self.loading) return;
                if (livePhoto && ![PHAsset ps_isCancelled:info] && ![PHAsset ps_error:info]) self.livePhotoView.livePhoto = livePhoto;
                if (![PHAsset ps_isDegraded:info] || [PHAsset ps_isCancelled:info] || [PHAsset ps_error:info]) {
                    [self finishLoading:info success:livePhoto != nil];
                }
            });
        }];
    } else {
        CGSize points = self.view.bounds.size;
        CGFloat scale = self.view.traitCollection.displayScale;
        CGSize pixels = CGSizeMake(ceil(points.width * scale), ceil(points.height * scale));
        PHImageRequestOptions *options = [PHImageRequestOptions new];
        options.networkAccessAllowed = YES;
        options.resizeMode = PHImageRequestOptionsResizeModeFast;
        options.progressHandler = progress;
        request.requestID = [[PHImageManager defaultManager] requestImageForAsset:self.asset targetSize:pixels contentMode:PHImageContentModeAspectFit options:options resultHandler:^(UIImage *image, NSDictionary *info) {
            dispatch_async(dispatch_get_main_queue(), ^{
                typeof(self) self = weakSelf;
                if (!self || self.request != request || !self.loading) return;
                if (image && ![PHAsset ps_isCancelled:info] && ![PHAsset ps_error:info]) self.imageView.image = image;
                if (![PHAsset ps_isDegraded:info] || [PHAsset ps_isCancelled:info] || [PHAsset ps_error:info]) [self finishLoading:info success:image != nil];
            });
        }];
    }
}
- (void)playLivePhoto
{
    if (self.livePhotoView.livePhoto) [self.livePhotoView startPlaybackWithStyle:PHLivePhotoViewPlaybackStyleFull];
    else self.progressLabel.text = @"请先加载 Live Photo。";
}
- (void)startExport
{
    if (self.exportTask) return;
    NSURL *directory = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[@"PSAlbumDemo-" stringByAppendingString:NSUUID.UUID.UUIDString]] isDirectory:YES];
    NSError *directoryError = nil;
    if (![[NSFileManager defaultManager] createDirectoryAtURL:directory withIntermediateDirectories:NO attributes:nil error:&directoryError]) {
        self.exportLabel.text = [NSString stringWithFormat:@"创建临时目录失败：%@", directoryError.localizedDescription];
        return;
    }
    [self.exportDirectories addObject:directory];
    self.activeExportDirectory = directory;
    self.exportButton.enabled = NO;
    self.cancelExportButton.enabled = YES;
    self.exportProgressView.progress = 0;
    self.exportLabel.text = @"正在导出原始资源…";
    __weak typeof(self) weakSelf = self;
    PSAssetResourceExportProgressHandler progress = ^(PHAssetResourceType type, double value) {
        typeof(self) self = weakSelf;
        if (!self || self.leaving || ![self.activeExportDirectory isEqual:directory]) return;
        self.exportProgressView.progress = value;
        NSString *resource = type == PHAssetResourceTypePhoto ? @"照片" : (type == PHAssetResourceTypePairedVideo ? @"配对视频" : @"视频");
        self.exportLabel.text = [NSString stringWithFormat:@"%@网络进度：%.0f%%", resource, value * 100];
    };
    PSAssetResourceExportCompletion completion = ^(NSArray<PSAssetResourceExportResult *> *results, NSError *error) {
        typeof(self) self = weakSelf;
        if (!self || self.leaving) {
            [[NSFileManager defaultManager] removeItemAtURL:directory error:nil];
            return;
        }
        self.exportTask = nil;
        self.activeExportDirectory = nil;
        self.exportButton.enabled = YES;
        self.cancelExportButton.enabled = NO;
        if (error) {
            BOOL cancelled = [error.domain isEqualToString:PSAssetResourceExportErrorDomain] && error.code == PSAssetResourceExportErrorCancelled;
            self.exportLabel.text = cancelled ? @"导出已取消" : [NSString stringWithFormat:@"导出失败：%@", error.localizedDescription];
            [[NSFileManager defaultManager] removeItemAtURL:directory error:nil];
            [self.exportDirectories removeObject:directory];
        } else {
            self.exportProgressView.progress = 1;
            NSMutableArray<NSString *> *paths = [NSMutableArray array];
            for (PSAssetResourceExportResult *result in results) [paths addObject:result.fileURL.path];
            self.exportLabel.text = [NSString stringWithFormat:@"导出完成，离开页面后清理：\n%@", [paths componentsJoinedByString:@"\n"]];
        }
    };
    if (self.livePhotoView) {
        self.exportTask = [PSAssetResourceExportTask exportOriginalLivePhotoForAsset:self.asset toDirectoryURL:[directory URLByAppendingPathComponent:@"LivePhoto" isDirectory:YES] networkAccessAllowed:YES progressHandler:progress completion:completion];
    } else {
        NSString *name = @"original-video";
        NSString *extension = [PSDemoResourceFilename(PSDemoVideoResource(self.asset)) pathExtension];
        if (extension.length) name = [name stringByAppendingPathExtension:extension];
        self.exportTask = [PSAssetResourceExportTask exportOriginalVideoForAsset:self.asset toURL:[directory URLByAppendingPathComponent:name] networkAccessAllowed:YES progressHandler:progress completion:completion];
    }
}
- (void)cancelExport
{
    if (!self.exportTask) return;
    self.cancelExportButton.enabled = NO;
    self.exportLabel.text = @"正在取消导出…";
    [self.exportTask cancel];
}
- (void)finishLoading:(NSDictionary *)info success:(BOOL)success
{
    self.loading = NO;
    [self.request finish];
    self.request = nil;
    self.loadButton.enabled = YES;
    self.cancelButton.enabled = NO;
    NSError *error = [PHAsset ps_error:info];
    if ([PHAsset ps_isCancelled:info]) self.progressLabel.text = @"已取消";
    else if (error) self.progressLabel.text = [NSString stringWithFormat:@"加载失败：%@", error.localizedDescription];
    else if (!success) self.progressLabel.text = @"加载失败，请重试。";
    else { self.progressView.progress = 1; self.progressLabel.text = @"加载完成"; }
}
- (void)cancelLoading
{
    [self.request cancel];
    self.request = nil;
    if (self.loading) self.progressLabel.text = @"已取消";
    self.loading = NO;
    self.loadButton.enabled = YES;
    self.cancelButton.enabled = NO;
}
- (void)viewDidDisappear:(BOOL)animated
{
    [super viewDidDisappear:animated];
    if (self.isMovingFromParentViewController || self.navigationController.isBeingDismissed) {
        self.leaving = YES;
        [self cancelLoading];
        [self.livePhotoView stopPlayback];
        [self.exportTask cancel];
        for (NSURL *directory in self.exportDirectories) {
            if (![directory isEqual:self.activeExportDirectory]) [[NSFileManager defaultManager] removeItemAtURL:directory error:nil];
        }
        if (self.availabilityID != PHInvalidAssetResourceDataRequestID) {
            [[PHAssetResourceManager defaultManager] cancelDataRequest:self.availabilityID];
            self.availabilityID = PHInvalidAssetResourceDataRequestID;
        }
    }
}
@end
