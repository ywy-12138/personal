//
//  VirtualWindowsHostView.m
//  LiveContainer
//
//  Created by Duy Tran on 22/2/26.
//
#import "DecoratedAppSceneViewController.h"
#import "VirtualWindowsHostView.h"
#import "UIKitPrivate+MultitaskSupport.h"
#import "../LiveContainerSwiftUI/Utilities/LCUtils.h"

/// How far the divider's view reaches into the windows on either
/// side of the gap, for touches around its pill.
static const CGFloat LCSplitDividerOverlap = 12;
/// The pill's length and thickness, as Ncontainer draws it.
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
/// top strips. Adapted from Ncontainer's LCSplitDividerView.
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
    // Refreshed on every divider pass, dragged or not: the
    // same standing asks for no new layout.
    if (_stacksVertically == stacksVertically) return;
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
    if (_isMoving == moving) return;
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
@property(nonatomic) LCSplitDividerView *splitDivider;
/// The black behind a split screen's two windows, as Ncontainer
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
@property(nonatomic) BOOL isRefreshingDivider;
/// The bounds the divider was last refreshed for from
/// layoutSubviews, so a layout pass at the same size
/// (safe-area changes, a subview coming forward) does
/// not re-run the refresh. Pair changes refresh
/// explicitly at the state change, never through layout.
@property(nonatomic) CGRect lastDividerLayoutBounds;
/// The touch last reported from hitTest, by the event's own
/// stamp and point: one touch is hit-tested several times
/// on its way in, and each look re-reported it whole.
@property(nonatomic) NSTimeInterval lastTouchReportTime;
@property(nonatomic) CGPoint lastTouchReportPoint;
// Declared so call sites above the definitions see prototypes.
- (void)windowTouchObserved:(UIGestureRecognizer *)observer;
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
    // Mid-rotation the split windows' alongside block
    // refreshes the divider on the turn's curve; writing
    // the turned frame here landed it instantly while
    // the halves were still turning.
    if (self.lcRotationTransitionInFlight) return;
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
/// nothing, and recognizes alongside every other gesture, so the
/// touch reaches whatever it was for exactly as if the observer
/// weren't there. Touches inside a guest app never reach this
/// window at all — the guest reports those itself (see
/// DecoratedAppSceneViewController's guest-touch notification).
- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.touchObserverWindow == self.window) return;
    if (self.touchObserver) {
        [self.touchObserverWindow removeGestureRecognizer:self.touchObserver];
        self.touchObserver = nil;
        self.touchObserverWindow = nil;
    }
    if (!self.window) return;
    UILongPressGestureRecognizer *observer = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(windowTouchObserved:)];
    observer.minimumPressDuration = 0;
    observer.numberOfTouchesRequired = 1;
    observer.cancelsTouchesInView = NO;
    observer.delaysTouchesBegan = NO;
    observer.delaysTouchesEnded = NO;
    observer.delegate = self;
    [self.window addGestureRecognizer:observer];
    self.touchObserver = observer;
    self.touchObserverWindow = self.window;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)otherGestureRecognizer {
    return YES;
}

- (void)windowTouchObserved:(UIGestureRecognizer *)observer {
    if (observer.state != UIGestureRecognizerStateBegan) return;
    CGPoint point = [observer locationInView:self];
    [self reportTouchAtPoint:point];
}

/// Tells every window where a touch landed, so expanded controls
/// shrink back to the small capsule. The touch itself is never
/// consumed or moved by this.
- (void)reportTouchAtPoint:(CGPoint)point {
    // Only an expanded capsule answers a touch report, so
    // with none expanded there is no frontmost to work out
    // and no window to tell.
    BOOL anyExpanded = NO;
    for (UIView *subview in self.subviews) {
        DecoratedAppSceneViewController *decoratedVC = (id)subview.lc_windowController;
        if ([decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]
            && decoratedVC.lightsExpanded) {
            anyExpanded = YES;
            break;
        }
    }
    if (!anyExpanded) return;
    DecoratedAppSceneViewController *frontmost = [self frontmostWindowVC];
    for (UIView *subview in self.subviews) {
        DecoratedAppSceneViewController *decoratedVC = (id)subview.lc_windowController;
        if ([decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]) {
            [decoratedVC hostViewDidReceiveTouchAtPoint:point isFrontmost:decoratedVC == frontmost];
        }
    }
}

