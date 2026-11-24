//
//  PSViewController.m
//  PSPhotos
//
//  Created by zisulu on 02/09/2020.
//  Copyright (c) 2020 zisulu. All rights reserved.
//

#import "PSViewController.h"
#import "PSAlbumDemo.h"
#import "PSMediaDemo.h"
#import <Photos/Photos.h>
#import <PhotosUI/PhotosUI.h>

@interface PSViewController ()

@property (nonatomic, strong) UILabel *permissionLabel;
@property (nonatomic, strong) UIButton *permissionButton;

@end

@implementation PSViewController

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"PSPhotos";
    self.view.backgroundColor = [UIColor systemBackgroundColor];

    UILabel *heading = [[UILabel alloc] init];
    heading.text = @"示例";
    heading.font = [UIFont preferredFontForTextStyle:UIFontTextStyleLargeTitle];
    heading.adjustsFontForContentSizeCategory = YES;

    self.permissionLabel = [[UILabel alloc] init];
    self.permissionLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.permissionLabel.adjustsFontForContentSizeCategory = YES;
    self.permissionLabel.numberOfLines = 0;

    self.permissionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.permissionButton.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    self.permissionButton.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    self.permissionButton.titleLabel.adjustsFontForContentSizeCategory = YES;
    [self.permissionButton addTarget:self action:@selector(handlePermission) forControlEvents:UIControlEventTouchUpInside];

    UIButton *albumButton = [self buttonWithTitle:@"相册示例  ›" action:@selector(openAlbum)];
    UIButton *mediaButton = [self buttonWithTitle:@"音视频示例  ›" action:@selector(openMedia)];
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[heading, self.permissionLabel, self.permissionButton, albumButton, mediaButton]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.alignment = UIStackViewAlignmentFill;
    stack.spacing = 20;
    stack.translatesAutoresizingMaskIntoConstraints = NO;

    UIScrollView *scrollView = [[UIScrollView alloc] init];
    scrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scrollView];
    [scrollView addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [scrollView.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scrollView.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [stack.topAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.topAnchor constant:24],
        [stack.bottomAnchor constraintEqualToAnchor:scrollView.contentLayoutGuide.bottomAnchor constant:-24],
        [stack.leadingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.leadingAnchor constant:24],
        [stack.trailingAnchor constraintEqualToAnchor:scrollView.frameLayoutGuide.trailingAnchor constant:-24],
        [albumButton.heightAnchor constraintGreaterThanOrEqualToConstant:48],
        [mediaButton.heightAnchor constraintGreaterThanOrEqualToConstant:48]
    ]];

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(sceneDidActivate:) name:UISceneDidActivateNotification object:nil];
    [self refreshPermission];
}

- (UIButton *)buttonWithTitle:(NSString *)title action:(SEL)action
{
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    button.titleLabel.adjustsFontForContentSizeCategory = YES;
    button.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self refreshPermission];
}

- (void)sceneDidActivate:(NSNotification *)notification
{
    if (notification.object == self.view.window.windowScene) {
        [self refreshPermission];
    }
}

- (void)refreshPermission
{
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    NSString *message;
    NSString *action = nil;
    switch (status) {
        case PHAuthorizationStatusNotDetermined:
            message = @"相册权限：未申请";
            action = @"允许访问相册";
            break;
        case PHAuthorizationStatusRestricted:
            message = @"相册权限：受限制，请检查设备限制";
            break;
        case PHAuthorizationStatusDenied:
            message = @"相册权限：已拒绝";
            action = @"前往设置";
            break;
        case PHAuthorizationStatusAuthorized:
            message = @"相册权限：已允许";
            break;
        case PHAuthorizationStatusLimited:
            message = @"相册权限：仅限所选照片";
            action = @"管理所选照片";
            break;
        default:
            message = @"相册权限：未知";
            break;
    }
    self.permissionLabel.text = message;
    [self.permissionButton setTitle:action forState:UIControlStateNormal];
    self.permissionButton.hidden = action == nil;
}

- (void)handlePermission
{
    PHAuthorizationStatus status = [PHPhotoLibrary authorizationStatusForAccessLevel:PHAccessLevelReadWrite];
    if (status == PHAuthorizationStatusNotDetermined) {
        [PHPhotoLibrary requestAuthorizationForAccessLevel:PHAccessLevelReadWrite handler:^(PHAuthorizationStatus status) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self refreshPermission];
            });
        }];
    } else if (status == PHAuthorizationStatusLimited) {
        [[PHPhotoLibrary sharedPhotoLibrary] presentLimitedLibraryPickerFromViewController:self];
    } else if (status == PHAuthorizationStatusDenied) {
        NSURL *url = [NSURL URLWithString:UIApplicationOpenSettingsURLString];
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
    }
}

- (void)openAlbum
{
    [self.navigationController pushViewController:[[PSAlbumDemoViewController alloc] init] animated:YES];
}

- (void)openMedia
{
    [self.navigationController pushViewController:[[PSMediaDemoViewController alloc] init] animated:YES];
}

@end
