//
//  VirtualWindowsHostView.m
//  LiveContainer
//
//  Created by Duy Tran on 22/2/26.
//
#import "DecoratedAppSceneViewController.h"
#import "VirtualWindowsHostView.h"
#import "LiveContainerSwiftUI-Swift.h"
// For UIView's private _viewDelegate, used to find a window
// view's controller; until now it only arrived transitively
// through DecoratedAppSceneViewController.h's imports.
#import "UIKitPrivate+MultitaskSupport.h"
#import "LCSharedUtils.h"

/// How far the divider's view reaches into the windows on either
/// side of the gap, for touches around its pill.
static const CGFloat LCSplitDividerOverlap = 12;
/// The pill's length and thickness, as zContainer draws it.
static const CGFloat LCSplitDividerPillLength = 56;
static const CGFloat LCSplitDividerPillThickness = 5;
/// How far around the pill a touch still grabs it, into the windows.
static const CGFloat LCSplitDividerPillSlopAlong = 44;
static const CGFloat LCSplitDividerPillSlopAcross = 12;
/// The shares of the screen the divider settles on when let go
/// close to one, as iPadOS's Split View does.
static const CGFloat LCSplitDetents[] = {1.0 / 3.0, 0.5, 2.0 / 3.0};
static const CGFloat LCSplitDetentReach = 0.05;

@class LCSplitDividerView;

@protocol LCSplitDividerViewDelegate <NSObject>
- (void)splitDividerDidBeginMoving:(LCSplitDividerView *)divider;
/// The finger moved the divider by `delta` points along the split
/// since it took hold: down in portrait, right in landscape.
- (void)splitDivider:(LCSplitDividerView *)divider didMoveBy:(CGFloat)delta;
- (void)splitDividerDidEndMoving:(LCSplitDividerView *)divider;
- (void)splitDividerDidDoubleTap:(LCSplitDividerView *)divider;
- (void)splitDivider:(LCSplitDividerView *)divider adjustGrowingFirst:(BOOL)growsFirst;
@end

/// The divider between two snapped windows: a white pill in the
/// narrow gap between them that slides to share the screen
/// differently, and swaps the windows on a double tap. It takes
/// touches all along the gap, and a little into the windows around
/// the pill, so it's easy to grab without covering the windows'
/// top strips. Adapted from zContainer's LCSplitDividerView.
@interface LCSplitDividerView : UIView
/// Whether the windows are stacked top and bottom, so the divider
/// runs across the screen. In landscape they sit side by side.
@property(nonatomic) BOOL stacksVertically;
/// The width of the gap between the windows, inside the divider's bounds.
@property(nonatomic) CGFloat gapWidth;
@property(nonatomic, weak) id<LCSplitDividerViewDelegate> delegate;
// Declared so call sites above the definitions (the
// accessibility action in init, the pan handler) see prototypes.
- (void)dividerDoubleTapped;
- (void)dividerPanned:(UIPanGestureRecognizer *)pan;
- (void)setMoving:(BOOL)moving;
@end

@implementation LCSplitDividerView {
    UIView *_pill;
    BOOL _isMoving;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    self.backgroundColor = UIColor.clearColor;
    _gapWidth = 4;

    _pill = [[UIView alloc] init];
    _pill.userInteractionEnabled = NO;
    _pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.85];
    _pill.layer.cornerCurve = kCACornerCurveContinuous;
    // A shadow keeps the pill readable over a light wallpaper.
    _pill.layer.shadowColor = UIColor.blackColor.CGColor;
    _pill.layer.shadowOpacity = 0.35;
    _pill.layer.shadowRadius = 3.0;
    _pill.layer.shadowOffset = CGSizeZero;
    [self addSubview:_pill];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(dividerPanned:)];
    pan.maximumNumberOfTouches = 1;
    [self addGestureRecognizer:pan];

    UITapGestureRecognizer *doubleTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dividerDoubleTapped)];
    doubleTap.numberOfTapsRequired = 2;
    [self addGestureRecognizer:doubleTap];

    self.isAccessibilityElement = YES;
    self.accessibilityLabel = @"Split";
    self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    __weak typeof(self) weakSelf = self;
    self.accessibilityCustomActions = @[
        [[UIAccessibilityCustomAction alloc] initWithName:@"Swap" actionHandler:^BOOL(UIAccessibilityCustomAction *action) {
            [weakSelf dividerDoubleTapped];
            return YES;
        }],
    ];
    return self;
}

