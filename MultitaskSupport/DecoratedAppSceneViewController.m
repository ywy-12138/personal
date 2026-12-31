#import "DecoratedAppSceneViewController+Internal.h"

CGFloat LCSplitRatio = 0.5;

/// A window's outer view. Beyond UIStackView's job it owns
/// the window's chrome ground, as Ncontainer's window view
/// owns its strip and capsule: the drag strip along the top
/// edge, the traffic-light capsule floating over its leading
/// end, and the resize handle's reach past the bottom-right
/// corner. All three are this view's own subviews, above the
/// guest scene, and hit-testing here hands a touch on any of
/// them to that subview itself -- never past the window to
/// the desktop underneath, whose icons are a sibling subtree
/// below the window host and are only ever offered a touch
/// whose hit view stands in their own chain. The capsule's
/// ground reaches past the window's own bounds (its slop
/// crosses the leading and top edges), so `pointInside`
/// claims that ground for the window too: without it the
/// host's hit test never descended into the window for a
/// finger on the capsule's outer slop, and the desktop icon
/// under that sliver took the long press whole. Nowhere
/// while a piece of chrome doesn't show: full screen there
/// is no strip, and a tucked window's capsule and strip are
/// hidden with it.
@implementation LCWindowView
/// A piece of chrome that can take a touch right now: in
/// this window, showing, and taking touches. The scrim is
/// asked the same way, so a faded-out scrim never routes.
- (BOOL)lc_chromeViewCanTakeTouch:(UIView *)view {
    return view && view.superview == self && !view.hidden
        && view.alpha >= 0.01 && view.userInteractionEnabled;
}

- (CGRect)resizeGrabArea {
    UIView *handle = self.resizeHandle;
    if (![self lc_chromeViewCanTakeTouch:handle]) {
        return CGRectNull;
    }
    CGRect area = handle.frame;
    area.size.width += LCResizeHandleOuterSlop;
    area.size.height += LCResizeHandleOuterSlop;
    return area;
}

/// The capsule's whole ground, slop included, in this
/// view's coordinates: the capsule's own `pointInside`
/// decides, so the ground claimed here and the ground the
/// capsule routes to its buttons can never drift apart.
- (BOOL)lc_pointInCapsuleGround:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *lights = self.lightsView;
    if (![self lc_chromeViewCanTakeTouch:lights]) return NO;
    return [lights pointInside:[self convertPoint:point toView:lights]
                     withEvent:event];
}

- (BOOL)lc_pointInTopStrip:(CGPoint)point {
    UIView *strip = self.topStripView;
    return [self lc_chromeViewCanTakeTouch:strip]
        && CGRectContainsPoint(strip.frame, point);
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return [super pointInside:point withEvent:event]
        || CGRectContainsPoint([self resizeGrabArea], point)
        || [self lc_pointInCapsuleGround:point withEvent:event]
        || [self lc_pointInTopStrip:point];
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled) {
        return nil;
    }
    // The window's chrome first, in the order the hierarchy
    // itself stacks it -- resize handle, capsule, scrim,
    // strip -- so a touch on the strip or the capsule is
    // this window's by construction and no recognizer
    // outside the window is ever offered it. The capsule
    // routes its own ground (nearest button expanded, the
    // capsule whole closed); the strip takes its touch
    // itself, where its pan begins once the finger travels.
    if (CGRectContainsPoint([self resizeGrabArea], point)) {
        return self.resizeHandle;
    }
    if ([self lc_pointInCapsuleGround:point withEvent:event]) {
        UIView *lights = self.lightsView;
        return [lights hitTest:[self convertPoint:point toView:lights]
                     withEvent:event] ?: lights;
    }
    UIView *scrim = self.tapOutsideScrim;
    if ([self lc_chromeViewCanTakeTouch:scrim]
        && CGRectContainsPoint(scrim.frame, point)) {
        return scrim;
    }
    if ([self lc_pointInTopStrip:point]) {
        return self.topStripView;
    }
    // The edge sensors next, under the chrome as they stand
    // in the hierarchy and before the scene: each strip's
    // own pointInside decides its ground, the left one's
    // gate included, so a declined left edge falls through
    // to the guest untouched and a claimed one is the
    // strip's by construction, never the desktop's.
    UIView *leftStrip = self.leftStrip;
    if ([self lc_chromeViewCanTakeTouch:leftStrip]
        && [leftStrip pointInside:[self convertPoint:point toView:leftStrip]
                        withEvent:event]) {
        return leftStrip;
    }
    UIView *rightStrip = self.rightStrip;
    if ([self lc_chromeViewCanTakeTouch:rightStrip]
        && [rightStrip pointInside:[self convertPoint:point toView:rightStrip]
                         withEvent:event]) {
        return rightStrip;
    }
    UIView *hit = [super hitTest:point withEvent:event];
    // Nobody inside claimed it (the guest scene defers its
    // touches past host hit-testing): the window itself
    // claims its own ground, so a long press in a small
    // window cannot fall through to a desktop icon's menu
    // underneath. Outside the window nothing changes.
    if (!hit && CGRectContainsPoint(self.bounds, point)) {
        return self;
    }
    return hit;
}
@end

/// The green dot's glyph, iPadOS's own: two small triangles
/// on the top-left / bottom-right diagonal, never the mouse
/// arrows of `arrow.up.left.and.arrow.down.right`. Outward
/// (a small or split window, whose green tap fills the
/// screen) the points face their corners; inward (already
/// full screen, whose green tap puts the window back) they
/// face the centre -- the glyph says what the tap will do,
/// as the system's does. Drawn once per direction into a
/// template image, so the dot's existing tint colours it,
/// no asset ships, and nothing redraws per layout: two
/// 10pt images for the process's life.
UIImage *LCTrafficGreenGlyph(BOOL inward) {
    static UIImage *outwardImage;
    static UIImage *inwardImage;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // One triangle in a 10x10 box, then its half-turn.
        // Outward the top-left point sits at its corner with
        // the base toward the centre; inward the point sits
        // near the centre with the base toward the corner.
        // The diagonal gap between the pair is the look, so
        // neither triangle crosses the middle.
        UIImage *(^draw)(CGPoint, CGPoint, CGPoint) = ^UIImage *(CGPoint apex, CGPoint a, CGPoint b) {
            UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat preferredFormat];
            format.opaque = NO;
            UIGraphicsImageRenderer *renderer =
                [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(10, 10) format:format];
            UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
                (void)context;
                [[UIColor blackColor] setFill];
                [[UIColor blackColor] setStroke];
                for (NSInteger half = 0; half < 2; half++) {
                    // The second triangle is the first turned
                    // half a turn about the centre, so the
                    // pair can never drift out of symmetry.
                    CGPoint p[3] = {apex, a, b};
                    if (half) {
                        for (NSInteger i = 0; i < 3; i++) {
                            p[i] = CGPointMake(10 - p[i].x, 10 - p[i].y);
                        }
                    }
                    UIBezierPath *triangle = [UIBezierPath bezierPath];
                    [triangle moveToPoint:p[0]];
                    [triangle addLineToPoint:p[1]];
                    [triangle addLineToPoint:p[2]];
                    [triangle closePath];
                    // A hair of round-joined stroke over the
                    // fill: the system's corners are soft, and
                    // a knife point at this size reads as a
                    // splinter, not a glyph.
                    triangle.lineWidth = 1.1;
                    triangle.lineJoinStyle = kCGLineJoinRound;
                    [triangle fill];
                    [triangle stroke];
                }
            }];
            return [image imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
        };
        outwardImage = draw(CGPointMake(1.0, 1.0), CGPointMake(4.7, 1.7), CGPointMake(1.7, 4.7));
        inwardImage = draw(CGPointMake(4.2, 4.2), CGPointMake(3.5, 0.9), CGPointMake(0.9, 3.5));
    });
    return inward ? inwardImage : outwardImage;
}

/// One traffic-light button. Its frame is already wider than
/// its dot; pointInside reaches further still, so a touch the
/// capsule routed here from its slop still counts as inside
/// for touch-up-inside instead of ending as touch-up-outside
/// and firing nothing.
@implementation LCTrafficLightButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGFloat rightSlop = self.rightSlop > 0 ? self.rightSlop : LCLightsExpandedSlopX;
    CGRect area = CGRectMake(-LCLightsExpandedSlopX, -LCLightsExpandedSlopY,
                             self.bounds.size.width + LCLightsExpandedSlopX + rightSlop,
                             self.bounds.size.height + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
    return CGRectContainsPoint(area, point);
}
@end

/// The traffic-light capsule's container. The dots are small and
/// close together, so it takes touches a little past its edges, and
/// while expanded gives a touch to the nearest button rather than
/// leaving each button only its own small square (as Ncontainer's
/// capsule does). While closed the buttons are disabled and the
/// capsule as a whole takes the tap that expands it.
@implementation LCTrafficLightsView
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    CGRect area = self.expanded
        ? CGRectMake(-LCLightsExpandedSlopX, -LCLightsExpandedSlopY,
                     self.bounds.size.width + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                     self.bounds.size.height + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom)
        : CGRectInset(self.bounds, -12, -12);
    return CGRectContainsPoint(area, point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.expanded || self.hidden || self.alpha < 0.01 || !self.userInteractionEnabled
        || ![self pointInside:point withEvent:event]) {
        return [super hitTest:point withEvent:event];
    }
    // Nearest by where the buttons are drawn, not where their
    // model frames already are: expanding is a 0.45s spring,
    // and the green dot travels furthest in it (about 19
    // points right from the closed capsule, against red's 9
    // left), so a tap on the still-moving green dot used to
    // land on yellow's model centre. The point arrives in
    // model coordinates; shift it by the capsule's own
    // presentation offset to compare like with like.
    CGPoint visualPoint = point;
    CALayer *capsulePresentation = self.layer.presentationLayer;
    if (capsulePresentation) {
        visualPoint.x += self.frame.origin.x - capsulePresentation.frame.origin.x;
        visualPoint.y += self.frame.origin.y - capsulePresentation.frame.origin.y;
    }
    UIButton *nearest = nil;
    CGFloat nearestDistance = CGFLOAT_MAX;
    for (UIButton *button in self.buttons) {
        CALayer *presentation = button.layer.presentationLayer;
        CGPoint center = presentation
            ? CGPointMake(CGRectGetMidX(presentation.frame), CGRectGetMidY(presentation.frame))
            : button.center;
        CGFloat distance = hypot(visualPoint.x - center.x, visualPoint.y - center.y);
        if (distance < nearestDistance) {
            nearestDistance = distance;
            nearest = button;
        }
    }
    return nearest ?: [super hitTest:point withEvent:event];
}
@end

