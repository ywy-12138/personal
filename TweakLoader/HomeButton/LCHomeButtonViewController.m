#import "LCHomeButtonViewController.h"
#import "LCHomeButtonPlacement.h"
#import "LCHomeButtonView.h"
#import "LCSidebarView.h"
#import "../../LiveContainer/utils.h"
#import <objc/message.h>

// The space between the button and the edges of the screen's safe area.
static const CGFloat LCHomeButtonEdgeMargin = 6;
// How long the button stays bright after a touch before it dims, and how
// bright it is then, like AssistiveTouch's idle opacity.
static const NSTimeInterval LCHomeButtonDimDelay = 3;
static const CGFloat LCHomeButtonDimmedAlpha = 0.4;
// How far a flung button carries on, in seconds of its speed when let go.
static const CGFloat LCHomeButtonFlingCarry = 0.12;
// The sidebar handle's touch frame: this wide against its edge, this tall.
// Narrow enough that the app's own edge gestures keep the rest of the edge,
// wide enough to hit without looking.
static const CGFloat LCSidebarHandleWidth = 24;
static const CGFloat LCSidebarHandleHeight = 132;
// How far inward a swipe on the handle must travel before the strip slides
// out, so a touch that only brushes the handle, or drags it up and down,
// doesn't open it.
static const CGFloat LCSidebarOpenSwipeDistance = 28;
// Where the handle's place along its edge is saved, in Ncontainer's own
// defaults, beside the button's place.
static NSString * const LCSidebarHandleFractionKey = @"ZCSidebarHandleFraction";

@interface LCHomeButtonViewController ()
@property (nonatomic) LCHomeButtonView *button;
// Where the button was moved to, or nil while it rests in its first place,
// which follows an iPad as it's turned.
@property (nonatomic, nullable) LCHomeButtonPlacement *placement;
// The black view over the app while Ncontainer opens.
@property (nonatomic, nullable) UIView *cover;
@property (nonatomic) BOOL isDragging;
// Where the finger holds the button, from the button's center.
@property (nonatomic) CGPoint dragOffset;
// Counts touches, so a dimming planned before the last touch doesn't happen.
@property (nonatomic) NSUInteger dimmingGeneration;
// The sidebar's handle, strip and the dimmed cover behind the strip, when
// the sidebar is on.
@property (nonatomic, nullable) LCSidebarHandleView *sidebarHandle;
@property (nonatomic, nullable) LCSidebarView *sidebar;
@property (nonatomic, nullable) UIView *sidebarScrim;
@property (nonatomic) BOOL sidebarIsOpen;
// How far down its edge the handle rests, 0 to 1, saved as it's dragged.
@property (nonatomic) CGFloat sidebarHandleFraction;
// Set when a long press on the button opened the sidebar, so lifting the
// finger off the button doesn't also press it and go Home.
@property (nonatomic) BOOL suppressNextPress;
@property (nonatomic, nullable) UISwipeGestureRecognizer *sidebarCloseSwipe;
// Set by the handle pan that slid the strip out, so the rest of that same
// pan (the finger still travelling inward) is not read again as a drag
// along the edge. Cleared when the pan ends.
@property (nonatomic) BOOL sidebarOpenedByHandlePan;
// Counts strip openings, so an app list read for an earlier opening that
// lands after the strip closed and opened again doesn't rebuild the strip
// with the stale list under the person's finger.
@property (nonatomic) NSUInteger sidebarLoadGeneration;
// The view size the sidebar was last placed for. Layout passes happen for
// many reasons while the strip is sliding; only a size change (turning the
// device) should move the strip, the slide animation owns its frame
// otherwise.
@property (nonatomic) CGSize sidebarLayoutSize;
@property (nonatomic) UIEdgeInsets sidebarLayoutSafeAreaInsets;
@end

@implementation LCHomeButtonViewController