- (void)dividerDoubleTapped {
    [self.delegate splitDividerDidDoubleTap:self];
}

- (void)setStacksVertically:(BOOL)stacksVertically {
    _stacksVertically = stacksVertically;
    [self setNeedsLayout];
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat scale = _isMoving ? 1.2 : 1.0;
    CGSize size = self.stacksVertically
        ? CGSizeMake(LCSplitDividerPillLength * scale, LCSplitDividerPillThickness)
        : CGSizeMake(LCSplitDividerPillThickness, LCSplitDividerPillLength * scale);
    CGRect pillBounds = CGRectMake(0, 0, size.width, size.height);
    CGPoint pillCenter = CGPointMake(CGRectGetMidX(self.bounds), CGRectGetMidY(self.bounds));
    // The shadow path is rebuilt only when the pill's
    // shape actually changes: layout passes that merely
    // re-assert the same frame (the host refreshes the
    // divider on its own layout) used to allocate a fresh
    // path and re-rasterize the shadow each time.
    BOOL shapeChanged = !CGRectEqualToRect(_pill.bounds, pillBounds);
    if (shapeChanged) {
        _pill.bounds = pillBounds;
        _pill.layer.cornerRadius = LCSplitDividerPillThickness / 2;
        _pill.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:pillBounds cornerRadius:LCSplitDividerPillThickness / 2].CGPath;
    }
    if (!CGPointEqualToPoint(_pill.center, pillCenter)) {
        _pill.center = pillCenter;
    }
}

/// The gap between the windows, all along, and around the pill a
/// little into the windows, so the rest of their top strips and
/// content stay theirs. Everywhere else the touch falls through
/// to the window under it.
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    if (![super pointInside:point withEvent:event]) {
        return NO;
    }
    CGRect gap = self.bounds;
    if (self.stacksVertically) {
        gap = CGRectInset(gap, 0, MAX(0, (gap.size.height - self.gapWidth) / 2));
    } else {
        gap = CGRectInset(gap, MAX(0, (gap.size.width - self.gapWidth) / 2), 0);
    }
    if (CGRectContainsPoint(gap, point)) {
        return YES;
    }
    CGRect aroundPill = self.stacksVertically
        ? CGRectInset(_pill.frame, -LCSplitDividerPillSlopAlong, -LCSplitDividerPillSlopAcross)
        : CGRectInset(_pill.frame, -LCSplitDividerPillSlopAcross, -LCSplitDividerPillSlopAlong);
    return CGRectContainsPoint(aroundPill, point);
}

- (void)dividerPanned:(UIPanGestureRecognizer *)pan {
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            [self setMoving:YES];
            [self.delegate splitDividerDidBeginMoving:self];
            break;
        case UIGestureRecognizerStateChanged: {
            CGPoint translation = [pan translationInView:self.superview];
            [self.delegate splitDivider:self didMoveBy:self.stacksVertically ? translation.y : translation.x];
            break;
        }
        default:
            [self setMoving:NO];
            [self.delegate splitDividerDidEndMoving:self];
            break;
    }
}

/// The pill grows and turns fully white while it's held.
- (void)setMoving:(BOOL)moving {
    _isMoving = moving;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        self->_pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:moving ? 1.0 : 0.85];
        [self setNeedsLayout];
        [self layoutIfNeeded];
    } completion:nil];
}

- (void)accessibilityIncrement {
    [self.delegate splitDivider:self adjustGrowingFirst:YES];
}

- (void)accessibilityDecrement {
    [self.delegate splitDivider:self adjustGrowingFirst:NO];
}

@end

