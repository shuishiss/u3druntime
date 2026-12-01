#import "U3DOverlayUI.h"
#import "U3DDumper.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <PhotosUI/PhotosUI.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <math.h>
#include <stdlib.h>

API_AVAILABLE(ios(14.0))
@interface U3DPhotoPickerRelay : NSObject <PHPickerViewControllerDelegate, UIAdaptivePresentationControllerDelegate>
@property (nonatomic, copy) void (^completion)(UIImage * _Nullable image, BOOL cancelled);
@end

@implementation U3DPhotoPickerRelay

- (void)presentationControllerDidDismiss:(__unused UIPresentationController *)presentationController API_AVAILABLE(ios(14.0)) {
    void (^cb)(UIImage *, BOOL) = self.completion;
    self.completion = nil;
    if (cb) cb(nil, YES);
}

- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results API_AVAILABLE(ios(14.0)) {
    void (^cb)(UIImage *, BOOL) = self.completion;
    self.completion = nil;
    [picker dismissViewControllerAnimated:YES completion:nil];

    PHPickerResult *first = results.firstObject;
    if (!first) {
        if (cb) cb(nil, YES);
        return;
    }

    NSItemProvider *provider = first.itemProvider;
    NSString *imgTypeId = UTTypeImage.identifier;
    if ([provider hasItemConformingToTypeIdentifier:imgTypeId]) {
        [provider loadDataRepresentationForTypeIdentifier:imgTypeId completionHandler:^(NSData * _Nullable data, __unused NSError * _Nullable error) {
            UIImage *img = (data.length > 0) ? [UIImage imageWithData:data] : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(img, NO);
            });
        }];
    } else if ([provider canLoadObjectOfClass:[UIImage class]]) {
        [provider loadObjectOfClass:[UIImage class] completionHandler:^(__kindof id<NSItemProviderReading> _Nullable object, __unused NSError * _Nullable error) {
            UIImage *img = [object isKindOfClass:[UIImage class]] ? (UIImage *)object : nil;
            dispatch_async(dispatch_get_main_queue(), ^{
                if (cb) cb(img, NO);
            });
        }];
    } else {
        if (cb) cb(nil, NO);
    }
}

@end

@protocol U3DJSScriptLoaderBridge <NSObject>
+ (instancetype)sharedLoader;
- (BOOL)saveDocumentsScriptNamed:(NSString *)name
                          source:(NSString *)source
                             run:(BOOL)runImmediately
                           error:(NSString * _Nullable * _Nullable)outError;
@end

static inline CGFloat U3DSnapHalfPt(CGFloat v) {
    return floor(v * 2.0 + 0.25) * 0.5;
}

static inline void U3DCGPathAddCornerBox(CGMutablePathRef path,
                                         CGFloat minX, CGFloat minY,
                                         CGFloat maxX, CGFloat maxY,
                                         CGFloat cw, CGFloat ch) {
    CGPathMoveToPoint(path, NULL, minX, minY + ch);
    CGPathAddLineToPoint(path, NULL, minX, minY);
    CGPathAddLineToPoint(path, NULL, minX + cw, minY);

    CGPathMoveToPoint(path, NULL, maxX - cw, minY);
    CGPathAddLineToPoint(path, NULL, maxX, minY);
    CGPathAddLineToPoint(path, NULL, maxX, minY + ch);

    CGPathMoveToPoint(path, NULL, minX, maxY - ch);
    CGPathAddLineToPoint(path, NULL, minX, maxY);
    CGPathAddLineToPoint(path, NULL, minX + cw, maxY);

    CGPathMoveToPoint(path, NULL, maxX - cw, maxY);
    CGPathAddLineToPoint(path, NULL, maxX, maxY);
    CGPathAddLineToPoint(path, NULL, maxX, maxY - ch);
}

static NSString *U3DJSStringLiteral(NSString *raw) {
    NSString *s = raw ?: @"";
    s = [s stringByReplacingOccurrencesOfString:@"\\" withString:@"\\\\"];
    s = [s stringByReplacingOccurrencesOfString:@"\"" withString:@"\\\""];
    s = [s stringByReplacingOccurrencesOfString:@"\n" withString:@"\\n"];
    s = [s stringByReplacingOccurrencesOfString:@"\r" withString:@"\\r"];
    return [NSString stringWithFormat:@"\"%@\"", s];
}

static inline UIColor *U3DCyanAccent(void) {
    return [UIColor colorWithRed:0.25 green:0.84 blue:0.98 alpha:1.0];
}

typedef NS_ENUM(NSInteger, U3DESPColorPreset) {
    U3DESPColorAuto = 0,
    U3DESPColorPink = 1,
    U3DESPColorGreen = 2,
    U3DESPColorWhite = 3,
    U3DESPColorYellow = 4
};

static inline UIColor *U3DESPColorForPreset(U3DESPColorPreset preset) {
    switch (preset) {
        case U3DESPColorPink:
            return [UIColor colorWithRed:1.00 green:0.42 blue:0.78 alpha:0.98];
        case U3DESPColorGreen:
            return [UIColor colorWithRed:0.22 green:0.96 blue:0.48 alpha:0.98];
        case U3DESPColorWhite:
            return [UIColor colorWithRed:0.98 green:0.98 blue:1.00 alpha:0.98];
        case U3DESPColorYellow:
            return [UIColor colorWithRed:1.00 green:0.86 blue:0.20 alpha:0.98];
        case U3DESPColorAuto:
        default:
            return [UIColor colorWithRed:0.20 green:0.96 blue:0.65 alpha:0.95];
    }
}

static inline NSString *U3DESPColorNameForPreset(U3DESPColorPreset preset) {
    switch (preset) {
        case U3DESPColorPink:   return @"粉色";
        case U3DESPColorGreen:  return @"绿色";
        case U3DESPColorWhite:  return @"白色";
        case U3DESPColorYellow: return @"黄色";
        case U3DESPColorAuto:
        default:                return @"默认";
    }
}

@interface U3DPassthroughWindow : UIWindow
@property (nonatomic, weak, nullable) UIView *floatingPill;
@property (nonatomic, weak, nullable) UIView *panelContainer;
@property (nonatomic, assign) BOOL isPanelOpen;
@property (nonatomic, assign) BOOL allowKeyWindow;
@property (nonatomic, weak, nullable) UIWindow *previousKeyWindow;
- (void)beginTemporaryKeySession;
- (void)endTemporaryKeySession;
@end

@implementation U3DPassthroughWindow

- (BOOL)canBecomeKeyWindow {
    return self.allowKeyWindow;
}

- (nullable UIWindow *)findFallbackHostWindow {
    if (@available(iOS 13.0, *)) {
        for (UIWindow *w in self.windowScene.windows) {
            if (w != self && !w.hidden && w.rootViewController != nil) {
                return w;
            }
        }
    }
    for (UIWindow *w in [UIApplication sharedApplication].windows) {
        if (w != self && !w.hidden && w.rootViewController != nil) {
            return w;
        }
    }
    return nil;
}

- (void)beginTemporaryKeySession {
    UIWindow *curKey = nil;
    if (@available(iOS 13.0, *)) {
        for (UIWindow *w in self.windowScene.windows) {
            if (w.isKeyWindow) { curKey = w; break; }
        }
    }
    if (!curKey) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        curKey = [UIApplication sharedApplication].keyWindow;
#pragma clang diagnostic pop
    }
    if (curKey && curKey != self) {
        self.previousKeyWindow = curKey;
    }
    self.allowKeyWindow = YES;
    [self makeKeyWindow];
}

- (void)endTemporaryKeySession {
    self.allowKeyWindow = NO;
    if (self.isKeyWindow) {
        UIWindow *restoreTarget = self.previousKeyWindow;
        if (!restoreTarget || restoreTarget == self || restoreTarget.hidden) {
            restoreTarget = [self findFallbackHostWindow];
        }
        if (restoreTarget && restoreTarget != self) {
            [restoreTarget makeKeyWindow];
        }
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit) return nil;

    if (self.isPanelOpen || self.allowKeyWindow || self.rootViewController.presentedViewController != nil) {
        return hit;
    }

    if (self.floatingPill && !self.floatingPill.hidden) {
        CGPoint ptInPill = [self convertPoint:point toView:self.floatingPill];
        if ([self.floatingPill pointInside:ptInPill withEvent:event]) {
            return hit;
        }
    }
    return nil;
}

@end

static float U3DMatrixMaxDiff(const U3DMatrix4x4 *a, const U3DMatrix4x4 *b) {
    if (!a || !b) return 0.0f;
    float maxD = 0.0f;
    for (int i = 0; i < 16; i++) {
        float d = fabsf(a->m[i] - b->m[i]);
        if (d > maxD) maxD = d;
    }
    return maxD;
}

static NSString *U3DFormat4x4Aligned(const U3DMatrix4x4 *mat) {
    return [NSString stringWithFormat:
            @"%9.4f  %9.4f  %9.4f  %9.4f\n"
             "%9.4f  %9.4f  %9.4f  %9.4f\n"
             "%9.4f  %9.4f  %9.4f  %9.4f\n"
             "%9.4f  %9.4f  %9.4f  %9.4f",
            mat->m[0], mat->m[4], mat->m[8],  mat->m[12],
            mat->m[1], mat->m[5], mat->m[9],  mat->m[13],
            mat->m[2], mat->m[6], mat->m[10], mat->m[14],
            mat->m[3], mat->m[7], mat->m[11], mat->m[15]];
}

@interface U3DOverlayViewController : UIViewController <UITableViewDataSource, UITableViewDelegate, UISearchBarDelegate, UIPopoverPresentationControllerDelegate, UIDocumentPickerDelegate>
@property (nonatomic, weak) U3DPassthroughWindow *hostWindow;

@property (nonatomic, strong) UIButton *floatingPill;
@property (nonatomic, strong) UIImageView *pillAvatarImageView;
@property (nonatomic, strong) UIView *dimBackdrop;
@property (nonatomic, strong) UIView *panelView;
@property (nonatomic, strong) UIImageView *panelBgImageView;
@property (nonatomic, strong) UIView *panelBgScrimView;
@property (nonatomic, strong) UIView *panelHeaderView;
@property (nonatomic, strong) UIView *panelOpacityBar;
@property (nonatomic, strong) UISlider *panelOpacitySlider;
@property (nonatomic, strong) UILabel *panelOpacityLabel;
@property (nonatomic, strong) NSLayoutConstraint *panelOpacityBarHeightConstraint;
@property (nonatomic, assign) CGFloat panelBgAlpha;
@property (nonatomic, assign) BOOL panelOpacityBarOpen;
@property (nonatomic, assign) BOOL hasCustomBackground;
@property (nonatomic, assign) BOOL hasCustomIcon;
@property (nonatomic, assign) NSInteger pendingImagePickerKind;
@property (nonatomic, strong, nullable) id photoPickerRelay;
@property (nonatomic, strong) NSLayoutConstraint *panelWidthConstraint;
@property (nonatomic, strong) NSLayoutConstraint *panelHeightConstraint;
@property (nonatomic, strong) NSLayoutConstraint *panelCenterXConstraint;
@property (nonatomic, strong) NSLayoutConstraint *panelCenterYConstraint;
@property (nonatomic, assign) CGFloat panelScale;
@property (nonatomic, assign) CGFloat pinchStartScale;
@property (nonatomic, assign) BOOL panelDidManualResize;

@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *subtitleLabel;
@property (nonatomic, strong) UIButton *panelOpacityBtn;
@property (nonatomic, strong) UIButton *panelSizeBtn;
@property (nonatomic, strong) UIButton *refreshAllButton;
@property (nonatomic, strong) UIButton *exportButton;
@property (nonatomic, strong) UIView *tabBarContainer;
@property (nonatomic, strong) NSArray<UIButton *> *tabButtons;
@property (nonatomic, assign) NSInteger selectedTabIndex;

@property (nonatomic, strong) UIScrollView *cameraScrollView;
@property (nonatomic, strong) UIStackView *cameraStackView;
@property (nonatomic, strong) UIButton *switchCamBtn;
@property (nonatomic, strong) UIButton *baselineBtn;
@property (nonatomic, strong) UILabel *timeScaleValueLabel;
@property (nonatomic, strong) UIButton *timeScaleLockBtn;
@property (nonatomic, assign) BOOL isTimeScaleLocked;
@property (nonatomic, assign) float lockedTimeScale;
@property (nonatomic, strong, nullable) NSTimer *timeScaleLockTimer;
@property (nonatomic, strong) UILabel *fovValueLabel;
@property (nonatomic, strong) UISlider *fovSlider;
@property (nonatomic, strong) UITextView *cameraInfoTextView;
@property (nonatomic, strong) UITextView *diffTextView;
@property (nonatomic, strong) UIView *diffCardView;
@property (nonatomic, strong) UITextView *viewMatTextView;
@property (nonatomic, strong) UITextView *projMatTextView;
@property (nonatomic, strong) UITextView *c2wMatTextView;
@property (nonatomic, strong) UILabel *viewOffsetBadge;
@property (nonatomic, strong) UILabel *projOffsetBadge;

@property (nonatomic, strong) UIView *sceneContainer;
@property (nonatomic, strong) UISearchBar *sceneSearchBar;
@property (nonatomic, strong) UIButton *espModeToggleBtn;
@property (nonatomic, strong) UIButton *espPartToggleBtn;
@property (nonatomic, strong) UIButton *espAutoLockToggleBtn;
@property (nonatomic, strong) UIButton *espAntennaToggleBtn;
@property (nonatomic, strong) UIButton *espSkeletonToggleBtn;
@property (nonatomic, strong) UIButton *espBulletTrackBtn;
@property (nonatomic, strong) UIButton *espHideNamesBtn;
@property (nonatomic, strong) UIButton *espBoxColorBtn;
@property (nonatomic, strong) UIButton *espSkelColorBtn;
@property (nonatomic, strong) UIButton *espColorPaletteBtn;
@property (nonatomic, strong) UIButton *w2sToggleBtn;
@property (nonatomic, strong) UILabel *lockFovLabel;
@property (nonatomic, strong) UISlider *lockFovSlider;
@property (nonatomic, strong) UILabel *sceneCountLabel;
@property (nonatomic, strong) UITableView *sceneTableView;

@property (nonatomic, strong) UIView *espPreviewView;
@property (nonatomic, strong, nullable) CADisplayLink *espDisplayLink;
@property (nonatomic, strong) CAShapeLayer *espFillLayer;
@property (nonatomic, strong) CAShapeLayer *espShadowLayer;
@property (nonatomic, strong) CAShapeLayer *espCornerLayer;
@property (nonatomic, strong) CAShapeLayer *espEnemyCornerLayer;
@property (nonatomic, strong) CAShapeLayer *espFriendlyCornerLayer;
@property (nonatomic, strong) CAShapeLayer *espAntennaLayer;
@property (nonatomic, strong) CAShapeLayer *espEnemyAntennaLayer;
@property (nonatomic, strong) CAShapeLayer *espFriendlyAntennaLayer;
@property (nonatomic, strong) CAShapeLayer *espSkeletonShadowLayer;
@property (nonatomic, strong) CAShapeLayer *espSkeletonLayer;
@property (nonatomic, strong) CAShapeLayer *espEnemySkeletonLayer;
@property (nonatomic, strong) CAShapeLayer *espFriendlySkeletonLayer;
@property (nonatomic, strong) CAShapeLayer *espLockSkeletonLayer;
@property (nonatomic, strong) CAShapeLayer *espMarkerLayer;
@property (nonatomic, strong) CAShapeLayer *espFovCircleLayer;
@property (nonatomic, strong) CAShapeLayer *espLockLineLayer;
@property (nonatomic, strong) CAShapeLayer *espLockCornerLayer;
@property (nonatomic, strong) CAShapeLayer *espLockReticleLayer;
@property (nonatomic, strong) NSArray<CATextLayer *> *espLabelPool;
@property (nonatomic, strong) UILabel *espCountBadgeLabel;
@property (nonatomic, strong, nullable) U3DCameraSnapshot *espActiveCamera;
@property (nonatomic, assign) NSTimeInterval lastCameraDiscoveryTime;
@property (nonatomic, assign) BOOL espCharactersOnly;
@property (nonatomic, assign) BOOL espBoxEnabled;
@property (nonatomic, assign) NSInteger espPartMode;
@property (nonatomic, assign) NSInteger espAntennaMode;
@property (nonatomic, assign) BOOL espSkeletonEnabled;
@property (nonatomic, assign) BOOL espBulletTrackEnabled;
@property (nonatomic, assign) BOOL espHideLabels;
@property (nonatomic, assign) U3DESPColorPreset boxColorPreset;
@property (nonatomic, assign) U3DESPColorPreset skeletonColorPreset;
@property (nonatomic, assign) NSInteger autoLockMode;
@property (nonatomic, assign) CGFloat autoLockFOVRadius;
@property (nonatomic, strong, nullable) U3DSceneObjectEntry *autoLockedTarget;
@property (nonatomic, assign) BOOL isW2SActive;

@property (nonatomic, strong) UIView *classesContainer;
@property (nonatomic, strong) UISearchBar *classSearchBar;
@property (nonatomic, strong) UIButton *activeFilterChip;
@property (nonatomic, strong) UILabel *classCountLabel;
@property (nonatomic, strong) UITableView *classTableView;

@property (nonatomic, strong) UIView *classDetailContainer;
@property (nonatomic, strong) UIButton *detailWatchBtn;
@property (nonatomic, strong) UIButton *detailInteractBtn;
@property (nonatomic, strong) UIButton *detailSecondaryBtn;
@property (nonatomic, strong) UIButton *detailExportBtn;
@property (nonatomic, strong) UILabel *detailHeaderLabel;
@property (nonatomic, strong) UITextView *detailCodeTextView;

@property (nonatomic, strong, nullable) NSArray<U3DFieldSnapshotItem *> *fieldDiffBaseline;
@property (nonatomic, assign) uintptr_t fieldDiffBaselineTargetPtr;
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *frozenFields;
@property (nonatomic, strong, nullable) NSTimer *freezeTimer;

@property (nonatomic, strong) UIView *assembliesContainer;
@property (nonatomic, strong) UITextView *imagesHeaderTextView;
@property (nonatomic, strong) UITableView *assembliesTableView;

@property (nonatomic, strong) UILabel *toastLabel;

@property (nonatomic, strong, nullable) U3DRuntimeSnapshot *snapshot;
@property (nonatomic, strong, nullable) U3DCameraSnapshot *baselineCamera;
@property (nonatomic, assign) NSUInteger selectedCameraIndex;
@property (nonatomic, strong) NSArray<U3DClassEntry *> *filteredClasses;
@property (nonatomic, strong) NSArray<U3DSceneObjectEntry *> *sceneObjects;
@property (nonatomic, strong) NSArray<U3DSceneObjectEntry *> *filteredSceneObjects;
@property (nonatomic, assign) BOOL hasLoadedSceneOnce;
@property (nonatomic, copy, nullable) NSString *selectedAssemblyFilter;
@property (nonatomic, strong, nullable) U3DClassEntry *currentDetailClass;
@property (nonatomic, strong, nullable) U3DSceneObjectEntry *currentDetailSceneObj;
@property (nonatomic, strong, nullable) U3DSceneObjectEntry *pinnedESPTarget;
@property (nonatomic, strong, nullable) NSArray<U3DSceneObjectEntry *> *cachedVisibleRenderers;
@property (nonatomic, assign) BOOL hasProbedRenderersThisSession;
@property (nonatomic, assign) NSTimeInterval lastRendererProbeTime;
@property (nonatomic, assign) NSTimeInterval lastAutoSceneScanTime;
@property (nonatomic, assign) BOOL isAutoScanningScene;
@property (nonatomic, assign) BOOL showingStaticValues;
@property (nonatomic, assign) BOOL isWatchingDetail;
@property (nonatomic, strong, nullable) NSTimer *watchTimer;
@property (nonatomic, strong, nullable) NSDictionary<NSString *, NSString *> *lastWatchedFieldValues;
@property (nonatomic, strong, nullable) NSMutableSet<NSString *> *recentChangedFieldKeys;
@property (nonatomic, assign) BOOL isLoading;
@property (nonatomic, assign) BOOL isExportingCS;
@property (nonatomic, assign) BOOL didPositionFloatingPill;
@property (nonatomic, assign) NSUInteger toastToken;
@property (nonatomic, assign) NSUInteger panelAnimToken;
@property (nonatomic, assign) NSTimeInterval lastW2STickTime;
@property (nonatomic, assign) NSTimeInterval autoLockedAcquireTime;
@property (nonatomic, copy, nullable) NSString *lastBulletModeNote;
@property (nonatomic, assign) BOOL espRendererDiscoveryPending;
@property (nonatomic, strong) NSDictionary *espBadgeTextAttrs;
@property (nonatomic, strong) NSCache<NSString *, NSNumber *> *espBadgeWidthCache;
@property (nonatomic, strong) NSMutableArray<NSString *> *espLabelLastTexts;
@property (nonatomic, copy, nullable) NSString *espLastCountBadgeText;
@end

@implementation U3DOverlayViewController

- (void)dealloc {
    [_watchTimer invalidate];
    _watchTimer = nil;
    [_freezeTimer invalidate];
    _freezeTimer = nil;
    [_timeScaleLockTimer invalidate];
    _timeScaleLockTimer = nil;
    [_espDisplayLink invalidate];
    _espDisplayLink = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [NSObject cancelPreviousPerformRequestsWithTarget:self];
}

- (nullable UIWindow *)findHostGameWindow {
    UIWindow *normalMatch = nil;
    UIWindow *anyMatch = nil;
    NSArray<UIWindow *> *candidates = nil;
    if (@available(iOS 13.0, *)) {
        if (self.hostWindow.windowScene) {
            candidates = self.hostWindow.windowScene.windows;
        }
    }
    if (!candidates) {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        candidates = [UIApplication sharedApplication].windows;
#pragma clang diagnostic pop
    }
    for (UIWindow *w in candidates) {
        if (w == self.hostWindow || w.hidden || !w.rootViewController) continue;
        if (w.isKeyWindow && w.windowLevel == UIWindowLevelNormal) {
            return w;
        }
        if (!normalMatch && w.windowLevel == UIWindowLevelNormal) {
            normalMatch = w;
        }
        if (!anyMatch) {
            anyMatch = w;
        }
    }
    return normalMatch ?: anyMatch;
}

- (UIInterfaceOrientation)currentHostInterfaceOrientation {
    if (@available(iOS 13.0, *)) {
        UIWindowScene *scene = self.view.window.windowScene ?: self.hostWindow.windowScene;
        if (!scene) {
            scene = [self findHostGameWindow].windowScene;
        }
        if (scene && scene.interfaceOrientation != UIInterfaceOrientationUnknown) {
            return scene.interfaceOrientation;
        }
    }
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    return [UIApplication sharedApplication].statusBarOrientation;
#pragma clang diagnostic pop
}

- (BOOL)shouldAutorotate {
    UIViewController *hostVC = [self findHostGameWindow].rootViewController;
    return hostVC ? [hostVC shouldAutorotate] : NO;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    UIWindow *hostWin = [self findHostGameWindow];
    UIViewController *hostVC = hostWin.rootViewController;
    UIInterfaceOrientationMask vcMask = hostVC ? [hostVC supportedInterfaceOrientations] : 0;

    UIInterfaceOrientationMask appMask = 0;
    UIApplication *app = [UIApplication sharedApplication];
    if (hostWin && [app.delegate respondsToSelector:@selector(application:supportedInterfaceOrientationsForWindow:)]) {
        appMask = [app.delegate application:app supportedInterfaceOrientationsForWindow:hostWin];
    }

    UIInterfaceOrientationMask mask = 0;
    if (appMask != 0 && vcMask != 0) {
        UIInterfaceOrientationMask inter = appMask & vcMask;
        mask = (inter != 0) ? inter : vcMask;
    } else {
        mask = (vcMask != 0) ? vcMask : appMask;
    }

    UIInterfaceOrientation cur = [self currentHostInterfaceOrientation];
    if (mask == 0) {
        return UIInterfaceOrientationIsLandscape(cur)
            ? UIInterfaceOrientationMaskLandscape
            : UIInterfaceOrientationMaskPortrait;
    }

    // 防止面板打开期间因宿主控制器返回宽松旋转掩码而导致横屏游戏被 UIKit 强行竖屏翻转
    if (self.hostWindow.isPanelOpen) {
        if (UIInterfaceOrientationIsLandscape(cur) && (mask & UIInterfaceOrientationMaskLandscape) != 0) {
            return mask & UIInterfaceOrientationMaskLandscape;
        }
        if (UIInterfaceOrientationIsPortrait(cur) && (mask & UIInterfaceOrientationMaskPortrait) != 0) {
            return mask & UIInterfaceOrientationMaskPortrait;
        }
    }
    return mask;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation {
    UIInterfaceOrientation cur = [self currentHostInterfaceOrientation];
    if (cur != UIInterfaceOrientationUnknown) {
        return cur;
    }
    return [super preferredInterfaceOrientationForPresentation];
}

- (BOOL)prefersStatusBarHidden {
    UIViewController *hostVC = [self findHostGameWindow].rootViewController;
    return hostVC ? [hostVC prefersStatusBarHidden] : YES;
}

- (UIStatusBarStyle)preferredStatusBarStyle {
    UIViewController *hostVC = [self findHostGameWindow].rootViewController;
    return hostVC ? [hostVC preferredStatusBarStyle] : UIStatusBarStyleLightContent;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    UIViewController *hostVC = [self findHostGameWindow].rootViewController;
    return hostVC ? [hostVC prefersHomeIndicatorAutoHidden] : NO;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
    self.filteredClasses = @[];
    self.sceneObjects = @[];
    self.filteredSceneObjects = @[];
    self.recentChangedFieldKeys = [NSMutableSet set];
    self.frozenFields = [NSMutableArray array];
    self.espCharactersOnly = YES;
    self.espPartMode = 1;
    self.autoLockFOVRadius = 110.0;
    self.panelScale = 0.88;
    self.espBadgeTextAttrs = @{ NSFontAttributeName: [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightSemibold] };
    self.espBadgeWidthCache = [[NSCache alloc] init];
    self.espBadgeWidthCache.countLimit = 512;
    self.espLabelLastTexts = [NSMutableArray arrayWithCapacity:24];
    for (int i = 0; i < 24; i++) {
        [self.espLabelLastTexts addObject:@""];
    }
    double savedAlpha = [[NSUserDefaults standardUserDefaults] doubleForKey:@"U3DRuntime_PanelBgAlpha"];
    self.panelBgAlpha = (savedAlpha >= 0.10 && savedAlpha <= 1.0) ? (CGFloat)savedAlpha : 0.78;

    [self setupESPPreviewView];
    [self setupFloatingPill];
    [self setupPanel];
    [self setupToast];

    [self updateUIState];
}

- (void)setupESPPreviewView {
    UIView *v = [[UIView alloc] initWithFrame:self.view.bounds];
    v.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    v.backgroundColor = [UIColor clearColor];
    v.userInteractionEnabled = NO;
    v.hidden = YES;
    [self.view addSubview:v];
    self.espPreviewView = v;

    CAShapeLayer *fill = [CAShapeLayer layer];
    fill.strokeColor = [UIColor clearColor].CGColor;
    fill.fillColor = [UIColor colorWithRed:0.15 green:0.85 blue:0.65 alpha:0.035].CGColor;
    [v.layer addSublayer:fill];
    self.espFillLayer = fill;

    CAShapeLayer *shadow = [CAShapeLayer layer];
    shadow.fillColor = [UIColor clearColor].CGColor;
    shadow.strokeColor = [UIColor colorWithWhite:0.0 alpha:0.72].CGColor;
    shadow.lineWidth = 2.8;
    shadow.lineCap = kCALineCapRound;
    shadow.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:shadow];
    self.espShadowLayer = shadow;

    CAShapeLayer *corner = [CAShapeLayer layer];
    corner.fillColor = [UIColor clearColor].CGColor;
    corner.strokeColor = [UIColor colorWithRed:0.20 green:0.96 blue:0.65 alpha:0.95].CGColor;
    corner.lineWidth = 1.5;
    corner.lineCap = kCALineCapRound;
    corner.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:corner];
    self.espCornerLayer = corner;

    CAShapeLayer *enemyCorner = [CAShapeLayer layer];
    enemyCorner.fillColor = [UIColor clearColor].CGColor;
    enemyCorner.strokeColor = [UIColor colorWithRed:1.0 green:0.30 blue:0.31 alpha:0.98].CGColor;
    enemyCorner.lineWidth = 1.6;
    enemyCorner.lineCap = kCALineCapRound;
    enemyCorner.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:enemyCorner];
    self.espEnemyCornerLayer = enemyCorner;

    CAShapeLayer *friendlyCorner = [CAShapeLayer layer];
    friendlyCorner.fillColor = [UIColor clearColor].CGColor;
    friendlyCorner.strokeColor = [UIColor colorWithRed:0.20 green:0.85 blue:0.48 alpha:0.95].CGColor;
    friendlyCorner.lineWidth = 1.5;
    friendlyCorner.lineCap = kCALineCapRound;
    friendlyCorner.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:friendlyCorner];
    self.espFriendlyCornerLayer = friendlyCorner;

    CAShapeLayer *antenna = [CAShapeLayer layer];
    antenna.fillColor = [UIColor clearColor].CGColor;
    antenna.strokeColor = [UIColor colorWithRed:0.25 green:0.88 blue:1.0 alpha:0.62].CGColor;
    antenna.lineWidth = 1.0;
    antenna.lineCap = kCALineCapRound;
    [v.layer addSublayer:antenna];
    self.espAntennaLayer = antenna;

    CAShapeLayer *enemyAntenna = [CAShapeLayer layer];
    enemyAntenna.fillColor = [UIColor clearColor].CGColor;
    enemyAntenna.strokeColor = [UIColor colorWithRed:1.0 green:0.32 blue:0.32 alpha:0.68].CGColor;
    enemyAntenna.lineWidth = 1.1;
    enemyAntenna.lineCap = kCALineCapRound;
    [v.layer addSublayer:enemyAntenna];
    self.espEnemyAntennaLayer = enemyAntenna;

    CAShapeLayer *friendlyAntenna = [CAShapeLayer layer];
    friendlyAntenna.fillColor = [UIColor clearColor].CGColor;
    friendlyAntenna.strokeColor = [UIColor colorWithRed:0.25 green:0.88 blue:0.52 alpha:0.55].CGColor;
    friendlyAntenna.lineWidth = 1.0;
    friendlyAntenna.lineCap = kCALineCapRound;
    [v.layer addSublayer:friendlyAntenna];
    self.espFriendlyAntennaLayer = friendlyAntenna;

    CAShapeLayer *skelShadow = [CAShapeLayer layer];
    skelShadow.fillColor = [UIColor clearColor].CGColor;
    skelShadow.strokeColor = [UIColor colorWithWhite:0.0 alpha:0.65].CGColor;
    skelShadow.lineWidth = 1.8;
    skelShadow.lineCap = kCALineCapRound;
    skelShadow.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:skelShadow];
    self.espSkeletonShadowLayer = skelShadow;

    CAShapeLayer *skel = [CAShapeLayer layer];
    skel.fillColor = [UIColor clearColor].CGColor;
    skel.strokeColor = [UIColor colorWithRed:0.35 green:0.96 blue:0.92 alpha:0.95].CGColor;
    skel.lineWidth = 1.05;
    skel.lineCap = kCALineCapRound;
    skel.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:skel];
    self.espSkeletonLayer = skel;

    CAShapeLayer *enemySkel = [CAShapeLayer layer];
    enemySkel.fillColor = [UIColor clearColor].CGColor;
    enemySkel.strokeColor = [UIColor colorWithRed:1.0 green:0.36 blue:0.34 alpha:0.98].CGColor;
    enemySkel.lineWidth = 1.15;
    enemySkel.lineCap = kCALineCapRound;
    enemySkel.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:enemySkel];
    self.espEnemySkeletonLayer = enemySkel;

    CAShapeLayer *friendlySkel = [CAShapeLayer layer];
    friendlySkel.fillColor = [UIColor clearColor].CGColor;
    friendlySkel.strokeColor = [UIColor colorWithRed:0.26 green:0.92 blue:0.54 alpha:0.95].CGColor;
    friendlySkel.lineWidth = 1.05;
    friendlySkel.lineCap = kCALineCapRound;
    friendlySkel.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:friendlySkel];
    self.espFriendlySkeletonLayer = friendlySkel;

    CAShapeLayer *lockSkel = [CAShapeLayer layer];
    lockSkel.fillColor = [UIColor clearColor].CGColor;
    lockSkel.strokeColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.24 alpha:0.98].CGColor;
    lockSkel.lineWidth = 1.25;
    lockSkel.lineCap = kCALineCapRound;
    lockSkel.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:lockSkel];
    self.espLockSkeletonLayer = lockSkel;

    CAShapeLayer *marker = [CAShapeLayer layer];
    marker.strokeColor = [UIColor colorWithWhite:0.0 alpha:0.85].CGColor;
    marker.fillColor = [UIColor colorWithRed:1.0 green:0.28 blue:0.28 alpha:0.95].CGColor;
    marker.lineWidth = 0.7;
    [v.layer addSublayer:marker];
    self.espMarkerLayer = marker;

    CAShapeLayer *fovCircle = [CAShapeLayer layer];
    fovCircle.fillColor = [UIColor clearColor].CGColor;
    fovCircle.strokeColor = [UIColor colorWithRed:0.35 green:0.88 blue:1.0 alpha:0.42].CGColor;
    fovCircle.lineWidth = 1.1;
    fovCircle.lineDashPattern = @[@5, @4];
    [v.layer addSublayer:fovCircle];
    self.espFovCircleLayer = fovCircle;

    CAShapeLayer *lockLine = [CAShapeLayer layer];
    lockLine.fillColor = [UIColor clearColor].CGColor;
    lockLine.strokeColor = [UIColor colorWithRed:1.0 green:0.82 blue:0.22 alpha:0.75].CGColor;
    lockLine.lineWidth = 1.3;
    lockLine.lineDashPattern = @[@4, @3];
    [v.layer addSublayer:lockLine];
    self.espLockLineLayer = lockLine;

    CAShapeLayer *lockCorner = [CAShapeLayer layer];
    lockCorner.fillColor = [UIColor clearColor].CGColor;
    lockCorner.strokeColor = [UIColor colorWithRed:1.0 green:0.84 blue:0.22 alpha:0.98].CGColor;
    lockCorner.lineWidth = 2.0;
    lockCorner.lineCap = kCALineCapRound;
    lockCorner.lineJoin = kCALineJoinRound;
    [v.layer addSublayer:lockCorner];
    self.espLockCornerLayer = lockCorner;

    CAShapeLayer *lockReticle = [CAShapeLayer layer];
    lockReticle.fillColor = [UIColor colorWithRed:1.0 green:0.26 blue:0.55 alpha:0.18].CGColor;
    lockReticle.strokeColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.26 alpha:0.98].CGColor;
    lockReticle.lineWidth = 1.1;
    [v.layer addSublayer:lockReticle];
    self.espLockReticleLayer = lockReticle;

    NSMutableArray<CATextLayer *> *pool = [NSMutableArray arrayWithCapacity:24];
    CGFloat scale = [UIScreen mainScreen].scale;
    UIFont *lblFont = [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightSemibold];
    CFTypeRef fontRef = (__bridge CFTypeRef)lblFont.fontName;
    for (int i = 0; i < 24; i++) {
        CATextLayer *lbl = [CATextLayer layer];
        lbl.contentsScale = scale;
        lbl.font = fontRef;
        lbl.fontSize = 9.5;
        lbl.alignmentMode = kCAAlignmentCenter;
        lbl.foregroundColor = [UIColor colorWithRed:0.30 green:0.98 blue:0.70 alpha:1.0].CGColor;
        lbl.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.58].CGColor;
        lbl.cornerRadius = 3.0;
        lbl.hidden = YES;
        [v.layer addSublayer:lbl];
        [pool addObject:lbl];
    }
    self.espLabelPool = pool;

    UILabel *countBadge = [[UILabel alloc] init];
    countBadge.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightBold];
    countBadge.textColor = [UIColor whiteColor];
    countBadge.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:0.78];
    countBadge.textAlignment = NSTextAlignmentCenter;
    countBadge.layer.cornerRadius = 11;
    countBadge.layer.borderWidth = 0.9;
    countBadge.layer.borderColor = [UIColor colorWithRed:0.35 green:0.88 blue:1.0 alpha:0.65].CGColor;
    countBadge.clipsToBounds = YES;
    countBadge.hidden = YES;
    [v addSubview:countBadge];
    self.espCountBadgeLabel = countBadge;
}