- (void)loadView {
    UIView *view = [[UIView alloc] init];
    view.backgroundColor = UIColor.clearColor;
    self.view = view;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.placement = [LCHomeButtonPlacement savedPlacement];

    LCHomeButtonView *button = [[LCHomeButtonView alloc] initWithFrame:CGRectZero];
    [button addTarget:self action:@selector(buttonTouchedDown) forControlEvents:UIControlEventTouchDown];
    [button addTarget:self action:@selector(buttonPressed) forControlEvents:UIControlEventTouchUpInside];
    [button addTarget:self action:@selector(buttonLetGo) forControlEvents:UIControlEventTouchUpOutside | UIControlEventTouchCancel];
    [button addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(buttonDragged:)]];
    button.hidden = !self.showsHomeButton;
    [self.view addSubview:button];
    self.button = button;

    if (self.showsSidebar) {
        [self setUpSidebar];
        // A long press on the button opens the strip too, for whoever
        // reaches for the button first. A tap still goes Home and a drag
        // still moves the button: the press only counts while the finger
        // stays put, and lifting it afterwards is not a press.
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc]
            initWithTarget:self action:@selector(buttonLongPressed:)];
        longPress.minimumPressDuration = 0.35;
        [button addGestureRecognizer:longPress];
    }
}

- (void)setUpSidebar {
    NSNumber *saved = [NSUserDefaults.lcUserDefaults objectForKey:LCSidebarHandleFractionKey];
    self.sidebarHandleFraction = [saved isKindOfClass:NSNumber.class]
        ? MIN(MAX(saved.doubleValue, 0), 1) : 0.5;

    UIView *scrim = [[UIView alloc] initWithFrame:self.view.bounds];
    scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.25];
    scrim.alpha = 0;
    scrim.hidden = YES;
    [scrim addGestureRecognizer:[[UITapGestureRecognizer alloc]
        initWithTarget:self action:@selector(sidebarScrimTapped)]];
    [self.view addSubview:scrim];
    self.sidebarScrim = scrim;

    LCSidebarView *sidebar = [[LCSidebarView alloc] initWithFrame:CGRectZero];
    __weak LCHomeButtonViewController *weakSelf = self;
    sidebar.homeHandler = ^{
        [weakSelf closeSidebarAnimated:NO];
        if (weakSelf.pressHandler) {
            weakSelf.pressHandler();
        }
    };
    sidebar.appHandler = ^(LCSidebarApp *app) {
        if (app.isCurrentApp) {
            [weakSelf closeSidebarAnimated:YES];
            return;
        }
        [weakSelf closeSidebarAnimated:NO];
        if (weakSelf.appHandler) {
            weakSelf.appHandler(app);
        }
    };
    // A flick back toward its edge puts the strip away. A swipe, not a pan,
    // so the strip's own vertical scrolling is never fought over.
    UISwipeGestureRecognizer *closeSwipe = [[UISwipeGestureRecognizer alloc]
        initWithTarget:self action:@selector(sidebarCloseSwiped:)];
    closeSwipe.direction = self.sidebarEdge == LCHomeButtonEdgeLeft
        ? UISwipeGestureRecognizerDirectionLeft : UISwipeGestureRecognizerDirectionRight;
    [sidebar addGestureRecognizer:closeSwipe];
    self.sidebarCloseSwipe = closeSwipe;
    sidebar.hidden = YES;
    [self.view addSubview:sidebar];
    self.sidebar = sidebar;

    LCSidebarHandleView *handle = [[LCSidebarHandleView alloc] initWithFrame:
        CGRectMake(0, 0, LCSidebarHandleWidth, LCSidebarHandleHeight)];
    [handle addTarget:self action:@selector(sidebarHandleTapped)
     forControlEvents:UIControlEventTouchUpInside];
    [handle addGestureRecognizer:[[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(sidebarHandleDragged:)]];
    [self.view addSubview:handle];
    self.sidebarHandle = handle;
}

// The edge the strip slides out from: the side the button rests on, so the
// two live together, or the right side when the button rests at the top or
// bottom or doesn't show.
- (LCHomeButtonEdge)sidebarEdge {
    if (self.showsHomeButton) {
        LCHomeButtonEdge edge = self.currentPlacement.edge;
        if (edge == LCHomeButtonEdgeLeft || edge == LCHomeButtonEdgeRight) {
            return edge;
        }
    }
    return LCHomeButtonEdgeRight;
}