@interface VirtualWindowsHostView () <UIGestureRecognizerDelegate, LCSplitDividerViewDelegate>
@property(nonatomic, readwrite) CGPoint lastTouchPoint;
@property(nonatomic) LCSplitDividerView *splitDivider;
/// The black behind a split screen's two windows, as zContainer
/// puts there: the gap between the halves and any area they do
/// not cover show this, never the desktop behind them. Only
/// while both halves hold a window — while one half waits with
/// the app picker, the picker shows over the desktop as before.
@property(nonatomic) UIView *splitBackdrop;
/// The split ratio as the divider drag began, so the drag follows
/// the finger's whole travel rather than accumulating steps.
@property(nonatomic) CGFloat splitRatioAtDragStart;
@property(nonatomic) UISelectionFeedbackGenerator *splitSelectionFeedback;
/// The window-level touch observer and the window it sits on.
@property(nonatomic) UIGestureRecognizer *touchObserver;
@property(nonatomic, weak) UIWindow *touchObserverWindow;
/// The window-level long-press claim over a floating small
/// window's body (see didMoveToWindow).
@property(nonatomic) UILongPressGestureRecognizer *windowLongPressClaim;
@property(nonatomic) BOOL isRefreshingDivider;
/// The bounds the divider was last refreshed for from
/// layoutSubviews, so a layout pass at the same size
/// (safe-area changes, a subview coming forward) does
/// not re-run the refresh. Pair changes refresh
/// explicitly at the state change, never through layout.
@property(nonatomic) CGRect lastDividerLayoutBounds;
// Declared so call sites above the definitions see prototypes.
- (void)windowTouchObserved:(UIGestureRecognizer *)observer;
- (void)windowLongPressClaimed:(UILongPressGestureRecognizer *)claim;
- (void)reportTouchAtPoint:(CGPoint)point;
- (DecoratedAppSceneViewController *)frontmostWindowVC;
- (BOOL)splitStacksVertically;
- (CGRect)splitDividerFrame;
- (NSArray<UIView *> *)splitPairWindowViews;
- (void)refreshSplitBackdropForPair:(NSArray<UIView *> *)pair;
@end

@implementation VirtualWindowsHostView
- (instancetype)init {
    CGRect frame = ((UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject).keyWindow.bounds;
    self = [super initWithFrame:frame];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.shouldForwardTapAction = YES;
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    // Rotation moves the split and the divider with it; the
    // snapped windows relayout themselves. Only a bounds
    // change can move the divider, though: layout passes
    // at the same size leave it where it stands.
    if (CGRectEqualToRect(self.bounds, self.lastDividerLayoutBounds)) return;
    self.lastDividerLayoutBounds = self.bounds;
    [self refreshSplitDivider];
}

/// A window that opens goes under the divider between snapped
/// windows.
- (void)didAddSubview:(UIView *)subview {
    [super didAddSubview:subview];
    if (subview != self.splitDivider && self.splitDivider.superview == self) {
        [super bringSubviewToFront:self.splitDivider];
    }
}

/// The divider stays above both halves whichever window comes to
/// the front.
- (void)bringSubviewToFront:(UIView *)view {
    [super bringSubviewToFront:view];
    if (view != self.splitDivider && self.splitDivider.superview == self) {
        [super bringSubviewToFront:self.splitDivider];
    }
}

#pragma mark - Global touch observation

/// Expanded window controls shrink back to the small capsule
/// when anything else is touched: the desktop, the dock, another
/// window, this window's own strip. Those touches
/// land all over the host's window, mostly outside this view
/// (which lets them fall through to the desktop), so the observer
/// sits on the window itself: a zero-duration long press that
/// begins the instant a touch lands, cancels nothing, delays
/// nothing, and recognizes with every other gesture, so the
/// touch reaches whatever it was for exactly as if the observer
/// weren't there. Touches inside a guest app never reach this
/// window at all — the guest reports those itself (see
/// DecoratedAppSceneViewController's guest-touch notification).
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.touchObserverWindow == self.window) return;
    if (self.windowLongPressClaim) {
        [self.touchObserverWindow removeGestureRecognizer:self.windowLongPressClaim];
        self.windowLongPressClaim = nil;
    }
    if (self.touchObserver) {
        [self.touchObserverWindow removeGestureRecognizer:self.touchObserver];
        self.touchObserver = nil;
        self.touchObserverWindow = nil;
    }
    if (!self.window) return;
    UILongPressGestureRecognizer *observer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(windowTouchObserved:)];
    observer.minimumPressDuration = 0;
    // No movement limit: the observer also reports the touch
    // ending (below), and a drag or resize travels far past a
    // long press's usual 10 points -- with the limit it failed
    // mid-drag and the end of the drag was never seen here.
    observer.allowableMovement = CGFLOAT_MAX;
    observer.numberOfTouchesRequired = 1;
    observer.cancelsTouchesInView = NO;
    observer.delaysTouchesBegan = NO;
    observer.delaysTouchesEnded = NO;
    observer.delegate = self;
    [self.window addGestureRecognizer:observer];
    self.touchObserver = observer;
    self.touchObserverWindow = self.window;
    // A long press on a floating small window's body is the
    // window's, claimed here in UIKit at the window level:
    // the desktop icon under it carries a SwiftUI context
    // menu, which is hit-tested by touch location and does
    // not see this window standing over it, and gating that
    // menu on published window rects read at body-evaluation
    // time kept missing on device. This claim begins before
    // a context menu's own press does and cancels the touch
    // in the view, so the menu under the window never opens.
    // It receives touches anywhere inside a floating
    // window — body, the whole top strip, the resize
    // corner (shared with the resize grab itself, below,
    // so holding the corner past this claim's 0.32 seconds
    // before moving never cancels the resize) — except the
    // capsule's own ground
    // (shouldReceive below): the capsule keeps its buttons
    // and menu, a maximized or split window is never
    // claimed (the desktop is not under it, and the guest's
    // own long press is its), and touches inside the guest
    // scene go straight to the guest past this window, so a
    // guest long press that reaches the guest is untouched.
    // Excluding the top strip's leading stretch whole left
    // the strip beside the capsule unclaimed, and a press
    // there still reached the icon under the window.
    UILongPressGestureRecognizer *claim = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(windowLongPressClaimed:)];
    claim.minimumPressDuration = 0.32;
    claim.allowableMovement = 10;
    claim.numberOfTouchesRequired = 1;
    claim.cancelsTouchesInView = YES;
    claim.delaysTouchesBegan = NO;
    claim.delegate = self;
    [self.window addGestureRecognizer:claim];
    self.windowLongPressClaim = claim;
}