/// The capsule's menu, in every window state: a system
/// control menu, which has no lifted copy for the system to
/// move. It began as the top safe-area band's path alone and,
/// once it read right there on device, took over the small
/// window and the bottom half too, so one press, one lift and
/// one menu serve the capsule wherever it stands.
///
/// Why no plain UIContextMenuInteraction anywhere: full screen
/// (the top split half, a small window dragged to the very
/// top) the capsule deliberately stands in the unsafe band,
/// and a plain interaction lays its lifted copy out inside
/// the safe area with padding of its own, so the copy and the
/// menu under it dropped a status bar's worth on the long
/// press; a bottom half or a low small window is relocated
/// the other way, up, so its menu fits under the copy. That
/// layout has no public opt-out, and cancelling the clamp
/// after the fact was tried three ways and on device the menu
/// went down and then up every time: a correction sampled or
/// installed against an animation the system owns is only as
/// exact as the frame it lands in, and that frame is not ours
/// to know.
///
/// UIKit's own contract for UIControl menus is that they do
/// not display previews: the same UIMenu -- title, actions,
/// the scale slider's custom element -- is presented as this
/// button's primary action, anchored to the button's rect,
/// and the capsule itself is never copied or relaid out by
/// the system. What a control menu is missing against a
/// plain interaction -- the capsule growing under the finger,
/// and a menu clear of the buttons -- is put back on our side
/// of the presentation, where the geometry is ours to know
/// before the first frame: the real capsule swells and
/// rebounds about its own centre with a shadow as the press
/// lands (see liftLightsCapsuleForMenu), and this button is
/// not the capsule's frame. Standing over the capsule it was
/// measured on device to let the menu cover part of the
/// buttons -- a control menu in the current system morphs out
/// of its control rather than hanging wholly beside it. So
/// the anchor is a thin clear strip wholly clear of the grown
/// capsule, on the side the menu fits (see
/// lightsCapsuleLongPressed:): under it where the menu fits
/// below, over it where it only fits above, the larger room
/// where it fits neither and the system scrolls it. Which
/// side is ours to pick only by where the strip stands --
/// UIKit has no public say in a control menu's direction --
/// so the strip is sorted from the menu's own estimated
/// height against the safe area on both sides, never from the
/// capsule's half of the screen alone. The menu's own rect is
/// still the system's to place, placed before it is shown,
/// so whatever place it gets is the place its first frame
/// already stands in; sideways it likewise keeps itself on
/// screen, and the strip is clamped on screen to begin with.
/// The button is clear, draws nothing, takes no touches and
/// exists only while its menu is up. A hand-drawn menu was
/// the alternative and the worse one: the glass, the rows,
/// the slider's presentation and the dismissal would all be
/// ours to keep matching the system's.
///
/// The trade, accepted on device in the band first: the lift
/// is our keyframes on the real capsule rather than the
/// system's platter, there is no dimming behind the menu (a
/// dim of ours could only cover this window, a bright-edged
/// rectangle in a split half or a small window, for a look
/// the grown capsule and the glass menu already carry), and
/// the finger that long-pressed cannot slide into the menu to
/// pick, since its touch was the capsule's -- it lifts and
/// taps, as with any button's menu. Nothing runs per frame
/// and nothing is resident between menus; one clear button
/// and the system's own presentation are the whole cost.
///
/// UIControl is its own interaction's delegate, and its
/// contract is that subclasses override the display callbacks
/// and call super, which is how the window learns this menu
/// came up and went away, so the controls are held for
/// exactly the menu's life.
@implementation LCLightsMenuButton
- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willDisplayMenuForConfiguration:configuration animator:animator];
    if (self.menuWillDisplay) self.menuWillDisplay();
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    [super contextMenuInteraction:interaction willEndForConfiguration:configuration animator:animator];
    if (self.menuWillEnd) self.menuWillEnd(animator);
}
@end


/// The one window whose zoom presentation is up. While it is, that window is
/// a child of the snapshot controller, not of the Home Screen, so scanning
/// the window host alone cannot find it (another app opening, a split
/// partner, a picker pick). Weak: a closed window drops out by itself.
__weak DecoratedAppSceneViewController *LCZoomPresentedWindow;

@implementation DecoratedAppSceneViewController

/// Every window on the stage: the host's, plus the zoom-presented one while
/// the snapshot controller holds it.
+ (NSArray<DecoratedAppSceneViewController *> *)lc_allWindows {
    NSMutableArray<DecoratedAppSceneViewController *> *windows = [NSMutableArray array];
    for (UIView *subview in [MultitaskDockManager shared].windowHostingView.subviews) {
        DecoratedAppSceneViewController *vc = (id)subview.lc_windowController;
        if ([vc isKindOfClass:DecoratedAppSceneViewController.class]) [windows addObject:vc];
    }
    if (LCZoomPresentedWindow && ![windows containsObject:LCZoomPresentedWindow]) {
        [windows addObject:LCZoomPresentedWindow];
    }
    return windows;
}

+ (DecoratedAppSceneViewController *)lc_zoomPresentedWindow {
    DecoratedAppSceneViewController *window = LCZoomPresentedWindow;
    return window.zoomSnapshotVC ? window : nil;
}
- (instancetype)initWindowName:(NSString*)windowName bundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID rootVC:(UIViewController*)rootVC {
    self = [super initWithNibName:nil bundle:nil];
    self.view = [[LCWindowView alloc] initWithFrame:self.view.frame];
    [self.view lc_registerWindowController:self];
    // Containment in its legal order from the window's first moment:
    // child first, then its view into that parent's hierarchy (the
    // host is the root's own subview), then didMove. The view used to
    // land in the host before the window had a parent at all, which
    // UIKit tolerates here and throws over elsewhere.
    if (rootVC) [rootVC addChildViewController:self];
    [MultitaskDockManager.shared.windowHostingView addSubview:self.view];
    if (rootVC) [self didMoveToParentViewController:rootVC];

    _dataUUID = dataUUID;
    _scaleRatio = 1.0;
    // A one-shot override from a "launch in a small window"
    // menu action wins over the global default below and is
    // consumed here. It carries a timestamp and expires after
    // 30 seconds: a launch that never creates a window (the app
    // was already on stage and only came to the front) leaves it
    // behind, and a stale override must not leak into a later,
    // unrelated launch.
    NSNumber *maximizedOverride = [NSUserDefaults.lcUserDefaults objectForKey:@"LCNextLaunchMaximizedOverride"];
    NSTimeInterval overrideAge = NSDate.timeIntervalSinceReferenceDate - [NSUserDefaults.lcUserDefaults doubleForKey:@"LCNextLaunchMaximizedOverrideStamp"];
    if (maximizedOverride != nil && overrideAge < 30) {
        _isMaximized = maximizedOverride.boolValue;
    } else {
        _isMaximized = [NSUserDefaults.lcUserDefaults boolForKey:@"LCLaunchMultitaskMaximized"];
    }
    if (maximizedOverride != nil) {
        [NSUserDefaults.lcUserDefaults removeObjectForKey:@"LCNextLaunchMaximizedOverride"];
        [NSUserDefaults.lcUserDefaults removeObjectForKey:@"LCNextLaunchMaximizedOverrideStamp"];
    }
    // Picked in the split-screen picker: this window opens in the
    // half that was waiting for it, whatever the defaults say.
    NSInteger pendingSplitSlot = [MultitaskManager consumePendingSplitSlot];
    if (pendingSplitSlot == 1 || pendingSplitSlot == 2) {
        _snapSlot = pendingSplitSlot;
        _isMaximized = NO;
        _isOpeningIntoSplitSlot = YES;
    }
    [self listenForGuestTouches];
    // A fresh window stands in the foreground: any minimized
    // word a previous life of this container left standing is
    // cleared before the guest spawns, so it never starts
    // paused. Small and maximized alike -- the word may stand
    // only over a maximized window that has left.
    [self lc_signalGuestMinimized:NO];
    _appSceneVC = [[AppSceneViewController alloc] initWithBundleId:bundleId dataUUID:dataUUID delegate:self];
    self.title = windowName;
    [self setupDecoratedView];

    [MultitaskDockManager.shared addRunningApp:windowName appUUID:dataUUID view:self.view];

    // The traffic-light capsule is the window's own chrome,
    // built with the window as ZContainer builds its capsule
    // in init -- maximized, small and split alike, one set.
    // A maximized window opening through the system zoom
    // keeps it standing, as a reopened window's capsule
    // already stands: the window rides alpha 0, then under
    // the cover's opaque picture, so the capsule's glass
    // composites during the entrance and the landing only
    // sinks the picture over it. Hiding it until the landing
    // made the unhide the glass's first composite -- one
    // frame of capsule without its backdrop, the flash.
    BOOL defersToSystemZoom = NO;
    if (@available(iOS 18.0, *)) {
        defersToSystemZoom = _isMaximized && self.snapSlot == 0 && !UIAccessibilityIsReduceMotionEnabled();
    }
    [self lc_buildTrafficLightsIfNeeded];

    // A full-screen window does not animate its own entrance: the system's
    // zoom transition does it, out of the icon the user tapped (see
    // lc_openFullScreenWithZoomAnimated:), and its cover carries the
    // launch picture. Every other first launch -- small, a split
    // half, full screen without the zoom -- stands the entrance
    // cover instead: the guest's own launch picture, or the opaque
    // ground where it declared none, covering the scene from the
    // window's birth until the guest's first frame lands, then
    // crossfading out over it. The entrance below used to hand
    // over to the bare ground whenever it finished first, and the
    // guest's frame then popped in over that ground: picture to
    // ground to guest, two flashes for one open.
    if (!defersToSystemZoom) {
        [self lc_installEntranceCover];
    }

    // The window grows in gently, cover and all, and a window
    // brought back from the dock or the home screen grows out
    // of the tapped icon (the dock's appearance animation).
    // A first launch has no icon rect to grow from here — the
    // launch path does not pass one — so it scales up in place.
    if (!defersToSystemZoom && !UIAccessibilityIsReduceMotionEnabled()) {
        // A floating small window may yet grow out of its icon instead
        // (see entranceAwaitingIconRect); a half is placed by layout
        // and a full-screen window without the zoom (Reduce Motion is
        // already out; an old system, say) keeps this entrance.
        self.entranceAwaitingIconRect = !_isMaximized && self.snapSlot == 0;
        self.view.alpha = 0;
        self.view.transform = CGAffineTransformMakeScale(0.92, 0.92);
        __weak typeof(self) weakSelf = self;
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionAllowUserInteraction animations:^{
            self.view.alpha = 1;
            self.view.transform = CGAffineTransformIdentity;
        } completion:^(BOOL finished) {
            // However the entrance ended — interrupted by a
            // layout pass, a divider refresh, a bring-forward
            // — a window that just opened is visible: never
            // leave it at the entrance's alpha or scale.
            typeof(self) strongSelf = weakSelf;
            strongSelf.entranceAwaitingIconRect = NO;
            if (!strongSelf || strongSelf.isMinimizing) return;
            // A close fade that took the window over owns
            // its alpha now: standing it whole here cut
            // that fade back to full for a frame.
            if (strongSelf.isAppTerminationRequested) return;
            // Pouring out of its icon instead (the first-open
            // genie): that trip shows the window where it lands,
            // and this entrance must not put it up whole first.
            if (strongSelf.lc_genieRestoring) return;
            if (!strongSelf.view.hidden) {
                if (strongSelf.view.alpha != 1) {
                    strongSelf.view.alpha = 1;
                }
                if (!CGAffineTransformIsIdentity(strongSelf.view.transform)) {
                    strongSelf.view.transform = CGAffineTransformIdentity;
                }
            }
        }];
    }
    // A window that just opened is on stage: in its host,
    // frontmost there (the host re-raises the split
    // divider above it), with a real frame. The host
    // itself is re-asserted above the desktop by
    // addRunningApp above; this covers the window's own
    // state, so no entrance or layout path can leave a
    // running guest invisible.
    // Born in the hierarchy and never hidden, as official
    // LiveContainer's window is: alpha 0 only until the cover
    // adopts it (onCoverInWindow restores alpha under the
    // opaque picture), so the scene renders while it spawns
    // and the remote layer never leaves the window.
    self.view.hidden = NO;
    if (defersToSystemZoom) {
        self.view.alpha = 0;
        self.view.transform = CGAffineTransformIdentity;
        self.pendingZoomOpen = YES;
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf || !strongSelf.pendingZoomOpen) return;
            strongSelf.pendingZoomOpen = NO;
            // No icon on screen (a launch from a URL or a link) still goes
            // through the presentation, from the middle of the screen: a
            // full-screen window without one has no edge swipes home.
            [strongSelf lc_openFullScreenWithZoomAnimated:YES];
        });
    }
    if (CGRectIsEmpty(self.view.frame)) {
        CGRect hostBounds = self.view.superview.bounds;
        self.view.frame = CGRectIsEmpty(hostBounds)
            ? CGRectMake(0, 0, 320, 423 + LCWindowTopStripHeight)
            : hostBounds;
    }
    if (self.view.superview.subviews.lastObject != self.view) {
        [self.view.superview bringSubviewToFront:self.view];
    }
    // Opening straight into a half completes the pair: the divider
    // between the halves shows from the start.
    [self refreshSplitDivider];

    return self;
}