- (CGRect)sidebarFrameOpen:(BOOL)open {
    CGRect safeArea = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    CGFloat width = LCSidebarView.stripWidth;
    CGFloat height = MIN(CGRectGetHeight(safeArea) - 16, 640);
    height = MAX(height, MIN(CGRectGetHeight(safeArea), 240));
    CGFloat y = CGRectGetMidY(safeArea) - height / 2;
    CGFloat x;
    if (self.sidebarEdge == LCHomeButtonEdgeLeft) {
        x = open ? CGRectGetMinX(safeArea) + 8 : -width - 24;
    } else {
        x = open ? CGRectGetMaxX(safeArea) - 8 - width : CGRectGetWidth(self.view.bounds) + 24;
    }
    return CGRectMake(x, y, width, height);
}

- (void)layoutSidebar {
    if (!self.sidebarHandle) {
        return;
    }
    CGRect bounds = self.view.bounds;
    CGRect safeArea = UIEdgeInsetsInsetRect(bounds, self.view.safeAreaInsets);
    CGFloat centerY = CGRectGetMinY(safeArea) +
        CGRectGetHeight(safeArea) * self.sidebarHandleFraction;
    CGFloat half = LCSidebarHandleHeight / 2;
    centerY = MIN(MAX(centerY, CGRectGetMinY(safeArea) + half),
                  CGRectGetMaxY(safeArea) - half);
    CGFloat x = self.sidebarEdge == LCHomeButtonEdgeLeft
        ? 0 : CGRectGetWidth(bounds) - LCSidebarHandleWidth;
    self.sidebarHandle.frame = CGRectMake(x, centerY - half,
                                          LCSidebarHandleWidth, LCSidebarHandleHeight);
    self.sidebarHandle.hidden = self.sidebarIsOpen;
}

- (void)openSidebar {
    if (!self.sidebar || self.sidebarIsOpen) {
        return;
    }
    self.sidebarIsOpen = YES;
    // The button may have been dragged to the other side since the strip
    // was set up; the flick that puts it away points at its edge now.
    self.sidebarCloseSwipe.direction = self.sidebarEdge == LCHomeButtonEdgeLeft
        ? UISwipeGestureRecognizerDirectionLeft : UISwipeGestureRecognizerDirectionRight;
    [self brighten];
    NSLog(@"[LCSidebar] opening from the %@ edge",
          self.sidebarEdge == LCHomeButtonEdgeLeft ? @"left" : @"right");
    // Read the apps fresh each time: one installed or opened since the
    // strip last showed belongs in it, in its new place. The strip slides
    // out at once and fills in when the read lands.
    NSUInteger generation = ++self.sidebarLoadGeneration;
    __weak LCHomeButtonViewController *weakSelf = self;
    [LCSidebarAppList loadWithCompletion:^(NSArray<LCSidebarApp *> *apps) {
        LCHomeButtonViewController *controller = weakSelf;
        if (!controller || controller.sidebarLoadGeneration != generation) {
            return;
        }
        NSLog(@"[LCSidebar] app list landed: %lu apps, strip open=%d",
              (unsigned long)apps.count, controller.sidebarIsOpen);
        [controller.sidebar setApps:apps];
    }];
    self.sidebar.hidden = NO;
    self.sidebarScrim.hidden = NO;
    self.sidebar.frame = [self sidebarFrameOpen:NO];
    [self.view bringSubviewToFront:self.sidebarScrim];
    [self.view bringSubviewToFront:self.sidebar];
    if (self.cover) {
        [self.view bringSubviewToFront:self.cover];
    }
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    [UIView animateWithDuration:reduceMotion ? 0.15 : 0.45
                          delay:0
         usingSpringWithDamping:0.85
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.sidebar.frame = [self sidebarFrameOpen:YES];
        self.sidebarScrim.alpha = 1;
        self.sidebarHandle.alpha = 0;
    } completion:^(BOOL finished) {
        self.sidebarHandle.hidden = self.sidebarIsOpen;
        NSLog(@"[LCSidebar] opening animation finished=%d", finished);
    }];
}