- (void)windowLongPressClaimed:(UILongPressGestureRecognizer *)claim {
    if (claim.state == UIGestureRecognizerStateBegan) {
        LCNavLogF(@"[LCNav] small window long press claimed in UIKit, desktop menu under it stands down");
    } else if (claim.state == UIGestureRecognizerStateEnded
               || claim.state == UIGestureRecognizerStateCancelled) {
        // The hand that held the window is gone: publish the
        // window rects as they now stand, so the desktop menu
        // gate judges the window's present place, not the one
        // it had when the touch landed. A drag's or resize's
        // own end refresh (Decorated) still runs after this
        // and publishes the settled/snap frame it lands on.
        [MultitaskDockManager.shared publishWindowCoverRectsNow];
    }
}

/// Whether a gesture is a floating window's resize grab: the
/// zero-duration long press on its resize handle. Named by
/// the handle it sits on, read live from the windows in the
/// host, with the handle's class as the fallback for a
/// handle a window has already swapped out from under it.
- (BOOL)isResizeGrabGesture:(UIGestureRecognizer *)gesture {
    if (![gesture isKindOfClass:UILongPressGestureRecognizer.class] || !gesture.view) {
        return NO;
    }
    if ([NSStringFromClass(gesture.view.class) isEqualToString:@"ResizeHandleView"]) {
        return YES;
    }
    for (UIView *subview in self.subviews) {
        DecoratedAppSceneViewController *decoratedVC = LCViewDelegate(subview);
        if ([decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]
            && decoratedVC.resizeHandle == gesture.view) {
            return YES;
        }
    }
    return NO;
}

