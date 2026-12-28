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
// The handle's pan, kept so the strip opening under the finger doesn't hide
// the handle (and cancel the touch) while that pan is still tracking.
@property (nonatomic, nullable) UIPanGestureRecognizer *sidebarHandlePan;
// An app list that landed while the strip was still sliding out. It is
// applied when the slide finishes, so even the first chunk of rows is
// not built at the same moment as the first full-size render of the
// strip. The list is metadata only; icons decode after applying, one at
// a time (LCSidebarAppList loadIconsForApps:).
@property (nonatomic, nullable) NSArray<LCSidebarApp *> *pendingSidebarApps;
@property (nonatomic) BOOL sidebarOpeningAnimationRunning;
// Counts slide animations, so a superseded animation's completion doesn't
// clear the running flag or apply a list for the slide that replaced it.
@property (nonatomic) NSUInteger sidebarSlideGeneration;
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
    UIPanGestureRecognizer *handlePan = [[UIPanGestureRecognizer alloc]
        initWithTarget:self action:@selector(sidebarHandleDragged:)];
    [handle addGestureRecognizer:handlePan];
    self.sidebarHandlePan = handlePan;
    NSLog(@"[LCSidebar] sidebar set up: strip, scrim and handle created");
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

// How far the strip sits from its open place while it is away, as a
// transform. The strip is placed at its open frame once and slides by
// transform, never by frame: animating the frame of a view holding a
// visual-effect backdrop and a scroll view makes UIKit re-lay-out and
// re-sample that backdrop at every step of the slide, while a transform
// moves the already-rendered strip. The distance is the old closed
// frame's offset, so the strip rests fully off its edge either way.
- (CGAffineTransform)sidebarClosedTransform {
    CGFloat dx = CGRectGetMinX([self sidebarFrameOpen:NO]) -
                 CGRectGetMinX([self sidebarFrameOpen:YES]);
    return CGAffineTransformMakeTranslation(dx, 0);
}

// Whether the finger that is opening the strip is still on the handle.
- (BOOL)sidebarHandlePanIsTracking {
    UIGestureRecognizerState state = self.sidebarHandlePan.state;
    return state == UIGestureRecognizerStateBegan ||
           state == UIGestureRecognizerStateChanged;
}

// Puts the strip where its state says, without animating: at its open
// frame, transformed away when closed. Frame is only ever set with the
// transform at identity, as UIKit requires.
- (void)placeSidebarAtRest {
    if (!self.sidebar) {
        return;
    }
    CGRect openFrame = [self sidebarFrameOpen:YES];
    self.sidebar.transform = CGAffineTransformIdentity;
    self.sidebar.frame = openFrame;
    if (!self.sidebarIsOpen) {
        self.sidebar.transform = [self sidebarClosedTransform];
    }
    NSLog(@"[LCSidebar] strip placed at rest: open=%d openFrame=%@",
          self.sidebarIsOpen, NSStringFromCGRect(openFrame));
}