- (void)closeSidebarAnimated:(BOOL)animated {
    if (!self.sidebar || !self.sidebarIsOpen) {
        return;
    }
    self.sidebarIsOpen = NO;
    NSLog(@"[LCSidebar] closing");
    void (^changes)(void) = ^{
        self.sidebar.frame = [self sidebarFrameOpen:NO];
        self.sidebarScrim.alpha = 0;
        self.sidebarHandle.alpha = 1;
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        if (!self.sidebarIsOpen) {
            self.sidebar.hidden = YES;
            self.sidebarScrim.hidden = YES;
            [self layoutSidebar];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.3
                              delay:0
             usingSpringWithDamping:0.9
              initialSpringVelocity:0
                            options:UIViewAnimationOptionBeginFromCurrentState |
                                    UIViewAnimationOptionAllowUserInteraction
                         animations:changes completion:done];
    } else {
        changes();
        done(YES);
    }
    [self dimSoon];
}

- (void)sidebarScrimTapped {
    [self closeSidebarAnimated:YES];
}

- (void)sidebarCloseSwiped:(UISwipeGestureRecognizer *)swipe {
    [self closeSidebarAnimated:YES];
}

- (void)sidebarHandleTapped {
    [self openSidebar];
}

// Dragging the handle up or down moves it along its edge, as the button
// moves; dragging it inward past a short distance slides the strip out
// instead. The pan's own touches are the handle's alone: a swipe that
// starts anywhere else on the edge is the app's, untouched.
- (void)sidebarHandleDragged:(UIPanGestureRecognizer *)pan {
    CGPoint translation = [pan translationInView:self.view];
    BOOL inward = self.sidebarEdge == LCHomeButtonEdgeLeft
        ? translation.x > LCSidebarOpenSwipeDistance
        : translation.x < -LCSidebarOpenSwipeDistance;
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            self.sidebarOpenedByHandlePan = NO;
            [self brighten];
            break;
        case UIGestureRecognizerStateChanged:
            if (self.sidebarOpenedByHandlePan) {
                // This pan already slid the strip out; the finger still
                // travelling is the same swipe, not a new drag. The pan
                // is left enabled and tracking: disabling a recognizer
                // mid-gesture to stop it re-firing makes UIKit cancel
                // the touch under the strip that is still sliding.
                break;
            }
            if (inward) {
                self.sidebarOpenedByHandlePan = YES;
                [self openSidebar];
            } else if (fabs(translation.y) > fabs(translation.x)) {
                CGRect safeArea = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
                CGFloat centerY = [pan locationInView:self.view].y;
                if (CGRectGetHeight(safeArea) > 0) {
                    self.sidebarHandleFraction = MIN(MAX(
                        (centerY - CGRectGetMinY(safeArea)) / CGRectGetHeight(safeArea), 0), 1);
                }
                [self layoutSidebar];
            }
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed:
            self.sidebarOpenedByHandlePan = NO;
            [NSUserDefaults.lcUserDefaults setObject:@(self.sidebarHandleFraction)
                                              forKey:LCSidebarHandleFractionKey];
            if (!self.sidebarIsOpen) {
                [self dimSoon];
            }
            break;
        default:
            break;
    }
}

- (void)buttonLongPressed:(UILongPressGestureRecognizer *)longPress {
    if (longPress.state == UIGestureRecognizerStateBegan) {
        self.suppressNextPress = YES;
        [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium] impactOccurred];
        [self openSidebar];
    }
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self dimSoon];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    if (!self.isDragging) {
        self.button.center = [self.currentPlacement centerInArea:self.restingArea];
    }
    [self layoutSidebar];
    if (self.sidebar && (!CGSizeEqualToSize(self.view.bounds.size, self.sidebarLayoutSize) ||
                         !UIEdgeInsetsEqualToEdgeInsets(self.view.safeAreaInsets,
                                                        self.sidebarLayoutSafeAreaInsets))) {
        // First layout, or the device turned: place the strip where its
        // state says, open or away. At the same size the slide animation
        // owns the frame and layout must not snap it to either end.
        self.sidebarLayoutSize = self.view.bounds.size;
        self.sidebarLayoutSafeAreaInsets = self.view.safeAreaInsets;
        self.sidebar.frame = [self sidebarFrameOpen:self.sidebarIsOpen];
    }
}