/// Builds the traffic-light capsule whole, once, with the
/// window in init -- maximized, small and split alike, as
/// ZContainer builds its capsule. A maximized zoom opening
/// stands it under the cover's picture from the start, so
/// the landing reveals a capsule already composited.
- (void)lc_buildTrafficLightsIfNeeded {
    if (self.lightsView || !self.view) return;
    // The traffic-light capsule, Ncontainer style: a Liquid Glass
    // capsule holding the red/yellow/green dots. Closed it is a
    // small 41x22 capsule with three muted 6pt dots; a tap opens
    // it to 80x32 with three bright 18pt buttons (close /
    // minimize / full screen, Ncontainer's phone metrics). It
    // floats over the content and takes no layout space. Before
    // iOS 26 the capsule is a thin material blur, as Ncontainer
    // falls back.
    LCTrafficLightsView *lightsView = [[LCTrafficLightsView alloc] initWithFrame:CGRectMake(0, 0, 41, 22)];
    // The faintest tint: fully clear views do not claim
    // touches over the guest scene in this window stack (the
    // drag strip carries the same tint), and the glass below
    // takes no touches itself, so without it only the dots'
    // own pixels were reliably the capsule's and near misses
    // fell through to the app, which then shrank the controls
    // instead. Not clipped to the capsule's shape, so the
    // glass keeps whatever shadow it casts past its frame.
    lightsView.backgroundColor = LCChromeClaimColor();
    self.lightsView = lightsView;
    UIVisualEffect *lightsEffect;
    if (@available(iOS 26.0, *)) {
        lightsEffect = [UIGlassEffect effectWithStyle:UIGlassEffectStyleRegular];
    } else {
        lightsEffect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterial];
    }
    UIVisualEffectView *lightsGlassView = [[UIVisualEffectView alloc] initWithEffect:lightsEffect];
    lightsGlassView.userInteractionEnabled = NO;
    // Half-transparent glass while closed, so the small capsule
    // barely covers the app under it.
    lightsGlassView.alpha = 0.85;
    if (@available(iOS 26.0, *)) {
        lightsGlassView.cornerConfiguration = [UICornerConfiguration capsuleConfiguration];
    } else {
        lightsGlassView.clipsToBounds = YES;
        lightsGlassView.layer.cornerCurve = kCACornerCurveContinuous;
    }
    self.lightsGlassView = lightsGlassView;
    [lightsView addSubview:lightsGlassView];
    // Muted while closed, bright while open: Ncontainer's iPadOS
    // colours, in close/minimize/full-screen order.
    NSArray<UIColor *> *mutedColors = @[
        [UIColor colorWithRed:0.878 green:0.451 blue:0.400 alpha:1],
        [UIColor colorWithRed:0.933 green:0.761 blue:0.380 alpha:1],
        [UIColor colorWithRed:0.478 green:0.765 blue:0.380 alpha:1],
    ];
    NSArray<NSString *> *lightLabels = @[@"Close", @"Minimize", @"Full Screen"];
    NSMutableArray<UIButton *> *trafficButtons = [NSMutableArray array];
    NSMutableArray<UIView *> *trafficDots = [NSMutableArray array];
    NSMutableArray<UIImageView *> *trafficGlyphs = [NSMutableArray array];
    NSMutableArray<UIView *> *trafficPressLights = [NSMutableArray array];
    NSArray<NSString *> *glyphSymbols = @[@"xmark", @"minus"];
    for (NSInteger index = 0; index < 3; index++) {
        UIButton *button = [self trafficLightButtonWithColor:mutedColors[index] action:@selector(trafficLightButtonTapped:)];
        button.tag = index;
        if (index == 2) {
            // Green: the wider right slop, so a finger
            // overshooting the capsule's right end still
            // lands on full screen.
            ((LCTrafficLightButton *)button).rightSlop = LCLightsExpandedSlopRight;
        }
        button.accessibilityLabel = lightLabels[index];
        // Closed, the capsule as a whole takes the tap that opens
        // it; the buttons only take taps open.
        button.userInteractionEnabled = NO;
        // iPadOS-style glyph inside the dot: shown only in the
        // enlarged 18pt controls. Added after the dot so the
        // dot stays button.subviews.firstObject.
        // Green carries the drawn pair of triangles (its
        // direction is set in the layout, from the window's
        // state); red and yellow keep their symbols.
        UIImage *symbol = index == 2
            ? LCTrafficGreenGlyph(self.isMaximized)
            : [UIImage systemImageNamed:glyphSymbols[index]
                      withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:8.5
                                                                                          weight:UIImageSymbolWeightBold]];
        UIImageView *glyph = [[UIImageView alloc] initWithImage:symbol];
        glyph.contentMode = UIViewContentModeScaleAspectFit;
        glyph.tintColor = [UIColor colorWithWhite:0 alpha:0.78];
        glyph.userInteractionEnabled = NO;
        // Clear, never hidden: a hidden view unhidden inside
        // the capsule spring starts from whatever frame it
        // was left in (see the layout), which was the glyph
        // arriving from the dot's bottom-right corner.
        glyph.alpha = 0;
        [button addSubview:glyph];
        [lightsView addSubview:button];
        [trafficButtons addObject:button];
        UIView *dot = button.subviews.firstObject;
        [trafficDots addObject:dot];
        [trafficPressLights addObject:dot.subviews.firstObject];
        [trafficGlyphs addObject:glyph];
    }
    self.trafficButtons = trafficButtons;
    self.trafficDots = trafficDots;
    self.trafficGlyphs = trafficGlyphs;
    self.trafficPressLights = trafficPressLights;
    self.trafficPressFadeIndexes = [NSMutableIndexSet indexSet];
    lightsView.buttons = trafficButtons;
    lightsView.accessibilityLabel = @"Window Controls";
    UITapGestureRecognizer *lightsTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(lightsCapsuleTapped)];
    // The capsule opens expanded (below), where the buttons
    // take their own taps; this recognizer only runs closed,
    // and even then must not delay or cancel the touch it
    // shares with the buttons and the long-press menu.
    lightsTap.enabled = NO;
    lightsTap.cancelsTouchesInView = NO;
    lightsTap.delaysTouchesBegan = NO;
    lightsTap.delaysTouchesEnded = NO;
    self.lightsTapGesture = lightsTap;
    [lightsView addGestureRecognizer:lightsTap];
    // A long press shows the window menu, as in Ncontainer; there
    // is no separate chevron button any more. One recognition
    // of the press in every window state: this long press,
    // which opens the menu as a system control menu with no
    // lifted copy for the system to clamp or relocate (see
    // LCLightsMenuButton), full screen, in either split half
    // and in a small window wherever it stands. Cancelling
    // touches on recognition is the default and is wanted:
    // the button under the finger is cancelled, its press
    // light goes home, and no tap lands when the finger
    // lifts, exactly as a plain interaction's press behaved.
    // A tap is over long before this begins, so the closed
    // capsule's expand, a dot's press light and its bounce
    // are never touched by it.
    UILongPressGestureRecognizer *lightsMenuLongPress =
        [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                      action:@selector(lightsCapsuleLongPressed:)];
    // A plain interaction's own pace, near enough, and the
    // pace the top band's menu was accepted at.
    lightsMenuLongPress.minimumPressDuration = 0.4;
    lightsMenuLongPress.allowableMovement = 12;
    // Never hold the button's own touch back: with the
    // defaults the press light and pop waited for this
    // recognizer to fail, which read as a half-beat lag on
    // every dot. Press-down lands at once; recognition at
    // 0.4 still cancels the button touch, so no tap fires
    // when the finger lifts off the menu.
    lightsMenuLongPress.delaysTouchesBegan = NO;
    lightsMenuLongPress.delaysTouchesEnded = NO;
    lightsMenuLongPress.delegate = self;
    self.lightsMenuLongPress = lightsMenuLongPress;
    [lightsView addGestureRecognizer:lightsMenuLongPress];
    [self.view addSubview:lightsView];
    // The window view routes the capsule's ground itself
    // (see LCWindowView), slop past the window's edges
    // included, so the capsule is named to it here, where
    // it joins the hierarchy.
    ((LCWindowView *)self.view).lightsView = lightsView;
    [self.view bringSubviewToFront:self.resizeHandle];

    // A window first opens with the controls expanded, so they are
    // found, then they shrink to the small capsule on their own
    // after a few seconds — unless the user touches them or
    // anything else first. A window that opens maximized is no
    // different: expanded below the clock at first, then the small
    // capsule stays there, exactly as maximizing by hand leaves
    // it. Going through updateLightsVisibility also pins the drag
    // strip and the guest's top inset to the window's state.
    self.lightsExpanded = YES;
    lightsView.expanded = YES;
    for (UIButton *button in trafficButtons) {
        button.userInteractionEnabled = YES;
    }
    [self updateLightsVisibility];
    [self scheduleLightsAutoDismissAfter:LCControlsFirstOpenDuration];

}