// Applies a landed app list to the strip.
- (void)applySidebarApps:(NSArray<LCSidebarApp *> *)apps {
    NSLog(@"[LCSidebar] applying %lu apps to the strip", (unsigned long)apps.count);
    LCSidebarLogFootprint(@"apply start");
    // setApps builds only the first chunk of rows before returning; the
    // rest and every icon follow across later frames (LCSidebarView), so
    // this log marks the start of applying, not a finished strip.
    [self.sidebar setApps:apps];
    NSLog(@"[LCSidebar] apps applying: first rows built, rest and icons follow");
    LCSidebarLogFootprint(@"apply first chunk done");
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
    // While the opening finger is still on the handle, hiding it would
    // cancel that touch mid-slide; the pan's end lays out again and hides
    // it then.
    self.sidebarHandle.hidden = self.sidebarIsOpen && !self.sidebarHandlePanIsTracking;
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
    LCSidebarLogFootprint(@"open start");
    NSLog(@"[LCSidebar] opening from the %@ edge, view=%@ safeArea=%@",
          self.sidebarEdge == LCHomeButtonEdgeLeft ? @"left" : @"right",
          NSStringFromCGRect(self.view.bounds),
          NSStringFromUIEdgeInsets(self.view.safeAreaInsets));
    // Read the apps fresh each time: one installed or opened since the
    // strip last showed belongs in it, in its new place. The read is
    // metadata only (no icon decoding) and runs while the strip slides,
    // but the list is only applied once the slide has finished (or at
    // once, if the read outlasts the slide), and applying builds rows in
    // chunks with icons following one at a time: none of that work is
    // stacked onto the strip's first full-size render.
    NSUInteger generation = ++self.sidebarLoadGeneration;
    __weak LCHomeButtonViewController *weakSelf = self;
    [LCSidebarAppList loadWithCompletion:^(NSArray<LCSidebarApp *> *apps) {
        LCHomeButtonViewController *controller = weakSelf;
        if (!controller || controller.sidebarLoadGeneration != generation) {
            return;
        }
        LCSidebarLogFootprint(@"app list landed");
        NSLog(@"[LCSidebar] app list landed: %lu apps, strip open=%d slide running=%d",
              (unsigned long)apps.count, controller.sidebarIsOpen,
              controller.sidebarOpeningAnimationRunning);
        if (!controller.sidebarIsOpen) {
            NSLog(@"[LCSidebar] app list dropped: strip already closed");
            return;
        }
        if (controller.sidebarOpeningAnimationRunning) {
            controller.pendingSidebarApps = apps;
            NSLog(@"[LCSidebar] app list held until the slide finishes");
            return;
        }
        [controller applySidebarApps:apps];
    }];
    // Placed and transformed away before it is unhidden, so its first
    // rendered frame is already off its edge, never at its open place.
    [self placeSidebarAtRest];
    self.sidebar.transform = [self sidebarClosedTransform];
    self.sidebar.hidden = NO;
    self.sidebarScrim.hidden = NO;
    [self.view bringSubviewToFront:self.sidebarScrim];
    [self.view bringSubviewToFront:self.sidebar];
    NSLog(@"[LCSidebar] strip and scrim unhidden over the app, brought to front");
    if (self.cover) {
        [self.view bringSubviewToFront:self.cover];
    }
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    NSUInteger slide = ++self.sidebarSlideGeneration;
    self.sidebarOpeningAnimationRunning = YES;
    NSLog(@"[LCSidebar] slide-out animation starting (transform)");
    [UIView animateWithDuration:reduceMotion ? 0.15 : 0.45
                          delay:0
         usingSpringWithDamping:0.85
          initialSpringVelocity:0
                        options:UIViewAnimationOptionBeginFromCurrentState |
                                UIViewAnimationOptionAllowUserInteraction
                     animations:^{
        self.sidebar.transform = CGAffineTransformIdentity;
        self.sidebarScrim.alpha = 1;
        self.sidebarHandle.alpha = 0;
    } completion:^(BOOL finished) {
        if (self.sidebarSlideGeneration != slide) {
            NSLog(@"[LCSidebar] superseded slide-out completion ignored");
            return;
        }
        self.sidebarOpeningAnimationRunning = NO;
        LCSidebarLogFootprint(@"slide-out finished");
        NSLog(@"[LCSidebar] opening animation finished=%d open=%d",
              finished, self.sidebarIsOpen);
        if (!self.sidebarIsOpen) {
            return;
        }
        [self layoutSidebar];
        NSArray<LCSidebarApp *> *pending = self.pendingSidebarApps;
        self.pendingSidebarApps = nil;
        if (pending) {
            [self applySidebarApps:pending];
        }
    }];
}

- (void)closeSidebarAnimated:(BOOL)animated {
    if (!self.sidebar || !self.sidebarIsOpen) {
        return;
    }
    self.sidebarIsOpen = NO;
    self.pendingSidebarApps = nil;
    NSUInteger slide = ++self.sidebarSlideGeneration;
    self.sidebarOpeningAnimationRunning = NO;
    NSLog(@"[LCSidebar] closing animated=%d", animated);
    LCSidebarLogFootprint(@"close start");
    // The handle fades back in with the slide, so it is unhidden before
    // the animation rather than popping in at its end.
    self.sidebarHandle.hidden = NO;
    void (^changes)(void) = ^{
        self.sidebar.transform = [self sidebarClosedTransform];
        self.sidebarScrim.alpha = 0;
        self.sidebarHandle.alpha = 1;
    };
    void (^done)(BOOL) = ^(BOOL finished) {
        if (self.sidebarSlideGeneration == slide && !self.sidebarIsOpen) {
            self.sidebar.hidden = YES;
            self.sidebarScrim.hidden = YES;
            // The strip is away: its rows and icons are released rather
            // than retained hidden inside the guest until the next open.
            // A superseded close (the strip reopened) never reaches
            // here, so a live list is never cleared under the finger.
            [self.sidebar clearApps];
            [self layoutSidebar];
            NSLog(@"[LCSidebar] closing finished=%d, strip hidden and cleared", finished);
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
    NSLog(@"[LCSidebar] scrim tapped, closing");
    [self closeSidebarAnimated:YES];
}

- (void)sidebarCloseSwiped:(UISwipeGestureRecognizer *)swipe {
    NSLog(@"[LCSidebar] close swipe on strip, closing");
    [self closeSidebarAnimated:YES];
}

- (void)sidebarHandleTapped {
    NSLog(@"[LCSidebar] handle tapped");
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
            NSLog(@"[LCSidebar] handle pan began");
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
                NSLog(@"[LCSidebar] handle pan crossed the open distance");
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
            NSLog(@"[LCSidebar] handle pan ended state=%ld strip open=%d",
                  (long)pan.state, self.sidebarIsOpen);
            [NSUserDefaults.lcUserDefaults setObject:@(self.sidebarHandleFraction)
                                              forKey:LCSidebarHandleFractionKey];
            // The finger is off the handle now, so an open strip may hide
            // it (layoutSidebar kept it while the pan tracked).
            [self layoutSidebar];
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
        // owns the transform and layout must not snap it to either end.
        self.sidebarLayoutSize = self.view.bounds.size;
        self.sidebarLayoutSafeAreaInsets = self.view.safeAreaInsets;
        [self placeSidebarAtRest];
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