/// The claim's ground: anywhere inside a visible floating
/// window except the capsule's own hit ground (its frame
/// plus slop, read live from the window's controller), so
/// the top strip's blank ground beside the capsule and
/// the resize corner are claimed like the body, while the
/// buttons and the capsule's menu keep their press. The
/// resize corner stays claimed -- excluding it would reopen
/// the desktop menu under that corner -- and instead the
/// claim shares its hand with the resize grab (below), as
/// it already does with the top strip's drag pan.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (gestureRecognizer != self.windowLongPressClaim) return YES;
    CGPoint point = [touch locationInView:self];
    for (UIView *subview in self.subviews.reverseObjectEnumerator) {
        if (subview.hidden || subview.alpha < 0.01 || !subview.userInteractionEnabled) continue;
        if (!CGRectContainsPoint(subview.frame, point)) continue;
        DecoratedAppSceneViewController *decoratedVC = LCViewDelegate(subview);
        if (![decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]) continue;
        if (decoratedVC.isMaximized || decoratedVC.snapSlot != 0) return NO;
        CGRect capsuleGround = decoratedVC.lc_lightsGroundRect;
        if (!CGRectIsNull(capsuleGround) && CGRectContainsPoint(capsuleGround, point)) return NO;
        return YES;
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    // The claim never shares its hand with another press —
    // sharing it with the desktop menu's press is the leak
    // it exists to stop. The touch observer beside it
    // still sees everything, and a pan still shares, so
    // holding the top strip and then dragging the window
    // keeps working now that the strip's blank ground is
    // claimed too. The one press it does share with is the
    // resize grab, itself a zero-duration long press on the
    // corner: unshared, this claim beginning at 0.32
    // seconds cancelled a resize whose finger had rested on
    // the corner before moving, and the corner then did
    // nothing until the next touch. Sharing it lets both
    // stand -- the claim keeps the desktop menu under the
    // corner down, the grab keeps resizing -- and no other
    // long press (the desktop menu's, a guest's that reaches
    // this window) is let through by it.
    if (gestureRecognizer == self.windowLongPressClaim
        && otherGestureRecognizer != self.touchObserver
        && ![otherGestureRecognizer isKindOfClass:UIPanGestureRecognizer.class]
        && ![self isResizeGrabGesture:otherGestureRecognizer]) {
        return NO;
    }
    return YES;
}

- (void)windowTouchObserved:(UIGestureRecognizer *)observer {
    if (observer.state == UIGestureRecognizerStateEnded
        || observer.state == UIGestureRecognizerStateCancelled
        || observer.state == UIGestureRecognizerStateFailed) {
        // A touch ended -- a window drag or resize among
        // them, which publish nothing while they travel.
        // Publish the rects as they stand at lift-off so the
        // desktop menu gate is fresh for the next press
        // without waiting on it; the drag/resize end refresh
        // in Decorated then publishes the settled frame.
        // Only a change actually publishes (the manager
        // guards), so an ordinary tap costs a comparison.
        [MultitaskDockManager.shared publishWindowCoverRectsNow];
        return;
    }
    if (observer.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [observer locationInView:self];
    // The desktop's menu gate reads the published window
    // rects; publish them as they stand at finger-down, so
    // a long press starting now is gated on the window's
    // current place, not wherever it stood when some
    // earlier path last refreshed them.
    [MultitaskDockManager.shared publishWindowCoverRectsNow];
    [self reportTouchAtPoint:point];
}

/// Tells every window where a touch landed, so expanded controls
/// shrink back to the small capsule. The touch itself is never
/// consumed or moved by this.
- (void)reportTouchAtPoint:(CGPoint)point {
    self.lastTouchPoint = point;
    DecoratedAppSceneViewController *frontmost = [self frontmostWindowVC];
    for (UIView *subview in self.subviews) {
        DecoratedAppSceneViewController *decoratedVC = LCViewDelegate(subview);
        if ([decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]) {
            [decoratedVC hostViewDidReceiveTouchAtPoint:point isFrontmost:decoratedVC == frontmost];
        }
    }
}

/// The frontmost visible app window's controller, if any.
- (DecoratedAppSceneViewController *)frontmostWindowVC {
    for (UIView *subview in self.subviews.reverseObjectEnumerator) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *decoratedVC = LCViewDelegate(subview);
        if ([decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]) {
            return decoratedVC;
        }
    }
    return nil;
}