- (void)dealloc {
    self.lightsTimerGeneration++;
    // The menu's anchor can stand in the window itself (a strip
    // over the capsule is outside this view), so a window going
    // away under its own menu must not leave it there.
    LCLightsMenuButton *lightsMenuButton = self.lightsMenuButton;
    if (lightsMenuButton) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [lightsMenuButton removeFromSuperview];
        });
    }
    if (self.hasGuestNavNotifyToken) {
        self.hasGuestNavNotifyToken = NO;
        notify_cancel(self.guestNavNotifyToken);
    }
    if (self.hasGuestOrientationNotifyToken) {
        self.hasGuestOrientationNotifyToken = NO;
        notify_cancel(self.guestOrientationNotifyToken);
    }
    if (self.hasGuestMinimizedNotifyToken) {
        self.hasGuestMinimizedNotifyToken = NO;
        notify_cancel(self.guestMinimizedNotifyToken);
    }
    if (self.hasGuestAudioNotifyToken) {
        self.hasGuestAudioNotifyToken = NO;
        notify_cancel(self.guestAudioNotifyToken);
    }
    if (self.isListeningForGuestTouches) {
        self.isListeningForGuestTouches = NO;
        notify_cancel(self.guestTouchNotifyToken);
    }
}

/// A maximized window fills its host -- the stage, or the zoom
/// cover while the presentation stands. On the stage its frame
/// is written by hand (autoresizing stands at None there), and
/// the only writer was the settings-diff answer, so a host
/// turn the guest sent no diff after left the window at the
/// old orientation's frame anchored top-left: portrait-sized
/// in the left half of a landscape screen, right half black,
/// until some unrelated sync. The snap halves already re-pin
/// themselves on layout for exactly this; the maximized
/// window now does the same, from layout and from the trait
/// change that reaches it even when its own bounds never
/// changed. Transitions own the frame while they run: a
/// growing window's model frame is already the host's bounds,
/// and a shrinking one is no longer maximized.
- (void)lc_repinMaximizedWindowToHostIfNeeded {
    // Mid-rotation the transition coordinator owns the
    // frame (see viewWillTransitionToSize below): the
    // trait change and the layout passes of the turn reach
    // here with the host already standing at the turned
    // size, and writing it from here landed the window at
    // that size instantly, anchored top-left, while the
    // screen was still turning. The coordinator's
    // completion clears the flag and re-pins to settle.
    if (!self.isMaximized || self.isWindowFrameTransitioning
        || self.appSceneVC.lcRotationTransitionInFlight
        || self.isMinimizing || self.isStashed || self.view.hidden
        || !CGAffineTransformIsIdentity(self.view.transform)) return;
    CGRect hostBounds = self.view.superview.bounds;
    if (CGRectIsEmpty(hostBounds)) return;
    if (CGRectEqualToRect(self.view.frame, hostBounds)) return;
    LCNavLogF(@"[LCNav] frame-sync repin maximized %@ -> %@ host=%ld bundleId=%@",
              NSStringFromCGRect(self.view.frame),
              NSStringFromCGRect(hostBounds),
              (long)self.view.window.windowScene.interfaceOrientation,
              self.appSceneVC.bundleId);
    self.view.frame = hostBounds;
}

/// A small window's own bounds need not change when the host
/// turns, so its layout may never run for the rotation that
/// should stand its capsule down (or bring it back). The trait
/// change reaches every controller in the hierarchy either way;
/// the same flip check as layout's, so whichever arrives first
/// applies it and the other finds nothing to do.
- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection {
    [super traitCollectionDidChange:previousTraitCollection];
    [self lc_repinMaximizedWindowToHostIfNeeded];
    // A windowed rotation's alongside block owns the
    // capsule's fade; the completion lands visibility.
    if (!self.lcWindowedRotationInFlight && self.lightsView
        && [self lc_lightsSuppressedForLandscape]
            != self.lc_lightsLandscapeSuppressedApplied) {
        [self updateLightsVisibility];
    }
}

/// The host turning, taken part in instead of answered
/// after the fact. Nothing here used to join the rotation:
/// the maximized window's frame is written by hand
/// (autoresizing stands at None), so UIKit's rotation
/// animation turned the host and the desktop while this
/// window, the scene view pinned inside it and the guest
/// content view inside that kept their landscape size --
/// until the trait change, a layout pass or a guest diff
/// wrote the portrait size in one instant write, anchored
/// top-left. On screen: the picture shrank to the left
/// first, and the right side flashed the desktop under it
/// for the rest of the turn. (Portrait to landscape hid
/// the same write off the right edge, which is why only
/// the way back showed it.)
///
/// A maximized window fills its host, so its turned frame
/// is the host's turned bounds, and the scene and content
/// views fill the window: all three frames are written
/// inside the coordinator's alongside block, where UIKit
/// interpolates their presentation with the rotation
/// itself, and every other frame writer stands down
/// (lcRotationTransitionInFlight) until the completion
/// re-pins and re-syncs the guest once at the landed
/// size. The two directions are not symmetric, and
/// treating them alike is what regressed this (the
/// dd91f0f round): withholding the content frame for
/// the whole turn left a portrait-sized guest anchored
/// top-left inside a landscape scene view -- the right
/// half white for the whole turn -- and a player whose
/// own fullscreen commit waits on being handed the
/// landscape size never committed at all. So a widening
/// turn (portrait to landscape) writes the content
/// frame here, alongside, and the diff answer hands
/// the guest the turned frame and orientation at once,
/// as it did before that round: the guest relayouts
/// wide at the first frame and its presentation is
/// stretched through the turn by the scene view above
/// it, filling the glass the whole way. A narrowing
/// turn (landscape back to portrait) is the one that
/// must not resize the guest early -- narrow relayout
/// under a still-landscape screen is the shrink to
/// the left with the responsive sidebar on the right
/// -- so there the content keeps its landscape bounds
/// and a transform squeezes its picture to fill the
/// turned scene view exactly (no white below it, no
/// crop to the left), and the completion takes the
/// transform off and hands the guest the portrait
/// size once, at the landed orientation.
///
/// The turned size is read off the host, not the size
/// argument: this window's frame is manual, so the size
/// UIKit hands a child whose view it does not resize need
/// not be the host's. Inside the alongside block the
/// host's bounds may already stand turned (the model
/// value lands before the presentation turns); when they
/// do not yet, the target is the pre-turn host bounds
/// transposed exactly when the turn changes orientation
/// class, which the size argument and the standing
/// interface orientation each witness. A half-turn
/// (landscape to landscape) transposes nothing and the
/// alongside block writes the frame it already stands
/// at. Small, stashed and snapped windows join the same
/// coordinator by their own door below: their size is not
/// the host's to turn, but where they land in the turned
/// host is the turn's to animate.
- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    // Every arrival logged, guard or no guard: a turn that
    // shrank to the left with no willTransition line in the
    // log never reached this controller (or was refused
    // here), and the two need different fixes. The line
    // below it, with the derived target, is the accepted
    // turn's.
    LCNavLogF(@"[LCNav] frame-sync rotation arrived size=%@ maximized=%@ transitioning=%@ minimizing=%@ stashed=%@ hidden=%@ transformIdentity=%@ coordinator=%@ bundleId=%@",
              NSStringFromCGSize(size),
              self.isMaximized ? @"YES" : @"NO",
              self.isWindowFrameTransitioning ? @"YES" : @"NO",
              self.isMinimizing ? @"YES" : @"NO",
              self.isStashed ? @"YES" : @"NO",
              self.view.hidden ? @"YES" : @"NO",
              CGAffineTransformIsIdentity(self.view.transform) ? @"YES" : @"NO",
              coordinator ? @"YES" : @"NO",
              self.appSceneVC.bundleId);
    // A windowed window joins the turn too (see
    // lc_beginWindowedRotationWithCoordinator:): its frame
    // used to be answered after the fact -- a settings diff
    // animating it on its own 0.3s clock, layout writing
    // the split halves, picker and divider instantly, the
    // capsule flipping in a trait pass -- all beside the
    // rotation instead of on it. A window mid frame
    // transition or under the finger keeps that owner.
    if (coordinator && !self.isMaximized && !self.isMinimizing
        && !self.view.hidden && self.view.alpha >= 0.99
        && !self.isDraggingFloatingWindow
        && CGAffineTransformIsIdentity(self.view.transform)
        && !CGRectIsEmpty(self.view.superview.bounds)) {
        [self lc_beginWindowedRotationWithCoordinator:coordinator];
        return;
    }
    if (!coordinator || !self.isMaximized || self.isWindowFrameTransitioning
        || self.isMinimizing || self.isStashed || self.view.hidden
        || !CGAffineTransformIsIdentity(self.view.transform)) return;
    CGRect hostBounds = self.view.superview.bounds;
    if (CGRectIsEmpty(hostBounds)) return;
    UIInterfaceOrientation hostOrientation =
        self.view.window.windowScene.interfaceOrientation;
    // The turned class, named deterministically. The
    // guest's own ask is the turn's reason wherever it
    // stands: landscape asked, landscape target, whatever
    // either witness (the size argument of a manually
    // framed child, the host's model bounds, the standing
    // orientation) has or has not turned yet at this call.
    // The witness arithmetic this replaces transposed a
    // second time exactly when the host bounds had already
    // turned and the orientation had not -- bounds
    // landscape, orientation portrait read as "turns
    // class", target portrait -- so the alongside block
    // wrote a portrait window and content into a landscape
    // host, and a player sending no diff after the turn
    // was handed landscape only at the settle, after its
    // fullscreen commit had already been decided portrait.
    // With no ask standing, a witness already in the other
    // class than this window's standing frame is the
    // turned size; neither witness turned is a half-turn
    // or a turn whose model values land in the alongside
    // block, which re-reads the host there.
    // Only a landscape ask names the target outright: it
    // is a landscape-only mask, a landscape preference or
    // an explicit request. A standing portrait is also
    // what a mixed-mask guest publishes by default, and
    // keying a manual turn on it would hold the window
    // portrait in a landscape host. Portrait targets are
    // the witnesses' to name, as below.
    BOOL desiredLandscape = UIInterfaceOrientationIsLandscape(
        self.appSceneVC.lcGuestDesiredOrientation);
    BOOL targetLandscape = desiredLandscape
        ? YES
        : self.view.frame.size.width > self.view.frame.size.height;
    if (!desiredLandscape) {
        if (!CGSizeEqualToSize(size, CGSizeZero)
            && (size.width > size.height) != targetLandscape) {
            targetLandscape = size.width > size.height;
        } else if ((hostBounds.size.width > hostBounds.size.height)
                       != targetLandscape) {
            targetLandscape =
                hostBounds.size.width > hostBounds.size.height;
        }
    }
    CGFloat longSide = MAX(hostBounds.size.width, hostBounds.size.height);
    CGFloat shortSide = MIN(hostBounds.size.width, hostBounds.size.height);
    CGRect targetFrame = CGRectMake(hostBounds.origin.x, hostBounds.origin.y,
                                    targetLandscape ? longSide : shortSide,
                                    targetLandscape ? shortSide : longSide);
    LCNavLogF(@"[LCNav] frame-sync rotation willTransition size=%@ frame=%@ host=%@ target=%@ hostOrientation=%ld duration=%.3f bundleId=%@",
              NSStringFromCGSize(size),
              NSStringFromCGRect(self.view.frame),
              NSStringFromCGRect(hostBounds),
              NSStringFromCGRect(targetFrame),
              (long)hostOrientation,
              coordinator.transitionDuration,
              self.appSceneVC.bundleId);
    // No early return when the derived target still
    // stands at the current frame: neither witness above
    // may have turned yet at this call (the size of a
    // manually framed child, the standing orientation),
    // and the alongside block below reads the host's
    // bounds again, where the turned model value stands.
    // Registering either way also keeps the other frame
    // writers down for the turn, so the worst case is the
    // completion's settle, never the mid-turn snap.
    self.appSceneVC.lcRotationTransitionInFlight = YES;
    NSUInteger generation = ++self.lcRotationTransitionGeneration;
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        // The host's model bounds, when they have already
        // turned, are the ground truth over the size
        // derived above.
        CGRect turnedHostBounds = strongSelf.view.superview.bounds;
        CGRect frame = targetFrame;
        if (!CGRectIsEmpty(turnedHostBounds)
            && !CGRectEqualToRect(turnedHostBounds, hostBounds)) {
            frame = turnedHostBounds;
        }
        // The target's class stands whichever witness the
        // frame came from: a host whose model bounds have
        // not turned in this breath yet must not hand the
        // guest back the old class for the whole turn.
        if (desiredLandscape
            && (frame.size.width > frame.size.height) != targetLandscape) {
            frame = LCFrameTransposedForOrientation(
                frame, UIInterfaceOrientationLandscapeRight);
        }
        strongSelf.view.frame = frame;
        // The scene view is pinned to the window by
        // constraints, but constraint layout after this
        // block would snap its model frame -- and its
        // clipping with it -- while the window's
        // presentation is still turning. Writing it here,
        // to the same rect the constraints land on, puts
        // its presentation on the rotation's curve too.
        strongSelf.appSceneVC.view.frame =
            CGRectMake(0, 0, frame.size.width, frame.size.height);
        // The content view, by direction (see the method
        // comment above). Widening: its frame is written
        // to the turned size here, so the guest is handed
        // landscape at the turn's first frame and fills
        // the scene view the whole way -- withholding it
        // was the half-white turn and the player that
        // never committed to fullscreen. Narrowing: the
        // frame stands and a transform squeezes the
        // landscape picture to fill the portrait scene
        // view, so nothing shows white under it and the
        // guest does not relayout narrow until the
        // completion. The squeeze is read off the content
        // bounds (a transform never changes those), so a
        // second turn superseding this one recomputes it
        // from the same ground truth; the widening and
        // same-size doors take any standing squeeze off
        // before writing the frame, in this same block.
        UIView *contentView = strongSelf.appSceneVC.contentView;
        if (contentView && !CGRectIsEmpty(contentView.bounds)) {
            CGFloat baseScale = strongSelf.appSceneVC.usesHostingControllerAPI
                ? strongSelf.appSceneVC.scaleRatio : 1.0;
            // The squeeze is the narrowing door only, named
            // by the target's class: a widening frame that
            // happens to stand narrower than a scaled
            // content frame is still widening, and squeezing
            // it would withhold the landscape size whole.
            if (!targetLandscape
                && frame.size.width < contentView.frame.size.width - 1) {
                contentView.layer.anchorPoint = CGPointMake(0, 0);
                contentView.layer.position = CGPointMake(0, 0);
                contentView.transform = CGAffineTransformMakeScale(
                    frame.size.width / contentView.bounds.size.width,
                    frame.size.height / contentView.bounds.size.height);
            } else {
                contentView.transform =
                    CGAffineTransformMakeScale(baseScale, baseScale);
                contentView.layer.anchorPoint = CGPointMake(0, 0);
                contentView.layer.position = CGPointMake(0, 0);
                contentView.frame =
                    CGRectMake(0, 0, frame.size.width, frame.size.height);
            }
        }
        LCNavLogF(@"[LCNav] frame-sync rotation alongside frame=%@ host=%@ content=%@ bundleId=%@",
                  NSStringFromCGRect(frame),
                  NSStringFromCGRect(turnedHostBounds),
                  NSStringFromCGRect(strongSelf.appSceneVC.contentView.frame),
                  strongSelf.appSceneVC.bundleId);
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf lc_settleRotationGeneration:generation
                                      cancelled:context.isCancelled
                                         source:@"coordinator"];
    }];
    // The flag is a gate on every frame writer, so a
    // completion that never arrives -- a coordinator
    // superseded without its successor ever registering,
    // a turn the system abandoned -- would leave every
    // later sync standing down for good: the guest never
    // handed a turned size again, fullscreen landscape
    // simply never happening. The settle is idempotent
    // by generation, so a watchdog a breath past the
    // turn's own duration costs nothing when the
    // completion landed and is the only door back when
    // it did not.
    NSTimeInterval settleDelay = coordinator.transitionDuration + 0.4;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(settleDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf lc_settleRotationGeneration:generation
                                      cancelled:NO
                                         source:@"watchdog"];
    });
}