- (void)layoutTableHeaderView:(UITableView *)tv {
    if (!tv || !tv.tableHeaderView) return;
    UIView *hdr = tv.tableHeaderView;
    CGFloat width = tv.bounds.size.width;
    if (width <= 10.0) {
        width = self.panelWidthConstraint.constant;
    }
    if (width <= 10.0) return;

    CGRect f = hdr.frame;
    f.size.width = width;
    hdr.frame = f;
    [hdr setNeedsLayout];
    [hdr layoutIfNeeded];
    CGSize fit = [hdr systemLayoutSizeFittingSize:CGSizeMake(width, UILayoutFittingCompressedSize.height)
                    withHorizontalFittingPriority:UILayoutPriorityRequired
                          verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
    CGFloat targetH = ceil(MAX(44.0, fit.height));
    if (fabs(hdr.frame.size.height - targetH) > 0.5 || fabs(hdr.frame.size.width - width) > 0.5) {
        hdr.frame = CGRectMake(0, 0, width, targetH);
        tv.tableHeaderView = hdr;
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.floatingPill || self.view.bounds.size.width <= 0 || self.view.bounds.size.height <= 0) {
        return;
    }
    UIEdgeInsets insets = self.view.safeAreaInsets;
    if (!self.didPositionFloatingPill) {
        self.didPositionFloatingPill = YES;
        self.floatingPill.frame = CGRectMake(self.view.bounds.size.width - insets.right - 64,
                                             MAX(insets.top + 16, 130),
                                             48,
                                             48);
    } else {
        [self clampFloatingPillToSafeArea];
    }
    [self updatePanelFrameConstraints];
    if (self.espCountBadgeLabel && !self.espCountBadgeLabel.hidden) {
        CGFloat badgeW = MAX(120.0, MIN(260.0, self.espCountBadgeLabel.frame.size.width));
        self.espCountBadgeLabel.frame = CGRectMake((self.view.bounds.size.width - badgeW) * 0.5, MAX(insets.top + 8, 12), badgeW, 24);
    }
    [self layoutTableHeaderView:self.sceneTableView];
    [self layoutTableHeaderView:self.assembliesTableView];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    __weak U3DOverlayViewController *weakSelf = self;
    [coordinator animateAlongsideTransition:^(__unused id<UIViewControllerTransitionCoordinatorContext> ctx) {
        [weakSelf updatePanelFrameConstraints];
    } completion:nil];
}

- (void)updatePanelFrameConstraints {
    if (!self.panelWidthConstraint || !self.panelHeightConstraint) return;
    CGRect safeFrame = self.view.safeAreaLayoutGuide.layoutFrame;
    if (safeFrame.size.width <= 0 || safeFrame.size.height <= 0) {
        safeFrame = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    }
    if (safeFrame.size.width <= 0 || safeFrame.size.height <= 0) return;

    BOOL isLandscape = safeFrame.size.width > safeFrame.size.height;
    if (!self.panelDidManualResize) {
        self.panelScale = isLandscape ? 0.72 : 0.92;
    }
    CGFloat wRatio = MIN(0.96, MAX(0.45, self.panelScale));
    CGFloat hRatio = isLandscape ? MIN(0.92, MAX(0.54, self.panelScale + 0.12)) : MIN(0.90, MAX(0.45, self.panelScale));
    CGFloat minW = MIN(300.0, safeFrame.size.width * 0.96);
    CGFloat minH = MIN(220.0, safeFrame.size.height * 0.92);
    CGFloat targetW = MAX(minW, MIN(safeFrame.size.width * 0.96, safeFrame.size.width * wRatio));
    CGFloat targetH = MAX(minH, MIN(safeFrame.size.height * 0.92, safeFrame.size.height * hRatio));

    self.panelWidthConstraint.constant = round(targetW);
    self.panelHeightConstraint.constant = round(targetH);

    CGFloat maxOffsetX = MAX(0.0, (safeFrame.size.width - targetW) * 0.5);
    CGFloat maxOffsetY = MAX(0.0, (safeFrame.size.height - targetH) * 0.5);
    self.panelCenterXConstraint.constant = MAX(-maxOffsetX, MIN(maxOffsetX, self.panelCenterXConstraint.constant));
    self.panelCenterYConstraint.constant = MAX(-maxOffsetY, MIN(maxOffsetY, self.panelCenterYConstraint.constant));
}

- (void)clampFloatingPillToSafeArea {
    UIEdgeInsets insets = self.view.safeAreaInsets;
    CGFloat halfW = self.floatingPill.bounds.size.width * 0.5 + 6;
    CGFloat halfH = self.floatingPill.bounds.size.height * 0.5 + 6;
    CGFloat minX = insets.left + halfW;
    CGFloat maxX = MAX(minX, self.view.bounds.size.width - insets.right - halfW);
    CGFloat minY = insets.top + halfH;
    CGFloat maxY = MAX(minY, self.view.bounds.size.height - insets.bottom - halfH);
    CGPoint c = self.floatingPill.center;
    c.x = MAX(minX, MIN(maxX, c.x));
    c.y = MAX(minY, MIN(maxY, c.y));
    self.floatingPill.center = c;
}

- (NSString *)customAssetPathForKind:(NSInteger)kind {
    NSArray<NSString *> *paths = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES);
    NSString *baseDir = paths.firstObject ?: NSTemporaryDirectory();
    NSString *assetDir = [baseDir stringByAppendingPathComponent:@"u3druntime"];
    [[NSFileManager defaultManager] createDirectoryAtPath:assetDir withIntermediateDirectories:YES attributes:nil error:nil];
    return [assetDir stringByAppendingPathComponent:(kind == 1 ? @"custom_floating_icon.png" : @"custom_panel_bg.png")];
}

- (UIImage *)downscaleImage:(UIImage *)image maxDimension:(CGFloat)maxDim {
    if (!image || image.size.width <= 0 || image.size.height <= 0) return image;
    CGFloat srcMax = MAX(image.size.width, image.size.height);
    if (srcMax <= maxDim && image.imageOrientation == UIImageOrientationUp) return image;
    CGFloat scaleFactor = (srcMax > maxDim) ? (maxDim / srcMax) : 1.0;
    CGSize targetSize = CGSizeMake(MAX(1.0, round(image.size.width * scaleFactor)),
                                   MAX(1.0, round(image.size.height * scaleFactor)));
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat defaultFormat];
    fmt.scale = 1.0;
    fmt.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:targetSize format:fmt];
    return [renderer imageWithActions:^(__unused UIGraphicsImageRendererContext *ctx) {
        [image drawInRect:CGRectMake(0, 0, targetSize.width, targetSize.height)];
    }];
}

- (nullable UIImage *)loadCustomImageForKind:(NSInteger)kind {
    NSData *data = [NSData dataWithContentsOfFile:[self customAssetPathForKind:kind]];
    return (data.length > 0) ? [UIImage imageWithData:data] : nil;
}

- (BOOL)saveCustomImage:(UIImage *)image forKind:(NSInteger)kind {
    if (!image) return NO;
    UIImage *normalized = [self downscaleImage:image maxDimension:(kind == 1 ? 256.0 : 1400.0)];
    NSData *png = UIImagePNGRepresentation(normalized);
    if (png.length == 0) return NO;
    return [png writeToFile:[self customAssetPathForKind:kind] atomically:YES];
}

- (void)clearCustomImageForKind:(NSInteger)kind {
    [[NSFileManager defaultManager] removeItemAtPath:[self customAssetPathForKind:kind] error:nil];
}

- (void)updateFloatingPillAppearance {
    if (!self.floatingPill) return;
    if (self.isW2SActive) {
        self.floatingPill.layer.borderColor = [UIColor colorWithRed:0.25 green:0.92 blue:0.78 alpha:0.98].CGColor;
    } else {
        self.floatingPill.layer.borderColor = U3DCyanAccent().CGColor;
    }
    if (self.hasCustomIcon && self.pillAvatarImageView.image) {
        self.pillAvatarImageView.hidden = NO;
        [self.floatingPill setTitle:@"" forState:UIControlStateNormal];
    } else {
        self.pillAvatarImageView.hidden = YES;
        [self.floatingPill setTitle:@"U3D" forState:UIControlStateNormal];
    }
}

- (void)applyCustomFloatingIconImage:(nullable UIImage *)img {
    self.hasCustomIcon = (img != nil);
    self.pillAvatarImageView.image = img;
    [self updateFloatingPillAppearance];
}

- (void)applyCustomBackgroundImage:(nullable UIImage *)img {
    self.hasCustomBackground = (img != nil);
    self.panelBgImageView.image = img;
    self.panelBgImageView.hidden = !self.hasCustomBackground;
    self.panelBgScrimView.hidden = !self.hasCustomBackground;
    [self applyPanelBackgroundAlpha:self.panelBgAlpha save:NO];
}

- (void)setupFloatingPill {
    CGFloat size = 48.0;
    UIButton *pill = [UIButton buttonWithType:UIButtonTypeCustom];
    pill.frame = CGRectMake(MAX(16, self.view.bounds.size.width - 64), 130, size, size);
    pill.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.15 alpha:0.92];
    pill.layer.cornerRadius = size * 0.5;
    pill.layer.borderWidth = 1.6;
    pill.layer.shadowColor = [UIColor blackColor].CGColor;
    pill.layer.shadowOpacity = 0.42;
    pill.layer.shadowRadius = 6;
    pill.layer.shadowOffset = CGSizeMake(0, 2);
    [pill setTitleColor:U3DCyanAccent() forState:UIControlStateNormal];
    pill.titleLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightBold];

    UIImageView *avatarView = [[UIImageView alloc] initWithFrame:pill.bounds];
    avatarView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    avatarView.contentMode = UIViewContentModeScaleAspectFill;
    avatarView.layer.cornerRadius = size * 0.5;
    avatarView.layer.masksToBounds = YES;
    avatarView.userInteractionEnabled = NO;
    [pill addSubview:avatarView];
    self.pillAvatarImageView = avatarView;

    [pill addTarget:self action:@selector(openPanel) forControlEvents:UIControlEventTouchUpInside];
    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePillPan:)];
    [pill addGestureRecognizer:pan];

    [self.view addSubview:pill];
    self.floatingPill = pill;
    self.hostWindow.floatingPill = pill;
    [self applyCustomFloatingIconImage:[self loadCustomImageForKind:1]];
}

- (void)handlePillPan:(UIPanGestureRecognizer *)pan {
    CGPoint tr = [pan translationInView:self.view];
    self.floatingPill.center = CGPointMake(self.floatingPill.center.x + tr.x, self.floatingPill.center.y + tr.y);
    [self clampFloatingPillToSafeArea];
    [pan setTranslation:CGPointZero inView:self.view];
}

- (void)setupPanel {
    UIView *backdrop = [[UIView alloc] initWithFrame:self.view.bounds];
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.26];
    backdrop.hidden = YES;
    backdrop.alpha = 0;
    UITapGestureRecognizer *dismissTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(closePanel)];
    [backdrop addGestureRecognizer:dismissTap];
    [self.view addSubview:backdrop];
    self.dimBackdrop = backdrop;

    [self setupPanelOpacityAndBgIntoPanelView];
}

- (void)applyPanelBackgroundAlpha:(CGFloat)alpha save:(BOOL)save {
    CGFloat a = MIN(1.0, MAX(0.10, alpha));
    self.panelBgAlpha = a;
    if (save) {
        [[NSUserDefaults standardUserDefaults] setDouble:(double)a forKey:@"U3DRuntime_PanelBgAlpha"];
    }
    self.panelBgImageView.alpha = self.hasCustomBackground ? a : 0.0;
    self.panelBgScrimView.alpha = self.hasCustomBackground ? MIN(0.76, MAX(0.12, a * 0.54)) : 0.0;
    CGFloat panelAlpha = self.hasCustomBackground ? MIN(0.92, MAX(0.18, a * 0.82)) : MIN(0.96, MAX(0.24, a * 0.94));
    self.panelView.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:panelAlpha];
    self.panelHeaderView.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:MIN(0.88, MAX(0.28, a * 0.72))];
    NSInteger pct = (NSInteger)llround(a * 100.0);
    [self.panelOpacityBtn setTitle:[NSString stringWithFormat:@"透:%ld%%", (long)pct] forState:UIControlStateNormal];
    self.panelOpacityLabel.text = [NSString stringWithFormat:@"透%ld%%", (long)pct];
}

- (void)handlePickedImage:(nullable UIImage *)img forKind:(NSInteger)kind {
    if (!img) {
        [self showToast:@"未能读取图片"];
        return;
    }
    if (![self saveCustomImage:img forKind:kind]) {
        [self showToast:@"保存图片失败"];
        return;
    }
    if (kind == 1) {
        [self applyCustomFloatingIconImage:img];
        [self showToast:@"已应用自定义悬浮图标"];
    } else {
        [self applyCustomBackgroundImage:img];
        [self showToast:@"已应用自定义面板背景"];
    }
}

- (void)presentPhotoLibraryPickerForKind:(NSInteger)kind {
    if (@available(iOS 14.0, *)) {
        PHPickerConfiguration *config = [[PHPickerConfiguration alloc] init];
        config.selectionLimit = 1;
        config.filter = [PHPickerFilter imagesFilter];
        PHPickerViewController *picker = [[PHPickerViewController alloc] initWithConfiguration:config];
        U3DPhotoPickerRelay *relay = [[U3DPhotoPickerRelay alloc] init];
        __weak U3DOverlayViewController *weakSelf = self;
        relay.completion = ^(UIImage * _Nullable image, BOOL cancelled) {
            U3DOverlayViewController *strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.photoPickerRelay = nil;
            [strongSelf.hostWindow endTemporaryKeySession];
            if (!cancelled) {
                [strongSelf handlePickedImage:image forKind:kind];
            }
        };
        picker.delegate = relay;
        picker.presentationController.delegate = relay;
        self.photoPickerRelay = relay;
        [self.hostWindow beginTemporaryKeySession];
        [self presentViewController:picker animated:YES completion:nil];
        return;
    }
    [self presentDocumentImagePickerForKind:kind];
}

- (void)presentDocumentImagePickerForKind:(NSInteger)kind {
    self.pendingImagePickerKind = kind;
    UIDocumentPickerViewController *picker = nil;
    if (@available(iOS 14.0, *)) {
        picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeImage] asCopy:YES];
    } else {
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        picker = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.image"] inMode:UIDocumentPickerModeImport];
#pragma clang diagnostic pop
    }
    picker.delegate = self;
    picker.presentationController.delegate = self;
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(__unused UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    [self.hostWindow endTemporaryKeySession];
    NSURL *url = urls.firstObject;
    if (!url) return;
    BOOL scoped = [url startAccessingSecurityScopedResource];
    NSData *data = [NSData dataWithContentsOfURL:url];
    if (scoped) [url stopAccessingSecurityScopedResource];
    UIImage *img = (data.length > 0) ? [UIImage imageWithData:data] : nil;
    [self handlePickedImage:img forKind:self.pendingImagePickerKind];
}

- (void)documentPickerWasCancelled:(__unused UIDocumentPickerViewController *)controller {
    [self.hostWindow endTemporaryKeySession];
}

- (void)presentCustomImageMenuForKind:(NSInteger)kind sourceView:(UIView *)srcView {
    NSString *title = (kind == 1) ? @"自定义悬浮球图标" : @"自定义面板背景";
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title
                                                                   message:@"支持相册、Files 文件或剪贴板导入"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    if (@available(iOS 14.0, *)) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"从相册选择图片" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self.hostWindow endTemporaryKeySession];
            [self presentPhotoLibraryPickerForKind:kind];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"从文件导入图片" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
        [self presentDocumentImagePickerForKind:kind];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"从剪贴板导入图片" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
        UIImage *clipImg = [UIPasteboard generalPasteboard].image;
        if (!clipImg) {
            NSData *clipData = [[UIPasteboard generalPasteboard] dataForPasteboardType:@"public.image"];
            if (clipData.length > 0) clipImg = [UIImage imageWithData:clipData];
        }
        if (clipImg) {
            [self handlePickedImage:clipImg forKind:kind];
        } else {
            [self showToast:@"剪贴板中没有可用图片"];
        }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"恢复默认 (清除图片)" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
        [self clearCustomImageForKind:kind];
        if (kind == 1) {
            [self applyCustomFloatingIconImage:nil];
            [self showToast:@"已恢复默认悬浮图标"];
        } else {
            [self applyCustomBackgroundImage:nil];
            [self showToast:@"已清除自定义背景"];
        }
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (sheet.popoverPresentationController && srcView) {
        sheet.popoverPresentationController.sourceView = srcView;
        sheet.popoverPresentationController.sourceRect = srcView.bounds;
        sheet.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onTapCustomizeBackground:(UIButton *)sender {
    [self presentCustomImageMenuForKind:0 sourceView:sender];
}

- (void)onTapCustomizeIcon:(UIButton *)sender {
    [self presentCustomImageMenuForKind:1 sourceView:sender];
}

- (void)onTapToggleOpacityBar {
    self.panelOpacityBarOpen = !self.panelOpacityBarOpen;
    self.panelOpacityBar.hidden = !self.panelOpacityBarOpen;
    self.panelOpacityBarHeightConstraint.constant = self.panelOpacityBarOpen ? 36.0 : 0.0;
    [UIView animateWithDuration:0.16 animations:^{
        [self.panelView layoutIfNeeded];
    }];
}

- (void)onTapOpenJSConsole {
    if (NSClassFromString(@"JSBridgeCore") == nil && NSClassFromString(@"JSScriptLoader") == nil) {
        [self showToast:@"当前进程未挂载 jsruntime.dylib"];
        return;
    }
    [self closePanel];
    [[NSNotificationCenter defaultCenter] postNotificationName:@"MachKitToggleJSConsoleNotification" object:nil];
}

- (void)onExternalClosePanelNotification {
    if (self.hostWindow.isPanelOpen) {
        [self closePanel];
    }
}

- (void)onPanelOpacitySliderChanged:(UISlider *)sender {
    [self applyPanelBackgroundAlpha:sender.value save:YES];
}

- (void)setupPanelOpacityAndBgIntoPanelView {
    UIView *panel = [[UIView alloc] init];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    panel.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:0.84];
    panel.layer.cornerRadius = 16;
    panel.layer.borderWidth = 1.0;
    panel.layer.borderColor = [UIColor colorWithRed:0.35 green:0.78 blue:1.0 alpha:0.45].CGColor;
    panel.clipsToBounds = YES;
    panel.hidden = YES;
    panel.alpha = 0;
    [self.view addSubview:panel];
    self.panelView = panel;
    self.hostWindow.panelContainer = panel;

    UIImageView *bgImgView = [[UIImageView alloc] init];
    bgImgView.translatesAutoresizingMaskIntoConstraints = NO;
    bgImgView.contentMode = UIViewContentModeScaleAspectFill;
    bgImgView.clipsToBounds = YES;
    [panel addSubview:bgImgView];
    self.panelBgImageView = bgImgView;

    UIView *bgScrim = [[UIView alloc] init];
    bgScrim.translatesAutoresizingMaskIntoConstraints = NO;
    bgScrim.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.10 alpha:1.0];
    bgScrim.userInteractionEnabled = NO;
    [panel addSubview:bgScrim];
    self.panelBgScrimView = bgScrim;

    UIPinchGestureRecognizer *pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handlePanelPinch:)];
    [panel addGestureRecognizer:pinch];

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    self.panelCenterXConstraint = [panel.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor constant:0];
    self.panelCenterYConstraint = [panel.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor constant:0];
    self.panelWidthConstraint = [panel.widthAnchor constraintEqualToConstant:340];
    self.panelHeightConstraint = [panel.heightAnchor constraintEqualToConstant:460];
    [NSLayoutConstraint activateConstraints:@[
        self.panelCenterXConstraint,
        self.panelCenterYConstraint,
        self.panelWidthConstraint,
        self.panelHeightConstraint,
        [bgImgView.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [bgImgView.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [bgImgView.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [bgImgView.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor],
        [bgScrim.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [bgScrim.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [bgScrim.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [bgScrim.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor]
    ]];

    UIView *header = [[UIView alloc] init];
    header.translatesAutoresizingMaskIntoConstraints = NO;
    header.backgroundColor = [UIColor colorWithRed:0.08 green:0.10 blue:0.16 alpha:0.55];
    [panel addSubview:header];
    self.panelHeaderView = header;

    UIPanGestureRecognizer *headerPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handleHeaderPan:)];
    [header addGestureRecognizer:headerPan];
    UITapGestureRecognizer *headerDoubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleHeaderDoubleTap:)];
    headerDoubleTap.numberOfTapsRequired = 2;
    [header addGestureRecognizer:headerDoubleTap];

    self.titleLabel = [[UILabel alloc] init];
    self.titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.titleLabel.text = @"u3druntime @shuishiss";
    self.titleLabel.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightBold];
    self.titleLabel.textColor = [UIColor whiteColor];
    [self.titleLabel setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [header addSubview:self.titleLabel];

    self.panelOpacityBtn = [self makePillButtonWithTitle:@"透:78%" color:U3DCyanAccent() action:@selector(onTapToggleOpacityBar)];
    self.panelSizeBtn = [self makePillButtonWithTitle:@"缩放" color:[UIColor systemIndigoColor] action:@selector(onTapCyclePanelSize)];
    self.refreshAllButton = [self makePillButtonWithTitle:@"刷新" color:[UIColor systemTealColor] action:@selector(onTapRefreshAll)];
    self.exportButton = [self makePillButtonWithTitle:@"导出" color:[UIColor systemGreenColor] action:@selector(onTapExportMenu)];
    UIButton *closeBtn = [self makePillButtonWithTitle:@"收起" color:[UIColor systemGrayColor] action:@selector(closePanel)];

    NSMutableArray<UIButton *> *headerButtons = [NSMutableArray array];
    if (NSClassFromString(@"JSBridgeCore") != nil) {
        UIButton *jsBtn = [self makePillButtonWithTitle:@"JS" color:[UIColor systemYellowColor] action:@selector(onTapOpenJSConsole)];
        [headerButtons addObject:jsBtn];
    }
    [headerButtons addObjectsFromArray:@[self.panelOpacityBtn, self.panelSizeBtn, self.refreshAllButton, self.exportButton, closeBtn]];
    for (UIButton *hb in headerButtons) {
        hb.contentEdgeInsets = UIEdgeInsetsMake(4.5, 7, 4.5, 7);
        hb.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
    }

    UIStackView *btnStack = [[UIStackView alloc] initWithArrangedSubviews:headerButtons];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onExternalClosePanelNotification)
                                                 name:@"MachKitCloseU3DPanelNotification"
                                               object:nil];
    btnStack.translatesAutoresizingMaskIntoConstraints = NO;
    btnStack.spacing = 3.5;
    [btnStack setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [btnStack setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [header addSubview:btnStack];

    self.subtitleLabel = [[UILabel alloc] init];
    self.subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    self.subtitleLabel.text = @"准备采集 (双指缩放面板 / 拖动顶栏)";
    self.subtitleLabel.font = [UIFont monospacedSystemFontOfSize:10.0 weight:UIFontWeightMedium];
    self.subtitleLabel.textColor = U3DCyanAccent();
    self.subtitleLabel.numberOfLines = 1;
    self.subtitleLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
    [header addSubview:self.subtitleLabel];

    UIView *opacityBar = [[UIView alloc] init];
    opacityBar.translatesAutoresizingMaskIntoConstraints = NO;
    opacityBar.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.13 alpha:0.70];
    opacityBar.clipsToBounds = YES;
    opacityBar.hidden = YES;
    [panel addSubview:opacityBar];
    self.panelOpacityBar = opacityBar;

    UILabel *opLbl = [[UILabel alloc] init];
    opLbl.translatesAutoresizingMaskIntoConstraints = NO;
    opLbl.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightBold];
    opLbl.textColor = U3DCyanAccent();
    opLbl.text = @"透78%";
    [opLbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [opacityBar addSubview:opLbl];
    self.panelOpacityLabel = opLbl;

    UISlider *opSlider = [[UISlider alloc] init];
    opSlider.translatesAutoresizingMaskIntoConstraints = NO;
    opSlider.minimumValue = 0.10f;
    opSlider.maximumValue = 1.00f;
    opSlider.value = (float)self.panelBgAlpha;
    opSlider.minimumTrackTintColor = U3DCyanAccent();
    [opSlider addTarget:self action:@selector(onPanelOpacitySliderChanged:) forControlEvents:UIControlEventValueChanged];
    [opacityBar addSubview:opSlider];
    self.panelOpacitySlider = opSlider;

    UIButton *bgBtn = [self makePillButtonWithTitle:@"背景" color:U3DCyanAccent() action:@selector(onTapCustomizeBackground:)];
    bgBtn.translatesAutoresizingMaskIntoConstraints = NO;
    bgBtn.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
    bgBtn.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
    [opacityBar addSubview:bgBtn];

    UIButton *iconBtn = [self makePillButtonWithTitle:@"图标" color:[UIColor systemTealColor] action:@selector(onTapCustomizeIcon:)];
    iconBtn.translatesAutoresizingMaskIntoConstraints = NO;
    iconBtn.contentEdgeInsets = UIEdgeInsetsMake(4, 8, 4, 8);
    iconBtn.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
    [opacityBar addSubview:iconBtn];

    [NSLayoutConstraint activateConstraints:@[
        [opLbl.leadingAnchor constraintEqualToAnchor:opacityBar.leadingAnchor constant:12],
        [opLbl.centerYAnchor constraintEqualToAnchor:opacityBar.centerYAnchor],
        [opSlider.leadingAnchor constraintEqualToAnchor:opLbl.trailingAnchor constant:8],
        [opSlider.centerYAnchor constraintEqualToAnchor:opacityBar.centerYAnchor],
        [bgBtn.leadingAnchor constraintEqualToAnchor:opSlider.trailingAnchor constant:8],
        [bgBtn.centerYAnchor constraintEqualToAnchor:opacityBar.centerYAnchor],
        [iconBtn.leadingAnchor constraintEqualToAnchor:bgBtn.trailingAnchor constant:6],
        [iconBtn.trailingAnchor constraintEqualToAnchor:opacityBar.trailingAnchor constant:-12],
        [iconBtn.centerYAnchor constraintEqualToAnchor:opacityBar.centerYAnchor]
    ]];

    self.panelOpacityBarHeightConstraint = [opacityBar.heightAnchor constraintEqualToConstant:0.0];

    UIView *tabBar = [[UIView alloc] init];
    tabBar.translatesAutoresizingMaskIntoConstraints = NO;
    tabBar.backgroundColor = [UIColor colorWithRed:0.12 green:0.16 blue:0.24 alpha:0.55];
    tabBar.layer.cornerRadius = 18.0;
    tabBar.layer.borderWidth = 0.75;
    tabBar.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;
    [panel addSubview:tabBar];
    self.tabBarContainer = tabBar;

    UIStackView *tabStack = [[UIStackView alloc] init];
    tabStack.translatesAutoresizingMaskIntoConstraints = NO;
    tabStack.axis = UILayoutConstraintAxisHorizontal;
    tabStack.distribution = UIStackViewDistributionFillEqually;
    tabStack.spacing = 5.0;
    [tabBar addSubview:tabStack];

    [NSLayoutConstraint activateConstraints:@[
        [tabStack.topAnchor constraintEqualToAnchor:tabBar.topAnchor constant:3.0],
        [tabStack.leadingAnchor constraintEqualToAnchor:tabBar.leadingAnchor constant:3.0],
        [tabStack.trailingAnchor constraintEqualToAnchor:tabBar.trailingAnchor constant:-3.0],
        [tabStack.bottomAnchor constraintEqualToAnchor:tabBar.bottomAnchor constant:-3.0]
    ]];

    NSArray<NSString *> *tabTitles = @[@"相机矩阵", @"场景对象", @"类与方法", @"程序集/模块"];
    NSMutableArray<UIButton *> *createdTabButtons = [NSMutableArray arrayWithCapacity:tabTitles.count];
    for (NSUInteger i = 0; i < tabTitles.count; i++) {
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        btn.translatesAutoresizingMaskIntoConstraints = NO;
        btn.tag = (NSInteger)i;
        [btn setTitle:tabTitles[i] forState:UIControlStateNormal];
        btn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
        btn.titleLabel.adjustsFontSizeToFitWidth = YES;
        btn.titleLabel.minimumScaleFactor = 0.85;
        btn.layer.cornerRadius = 15.0;
        btn.clipsToBounds = NO;
        [btn addTarget:self action:@selector(onTabButtonTapped:) forControlEvents:UIControlEventTouchUpInside];
        [tabStack addArrangedSubview:btn];
        [createdTabButtons addObject:btn];
    }
    self.tabButtons = [createdTabButtons copy];
    self.selectedTabIndex = 0;
    [self updateTabButtonsAppearanceAnimated:NO];

    UIView *contentHost = [[UIView alloc] init];
    contentHost.translatesAutoresizingMaskIntoConstraints = NO;
    [panel addSubview:contentHost];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:panel.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],

        [self.titleLabel.topAnchor constraintEqualToAnchor:header.topAnchor constant:10],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:14],
        [self.titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:btnStack.leadingAnchor constant:-6],

        [btnStack.centerYAnchor constraintEqualToAnchor:self.titleLabel.centerYAnchor],
        [btnStack.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-10],

        [self.subtitleLabel.topAnchor constraintEqualToAnchor:self.titleLabel.bottomAnchor constant:5],
        [self.subtitleLabel.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:14],
        [self.subtitleLabel.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-12],
        [self.subtitleLabel.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-9],

        [opacityBar.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [opacityBar.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [opacityBar.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        self.panelOpacityBarHeightConstraint,

        [self.tabBarContainer.topAnchor constraintEqualToAnchor:opacityBar.bottomAnchor constant:6],
        [self.tabBarContainer.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor constant:12],
        [self.tabBarContainer.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor constant:-12],
        [self.tabBarContainer.heightAnchor constraintEqualToConstant:36],

        [contentHost.topAnchor constraintEqualToAnchor:self.tabBarContainer.bottomAnchor constant:8],
        [contentHost.leadingAnchor constraintEqualToAnchor:panel.leadingAnchor],
        [contentHost.trailingAnchor constraintEqualToAnchor:panel.trailingAnchor],
        [contentHost.bottomAnchor constraintEqualToAnchor:panel.bottomAnchor]
    ]];

    [self applyCustomBackgroundImage:[self loadCustomImageForKind:0]];
    [self setupCameraTabIn:contentHost];
    [self setupSceneTabIn:contentHost];
    [self setupClassesTabIn:contentHost];
    [self setupAssembliesTabIn:contentHost];
    [self setupClassDetailPaneIn:contentHost];
    [self syncActiveTabVisibility];
    [self updatePanelFrameConstraints];
}

- (void)handlePanelPinch:(UIPinchGestureRecognizer *)pinch {
    if (pinch.state == UIGestureRecognizerStateBegan) {
        self.pinchStartScale = self.panelScale > 0.1 ? self.panelScale : 0.86;
    } else if (pinch.state == UIGestureRecognizerStateChanged) {
        self.panelDidManualResize = YES;
        self.panelScale = MIN(0.96, MAX(0.45, self.pinchStartScale * pinch.scale));
        [self updatePanelFrameConstraints];
        [self.view layoutIfNeeded];
    }
}

- (void)handleHeaderPan:(UIPanGestureRecognizer *)pan {
    CGPoint tr = [pan translationInView:self.view];
    self.panelCenterXConstraint.constant += tr.x;
    self.panelCenterYConstraint.constant += tr.y;
    [pan setTranslation:CGPointZero inView:self.view];
    [self updatePanelFrameConstraints];
}

- (void)handleHeaderDoubleTap:(__unused UITapGestureRecognizer *)tap {
    self.panelDidManualResize = NO;
    self.panelCenterXConstraint.constant = 0;
    self.panelCenterYConstraint.constant = 0;
    [UIView animateWithDuration:0.20 animations:^{
        [self updatePanelFrameConstraints];
        [self.view layoutIfNeeded];
    }];
    [self showToast:@"已重置面板位置与大小"];
}