/// The frontmost visible app window's controller, if any.
- (DecoratedAppSceneViewController *)frontmostWindowVC {
    for (UIView *subview in self.subviews.reverseObjectEnumerator) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *decoratedVC = (id)subview.lc_windowController;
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
            DecoratedAppSceneViewController *candidate = (id)subview.lc_windowController;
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
            // Only a decorated window claims ground, only
            // while it plainly stands (a window fading out
            // to the dock, model alpha already 0, gives the
            // desktop under it back at once, as moveWindow:
            // refuses to grab it), and only the ground the
            // window itself claims: its own pointInside, in
            // its own coordinates, so a transform the drag
            // or an entrance has on it is answered for
            // exactly, where its frame under a transform is
            // only a bounding box.
            DecoratedAppSceneViewController *decoratedVC = (id)windowView.lc_windowController;
            if (![decoratedVC isKindOfClass:DecoratedAppSceneViewController.class]) continue;
            if (!windowView.hidden && windowView.alpha >= 0.99
                && windowView.userInteractionEnabled
                && [windowView pointInside:[self convertPoint:point toView:windowView]
                                 withEvent:event]) {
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
    if (event && event.type == UIEventTypeTouches
        && (event.timestamp != self.lastTouchReportTime
            || !CGPointEqualToPoint(point, self.lastTouchReportPoint))) {
        self.lastTouchReportTime = event.timestamp;
        self.lastTouchReportPoint = point;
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
        DecoratedAppSceneViewController *window = (id)subview.lc_windowController;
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
        // Model alpha already 0 is a fade already running
        // (or landed): asking again only restarted it.
        if (backdrop.superview && backdrop.alpha != 0) {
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
        DecoratedAppSceneViewController *window = (id)subview.lc_windowController;
        if ([window isKindOfClass:DecoratedAppSceneViewController.class]) {
            lower = subview;
            lowerIndex = index;
            break;
        }
    }
    NSUInteger backdropIndex = [self.subviews indexOfObject:backdrop];
    if (backdrop.superview != self
        || backdropIndex > lowerIndex) {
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
    // Already standing whole -- divider in place at the
    // split's share, backdrop behind the pair at full
    // alpha: the layout passes of a divider drag, a snap
    // and a rotation each re-asked this several times a
    // frame, and every ask re-scanned the host and
    // re-wrote the same order. An animated ask still runs:
    // its frame may be travelling to the share.
    if (pair && !animated
        && self.splitDivider.superview == self
        && self.subviews.lastObject == self.splitDivider
        && self.splitDivider.stacksVertically == [self splitStacksVertically]
        && CGRectEqualToRect(self.splitDivider.frame, [self splitDividerFrame])
        && self.splitDivider.alpha == 1
        && self.splitBackdrop.superview == self
        && CGRectEqualToRect(self.splitBackdrop.frame, self.bounds)
        && self.splitBackdrop.alpha == 1) {
        // And no window under the backdrop: it stands
        // below the lowest window, never over a guest
        // that opened under the pair.
        BOOL windowUnderBackdrop = NO;
        for (UIView *subview in self.subviews) {
            if (subview == self.splitBackdrop) break;
            if (subview.lc_windowController) {
                windowUnderBackdrop = YES;
                break;
            }
        }
        if (!windowUnderBackdrop) return;
    }
    self.isRefreshingDivider = YES;
    [self refreshSplitBackdropForPair:pair];
    if (!pair) {
        LCSplitDividerView *divider = self.splitDivider;
        if (divider.superview && divider.alpha != 0) {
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