/// The landed turn, settled once: flag down, any
/// narrowing squeeze off, window re-pinned to the host
/// as it landed, guest told the landed size once.
/// Idempotent by generation -- the coordinator's
/// completion and the watchdog above both come here,
/// and a second turn superseding the first owns the
/// flag, so the first's settle (either door) is a
/// no-op and its successor's lands the size.
- (void)lc_settleRotationGeneration:(NSUInteger)generation
                          cancelled:(BOOL)cancelled
                             source:(NSString *)source {
    if (generation != self.lcRotationTransitionGeneration
        || !self.appSceneVC.lcRotationTransitionInFlight) return;
    self.appSceneVC.lcRotationTransitionInFlight = NO;
    // The narrowing squeeze off before the sync writes
    // the landed frame, in this same turn, so no frame
    // is ever rendered squeezed at the landed size or
    // unsqueezed at the old one.
    UIView *contentView = self.appSceneVC.contentView;
    if (contentView) {
        CGFloat baseScale = self.appSceneVC.usesHostingControllerAPI
            ? self.appSceneVC.scaleRatio : 1.0;
        contentView.transform =
            CGAffineTransformMakeScale(baseScale, baseScale);
    }
    // Settle on the host as it landed (a cancelled
    // turn lands back where it started, and the repin
    // puts the window there), then tell the guest the
    // landed size once: plain syncs stood down for
    // the whole turn, and the dedup would otherwise
    // call this size already told.
    [self lc_repinMaximizedWindowToHostIfNeeded];
    self.appSceneVC.shouldSkipDebounceOnce = YES;
    [self.appSceneVC updateFrameWithSettingsBlock:nil];
    // A turn that landed back portrait (cancelled, or the
    // geometry request refused under it) while the guest's
    // landscape ask still stands: re-issue it here, once
    // per settled turn. The player that sends no diff
    // after a turn sends no fresh ask either, so without
    // this door a refused first turn was the last word.
    // No loop: this runs only where a turn settled, and a
    // refusal that never turns settles nothing again.
    if (!cancelled
        && UIInterfaceOrientationIsLandscape(self.appSceneVC.lcGuestDesiredOrientation)
        && !UIInterfaceOrientationIsLandscape(
               self.view.window.windowScene.interfaceOrientation)) {
        [self lc_reapplyGuestOrientationIfNeeded];
    }
    LCNavLogF(@"[LCNav] frame-sync rotation completed cancelled=%@ source=%@ frame=%@ host=%@ content=%@ hostOrientation=%ld bundleId=%@",
              cancelled ? @"YES" : @"NO",
              source,
              NSStringFromCGRect(self.view.frame),
              NSStringFromCGRect(self.view.superview.bounds),
              NSStringFromCGRect(self.appSceneVC.contentView.frame),
              (long)self.view.window.windowScene.interfaceOrientation,
              self.appSceneVC.bundleId);
}

/// A windowed window's turned frame, read off the host as
/// it stands when asked: a split half is its share of the
/// host, a stashed window stays tucked into its side at
/// its standing height, a floating window keeps its
/// travel ratios. Asked inside the alongside block the
/// host bounds already stand turned, so the answer is the
/// landed frame; asked at the completion it is the same
/// answer recomputed on the host as it landed (a cancelled
/// turn lands back, and the answer lands with it).
- (CGRect)lc_windowedRotationTargetFrameFromStandingFrame:(CGRect)standingFrame {
    if (self.snapSlot != 0) {
        return [self snapFrameForSlot:self.snapSlot];
    }
    if (self.isStashed) {
        return [self stashedFrameIntoLeftSide:self.stashesLeft
                                    fromFrame:standingFrame];
    }
    return [self lc_floatingFrameFromOriginalFrame];
}