- (void)onTapCyclePanelSize {
    self.panelDidManualResize = YES;
    NSString *label = @"大";
    if (self.panelScale > 0.85) {
        self.panelScale = 0.60;
        label = @"小";
    } else if (self.panelScale > 0.70) {
        self.panelScale = 0.94;
        label = @"大";
    } else {
        self.panelScale = 0.76;
        label = @"中";
    }
    [UIView animateWithDuration:0.18 animations:^{
        [self updatePanelFrameConstraints];
        [self.view layoutIfNeeded];
    }];
    [self showToast:[NSString stringWithFormat:@"面板大小: %@ (也可双指捏合)", label]];
}

- (UIButton *)makePillButtonWithTitle:(NSString *)title color:(UIColor *)color action:(SEL)sel {
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
    [btn setTitle:title forState:UIControlStateNormal];
    [btn setTitleColor:color forState:UIControlStateNormal];
    btn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
    btn.titleLabel.lineBreakMode = NSLineBreakByClipping;
    btn.backgroundColor = [color colorWithAlphaComponent:0.16];
    btn.layer.cornerRadius = 11;
    btn.contentEdgeInsets = UIEdgeInsetsMake(5, 10, 5, 10);
    [btn setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [btn setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [btn addTarget:self action:sel forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (UIView *)makeCardWithTitle:(NSString *)title
                        badge:(UILabel * _Nullable * _Nullable)outBadge
                     textView:(UITextView * _Nonnull * _Nonnull)outTextView
                    copyTitle:(NSString * _Nullable)copyTitle
                   copyAction:(SEL _Nullable)copyAction {
    UIView *card = [[UIView alloc] init];
    card.translatesAutoresizingMaskIntoConstraints = NO;
    card.backgroundColor = [UIColor colorWithRed:0.08 green:0.11 blue:0.16 alpha:0.68];
    card.layer.cornerRadius = 12;
    card.layer.borderWidth = 0.7;
    card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;

    UILabel *lbl = [[UILabel alloc] init];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    lbl.text = title;
    lbl.font = [UIFont systemFontOfSize:12 weight:UIFontWeightBold];
    lbl.textColor = [UIColor colorWithRed:0.65 green:0.86 blue:1.0 alpha:1.0];
    [card addSubview:lbl];

    UIView *rightAnchorView = lbl;
    if (outBadge) {
        UILabel *badge = [[UILabel alloc] init];
        badge.translatesAutoresizingMaskIntoConstraints = NO;
        badge.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightBold];
        badge.textColor = [UIColor colorWithRed:0.40 green:0.95 blue:0.65 alpha:1.0];
        badge.backgroundColor = [UIColor colorWithRed:0.12 green:0.35 blue:0.22 alpha:0.65];
        badge.layer.cornerRadius = 6;
        badge.clipsToBounds = YES;
        badge.text = @"";
        badge.hidden = YES;
        [card addSubview:badge];
        *outBadge = badge;
        [NSLayoutConstraint activateConstraints:@[
            [badge.topAnchor constraintEqualToAnchor:lbl.bottomAnchor constant:4],
            [badge.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12]
        ]];
        rightAnchorView = badge;
    }

    if (copyTitle && copyAction) {
        UIButton *cBtn = [self makePillButtonWithTitle:copyTitle color:U3DCyanAccent() action:copyAction];
        cBtn.translatesAutoresizingMaskIntoConstraints = NO;
        [card addSubview:cBtn];
        [NSLayoutConstraint activateConstraints:@[
            [cBtn.centerYAnchor constraintEqualToAnchor:lbl.centerYAnchor],
            [cBtn.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10]
        ]];
    }

    UITextView *tv = [[UITextView alloc] init];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.editable = NO;
    tv.scrollEnabled = NO;
    tv.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.09 alpha:0.68];
    tv.textColor = [UIColor colorWithWhite:0.93 alpha:1.0];
    tv.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    tv.layer.cornerRadius = 8;
    tv.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    [card addSubview:tv];
    *outTextView = tv;

    [NSLayoutConstraint activateConstraints:@[
        [lbl.topAnchor constraintEqualToAnchor:card.topAnchor constant:10],
        [lbl.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],

        [tv.topAnchor constraintEqualToAnchor:rightAnchorView.bottomAnchor constant:8],
        [tv.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:10],
        [tv.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
        [tv.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10]
    ]];

    return card;
}

- (void)setupCameraTabIn:(UIView *)host {
    UIScrollView *scroll = [[UIScrollView alloc] init];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [host addSubview:scroll];
    self.cameraScrollView = scroll;

    UIStackView *stack = [[UIStackView alloc] init];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 10;
    [scroll addSubview:stack];
    self.cameraStackView = stack;

    [NSLayoutConstraint activateConstraints:@[
        [scroll.topAnchor constraintEqualToAnchor:host.topAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],

        [stack.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:6],
        [stack.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:12],
        [stack.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-12],
        [stack.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-14]
    ]];

    UIButton *camRefreshBtn = [self makePillButtonWithTitle:@"刷新相机" color:U3DCyanAccent() action:@selector(onTapRefreshCameraOnly)];
    self.switchCamBtn = [self makePillButtonWithTitle:@"切换(1/1)" color:[UIColor systemPurpleColor] action:@selector(onTapSwitchCamera)];
    self.switchCamBtn.hidden = YES;
    self.baselineBtn = [self makePillButtonWithTitle:@"设为基准" color:[UIColor systemOrangeColor] action:@selector(onTapToggleBaseline)];
    UIButton *camExportBtn = [self makePillButtonWithTitle:@"导出JSON" color:[UIColor systemGreenColor] action:@selector(onTapExportCameraJSONOnly)];

    UIStackView *actionRow = [[UIStackView alloc] initWithArrangedSubviews:@[camRefreshBtn, self.switchCamBtn, self.baselineBtn, camExportBtn]];
    actionRow.axis = UILayoutConstraintAxisHorizontal;
    actionRow.spacing = 6;
    actionRow.distribution = UIStackViewDistributionFillEqually;
    [stack addArrangedSubview:actionRow];

    UIView *debugCard = [[UIView alloc] init];
    debugCard.translatesAutoresizingMaskIntoConstraints = NO;
    debugCard.backgroundColor = [UIColor colorWithRed:0.08 green:0.11 blue:0.16 alpha:0.68];
    debugCard.layer.cornerRadius = 12;
    debugCard.layer.borderWidth = 0.7;
    debugCard.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.12].CGColor;
    [stack addArrangedSubview:debugCard];

    UILabel *tsLbl = [[UILabel alloc] init];
    tsLbl.translatesAutoresizingMaskIntoConstraints = NO;
    tsLbl.text = @"全局变速 TimeScale: 1.00x";
    tsLbl.font = [UIFont monospacedSystemFontOfSize:11.0 weight:UIFontWeightBold];
    tsLbl.textColor = [UIColor colorWithRed:0.65 green:0.86 blue:1.0 alpha:1.0];
    [tsLbl setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];
    [debugCard addSubview:tsLbl];
    self.timeScaleValueLabel = tsLbl;

    UIButton *tsCustomBtn = [self makePillButtonWithTitle:@"自定义" color:U3DCyanAccent() action:@selector(onTapCustomTimeScale)];
    tsCustomBtn.contentEdgeInsets = UIEdgeInsetsMake(3, 7, 3, 7);
    UIButton *tsLockBtn = [self makePillButtonWithTitle:@"锁定:关" color:[UIColor systemOrangeColor] action:@selector(onTapToggleTimeScaleLock)];
    tsLockBtn.contentEdgeInsets = UIEdgeInsetsMake(3, 7, 3, 7);
    self.timeScaleLockBtn = tsLockBtn;

    UIStackView *tsHdrBtns = [[UIStackView alloc] initWithArrangedSubviews:@[tsCustomBtn, tsLockBtn]];
    tsHdrBtns.translatesAutoresizingMaskIntoConstraints = NO;
    tsHdrBtns.axis = UILayoutConstraintAxisHorizontal;
    tsHdrBtns.spacing = 4;
    [debugCard addSubview:tsHdrBtns];

    NSArray<NSNumber *> *tsPresets1 = @[@0.0, @0.25, @0.5, @1.0];
    NSArray<NSString *> *tsTitles1 = @[@"0x", @"0.25x", @"0.5x", @"1x"];
    NSMutableArray<UIButton *> *tsBtns1 = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < tsPresets1.count; i++) {
        UIColor *col = (i == 0) ? [UIColor systemRedColor] : ((i == 3) ? [UIColor systemGreenColor] : U3DCyanAccent());
        UIButton *b = [self makePillButtonWithTitle:tsTitles1[i] color:col action:@selector(onTapTimeScalePreset:)];
        b.tag = (NSInteger)llround(tsPresets1[i].doubleValue * 100.0);
        b.contentEdgeInsets = UIEdgeInsetsMake(4, 4, 4, 4);
        [tsBtns1 addObject:b];
    }
    UIStackView *tsRow1 = [[UIStackView alloc] initWithArrangedSubviews:tsBtns1];
    tsRow1.translatesAutoresizingMaskIntoConstraints = NO;
    tsRow1.axis = UILayoutConstraintAxisHorizontal;
    tsRow1.spacing = 4;
    tsRow1.distribution = UIStackViewDistributionFillEqually;
    [debugCard addSubview:tsRow1];

    NSArray<NSNumber *> *tsPresets2 = @[@2.0, @4.0, @8.0, @16.0];
    NSArray<NSString *> *tsTitles2 = @[@"2x", @"4x", @"8x", @"16x"];
    NSMutableArray<UIButton *> *tsBtns2 = [NSMutableArray arrayWithCapacity:4];
    for (NSUInteger i = 0; i < tsPresets2.count; i++) {
        UIColor *col = (i >= 2) ? [UIColor systemPinkColor] : [UIColor systemTealColor];
        UIButton *b = [self makePillButtonWithTitle:tsTitles2[i] color:col action:@selector(onTapTimeScalePreset:)];
        b.tag = (NSInteger)llround(tsPresets2[i].doubleValue * 100.0);
        b.contentEdgeInsets = UIEdgeInsetsMake(4, 4, 4, 4);
        [tsBtns2 addObject:b];
    }
    UIStackView *tsRow2 = [[UIStackView alloc] initWithArrangedSubviews:tsBtns2];
    tsRow2.translatesAutoresizingMaskIntoConstraints = NO;
    tsRow2.axis = UILayoutConstraintAxisHorizontal;
    tsRow2.spacing = 4;
    tsRow2.distribution = UIStackViewDistributionFillEqually;
    [debugCard addSubview:tsRow2];

    UILabel *fovLbl = [[UILabel alloc] init];
    fovLbl.translatesAutoresizingMaskIntoConstraints = NO;
    fovLbl.text = @"主相机 FOV: 60°";
    fovLbl.font = [UIFont monospacedSystemFontOfSize:11.5 weight:UIFontWeightBold];
    fovLbl.textColor = [UIColor colorWithRed:0.95 green:0.84 blue:0.45 alpha:1.0];
    [debugCard addSubview:fovLbl];
    self.fovValueLabel = fovLbl;

    UIButton *fovResetBtn = [self makePillButtonWithTitle:@"重置60°" color:[UIColor systemOrangeColor] action:@selector(onTapResetFOV)];
    fovResetBtn.translatesAutoresizingMaskIntoConstraints = NO;
    [debugCard addSubview:fovResetBtn];

    UISlider *slider = [[UISlider alloc] init];
    slider.translatesAutoresizingMaskIntoConstraints = NO;
    slider.minimumValue = 30.0f;
    slider.maximumValue = 120.0f;
    slider.value = 60.0f;
    slider.minimumTrackTintColor = U3DCyanAccent();
    [slider addTarget:self action:@selector(onFovSliderChanged:) forControlEvents:UIControlEventValueChanged];
    [debugCard addSubview:slider];
    self.fovSlider = slider;

    [NSLayoutConstraint activateConstraints:@[
        [tsLbl.topAnchor constraintEqualToAnchor:debugCard.topAnchor constant:9],
        [tsLbl.leadingAnchor constraintEqualToAnchor:debugCard.leadingAnchor constant:12],
        [tsLbl.trailingAnchor constraintLessThanOrEqualToAnchor:tsHdrBtns.leadingAnchor constant:-6],

        [tsHdrBtns.centerYAnchor constraintEqualToAnchor:tsLbl.centerYAnchor],
        [tsHdrBtns.trailingAnchor constraintEqualToAnchor:debugCard.trailingAnchor constant:-10],

        [tsRow1.topAnchor constraintEqualToAnchor:tsLbl.bottomAnchor constant:8],
        [tsRow1.leadingAnchor constraintEqualToAnchor:debugCard.leadingAnchor constant:10],
        [tsRow1.trailingAnchor constraintEqualToAnchor:debugCard.trailingAnchor constant:-10],

        [tsRow2.topAnchor constraintEqualToAnchor:tsRow1.bottomAnchor constant:5],
        [tsRow2.leadingAnchor constraintEqualToAnchor:debugCard.leadingAnchor constant:10],
        [tsRow2.trailingAnchor constraintEqualToAnchor:debugCard.trailingAnchor constant:-10],

        [fovLbl.topAnchor constraintEqualToAnchor:tsRow2.bottomAnchor constant:10],
        [fovLbl.leadingAnchor constraintEqualToAnchor:debugCard.leadingAnchor constant:12],

        [fovResetBtn.centerYAnchor constraintEqualToAnchor:fovLbl.centerYAnchor],
        [fovResetBtn.trailingAnchor constraintEqualToAnchor:debugCard.trailingAnchor constant:-10],

        [slider.topAnchor constraintEqualToAnchor:fovLbl.bottomAnchor constant:4],
        [slider.leadingAnchor constraintEqualToAnchor:debugCard.leadingAnchor constant:12],
        [slider.trailingAnchor constraintEqualToAnchor:debugCard.trailingAnchor constant:-12],
        [slider.bottomAnchor constraintEqualToAnchor:debugCard.bottomAnchor constant:-8]
    ]];

    UITextView *infoTV = nil;
    UIView *infoCard = [self makeCardWithTitle:@"实时相机状态与坐标"
                                         badge:nil
                                      textView:&infoTV
                                     copyTitle:@"复制"
                                    copyAction:@selector(onTapCopyCameraReport)];
    self.cameraInfoTextView = infoTV;
    [stack addArrangedSubview:infoCard];

    UITextView *diffTV = nil;
    UIView *diffCard = [self makeCardWithTitle:@"移动 / 抬头实时差值 (vs 锁定基准)"
                                         badge:nil
                                      textView:&diffTV
                                     copyTitle:nil
                                    copyAction:nil];
    self.diffCardView = diffCard;
    self.diffTextView = diffTV;
    diffCard.hidden = YES;
    [stack addArrangedSubview:diffCard];

    UILabel *viewBadge = nil;
    UITextView *viewTV = nil;
    UIView *viewCard = [self makeCardWithTitle:@"worldToCameraMatrix (View 4x4 · 列主序)"
                                         badge:&viewBadge
                                      textView:&viewTV
                                     copyTitle:@"复制"
                                    copyAction:@selector(onTapCopyViewMatrix)];
    self.viewOffsetBadge = viewBadge;
    self.viewMatTextView = viewTV;
    [stack addArrangedSubview:viewCard];

    UILabel *projBadge = nil;
    UITextView *projTV = nil;
    UIView *projCard = [self makeCardWithTitle:@"projectionMatrix (Proj 4x4 · 列主序)"
                                         badge:&projBadge
                                      textView:&projTV
                                     copyTitle:@"复制"
                                    copyAction:@selector(onTapCopyProjMatrix)];
    self.projOffsetBadge = projBadge;
    self.projMatTextView = projTV;
    [stack addArrangedSubview:projCard];

    UITextView *c2wTV = nil;
    UIView *c2wCard = [self makeCardWithTitle:@"cameraToWorldMatrix (4x4 · 列主序)"
                                        badge:nil
                                     textView:&c2wTV
                                    copyTitle:nil
                                   copyAction:nil];
    self.c2wMatTextView = c2wTV;
    [stack addArrangedSubview:c2wCard];
}

- (void)setupSceneTabIn:(UIView *)host {
    UIView *container = [[UIView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [host addSubview:container];
    self.sceneContainer = container;

    UIView *headerBox = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 340, 210)];

    UISearchBar *sb = [[UISearchBar alloc] init];
    sb.translatesAutoresizingMaskIntoConstraints = NO;
    sb.placeholder = @"搜索场景 GameObject 名称或 Tag (如 Player, Enemy)";
    sb.searchBarStyle = UISearchBarStyleMinimal;
    sb.barStyle = UIBarStyleBlack;
    sb.delegate = self;
    [headerBox addSubview:sb];
    self.sceneSearchBar = sb;

    UIButton *modeBtn = [self makePillButtonWithTitle:@"角色" color:[UIColor systemPurpleColor] action:@selector(onTapToggleESPFilterMode)];
    UIButton *w2sBtn = [self makePillButtonWithTitle:@"方框:关" color:[UIColor systemOrangeColor] action:@selector(onTapToggleW2SOverlay)];
    UIButton *skeletonBtn = [self makePillButtonWithTitle:@"骨骼:关" color:[UIColor systemTealColor] action:@selector(onTapToggleSkeletonESP)];
    UIButton *antennaBtn = [self makePillButtonWithTitle:@"射线:关" color:U3DCyanAccent() action:@selector(onTapToggleAntennaESP)];

    UIButton *partBtn = [self makePillButtonWithTitle:@"点:头" color:[UIColor systemPinkColor] action:@selector(onTapToggleESPPartMode)];
    UIButton *autoLockBtn = [self makePillButtonWithTitle:@"自瞄:关" color:[UIColor systemYellowColor] action:@selector(onTapToggleAutoLockNPC)];
    UIButton *bulletBtn = [self makePillButtonWithTitle:@"追踪:关" color:[UIColor systemRedColor] action:@selector(onTapToggleBulletTrackESP)];
    UIButton *namesBtn = [self makePillButtonWithTitle:@"名:开" color:[UIColor systemGreenColor] action:@selector(onTapToggleHideNamesESP)];

    NSArray<UIButton *> *toolbarRow1Btns = @[modeBtn, w2sBtn, skeletonBtn, antennaBtn];
    NSArray<UIButton *> *toolbarRow2Btns = @[partBtn, autoLockBtn, bulletBtn, namesBtn];
    for (UIButton *b in [toolbarRow1Btns arrayByAddingObjectsFromArray:toolbarRow2Btns]) {
        b.contentEdgeInsets = UIEdgeInsetsMake(4.5, 3, 4.5, 3);
        b.titleLabel.font = [UIFont systemFontOfSize:10.5 weight:UIFontWeightBold];
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        b.titleLabel.minimumScaleFactor = 0.78;
    }

    self.espModeToggleBtn = modeBtn;
    self.w2sToggleBtn = w2sBtn;
    self.espSkeletonToggleBtn = skeletonBtn;
    self.espAntennaToggleBtn = antennaBtn;
    self.espPartToggleBtn = partBtn;
    self.espAutoLockToggleBtn = autoLockBtn;
    self.espBulletTrackBtn = bulletBtn;
    self.espHideNamesBtn = namesBtn;

    UIStackView *toolbarRow1 = [[UIStackView alloc] initWithArrangedSubviews:toolbarRow1Btns];
    toolbarRow1.translatesAutoresizingMaskIntoConstraints = NO;
    toolbarRow1.axis = UILayoutConstraintAxisHorizontal;
    toolbarRow1.spacing = 4;
    toolbarRow1.distribution = UIStackViewDistributionFillEqually;
    [headerBox addSubview:toolbarRow1];

    UIStackView *toolbarRow2 = [[UIStackView alloc] initWithArrangedSubviews:toolbarRow2Btns];
    toolbarRow2.translatesAutoresizingMaskIntoConstraints = NO;
    toolbarRow2.axis = UILayoutConstraintAxisHorizontal;
    toolbarRow2.spacing = 4;
    toolbarRow2.distribution = UIStackViewDistributionFillEqually;
    [headerBox addSubview:toolbarRow2];

    UIButton *boxColBtn = [self makePillButtonWithTitle:@"框色:默认" color:U3DESPColorForPreset(U3DESPColorAuto) action:@selector(onTapCycleBoxColor)];
    UIButton *skelColBtn = [self makePillButtonWithTitle:@"骨色:默认" color:U3DESPColorForPreset(U3DESPColorAuto) action:@selector(onTapCycleSkeletonColor)];
    UIButton *paletteBtn = [self makePillButtonWithTitle:@"配色" color:U3DCyanAccent() action:@selector(onTapOpenColorManager)];
    UIButton *refreshSceneBtn = [self makePillButtonWithTitle:@"刷新" color:U3DCyanAccent() action:@selector(onTapRefreshScene)];
    UIButton *exportSceneBtn = [self makePillButtonWithTitle:@"导出" color:[UIColor systemGreenColor] action:@selector(onTapExportSceneOnly)];
    NSArray<UIButton *> *colorRowBtns = @[boxColBtn, skelColBtn, paletteBtn, refreshSceneBtn, exportSceneBtn];
    for (UIButton *b in colorRowBtns) {
        b.contentEdgeInsets = UIEdgeInsetsMake(3.5, 3, 3.5, 3);
        b.titleLabel.font = [UIFont systemFontOfSize:9.8 weight:UIFontWeightBold];
    }
    self.espBoxColorBtn = boxColBtn;
    self.espSkelColorBtn = skelColBtn;
    self.espColorPaletteBtn = paletteBtn;

    UIStackView *colorRow = [[UIStackView alloc] initWithArrangedSubviews:colorRowBtns];
    colorRow.translatesAutoresizingMaskIntoConstraints = NO;
    colorRow.axis = UILayoutConstraintAxisHorizontal;
    colorRow.spacing = 4;
    colorRow.distribution = UIStackViewDistributionFillEqually;
    [headerBox addSubview:colorRow];

    UILabel *fovLbl = [[UILabel alloc] init];
    fovLbl.translatesAutoresizingMaskIntoConstraints = NO;
    fovLbl.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightBold];
    fovLbl.textColor = U3DCyanAccent();
    fovLbl.text = @"范围: 110pt";
    [fovLbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [fovLbl setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    self.lockFovLabel = fovLbl;

    UISlider *fovSlider = [[UISlider alloc] init];
    fovSlider.translatesAutoresizingMaskIntoConstraints = NO;
    fovSlider.minimumValue = 30.0f;
    fovSlider.maximumValue = 280.0f;
    fovSlider.value = 110.0f;
    fovSlider.minimumTrackTintColor = U3DCyanAccent();
    [fovSlider addTarget:self action:@selector(onLockFovSliderChanged:) forControlEvents:UIControlEventValueChanged];
    self.lockFovSlider = fovSlider;

    UIStackView *lockFovRow = [[UIStackView alloc] initWithArrangedSubviews:@[fovLbl, fovSlider]];
    lockFovRow.translatesAutoresizingMaskIntoConstraints = NO;
    lockFovRow.axis = UILayoutConstraintAxisHorizontal;
    lockFovRow.spacing = 8;
    lockFovRow.alignment = UIStackViewAlignmentCenter;
    [headerBox addSubview:lockFovRow];

    UILabel *cntLbl = [[UILabel alloc] init];
    cntLbl.translatesAutoresizingMaskIntoConstraints = NO;
    cntLbl.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightMedium];
    cntLbl.textColor = [UIColor colorWithWhite:0.84 alpha:1.0];
    cntLbl.numberOfLines = 0;
    cntLbl.text = @"切换至此页自动扫描场景；向下滑可收起顶部按钮区";
    [headerBox addSubview:cntLbl];
    self.sceneCountLabel = cntLbl;

    [NSLayoutConstraint activateConstraints:@[
        [sb.topAnchor constraintEqualToAnchor:headerBox.topAnchor],
        [sb.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:6],
        [sb.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-6],
        [sb.heightAnchor constraintEqualToConstant:40],

        [toolbarRow1.topAnchor constraintEqualToAnchor:sb.bottomAnchor constant:4],
        [toolbarRow1.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:10],
        [toolbarRow1.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-10],

        [toolbarRow2.topAnchor constraintEqualToAnchor:toolbarRow1.bottomAnchor constant:4],
        [toolbarRow2.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:10],
        [toolbarRow2.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-10],

        [colorRow.topAnchor constraintEqualToAnchor:toolbarRow2.bottomAnchor constant:4],
        [colorRow.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:10],
        [colorRow.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-10],

        [lockFovRow.topAnchor constraintEqualToAnchor:colorRow.bottomAnchor constant:4],
        [lockFovRow.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:12],
        [lockFovRow.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-12],
        [lockFovRow.heightAnchor constraintEqualToConstant:26],

        [cntLbl.topAnchor constraintEqualToAnchor:lockFovRow.bottomAnchor constant:4],
        [cntLbl.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:12],
        [cntLbl.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-12],
        [cntLbl.bottomAnchor constraintEqualToAnchor:headerBox.bottomAnchor constant:-6]
    ]];

    UITableView *tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.backgroundColor = [UIColor clearColor];
    tv.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    tv.dataSource = self;
    tv.delegate = self;
    tv.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    tv.tableHeaderView = headerBox;
    [container addSubview:tv];
    self.sceneTableView = tv;

    [NSLayoutConstraint activateConstraints:@[
        [container.topAnchor constraintEqualToAnchor:host.topAnchor],
        [container.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [container.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [container.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],

        [tv.topAnchor constraintEqualToAnchor:container.topAnchor],
        [tv.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [tv.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [tv.bottomAnchor constraintEqualToAnchor:container.bottomAnchor]
    ]];
}

- (void)setupClassesTabIn:(UIView *)host {
    UIView *container = [[UIView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [host addSubview:container];
    self.classesContainer = container;

    UISearchBar *sb = [[UISearchBar alloc] init];
    sb.translatesAutoresizingMaskIntoConstraints = NO;
    sb.placeholder = @"搜索类名 / 命名空间 / 程序集 (如 Camera, Player)";
    sb.searchBarStyle = UISearchBarStyleMinimal;
    sb.barStyle = UIBarStyleBlack;
    sb.delegate = self;
    [container addSubview:sb];
    self.classSearchBar = sb;

    UIButton *filterChip = [self makePillButtonWithTitle:@"程序集: 全部 x" color:[UIColor systemOrangeColor] action:@selector(onTapClearAssemblyFilter)];
    filterChip.translatesAutoresizingMaskIntoConstraints = NO;
    filterChip.hidden = YES;
    [container addSubview:filterChip];
    self.activeFilterChip = filterChip;

    UILabel *cntLbl = [[UILabel alloc] init];
    cntLbl.translatesAutoresizingMaskIntoConstraints = NO;
    cntLbl.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightMedium];
    cntLbl.textColor = [UIColor colorWithWhite:0.7 alpha:1.0];
    [container addSubview:cntLbl];
    self.classCountLabel = cntLbl;

    UITableView *tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.backgroundColor = [UIColor clearColor];
    tv.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    tv.dataSource = self;
    tv.delegate = self;
    tv.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [container addSubview:tv];
    self.classTableView = tv;

    [NSLayoutConstraint activateConstraints:@[
        [container.topAnchor constraintEqualToAnchor:host.topAnchor],
        [container.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [container.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [container.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],

        [sb.topAnchor constraintEqualToAnchor:container.topAnchor],
        [sb.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:6],
        [sb.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-6],
        [sb.heightAnchor constraintEqualToConstant:42],

        [cntLbl.topAnchor constraintEqualToAnchor:sb.bottomAnchor constant:2],
        [cntLbl.leadingAnchor constraintEqualToAnchor:container.leadingAnchor constant:14],

        [filterChip.centerYAnchor constraintEqualToAnchor:cntLbl.centerYAnchor],
        [filterChip.trailingAnchor constraintEqualToAnchor:container.trailingAnchor constant:-12],

        [tv.topAnchor constraintEqualToAnchor:cntLbl.bottomAnchor constant:6],
        [tv.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [tv.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [tv.bottomAnchor constraintEqualToAnchor:container.bottomAnchor]
    ]];
}

- (void)setupClassDetailPaneIn:(UIView *)host {
    UIView *detail = [[UIView alloc] init];
    detail.translatesAutoresizingMaskIntoConstraints = NO;
    detail.backgroundColor = [UIColor colorWithRed:0.06 green:0.08 blue:0.12 alpha:0.86];
    detail.hidden = YES;
    [host addSubview:detail];
    self.classDetailContainer = detail;

    UIScrollView *btnBar = [[UIScrollView alloc] init];
    btnBar.translatesAutoresizingMaskIntoConstraints = NO;
    btnBar.showsHorizontalScrollIndicator = NO;
    btnBar.alwaysBounceHorizontal = YES;
    [detail addSubview:btnBar];

    UIButton *backBtn = [self makePillButtonWithTitle:@"返回" color:[UIColor systemGrayColor] action:@selector(onTapCloseClassDetail)];
    UIButton *watchBtn = [self makePillButtonWithTitle:@"监控" color:[UIColor systemPurpleColor] action:@selector(onTapToggleDetailWatch)];
    self.detailWatchBtn = watchBtn;
    UIButton *interactBtn = [self makePillButtonWithTitle:@"交互" color:[UIColor systemPinkColor] action:@selector(onTapDetailInteract)];
    self.detailInteractBtn = interactBtn;
    UIButton *secBtn = [self makePillButtonWithTitle:@"静态值" color:[UIColor systemOrangeColor] action:@selector(onTapDetailSecondaryAction)];
    self.detailSecondaryBtn = secBtn;
    UIButton *copyBtn = [self makePillButtonWithTitle:@"复制" color:U3DCyanAccent() action:@selector(onTapCopyClassDetail)];
    UIButton *exportClsBtn = [self makePillButtonWithTitle:@"导出.cs" color:[UIColor systemGreenColor] action:@selector(onTapExportCurrentClassAssembly)];
    self.detailExportBtn = exportClsBtn;

    UIStackView *detailBtnStack = [[UIStackView alloc] initWithArrangedSubviews:@[backBtn, watchBtn, interactBtn, secBtn, copyBtn, exportClsBtn]];
    detailBtnStack.translatesAutoresizingMaskIntoConstraints = NO;
    detailBtnStack.axis = UILayoutConstraintAxisHorizontal;
    detailBtnStack.spacing = 6;
    [btnBar addSubview:detailBtnStack];

    UILabel *hdr = [[UILabel alloc] init];
    hdr.translatesAutoresizingMaskIntoConstraints = NO;
    hdr.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightBold];
    hdr.textColor = [UIColor whiteColor];
    hdr.numberOfLines = 2;
    [detail addSubview:hdr];
    self.detailHeaderLabel = hdr;

    UITextView *codeTV = [[UITextView alloc] init];
    codeTV.translatesAutoresizingMaskIntoConstraints = NO;
    codeTV.editable = NO;
    codeTV.backgroundColor = [UIColor colorWithRed:0.05 green:0.07 blue:0.10 alpha:1.0];
    codeTV.textColor = [UIColor colorWithRed:0.86 green:0.93 blue:1.0 alpha:1.0];
    codeTV.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    codeTV.layer.cornerRadius = 10;
    codeTV.textContainerInset = UIEdgeInsetsMake(10, 10, 10, 10);
    [detail addSubview:codeTV];
    self.detailCodeTextView = codeTV;

    [NSLayoutConstraint activateConstraints:@[
        [detail.topAnchor constraintEqualToAnchor:host.topAnchor],
        [detail.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [detail.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [detail.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],

        [btnBar.topAnchor constraintEqualToAnchor:detail.topAnchor constant:2],
        [btnBar.leadingAnchor constraintEqualToAnchor:detail.leadingAnchor constant:10],
        [btnBar.trailingAnchor constraintEqualToAnchor:detail.trailingAnchor constant:-10],
        [btnBar.heightAnchor constraintEqualToConstant:30],

        [detailBtnStack.topAnchor constraintEqualToAnchor:btnBar.contentLayoutGuide.topAnchor],
        [detailBtnStack.bottomAnchor constraintEqualToAnchor:btnBar.contentLayoutGuide.bottomAnchor],
        [detailBtnStack.leadingAnchor constraintEqualToAnchor:btnBar.contentLayoutGuide.leadingAnchor],
        [detailBtnStack.trailingAnchor constraintEqualToAnchor:btnBar.contentLayoutGuide.trailingAnchor],
        [detailBtnStack.heightAnchor constraintEqualToAnchor:btnBar.frameLayoutGuide.heightAnchor],

        [hdr.topAnchor constraintEqualToAnchor:btnBar.bottomAnchor constant:6],
        [hdr.leadingAnchor constraintEqualToAnchor:detail.leadingAnchor constant:12],
        [hdr.trailingAnchor constraintEqualToAnchor:detail.trailingAnchor constant:-12],

        [codeTV.topAnchor constraintEqualToAnchor:hdr.bottomAnchor constant:8],
        [codeTV.leadingAnchor constraintEqualToAnchor:detail.leadingAnchor constant:10],
        [codeTV.trailingAnchor constraintEqualToAnchor:detail.trailingAnchor constant:-10],
        [codeTV.bottomAnchor constraintEqualToAnchor:detail.bottomAnchor constant:-10]
    ]];
}

- (void)setupAssembliesTabIn:(UIView *)host {
    UIView *container = [[UIView alloc] init];
    container.translatesAutoresizingMaskIntoConstraints = NO;
    [host addSubview:container];
    self.assembliesContainer = container;

    UIView *asmHeader = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 340, 148)];

    UIButton *icallBtn = [self makePillButtonWithTitle:@"ICALL原生定位" color:[UIColor systemOrangeColor] action:@selector(onTapProbeBuiltinICalls)];
    UIButton *customICallBtn = [self makePillButtonWithTitle:@"查指定ICALL" color:U3DCyanAccent() action:@selector(onTapQueryCustomICall)];
    UIStackView *icallRow = [[UIStackView alloc] initWithArrangedSubviews:@[icallBtn, customICallBtn]];
    icallRow.translatesAutoresizingMaskIntoConstraints = NO;
    icallRow.axis = UILayoutConstraintAxisHorizontal;
    icallRow.spacing = 8;
    icallRow.distribution = UIStackViewDistributionFillEqually;
    [asmHeader addSubview:icallRow];

    UITextView *imgTV = [[UITextView alloc] init];
    imgTV.translatesAutoresizingMaskIntoConstraints = NO;
    imgTV.editable = NO;
    imgTV.scrollEnabled = NO;
    imgTV.backgroundColor = [UIColor colorWithRed:0.04 green:0.06 blue:0.10 alpha:0.68];
    imgTV.textColor = [UIColor colorWithRed:0.75 green:0.92 blue:1.0 alpha:1.0];
    imgTV.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
    imgTV.layer.cornerRadius = 10;
    imgTV.textContainerInset = UIEdgeInsetsMake(8, 8, 8, 8);
    [asmHeader addSubview:imgTV];
    self.imagesHeaderTextView = imgTV;

    [NSLayoutConstraint activateConstraints:@[
        [icallRow.topAnchor constraintEqualToAnchor:asmHeader.topAnchor constant:2],
        [icallRow.leadingAnchor constraintEqualToAnchor:asmHeader.leadingAnchor constant:12],
        [icallRow.trailingAnchor constraintEqualToAnchor:asmHeader.trailingAnchor constant:-12],
        [icallRow.heightAnchor constraintEqualToConstant:28],

        [imgTV.topAnchor constraintEqualToAnchor:icallRow.bottomAnchor constant:6],
        [imgTV.leadingAnchor constraintEqualToAnchor:asmHeader.leadingAnchor constant:12],
        [imgTV.trailingAnchor constraintEqualToAnchor:asmHeader.trailingAnchor constant:-12],
        [imgTV.bottomAnchor constraintEqualToAnchor:asmHeader.bottomAnchor constant:-6]
    ]];

    UITableView *tv = [[UITableView alloc] initWithFrame:CGRectZero style:UITableViewStylePlain];
    tv.translatesAutoresizingMaskIntoConstraints = NO;
    tv.backgroundColor = [UIColor clearColor];
    tv.separatorColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    tv.dataSource = self;
    tv.delegate = self;
    tv.tableHeaderView = asmHeader;
    [container addSubview:tv];
    self.assembliesTableView = tv;

    [NSLayoutConstraint activateConstraints:@[
        [container.topAnchor constraintEqualToAnchor:host.topAnchor],
        [container.leadingAnchor constraintEqualToAnchor:host.leadingAnchor],
        [container.trailingAnchor constraintEqualToAnchor:host.trailingAnchor],
        [container.bottomAnchor constraintEqualToAnchor:host.bottomAnchor],

        [tv.topAnchor constraintEqualToAnchor:container.topAnchor],
        [tv.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
        [tv.trailingAnchor constraintEqualToAnchor:container.trailingAnchor],
        [tv.bottomAnchor constraintEqualToAnchor:container.bottomAnchor]
    ]];
}

- (void)setupToast {
    UILabel *toast = [[UILabel alloc] init];
    toast.translatesAutoresizingMaskIntoConstraints = NO;
    toast.backgroundColor = [UIColor colorWithRed:0.05 green:0.08 blue:0.12 alpha:0.94];
    toast.textColor = [UIColor whiteColor];
    toast.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
    toast.textAlignment = NSTextAlignmentCenter;
    toast.layer.cornerRadius = 14;
    toast.layer.borderWidth = 0.8;
    toast.layer.borderColor = U3DCyanAccent().CGColor;
    toast.clipsToBounds = YES;
    toast.alpha = 0;
    [self.panelView addSubview:toast];
    self.toastLabel = toast;

    [NSLayoutConstraint activateConstraints:@[
        [toast.centerXAnchor constraintEqualToAnchor:self.panelView.centerXAnchor],
        [toast.bottomAnchor constraintEqualToAnchor:self.panelView.bottomAnchor constant:-18],
        [toast.widthAnchor constraintGreaterThanOrEqualToConstant:140],
        [toast.heightAnchor constraintEqualToConstant:30]
    ]];
}

- (void)showToast:(NSString *)msg {
    self.toastToken += 1;
    NSUInteger token = self.toastToken;
    self.toastLabel.text = [NSString stringWithFormat:@"  %@  ", msg];
    [UIView animateWithDuration:0.18 animations:^{
        self.toastLabel.alpha = 1.0;
    } completion:^(__unused BOOL finished) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (self.toastToken != token) return;
            [UIView animateWithDuration:0.22 animations:^{
                if (self.toastToken == token) {
                    self.toastLabel.alpha = 0.0;
                }
            }];
        });
    }];
}

- (void)openPanel {
    if (self.presentedViewController != nil) return;
    NSUserDefaults *ud = [NSUserDefaults standardUserDefaults];
    if (![ud boolForKey:@"U3DRuntime_DidShowNotice_v1"]) {
        UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"u3druntime @shuishiss"
                                                                       message:@"仅供交流学习，请在24小时内删除"
                                                                preferredStyle:UIAlertControllerStyleAlert];
        [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [ud setBool:YES forKey:@"U3DRuntime_DidShowNotice_v1"];
            [ud synchronize];
            [self.hostWindow endTemporaryKeySession];
            [self openPanelInternal];
        }]];
        [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleDestructive handler:^(__unused UIAlertAction *act) {
            [self.hostWindow endTemporaryKeySession];
            exit(0);
        }]];
        [self.hostWindow beginTemporaryKeySession];
        [self presentViewController:alert animated:YES completion:nil];
        return;
    }
    [self openPanelInternal];
}

- (void)openPanelInternal {
    if (self.autoLockMode == 1 && self.espActiveCamera) {
        [[U3DDumperEngine shared] restoreCameraAimState:self.espActiveCamera];
    }
    if (self.espBulletTrackEnabled) {
        [[U3DDumperEngine shared] updateBulletTrackWithCamera:self.espActiveCamera
                                                 targetPoint:(U3DVector3){0, 0, 0}
                                                     enabled:NO
                                                    modeNote:nil];
    }
    self.panelAnimToken += 1;
    [self updatePanelFrameConstraints];
    self.dimBackdrop.hidden = NO;
    self.panelView.hidden = NO;
    self.hostWindow.isPanelOpen = YES;
    self.espCountBadgeLabel.hidden = YES;
    [UIView animateWithDuration:0.2 animations:^{
        self.dimBackdrop.alpha = 1.0;
        self.panelView.alpha = 1.0;
    }];
    [self syncGlobalDebugControls];
    if (!self.snapshot && !self.isLoading) {
        [self onTapRefreshAll];
    } else if (self.snapshot.ready) {
        [self onTapRefreshCameraOnly];
    }
}

- (void)syncGlobalDebugControls {
    float ts = 1.0f;
    if ([[U3DDumperEngine shared] getTimeScale:&ts]) {
        if (self.isTimeScaleLocked) {
            self.timeScaleValueLabel.text = [NSString stringWithFormat:@"全局变速: %.2fx (已锁 %.2fx)", ts, self.lockedTimeScale];
        } else {
            self.timeScaleValueLabel.text = [NSString stringWithFormat:@"全局变速 TimeScale: %.2fx", ts];
        }
    }
    U3DCameraSnapshot *cam = [self activeCameraSnapshot];
    if (cam && cam.found && !cam.orthographic && cam.fieldOfView >= 20.0f && cam.fieldOfView <= 130.0f) {
        self.fovSlider.enabled = YES;
        self.fovSlider.value = MIN(120.0f, MAX(30.0f, cam.fieldOfView));
        self.fovValueLabel.text = [NSString stringWithFormat:@"主相机 FOV: %.0f°", cam.fieldOfView];
    } else if (cam && cam.orthographic) {
        self.fovSlider.enabled = NO;
        self.fovValueLabel.text = @"主相机 FOV: Ortho 正交";
    }
}

- (void)updateTimeScaleLockUI {
    if (self.isTimeScaleLocked) {
        [self.timeScaleLockBtn setTitle:@"锁定:开" forState:UIControlStateNormal];
        [self.timeScaleLockBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
    } else {
        [self.timeScaleLockBtn setTitle:@"锁定:关" forState:UIControlStateNormal];
        [self.timeScaleLockBtn setTitleColor:[UIColor systemOrangeColor] forState:UIControlStateNormal];
    }
}

- (void)ensureTimeScaleLockTimer {
    if (!self.isTimeScaleLocked) {
        [self.timeScaleLockTimer invalidate];
        self.timeScaleLockTimer = nil;
        return;
    }
    if (!self.timeScaleLockTimer) {
        __weak U3DOverlayViewController *weakSelf = self;
        NSTimer *t = [NSTimer timerWithTimeInterval:0.12 repeats:YES block:^(__unused NSTimer *timer) {
            [weakSelf runTimeScaleLockTick];
        }];
        [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
        self.timeScaleLockTimer = t;
    }
}

- (void)runTimeScaleLockTick {
    if (!self.isTimeScaleLocked) {
        [self.timeScaleLockTimer invalidate];
        self.timeScaleLockTimer = nil;
        return;
    }
    float cur = 1.0f;
    if (![[U3DDumperEngine shared] getTimeScale:&cur]) return;
    float target = self.lockedTimeScale;
    if (target <= 0.01f) {
        if (fabsf(cur - target) > 0.01f) {
            [[U3DDumperEngine shared] setTimeScale:target];
        }
        return;
    }
    if (cur > 0.05f && fabsf(cur - target) > 0.02f) {
        [[U3DDumperEngine shared] setTimeScale:target];
        self.timeScaleValueLabel.text = [NSString stringWithFormat:@"全局变速: %.2fx (已锁)", target];
    }
}

- (void)applyTimeScale:(float)scale allowAutoLock:(BOOL)allowAutoLock {
    float clamped = fminf(32.0f, fmaxf(0.0f, scale));
    if (![[U3DDumperEngine shared] setTimeScale:clamped]) {
        [self showToast:@"设置 TimeScale 失败 (未找到 Time.set_timeScale)"];
        return;
    }
    if (fabsf(clamped - 1.0f) < 0.01f) {
        self.isTimeScaleLocked = NO;
        self.lockedTimeScale = 1.0f;
    } else if (allowAutoLock && clamped >= 1.5f) {
        self.isTimeScaleLocked = YES;
        self.lockedTimeScale = clamped;
    } else if (self.isTimeScaleLocked) {
        self.lockedTimeScale = clamped;
    }
    [self updateTimeScaleLockUI];
    [self ensureTimeScaleLockTimer];
    if (self.isTimeScaleLocked) {
        self.timeScaleValueLabel.text = [NSString stringWithFormat:@"全局变速: %.2fx (已锁)", self.lockedTimeScale];
        [self showToast:[NSString stringWithFormat:@"Time.timeScale = %.2fx (已锁定防选技能重置)", self.lockedTimeScale]];
    } else {
        self.timeScaleValueLabel.text = [NSString stringWithFormat:@"全局变速 TimeScale: %.2fx", clamped];
        [self showToast:[NSString stringWithFormat:@"Time.timeScale = %.2fx", clamped]];
    }
}

- (void)onTapTimeScalePreset:(UIButton *)sender {
    float scale = (float)sender.tag / 100.0f;
    [self applyTimeScale:scale allowAutoLock:YES];
}

- (void)onTapToggleTimeScaleLock {
    if (self.isTimeScaleLocked) {
        self.isTimeScaleLocked = NO;
        [self updateTimeScaleLockUI];
        [self ensureTimeScaleLockTimer];
        [self syncGlobalDebugControls];
        [self showToast:@"已解除 TimeScale 倍速锁定"];
        return;
    }
    float cur = 1.0f;
    [[U3DDumperEngine shared] getTimeScale:&cur];
    self.lockedTimeScale = cur;
    self.isTimeScaleLocked = YES;
    [self updateTimeScaleLockUI];
    [self ensureTimeScaleLockTimer];
    [self syncGlobalDebugControls];
    [self showToast:[NSString stringWithFormat:@"已锁定当前倍速 %.2fx (弹窗暂停时保留暂停，结束即恢复)", cur]];
}

- (void)onTapCustomTimeScale {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"输入自定义倍速 (0 ~ 32)"
                                                                   message:@"设置 >1.5x 将自动开启锁定，选技能弹窗关闭后自动恢复该倍速"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"例如 8 或 16 或 0.3";
        tf.keyboardType = UIKeyboardTypeDecimalPad;
        tf.text = self.isTimeScaleLocked ? [NSString stringWithFormat:@"%.2g", self.lockedTimeScale] : @"8";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"应用" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        NSString *raw = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [self.hostWindow endTemporaryKeySession];
        if (raw.length == 0) return;
        float val = [raw floatValue];
        [self applyTimeScale:val allowAutoLock:YES];
    }]];
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onFovSliderChanged:(UISlider *)sender {
    float val = roundf(sender.value);
    self.fovValueLabel.text = [NSString stringWithFormat:@"主相机 FOV: %.0f°", val];
    U3DCameraSnapshot *cam = [self activeCameraSnapshot];
    if (cam && cam.found && !cam.orthographic) {
        [[U3DDumperEngine shared] setCamera:cam fieldOfView:val];
    }
}

- (void)onTapResetFOV {
    U3DCameraSnapshot *cam = [self activeCameraSnapshot];
    if (!cam || !cam.found || cam.orthographic) {
        [self showToast:@"当前无透视主相机"];
        return;
    }
    self.fovSlider.value = 60.0f;
    self.fovValueLabel.text = @"主相机 FOV: 60°";
    if ([[U3DDumperEngine shared] setCamera:cam fieldOfView:60.0f]) {
        [self showToast:@"已重置主相机 FOV = 60°"];
    } else {
        [self showToast:@"设置 FOV 失败"];
    }
}

- (void)closePanel {
    self.panelAnimToken += 1;
    NSUInteger token = self.panelAnimToken;
    [self stopDetailWatch];
    [self.classSearchBar resignFirstResponder];
    [self.sceneSearchBar resignFirstResponder];
    [self.hostWindow endTemporaryKeySession];
    [UIView animateWithDuration:0.18 animations:^{
        self.dimBackdrop.alpha = 0.0;
        self.panelView.alpha = 0.0;
    } completion:^(__unused BOOL finished) {
        if (self.panelAnimToken != token) return;
        self.dimBackdrop.hidden = YES;
        self.panelView.hidden = YES;
        self.hostWindow.isPanelOpen = NO;
    }];
}

- (void)updateTabButtonsAppearanceAnimated:(BOOL)animated {
    void (^apply)(void) = ^{
        for (NSUInteger i = 0; i < self.tabButtons.count; i++) {
            UIButton *btn = self.tabButtons[i];
            BOOL selected = ((NSInteger)i == self.selectedTabIndex);
            if (selected) {
                btn.backgroundColor = [UIColor colorWithRed:0.96 green:0.64 blue:0.78 alpha:0.92];
                [btn setTitleColor:[UIColor whiteColor] forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightBold];
                btn.layer.borderWidth = 1.0;
                btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
                btn.layer.shadowColor = [UIColor colorWithRed:0.96 green:0.58 blue:0.76 alpha:0.45].CGColor;
                btn.layer.shadowRadius = 6.0;
                btn.layer.shadowOpacity = 0.85f;
                btn.layer.shadowOffset = CGSizeMake(0, 2);
            } else {
                btn.backgroundColor = [UIColor colorWithRed:1.0 green:1.0 blue:1.0 alpha:0.10];
                [btn setTitleColor:[UIColor colorWithRed:0.98 green:0.96 blue:1.0 alpha:0.92] forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
                btn.layer.borderWidth = 0.5;
                btn.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.18].CGColor;
                btn.layer.shadowOpacity = 0.0f;
            }
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.18 animations:apply];
    } else {
        apply();
    }
}

- (void)onTabButtonTapped:(UIButton *)sender {
    self.selectedTabIndex = sender.tag;
    [self stopDetailWatch];
    [self.classSearchBar resignFirstResponder];
    [self.sceneSearchBar resignFirstResponder];
    self.classDetailContainer.hidden = YES;
    [self updateTabButtonsAppearanceAnimated:YES];
    [self syncActiveTabVisibility];
    if (self.selectedTabIndex == 1 && !self.hasLoadedSceneOnce) {
        [self onTapRefreshScene];
    }
}

- (void)syncActiveTabVisibility {
    NSInteger idx = self.selectedTabIndex;
    self.cameraScrollView.hidden = (idx != 0);
    self.sceneContainer.hidden = (idx != 1);
    self.classesContainer.hidden = (idx != 2);
    self.assembliesContainer.hidden = (idx != 3);
    [self updateTabButtonsAppearanceAnimated:NO];
    if (idx == 1) [self layoutTableHeaderView:self.sceneTableView];
    else if (idx == 3) [self layoutTableHeaderView:self.assembliesTableView];
}

- (U3DCameraSnapshot *)activeCameraSnapshot {
    NSArray<U3DCameraSnapshot *> *cams = self.snapshot.allCameras;
    if (cams.count > 0) {
        NSUInteger idx = self.selectedCameraIndex < cams.count ? self.selectedCameraIndex : 0;
        return cams[idx];
    }
    return self.snapshot.cameraSnapshot;
}

- (void)applySnapshot:(U3DRuntimeSnapshot *)snap {
    self.snapshot = snap;
    self.isLoading = NO;
    self.refreshAllButton.enabled = YES;
    if (self.selectedCameraIndex >= snap.allCameras.count) {
        self.selectedCameraIndex = 0;
    }
    [self updateUIState];
}

- (void)updateUIState {
    U3DRuntimeSnapshot *snap = self.snapshot;
    if (!snap) {
        self.subtitleLabel.text = self.isLoading ? @"正在采集运行时 IL2CPP 与摄像机..." : @"尚未采集（点击右上角刷新）";
        self.cameraInfoTextView.text = self.isLoading ? @"正在扫描 IL2CPP Domain 与场景相机..." : @"点击「刷新」立即采集。";
        return;
    }

    if (!snap.ready) {
        self.subtitleLabel.text = @"采集失败";
        self.cameraInfoTextView.text = snap.errorMessage ?: @"未知错误";
        return;
    }

    self.subtitleLabel.text = [NSString stringWithFormat:@"%@ 0x%lx | %lu 程序集 | %lu 类",
                               snap.moduleName, (unsigned long)snap.moduleBase,
                               (unsigned long)snap.totalAssemblies, (unsigned long)snap.totalClasses];
    self.imagesHeaderTextView.text = snap.machOImagesReport ?: @"";
    [self updateCameraViews:[self activeCameraSnapshot]];
    [self applyClassFilter];
    [self.assembliesTableView reloadData];
    [self layoutTableHeaderView:self.assembliesTableView];
    [self layoutTableHeaderView:self.sceneTableView];
}

- (void)updateCameraViews:(U3DCameraSnapshot *)cam {
    NSUInteger camTotal = self.snapshot.allCameras.count;
    if (camTotal > 1) {
        self.switchCamBtn.hidden = NO;
        [self.switchCamBtn setTitle:[NSString stringWithFormat:@"相机(%lu/%lu)",
                                     (unsigned long)(self.selectedCameraIndex + 1),
                                     (unsigned long)camTotal]
                           forState:UIControlStateNormal];
    } else {
        self.switchCamBtn.hidden = YES;
    }

    if (!cam) {
        self.cameraInfoTextView.text = @"暂无相机数据";
        return;
    }
    if (!cam.found) {
        self.cameraInfoTextView.text = [NSString stringWithFormat:
                                        @"未获取到激活摄像机 (%@)\nScreen: %d x %d\n提示: 请进入游戏画面后再点「刷新相机」。",
                                        cam.diagnosticNote, cam.screenWidth, cam.screenHeight];
        self.viewMatTextView.text = @"--";
        self.projMatTextView.text = @"--";
        self.c2wMatTextView.text = @"--";
        self.viewOffsetBadge.hidden = YES;
        self.projOffsetBadge.hidden = YES;
        self.diffCardView.hidden = YES;
        return;
    }

    NSMutableString *info = [NSMutableString string];
    [info appendFormat:@"Source          : %@  (%lu/%lu)\n",
                       cam.source,
                       (unsigned long)(cam.cameraIndex + 1),
                       (unsigned long)MAX(1, cam.totalCameraCount)];
    if (cam.cameraName.length > 0) {
        [info appendFormat:@"Name / Enabled  : %@  |  %@\n", cam.cameraName, cam.isEnabled ? @"YES" : @"NO"];
    }
    [info appendFormat:@"Screen / Pixel  : %d x %d  |  %d x %d\n", cam.screenWidth, cam.screenHeight, cam.pixelWidth, cam.pixelHeight];
    if (cam.orthographic) {
        [info appendFormat:@"Projection      : Ortho (Size %.3f, Aspect %.3f) | Depth %.1f\n",
                           cam.orthographicSize, cam.aspect, cam.depth];
    } else {
        [info appendFormat:@"Projection      : Persp (FOV %.2f, Aspect %.3f) | Near %.3f Far %.1f\n",
                           cam.fieldOfView, cam.aspect, cam.nearClipPlane, cam.farClipPlane];
    }
    [info appendFormat:@"RenderTarget    : %@  |  CullingMask: 0x%08x\n",
                       cam.hasRenderTarget ? @"YES (Offscreen)" : @"NO (Screen)",
                       (uint32_t)cam.cullingMask];
    [info appendFormat:@"Managed Camera* : 0x%lx  |  Transform*: 0x%lx\n",
                       (unsigned long)cam.managedCameraPtr,
                       (unsigned long)cam.cameraTransformPtr];
    [info appendFormat:@"Native  Camera* : 0x%lx (+0x%zx)  |  Root*: 0x%lx",
                       (unsigned long)cam.nativeCameraPtr,
                       cam.cachedPtrFieldOffset,
                       (unsigned long)cam.rootTransformPtr];
    if (cam.hasPosition) {
        [info appendFormat:@"\nPosition (XYZ)  : (%.4f, %.4f, %.4f)", cam.position.x, cam.position.y, cam.position.z];
    }
    if (cam.hasForward) {
        [info appendFormat:@"\nForward  (XYZ)  : (%.4f, %.4f, %.4f)", cam.forward.x, cam.forward.y, cam.forward.z];
    }
    if (self.snapshot.allCameras.count > 1) {
        [info appendFormat:@"\n\n--- 多相机管线总览 (%lu) ---", (unsigned long)self.snapshot.allCameras.count];
        for (U3DCameraSnapshot *c in self.snapshot.allCameras) {
            [info appendFormat:@"\n%@", [c compactLineSummary]];
        }
    }
    self.cameraInfoTextView.text = info;

    if (cam.hasWorldToCamera) {
        U3DMatrix4x4 m = cam.worldToCameraMatrix;
        self.viewMatTextView.text = U3DFormat4x4Aligned(&m);
        if (cam.probedNativeWorldToCameraOffset >= 0) {
            self.viewOffsetBadge.text = [NSString stringWithFormat:@" 实测 nativeCam + 0x%lx%@ ",
                                         (long)cam.probedNativeWorldToCameraOffset,
                                         cam.probedNativeWorldToCameraTransposed ? @" [row-major]" : @""];
            self.viewOffsetBadge.hidden = NO;
        } else {
            self.viewOffsetBadge.hidden = YES;
        }
    } else {
        self.viewMatTextView.text = @"--";
        self.viewOffsetBadge.hidden = YES;
    }

    if (cam.hasProjection) {
        U3DMatrix4x4 m = cam.projectionMatrix;
        self.projMatTextView.text = U3DFormat4x4Aligned(&m);
        if (cam.probedNativeProjectionOffset >= 0) {
            self.projOffsetBadge.text = [NSString stringWithFormat:@" 实测 nativeCam + 0x%lx%@ ",
                                         (long)cam.probedNativeProjectionOffset,
                                         cam.probedNativeProjectionTransposed ? @" [row-major]" : @""];
            self.projOffsetBadge.hidden = NO;
        } else {
            self.projOffsetBadge.hidden = YES;
        }
    } else {
        self.projMatTextView.text = @"--";
        self.projOffsetBadge.hidden = YES;
    }

    if (cam.hasCameraToWorld) {
        U3DMatrix4x4 m = cam.cameraToWorldMatrix;
        self.c2wMatTextView.text = U3DFormat4x4Aligned(&m);
    } else {
        self.c2wMatTextView.text = @"--";
    }

    if (self.baselineCamera && self.baselineCamera.found) {
        self.diffCardView.hidden = NO;
        U3DCameraSnapshot *base = self.baselineCamera;
        NSString *posLine = (cam.hasPosition && base.hasPosition)
            ? [NSString stringWithFormat:@"(%+.4f, %+.4f, %+.4f)",
               cam.position.x - base.position.x,
               cam.position.y - base.position.y,
               cam.position.z - base.position.z]
            : @"N/A";
        NSString *fwdLine = (cam.hasForward && base.hasForward)
            ? [NSString stringWithFormat:@"(%+.4f, %+.4f, %+.4f)",
               cam.forward.x - base.forward.x,
               cam.forward.y - base.forward.y,
               cam.forward.z - base.forward.z]
            : @"N/A";
        NSString *viewLine = @"N/A";
        if (cam.hasWorldToCamera && base.hasWorldToCamera) {
            U3DMatrix4x4 curView = cam.worldToCameraMatrix, baseView = base.worldToCameraMatrix;
            float viewDelta = U3DMatrixMaxDiff(&curView, &baseView);
            viewLine = [NSString stringWithFormat:@"%.5f (%@)", viewDelta, viewDelta > 1e-4f ? @"已变化" : @"未变化"];
        }
        NSString *projLine = @"N/A";
        if (cam.hasProjection && base.hasProjection) {
            U3DMatrix4x4 curProj = cam.projectionMatrix, baseProj = base.projectionMatrix;
            float projDelta = U3DMatrixMaxDiff(&curProj, &baseProj);
            projLine = [NSString stringWithFormat:@"%.5f (%@)", projDelta, projDelta > 1e-4f ? @"已变化" : @"恒定"];
        }
        self.diffTextView.text = [NSString stringWithFormat:
                                  @"Position Delta    : %@\n"
                                   "Forward  Delta    : %@\n"
                                   "FOV      Delta    : %+.3f\n"
                                   "worldToCamera dMax: %@\n"
                                   "projection    dMax: %@\n"
                                   "NativeOffset      : View +0x%lx (基准 +0x%lx) | Proj +0x%lx",
                                  posLine,
                                  fwdLine,
                                  cam.fieldOfView - base.fieldOfView,
                                  viewLine,
                                  projLine,
                                  (long)cam.probedNativeWorldToCameraOffset,
                                  (long)base.probedNativeWorldToCameraOffset,
                                  (long)cam.probedNativeProjectionOffset];
    } else {
        self.diffCardView.hidden = YES;
    }
    [self syncGlobalDebugControls];
}

- (void)applyClassFilter {
    NSArray<U3DClassEntry *> *all = self.snapshot.classes ?: @[];
    NSString *q = [self.classSearchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    NSString *asmFilter = self.selectedAssemblyFilter;

    if (asmFilter.length > 0) {
        [self.activeFilterChip setTitle:[NSString stringWithFormat:@"%@ x", asmFilter] forState:UIControlStateNormal];
        self.activeFilterChip.hidden = NO;
    } else {
        self.activeFilterChip.hidden = YES;
    }

    if (q.length == 0 && asmFilter.length == 0) {
        self.filteredClasses = all;
    } else {
        NSMutableArray<U3DClassEntry *> *res = [NSMutableArray array];
        for (U3DClassEntry *c in all) {
            if (asmFilter.length > 0 && ![c.assemblyName isEqualToString:asmFilter]) {
                continue;
            }
            if (q.length > 0) {
                NSString *haystack = c.lowercaseSearchKey ?: [[NSString stringWithFormat:@"%@ %@", c.fullName, c.assemblyName] lowercaseString];
                if (![haystack containsString:q]) {
                    continue;
                }
            }
            [res addObject:c];
        }
        self.filteredClasses = res;
    }

    self.classCountLabel.text = [NSString stringWithFormat:@"显示 %lu / %lu 个类",
                                 (unsigned long)self.filteredClasses.count, (unsigned long)all.count];
    [self.classTableView reloadData];
}

- (void)applySceneFilter {
    NSArray<U3DSceneObjectEntry *> *all = self.sceneObjects ?: @[];
    NSString *q = [self.sceneSearchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].lowercaseString;
    if (q.length == 0) {
        self.filteredSceneObjects = all;
    } else {
        NSMutableArray<U3DSceneObjectEntry *> *res = [NSMutableArray array];
        for (U3DSceneObjectEntry *o in all) {
            if ([o.name.lowercaseString containsString:q] || [o.tag.lowercaseString containsString:q]) {
                [res addObject:o];
            }
        }
        self.filteredSceneObjects = res;
    }
    self.sceneCountLabel.text = [NSString stringWithFormat:@"场景对象: %lu / %lu",
                                 (unsigned long)self.filteredSceneObjects.count,
                                 (unsigned long)all.count];
    [self.sceneTableView reloadData];
    [self layoutTableHeaderView:self.sceneTableView];
}

- (void)onTapRefreshScene {
    self.sceneCountLabel.text = @"正在扫描场景对象...";
    [[U3DDumperEngine shared] probeSceneObjectsWithMaxCount:4000 completion:^(NSArray<U3DSceneObjectEntry *> *objects) {
        self.hasLoadedSceneOnce = YES;
        self.sceneObjects = objects ?: @[];
        [self applySceneFilter];
        [self showToast:[NSString stringWithFormat:@"已扫描 %lu 个场景对象", (unsigned long)self.sceneObjects.count]];
    }];
}

- (void)onTapExportSceneOnly {
    if (self.sceneObjects.count == 0) {
        [[U3DDumperEngine shared] probeSceneObjectsWithMaxCount:1500 completion:^(NSArray<U3DSceneObjectEntry *> *objects) {
            self.hasLoadedSceneOnce = YES;
            self.sceneObjects = objects ?: @[];
            [self applySceneFilter];
            if (self.sceneObjects.count == 0) {
                [self.hostWindow endTemporaryKeySession];
                [self showToast:@"当前无场景对象可导出"];
                return;
            }
            [[U3DDumperEngine shared] cleanupTempExports];
            NSURL *u = [[U3DDumperEngine shared] writeTempSceneReportForObjects:self.sceneObjects];
            if (u) {
                [self presentShareItems:@[u]];
            } else {
                [self.hostWindow endTemporaryKeySession];
                [self showToast:@"导出场景对象失败"];
            }
        }];
        return;
    }
    [[U3DDumperEngine shared] cleanupTempExports];
    NSURL *u = [[U3DDumperEngine shared] writeTempSceneReportForObjects:self.sceneObjects];
    if (u) {
        [self presentShareItems:@[u]];
    } else {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"导出场景对象失败"];
    }
}

- (void)onTapDetailSecondaryAction {
    if (self.currentDetailSceneObj) {
        self.detailCodeTextView.text = [[U3DDumperEngine shared] inspectComponentsForSceneObject:self.currentDetailSceneObj];
        [self showToast:@"已刷新对象组件字段值"];
        return;
    }
    if (!self.currentDetailClass) return;
    self.showingStaticValues = !self.showingStaticValues;
    if (self.showingStaticValues) {
        [self.detailSecondaryBtn setTitle:@"类定义" forState:UIControlStateNormal];
        self.detailCodeTextView.text = [[U3DDumperEngine shared] formatLiveStaticFieldsForClass:self.currentDetailClass];
    } else {
        [self.detailSecondaryBtn setTitle:@"静态值" forState:UIControlStateNormal];
        self.detailCodeTextView.text = [[U3DDumperEngine shared] formatDetailForClass:self.currentDetailClass];
    }
}

- (void)onTapRefreshAll {
    if (self.isLoading) return;
    self.isLoading = YES;
    self.refreshAllButton.enabled = NO;
    self.subtitleLabel.text = @"全量采集中...";
    [[U3DDumperEngine shared] captureSnapshotWithCompletion:^(U3DRuntimeSnapshot *snap) {
        [self applySnapshot:snap];
        [self showToast:[NSString stringWithFormat:@"已刷新: %lu 类", (unsigned long)snap.totalClasses]];
    }];
}

- (void)onTapRefreshCameraOnly {
    [[U3DDumperEngine shared] refreshCameraOnlyWithCompletion:^(NSArray<U3DCameraSnapshot *> *cams) {
        if (self.selectedCameraIndex >= cams.count) {
            self.selectedCameraIndex = 0;
        }
        U3DCameraSnapshot *cam = [self activeCameraSnapshot];
        [self updateCameraViews:cam];
        if (cam.found) {
            [self showToast:[NSString stringWithFormat:@"已刷新相机 (%lu 个)", (unsigned long)cams.count]];
        } else {
            [self showToast:@"暂未检测到激活相机"];
        }
    }];
}

- (void)onTapSwitchCamera {
    NSUInteger total = self.snapshot.allCameras.count;
    if (total <= 1) return;
    self.selectedCameraIndex = (self.selectedCameraIndex + 1) % total;
    self.espActiveCamera = nil;
    U3DCameraSnapshot *cam = [self activeCameraSnapshot];
    if (self.snapshot) {
        self.snapshot.cameraSnapshot = cam;
    }
    [self updateCameraViews:cam];
    [self showToast:[NSString stringWithFormat:@"已切换至相机 %lu/%lu (%@)",
                     (unsigned long)(self.selectedCameraIndex + 1),
                     (unsigned long)total,
                     cam.cameraName.length > 0 ? cam.cameraName : cam.source]];
}

- (void)onTapToggleBaseline {
    if (self.baselineCamera) {
        self.baselineCamera = nil;
        [self.baselineBtn setTitle:@"设为基准" forState:UIControlStateNormal];
        [self updateCameraViews:[self activeCameraSnapshot]];
        [self showToast:@"已清除基准对比"];
    } else {
        U3DCameraSnapshot *cur = [self activeCameraSnapshot];
        if (cur && cur.found) {
            self.baselineCamera = cur;
            [self.baselineBtn setTitle:@"清除基准" forState:UIControlStateNormal];
            [self updateCameraViews:cur];
            [self showToast:@"已锁定基准，移动或抬头后点刷新相机"];
        } else {
            [self showToast:@"当前无有效相机可设为基准"];
        }
    }
}

- (void)onTapClearAssemblyFilter {
    self.selectedAssemblyFilter = nil;
    [self applyClassFilter];
}

- (void)onTapCloseClassDetail {
    [self stopDetailWatch];
    self.classDetailContainer.hidden = YES;
}

- (void)stopDetailWatch {
    self.isWatchingDetail = NO;
    [self.watchTimer invalidate];
    self.watchTimer = nil;
    self.lastWatchedFieldValues = nil;
    [self.recentChangedFieldKeys removeAllObjects];
    if (self.detailWatchBtn) {
        [self.detailWatchBtn setTitle:@"监控" forState:UIControlStateNormal];
        [self.detailWatchBtn setTitleColor:[UIColor systemPurpleColor] forState:UIControlStateNormal];
    }
}

- (NSDictionary<NSString *, NSString *> *)parseFieldLinesFromText:(NSString *)text {
    NSMutableDictionary<NSString *, NSString *> *map = [NSMutableDictionary dictionary];
    NSArray<NSString *> *lines = [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    NSString *currentSection = @"";
    for (NSString *raw in lines) {
        NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if ([line hasPrefix:@"["] && [line containsString:@"@ 0x"]) {
            currentSection = line;
            continue;
        }
        if (![line hasPrefix:@"+0x"] && ![line hasPrefix:@"static +0x"] && ![line hasPrefix:@"static TLS"]) continue;
        NSRange eqRange = [line rangeOfString:@" = "];
        if (eqRange.location == NSNotFound) continue;
        NSString *key = [[line substringToIndex:eqRange.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *val = [[line substringFromIndex:eqRange.location + eqRange.length] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (key.length > 0) {
            NSString *scopedKey = currentSection.length > 0
                ? [NSString stringWithFormat:@"%@|%@", currentSection, key]
                : key;
            map[scopedKey] = val;
        }
    }
    return map;
}

- (void)runDetailWatchTick {
    if (!self.isWatchingDetail || self.classDetailContainer.hidden) {
        [self stopDetailWatch];
        return;
    }
    NSString *liveText = nil;
    if (self.currentDetailSceneObj) {
        liveText = [[U3DDumperEngine shared] inspectComponentsForSceneObject:self.currentDetailSceneObj];
    } else if (self.currentDetailClass) {
        if (!self.showingStaticValues) {
            self.showingStaticValues = YES;
            [self.detailSecondaryBtn setTitle:@"类定义" forState:UIControlStateNormal];
        }
        liveText = [[U3DDumperEngine shared] formatLiveStaticFieldsForClass:self.currentDetailClass];
    } else {
        [self stopDetailWatch];
        return;
    }

    NSDictionary<NSString *, NSString *> *currentMap = [self parseFieldLinesFromText:liveText];
    NSMutableArray<NSString *> *changedSummaries = [NSMutableArray array];
    if (self.lastWatchedFieldValues) {
        for (NSString *key in currentMap) {
            NSString *oldVal = self.lastWatchedFieldValues[key];
            NSString *newVal = currentMap[key];
            if (oldVal && ![oldVal isEqualToString:newVal]) {
                [self.recentChangedFieldKeys addObject:key];
                [changedSummaries addObject:[NSString stringWithFormat:@"[Δ] %@ : %@ -> %@", key, oldVal, newVal]];
            }
        }
    }
    self.lastWatchedFieldValues = currentMap;

    if (changedSummaries.count > 0 || self.recentChangedFieldKeys.count > 0) {
        NSMutableString *decorated = [NSMutableString string];
        [decorated appendFormat:@"// === [实时变动监控中 0.5s | 本次变动 %lu | 累计变动 %lu] ===\n",
                                (unsigned long)changedSummaries.count,
                                (unsigned long)self.recentChangedFieldKeys.count];
        for (NSString *item in changedSummaries) {
            [decorated appendFormat:@"// %@\n", item];
        }
        [decorated appendString:@"\n"];
        [decorated appendString:liveText];
        self.detailCodeTextView.text = decorated;
    } else {
        self.detailCodeTextView.text = [NSString stringWithFormat:@"// === [实时变动监控中 0.5s | 等待数值变化...] ===\n\n%@", liveText];
    }
}

- (void)onTapToggleDetailWatch {
    if (self.isWatchingDetail) {
        [self stopDetailWatch];
        [self showToast:@"已停止实时字段监控"];
        return;
    }
    if (!self.currentDetailSceneObj && !self.currentDetailClass) {
        [self showToast:@"当前详情页不支持字段监控"];
        return;
    }
    self.isWatchingDetail = YES;
    self.lastWatchedFieldValues = nil;
    [self.recentChangedFieldKeys removeAllObjects];
    [self.detailWatchBtn setTitle:@"停监控" forState:UIControlStateNormal];
    [self.detailWatchBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    [self runDetailWatchTick];
    __weak U3DOverlayViewController *weakSelf = self;
    self.watchTimer = [NSTimer scheduledTimerWithTimeInterval:0.5 repeats:YES block:^(__unused NSTimer *t) {
        [weakSelf runDetailWatchTick];
    }];
    [self showToast:@"已开启 0.5s 字段变动监控"];
}

- (BOOL)hasAnyESPOverlayEnabled {
    return (self.espBoxEnabled || self.espSkeletonEnabled || self.espAntennaMode > 0 || self.autoLockMode > 0 || self.espBulletTrackEnabled || self.pinnedESPTarget != nil);
}

- (void)stopW2SOverlay {
    if (self.autoLockMode == 1 && self.espActiveCamera) {
        [[U3DDumperEngine shared] restoreCameraAimState:self.espActiveCamera];
    }
    [[U3DDumperEngine shared] disableBulletTrack];
    self.isW2SActive = NO;
    self.espBoxEnabled = NO;
    self.espBulletTrackEnabled = NO;
    self.pinnedESPTarget = nil;
    self.autoLockedTarget = nil;
    self.lastW2STickTime = 0;
    self.autoLockedAcquireTime = 0;
    self.lastBulletModeNote = nil;
    self.cachedVisibleRenderers = nil;
    self.hasProbedRenderersThisSession = NO;
    self.espActiveCamera = nil;
    self.lastRendererProbeTime = 0;
    self.lastCameraDiscoveryTime = 0;
    [self.espDisplayLink invalidate];
    self.espDisplayLink = nil;
    self.espPreviewView.hidden = YES;
    self.espCountBadgeLabel.hidden = YES;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.espFillLayer.path = NULL;
    self.espShadowLayer.path = NULL;
    self.espCornerLayer.path = NULL;
    self.espEnemyCornerLayer.path = NULL;
    self.espFriendlyCornerLayer.path = NULL;
    self.espAntennaLayer.path = NULL;
    self.espEnemyAntennaLayer.path = NULL;
    self.espFriendlyAntennaLayer.path = NULL;
    self.espSkeletonShadowLayer.path = NULL;
    self.espSkeletonLayer.path = NULL;
    self.espEnemySkeletonLayer.path = NULL;
    self.espFriendlySkeletonLayer.path = NULL;
    self.espLockSkeletonLayer.path = NULL;
    self.espMarkerLayer.path = NULL;
    self.espFovCircleLayer.path = NULL;
    self.espLockLineLayer.path = NULL;
    self.espLockCornerLayer.path = NULL;
    self.espLockReticleLayer.path = NULL;
    for (CATextLayer *lbl in self.espLabelPool) {
        lbl.hidden = YES;
    }
    [CATransaction commit];

    [self.w2sToggleBtn setTitle:@"方框:关" forState:UIControlStateNormal];
    [self.w2sToggleBtn setTitleColor:[UIColor systemOrangeColor] forState:UIControlStateNormal];
    self.autoLockMode = 0;
    [self.espAutoLockToggleBtn setTitle:@"自瞄:关" forState:UIControlStateNormal];
    [self.espAutoLockToggleBtn setTitleColor:[UIColor systemYellowColor] forState:UIControlStateNormal];
    self.espAntennaMode = 0;
    [self.espAntennaToggleBtn setTitle:@"射线:关" forState:UIControlStateNormal];
    [self.espAntennaToggleBtn setTitleColor:U3DCyanAccent() forState:UIControlStateNormal];
    self.espSkeletonEnabled = NO;
    [self.espSkeletonToggleBtn setTitle:@"骨骼:关" forState:UIControlStateNormal];
    [self.espSkeletonToggleBtn setTitleColor:[UIColor systemTealColor] forState:UIControlStateNormal];
    [self.espBulletTrackBtn setTitle:@"追踪:关" forState:UIControlStateNormal];
    [self.espBulletTrackBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    [self updateFloatingPillAppearance];
    if (self.currentDetailSceneObj) {
        [self.detailExportBtn setTitle:@"画框" forState:UIControlStateNormal];
    }
}

- (BOOL)isNonEntityUtilityObject:(U3DSceneObjectEntry *)e {
    if (e.layer == 5) return YES;
    NSString *lower = [e.name lowercaseString];
    if (lower.length == 0) return YES;
    if ([lower containsString:@"camera"] ||
        [lower containsString:@"canvas"] ||
        [lower containsString:@"eventsystem"] ||
        [lower containsString:@"directional light"] ||
        [lower containsString:@"audiolistener"] ||
        [lower containsString:@"reflection"] ||
        [lower containsString:@"probe"] ||
        [lower containsString:@"volume"] ||
        [lower containsString:@"postprocess"] ||
        [lower containsString:@"manager"] ||
        [lower containsString:@"spawner"] ||
        [lower containsString:@"audio"] ||
        [lower containsString:@"sound"] ||
        [lower containsString:@"music"] ||
        [lower containsString:@"effect"] ||
        [lower containsString:@"particle"] ||
        [lower containsString:@"fog"] ||
        [lower containsString:@"shadow"] ||
        [lower containsString:@"sky"] ||
        [lower containsString:@"viewmodel"] ||
        [lower containsString:@"new_hands"] ||
        [lower containsString:@"fp_"] ||
        [lower containsString:@"firstperson"] ||
        [lower hasPrefix:@"splash"] ||
        [lower isEqualToString:@"background"] ||
        [lower isEqualToString:@"fill"]) {
        return YES;
    }
    return NO;
}

- (BOOL)isLocalViewmodelOrStaticProp:(U3DSceneObjectEntry *)e {
    NSString *lower = [e.name lowercaseString];
    if ([lower containsString:@"viewmodel"] ||
        [lower containsString:@"firstperson"] ||
        [lower containsString:@"fps_hand"] ||
        [lower containsString:@"fpshand"] ||
        [lower containsString:@"fps_arm"] ||
        [lower containsString:@"fpsarm"] ||
        [lower containsString:@"fps_gun"] ||
        [lower containsString:@"glove"] ||
        [lower containsString:@"sleeve"] ||
        [lower containsString:@"template"] ||
        [lower containsString:@"localplayer"]) {
        return YES;
    }
    if (self.espCharactersOnly) {
        if ([lower containsString:@"pipe"] ||
            [lower containsString:@"barrel"] ||
            [lower containsString:@"crate"] ||
            [lower isEqualToString:@"box"] ||
            ([lower containsString:@"box"] && ![lower containsString:@"hitbox"]) ||
            [lower containsString:@"sign"] ||
            [lower containsString:@"door"] ||
            [lower containsString:@"wall"] ||
            [lower containsString:@"floor"] ||
            [lower containsString:@"roof"] ||
            [lower containsString:@"stair"] ||
            [lower containsString:@"button"] ||
            [lower containsString:@"barricade"] ||
            [lower containsString:@"stripe"]) {
            return YES;
        }
    }
    return NO;
}

- (void)triggerSilentSceneRescanWithPinnedTarget:(nullable U3DSceneObjectEntry *)pinnedTarget {
    if (self.isAutoScanningScene) return;
    self.isAutoScanningScene = YES;
    self.lastAutoSceneScanTime = CFAbsoluteTimeGetCurrent();
    uintptr_t pinnedManaged = pinnedTarget.managedGameObjectPtr;
    uintptr_t pinnedNative = pinnedTarget.nativeGameObjectPtr;
    NSString *pinnedName = pinnedTarget.name;
    __weak U3DOverlayViewController *weakSelf = self;
    [[U3DDumperEngine shared] probeSceneObjectsWithMaxCount:4000 completion:^(NSArray<U3DSceneObjectEntry *> *objects) {
        U3DOverlayViewController *strongSelf = weakSelf;
        if (!strongSelf) return;
        strongSelf.isAutoScanningScene = NO;
        strongSelf.hasLoadedSceneOnce = YES;
        strongSelf.sceneObjects = objects ?: @[];
        if (strongSelf.pinnedESPTarget) {
            U3DSceneObjectEntry *rebound = nil;
            if (pinnedManaged >= 0x10000 || pinnedNative >= 0x10000) {
                for (U3DSceneObjectEntry *cand in strongSelf.sceneObjects) {
                    if ((pinnedNative >= 0x10000 && cand.nativeGameObjectPtr == pinnedNative) ||
                        (pinnedManaged >= 0x10000 && cand.managedGameObjectPtr == pinnedManaged)) {
                        rebound = cand;
                        break;
                    }
                }
            }
            if (!rebound && pinnedName.length > 0) {
                NSUInteger nameMatches = 0;
                U3DSceneObjectEntry *nameCand = nil;
                for (U3DSceneObjectEntry *cand in strongSelf.sceneObjects) {
                    if ([cand.name isEqualToString:pinnedName]) {
                        nameMatches++;
                        nameCand = cand;
                    }
                }
                if (nameMatches == 1) {
                    rebound = nameCand;
                }
            }
            strongSelf.pinnedESPTarget = rebound;
        }
        [strongSelf applySceneFilter];
    }];
}

- (void)clearESPLayers {
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.espFillLayer.path = NULL;
    self.espShadowLayer.path = NULL;
    self.espCornerLayer.path = NULL;
    self.espEnemyCornerLayer.path = NULL;
    self.espFriendlyCornerLayer.path = NULL;
    self.espAntennaLayer.path = NULL;
    self.espEnemyAntennaLayer.path = NULL;
    self.espFriendlyAntennaLayer.path = NULL;
    self.espSkeletonShadowLayer.path = NULL;
    self.espSkeletonLayer.path = NULL;
    self.espEnemySkeletonLayer.path = NULL;
    self.espFriendlySkeletonLayer.path = NULL;
    self.espLockSkeletonLayer.path = NULL;
    self.espMarkerLayer.path = NULL;
    self.espFovCircleLayer.path = NULL;
    self.espLockLineLayer.path = NULL;
    self.espLockCornerLayer.path = NULL;
    self.espLockReticleLayer.path = NULL;
    for (CATextLayer *lbl in self.espLabelPool) {
        lbl.hidden = YES;
    }
    [CATransaction commit];
    self.espCountBadgeLabel.hidden = YES;
}

static inline U3DBounds U3DUnionBounds(U3DBounds a, U3DBounds b) {
    float minX = fminf(a.center.x - fabsf(a.extents.x), b.center.x - fabsf(b.extents.x));
    float minY = fminf(a.center.y - fabsf(a.extents.y), b.center.y - fabsf(b.extents.y));
    float minZ = fminf(a.center.z - fabsf(a.extents.z), b.center.z - fabsf(b.extents.z));
    float maxX = fmaxf(a.center.x + fabsf(a.extents.x), b.center.x + fabsf(b.extents.x));
    float maxY = fmaxf(a.center.y + fabsf(a.extents.y), b.center.y + fabsf(b.extents.y));
    float maxZ = fmaxf(a.center.z + fabsf(a.extents.z), b.center.z + fabsf(b.extents.z));
    U3DBounds out;
    out.center = { (minX + maxX) * 0.5f, (minY + maxY) * 0.5f, (minZ + maxZ) * 0.5f };
    out.extents = { (maxX - minX) * 0.5f, (maxY - minY) * 0.5f, (maxZ - minZ) * 0.5f };
    return out;
}

- (NSArray<U3DSceneObjectEntry *> *)mergeCharacterPartsIfNeeded:(NSArray<U3DSceneObjectEntry *> *)entries {
    if (entries.count <= 1) return entries;
    NSMutableArray<U3DSceneObjectEntry *> *merged = [NSMutableArray arrayWithCapacity:entries.count];
    NSMutableArray<NSMutableArray<U3DSceneObjectEntry *> *> *partBuckets = [NSMutableArray arrayWithCapacity:entries.count];

    for (U3DSceneObjectEntry *e in entries) {
        if (!e.hasPosition) continue;
        U3DVector3 pos = e.hasBounds ? e.worldBounds.center : e.position;
        NSInteger matchIdx = -1;
        for (NSUInteger idx = 0; idx < merged.count; idx++) {
            U3DSceneObjectEntry *rep = merged[idx];
            U3DVector3 rPos = rep.hasBounds ? rep.worldBounds.center : rep.position;
            float dx = pos.x - rPos.x;
            float dz = pos.z - rPos.z;
            float dy = fabsf(pos.y - rPos.y);
            float distXZ = sqrtf(dx * dx + dz * dz);
            BOOL sameRootClose = (e.rootTransformPtr != 0 &&
                                  e.rootTransformPtr == rep.rootTransformPtr &&
                                  distXZ <= 2.2f && dy <= 2.6f);
            BOOL veryClosePart = (distXZ <= 0.85f && dy <= 1.85f);
            if (sameRootClose || veryClosePart) {
                matchIdx = (NSInteger)idx;
                break;
            }
        }
        if (matchIdx < 0) {
            U3DSceneObjectEntry *copy = [[U3DSceneObjectEntry alloc] init];
            copy.managedGameObjectPtr = e.managedGameObjectPtr;
            copy.nativeGameObjectPtr = e.nativeGameObjectPtr;
            copy.managedTransformPtr = e.managedTransformPtr;
            copy.nativeTransformPtr = e.nativeTransformPtr;
            copy.rootTransformPtr = e.rootTransformPtr;
            copy.didResolveBoundsSource = e.didResolveBoundsSource;
            copy.cachedBoundsComponentPtr = e.cachedBoundsComponentPtr;
            copy.cachedBoundsComponentNativePtr = e.cachedBoundsComponentNativePtr;
            copy.cachedBoundsComponentClassPtr = e.cachedBoundsComponentClassPtr;
            copy.boundsComponentIsCollider = e.boundsComponentIsCollider;
            copy.name = e.name;
            copy.tag = e.tag;
            copy.layer = e.layer;
            copy.activeInHierarchy = e.activeInHierarchy;
            copy.hasPosition = e.hasPosition;
            copy.position = e.position;
            copy.hasBounds = e.hasBounds;
            copy.worldBounds = e.worldBounds;
            copy.entityFaction = e.entityFaction;
            copy.teamId = e.teamId;
            copy.isNPC = e.isNPC;
            copy.hasHealth = e.hasHealth;
            copy.healthValue = e.healthValue;
            copy.isDead = e.isDead;
            copy.cachedHeadTransformPtr = e.cachedHeadTransformPtr;
            copy.cachedHeadTransformNativePtr = e.cachedHeadTransformNativePtr;
            copy.hasHeadPos = e.hasHeadPos;
            copy.headPos = e.headPos;
            copy.cachedChestTransformPtr = e.cachedChestTransformPtr;
            copy.cachedChestTransformNativePtr = e.cachedChestTransformNativePtr;
            copy.hasChestPos = e.hasChestPos;
            copy.chestPos = e.chestPos;
            copy.hasSkeleton = e.hasSkeleton;
            copy.didProbeSkeleton = e.didProbeSkeleton;
            copy.skeleton = e.skeleton;
            [merged addObject:copy];
            NSMutableArray<U3DSceneObjectEntry *> *bucket = [NSMutableArray arrayWithObject:e];
            [partBuckets addObject:bucket];
        } else {
            U3DSceneObjectEntry *match = merged[(NSUInteger)matchIdx];
            [partBuckets[(NSUInteger)matchIdx] addObject:e];
            if (match.entityFaction == 0 && e.entityFaction != 0) match.entityFaction = e.entityFaction;
            if (match.teamId < 0 && e.teamId >= 0) match.teamId = e.teamId;
            if (e.isNPC) match.isNPC = YES;
            if (!match.hasHealth && e.hasHealth) {
                match.hasHealth = YES;
                match.healthValue = e.healthValue;
            }
            if (e.isDead) match.isDead = YES;
            if (!match.hasHeadPos && e.hasHeadPos) {
                match.cachedHeadTransformPtr = e.cachedHeadTransformPtr;
                match.cachedHeadTransformNativePtr = e.cachedHeadTransformNativePtr;
                match.hasHeadPos = YES;
                match.headPos = e.headPos;
            }
            if (!match.hasChestPos && e.hasChestPos) {
                match.cachedChestTransformPtr = e.cachedChestTransformPtr;
                match.cachedChestTransformNativePtr = e.cachedChestTransformNativePtr;
                match.hasChestPos = YES;
                match.chestPos = e.chestPos;
            }
            if (e.hasSkeleton && (!match.hasSkeleton || e.skeleton.validCount > match.skeleton.validCount)) {
                match.hasSkeleton = YES;
                match.skeleton = e.skeleton;
            }
            if (e.hasBounds) {
                if (match.hasBounds) {
                    match.worldBounds = U3DUnionBounds(match.worldBounds, e.worldBounds);
                    match.position = match.worldBounds.center;
                } else {
                    match.hasBounds = YES;
                    match.worldBounds = e.worldBounds;
                    match.position = e.worldBounds.center;
                }
            }
        }
    }

    if (self.espSkeletonEnabled) {
        for (NSUInteger idx = 0; idx < merged.count; idx++) {
            U3DSceneObjectEntry *match = merged[idx];
            if (match.hasSkeleton) continue;
            NSArray<U3DSceneObjectEntry *> *parts = partBuckets[idx];
            if (parts.count < 4 || !match.hasBounds) continue;

            float minY = match.worldBounds.center.y - fabsf(match.worldBounds.extents.y);
            float maxY = match.worldBounds.center.y + fabsf(match.worldBounds.extents.y);
            float H = maxY - minY;
            float extX = fabsf(match.worldBounds.extents.x);
            float extZ = fabsf(match.worldBounds.extents.z);
            if (H < 0.75f || H > 3.5f || extX > 1.8f || extZ > 1.8f) continue;

            float cx = match.worldBounds.center.x;
            float cz = match.worldBounds.center.z;

            float ux = 1.0f, uz = 0.0f, bestArmR2 = 0.0f;
            for (U3DSceneObjectEntry *p in parts) {
                U3DVector3 wp = p.hasBounds ? p.worldBounds.center : p.position;
                float t = (wp.y - minY) / H;
                if (t < 0.30f || t > 0.82f) continue;
                float dx = wp.x - cx, dz = wp.z - cz;
                float r2 = dx * dx + dz * dz;
                if (r2 > bestArmR2 && r2 > 0.02f) {
                    bestArmR2 = r2;
                    float len = sqrtf(r2);
                    ux = dx / len;
                    uz = dz / len;
                }
            }

            U3DSkeletonData skel;
            memset(&skel, 0, sizeof(skel));
            auto setSlot = [&](int s, U3DVector3 v) {
                skel.bonePositions[s] = v;
                skel.boneValid[s] = 1;
            };

            float bestHeadScore = -1e9f, bestChestDist = 1e9f, bestHipDist = 1e9f;
            float bestUArmY[2] = {-1e9f, -1e9f}, bestLArmY[2] = {1e9f, 1e9f};
            float bestULegY[2] = {-1e9f, -1e9f}, bestFootY[2] = {1e9f, 1e9f};

            for (U3DSceneObjectEntry *p in parts) {
                U3DVector3 wp = p.hasBounds ? p.worldBounds.center : p.position;
                float t = (wp.y - minY) / H;
                float lat = (wp.x - cx) * ux + (wp.z - cz) * uz;
                float absLat = fabsf(lat);
                int sideIdx = (lat < 0.0f) ? 0 : 1;

                if (t >= 0.68f && absLat < 0.25f) {
                    float sc = wp.y - absLat * 0.5f;
                    if (sc > bestHeadScore) {
                        bestHeadScore = sc;
                        setSlot(10, wp);
                    }
                }
                if (t >= 0.45f && t <= 0.78f && absLat < 0.24f) {
                    float d = fabsf(t - 0.62f) + absLat;
                    if (d < bestChestDist) {
                        bestChestDist = d;
                        setSlot(8, wp);
                    }
                }
                if (t >= 0.28f && t <= 0.52f && absLat < 0.24f) {
                    float d = fabsf(t - 0.42f) + absLat;
                    if (d < bestHipDist) {
                        bestHipDist = d;
                        setSlot(0, wp);
                    }
                }
                if (absLat >= 0.08f) {
                    if (t >= 0.40f && t <= 0.84f) {
                        if (wp.y > bestUArmY[sideIdx]) {
                            bestUArmY[sideIdx] = wp.y;
                            setSlot(sideIdx == 0 ? 11 : 12, wp);
                        }
                        if (wp.y < bestLArmY[sideIdx]) {
                            bestLArmY[sideIdx] = wp.y;
                            setSlot(sideIdx == 0 ? 13 : 14, wp);
                        }
                    } else if (t < 0.45f) {
                        if (wp.y > bestULegY[sideIdx]) {
                            bestULegY[sideIdx] = wp.y;
                            setSlot(sideIdx == 0 ? 1 : 2, wp);
                        }
                        if (wp.y < bestFootY[sideIdx]) {
                            bestFootY[sideIdx] = wp.y;
                            setSlot(sideIdx == 0 ? 5 : 6, wp);
                        }
                    }
                }
            }
            for (int sideIdx = 0; sideIdx < 2; sideIdx++) {
                int uA = sideIdx == 0 ? 11 : 12, lA = sideIdx == 0 ? 13 : 14;
                if (skel.boneValid[uA] && skel.boneValid[lA] && fabsf(bestUArmY[sideIdx] - bestLArmY[sideIdx]) < 0.05f) {
                    skel.boneValid[lA] = 0;
                }
                int uL = sideIdx == 0 ? 1 : 2, fL = sideIdx == 0 ? 5 : 6;
                if (skel.boneValid[uL] && skel.boneValid[fL] && fabsf(bestULegY[sideIdx] - bestFootY[sideIdx]) < 0.05f) {
                    skel.boneValid[fL] = 0;
                }
            }

            uint8_t vc = 0;
            for (int b = 0; b < U3D_SKELETON_BONE_COUNT; b++) {
                if (skel.boneValid[b]) vc++;
            }
            if (vc >= 2) {
                skel.validCount = vc;
                match.hasSkeleton = YES;
                match.skeleton = skel;
                if (skel.boneValid[10] && !match.hasHeadPos) {
                    match.hasHeadPos = YES;
                    match.headPos = skel.bonePositions[10];
                }
                if (skel.boneValid[8] && !match.hasChestPos) {
                    match.hasChestPos = YES;
                    match.chestPos = skel.bonePositions[8];
                }
            }
        }
    }
    return merged;
}

- (U3DVector3)aimWorldPointForEntry:(U3DSceneObjectEntry *)obj outIsRealBone:(BOOL *)outIsRealBone {
    if (outIsRealBone) *outIsRealBone = NO;
    if (self.espPartMode == 1) {
        if (obj.hasHeadPos) {
            if (outIsRealBone) *outIsRealBone = YES;
            return obj.headPos;
        }
        if (obj.hasSkeleton && obj.skeleton.boneValid[10]) {
            if (outIsRealBone) *outIsRealBone = YES;
            return obj.skeleton.bonePositions[10];
        }
        if (obj.hasSkeleton && obj.skeleton.boneValid[9]) {
            if (outIsRealBone) *outIsRealBone = YES;
            return obj.skeleton.bonePositions[9];
        }
        if (obj.hasBounds) {
            return (U3DVector3){
                obj.worldBounds.center.x,
                obj.worldBounds.center.y + fabsf(obj.worldBounds.extents.y) * 0.72f,
                obj.worldBounds.center.z
            };
        }
        return (U3DVector3){ obj.position.x, obj.position.y + 1.50f, obj.position.z };
    }
    if (self.espPartMode == 2) {
        if (obj.hasChestPos) {
            if (outIsRealBone) *outIsRealBone = YES;
            return obj.chestPos;
        }
        if (obj.hasSkeleton && obj.skeleton.boneValid[8]) {
            if (outIsRealBone) *outIsRealBone = YES;
            return obj.skeleton.bonePositions[8];
        }
        if (obj.hasSkeleton && obj.skeleton.boneValid[7]) {
            if (outIsRealBone) *outIsRealBone = YES;
            return obj.skeleton.bonePositions[7];
        }
        if (obj.hasBounds) {
            return (U3DVector3){
                obj.worldBounds.center.x,
                obj.worldBounds.center.y + fabsf(obj.worldBounds.extents.y) * 0.25f,
                obj.worldBounds.center.z
            };
        }
        return (U3DVector3){ obj.position.x, obj.position.y + 1.00f, obj.position.z };
    }
    if (obj.hasSkeleton && obj.skeleton.boneValid[7]) {
        if (outIsRealBone) *outIsRealBone = YES;
        return obj.skeleton.bonePositions[7];
    }
    if (obj.hasSkeleton && obj.skeleton.boneValid[0]) {
        if (outIsRealBone) *outIsRealBone = YES;
        return obj.skeleton.bonePositions[0];
    }
    return obj.hasBounds ? obj.worldBounds.center : (U3DVector3){ obj.position.x, obj.position.y + 0.90f, obj.position.z };
}

- (BOOL)projectSceneEntry:(U3DSceneObjectEntry *)obj
               withCamera:(U3DCameraSnapshot *)cam
                 viewSize:(CGSize)viewSize
           screenExpanded:(CGRect)screenExpanded
           isUserFiltered:(BOOL)isUserFiltered
               outBoxRect:(CGRect *)outRect
                 outDepth:(float *)outDepth {
    CGRect boxRect = CGRectZero;
    float depth = 0.0f;
    BOOL projected = NO;

    if (obj.hasBounds) {
        projected = U3DProjectBoundsToScreenRect(obj.worldBounds,
                                                 cam.worldToCameraMatrix,
                                                 cam.projectionMatrix,
                                                 viewSize,
                                                 &boxRect,
                                                 &depth);
    }
    if (!projected) {
        CGPoint footPt = CGPointZero;
        CGPoint headPt = CGPointZero;
        float clipW = 0.0f;
        U3DVector3 headPos = { obj.position.x, obj.position.y + 1.50f, obj.position.z };
        if (!U3DWorldToScreenProject(obj.position, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &footPt, &clipW)) {
            return NO;
        }
        if (!U3DWorldToScreenProject(headPos, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &headPt, NULL)) {
            headPt = CGPointMake(footPt.x, footPt.y - 38.0);
        }
        depth = clipW;
        CGFloat h = MAX(18.0, fabs(footPt.y - headPt.y));
        CGFloat w = MAX(14.0, h * 0.58);
        CGFloat topY = MIN(headPt.y, footPt.y);
        boxRect = CGRectMake(footPt.x - w * 0.5, topY, w, h);
    }

    if (cam.orthographic && cam.hasPosition) {
        U3DVector3 targetPos = obj.hasBounds ? obj.worldBounds.center : obj.position;
        float dx = targetPos.x - cam.position.x;
        float dy = targetPos.y - cam.position.y;
        float dz = targetPos.z - cam.position.z;
        depth = sqrtf(dx * dx + dy * dy + dz * dz);
    }

    if (!isUserFiltered && !self.pinnedESPTarget && !cam.orthographic && depth < 1.35f) {
        return NO;
    }
    if (boxRect.size.width > viewSize.width * 0.82 && boxRect.size.height > viewSize.height * 0.82) {
        return NO;
    }
    if (boxRect.size.width > viewSize.width * 1.4 || boxRect.size.height > viewSize.height * 1.4) {
        return NO;
    }
    if (!CGRectIntersectsRect(boxRect, screenExpanded)) {
        return NO;
    }

    if (outRect) *outRect = boxRect;
    if (outDepth) *outDepth = depth;
    return YES;
}

- (BOOL)isObjectOnLocalCameraChain:(U3DSceneObjectEntry *)obj camera:(U3DCameraSnapshot *)cam {
    if (!obj || !cam) return NO;
    if (cam.cameraTransformPtr >= 0x10000 && obj.managedTransformPtr == cam.cameraTransformPtr) {
        return YES;
    }
    if (obj.managedTransformPtr >= 0x10000 && cam.closeAncestorTransformPtrs.count > 0 &&
        [cam.closeAncestorTransformPtrs containsObject:@(obj.managedTransformPtr)]) {
        return YES;
    }
    if (cam.hasPosition && obj.hasPosition && !obj.isNPC && obj.entityFaction != 2 &&
        cam.rootTransformPtr >= 0x10000 && obj.rootTransformPtr == cam.rootTransformPtr) {
        float dx = obj.position.x - cam.position.x;
        float dy = fabsf(obj.position.y - cam.position.y);
        float dz = obj.position.z - cam.position.z;
        if ((dx * dx + dz * dz) < 0.56f && dy < 2.0f) {
            return YES;
        }
    }
    return NO;
}

- (NSMutableArray<NSDictionary *> *)projectSlice:(NSArray<U3DSceneObjectEntry *> *)slice
                                      withCamera:(U3DCameraSnapshot *)cam
                                        viewSize:(CGSize)viewSize
                                  screenExpanded:(CGRect)screenExpanded
                                 requireRealBounds:(BOOL)requireRealBounds
                                  isUserFiltered:(BOOL)isUserFiltered {
    NSMutableArray<NSDictionary *> *projectedItems = [NSMutableArray arrayWithCapacity:slice.count];
    for (U3DSceneObjectEntry *obj in slice) {
        if (!obj.hasPosition) continue;
        if (requireRealBounds && !obj.hasBounds) continue;
        if (!isUserFiltered && !self.pinnedESPTarget && (obj.isDead || (obj.hasHealth && obj.healthValue <= 0.0f))) {
            continue;
        }
        CGRect boxRect = CGRectZero;
        float depth = 0.0f;
        if ([self projectSceneEntry:obj
                         withCamera:cam
                           viewSize:viewSize
                     screenExpanded:screenExpanded
                     isUserFiltered:isUserFiltered
                         outBoxRect:&boxRect
                           outDepth:&depth]) {
            [projectedItems addObject:@{
                @"entry": obj,
                @"rect": [NSValue valueWithCGRect:boxRect],
                @"depth": @(depth)
            }];
        }
    }
    if (projectedItems.count > 1) {
        [projectedItems sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"depth"] compare:b[@"depth"]];
        }];
    }
    return projectedItems;
}

- (void)renderW2SOverlayTick {
    if (!self.isW2SActive) return;
    if (self.hostWindow.isPanelOpen) return;

    CGSize viewSize = self.espPreviewView.bounds.size;
    if (viewSize.width <= 0 || viewSize.height <= 0) return;

    NSTimeInterval now = CFAbsoluteTimeGetCurrent();
    float dt = (self.lastW2STickTime > 0.0) ? (float)(now - self.lastW2STickTime) : (1.0f / 60.0f);
    if (dt < 0.004f) dt = 0.004f;
    if (dt > 0.050f) dt = 0.050f;
    self.lastW2STickTime = now;

    if (self.espActiveCamera) {
        if (![[U3DDumperEngine shared] fastRefreshCameraSnapshot:self.espActiveCamera]) {
            self.espActiveCamera = nil;
        }
    }
    if (!self.espActiveCamera && (now - self.lastCameraDiscoveryTime >= 0.6)) {
        self.lastCameraDiscoveryTime = now;
        __weak U3DOverlayViewController *weakSelf = self;
        [[U3DDumperEngine shared] refreshCameraOnlyWithCompletion:^(NSArray<U3DCameraSnapshot *> *cams) {
            U3DOverlayViewController *strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.isW2SActive) return;
            U3DCameraSnapshot *picked = nil;
            if (strongSelf.selectedCameraIndex < cams.count) {
                U3DCameraSnapshot *cand = cams[strongSelf.selectedCameraIndex];
                if (cand.found && cand.isEnabled && !cand.hasRenderTarget && !cand.orthographic) {
                    picked = cand;
                }
            }
            if (!picked) {
                float bestScore = -1e9f;
                for (U3DCameraSnapshot *c in cams) {
                    if (!c.found || !c.isEnabled || !c.hasWorldToCamera || !c.hasProjection) continue;
                    float score = c.depth;
                    if (c.hasRenderTarget) score -= 10000.0f;
                    if (c.orthographic) score -= 5000.0f;
                    if (c.pixelWidth <= 0 || c.pixelHeight <= 0) score -= 2000.0f;
                    NSString *clow = [c.cameraName lowercaseString] ?: @"";
                    if ([clow containsString:@"wpon"] || [clow containsString:@"weapon"] ||
                        [clow containsString:@"viewmodel"] || [clow containsString:@"hud"] ||
                        [clow containsString:@"minimap"] || [clow containsString:@"radar"] ||
                        [clow containsString:@"uicamera"] || [clow containsString:@"shadow"]) {
                        score -= 3000.0f;
                    }
                    if ([c.source containsString:@"Camera.main"]) score += 200.0f;
                    if (score > bestScore) {
                        bestScore = score;
                        picked = c;
                    }
                }
                if (!picked) picked = cams.firstObject;
            }
            if (picked && picked.found && picked.hasWorldToCamera && picked.hasProjection) {
                strongSelf.espActiveCamera = picked;
            }
        }];
    }

    U3DCameraSnapshot *cam = self.espActiveCamera;
    if (!cam || !cam.found || !cam.hasWorldToCamera || !cam.hasProjection) {
        [self clearESPLayers];
        return;
    }

    U3DSceneObjectEntry *pinnedBefore = self.pinnedESPTarget;
    BOOL isUserFiltered = ([self.sceneSearchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length > 0);
    NSArray<U3DSceneObjectEntry *> *slice = nil;
    BOOL usedRendererMode = NO;
    BOOL didProbeRenderersThisTick = NO;

    if (self.pinnedESPTarget) {
        slice = @[self.pinnedESPTarget];
    } else if (!isUserFiltered) {
        double refreshInterval = !self.hasProbedRenderersThisSession ? 0.0 : (self.espRendererDiscoveryPending ? 0.18 : 1.8);
        if (!self.hasProbedRenderersThisSession || (now - self.lastRendererProbeTime >= refreshInterval)) {
            double budgetMs = !self.hasProbedRenderersThisSession ? 6.0 : 2.0;
            BOOL hasPending = NO;
            self.hasProbedRenderersThisSession = YES;
            self.lastRendererProbeTime = now;
            self.cachedVisibleRenderers = [[U3DDumperEngine shared] probeVisibleRenderersCharactersOnly:self.espCharactersOnly
                                                                                       includeSkeleton:self.espSkeletonEnabled
                                                                                            maxResults:256
                                                                                       previousEntries:self.cachedVisibleRenderers
                                                                                           maxBudgetMs:budgetMs
                                                                                   hasPendingDiscovery:&hasPending];
            self.espRendererDiscoveryPending = hasPending;
            didProbeRenderersThisTick = YES;
        }
        if (self.cachedVisibleRenderers.count > 0) {
            CGRect preRankBounds = CGRectMake(-140, -140, viewSize.width + 280, viewSize.height + 280);
            NSMutableArray<NSDictionary *> *rankedRend = [NSMutableArray arrayWithCapacity:MIN((NSUInteger)256, self.cachedVisibleRenderers.count)];
            for (U3DSceneObjectEntry *e in self.cachedVisibleRenderers) {
                if ([self isNonEntityUtilityObject:e]) continue;
                if ([self isLocalViewmodelOrStaticProp:e]) continue;
                if (e.isDead || (e.hasHealth && e.healthValue <= 0.0f)) continue;

                CGPoint prePt = CGPointZero;
                float preW = 0.0f;
                U3DVector3 refPos = e.hasBounds ? e.worldBounds.center : e.position;
                BOOL inFront = U3DWorldToScreenProject(refPos, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &prePt, &preW);
                BOOL onScreen = (inFront && CGRectContainsPoint(preRankBounds, prePt));
                float dist = preW;
                if ((!inFront || cam.orthographic) && cam.hasPosition) {
                    float dx = refPos.x - cam.position.x;
                    float dy = refPos.y - cam.position.y;
                    float dz = refPos.z - cam.position.z;
                    dist = sqrtf(dx * dx + dy * dy + dz * dz);
                }
                if (dist < 0.0f) dist = 1e6f;
                float rankScore = dist;
                if (!onScreen) rankScore += 5000.0f;
                if (!inFront) rankScore += 10000.0f;
                if (e.entityFaction == 2 || e.isNPC || e.hasHeadPos || e.hasHealth) rankScore *= 0.65f;
                [rankedRend addObject:@{ @"entry": e, @"score": @(rankScore) }];
            }
            if (rankedRend.count > 1) {
                [rankedRend sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
                    return [a[@"score"] compare:b[@"score"]];
                }];
            }
            NSMutableArray<U3DSceneObjectEntry *> *rendSlice = [NSMutableArray arrayWithCapacity:MIN((NSUInteger)96, rankedRend.count)];
            for (NSDictionary *item in rankedRend) {
                [rendSlice addObject:item[@"entry"]];
                if (rendSlice.count >= 96) break;
            }
            if (rendSlice.count > 0) {
                slice = rendSlice;
                usedRendererMode = YES;
            }
        }
    }

    if (!slice) {
        NSArray<U3DSceneObjectEntry *> *targets = self.filteredSceneObjects.count > 0 ? self.filteredSceneObjects : self.sceneObjects;
        if (targets.count == 0) {
            [self clearESPLayers];
            [self triggerSilentSceneRescanWithPinnedTarget:nil];
            return;
        }

        CGRect preCullBounds = CGRectMake(-120, -120, viewSize.width + 240, viewSize.height + 240);
        NSMutableArray<NSDictionary *> *onScreenRanked = [NSMutableArray array];

        for (U3DSceneObjectEntry *e in targets) {
            if (!e.activeInHierarchy || !e.hasPosition) continue;
            if (!isUserFiltered && [self isNonEntityUtilityObject:e]) continue;
            if (!isUserFiltered && [self isLocalViewmodelOrStaticProp:e]) continue;
            if (!isUserFiltered && fabsf(e.position.x) + fabsf(e.position.y) + fabsf(e.position.z) <= 0.05f) continue;

            CGPoint prePt = CGPointZero;
            float preW = 0.0f;
            if (!U3DWorldToScreenProject(e.position, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &prePt, &preW)) {
                continue;
            }
            if (!CGRectContainsPoint(preCullBounds, prePt)) {
                continue;
            }
            float distScore = preW;
            if (cam.orthographic && cam.hasPosition) {
                float dx = e.position.x - cam.position.x;
                float dy = e.position.y - cam.position.y;
                float dz = e.position.z - cam.position.z;
                distScore = sqrtf(dx * dx + dy * dy + dz * dz);
            }
            BOOL hasTag = (e.tag.length > 0 && ![e.tag isEqualToString:@"Untagged"]);
            [onScreenRanked addObject:@{
                @"entry": e,
                @"dist": @(distScore),
                @"priority": @(hasTag ? 0 : 1)
            }];
        }

        [onScreenRanked sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            NSInteger pa = [a[@"priority"] integerValue];
            NSInteger pb = [b[@"priority"] integerValue];
            if (pa != pb) return pa < pb ? NSOrderedAscending : NSOrderedDescending;
            return [a[@"dist"] compare:b[@"dist"]];
        }];

        NSMutableArray<U3DSceneObjectEntry *> *picked = [NSMutableArray arrayWithCapacity:128];
        for (NSDictionary *item in onScreenRanked) {
            [picked addObject:item[@"entry"]];
            if (picked.count >= 128) break;
        }
        if (picked.count == 0) {
            NSUInteger cap = MIN((NSUInteger)64, targets.count);
            slice = [targets subarrayWithRange:NSMakeRange(0, cap)];
        } else {
            slice = picked;
        }
    }

    if (!(didProbeRenderersThisTick && usedRendererMode && !self.pinnedESPTarget)) {
        [[U3DDumperEngine shared] sampleScenePositionsForEntries:slice sampleSkeleton:NO maxEntries:MIN((NSUInteger)96, slice.count)];
    }

    if (self.autoLockedTarget && (self.autoLockMode > 0 || self.espBulletTrackEnabled) && !self.pinnedESPTarget) {
        [[U3DDumperEngine shared] sampleScenePositionsForEntries:@[self.autoLockedTarget]
                                                  sampleSkeleton:self.espSkeletonEnabled
                                                      maxEntries:1];
    }

    NSUInteger aliveCount = 0;
    BOOL anyBoundedAlive = NO;
    for (U3DSceneObjectEntry *obj in slice) {
        if (obj.hasPosition) {
            aliveCount++;
            if (obj.hasBounds) anyBoundedAlive = YES;
        }
    }
    if (aliveCount == 0 && (now - self.lastAutoSceneScanTime >= 1.0)) {
        self.cachedVisibleRenderers = nil;
        self.hasProbedRenderersThisSession = NO;
        self.espRendererDiscoveryPending = NO;
        [self triggerSilentSceneRescanWithPinnedTarget:pinnedBefore];
    } else if (!usedRendererMode && !self.pinnedESPTarget && !isUserFiltered && (now - self.lastAutoSceneScanTime >= 2.0)) {
        [self triggerSilentSceneRescanWithPinnedTarget:nil];
    }

    if (!self.pinnedESPTarget && !isUserFiltered) {
        slice = [self mergeCharacterPartsIfNeeded:slice];
        if (slice.count > 48) {
            slice = [slice subarrayWithRange:NSMakeRange(0, 48)];
        }
    }

    BOOL requireRealBounds = (!isUserFiltered && !self.pinnedESPTarget && anyBoundedAlive);
    CGRect screenExpanded = CGRectMake(-24, -24, viewSize.width + 48, viewSize.height + 48);
    NSMutableArray<NSDictionary *> *projectedItems = [self projectSlice:slice
                                                           withCamera:cam
                                                             viewSize:viewSize
                                                       screenExpanded:screenExpanded
                                                    requireRealBounds:requireRealBounds
                                                       isUserFiltered:isUserFiltered];

    // 仅对屏幕可见的非本地相机实体刷新完整 17 节点骨骼，大幅减少无用 IL2CPP 调用并确保所有屏幕内角色骨骼同步
    if (self.espSkeletonEnabled && projectedItems.count > 0) {
        NSMutableArray<U3DSceneObjectEntry *> *visibleSkelTargets = [NSMutableArray arrayWithCapacity:MIN((NSUInteger)24, projectedItems.count)];
        for (NSDictionary *item in projectedItems) {
            U3DSceneObjectEntry *o = item[@"entry"];
            if ([self isObjectOnLocalCameraChain:o camera:cam]) continue;
            [visibleSkelTargets addObject:o];
            if (visibleSkelTargets.count >= 24) break;
        }
        if (visibleSkelTargets.count > 0) {
            [[U3DDumperEngine shared] sampleScenePositionsForEntries:visibleSkelTargets
                                                      sampleSkeleton:YES
                                                          maxEntries:visibleSkelTargets.count];
        }
    }

    CGPoint screenCenter = CGPointMake(viewSize.width * 0.5, viewSize.height * 0.5);
    CGFloat fovRadius = (self.autoLockFOVRadius >= 20.0) ? self.autoLockFOVRadius : 110.0;
    CGFloat exitRadius = fovRadius * 1.25;

    U3DSceneObjectEntry *lockedTarget = nil;
    if ((self.autoLockMode > 0 || self.espBulletTrackEnabled) && !self.pinnedESPTarget && projectedItems.count > 0) {
        U3DSceneObjectEntry *prevLock = self.autoLockedTarget;
        NSMutableArray<NSDictionary *> *fovCandidates = [NSMutableArray array];
        BOOL hasNonFriendlyInFOV = NO;
        BOOL hasNonPlayerTagInFOV = NO;

        for (NSDictionary *item in projectedItems) {
            U3DSceneObjectEntry *o = item[@"entry"];
            float itemDepth = [item[@"depth"] floatValue];
            if ([self isObjectOnLocalCameraChain:o camera:cam]) {
                continue;
            }
            NSString *lowName = [o.name lowercaseString] ?: @"";
            if ([lowName containsString:@"localplayer"] || [lowName containsString:@"myplayer"] || [lowName containsString:@"selfplayer"]) {
                continue;
            }
            U3DVector3 aimWorld = [self aimWorldPointForEntry:o outIsRealBone:NULL];
            CGPoint aimPt = CGPointZero;
            if (!U3DWorldToScreenProject(aimWorld, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &aimPt, NULL)) {
                CGRect r = [item[@"rect"] CGRectValue];
                aimPt = CGPointMake(CGRectGetMidX(r), CGRectGetMidY(r));
            }
            if (!CGRectContainsPoint(screenExpanded, aimPt)) continue;

            BOOL isPrevLock = NO;
            if (prevLock != nil) {
                if ((prevLock.nativeGameObjectPtr >= 0x10000 && o.nativeGameObjectPtr == prevLock.nativeGameObjectPtr) ||
                    (prevLock.managedGameObjectPtr >= 0x10000 && o.managedGameObjectPtr == prevLock.managedGameObjectPtr)) {
                    isPrevLock = YES;
                } else if (prevLock.hasPosition && o.hasPosition) {
                    float dx = o.position.x - prevLock.position.x;
                    float dy = o.position.y - prevLock.position.y;
                    float dz = o.position.z - prevLock.position.z;
                    if ((dx * dx + dy * dy + dz * dz) <= 0.90f) {
                        isPrevLock = YES;
                    }
                }
            }

            CGFloat screenDist = hypot(aimPt.x - screenCenter.x, aimPt.y - screenCenter.y);
            CGFloat limit = isPrevLock ? exitRadius : fovRadius;
            if (screenDist > limit) continue;

            BOOL isClosePlayerTag = ([o.tag isEqualToString:@"Player"] && itemDepth < 4.5f && o.entityFaction != 2);
            if (!isClosePlayerTag) {
                hasNonPlayerTagInFOV = YES;
            }
            if (o.entityFaction != 1) {
                hasNonFriendlyInFOV = YES;
            }
            [fovCandidates addObject:@{
                @"entry": o,
                @"dist": @(screenDist),
                @"isPrev": @(isPrevLock),
                @"isClosePlayer": @(isClosePlayerTag)
            }];
        }

        BOOL withinCommitment = (prevLock != nil && (now - self.autoLockedAcquireTime) < 0.32);
        CGFloat bestScore = CGFLOAT_MAX;
        for (NSDictionary *cand in fovCandidates) {
            U3DSceneObjectEntry *o = cand[@"entry"];
            if (hasNonPlayerTagInFOV && [cand[@"isClosePlayer"] boolValue]) {
                continue;
            }
            if (hasNonFriendlyInFOV && o.entityFaction == 1) {
                continue;
            }
            CGFloat score = [cand[@"dist"] doubleValue];
            if (o.entityFaction == 2) score *= 0.80;
            if (o.isNPC || o.hasHeadPos || o.hasChestPos || o.hasHealth) score *= 0.72;
            else score *= 1.35;
            if ([cand[@"isPrev"] boolValue]) {
                score *= (withinCommitment ? 0.45 : 0.70);
            }
            if (score < bestScore) {
                bestScore = score;
                lockedTarget = o;
            }
        }
        if (lockedTarget && (!prevLock ||
                             (lockedTarget.nativeGameObjectPtr != prevLock.nativeGameObjectPtr &&
                              lockedTarget.managedGameObjectPtr != prevLock.managedGameObjectPtr))) {
            self.autoLockedAcquireTime = now;
        }
    } else if ((self.autoLockMode == 1 || self.espBulletTrackEnabled) && self.pinnedESPTarget && self.pinnedESPTarget.hasPosition) {
        lockedTarget = self.pinnedESPTarget;
    }
    self.autoLockedTarget = lockedTarget;

    BOOL drawBox = (self.espBoxEnabled || self.pinnedESPTarget != nil);

    CGMutablePathRef fillPath = CGPathCreateMutable();
    CGMutablePathRef shadowPath = CGPathCreateMutable();
    CGMutablePathRef neutralCornerPath = CGPathCreateMutable();
    CGMutablePathRef enemyCornerPath = CGPathCreateMutable();
    CGMutablePathRef friendlyCornerPath = CGPathCreateMutable();
    CGMutablePathRef neutralAntennaPath = CGPathCreateMutable();
    CGMutablePathRef enemyAntennaPath = CGPathCreateMutable();
    CGMutablePathRef friendlyAntennaPath = CGPathCreateMutable();
    CGMutablePathRef skeletonShadowPath = CGPathCreateMutable();
    CGMutablePathRef neutralSkeletonPath = CGPathCreateMutable();
    CGMutablePathRef enemySkeletonPath = CGPathCreateMutable();
    CGMutablePathRef friendlySkeletonPath = CGPathCreateMutable();
    CGMutablePathRef lockSkeletonPath = CGPathCreateMutable();
    CGMutablePathRef markerPath = CGPathCreateMutable();
    CGMutablePathRef lockLinePath = CGPathCreateMutable();
    CGMutablePathRef lockCornerPath = CGPathCreateMutable();
    CGMutablePathRef lockReticlePath = CGPathCreateMutable();
    NSDictionary *textAttrs = self.espBadgeTextAttrs ?: @{ NSFontAttributeName: [UIFont monospacedSystemFontOfSize:9.5 weight:UIFontWeightSemibold] };
    NSUInteger maxLabels = self.espLabelPool.count;
    NSUInteger maxBoxes = 48;
    NSUInteger drawnCount = 0;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    for (NSDictionary *item in projectedItems) {
        if (drawnCount >= maxBoxes) break;

        U3DSceneObjectEntry *obj = item[@"entry"];
        CGRect boxRect = [item[@"rect"] CGRectValue];
        float depth = [item[@"depth"] floatValue];
        BOOL isLockedObj = (lockedTarget != nil && obj == lockedTarget);

        CGFloat minX = U3DSnapHalfPt(CGRectGetMinX(boxRect));
        CGFloat maxX = U3DSnapHalfPt(CGRectGetMaxX(boxRect));
        CGFloat minY = U3DSnapHalfPt(CGRectGetMinY(boxRect));
        CGFloat maxY = U3DSnapHalfPt(CGRectGetMaxY(boxRect));
        CGFloat bwRect = MAX(6.0, maxX - minX);
        CGFloat bhRect = MAX(8.0, maxY - minY);
        CGFloat cw = MIN(bwRect * 0.24, 12.0);
        CGFloat ch = MIN(bhRect * 0.22, 12.0);

        if (drawBox) {
            CGPathAddRect(fillPath, NULL, CGRectMake(minX, minY, bwRect, bhRect));
            U3DCGPathAddCornerBox(shadowPath, minX, minY, maxX, maxY, cw, ch);
            CGMutablePathRef targetCorner = neutralCornerPath;
            if (isLockedObj) targetCorner = lockCornerPath;
            else if (!self.pinnedESPTarget && obj.entityFaction == 2) targetCorner = enemyCornerPath;
            else if (!self.pinnedESPTarget && obj.entityFaction == 1) targetCorner = friendlyCornerPath;
            U3DCGPathAddCornerBox(targetCorner, minX, minY, maxX, maxY, cw, ch);
        }

        if (self.espAntennaMode > 0 && ![self isObjectOnLocalCameraChain:obj camera:cam]) {
            CGPoint anchorPt = CGPointMake(viewSize.width * 0.5, 0.0);
            CGPoint endPt = CGPointMake((minX + maxX) * 0.5, minY);
            if (self.espAntennaMode == 2) {
                anchorPt = CGPointMake(viewSize.width * 0.5, viewSize.height);
                endPt = CGPointMake((minX + maxX) * 0.5, maxY);
            } else if (self.espAntennaMode == 3) {
                anchorPt = CGPointMake(viewSize.width * 0.5, viewSize.height * 0.5);
                endPt = CGPointMake((minX + maxX) * 0.5, (minY + maxY) * 0.5);
            }
            if (self.espAntennaMode != 2 && obj.hasHeadPos) {
                CGPoint hp = CGPointZero;
                if (U3DWorldToScreenProject(obj.headPos, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &hp, NULL) &&
                    CGRectContainsPoint(screenExpanded, hp)) {
                    endPt = hp;
                }
            }
            if (CGRectContainsPoint(screenExpanded, endPt)) {
                CGMutablePathRef targetAnt = neutralAntennaPath;
                if (isLockedObj) targetAnt = lockLinePath;
                else if (!self.pinnedESPTarget && obj.entityFaction == 2) targetAnt = enemyAntennaPath;
                else if (!self.pinnedESPTarget && obj.entityFaction == 1) targetAnt = friendlyAntennaPath;
                CGPathMoveToPoint(targetAnt, NULL, anchorPt.x, anchorPt.y);
                CGPathAddLineToPoint(targetAnt, NULL, endPt.x, endPt.y);
            }
        }

        if (self.espSkeletonEnabled && ![self isObjectOnLocalCameraChain:obj camera:cam]) {
            CGMutablePathRef skelTarget = neutralSkeletonPath;
            if (isLockedObj) skelTarget = lockSkeletonPath;
            else if (!self.pinnedESPTarget && obj.entityFaction == 2) skelTarget = enemySkeletonPath;
            else if (!self.pinnedESPTarget && obj.entityFaction == 1) skelTarget = friendlySkeletonPath;

            auto addBoneSeg = [&](CGPoint p0, CGPoint p1) {
                CGPathMoveToPoint(skeletonShadowPath, NULL, p0.x, p0.y);
                CGPathAddLineToPoint(skeletonShadowPath, NULL, p1.x, p1.y);
                CGPathMoveToPoint(skelTarget, NULL, p0.x, p0.y);
                CGPathAddLineToPoint(skelTarget, NULL, p1.x, p1.y);
            };

            if (obj.hasSkeleton) {
                U3DSkeletonData sk = obj.skeleton;
                CGPoint bPts[U3D_SKELETON_BONE_COUNT];
                BOOL bOk[U3D_SKELETON_BONE_COUNT] = {0};
                for (int bi = 0; bi < U3D_SKELETON_BONE_COUNT; bi++) {
                    if (!sk.boneValid[bi]) continue;
                    CGPoint pt = CGPointZero;
                    if (U3DWorldToScreenProject(sk.bonePositions[bi], cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &pt, NULL) &&
                        CGRectContainsPoint(screenExpanded, pt)) {
                        bPts[bi] = pt;
                        bOk[bi] = YES;
                    }
                }
                auto connectChain = [&](const int *idx, int count) {
                    int prev = -1;
                    for (int k = 0; k < count; k++) {
                        int cur = idx[k];
                        if (cur >= 0 && bOk[cur]) {
                            if (prev >= 0) {
                                addBoneSeg(bPts[prev], bPts[cur]);
                            }
                            prev = cur;
                        }
                    }
                };

                const int torsoChain[] = { 0, 7, 8, 9, 10 };
                connectChain(torsoChain, 5);

                int shoulderAnchor = bOk[8] ? 8 : (bOk[9] ? 9 : (bOk[7] ? 7 : (bOk[0] ? 0 : -1)));
                const int leftArmChain[] = { shoulderAnchor, 11, 13, 15 };
                const int rightArmChain[] = { shoulderAnchor, 12, 14, 16 };
                connectChain(leftArmChain, 4);
                connectChain(rightArmChain, 4);

                int legAnchor = bOk[0] ? 0 : (bOk[7] ? 7 : (bOk[8] ? 8 : -1));
                const int leftLegChain[] = { legAnchor, 1, 3, 5 };
                const int rightLegChain[] = { legAnchor, 2, 4, 6 };
                connectChain(leftLegChain, 4);
                connectChain(rightLegChain, 4);
                if (!bOk[0] && bOk[1] && bOk[2]) {
                    addBoneSeg(bPts[1], bPts[2]);
                }
            } else if (obj.hasHeadPos && obj.hasChestPos) {
                CGPoint hp = CGPointZero, cp = CGPointZero;
                if (U3DWorldToScreenProject(obj.headPos, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &hp, NULL) &&
                    U3DWorldToScreenProject(obj.chestPos, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &cp, NULL) &&
                    CGRectContainsPoint(screenExpanded, hp) && CGRectContainsPoint(screenExpanded, cp)) {
                    addBoneSeg(hp, cp);
                }
            }
        }

        BOOL isRealBonePoint = NO;
        if (self.espPartMode > 0 || isLockedObj) {
            U3DVector3 aimWorld = [self aimWorldPointForEntry:obj outIsRealBone:&isRealBonePoint];
            CGPoint refPt = CGPointZero;
            BOOL hasRefPt = U3DWorldToScreenProject(aimWorld, cam.worldToCameraMatrix, cam.projectionMatrix, viewSize, &refPt, NULL);
            if (!hasRefPt) {
                if (self.espPartMode == 1) {
                    refPt = CGPointMake((minX + maxX) * 0.5, minY + bhRect * 0.14);
                } else if (self.espPartMode == 2) {
                    refPt = CGPointMake((minX + maxX) * 0.5, minY + bhRect * 0.36);
                } else {
                    refPt = CGPointMake((minX + maxX) * 0.5, (minY + maxY) * 0.5);
                }
                hasRefPt = YES;
            }

            if (hasRefPt && CGRectContainsPoint(screenExpanded, refPt)) {
                if (isLockedObj) {
                    if (self.autoLockMode == 2) {
                        CGPathMoveToPoint(lockLinePath, NULL, viewSize.width * 0.5, viewSize.height * 0.5);
                        CGPathAddLineToPoint(lockLinePath, NULL, refPt.x, refPt.y);
                    }

                    CGPathAddEllipseInRect(lockReticlePath, NULL, CGRectMake(refPt.x - 3.5, refPt.y - 3.5, 7.0, 7.0));
                    CGPathMoveToPoint(lockReticlePath, NULL, refPt.x - 5.5, refPt.y);
                    CGPathAddLineToPoint(lockReticlePath, NULL, refPt.x + 5.5, refPt.y);
                    CGPathMoveToPoint(lockReticlePath, NULL, refPt.x, refPt.y - 5.5);
                    CGPathAddLineToPoint(lockReticlePath, NULL, refPt.x, refPt.y + 5.5);
                    if (!self.espSkeletonEnabled) {
                        CGPathAddEllipseInRect(markerPath, NULL, CGRectMake(refPt.x - 1.4, refPt.y - 1.4, 2.8, 2.8));
                    }
                } else if (self.espPartMode > 0 && !self.espSkeletonEnabled) {
                    CGPathAddEllipseInRect(markerPath, NULL, CGRectMake(refPt.x - 1.4, refPt.y - 1.4, 2.8, 2.8));
                }
            }
        }

        if (!self.espHideLabels && drawnCount < maxLabels) {
            CATextLayer *lbl = self.espLabelPool[drawnCount];
            NSString *hpPart = obj.hasHealth ? [NSString stringWithFormat:@" %.0fHP", obj.healthValue] : @"";
            NSString *pointTag = @"";
            if (isLockedObj) {
                NSString *modePrefix = (self.autoLockMode == 1 && self.espBulletTrackEnabled)
                    ? @"准+追"
                    : ((self.autoLockMode == 1) ? @"准心" : (self.espBulletTrackEnabled ? @"追" : @"UI"));
                NSString *roleSuffix = (obj.entityFaction == 2) ? @"敌" : ((obj.entityFaction == 1) ? @"友" : @"NPC");
                NSString *partLabel = (self.espPartMode == 1) ? @"头" : ((self.espPartMode == 2) ? @"胸" : @"身");
                NSString *srcLabel = isRealBonePoint ? @"骨" : @"估";
                pointTag = [NSString stringWithFormat:@" [%@·%@ %@·%@]", modePrefix, roleSuffix, partLabel, srcLabel];
            } else if (self.espPartMode > 0) {
                pointTag = isRealBonePoint ? @" [骨]" : @"";
            }
            NSString *badgeText = isLockedObj
                ? [NSString stringWithFormat:@"%@ %@%@ %.0fm%@ ",
                   pointTag,
                   obj.name ?: @"Obj",
                   hpPart,
                   depth,
                   obj.hasBounds ? @"" : @"*"]
                : [NSString stringWithFormat:@" %@%@ %.0fm%@%@ ",
                   obj.name ?: @"Obj",
                   hpPart,
                   depth,
                   obj.hasBounds ? @"" : @"*",
                   pointTag];
            NSNumber *cachedW = [self.espBadgeWidthCache objectForKey:badgeText];
            CGFloat textWidth = 0.0;
            if (cachedW != nil) {
                textWidth = cachedW.doubleValue;
            } else {
                textWidth = ceil([badgeText sizeWithAttributes:textAttrs].width);
                [self.espBadgeWidthCache setObject:@(textWidth) forKey:badgeText];
            }
            CGFloat lblW = U3DSnapHalfPt(MIN(MAX(textWidth + 8.0, 44.0), 220.0));
            CGFloat lblX = U3DSnapHalfPt(MAX(4.0, MIN(viewSize.width - lblW - 4.0, (minX + maxX) * 0.5 - lblW * 0.5)));
            CGFloat lblY = U3DSnapHalfPt(MAX(4.0, MIN(viewSize.height - 18.0, minY - 16.0)));
            if (![self.espLabelLastTexts[drawnCount] isEqualToString:badgeText]) {
                self.espLabelLastTexts[drawnCount] = badgeText;
                lbl.string = badgeText;
            }
            CGColorRef fgColor = NULL;
            if (self.boxColorPreset != U3DESPColorAuto) {
                fgColor = U3DESPColorForPreset(self.boxColorPreset).CGColor;
            } else if (isLockedObj || self.pinnedESPTarget) {
                fgColor = [UIColor colorWithRed:1.0 green:0.85 blue:0.25 alpha:1.0].CGColor;
            } else if (obj.entityFaction == 2) {
                fgColor = [UIColor colorWithRed:1.0 green:0.42 blue:0.42 alpha:1.0].CGColor;
            } else if (obj.entityFaction == 1) {
                fgColor = [UIColor colorWithRed:0.35 green:0.95 blue:0.55 alpha:1.0].CGColor;
            } else {
                fgColor = [UIColor colorWithRed:0.30 green:0.98 blue:0.70 alpha:1.0].CGColor;
            }
            if (!lbl.foregroundColor || !CGColorEqualToColor(lbl.foregroundColor, fgColor)) {
                lbl.foregroundColor = fgColor;
            }
            CGRect nextFrame = CGRectMake(lblX, lblY, lblW, 14.0);
            if (!CGRectEqualToRect(lbl.frame, nextFrame)) {
                lbl.frame = nextFrame;
            }
            if (lbl.hidden) {
                lbl.hidden = NO;
            }
        }

        drawnCount++;
    }

    NSUInteger activeLabels = self.espHideLabels ? 0 : MIN(drawnCount, maxLabels);
    for (NSUInteger i = activeLabels; i < maxLabels; i++) {
        CATextLayer *unusedLbl = self.espLabelPool[i];
        if (!unusedLbl.hidden) {
            unusedLbl.hidden = YES;
        }
    }

    if (self.boxColorPreset != U3DESPColorAuto) {
        UIColor *bc = U3DESPColorForPreset(self.boxColorPreset);
        self.espFillLayer.fillColor = [bc colorWithAlphaComponent:0.045].CGColor;
        self.espCornerLayer.strokeColor = bc.CGColor;
        self.espEnemyCornerLayer.strokeColor = bc.CGColor;
        self.espFriendlyCornerLayer.strokeColor = bc.CGColor;
    } else {
        self.espFillLayer.fillColor = [UIColor colorWithRed:0.15 green:0.85 blue:0.65 alpha:0.035].CGColor;
        self.espCornerLayer.strokeColor = self.pinnedESPTarget
            ? [UIColor colorWithRed:1.0 green:0.84 blue:0.25 alpha:0.98].CGColor
            : [UIColor colorWithRed:0.20 green:0.96 blue:0.65 alpha:0.95].CGColor;
        self.espEnemyCornerLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.30 blue:0.31 alpha:0.98].CGColor;
        self.espFriendlyCornerLayer.strokeColor = [UIColor colorWithRed:0.20 green:0.85 blue:0.48 alpha:0.95].CGColor;
    }

    if (self.skeletonColorPreset != U3DESPColorAuto) {
        UIColor *sc = U3DESPColorForPreset(self.skeletonColorPreset);
        self.espSkeletonLayer.strokeColor = sc.CGColor;
        self.espEnemySkeletonLayer.strokeColor = sc.CGColor;
        self.espFriendlySkeletonLayer.strokeColor = sc.CGColor;
        self.espLockSkeletonLayer.strokeColor = sc.CGColor;
    } else {
        self.espSkeletonLayer.strokeColor = [UIColor colorWithRed:0.35 green:0.96 blue:0.92 alpha:0.95].CGColor;
        self.espEnemySkeletonLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.36 blue:0.34 alpha:0.98].CGColor;
        self.espFriendlySkeletonLayer.strokeColor = [UIColor colorWithRed:0.26 green:0.92 blue:0.54 alpha:0.95].CGColor;
        self.espLockSkeletonLayer.strokeColor = [UIColor colorWithRed:1.0 green:0.86 blue:0.24 alpha:0.98].CGColor;
    }

    self.espFillLayer.path = CGPathIsEmpty(fillPath) ? NULL : fillPath;
    self.espShadowLayer.path = CGPathIsEmpty(shadowPath) ? NULL : shadowPath;
    self.espCornerLayer.path = CGPathIsEmpty(neutralCornerPath) ? NULL : neutralCornerPath;
    self.espEnemyCornerLayer.path = CGPathIsEmpty(enemyCornerPath) ? NULL : enemyCornerPath;
    self.espFriendlyCornerLayer.path = CGPathIsEmpty(friendlyCornerPath) ? NULL : friendlyCornerPath;
    self.espAntennaLayer.path = CGPathIsEmpty(neutralAntennaPath) ? NULL : neutralAntennaPath;
    self.espEnemyAntennaLayer.path = CGPathIsEmpty(enemyAntennaPath) ? NULL : enemyAntennaPath;
    self.espFriendlyAntennaLayer.path = CGPathIsEmpty(friendlyAntennaPath) ? NULL : friendlyAntennaPath;
    self.espSkeletonShadowLayer.path = CGPathIsEmpty(skeletonShadowPath) ? NULL : skeletonShadowPath;
    self.espSkeletonLayer.path = CGPathIsEmpty(neutralSkeletonPath) ? NULL : neutralSkeletonPath;
    self.espEnemySkeletonLayer.path = CGPathIsEmpty(enemySkeletonPath) ? NULL : enemySkeletonPath;
    self.espFriendlySkeletonLayer.path = CGPathIsEmpty(friendlySkeletonPath) ? NULL : friendlySkeletonPath;
    self.espLockSkeletonLayer.path = CGPathIsEmpty(lockSkeletonPath) ? NULL : lockSkeletonPath;
    self.espMarkerLayer.path = CGPathIsEmpty(markerPath) ? NULL : markerPath;
    if (self.autoLockMode > 0 || self.espBulletTrackEnabled) {
        CGMutablePathRef fovPath = CGPathCreateMutable();
        CGPathAddEllipseInRect(fovPath, NULL, CGRectMake(screenCenter.x - fovRadius, screenCenter.y - fovRadius, fovRadius * 2.0, fovRadius * 2.0));
        self.espFovCircleLayer.path = fovPath;
        CGPathRelease(fovPath);
    } else {
        self.espFovCircleLayer.path = NULL;
    }
    self.espLockLineLayer.path = CGPathIsEmpty(lockLinePath) ? NULL : lockLinePath;
    self.espLockCornerLayer.path = CGPathIsEmpty(lockCornerPath) ? NULL : lockCornerPath;
    self.espLockReticleLayer.path = CGPathIsEmpty(lockReticlePath) ? NULL : lockReticlePath;

    CGPathRelease(fillPath);
    CGPathRelease(shadowPath);
    CGPathRelease(neutralCornerPath);
    CGPathRelease(enemyCornerPath);
    CGPathRelease(friendlyCornerPath);
    CGPathRelease(neutralAntennaPath);
    CGPathRelease(enemyAntennaPath);
    CGPathRelease(friendlyAntennaPath);
    CGPathRelease(skeletonShadowPath);
    CGPathRelease(neutralSkeletonPath);
    CGPathRelease(enemySkeletonPath);
    CGPathRelease(friendlySkeletonPath);
    CGPathRelease(lockSkeletonPath);
    CGPathRelease(markerPath);
    CGPathRelease(lockLinePath);
    CGPathRelease(lockCornerPath);
    CGPathRelease(lockReticlePath);

    [CATransaction commit];

    NSUInteger enemyCount = 0, friendlyCount = 0, neutralCount = 0;
    for (NSDictionary *item in projectedItems) {
        U3DSceneObjectEntry *o = item[@"entry"];
        if (o.isDead || (o.hasHealth && o.healthValue <= 0.0f)) continue;
        if ([self isObjectOnLocalCameraChain:o camera:cam]) continue;
        if (o.entityFaction == 2) enemyCount++;
        else if (o.entityFaction == 1) friendlyCount++;
        else neutralCount++;
    }
    NSUInteger totalShown = enemyCount + friendlyCount + neutralCount;
    if (totalShown > 0) {
        NSString *cntText = (enemyCount > 0 || friendlyCount > 0)
            ? (neutralCount > 0
               ? [NSString stringWithFormat:@"敌:%lu  友:%lu  中:%lu", (unsigned long)enemyCount, (unsigned long)friendlyCount, (unsigned long)neutralCount]
               : [NSString stringWithFormat:@"敌:%lu  友:%lu", (unsigned long)enemyCount, (unsigned long)friendlyCount])
            : [NSString stringWithFormat:@"目标人数: %lu", (unsigned long)totalShown];
        NSString *badgePadded = [NSString stringWithFormat:@"  %@  ", cntText];
        if (![self.espLastCountBadgeText isEqualToString:badgePadded]) {
            self.espLastCountBadgeText = badgePadded;
            self.espCountBadgeLabel.text = badgePadded;
            CGSize badgeSz = [self.espCountBadgeLabel sizeThatFits:CGSizeMake(280, 24)];
            CGFloat bw = MAX(96.0, MIN(260.0, ceil(badgeSz.width) + 12.0));
            UIEdgeInsets safeIns = self.view.safeAreaInsets;
            self.espCountBadgeLabel.frame = CGRectMake(U3DSnapHalfPt((viewSize.width - bw) * 0.5), U3DSnapHalfPt(MAX(safeIns.top + 8, 12)), bw, 24);
        }
        if (self.espCountBadgeLabel.hidden) {
            self.espCountBadgeLabel.hidden = NO;
        }
    } else if (!self.espCountBadgeLabel.hidden) {
        self.espCountBadgeLabel.hidden = YES;
    }

    // 必须在提交当前渲染帧投影后再执行准星/弹道更新，确保屏幕绘制框与真实渲染帧严格对齐不偏框
    if (self.autoLockMode == 1 && !cam.orthographic) {
        if (lockedTarget) {
            U3DVector3 aimWorld = [self aimWorldPointForEntry:lockedTarget outIsRealBone:NULL];
            float smooth = 1.0f - expf(-9.0f * dt);
            [[U3DDumperEngine shared] aimCamera:cam atWorldPoint:aimWorld smoothFactor:smooth];
        } else {
            [[U3DDumperEngine shared] pauseCameraAim];
        }
    }
    if (self.espBulletTrackEnabled && !cam.orthographic) {
        if (lockedTarget) {
            U3DVector3 aimWorld = [self aimWorldPointForEntry:lockedTarget outIsRealBone:NULL];
            NSString *bNote = nil;
            [[U3DDumperEngine shared] updateBulletTrackWithCamera:cam targetPoint:aimWorld enabled:YES modeNote:&bNote];
            if (bNote.length > 0 && ![bNote isEqualToString:self.lastBulletModeNote]) {
                self.lastBulletModeNote = bNote;
                self.sceneCountLabel.text = [NSString stringWithFormat:@"已开启追踪 | %@", bNote];
            }
        } else {
            [[U3DDumperEngine shared] updateBulletTrackWithCamera:cam targetPoint:(U3DVector3){0, 0, 0} enabled:NO modeNote:nil];
        }
    }
}

- (void)onLockFovSliderChanged:(UISlider *)sender {
    CGFloat radius = round(sender.value);
    self.autoLockFOVRadius = radius;
    self.lockFovLabel.text = [NSString stringWithFormat:@"范围: %.0fpt", radius];
    if (self.isW2SActive && self.autoLockMode > 0) {
        [self renderW2SOverlayTick];
    }
}

- (void)onTapToggleAutoLockNPC {
    self.autoLockMode = (self.autoLockMode + 1) % 3;
    if (self.autoLockMode == 0) {
        if (self.espActiveCamera) {
            [[U3DDumperEngine shared] restoreCameraAimState:self.espActiveCamera];
        }
        self.autoLockedTarget = nil;
        [self.espAutoLockToggleBtn setTitle:@"自瞄:关" forState:UIControlStateNormal];
        [self.espAutoLockToggleBtn setTitleColor:[UIColor systemYellowColor] forState:UIControlStateNormal];
        if (![self hasAnyESPOverlayEnabled]) {
            [self stopW2SOverlay];
        } else if (self.isW2SActive) {
            [self renderW2SOverlayTick];
        }
        [self showToast:@"已关闭 NPC 自动瞄准"];
        return;
    }

    if (self.espPartMode == 0) {
        self.espPartMode = 1;
        [self.espPartToggleBtn setTitle:@"点:头" forState:UIControlStateNormal];
        [self.espPartToggleBtn setTitleColor:[UIColor systemPinkColor] forState:UIControlStateNormal];
    }
    if (self.autoLockMode == 1) {
        if (!self.espActiveCamera || !self.espActiveCamera.found) {
            self.espActiveCamera = nil;
            self.lastCameraDiscoveryTime = 0;
        }
        [self.espAutoLockToggleBtn setTitle:@"自瞄:准心" forState:UIControlStateNormal];
        [self.espAutoLockToggleBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
    } else {
        if (self.espActiveCamera) {
            [[U3DDumperEngine shared] restoreCameraAimState:self.espActiveCamera];
        }
        self.pinnedESPTarget = nil;
        [self.espAutoLockToggleBtn setTitle:@"自瞄:高亮" forState:UIControlStateNormal];
        [self.espAutoLockToggleBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
    }

    if (!self.isW2SActive) {
        [self startW2SLoopIfNeeded];
    } else {
        [self renderW2SOverlayTick];
    }
    if (self.autoLockMode == 1) {
        [self showToast:@"已开启「自瞄:准心」：视角准心自动对齐 NPC 部位"];
    } else {
        [self showToast:@"已开启「自瞄:高亮」：仅在界面上高亮追踪 NPC 部位"];
    }
}

- (void)syncESPColorButtonsUI {
    UIColor *bc = U3DESPColorForPreset(self.boxColorPreset);
    [self.espBoxColorBtn setTitle:[NSString stringWithFormat:@"框色:%@", U3DESPColorNameForPreset(self.boxColorPreset)]
                         forState:UIControlStateNormal];
    [self.espBoxColorBtn setTitleColor:bc forState:UIControlStateNormal];
    self.espBoxColorBtn.backgroundColor = [bc colorWithAlphaComponent:0.16];

    UIColor *sc = (self.skeletonColorPreset == U3DESPColorAuto)
        ? [UIColor colorWithRed:0.35 green:0.96 blue:0.92 alpha:1.0]
        : U3DESPColorForPreset(self.skeletonColorPreset);
    [self.espSkelColorBtn setTitle:[NSString stringWithFormat:@"骨色:%@", U3DESPColorNameForPreset(self.skeletonColorPreset)]
                          forState:UIControlStateNormal];
    [self.espSkelColorBtn setTitleColor:sc forState:UIControlStateNormal];
    self.espSkelColorBtn.backgroundColor = [sc colorWithAlphaComponent:0.16];
}

- (void)setBoxColorPresetAndRefresh:(U3DESPColorPreset)preset {
    self.boxColorPreset = preset;
    [self syncESPColorButtonsUI];
    if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
    [self showToast:[NSString stringWithFormat:@"方框颜色已设为: %@", U3DESPColorNameForPreset(preset)]];
}

- (void)setSkeletonColorPresetAndRefresh:(U3DESPColorPreset)preset {
    self.skeletonColorPreset = preset;
    [self syncESPColorButtonsUI];
    if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
    [self showToast:[NSString stringWithFormat:@"骨骼颜色已设为: %@", U3DESPColorNameForPreset(preset)]];
}

- (void)onTapCycleBoxColor {
    U3DESPColorPreset next = (U3DESPColorPreset)((self.boxColorPreset + 1) % 5);
    [self setBoxColorPresetAndRefresh:next];
}

- (void)onTapCycleSkeletonColor {
    U3DESPColorPreset next = (U3DESPColorPreset)((self.skeletonColorPreset + 1) % 5);
    [self setSkeletonColorPresetAndRefresh:next];
}

- (void)onTapOpenColorManager {
    NSString *msg = [NSString stringWithFormat:@"当前 方框:%@  |  骨骼:%@",
                     U3DESPColorNameForPreset(self.boxColorPreset),
                     U3DESPColorNameForPreset(self.skeletonColorPreset)];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"方框与骨骼颜色管理"
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSArray<NSNumber *> *presets = @[@(U3DESPColorPink), @(U3DESPColorGreen), @(U3DESPColorWhite), @(U3DESPColorYellow), @(U3DESPColorAuto)];
    for (NSNumber *num in presets) {
        U3DESPColorPreset p = (U3DESPColorPreset)num.integerValue;
        NSString *name = U3DESPColorNameForPreset(p);
        NSString *title = (p == U3DESPColorAuto)
            ? @"恢复全部默认 (阵营分色)"
            : [NSString stringWithFormat:@"方框 + 骨骼 全部设为 %@", name];
        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self.hostWindow endTemporaryKeySession];
            self.boxColorPreset = p;
            self.skeletonColorPreset = p;
            [self syncESPColorButtonsUI];
            if (self.isW2SActive) {
                [self renderW2SOverlayTick];
            }
            [self showToast:[NSString stringWithFormat:@"方框与骨骼已全部设为: %@", name]];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"单独设置方框颜色..." style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        UIAlertController *sub = [UIAlertController alertControllerWithTitle:@"选择方框颜色" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *num in presets) {
            U3DESPColorPreset p = (U3DESPColorPreset)num.integerValue;
            [sub addAction:[UIAlertAction actionWithTitle:U3DESPColorNameForPreset(p) style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [self.hostWindow endTemporaryKeySession];
                [self setBoxColorPresetAndRefresh:p];
            }]];
        }
        [sub addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            [self.hostWindow endTemporaryKeySession];
        }]];
        if (sub.popoverPresentationController) {
            sub.popoverPresentationController.sourceView = self.espBoxColorBtn;
            sub.popoverPresentationController.sourceRect = self.espBoxColorBtn.bounds;
            sub.popoverPresentationController.delegate = self;
        }
        [self presentViewController:sub animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"单独设置骨骼颜色..." style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        UIAlertController *sub = [UIAlertController alertControllerWithTitle:@"选择骨骼颜色" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
        for (NSNumber *num in presets) {
            U3DESPColorPreset p = (U3DESPColorPreset)num.integerValue;
            [sub addAction:[UIAlertAction actionWithTitle:U3DESPColorNameForPreset(p) style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
                [self.hostWindow endTemporaryKeySession];
                [self setSkeletonColorPresetAndRefresh:p];
            }]];
        }
        [sub addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
            [self.hostWindow endTemporaryKeySession];
        }]];
        if (sub.popoverPresentationController) {
            sub.popoverPresentationController.sourceView = self.espSkelColorBtn;
            sub.popoverPresentationController.sourceRect = self.espSkelColorBtn.bounds;
            sub.popoverPresentationController.delegate = self;
        }
        [self presentViewController:sub animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:(self.espHideLabels ? @"显示 NPC 名称与距离标签" : @"关闭 NPC 名称与距离标签")
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
        [self onTapToggleHideNamesESP];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.espColorPaletteBtn;
        sheet.popoverPresentationController.sourceRect = self.espColorPaletteBtn.bounds;
        sheet.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onTapToggleBulletTrackESP {
    self.espBulletTrackEnabled = !self.espBulletTrackEnabled;
    if (self.espBulletTrackEnabled) {
        if (self.espPartMode == 0) {
            self.espPartMode = 1;
            [self.espPartToggleBtn setTitle:@"点:头" forState:UIControlStateNormal];
            [self.espPartToggleBtn setTitleColor:[UIColor systemPinkColor] forState:UIControlStateNormal];
        }
        if (!self.espActiveCamera || !self.espActiveCamera.found) {
            self.espActiveCamera = nil;
            self.lastCameraDiscoveryTime = 0;
        }
        [self.espBulletTrackBtn setTitle:@"追踪:开" forState:UIControlStateNormal];
        [self.espBulletTrackBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
        if (!self.isW2SActive) {
            [self startW2SLoopIfNeeded];
        } else {
            [self renderW2SOverlayTick];
        }
        NSString *note = nil;
        U3DCameraSnapshot *cam = self.espActiveCamera ?: [self activeCameraSnapshot];
        if (cam && cam.found && self.autoLockedTarget) {
            U3DVector3 aimWorld = [self aimWorldPointForEntry:self.autoLockedTarget outIsRealBone:NULL];
            [[U3DDumperEngine shared] updateBulletTrackWithCamera:cam targetPoint:aimWorld enabled:YES modeNote:&note];
        }
        if (note.length > 0) {
            self.lastBulletModeNote = note;
            self.sceneCountLabel.text = [NSString stringWithFormat:@"已开启追踪 | %@", note];
        } else {
            self.sceneCountLabel.text = @"已开启追踪 (当前范围内待命中，出现目标自动挂载射线/弹道 Hook)";
        }
        [self showToast:(note.length > 0
                         ? [NSString stringWithFormat:@"已开启子弹追踪 (%@)", note]
                         : @"已开启子弹追踪 (仅对范围内锁定目标修正射线/弹道)")];
    } else {
        [[U3DDumperEngine shared] disableBulletTrack];
        [self.espBulletTrackBtn setTitle:@"追踪:关" forState:UIControlStateNormal];
        [self.espBulletTrackBtn setTitleColor:[UIColor systemRedColor] forState:UIControlStateNormal];
        if (![self hasAnyESPOverlayEnabled]) {
            [self stopW2SOverlay];
        } else if (self.isW2SActive) {
            [self renderW2SOverlayTick];
        }
        [self showToast:@"已关闭子弹追踪"];
    }
}

- (void)onTapToggleHideNamesESP {
    self.espHideLabels = !self.espHideLabels;
    if (self.espHideLabels) {
        [self.espHideNamesBtn setTitle:@"名:关" forState:UIControlStateNormal];
        [self.espHideNamesBtn setTitleColor:[UIColor systemGrayColor] forState:UIControlStateNormal];
        [self showToast:@"已隐藏 NPC 名称与距离标签"];
    } else {
        [self.espHideNamesBtn setTitle:@"名:开" forState:UIControlStateNormal];
        [self.espHideNamesBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
        [self showToast:@"已显示 NPC 名称与距离标签"];
    }
    if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
}

- (void)onTapToggleAntennaESP {
    self.espAntennaMode = (self.espAntennaMode + 1) % 4;
    NSString *title = @"射线:关";
    NSString *desc = @"射线绘制: 已关闭";
    UIColor *col = U3DCyanAccent();
    if (self.espAntennaMode == 1) {
        title = @"射线:顶";
        desc = @"射线绘制: 屏幕顶部 -> 目标头部";
        col = [UIColor systemGreenColor];
    } else if (self.espAntennaMode == 2) {
        title = @"射线:底";
        desc = @"射线绘制: 屏幕底部 -> 目标脚底";
        col = [UIColor systemTealColor];
    } else if (self.espAntennaMode == 3) {
        title = @"射线:心";
        desc = @"射线绘制: 屏幕中心 -> 目标";
        col = [UIColor systemYellowColor];
    }
    [self.espAntennaToggleBtn setTitle:title forState:UIControlStateNormal];
    [self.espAntennaToggleBtn setTitleColor:col forState:UIControlStateNormal];

    if (self.espAntennaMode > 0 && !self.isW2SActive) {
        [self startW2SLoopIfNeeded];
    } else if (self.espAntennaMode == 0 && ![self hasAnyESPOverlayEnabled]) {
        [self stopW2SOverlay];
    } else if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
    [self showToast:desc];
}

- (void)onTapToggleSkeletonESP {
    self.espSkeletonEnabled = !self.espSkeletonEnabled;
    self.cachedVisibleRenderers = nil;
    self.hasProbedRenderersThisSession = NO;
    self.lastRendererProbeTime = 0;

    [self.espSkeletonToggleBtn setTitle:(self.espSkeletonEnabled ? @"骨骼:开" : @"骨骼:关") forState:UIControlStateNormal];
    [self.espSkeletonToggleBtn setTitleColor:(self.espSkeletonEnabled ? [UIColor systemGreenColor] : [UIColor systemTealColor])
                                     forState:UIControlStateNormal];

    if (self.espSkeletonEnabled && !self.isW2SActive) {
        [self startW2SLoopIfNeeded];
    } else if (!self.espSkeletonEnabled && ![self hasAnyESPOverlayEnabled]) {
        [self stopW2SOverlay];
    } else if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
    [self showToast:(self.espSkeletonEnabled ? @"骨骼绘制: 已开启 (Humanoid + 通用骨骼名称自动识别)" : @"骨骼绘制: 已关闭")];
}

- (void)onTapToggleESPPartMode {
    self.espPartMode = (self.espPartMode + 1) % 4;
    NSString *partName = @"身体中心";
    NSString *title = @"点:关";
    NSString *desc = @"锁定/追踪部位: 默认中心 (标点已隐藏)";
    UIColor *col = [UIColor systemGrayColor];
    if (self.espPartMode == 1) {
        partName = @"头部";
        title = @"点:头";
        desc = @"锁定/追踪部位: 头部骨骼 (同步锁+追)";
        col = [UIColor systemPinkColor];
    } else if (self.espPartMode == 2) {
        partName = @"胸部";
        title = @"点:胸";
        desc = @"锁定/追踪部位: 胸部骨骼 (同步锁+追)";
        col = [UIColor systemOrangeColor];
    } else if (self.espPartMode == 3) {
        partName = @"身体中心";
        title = @"点:身";
        desc = @"锁定/追踪部位: 身体中心 (同步锁+追)";
        col = [UIColor systemTealColor];
    }
    [self.espPartToggleBtn setTitle:title forState:UIControlStateNormal];
    [self.espPartToggleBtn setTitleColor:col forState:UIControlStateNormal];
    if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
    if (self.espBulletTrackEnabled && self.autoLockedTarget) {
        U3DCameraSnapshot *cam = self.espActiveCamera ?: [self activeCameraSnapshot];
        if (cam && cam.found && !cam.orthographic) {
            U3DVector3 aimWorld = [self aimWorldPointForEntry:self.autoLockedTarget outIsRealBone:NULL];
            [[U3DDumperEngine shared] updateBulletTrackWithCamera:cam targetPoint:aimWorld enabled:YES modeNote:nil];
        }
    }
    (void)partName;
    [self showToast:desc];
}

- (void)startW2SLoopIfNeeded {
    self.isW2SActive = YES;
    self.espPreviewView.hidden = NO;
    [self updateFloatingPillAppearance];
    [self renderW2SOverlayTick];
    if (!self.espDisplayLink) {
        CADisplayLink *link = [CADisplayLink displayLinkWithTarget:self selector:@selector(renderW2SOverlayTick)];
        NSInteger maxFPS = [UIScreen mainScreen].maximumFramesPerSecond;
        if (@available(iOS 15.0, *)) {
            float targetMax = (maxFPS >= 90) ? 120.0f : 60.0f;
            link.preferredFrameRateRange = CAFrameRateRangeMake(60.0f, targetMax, targetMax);
        } else {
            link.preferredFramesPerSecond = (maxFPS >= 90) ? 120 : 60;
        }
        [link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
        self.espDisplayLink = link;
    }
}

- (void)onTapToggleESPFilterMode {
    self.espCharactersOnly = !self.espCharactersOnly;
    self.cachedVisibleRenderers = nil;
    self.hasProbedRenderersThisSession = NO;
    self.lastRendererProbeTime = 0;
    [self.espModeToggleBtn setTitle:(self.espCharactersOnly ? @"角色" : @"全网") forState:UIControlStateNormal];
    [self.espModeToggleBtn setTitleColor:(self.espCharactersOnly ? [UIColor systemTealColor] : [UIColor systemYellowColor])
                                 forState:UIControlStateNormal];
    if (self.isW2SActive) {
        [self renderW2SOverlayTick];
    }
    [self showToast:(self.espCharactersOnly ? @"画框模式: 仅角色骨骼 (Skinned)" : @"画框模式: 全场景网格 (Mesh)")];
}

- (void)onTapToggleW2SOverlay {
    self.espBoxEnabled = !self.espBoxEnabled;
    if (self.espBoxEnabled) {
        self.pinnedESPTarget = nil;
        [self.w2sToggleBtn setTitle:@"方框:开" forState:UIControlStateNormal];
        [self.w2sToggleBtn setTitleColor:[UIColor systemGreenColor] forState:UIControlStateNormal];
        [self startW2SLoopIfNeeded];
        [self showToast:@"已开启屏幕方框（可与骨骼/射线独立开关）"];
    } else {
        self.pinnedESPTarget = nil;
        [self.w2sToggleBtn setTitle:@"方框:关" forState:UIControlStateNormal];
        [self.w2sToggleBtn setTitleColor:[UIColor systemOrangeColor] forState:UIControlStateNormal];
        if (![self hasAnyESPOverlayEnabled]) {
            [self stopW2SOverlay];
        } else if (self.isW2SActive) {
            [self renderW2SOverlayTick];
        }
        [self showToast:@"已关闭屏幕方框"];
    }
}

- (void)onTapProbeBuiltinICalls {
    [self stopDetailWatch];
    NSArray<U3DICallEntry *> *entries = [[U3DDumperEngine shared] probeBuiltinICalls];
    self.currentDetailClass = nil;
    self.currentDetailSceneObj = nil;
    self.showingStaticValues = NO;
    self.detailWatchBtn.hidden = YES;
    self.detailInteractBtn.hidden = YES;
    self.detailSecondaryBtn.hidden = YES;
    self.detailExportBtn.hidden = YES;
    self.detailHeaderLabel.text = @"IL2CPP Internal Call (ICALL) Native 实测结果";
    self.detailCodeTextView.text = [[U3DDumperEngine shared] formatICallProbeReport:entries];
    self.classDetailContainer.hidden = NO;
}

- (void)onTapQueryCustomICall {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"查询指定 ICALL 地址"
                                                                   message:@"输入完整签名，例如 UnityEngine.Camera::get_worldToCameraMatrix_Injected"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"UnityEngine.Camera::get_main";
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
        tf.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"解析" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        [self.hostWindow endTemporaryKeySession];
        if (name.length == 0) return;
        [self stopDetailWatch];
        U3DICallEntry *entry = [[U3DDumperEngine shared] resolveICallByName:name];
        self.currentDetailClass = nil;
        self.currentDetailSceneObj = nil;
        self.detailWatchBtn.hidden = YES;
        self.detailInteractBtn.hidden = YES;
        self.detailSecondaryBtn.hidden = YES;
        self.detailExportBtn.hidden = YES;
        self.detailHeaderLabel.text = [NSString stringWithFormat:@"ICALL 查询: %@", name];
        self.detailCodeTextView.text = [[U3DDumperEngine shared] formatICallProbeReport:@[entry]];
        self.classDetailContainer.hidden = NO;
    }]];
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onTapCopyCameraReport {
    NSString *txt = [[self activeCameraSnapshot] formattedReport];
    if (txt.length > 0) {
        [UIPasteboard generalPasteboard].string = txt;
        [self showToast:@"已复制相机矩阵报告"];
    }
}

- (void)onTapCopyViewMatrix {
    if (self.viewMatTextView.text.length > 0) {
        [UIPasteboard generalPasteboard].string = self.viewMatTextView.text;
        [self showToast:@"已复制 worldToCameraMatrix"];
    }
}

- (void)onTapCopyProjMatrix {
    if (self.projMatTextView.text.length > 0) {
        [UIPasteboard generalPasteboard].string = self.projMatTextView.text;
        [self showToast:@"已复制 projectionMatrix"];
    }
}

- (void)onTapCopyClassDetail {
    if (self.detailCodeTextView.text.length > 0) {
        [UIPasteboard generalPasteboard].string = self.detailCodeTextView.text;
        [self showToast:@"已复制类定义到剪贴板"];
    }
}

- (void)onTapExportCurrentClassAssembly {
    if (self.currentDetailSceneObj) {
        if (self.isW2SActive && self.pinnedESPTarget == self.currentDetailSceneObj) {
            self.pinnedESPTarget = nil;
            [self.detailExportBtn setTitle:@"画框" forState:UIControlStateNormal];
            if (![self hasAnyESPOverlayEnabled]) {
                [self stopW2SOverlay];
            } else {
                [self renderW2SOverlayTick];
            }
            [self showToast:@"已停止单目标画框"];
        } else {
            self.pinnedESPTarget = self.currentDetailSceneObj;
            [self.detailExportBtn setTitle:@"停框" forState:UIControlStateNormal];
            [self startW2SLoopIfNeeded];
            [self closePanel];
            [self showToast:[NSString stringWithFormat:@"已绘制 %@ 方框", self.currentDetailSceneObj.name ?: @"目标"]];
        }
        return;
    }
    if (!self.currentDetailClass || !self.snapshot) return;
    U3DAssemblySummary *targetAsm = nil;
    for (U3DAssemblySummary *a in self.snapshot.assemblies) {
        if ([a.name isEqualToString:self.currentDetailClass.assemblyName]) {
            targetAsm = a;
            break;
        }
    }
    if (targetAsm) {
        [self shareAssemblyCS:targetAsm];
    }
}

- (void)onTapExportCameraJSONOnly {
    if (!self.snapshot) {
        [self.hostWindow endTemporaryKeySession];
        return;
    }
    self.snapshot.cameraSnapshot = [self activeCameraSnapshot] ?: self.snapshot.cameraSnapshot;
    [[U3DDumperEngine shared] cleanupTempExports];
    NSURL *url = [[U3DDumperEngine shared] writeTempCameraJSONForSnapshot:self.snapshot];
    if (url) {
        [self presentShareItems:@[url]];
    } else {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"无相机 JSON 可导出"];
    }
}

- (void)refreshCurrentDetailView {
    if (self.currentDetailSceneObj) {
        self.detailCodeTextView.text = [[U3DDumperEngine shared] inspectComponentsForSceneObject:self.currentDetailSceneObj];
    } else if (self.currentDetailClass) {
        if (self.showingStaticValues) {
            self.detailCodeTextView.text = [[U3DDumperEngine shared] formatLiveStaticFieldsForClass:self.currentDetailClass];
        } else {
            self.detailCodeTextView.text = [[U3DDumperEngine shared] formatDetailForClass:self.currentDetailClass];
        }
    }
}

- (NSArray<U3DFieldSnapshotItem *> *)captureCurrentDetailFieldSnapshot {
    if (self.currentDetailSceneObj) {
        return [[U3DDumperEngine shared] captureFieldSnapshotForSceneObject:self.currentDetailSceneObj];
    }
    if (self.currentDetailClass) {
        return [[U3DDumperEngine shared] captureStaticFieldSnapshotForClass:self.currentDetailClass];
    }
    return @[];
}

- (void)runFreezeTick {
    if (self.frozenFields.count == 0) {
        [self.freezeTimer invalidate];
        self.freezeTimer = nil;
        return;
    }
    NSMutableIndexSet *deadIdx = [NSMutableIndexSet indexSet];
    for (NSUInteger i = 0; i < self.frozenFields.count; i++) {
        NSDictionary *entry = self.frozenFields[i];
        U3DFieldSnapshotItem *item = entry[@"item"];
        NSString *val = entry[@"value"];
        if (![[U3DDumperEngine shared] writeFieldItem:item valueText:val error:nil]) {
            [deadIdx addIndex:i];
        }
    }
    if (deadIdx.count > 0) {
        [self.frozenFields removeObjectsAtIndexes:deadIdx];
    }
    if (self.frozenFields.count == 0) {
        [self.freezeTimer invalidate];
        self.freezeTimer = nil;
    }
}

- (void)presentEditableFieldPickerWithFreeze:(BOOL)shouldFreeze {
    NSArray<U3DFieldSnapshotItem *> *all = [self captureCurrentDetailFieldSnapshot];
    NSMutableArray<U3DFieldSnapshotItem *> *editable = [NSMutableArray array];
    for (U3DFieldSnapshotItem *f in all) {
        if (f.isEditable) [editable addObject:f];
    }
    if (editable.count == 0) {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"当前对象/类无可写原始类型字段"];
        return;
    }

    UIAlertController *picker = [UIAlertController alertControllerWithTitle:(shouldFreeze ? @"选择要锁定的字段 (Freeze)" : @"选择要修改的字段 (Write)")
                                                                   message:[NSString stringWithFormat:@"共 %lu 个可写字段 (展示前 25 个)", (unsigned long)editable.count]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger limit = MIN((NSUInteger)25, editable.count);
    for (NSUInteger i = 0; i < limit; i++) {
        U3DFieldSnapshotItem *item = editable[i];
        NSString *shortComp = [item.componentName componentsSeparatedByString:@"."].lastObject ?: item.componentName;
        NSString *title = [NSString stringWithFormat:@"%@.%@ (%@) = %@", shortComp, item.fieldName, item.typeName, item.formattedValue];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self promptValueForFieldItem:item freeze:shouldFreeze];
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (picker.popoverPresentationController) {
        picker.popoverPresentationController.sourceView = self.detailInteractBtn;
        picker.popoverPresentationController.sourceRect = self.detailInteractBtn.bounds;
        picker.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)promptValueForFieldItem:(U3DFieldSnapshotItem *)item freeze:(BOOL)shouldFreeze {
    NSString *msg = [NSString stringWithFormat:@"%@\n类型: %@ | +0x%lx | 当前: %@",
                     item.componentName, item.typeName, (unsigned long)item.offset, item.formattedValue];
    UIAlertController *input = [UIAlertController alertControllerWithTitle:(shouldFreeze ? @"输入锁定目标值" : @"输入新字段值")
                                                                  message:msg
                                                           preferredStyle:UIAlertControllerStyleAlert];
    [input addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = item.formattedValue;
        tf.clearButtonMode = UITextFieldViewModeWhileEditing;
        tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    }];
    [input addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    [input addAction:[UIAlertAction actionWithTitle:(shouldFreeze ? @"写入并锁定" : @"确认写入") style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        NSString *val = input.textFields.firstObject.text ?: @"";
        [self.hostWindow endTemporaryKeySession];
        NSString *err = nil;
        if ([[U3DDumperEngine shared] writeFieldItem:item valueText:val error:&err]) {
            if (shouldFreeze) {
                NSInteger existingIdx = NSNotFound;
                for (NSUInteger idx = 0; idx < self.frozenFields.count; idx++) {
                    U3DFieldSnapshotItem *existing = self.frozenFields[idx][@"item"];
                    if (existing.isStatic == item.isStatic &&
                        existing.componentPtr == item.componentPtr &&
                        existing.offset == item.offset &&
                        existing.rawFieldPtr == item.rawFieldPtr) {
                        existingIdx = (NSInteger)idx;
                        break;
                    }
                }
                NSDictionary *entry = @{ @"item": item, @"value": val };
                if (existingIdx != NSNotFound) {
                    self.frozenFields[(NSUInteger)existingIdx] = entry;
                } else {
                    [self.frozenFields addObject:entry];
                }
                if (!self.freezeTimer) {
                    __weak U3DOverlayViewController *weakSelf = self;
                    NSTimer *t = [NSTimer timerWithTimeInterval:0.12 repeats:YES block:^(__unused NSTimer *timer) {
                        [weakSelf runFreezeTick];
                    }];
                    [[NSRunLoop mainRunLoop] addTimer:t forMode:NSRunLoopCommonModes];
                    self.freezeTimer = t;
                }
                [self showToast:[NSString stringWithFormat:@"已锁定 %@ = %@ (%lu 项)", item.fieldName, val, (unsigned long)self.frozenFields.count]];
            } else {
                [self showToast:[NSString stringWithFormat:@"已写入 %@ = %@", item.fieldName, val]];
            }
            [self refreshCurrentDetailView];
        } else {
            [self showToast:err ?: @"写入失败"];
        }
    }]];
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:input animated:YES completion:nil];
}

- (uintptr_t)currentDetailTargetKeyPtr {
    if (self.currentDetailSceneObj) {
        return self.currentDetailSceneObj.managedGameObjectPtr;
    }
    if (self.currentDetailClass) {
        return (uintptr_t)self.currentDetailClass.rawClass;
    }
    return 0;
}

- (void)performSnapshotDiffAgainstBaseline {
    if (!self.fieldDiffBaseline || self.fieldDiffBaseline.count == 0) {
        [self showToast:@"请先拍取「快照 A (Diff 基准)」"];
        return;
    }
    uintptr_t curTarget = [self currentDetailTargetKeyPtr];
    if (self.fieldDiffBaselineTargetPtr != 0 && curTarget != 0 && self.fieldDiffBaselineTargetPtr != curTarget) {
        [self showToast:@"当前查看对象/类已切换，请重新拍取快照 A"];
        return;
    }
    NSArray<U3DFieldSnapshotItem *> *cur = [self captureCurrentDetailFieldSnapshot];
    NSMutableDictionary<NSString *, U3DFieldSnapshotItem *> *baseMap = [NSMutableDictionary dictionaryWithCapacity:self.fieldDiffBaseline.count];
    for (U3DFieldSnapshotItem *b in self.fieldDiffBaseline) {
        NSString *key = [NSString stringWithFormat:@"%@|0x%lx|%lu|%@|%@",
                         b.componentName, (unsigned long)b.componentPtr, (unsigned long)b.offset, b.fieldName, b.isStatic ? @"S" : @"I"];
        baseMap[key] = b;
    }

    NSMutableString *report = [NSMutableString string];
    [report appendString:@"============================================================\n"];
    [report appendString:@"u3druntime — 双快照差异对比报告 (Snapshot A -> B Diff)\n"];
    [report appendString:@"============================================================\n\n"];

    NSUInteger changed = 0;
    for (U3DFieldSnapshotItem *c in cur) {
        NSString *key = [NSString stringWithFormat:@"%@|0x%lx|%lu|%@|%@",
                         c.componentName, (unsigned long)c.componentPtr, (unsigned long)c.offset, c.fieldName, c.isStatic ? @"S" : @"I"];
        U3DFieldSnapshotItem *old = baseMap[key];
        if (!old || [old.formattedValue isEqualToString:c.formattedValue]) continue;
        changed++;
        NSString *deltaStr = @"";
        if (old.hasNumericValue && c.hasNumericValue) {
            deltaStr = [NSString stringWithFormat:@" (Δ %+.4g)", c.numericValue - old.numericValue];
        }
        [report appendFormat:@"[#%lu] %@ | +0x%-4zx | %@ (%@)\n      A: %@  ->  B: %@%@\n\n",
                              (unsigned long)changed,
                              c.componentName,
                              c.offset,
                              c.fieldName,
                              c.typeName,
                              old.formattedValue,
                              c.formattedValue,
                              deltaStr];
    }
    if (changed == 0) {
        [report appendString:@"两次快照之间未检测到已监控字段数值变化。\n提示: 请在游戏里触发扣血/开火/移动/捡金币后再拍快照 B。"];
    } else {
        [report appendFormat:@"共定位到 %lu 个发生变化字段。\n", (unsigned long)changed];
    }
    self.detailCodeTextView.text = report;
    [self showToast:[NSString stringWithFormat:@"Diff 完成: 发现 %lu 处变化", (unsigned long)changed]];
}

- (void)presentTransformAdjustMenu {
    U3DSceneObjectEntry *obj = self.currentDetailSceneObj;
    if (!obj || obj.managedTransformPtr < 0x10000) {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"当前对象无有效 Transform"];
        return;
    }
    [[U3DDumperEngine shared] sampleScenePositionsForEntries:@[obj] maxEntries:1];
    U3DVector3 cur = obj.position;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"坐标微调 (Transform.set_position)"
                                                                   message:[NSString stringWithFormat:@"当前坐标: (%.3f, %.3f, %.3f)", cur.x, cur.y, cur.z]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    void (^nudge)(float, float, float, NSString *) = ^(float dx, float dy, float dz, NSString *desc) {
        U3DVector3 target = { cur.x + dx, cur.y + dy, cur.z + dz };
        if ([[U3DDumperEngine shared] setTransformPtr:obj.managedTransformPtr position:target]) {
            obj.position = target;
            [self showToast:[NSString stringWithFormat:@"%@ -> (%.2f, %.2f, %.2f)", desc, target.x, target.y, target.z]];
            [self refreshCurrentDetailView];
        } else {
            [self showToast:@"修改 Transform 失败"];
        }
        [self.hostWindow endTemporaryKeySession];
    };
    [sheet addAction:[UIAlertAction actionWithTitle:@"上浮 Y + 1.5m" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { nudge(0, 1.5f, 0, @"Y+1.5"); }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"下沉 Y - 1.5m" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { nudge(0, -1.5f, 0, @"Y-1.5"); }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"前移 Z + 3.0m" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { nudge(0, 0, 3.0f, @"Z+3.0"); }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"后移 Z - 3.0m" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) { nudge(0, 0, -3.0f, @"Z-3.0"); }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"手动输入目标 X, Y, Z" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *a) {
        UIAlertController *prompt = [UIAlertController alertControllerWithTitle:@"输入目标世界坐标 (X, Y, Z)"
                                                                        message:@"用逗号或空格分隔 3 个数字"
                                                                 preferredStyle:UIAlertControllerStyleAlert];
        [prompt addTextFieldWithConfigurationHandler:^(UITextField *tf) {
            tf.text = [NSString stringWithFormat:@"%.3f, %.3f, %.3f", cur.x, cur.y, cur.z];
        }];
        [prompt addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *x) {
            [self.hostWindow endTemporaryKeySession];
        }]];
        [prompt addAction:[UIAlertAction actionWithTitle:@"传送" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *x) {
            NSString *raw = [prompt.textFields.firstObject.text stringByReplacingOccurrencesOfString:@"," withString:@" "];
            [self.hostWindow endTemporaryKeySession];
            NSArray<NSString *> *parts = [raw componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
            NSMutableArray<NSString *> *nums = [NSMutableArray array];
            for (NSString *p in parts) { if (p.length > 0) [nums addObject:p]; }
            if (nums.count != 3) {
                [self showToast:@"请输入 3 个坐标数值"];
                return;
            }
            float coords[3] = {0, 0, 0};
            for (int k = 0; k < 3; k++) {
                char *end = NULL;
                float val = strtof(nums[k].UTF8String, &end);
                if (end == nums[k].UTF8String || *end != '\0' || isnan(val) || isinf(val)) {
                    [self showToast:@"坐标包含无效数字"];
                    return;
                }
                coords[k] = val;
            }
            U3DVector3 dest = { coords[0], coords[1], coords[2] };
            if ([[U3DDumperEngine shared] setTransformPtr:obj.managedTransformPtr position:dest]) {
                obj.position = dest;
                [self showToast:@"坐标设置成功"];
                [self refreshCurrentDetailView];
            } else {
                [self showToast:@"设置坐标失败"];
            }
        }]];
        [self presentViewController:prompt animated:YES completion:nil];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *a) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.detailInteractBtn;
        sheet.popoverPresentationController.sourceRect = self.detailInteractBtn.bounds;
        sheet.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)presentZeroArgStaticMethodPicker {
    if (!self.currentDetailClass) {
        [self.hostWindow endTemporaryKeySession];
        return;
    }
    NSArray<NSDictionary *> *methods = [[U3DDumperEngine shared] listZeroArgMethodsForClass:self.currentDetailClass staticOnly:YES];
    if (methods.count == 0) {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"该类无 0 参数静态方法"];
        return;
    }
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"试调 0 参静态方法 (Invoke)"
                                                                   message:[NSString stringWithFormat:@"共 %lu 个方法 (展示前 25 个)", (unsigned long)methods.count]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger limit = MIN((NSUInteger)25, methods.count);
    for (NSUInteger i = 0; i < limit; i++) {
        NSDictionary *m = methods[i];
        NSString *title = [NSString stringWithFormat:@"%@() -> %@", m[@"name"], m[@"retType"]];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self.hostWindow endTemporaryKeySession];
            const MethodInfo *mi = (const MethodInfo *)(uintptr_t)[m[@"methodPtr"] unsignedLongLongValue];
            NSString *ret = [[U3DDumperEngine shared] invokeZeroArgMethod:mi onInstance:0];
            NSString *line = [NSString stringWithFormat:@"// [Invoke] %@.%@() => %@\n\n",
                              self.currentDetailClass.fullName, m[@"name"], ret];
            self.detailCodeTextView.text = [line stringByAppendingString:self.detailCodeTextView.text ?: @""];
            [self showToast:[NSString stringWithFormat:@"%@ => %@", m[@"name"], ret]];
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (picker.popoverPresentationController) {
        picker.popoverPresentationController.sourceView = self.detailInteractBtn;
        picker.popoverPresentationController.sourceRect = self.detailInteractBtn.bounds;
        picker.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)presentJSHookMethodPicker {
    if (!self.currentDetailClass) {
        [self.hostWindow endTemporaryKeySession];
        return;
    }
    Class loaderCls = NSClassFromString(@"JSScriptLoader");
    if (!loaderCls || ![loaderCls respondsToSelector:@selector(sharedLoader)]) {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"当前进程未注入 jsruntime.dylib"];
        return;
    }
    NSArray<NSDictionary *> *methods = [[U3DDumperEngine shared] listMethodsForClass:self.currentDetailClass maxCount:40];
    if (methods.count == 0) {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"未枚举到可 Hook 方法"];
        return;
    }
    UIAlertController *picker = [UIAlertController alertControllerWithTitle:@"注入 JS Method Hook (jsruntime)"
                                                                   message:[NSString stringWithFormat:@"%@ (前 %lu 个方法)", self.currentDetailClass.fullName, (unsigned long)MIN((NSUInteger)25, methods.count)]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger limit = MIN((NSUInteger)25, methods.count);
    for (NSUInteger i = 0; i < limit; i++) {
        NSDictionary *m = methods[i];
        NSInteger argc = [m[@"paramCount"] integerValue];
        BOOL isStatic = [m[@"isStatic"] boolValue];
        NSString *title = [NSString stringWithFormat:@"%@%@(%ld args) -> %@",
                           isStatic ? @"[S] " : @"",
                           m[@"name"],
                           (long)argc,
                           m[@"retType"]];
        [picker addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self.hostWindow endTemporaryKeySession];
            NSString *mName = m[@"name"] ?: @"method";
            NSString *nsLit = U3DJSStringLiteral(self.currentDetailClass.namespaceName ?: @"");
            NSString *clsLit = U3DJSStringLiteral(self.currentDetailClass.className ?: @"");
            NSString *mLit = U3DJSStringLiteral(mName);
            NSString *asmLit = U3DJSStringLiteral(self.currentDetailClass.assemblyName ?: @"");
            NSString *fullName = self.currentDetailClass.fullName ?: @"Class";
            NSString *safeBase = [[NSString stringWithFormat:@"u3d_%@_%@",
                                   self.currentDetailClass.className ?: @"cls",
                                   mName] stringByReplacingOccurrencesOfString:@"." withString:@"_"];
            safeBase = [safeBase stringByReplacingOccurrencesOfString:@"/" withString:@"_"];
            NSString *scriptName = [NSString stringWithFormat:@"%@.js", safeBase];
            NSString *jsSrc = [NSString stringWithFormat:
                @"// Auto-generated by u3druntime -> jsruntime bridge\n"
                @"(function() {\n"
                @"  const target = IL2CPP.findMethod(%@, %@, %@, %ld, %@);\n"
                @"  if (!target) {\n"
                @"    console.log('[u3d->js] method not found: %@.%@');\n"
                @"    return;\n"
                @"  }\n"
                @"  let hits = 0;\n"
                @"  Interceptor.attach(target, {\n"
                @"    onEnter(args) {\n"
                @"      this._hit = ++hits;\n"
                @"      if (this._hit <= 30) {\n"
                @"        console.log('[Hook #' + this._hit + ' %@.%@]', 'args0=', args[0] ? args[0].toString() : 'null');\n"
                @"      }\n"
                @"    },\n"
                @"    onLeave(retval) {\n"
                @"      if (this._hit <= 30) {\n"
                @"        console.log('[Ret  #' + this._hit + ' %@.%@]', '=>', retval ? retval.toString() : 'null');\n"
                @"      }\n"
                @"    }\n"
                @"  });\n"
                @"  console.log('[u3d->js] hooked %@.%@');\n"
                @"})();\n",
                nsLit, clsLit, mLit, (long)argc, asmLit,
                fullName, mName,
                fullName, mName,
                fullName, mName,
                fullName, mName];

            id<U3DJSScriptLoaderBridge> loader = [(Class<U3DJSScriptLoaderBridge>)loaderCls sharedLoader];
            NSString *saveErr = nil;
            BOOL ok = [loader saveDocumentsScriptNamed:scriptName source:jsSrc run:YES error:&saveErr];
            NSString *banner = ok
                ? [NSString stringWithFormat:@"// [jsruntime] 已注入并运行: %@\n\n%@\n\n", scriptName, jsSrc]
                : [NSString stringWithFormat:@"// [jsruntime] 注入失败 (%@):\n%@\n\n", saveErr ?: @"未知错误", jsSrc];
            self.detailCodeTextView.text = [banner stringByAppendingString:self.detailCodeTextView.text ?: @""];
            [self showToast:(ok ? [NSString stringWithFormat:@"JS Hook 已生效: %@", mName]
                                : [NSString stringWithFormat:@"JS Hook 失败: %@", saveErr ?: @"错误"])];
        }]];
    }
    [picker addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (picker.popoverPresentationController) {
        picker.popoverPresentationController.sourceView = self.detailInteractBtn;
        picker.popoverPresentationController.sourceRect = self.detailInteractBtn.bounds;
        picker.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)onTapDetailInteract {
    if (!self.currentDetailSceneObj && !self.currentDetailClass) {
        [self showToast:@"当前页面不支持内存交互"];
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"逆向验证与内存交互"
                                                                   message:[NSString stringWithFormat:@"当前锁定字段: %lu | 基准快照: %@",
                                                                            (unsigned long)self.frozenFields.count,
                                                                            self.fieldDiffBaseline ? [NSString stringWithFormat:@"%lu 项", (unsigned long)self.fieldDiffBaseline.count] : @"未拍取"]
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"改写字段值 (Write)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        [self presentEditableFieldPickerWithFreeze:NO];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"锁定字段值 (Freeze)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        [self presentEditableFieldPickerWithFreeze:YES];
    }]];
    if (self.frozenFields.count > 0) {
        [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"清除全部锁定 (%lu)", (unsigned long)self.frozenFields.count]
                                                  style:UIAlertActionStyleDestructive
                                                handler:^(__unused UIAlertAction *act) {
            [self.frozenFields removeAllObjects];
            [self.freezeTimer invalidate];
            self.freezeTimer = nil;
            [self.hostWindow endTemporaryKeySession];
            [self showToast:@"已清除全部字段锁定"];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"拍快照 A (设为 Diff 基准)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
        self.fieldDiffBaseline = [self captureCurrentDetailFieldSnapshot];
        self.fieldDiffBaselineTargetPtr = [self currentDetailTargetKeyPtr];
        [self showToast:[NSString stringWithFormat:@"已记录基准快照 A (%lu 个字段)", (unsigned long)self.fieldDiffBaseline.count]];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"拍快照 B 并对比变化 (Diff)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
        [self performSnapshotDiffAgainstBaseline];
    }]];
    if (self.currentDetailSceneObj && self.currentDetailSceneObj.managedTransformPtr >= 0x10000) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"坐标微调 (Transform.position)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self presentTransformAdjustMenu];
        }]];
    }
    if (self.currentDetailClass) {
        [sheet addAction:[UIAlertAction actionWithTitle:@"试调无参静态方法 (Invoke)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
            [self presentZeroArgStaticMethodPicker];
        }]];
        if (NSClassFromString(@"JSScriptLoader") != nil) {
            [sheet addAction:[UIAlertAction actionWithTitle:@"注入 JS Method Hook (jsruntime)" style:UIAlertActionStyleDefault handler:^(__unused UIAlertAction *act) {
                [self presentJSHookMethodPicker];
            }]];
        }
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];
    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.detailInteractBtn;
        sheet.popoverPresentationController.sourceRect = self.detailInteractBtn.bounds;
        sheet.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onTapExportMenu {
    if (!self.snapshot || !self.snapshot.ready) {
        [self showToast:@"请先完成一次运行时采集"];
        return;
    }
    self.snapshot.cameraSnapshot = [self activeCameraSnapshot] ?: self.snapshot.cameraSnapshot;

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"导出运行时 Dump 结果"
                                                                   message:@"结果保存在内存中，通过系统分享面板导出（不写入沙盒 Documents 目录）。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];

    [sheet addAction:[UIAlertAction actionWithTitle:@"一键导出全部 4 份文件 (含 script_runtime.json)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        if (self.isExportingCS) {
            [self.hostWindow endTemporaryKeySession];
            [self showToast:@"正在生成导出文件，请稍候..."];
            return;
        }
        self.isExportingCS = YES;
        [self showToast:@"正在后台生成全部 4 份文件..."];
        [[U3DDumperEngine shared] cleanupTempExports];
        NSURL *u1 = [[U3DDumperEngine shared] writeTempSummaryForSnapshot:self.snapshot];
        NSURL *u2 = [[U3DDumperEngine shared] writeTempCameraJSONForSnapshot:self.snapshot];
        [[U3DDumperEngine shared] writeTempCSDumpForAssembly:nil
                                                    snapshot:self.snapshot
                                                  completion:^(NSURL * _Nullable u3) {
            [[U3DDumperEngine shared] writeTempScriptJSONForSnapshot:self.snapshot
                                                          completion:^(NSURL * _Nullable u4) {
                self.isExportingCS = NO;
                NSMutableArray<NSURL *> *items = [NSMutableArray array];
                if (u1) [items addObject:u1];
                if (u2) [items addObject:u2];
                if (u3) [items addObject:u3];
                if (u4) [items addObject:u4];
                if (items.count > 0) {
                    [self presentShareItems:items];
                } else {
                    [self.hostWindow endTemporaryKeySession];
                    [self showToast:@"导出文件失败"];
                }
            }];
        }];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"仅导出 IDA/MachKit 符号 (script_runtime.json)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        if (self.isExportingCS) {
            [self.hostWindow endTemporaryKeySession];
            [self showToast:@"正在生成导出文件，请稍候..."];
            return;
        }
        self.isExportingCS = YES;
        [self showToast:@"正在后台生成 script_runtime.json..."];
        [[U3DDumperEngine shared] cleanupTempExports];
        [[U3DDumperEngine shared] writeTempScriptJSONForSnapshot:self.snapshot
                                                      completion:^(NSURL * _Nullable u) {
            self.isExportingCS = NO;
            if (u) {
                [self presentShareItems:@[u]];
            } else {
                [self.hostWindow endTemporaryKeySession];
                [self showToast:@"导出 script_runtime.json 失败"];
            }
        }];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"仅导出摘要与偏移 (summary.txt)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        [[U3DDumperEngine shared] cleanupTempExports];
        NSURL *u = [[U3DDumperEngine shared] writeTempSummaryForSnapshot:self.snapshot];
        if (u) {
            [self presentShareItems:@[u]];
        } else {
            [self.hostWindow endTemporaryKeySession];
            [self showToast:@"导出摘要失败"];
        }
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"仅导出相机矩阵 (camera_snapshot.json)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        [self onTapExportCameraJSONOnly];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"仅导出全量 C# Dump (dump_runtime.cs)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        [self shareAssemblyCS:nil];
    }]];

    if (self.selectedAssemblyFilter.length > 0) {
        U3DAssemblySummary *selAsm = nil;
        for (U3DAssemblySummary *a in self.snapshot.assemblies) {
            if ([a.name isEqualToString:self.selectedAssemblyFilter]) { selAsm = a; break; }
        }
        if (selAsm) {
            [sheet addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"仅导出程序集: %@.cs", selAsm.name]
                                                      style:UIAlertActionStyleDefault
                                                    handler:^(__unused UIAlertAction *act) {
                [self shareAssemblyCS:selAsm];
            }]];
        }
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"仅导出场景对象 (scene_objects.txt)"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        [self onTapExportSceneOnly];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"复制摘要报告到剪贴板"
                                              style:UIAlertActionStyleDefault
                                            handler:^(__unused UIAlertAction *act) {
        [UIPasteboard generalPasteboard].string = [self.snapshot buildSummaryText];
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"已复制完整摘要报告"];
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(__unused UIAlertAction *act) {
        [self.hostWindow endTemporaryKeySession];
    }]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = self.exportButton;
        sheet.popoverPresentationController.sourceRect = self.exportButton.bounds;
        sheet.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)shareAssemblyCS:(nullable U3DAssemblySummary *)asmObj {
    if (self.isExportingCS) {
        [self.hostWindow endTemporaryKeySession];
        [self showToast:@"正在生成 C# Dump，请稍候..."];
        return;
    }
    self.isExportingCS = YES;
    [self showToast:@"正在后台生成 .cs 文件..."];
    [[U3DDumperEngine shared] cleanupTempExports];
    [[U3DDumperEngine shared] writeTempCSDumpForAssembly:asmObj
                                                snapshot:self.snapshot
                                              completion:^(NSURL * _Nullable u) {
        self.isExportingCS = NO;
        if (u) {
            [self presentShareItems:@[u]];
        } else {
            [self.hostWindow endTemporaryKeySession];
            [self showToast:@"导出程序集失败"];
        }
    }];
}