// Turning an iPad all the way round keeps the view's size, so it isn't laid
// out again on its own, but the first place moves to the other side.
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self.view setNeedsLayout];
        [self.view layoutIfNeeded];
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        [self.view setNeedsLayout];
    }];
}

// Where the button rests: where it was moved to, or else its first place,
// which on an iPad is beside the iPad's Home button as it's turned now.
- (LCHomeButtonPlacement *)currentPlacement {
    return self.placement ?: [LCHomeButtonPlacement firstPlacementForInterfaceOrientation:self.currentInterfaceOrientation];
}

// Which way the screen shows the app now.
- (UIInterfaceOrientation)currentInterfaceOrientation {
    UIWindowScene *scene = self.view.window.windowScene;
    if (!scene) {
        return UIInterfaceOrientationPortrait;
    }
    if (@available(iOS 16.0, *)) {
        return scene.effectiveGeometry.interfaceOrientation;
    }
    return scene.interfaceOrientation;
}

// The area the button's center rests in: the safe area, less the button's
// radius and a small margin.
- (CGRect)restingArea {
    CGRect safeArea = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    CGFloat inset = LCHomeButtonView.diameter / 2 + LCHomeButtonEdgeMargin;
    CGRect area = CGRectInset(safeArea, inset, inset);
    if (CGRectIsNull(area) || CGRectIsEmpty(area)) {
        return CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 0, 0);
    }
    return area;
}

#pragma mark Touches

- (void)buttonTouchedDown {
    [self brighten];
}

- (void)buttonLetGo {
    // Lifted off the button after a long press opened the sidebar: the
    // press it would have suppressed never comes.
    self.suppressNextPress = NO;
    [self dimSoon];
}

- (void)buttonPressed {
    if (self.suppressNextPress) {
        // The finger that long-pressed the button to open the sidebar is
        // lifting off it. That isn't a press.
        self.suppressNextPress = NO;
        return;
    }
    [self dimSoon];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if (self.pressHandler) {
        self.pressHandler();
    }
}

// Follows the finger, then lets the button settle against the edge nearest
// to where it was going when let go.
- (void)buttonDragged:(UIPanGestureRecognizer *)pan {
    CGPoint finger = [pan locationInView:self.view];
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            self.isDragging = YES;
            self.dragOffset = CGPointMake(self.button.center.x - finger.x, self.button.center.y - finger.y);
            [self brighten];
            break;
        case UIGestureRecognizerStateChanged: {
            CGFloat radius = LCHomeButtonView.diameter / 2;
            CGRect bounds = CGRectInset(self.view.bounds, radius, radius);
            CGFloat x = finger.x + self.dragOffset.x;
            CGFloat y = finger.y + self.dragOffset.y;
            self.button.center = CGPointMake(MIN(MAX(x, CGRectGetMinX(bounds)), CGRectGetMaxX(bounds)),
                                             MIN(MAX(y, CGRectGetMinY(bounds)), CGRectGetMaxY(bounds)));
            break;
        }
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            self.isDragging = NO;
            CGPoint velocity = [pan velocityInView:self.view];
            CGPoint heading = CGPointMake(self.button.center.x + velocity.x * LCHomeButtonFlingCarry,
                                          self.button.center.y + velocity.y * LCHomeButtonFlingCarry);
            CGRect area = self.restingArea;
            self.placement = [LCHomeButtonPlacement placementNearestToPoint:heading inArea:area];
            [self.placement save];
            CGPoint target = [self.placement centerInArea:area];
            [UIView animateWithDuration:0.45
                                  delay:0
                 usingSpringWithDamping:0.78
                  initialSpringVelocity:0
                                options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                             animations:^{
                self.button.center = target;
            } completion:nil];
            [self dimSoon];
            break;
        }
        default:
            break;
    }
}

#pragma mark Dimming

- (void)brighten {
    self.dimmingGeneration += 1;
    [UIView animateWithDuration:0.15
                          delay:0
                        options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.button.alpha = 1;
        if (!self.sidebarIsOpen) {
            self.sidebarHandle.alpha = 1;
        }
    } completion:nil];
}