/// A floating, stashed or split window joining the host's
/// turn. Everything the turn moves is written in the one
/// alongside block, where UIKit interpolates it with the
/// rotation itself: the window's frame, the scene and
/// content frames inside it, the split picker's frame,
/// the divider (through the host's refresh, whose own
/// layout door stands down while the flag stands) and
/// the capsule's alpha. The standing place is captured
/// before the host turns -- travel ratios for a floating
/// window, the frame itself for a stashed one's height --
/// so the alongside answer preserves where the window
/// stood, not where some older sync remembered it. While
/// the flag stands, layout, trait and settings-diff
/// writers stand down (each door checks it); the
/// completion settles whole, and a watchdog a breath past
/// the turn settles it if the completion never arrives,
/// exactly as the maximized door does.
- (void)lc_beginWindowedRotationWithCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    if (self.snapSlot == 0 && !self.isStashed) {
        self.originalFrame =
            [self lc_originalFrameForFloatingFrame:self.view.frame];
    }
    // A capsule stood down by landscape comes back by
    // fading in on the turn: unhidden at alpha 0 now, so
    // the alongside write to 1 has somewhere to travel
    // from. A half-turn that stays landscape writes 0
    // back in the same block and the completion hides it
    // whole again; nothing shows in between.
    if (!self.isStashed && self.lightsView && self.lightsView.hidden
        && self.lc_lightsLandscapeSuppressedApplied) {
        [self lc_setLightsAlpha:0];
        self.lightsView.hidden = NO;
    }
    self.lcWindowedRotationInFlight = YES;
    NSUInteger generation = ++self.lcWindowedRotationGeneration;
    if (self.snapSlot != 0
        && [self.view.superview isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)self.view.superview
            setLcRotationTransitionInFlight:YES];
    }
    CGRect standingFrame = self.view.frame;
    __weak typeof(self) weakSelf = self;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.isMaximized) return;
        CGRect frame = [strongSelf
            lc_windowedRotationTargetFrameFromStandingFrame:standingFrame];
        if (!CGRectEqualToRect(strongSelf.view.frame, frame)) {
            strongSelf.view.frame = frame;
        }
        [strongSelf updateWindowCornerMask];
        // The scene view is pinned to the window by
        // constraints; laying out here, and writing the
        // content frame to the same bounds the settings
        // sync lands on, puts both presentations on the
        // rotation's curve instead of snapping when a
        // later layout pass answers.
        [strongSelf.view layoutIfNeeded];
        if (!CGRectEqualToRect(strongSelf.appSceneVC.view.frame,
                               strongSelf.view.bounds)) {
            strongSelf.appSceneVC.view.frame = strongSelf.view.bounds;
        }
        UIView *contentView = strongSelf.appSceneVC.contentView;
        if (contentView && !CGRectIsEmpty(strongSelf.view.bounds)) {
            if (!CGPointEqualToPoint(contentView.layer.anchorPoint,
                                     CGPointMake(0, 0))) {
                contentView.layer.anchorPoint = CGPointMake(0, 0);
            }
            if (!CGPointEqualToPoint(contentView.layer.position,
                                     CGPointMake(0, 0))) {
                contentView.layer.position = CGPointMake(0, 0);
            }
            if (!CGRectEqualToRect(contentView.frame,
                                   strongSelf.view.bounds)) {
                contentView.frame = strongSelf.view.bounds;
            }
        }
        if (strongSelf.splitPickerVC) {
            CGRect pickerFrame =
                [strongSelf snapFrameForSlot:strongSelf.splitPickerSlot];
            if (!CGRectEqualToRect(strongSelf.splitPickerVC.view.frame,
                                   pickerFrame)) {
                strongSelf.splitPickerVC.view.frame = pickerFrame;
            }
        }
        if (strongSelf.snapSlot != 0) {
            [strongSelf refreshSplitDivider];
        }
        [strongSelf lc_applyLightsWindowedRotationAlongside];
        LCNavLogF(@"[LCNav] frame-sync windowed rotation alongside frame=%@ host=%@ slot=%ld stashed=%@ bundleId=%@",
                  NSStringFromCGRect(frame),
                  NSStringFromCGRect(strongSelf.view.superview.bounds),
                  (long)strongSelf.snapSlot,
                  strongSelf.isStashed ? @"YES" : @"NO",
                  strongSelf.appSceneVC.bundleId);
    } completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf lc_settleWindowedRotationGeneration:generation
                                              cancelled:context.isCancelled
                                                 source:@"coordinator"];
    }];
    NSTimeInterval settleDelay = coordinator.transitionDuration + 0.4;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(settleDelay * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        [strongSelf lc_settleWindowedRotationGeneration:generation
                                              cancelled:NO
                                                 source:@"watchdog"];
    });
}

/// The landed windowed turn, settled once: flag down, the
/// frame recomputed on the host as it landed, picker,
/// divider and capsule landed whole, the guest told the
/// landed size once. Idempotent by generation, as the
/// maximized settle is.
- (void)lc_settleWindowedRotationGeneration:(NSUInteger)generation
                                  cancelled:(BOOL)cancelled
                                     source:(NSString *)source {
    if (generation != self.lcWindowedRotationGeneration
        || !self.lcWindowedRotationInFlight) return;
    self.lcWindowedRotationInFlight = NO;
    if ([self.view.superview isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)self.view.superview
            setLcRotationTransitionInFlight:NO];
    }
    if (self.isMaximized) return;
    CGRect frame = [self
        lc_windowedRotationTargetFrameFromStandingFrame:self.view.frame];
    if (!CGRectEqualToRect(self.view.frame, frame)) {
        self.view.frame = frame;
    }
    [self updateWindowCornerMask];
    if (self.splitPickerVC) {
        CGRect pickerFrame = [self snapFrameForSlot:self.splitPickerSlot];
        if (!CGRectEqualToRect(self.splitPickerVC.view.frame, pickerFrame)) {
            self.splitPickerVC.view.frame = pickerFrame;
        }
    }
    [self.view layoutIfNeeded];
    if (self.snapSlot != 0) {
        [self refreshSplitDivider];
    }
    [self updateLightsVisibility];
    [self updateOriginalFrame];
    self.appSceneVC.shouldSkipDebounceOnce = YES;
    [self.appSceneVC updateFrameWithSettingsBlock:nil];
    LCNavLogF(@"[LCNav] frame-sync windowed rotation completed cancelled=%@ source=%@ frame=%@ host=%@ bundleId=%@",
              cancelled ? @"YES" : @"NO",
              source,
              NSStringFromCGRect(self.view.frame),
              NSStringFromCGRect(self.view.superview.bounds),
              self.appSceneVC.bundleId);
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self lc_repinMaximizedWindowToHostIfNeeded];
    // Rotation is a layout pass with a new orientation standing:
    // the capsule's landscape suppression (hidden and not
    // answering in landscape, back closed in portrait) is
    // re-applied on the flip alone, never on every pass. A
    // window off stage lays out on its return, and the state
    // transitions already re-apply visibility there, so no
    // orientation observer stands resident for this.
    if (!self.lcWindowedRotationInFlight && self.lightsView
        && [self lc_lightsSuppressedForLandscape]
            != self.lc_lightsLandscapeSuppressedApplied) {
        [self updateLightsVisibility];
    }
    // The capsule's place depends on the safe area and on whether
    // the window reaches the top of the screen, both of which
    // rotation changes.
    // A snapped window keeps to its half as the host view
    // changes size (rotation), unless it is mid-animation there.
    // Opening into a half is the exception: the launch path
    // centres the new window after creating it, and the entrance
    // animation is already running by then, so the frame goes
    // back into the half even mid-animation — the window grows
    // in its half instead of appearing centred and then snapping
    // over. The flag stays until the frame is seen out of place
    // (layout also runs during setup, before the centring), and
    // every way out of the half clears it.
    if (!self.lcWindowedRotationInFlight
        && self.snapSlot != 0 && !self.isMaximized && !self.isMinimizing && !self.view.hidden
        && !CGRectIsEmpty(self.view.superview.bounds)
        && (self.isOpeningIntoSplitSlot || !self.view.layer.animationKeys.count)) {
        CGRect snapFrame = [self snapFrameForSlot:self.snapSlot];
        if (!CGRectEqualToRect(self.view.frame, snapFrame)) {
            self.view.frame = snapFrame;
            [self updateWindowCornerMask];
            self.isOpeningIntoSplitSlot = NO;
        }
    }
    // While a floating window drags, its frame changes on
    // every move and layout follows; the capsule's place
    // inside the window does not change with the drag, so
    // re-placing it per move is pure churn (and read as
    // stutter dragging toward a split). The drag's end
    // places it once.
    if (!self.lcWindowedRotationInFlight
        && self.lightsView && !self.isDraggingFloatingWindow
        && !self.lightsView.layer.animationKeys.count
        && !self.view.layer.animationKeys.count) {
        [self layoutTrafficLightsAnimated:NO];
    }
    // Not mid frame-transition: the divider's place is the
    // landed frame's, and refreshing it on every layout pass of
    // a snap/restore animation scanned the host's subviews per
    // frame. The transition's own completion refreshes it.
    if (!self.lcWindowedRotationInFlight
        && self.snapSlot != 0 && !self.view.hidden && !self.isWindowFrameTransitioning) {
        [self refreshSplitDivider];
    }
    [self lc_layoutZoomEdgeStrips];
    // Rotation needs no re-anchoring: SwiftUI's zoom source is the real
    // icon, wherever the desktop puts it now.
    if (!self.lcWindowedRotationInFlight && self.splitPickerVC) {
        CGRect pickerFrame = [self snapFrameForSlot:self.splitPickerSlot];
        if (!CGRectEqualToRect(self.splitPickerVC.view.frame, pickerFrame)) {
            self.splitPickerVC.view.frame = pickerFrame;
        }
    }
}

#pragma mark - Floating frame clamping

/// A floating window's frame kept wholly inside the host:
/// size clamped to 50...host, origin clamped so no edge
/// leaves the screen. Every path that places or remembers
/// a floating frame passes through here, so no restore,
/// rotation or settings sync can park a window half off
/// screen (the old placement allowed most of the width
/// out of bounds). A frame with non-finite parts falls
/// back to the window's current frame, then to a default
/// small window; an empty host (mid-rotation) returns the
/// frame untouched for the next layout to settle.
- (CGRect)lc_clampedFloatingFrame:(CGRect)frame {
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : CGRectZero;
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)
        || CGRectIsEmpty(frame)) {
        frame = self.view.frame;
    }
    if (!isfinite(frame.origin.x) || !isfinite(frame.origin.y)
        || !isfinite(frame.size.width) || !isfinite(frame.size.height)
        || CGRectIsEmpty(frame)) {
        frame = CGRectMake(0, 0, 320, 423 + LCWindowTopStripHeight);
    }
    if (CGRectIsEmpty(host)) return frame;
    frame.size.width = MIN(MAX(50, frame.size.width), host.size.width);
    frame.size.height = MIN(MAX(50, frame.size.height), host.size.height);
    frame.origin.x = MAX(host.origin.x, MIN(frame.origin.x, CGRectGetMaxX(host) - frame.size.width));
    frame.origin.y = MAX(host.origin.y, MIN(frame.origin.y, CGRectGetMaxY(host) - frame.size.height));
    return frame;
}

/// The remembered floating frame, as travel ratios: origin
/// as the fraction of the distance the window can actually
/// travel inside the host (host minus window size), so 0
/// is flush leading/top and 1 flush trailing/bottom at
/// any host size. The old origin-over-host-size ratio
/// drifted on rotation and could restore off screen.
- (CGRect)lc_originalFrameForFloatingFrame:(CGRect)frame {
    CGRect clamped = [self lc_clampedFloatingFrame:frame];
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : CGRectZero;
    if (CGRectIsEmpty(host)) {
        return CGRectMake(0, 0, clamped.size.width, clamped.size.height);
    }
    CGFloat travelX = host.size.width - clamped.size.width;
    CGFloat travelY = host.size.height - clamped.size.height;
    CGFloat ratioX = travelX > 0 ? (clamped.origin.x - host.origin.x) / travelX : 0;
    CGFloat ratioY = travelY > 0 ? (clamped.origin.y - host.origin.y) / travelY : 0;
    return CGRectMake(MAX(0, MIN(1, ratioX)), MAX(0, MIN(1, ratioY)),
                      clamped.size.width, clamped.size.height);
}