- (void)presentShareItems:(NSArray *)items {
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:items applicationActivities:nil];
    __weak U3DOverlayViewController *weakSelf = self;
    vc.completionWithItemsHandler = ^(__unused UIActivityType activityType, __unused BOOL completed, __unused NSArray *returnedItems, __unused NSError *error) {
        [weakSelf.hostWindow endTemporaryKeySession];
    };
    if (vc.popoverPresentationController) {
        vc.popoverPresentationController.sourceView = self.exportButton;
        vc.popoverPresentationController.sourceRect = self.exportButton.bounds;
        vc.popoverPresentationController.delegate = self;
    }
    [self.hostWindow beginTemporaryKeySession];
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)presentationControllerDidDismiss:(__unused UIPresentationController *)presentationController {
    [self.hostWindow endTemporaryKeySession];
}

- (BOOL)searchBarShouldBeginEditing:(__unused UISearchBar *)searchBar {
    [self.hostWindow beginTemporaryKeySession];
    return YES;
}

- (void)searchBarTextDidEndEditing:(__unused UISearchBar *)searchBar {
    [self.hostWindow endTemporaryKeySession];
}

- (void)searchBar:(UISearchBar *)searchBar textDidChange:(__unused NSString *)searchText {
    if (searchBar == self.sceneSearchBar) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applySceneFilter) object:nil];
        [self performSelector:@selector(applySceneFilter) withObject:nil afterDelay:0.12];
    } else {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyClassFilter) object:nil];
        [self performSelector:@selector(applyClassFilter) withObject:nil afterDelay:0.12];
    }
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar {
    [searchBar resignFirstResponder];
    [self.hostWindow endTemporaryKeySession];
    if (searchBar == self.sceneSearchBar) {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applySceneFilter) object:nil];
        [self applySceneFilter];
    } else {
        [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(applyClassFilter) object:nil];
        [self applyClassFilter];
    }
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(__unused NSInteger)section {
    if (tableView == self.sceneTableView) {
        return (NSInteger)self.filteredSceneObjects.count;
    }
    if (tableView == self.classTableView) {
        return (NSInteger)self.filteredClasses.count;
    }
    return (NSInteger)self.snapshot.assemblies.count;
}