- (void)dimSoon {
    NSUInteger generation = ++self.dimmingGeneration;
    __weak LCHomeButtonViewController *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(LCHomeButtonDimDelay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        LCHomeButtonViewController *controller = weakSelf;
        if (!controller || controller.dimmingGeneration != generation || controller.isDragging || controller.button.isTracking || controller.sidebarIsOpen) {
            return;
        }
        [UIView animateWithDuration:0.5
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            controller.button.alpha = LCHomeButtonDimmedAlpha;
            controller.sidebarHandle.alpha = LCHomeButtonDimmedAlpha;
        } completion:nil];
    });
}

#pragma mark Going back to Ncontainer

- (void)fadeOutWithCompletion:(void (^)(void))completion {
    [self closeSidebarAnimated:NO];
    [self.cover removeFromSuperview];
    UIView *cover = [[UIView alloc] initWithFrame:self.view.bounds];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    cover.backgroundColor = UIColor.blackColor;
    cover.alpha = 0;
    [self.view addSubview:cover];
    self.cover = cover;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseIn animations:^{
        cover.alpha = 1;
    } completion:^(BOOL finished) {
        completion();
    }];
}

- (void)fadeBackIn {
    UIView *cover = self.cover;
    self.cover = nil;
    [UIView animateWithDuration:0.25 animations:^{
        cover.alpha = 0;
    } completion:^(BOOL finished) {
        [cover removeFromSuperview];
    }];
    [self dimSoon];
}

#pragma mark Leaving the screen to the app

// The view controller of the app's main window that UIKit asks about the
// screen: the key window's (or else the first ordinary window's) root view
// controller, or the one it presents over everything.
- (nullable UIViewController *)appViewController {
    UIWindow *ownWindow = self.viewIfLoaded.window;
    UIWindow *appWindow = nil;
    for (UIWindow *window in ownWindow.windowScene.windows) {
        if (window == ownWindow || window.hidden || !window.rootViewController) {
            continue;
        }
        if (window.isKeyWindow) {
            appWindow = window;
            break;
        }
        if (!appWindow && window.windowLevel <= UIWindowLevelNormal) {
            appWindow = window;
        }
    }
    UIViewController *controller = appWindow.rootViewController;
    while (controller.presentedViewController && !controller.presentedViewController.isBeingDismissed) {
        controller = controller.presentedViewController;
    }
    return controller == self ? nil : controller;
}

// The view controller that decides the app's orientations, which UIKit finds
// with a private method of the root view controller when it has it.
- (nullable UIViewController *)appOrientationViewController {
    UIWindow *ownWindow = self.viewIfLoaded.window;
    UIViewController *controller = nil;
    for (UIWindow *window in ownWindow.windowScene.windows) {
        if (window != ownWindow && !window.hidden && window.isKeyWindow) {
            controller = window.rootViewController;
            break;
        }
    }
    if (!controller) {
        return self.appViewController;
    }
    SEL decider = NSSelectorFromString(@"_viewControllerForSupportedInterfaceOrientations");
    if ([controller respondsToSelector:decider]) {
        id found = ((id (*)(id, SEL))objc_msgSend)(controller, decider);
        if ([found isKindOfClass:UIViewController.class]) {
            controller = found;
        }
    }
    return controller == self ? nil : controller;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    UIInterfaceOrientationMask orientations = 0;
    @try {
        orientations = self.appOrientationViewController.supportedInterfaceOrientations;
    } @catch (NSException *exception) {
        orientations = 0;
    }
    // UIKit rejects an empty set of orientations.
    return orientations ?: UIInterfaceOrientationMaskAll;
}

- (UIViewController *)childViewControllerForStatusBarStyle {
    return self.appViewController;
}

- (UIViewController *)childViewControllerForStatusBarHidden {
    return self.appViewController;
}

- (UIViewController *)childViewControllerForHomeIndicatorAutoHidden {
    return self.appViewController;
}

- (UIViewController *)childViewControllerForScreenEdgesDeferringSystemGestures {
    return self.appViewController;
}

@end