- (BOOL)handleStatusBarTapAction:(UIAction *)action {
    DecoratedAppSceneViewController *decoratedVC = [self frontmostWindowVC];
    if (!decoratedVC) return NO;
    // In a split the second half can be frontmost while the
    // capsule under the clock belongs to the first half, so
    // that capsule is asked first: a tap on its ground in
    // the band runs its button or expands it, and its menu
    // swallows the tap, before the frontmost half can treat
    // the band as an outside tap shrinking its own controls.
    // A floating window in front keeps the tap for itself —
    // the covered split window must not answer through it.
    if (decoratedVC.snapSlot == 2 && !decoratedVC.isMaximized) {
        for (UIView *subview in self.subviews.reverseObjectEnumerator) {
            if (subview.hidden || subview.alpha < 0.1) continue;
            DecoratedAppSceneViewController *candidate = LCViewDelegate(subview);
            if ([candidate isKindOfClass:DecoratedAppSceneViewController.class]
                && candidate != decoratedVC
                && (candidate.isMaximized || candidate.snapSlot == 1)) {
                if ([candidate handleStatusBarTapAction:action]) {
                    return YES;
                }
                break;
            }
        }
    }
    // The frontmost window then answers for itself: full
    // screen or in the first half, only a tap on its
    // capsule's own ground inside the band (or its menu)
    // claims the tap, and the clock neither expands nor
    // shrinks its controls; floating or in the second half,
    // the band is outside its capsule and expanded controls
    // shrink for it (see Decorated).
    if ([decoratedVC handleStatusBarTapAction:action]) {
        return YES;
    }
    // shouldForwardTapAction goes NO whenever a touch hit-tests
    // to this host view itself — which a touch on a full-screen
    // guest does, since scene touches go straight to the guest
    // past the host. Gating on it would swallow the status bar
    // tap of a window that opened maximized (its first touches
    // are all on the guest), while a window maximized by hand
    // had just been touched on its capsule and still forwarded.
    // A window filling the screen or a half of it always
    // answers the status bar — the band stands over its guest,
    // clock included — so the gate only keeps a status bar tap
    // meant for the desktop from scrolling a floating small
    // window's guest to the top. Whatever neither window
    // claimed as capsule ground is the frontmost guest's
    // scroll-to-top, as in a plain full-screen app, and the
    // controls neither expand nor shrink for it.
    if (!self.shouldForwardTapAction && !decoratedVC.isMaximized && decoratedVC.snapSlot == 0) return NO;
    [decoratedVC.appSceneVC handleStatusBarTapAction:action];
    return YES;
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView* hitView = [super hitTest:point withEvent:event];
    if (hitView == self) {
        // Nobody claimed it -- but a point over a visible
        // window is that window's ground, never the
        // desktop's: a long press there used to fall
        // through to an icon's menu under the small
        // window. Only ground no window covers is let
        // through to the desktop.
        hitView = nil;
        for (UIView *windowView in [self.subviews reverseObjectEnumerator]) {
            if (!windowView.hidden && windowView.alpha >= 0.01
                && windowView.userInteractionEnabled
                && CGRectContainsPoint(windowView.frame, point)) {
                hitView = windowView;
                break;
            }
        }
        self.shouldForwardTapAction = hitView != nil;
    } else {
        self.shouldForwardTapAction = YES;
    }
    // Report the touch here too, as before: this is the path that
    // sees the windows themselves even if the window-level
    // observer is ever not installed. One touch
    // reported twice is harmless — the windows guard against
    // undoing the transition it just caused.
    if (event && event.type == UIEventTypeTouches) {
        [self reportTouchAtPoint:point];
    }
    return hitView;
}

#pragma mark - Split divider

- (BOOL)splitStacksVertically {
    return self.bounds.size.height >= self.bounds.size.width;
}

- (CGRect)splitDividerFrame {
    CGFloat gap = DecoratedAppSceneViewController.splitGap;
    CGFloat thickness = gap + LCSplitDividerOverlap * 2;
    // The same clamp the windows' frames use, so the pill stays in
    // the gap after a rotation into a shorter split.
    CGFloat length = [self splitStacksVertically] ? self.bounds.size.height : self.bounds.size.width;
    CGFloat minimum = length > 0 ? MIN(0.45, (160 + gap / 2) / length) : 0.5;
    CGFloat ratio = MAX(minimum, MIN(1 - minimum, DecoratedAppSceneViewController.splitRatio));
    if ([self splitStacksVertically]) {
        CGFloat split = round(self.bounds.size.height * ratio);
        return CGRectMake(self.bounds.origin.x, self.bounds.origin.y + split - thickness / 2,
                          self.bounds.size.width, thickness);
    }
    CGFloat split = round(self.bounds.size.width * ratio);
    return CGRectMake(self.bounds.origin.x + split - thickness / 2, self.bounds.origin.y,
                      thickness, self.bounds.size.height);
}