- (CGFloat)tableView:(__unused UITableView *)tableView heightForRowAtIndexPath:(__unused NSIndexPath *)indexPath {
    return 52.0;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    if (tableView == self.sceneTableView) {
        static NSString *sid = @"U3DSceneCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:sid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:sid];
            cell.backgroundColor = [UIColor clearColor];
            cell.textLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightSemibold];
            cell.textLabel.textColor = [UIColor whiteColor];
            cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
            cell.detailTextLabel.textColor = [UIColor colorWithRed:0.62 green:0.90 blue:0.75 alpha:1.0];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        U3DSceneObjectEntry *obj = self.filteredSceneObjects[(NSUInteger)indexPath.row];
        cell.textLabel.text = obj.name;
        NSString *tagPart = obj.tag.length > 0 ? obj.tag : @"Untagged";
        if (obj.hasPosition) {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ | L%d | (%.2f, %.2f, %.2f)",
                                         tagPart, obj.layer, obj.position.x, obj.position.y, obj.position.z];
        } else {
            cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ | Layer %d | 0x%lx",
                                         tagPart, obj.layer, (unsigned long)obj.managedGameObjectPtr];
        }
        return cell;
    }

    if (tableView == self.classTableView) {
        static NSString *cid = @"U3DClassCell";
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:cid];
        if (!cell) {
            cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:cid];
            cell.backgroundColor = [UIColor clearColor];
            cell.textLabel.font = [UIFont monospacedSystemFontOfSize:12 weight:UIFontWeightSemibold];
            cell.textLabel.textColor = [UIColor whiteColor];
            cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
            cell.detailTextLabel.textColor = [UIColor colorWithRed:0.55 green:0.78 blue:0.95 alpha:1.0];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        }
        U3DClassEntry *entry = self.filteredClasses[(NSUInteger)indexPath.row];
        cell.textLabel.text = [NSString stringWithFormat:@"[%@] %@", entry.kind, entry.fullName];
        cell.detailTextLabel.text = entry.parentName.length > 0
            ? [NSString stringWithFormat:@"%@  ·  : %@", entry.assemblyName, entry.parentName]
            : entry.assemblyName;
        return cell;
    }

    static NSString *aid = @"U3DAsmCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:aid];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:aid];
        cell.backgroundColor = [UIColor clearColor];
        cell.textLabel.font = [UIFont monospacedSystemFontOfSize:12.5 weight:UIFontWeightSemibold];
        cell.textLabel.textColor = [UIColor whiteColor];
        cell.detailTextLabel.font = [UIFont monospacedSystemFontOfSize:10.5 weight:UIFontWeightRegular];
        cell.detailTextLabel.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
        UIButton *expBtn = [self makePillButtonWithTitle:@"导出.cs" color:[UIColor systemGreenColor] action:@selector(onTapAssemblyCellExport:)];
        [expBtn sizeToFit];
        cell.accessoryView = expBtn;
    }
    U3DAssemblySummary *asmObj = self.snapshot.assemblies[(NSUInteger)indexPath.row];
    cell.textLabel.text = asmObj.name;
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%lu 个类（点击过滤查看，右侧可单独导出）", (unsigned long)asmObj.classCount];
    if ([cell.accessoryView isKindOfClass:[UIButton class]]) {
        cell.accessoryView.tag = indexPath.row;
    }
    return cell;
}