/// The floating frame the remembered ratios restore to in
/// the host as it is now, clamped wholly on screen.
- (CGRect)lc_floatingFrameFromOriginalFrame {
    if (CGRectIsEmpty(self.originalFrame)) {
        return [self lc_clampedFloatingFrame:self.view.frame];
    }
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : CGRectZero;
    if (CGRectIsEmpty(host)) {
        return [self lc_clampedFloatingFrame:CGRectMake(0, 0, self.originalFrame.size.width, self.originalFrame.size.height)];
    }
    CGSize size = CGSizeMake(MIN(MAX(50, self.originalFrame.size.width), host.size.width),
                             MIN(MAX(50, self.originalFrame.size.height), host.size.height));
    CGFloat travelX = host.size.width - size.width;
    CGFloat travelY = host.size.height - size.height;
    CGRect frame = CGRectMake(host.origin.x + MAX(0, MIN(1, self.originalFrame.origin.x)) * travelX,
                              host.origin.y + MAX(0, MIN(1, self.originalFrame.origin.y)) * travelY,
                              size.width, size.height);
    return [self lc_clampedFloatingFrame:frame];
}

/// Where 小窗 returns to is always a clamped frame: the
/// empty sentinel (no remembered frame) passes through,
/// anything else is kept wholly on screen at the moment
/// it is remembered, whichever path remembered it.
- (void)setFrameBeforeSnap:(CGRect)frame {
    _frameBeforeSnap = CGRectIsEmpty(frame) ? frame : [self lc_clampedFloatingFrame:frame];
}

#pragma mark - Window setup

- (void)setupDecoratedView {
    BOOL isLandscape = UIInterfaceOrientationIsLandscape(UIApp.statusBarOrientation);
    // The small window as measured in Ncontainer on a
    // 402x874 phone: 320x467 — the 423 of guest under the
    // 44 drag strip — sitting a little left of and above
    // centre, its top at 192.7. Landscape transposes the
    // same numbers. Only this first default frame (and the
    // restore fallback) carries the offset; a window the
    // user has moved keeps its own place.
    CGRect frame = CGRectMake(0, 0, isLandscape ? 423 : 320, (isLandscape ? 320 : 423) + LCWindowTopStripHeight);
    CGPoint rootViewCenter = self.view.superview.center;
    frame.origin = CGPointMake(rootViewCenter.x - frame.size.width / 2, rootViewCenter.y - frame.size.height / 2);
    if (!isLandscape) {
        frame.origin.x -= 2.7;
        frame.origin.y -= 10.8;
    }

    if (_isMaximized) {
        // Remember where the small window would sit, as
        // travel ratios (see lc_originalFrameForFloatingFrame:).
        self.originalFrame = [self lc_originalFrameForFloatingFrame:frame];
        // Fill the screen now, not whenever the scene settings
        // next sync: a window that opens maximized must be in
        // its final frame from the start, so the capsule's place
        // below the clock is right immediately, exactly as after
        // maximizing a small window by hand.
        CGRect hostBounds = self.view.superview.bounds;
        self.view.frame = CGRectIsEmpty(hostBounds) ? self.view.window.frame : hostBounds;
    } else if (self.snapSlot != 0) {
        // Opening into a half of a split screen: the small window
        // it would have been is where 小窗 returns to.
        self.frameBeforeSnap = frame;
        self.view.frame = [self snapFrameForSlot:self.snapSlot];
    } else {
        self.view.frame = [self lc_clampedFloatingFrame:frame];
    }

    self.view.axis = UILayoutConstraintAxisVertical;
    // The official ground, opaque systemBackground, for the
    // window's whole life: the guest's own launch picture
    // (on the zoom cover) or its live scene stands over it,
    // and where neither exists yet this ground -- never the
    // desktop through a clear frame, never black -- is what
    // shows until the first frame arrives. It is not a
    // launch picture; a guest with none gets none.
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.view.opaque = YES;
    self.view.layer.cornerRadius = _isMaximized ? LCMaximizedCornerRadius() : LCWindowCornerRadius;
    self.view.layer.cornerCurve = kCACornerCurveContinuous;
    self.view.layer.masksToBounds = YES;
    [self updateWindowCornerMask];

    // No arranged content view: the guest scene is pinned
    // to the window's edges by constraints below and the
    // controls are frame-placed overlays, so the clear
    // full-window views that used to sit under them drew
    // nothing and only joined every layout pass.

    // Resize handle (idea stolen from Notes debugging window).
    // Hidden full screen and in a half, where the frame is the
    // screen's or the split's to decide. A zero-duration long
    // press drives it, not a pan: a pan only begins after the
    // finger has already travelled its recognition threshold,
    // so the corner sat still and then jumped by that much,
    // while this begins on touch-down and every move applies
    // its own delta, 1:1 from the first point. The touch is
    // the handle's alone — it hit-tests above the guest scene
    // and the drag strip, and exclusiveTouch keeps a second
    // finger from joining in — so nothing else competes for
    // the drag once it lands in the grab area.
    UILongPressGestureRecognizer *resizeGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(resizeWindow:)];
    resizeGesture.minimumPressDuration = 0;
    resizeGesture.numberOfTouchesRequired = 1;
    resizeGesture.allowableMovement = CGFLOAT_MAX;
    resizeGesture.cancelsTouchesInView = YES;
    resizeGesture.delaysTouchesBegan = NO;
    resizeGesture.delaysTouchesEnded = NO;
    self.resizeHandle = [[ResizeHandleView alloc] initWithFrame:CGRectMake(self.view.frame.size.width - LCResizeHandleSize, self.view.frame.size.height - LCResizeHandleSize, LCResizeHandleSize, LCResizeHandleSize)];
    self.resizeHandle.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleTopMargin;
    self.resizeHandle.alpha = (_isMaximized || self.snapSlot != 0) ? 0.0 : 1.0;
    self.resizeHandle.exclusiveTouch = YES;
    [self.resizeHandle addGestureRecognizer:resizeGesture];
    [self.view addSubview:self.resizeHandle];
    ((LCWindowView *)self.view).resizeHandle = self.resizeHandle;

    self.view.layer.borderWidth = _isMaximized ? 0.0 : 1.0;
    self.view.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.18].CGColor;

    [self addChildViewController:_appSceneVC];
    [self.view insertSubview:_appSceneVC.view atIndex:0];
    [_appSceneVC didMoveToParentViewController:self];
    _appSceneVC.view.translatesAutoresizingMaskIntoConstraints = NO;
    _appSceneVC.view.backgroundColor = UIColor.systemBackgroundColor;
    _appSceneVC.view.opaque = YES;

    // The drag strip: a transparent view over the content's whole
    // top edge, above the guest scene and below the capsule (added
    // after setup) and the resize handle. It shows the app through
    // it — the guest is told to keep this strip clear, so its own
    // top UI sits below it — and takes the touches that drag the
    // window, which a gesture on the window itself never sees
    // because scene touches go straight to the guest. The faintest
    // tint, not fully clear: fully clear views do not claim touches
    // in this window stack (see the tap-outside scrim). Touches
    // below the strip are the app's, untouched. Full screen the
    // strip hides and the app has its whole top edge.
    UIView *topStrip = [[UIView alloc] initWithFrame:CGRectMake(0, 0, self.view.bounds.size.width, LCWindowTopStripHeight)];
    topStrip.backgroundColor = LCChromeClaimColor();
    topStrip.hidden = _isMaximized;
    // A pan, as in #97: it begins only once the finger
    // travels, so a tap or a stationary press on the strip
    // does nothing at all -- no window popped out of its
    // half, no controls dismissed, no entrance animation
    // cancelled by a touch that never meant to drag. The
    // zero-duration long press that replaced it began on
    // touch-down and ran moveWindow:'s whole Began side
    // (promote the split partner, resize under the finger,
    // dismiss the lights) for every touch that merely
    // landed here. The strip's ground is still the
    // window's by construction -- the window view's hit
    // test hands it to the strip itself (see LCWindowView),
    // so the desktop under the window is never offered the
    // touch -- and a stationary press is kept from every
    // ancestor recognizer by the failure requirement in
    // the delegate, not by recognizing early. No
    // exclusiveTouch either: the pan takes one finger, and
    // a second finger's tap on the capsule or the guest
    // is not this strip's to block.
    UIPanGestureRecognizer *moveGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
    moveGesture.minimumNumberOfTouches = 1;
    moveGesture.maximumNumberOfTouches = 1;
    // The controller arbitrates the strip's drag against
    // the capsule's press, and refuses simultaneity with
    // everything else (see the delegate).
    moveGesture.delegate = self;
    self.topStripGesture = moveGesture;
    [topStrip addGestureRecognizer:moveGesture];
    [self.view addSubview:topStrip];
    self.topStripView = topStrip;
    ((LCWindowView *)self.view).topStripView = topStrip;
    [self.view bringSubviewToFront:self.resizeHandle];

    [self updateVerticalConstraintsAnimated:NO];
    [NSLayoutConstraint activateConstraints:@[
        [_appSceneVC.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_appSceneVC.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];

    [self updateOriginalFrame];

}

/// Which corners round: all of them on a floating window, only
/// the ones facing the divider in a half (the outer corners run
/// off the screen, which rounds them itself), and full screen
/// none at rest -- square to the glass, which rounds them
/// itself, exactly as a half's outer corners stand. The
/// display's own radius is the flight's full-screen
/// endpoint only -- where growing travels to and shrinking
/// starts from; the square corners are the landed form,
/// never a flight endpoint:
/// standing at it full screen cut the corners out of a
/// window, and the guest, told the same radii, cut its own
/// corners inside them -- a frame round a full-screen
/// window that was not there when the corners stood square.
/// This is also where the guest scene's corners are synced to the window's: the scene
/// is told the same per-corner radii (the window's where a
/// corner rounds, 0 where it does not) and its views clip to
/// the same masked corners, so growing the window does not
/// leave black corners where the guest still drew square ones.
/// Every state change — snap, restore, maximize either way,
/// drag out of a half, swap, promote — passes through here,
/// inside its animation where it has one, so the layers
/// animate with the window. The radius itself is animated
/// explicitly below while a frame transition stands: a
/// cornerRadius written inside a UIView animation block is
/// not interpolated by UIKit (it is not a UIView property),
/// so the model value landed whole on the first frame and
/// the corners jumped sharp (or round) ahead of the frame
/// still travelling -- the switch's pointed corners. One
/// CABasicAnimation per layer, on the frame's own clock and
/// curve, from wherever the presentation layer stands, is
/// the interpolation the block never gave it.
- (void)updateWindowCornerMask {
    CACornerMask all = kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner | kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner;
    CACornerMask maskedCorners;
    if (self.isMaximized || self.snapSlot == 0) {
        maskedCorners = all;
    } else {
        UIView *hostView = self.view.superview;
        BOOL stacksVertically = !hostView || hostView.bounds.size.height >= hostView.bounds.size.width;
        BOOL isFirst = self.snapSlot == 1;
        if (stacksVertically) {
            maskedCorners = isFirst
                ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
                : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
        } else {
            maskedCorners = isFirst
                ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner)
                : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
        }
    }
    // Full screen at rest stands square (above); the
    // display radius is only the flight's full-screen
    // endpoint -- where the growing flight's corners
    // travel to, and (below) where a shrinking flight's
    // corners start from -- and the landing's re-sync --
    // transition over, this same method -- stands them
    // square and pushes the guest square radii with it.
    // The snap from display radius to square lands at
    // the full glass, where the difference is off the
    // display's own rounded corners and cannot show.
    // The square rest form is a landing, not an endpoint:
    // a flight that started interpolating from it would
    // leave full screen with pointed corners rounding
    // only as the frame shrank away from the glass.
    CGFloat radius = self.isMaximized
        ? (self.isWindowFrameTransitioning ? LCMaximizedCornerRadius() : 0)
        : LCWindowCornerRadius;
    // Standing whole outside a transition: every layout,
    // settings diff and divider move re-asked this, and
    // each ask allocated the layer walk, re-read the
    // presentation layers and re-wrote the same corners,
    // border and guest radii. Anything not already as it
    // should stand -- a fresh content view, a turned
    // split, an exit path's masks -- falls through whole.
    if (!self.isWindowFrameTransitioning
        && self.view.layer.maskedCorners == maskedCorners
        && self.view.layer.cornerRadius == radius
        && self.view.layer.borderWidth == (self.isMaximized ? 0 : 1)
        && self.view.layer.masksToBounds
        && self.appSceneVC.view.layer.cornerRadius == radius
        && self.appSceneVC.view.layer.maskedCorners == maskedCorners
        && self.appSceneVC.view.clipsToBounds
        && (!self.appSceneVC.contentView
            || (self.appSceneVC.contentView.layer.cornerRadius == radius
                && self.appSceneVC.contentView.layer.maskedCorners == maskedCorners
                && self.appSceneVC.contentView.clipsToBounds))) {
        return;
    }
    // Where the corners stand on the glass right now, read
    // before any model value below is written: after the
    // write the presentation layer reads the target whole
    // (nothing animates cornerRadius yet), and an explicit
    // animation from there to there interpolates nothing.
    NSArray<CALayer *> *cornerLayers = @[self.view.layer,
                                         self.appSceneVC.view.layer,
                                         self.appSceneVC.contentView.layer ?: [NSNull null]];
    NSMutableArray<NSNumber *> *cornerFrom = [NSMutableArray array];
    for (CALayer *layer in cornerLayers) {
        CGFloat from = [layer isKindOfClass:CALayer.class]
            ? (layer.presentationLayer ? layer.presentationLayer.cornerRadius
                                       : layer.cornerRadius)
            : radius;
        // Leaving full screen, a layer standing at the
        // square rest form (or anywhere below the small
        // window's radius) is not where the flight starts:
        // the corners on the glass are the display's own,
        // the glass rounding the square window itself, so
        // the interpolation starts at that display radius
        // and comes back to 28 with the frame, as it did
        // before the rest form went square. Only the
        // recorded start changes -- the model value below
        // still lands on 28 and the animation still runs
        // on the frame's clock. A layer caught mid-flight
        // at or above 28 keeps its presentation radius, so
        // an interrupted flight resumes from the glass.
        if (self.isWindowFrameTransitioning && !self.isMaximized
            && from < LCWindowCornerRadius) {
            from = LCMaximizedCornerRadius();
        }
        [cornerFrom addObject:@(from)];
    }
    if (self.view.layer.maskedCorners != maskedCorners) {
        self.view.layer.maskedCorners = maskedCorners;
    }
    // Mid-transition this method owns the host's radius too
    // (the state changes no longer write it inside their
    // animation blocks, where it landed whole on frame
    // one); outside one a windowed window's radius is not
    // reset here, so an entrance animation growing it out
    // of an icon keeps the radius it is animating. A
    // full-screen window's square corners are re-asserted
    // at every pass, transition or not: every door into
    // full screen passes through here, and no door may
    // leave the flight's display radius standing.
    // The border is this method's too, for the same
    // reason: the small window's white hairline was
    // cleared only inside the maximize toggle's
    // animation, so any other door that stood a window
    // full screen with it still on drew that white frame
    // round all four edges. Full screen has no border;
    // windowed, the hairline stands.
    // Masks-to-bounds is re-asserted: the exit path turns
    // it off, and no window may come back without it.
    if ((self.isWindowFrameTransitioning || self.isMaximized)
        && self.view.layer.cornerRadius != radius) {
        self.view.layer.cornerRadius = radius;
    }
    CGFloat borderWidth = self.isMaximized ? 0 : 1;
    if (self.view.layer.borderWidth != borderWidth) {
        self.view.layer.borderWidth = borderWidth;
    }
    if (!self.view.layer.masksToBounds) {
        self.view.layer.masksToBounds = YES;
    }
    // Growing to full screen, the guest's own radii wait for
    // the landing: pushed now, the scene would draw display
    // corners inside a window still small, and the cut-outs
    // would show the window's background at all four corners
    // for the whole flight. The layers here clip at the
    // interpolating radius, which is the shape on the glass;
    // the completion's re-sync pushes the guest its square
    // corners once the frame stands there. Shrinking pushes
    // at once: the guest's smaller corners sit inside the
    // clip the whole way down, so nothing shows through.
    BOOL deferGuestRadii = self.isWindowFrameTransitioning && self.isMaximized;
    [self.appSceneVC setSceneCornerRadiiTopLeft:(maskedCorners & kCALayerMinXMinYCorner) ? radius : 0
                                     bottomLeft:(maskedCorners & kCALayerMinXMaxYCorner) ? radius : 0
                                    bottomRight:(maskedCorners & kCALayerMaxXMaxYCorner) ? radius : 0
                                       topRight:(maskedCorners & kCALayerMaxXMinYCorner) ? radius : 0
                                  maskedCorners:maskedCorners
                            layerCornerRadius:radius
                                   pushToScene:!deferGuestRadii];
    if (self.isWindowFrameTransitioning) {
        for (NSUInteger i = 0; i < cornerLayers.count; i++) {
            CALayer *layer = cornerLayers[i];
            if (![layer isKindOfClass:CALayer.class]) continue;
            CGFloat from = cornerFrom[i].doubleValue;
            if (fabs(from - radius) < 0.01) continue;
            CABasicAnimation *corner = [CABasicAnimation animationWithKeyPath:@"cornerRadius"];
            corner.fromValue = @(from);
            corner.toValue = @(radius);
            corner.duration = LCWindowTransitionDuration;
            corner.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
            [layer addAnimation:corner forKey:@"lcWindowCornerRadius"];
        }
    }
}