/// Shows the divider only while a window shows in each half, over
/// both of them, at the split's current share, with the black
/// backdrop behind the pair so the gap between the halves never
/// shows the desktop. The halves fill the whole screen either
/// way; the divider sits in the narrow gap between them and
/// reaches a little into each window around its pill. While one
/// half waits with the app picker there is no pair, no divider
/// and no backdrop: the picker shows as it did.
- (void)refreshSplitDivider {
    [self refreshSplitDividerAnimated:NO];
}

/// The visible windows filling the two halves, lower one first in
/// the host's order, or nil unless both halves are filled.
- (NSArray<UIView *> *)splitPairWindowViews {
    UIView *first = nil;
    UIView *second = nil;
    for (UIView *subview in self.subviews) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *window = LCViewDelegate(subview);
        if (![window isKindOfClass:DecoratedAppSceneViewController.class] || window.isMaximized) continue;
        if (window.snapSlot == 1) first = subview;
        if (window.snapSlot == 2) second = subview;
    }
    if (!first || !second) return nil;
    return [self.subviews indexOfObject:first] < [self.subviews indexOfObject:second]
        ? @[first, second] : @[second, first];
}

/// Puts the black backdrop behind the pair, or takes it away
/// when the pair is gone. Under the lower of the two windows, so
/// it covers the desktop and anything under them without ever
/// covering a half; it takes no touches, so the gap still falls
/// through to the host as it did.
- (void)refreshSplitBackdropForPair:(NSArray<UIView *> *)pair {
    if (!pair) {
        UIView *backdrop = self.splitBackdrop;
        if (backdrop.superview) {
            [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                backdrop.alpha = 0;
            } completion:^(BOOL finished) {
                if (backdrop.alpha == 0) {
                    [backdrop removeFromSuperview];
                }
            }];
        }
        return;
    }
    if (!self.splitBackdrop) {
        UIView *backdrop = [[UIView alloc] initWithFrame:self.bounds];
        backdrop.backgroundColor = UIColor.blackColor;
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        backdrop.userInteractionEnabled = NO;
        backdrop.alpha = 0;
        self.splitBackdrop = backdrop;
    }
    UIView *backdrop = self.splitBackdrop;
    if (!CGRectEqualToRect(backdrop.frame, self.bounds)) {
        backdrop.frame = self.bounds;
    }
    // Below the lower half — and below every other window
    // too, whichever order they opened in: the black
    // covers the desktop behind the pair, never a guest.
    // A window opened while a pair stands (maximized over
    // it, say) must not end up under a backdrop that was
    // re-inserted for the pair afterwards.
    UIView *lower = pair.firstObject;
    NSUInteger lowerIndex = MIN([self.subviews indexOfObject:lower], self.subviews.count);
    for (NSUInteger index = 0; index < lowerIndex; index++) {
        UIView *subview = self.subviews[index];
        DecoratedAppSceneViewController *window = LCViewDelegate(subview);
        if ([window isKindOfClass:DecoratedAppSceneViewController.class]) {
            lower = subview;
            lowerIndex = index;
            break;
        }
    }
    if (backdrop.superview != self
        || [self.subviews indexOfObject:backdrop] > [self.subviews indexOfObject:lower]) {
        [backdrop removeFromSuperview];
        [self insertSubview:backdrop belowSubview:lower];
    }
    if (backdrop.alpha != 1) {
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            backdrop.alpha = 1;
        } completion:nil];
    }
}