- (void)onTapAssemblyCellExport:(UIButton *)sender {
    NSInteger idx = sender.tag;
    if (idx >= 0 && idx < (NSInteger)self.snapshot.assemblies.count) {
        [self shareAssemblyCS:self.snapshot.assemblies[(NSUInteger)idx]];
    }
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (tableView == self.sceneTableView) {
        [self stopDetailWatch];
        U3DSceneObjectEntry *obj = self.filteredSceneObjects[(NSUInteger)indexPath.row];
        self.currentDetailClass = nil;
        self.currentDetailSceneObj = obj;
        self.showingStaticValues = NO;
        self.detailWatchBtn.hidden = NO;
        self.detailInteractBtn.hidden = NO;
        self.detailSecondaryBtn.hidden = NO;
        [self.detailSecondaryBtn setTitle:@"刷新字段" forState:UIControlStateNormal];
        self.detailExportBtn.hidden = NO;
        BOOL isPinned = (self.isW2SActive && self.pinnedESPTarget == obj);
        [self.detailExportBtn setTitle:(isPinned ? @"停框" : @"画框") forState:UIControlStateNormal];
        self.detailHeaderLabel.text = [NSString stringWithFormat:@"GameObject: %@ (%@)",
                                       obj.name, obj.tag.length > 0 ? obj.tag : @"Untagged"];
        self.detailCodeTextView.text = [[U3DDumperEngine shared] inspectComponentsForSceneObject:obj];
        self.classDetailContainer.hidden = NO;
    } else if (tableView == self.classTableView) {
        [self stopDetailWatch];
        U3DClassEntry *entry = self.filteredClasses[(NSUInteger)indexPath.row];
        self.currentDetailSceneObj = nil;
        self.currentDetailClass = entry;
        self.showingStaticValues = NO;
        self.detailWatchBtn.hidden = NO;
        self.detailInteractBtn.hidden = NO;
        self.detailSecondaryBtn.hidden = NO;
        [self.detailSecondaryBtn setTitle:@"静态值" forState:UIControlStateNormal];
        self.detailExportBtn.hidden = NO;
        [self.detailExportBtn setTitle:@"导出.cs" forState:UIControlStateNormal];
        self.detailHeaderLabel.text = [NSString stringWithFormat:@"%@ (%@)", entry.fullName, entry.assemblyName];
        self.detailCodeTextView.text = [[U3DDumperEngine shared] formatDetailForClass:entry];
        self.classDetailContainer.hidden = NO;
    } else {
        U3DAssemblySummary *asmObj = self.snapshot.assemblies[(NSUInteger)indexPath.row];
        self.selectedAssemblyFilter = asmObj.name;
        self.selectedTabIndex = 2;
        [self syncActiveTabVisibility];
        [self applyClassFilter];
    }
}