// Stolen from UIKitester
- (UIView *)scaleSliderViewWithTitle:(NSString *)title min:(CGFloat)minValue max:(CGFloat)maxValue value:(CGFloat)initialValue stepInterval:(CGFloat)step {
    UIView *containerView = [[UIView alloc] init];
    containerView.translatesAutoresizingMaskIntoConstraints = NO;
    containerView.exclusiveTouch = YES;

    UIStackView *stackView = [[UIStackView alloc] init];
    stackView.axis = UILayoutConstraintAxisVertical;
    stackView.spacing = 0.0;
    stackView.translatesAutoresizingMaskIntoConstraints = NO;
    [containerView addSubview:stackView];

    [NSLayoutConstraint activateConstraints:@[
        [stackView.topAnchor constraintEqualToAnchor:containerView.topAnchor constant:10.0],
        [stackView.bottomAnchor constraintEqualToAnchor:containerView.bottomAnchor constant:-8.0],
        [stackView.leadingAnchor constraintEqualToAnchor:containerView.leadingAnchor constant:16.0],
        [stackView.trailingAnchor constraintEqualToAnchor:containerView.trailingAnchor constant:-16.0]
    ]];

    UILabel *label = [[UILabel alloc] init];
    label.text = title;
    label.tag = 1;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    label.font = [UIFont boldSystemFontOfSize:12.0];
    [stackView addArrangedSubview:label];

    Class sliderClass = PrivClass(_UIPrototypingMenuSlider);
    UISlider *slider = sliderClass ? [[sliderClass alloc] init] : [[UISlider alloc] init];
    slider.minimumValue = minValue;
    slider.maximumValue = maxValue;
    slider.value = initialValue;
    if ([slider respondsToSelector:@selector(setStepSize:)]) {
        [(_UIPrototypingMenuSlider *)slider setStepSize:step];
    }

    NSLayoutConstraint *sliderHeight = [slider.heightAnchor constraintEqualToConstant:40.0];
    sliderHeight.active = YES;

    [stackView addArrangedSubview:slider];

    [slider addTarget:self action:@selector(scaleSliderChanged:) forControlEvents:UIControlEventValueChanged];

    return containerView;
}

- (void)scaleSliderChanged:(_UIPrototypingMenuSlider *)slider {
    // The same value asks for nothing: no transform write,
    // no label, no scene settings round behind it. A real
    // change still syncs on the move, undebounced.
    if (slider.value == self.scaleRatio) return;
    self.scaleRatio = slider.value;
    self.appSceneVC.scaleRatio = _scaleRatio;
    // The menu shows the scale as it changes, as in the screenshot.
    UILabel *label = (UILabel *)[slider.superview viewWithTag:1];
    if ([label isKindOfClass:UILabel.class]) {
        NSString *text = [NSString stringWithFormat:@"%@ %.2f", @"lc.multitask.scale".loc, slider.value];
        if (![label.text isEqualToString:text]) label.text = text;
    }
    if (self.appSceneVC.usesHostingControllerAPI) {
        self.appSceneVC.contentView.transform = CGAffineTransformMakeScale(_scaleRatio, _scaleRatio);
    } else {
        self.appSceneVC.contentView.layer.sublayerTransform = CATransform3DMakeScale(_scaleRatio, _scaleRatio, 1.0);
    }
    __weak typeof(self) weakSelf = self;
    [self.appSceneVC updateFrameWithSettingsBlock:^(UIMutableApplicationSceneSettings *settings) {
        if (weakSelf.isMaximized) {
            [weakSelf updateMaximizedSafeAreaWithSettings:settings];
        } else {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }
    }];
}

@end