- (void)refreshSplitDividerAnimated:(BOOL)animated {
    if (self.isRefreshingDivider) return;
    NSArray<UIView *> *pair = [self splitPairWindowViews];
    // No pair, no divider, no backdrop: nothing to do.
    // layoutSubviews calls this on every pass, and a
    // single window opening must not churn animations
    // in the host while its entrance runs.
    if (!pair && !self.splitDivider.superview && !self.splitBackdrop.superview) return;
    self.isRefreshingDivider = YES;
    [self refreshSplitBackdropForPair:pair];
    if (!pair) {
        LCSplitDividerView *divider = self.splitDivider;
        if (divider.superview) {
            [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
                divider.alpha = 0;
            } completion:^(BOOL finished) {
                if (divider.alpha == 0) {
                    [divider removeFromSuperview];
                }
            }];
        }
        self.isRefreshingDivider = NO;
        return;
    }
    if (!self.splitDivider) {
        LCSplitDividerView *divider = [[LCSplitDividerView alloc] initWithFrame:CGRectZero];
        divider.delegate = self;
        divider.gapWidth = DecoratedAppSceneViewController.splitGap;
        self.splitDivider = divider;
    }
    LCSplitDividerView *divider = self.splitDivider;
    divider.stacksVertically = [self splitStacksVertically];
    CGRect dividerFrame = [self splitDividerFrame];
    if (animated && divider.superview == self && !CGRectEqualToRect(divider.frame, dividerFrame)) {
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
            divider.frame = dividerFrame;
        } completion:nil];
    } else if (!CGRectEqualToRect(divider.frame, dividerFrame)) {
        divider.frame = dividerFrame;
    }
    if (divider.superview != self) {
        [divider removeFromSuperview];
        divider.alpha = 0;
        [self addSubview:divider];
    } else if (self.subviews.lastObject != divider) {
        [super bringSubviewToFront:divider];
    }
    // Only while it is actually fading in: refresh runs on
    // every layout pass, and restarting this animation on
    // a divider already at full alpha churned the host
    // while a window dragged toward the lower half.
    if (divider.alpha < 1) {
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
            divider.alpha = 1;
        } completion:nil];
    }
    self.isRefreshingDivider = NO;
}

- (void)splitDividerDidBeginMoving:(LCSplitDividerView *)divider {
    self.splitRatioAtDragStart = DecoratedAppSceneViewController.splitRatio;
    if (!self.splitSelectionFeedback) {
        self.splitSelectionFeedback = [UISelectionFeedbackGenerator new];
    }
    [self.splitSelectionFeedback prepare];
}

/// Dragging the pill resizes both halves with the finger, between
/// the least room a half gets on either side.
- (void)splitDivider:(LCSplitDividerView *)divider didMoveBy:(CGFloat)delta {
    CGFloat length = [self splitStacksVertically] ? self.bounds.size.height : self.bounds.size.width;
    if (length <= 0) return;
    CGFloat previous = DecoratedAppSceneViewController.splitRatio;
    [DecoratedAppSceneViewController setSplitRatio:self.splitRatioAtDragStart + delta / length
                                      inHostView:self animated:NO updateInsets:NO];
    // A tick as the divider passes the middle.
    CGFloat ratio = DecoratedAppSceneViewController.splitRatio;
    if ((previous - 0.5) * (ratio - 0.5) < 0) {
        [self.splitSelectionFeedback selectionChanged];
    }
}

- (void)splitDividerDidEndMoving:(LCSplitDividerView *)divider {
    CGFloat ratio = DecoratedAppSceneViewController.splitRatio;
    for (size_t i = 0; i < sizeof(LCSplitDetents) / sizeof(LCSplitDetents[0]); i++) {
        if (fabs(ratio - LCSplitDetents[i]) < LCSplitDetentReach) {
            ratio = LCSplitDetents[i];
            break;
        }
    }
    // Settle on the detent, and tell the guests their safe areas
    // now the frames are final.
    [DecoratedAppSceneViewController setSplitRatio:ratio inHostView:self animated:YES updateInsets:YES];
}

/// A double tap on the pill swaps the two apps between the halves.
- (void)splitDividerDidDoubleTap:(LCSplitDividerView *)divider {
    [DecoratedAppSceneViewController swapSplitWindowsInHostView:self];
}

- (void)splitDivider:(LCSplitDividerView *)divider adjustGrowingFirst:(BOOL)growsFirst {
    CGFloat ratio = DecoratedAppSceneViewController.splitRatio + (growsFirst ? 0.1 : -0.1);
    [DecoratedAppSceneViewController setSplitRatio:ratio inHostView:self animated:YES updateInsets:YES];
}
@end