@end

static U3DPassthroughWindow *gOverlayWindow = nil;
static U3DOverlayViewController *gOverlayVC = nil;

static UIWindowScene *U3DFindActiveWindowScene(void) {
    if (@available(iOS 13.0, *)) {
        NSSet<UIScene *> *scenes = [UIApplication sharedApplication].connectedScenes;
        for (UIScene *s in scenes) {
            if ([s isKindOfClass:[UIWindowScene class]] &&
                s.activationState == UISceneActivationStateForegroundActive) {
                return (UIWindowScene *)s;
            }
        }
        for (UIScene *s in scenes) {
            if ([s isKindOfClass:[UIWindowScene class]]) {
                return (UIWindowScene *)s;
            }
        }
    }
    return nil;
}

static void U3DEnsureOverlayAttached(void) {
    if (gOverlayWindow != nil) return;

    UIWindowScene *scene = U3DFindActiveWindowScene();
    U3DPassthroughWindow *win = nil;
    if (@available(iOS 13.0, *)) {
        if (scene) {
            win = [[U3DPassthroughWindow alloc] initWithWindowScene:scene];
        }
    }
    if (!win) {
        if ([UIApplication sharedApplication].windows.count == 0) {
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                U3DEnsureOverlayAttached();
            });
            return;
        }
        win = [[U3DPassthroughWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    }

    U3DOverlayViewController *vc = [[U3DOverlayViewController alloc] init];
    vc.hostWindow = win;

    win.rootViewController = vc;
    win.windowLevel = UIWindowLevelAlert + 10;
    win.backgroundColor = [UIColor clearColor];
    win.hidden = NO;

    gOverlayWindow = win;
    gOverlayVC = vc;
    U3DRuntimeSnapshot *existing = [U3DDumperEngine shared].latestSnapshot;
    if (existing) {
        [vc applySnapshot:existing];
    }
    NSLog(@"[U3DRuntime] In-game overlay HUD attached.");
}

void U3DInstallInGameOverlay(NSTimeInterval initialDelaySeconds) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                              object:nil
                                                               queue:[NSOperationQueue mainQueue]
                                                          usingBlock:^(__unused NSNotification *note) {
                U3DEnsureOverlayAttached();
            }];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                U3DEnsureOverlayAttached();
            });
        });

        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(initialDelaySeconds * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            U3DEnsureOverlayAttached();
            if ([U3DDumperEngine shared].latestSnapshot != nil || gOverlayVC.isLoading) {
                return;
            }
            if (gOverlayVC) {
                gOverlayVC.isLoading = YES;
                gOverlayVC.refreshAllButton.enabled = NO;
                [gOverlayVC updateUIState];
            }
            [[U3DDumperEngine shared] captureSnapshotWithCompletion:^(U3DRuntimeSnapshot *snap) {
                if (gOverlayVC) {
                    [gOverlayVC applySnapshot:snap];
                }
            }];
        });
    });
}
