#import "DecoratedAppSceneViewController.h"
#import "ResizeHandleView.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "AppSceneViewController.h"
#import "UIKitPrivate+MultitaskSupport.h"
#import "PiPManager.h"
#import "VirtualWindowsHostView.h"
#import "../LiveContainer/Localization.h"
#import "utils.h"
#import "LCSharedUtils.h"
#include <notify.h>

// The strip along the top of a window that drags it, as in
// zContainer: a transparent view over the content's top edge — the
// app shows through it and is told to keep it clear (see
// applyWindowedInsetsToSettings:) — with the traffic-light capsule
// floating over its leading end. There is no window bar; the
// capsule is the only window control. The strip is a real view
// above the guest scene, not a gesture on the window: touches on
// the scene go straight to the guest, past the window, so a
// window-level gesture never sees a drag that starts on the app
// (which is why the strip used to feel missing), while a view above
// the scene provably receives its touches, as the tap-outside
// scrim does. Full screen there is no strip and no drag.
static const CGFloat LCWindowTopStripHeight = 44;
// The resize handle's invisible square inside the window's
// bottom-right corner. The drawn arc sits in its bottom-right
// 28 points (ResizeHandleView anchors it there), so growing
// the square only grows the grab area inward, never the arc.
// It used to be 44, and clear: in this window stack a fully
// clear view does not claim touches over the guest scene (see
// the drag strip and the tap-outside scrim), so in practice
// only the arc itself grabbed, a few points wide at the very
// corner. The handle now carries the same faint tint as the
// strip, so the whole square claims its touches, and
// LCWindowView below lets it also take touches a little past
// the corner, where fingers aiming at the arc often land.
// 38 inside plus 12 past the corner is a 50-point grab in
// each direction (60 read too greedy on device, eating the
// guest's bottom-right controls; 50 is the settled size):
// bigger than the old clear 44 in effect, since tinted it
// is claimable over its whole square, which the clear 44
// never was — while the 64-plus-28 (92) it briefly was
// swallowed the guest's bottom-right buttons outright. The
// arc's own square is the bottom-right 28, so 38 still
// leaves 10 points of grab inward of it on the top and
// left, and 12 past the corner still catches a finger
// landing just outside the arc (drawn ~6 points inside the
// edge) without reaching far into whatever sits behind the
// window. The guest keeps everything outside the corner
// 38x38. The drawn arc itself is unchanged.
static const CGFloat LCResizeHandleSize = 38;
static const CGFloat LCResizeHandleOuterSlop = 12;
// How far past the expanded capsule a touch still counts as
// the nearest button's, and the size of each button's own hit
// frame, centred on its 18-point dot. The dots pitch 24
// points apart, so the frames overlap and the capsule's hit
// test gives the touch to the nearest centre; the frames'
// size is what VoiceOver and touch-up-inside see.
static const CGFloat LCLightsExpandedSlopX = 16;
static const CGFloat LCLightsExpandedSlopY = 14;
// The expanded capsule reaches further right and down than
// left and up: the green (full-screen) dot is the rightmost
// button and the one fingers overshoot, so its side gets
// 22 points of slop and the capsule's underside 18, while
// the left/top keep 16/14. The capsule's position does not
// move; only its hit ground grows on the green side.
static const CGFloat LCLightsExpandedSlopRight = 22;
static const CGFloat LCLightsExpandedSlopBottom = 18;
static const CGSize LCLightsButtonHitSize = {32, 44};
// The pressed dot's light: white at this alpha over the dot's own
// colour -- a touch further than the 35% that read as nothing on
// device, still short of washed out.
static const CGFloat LCTrafficPressLightAlpha = 0.42;
static const CGFloat LCWindowCornerRadius = 28;

/// This screen's own corner radius, as iOS gives it (the same key the
/// Home Screen's dock reads, HomeMetrics.systemDisplayCornerRadius),
/// 0 where it does not. A full-screen window's picture shrinks with
/// these corners; the window itself stands square behind the glass.
static CGFloat LCDisplayCornerRadius(void) {
    static CGFloat radius = -1;
    if (radius < 0) {
        radius = 0;
        UIScreen *screen = UIScreen.mainScreen;
        NSString *key = @"_displayCornerRadius";
        if ([screen respondsToSelector:NSSelectorFromString(key)]) {
            id value = [screen valueForKey:key];
            if ([value isKindOfClass:NSNumber.class]) radius = [value doubleValue];
        }
    }
    return radius;
}
// Tucking a floating window into the screen edge (zc2.0 side pull): past
// half the window out of the safe area, or flung sideways, it tucks away
// leaving a sliver with a glass handle; a tap or pull brings it back.
static const CGFloat LCStashTabWidth = 30.0;
static const CGFloat LCStashFlingVelocity = 1100.0;
static const CGFloat LCStashOffscreenShare = 0.5;
static const CGFloat LCStashReturnMargin = 6.0;
// Going into / coming out of the multitask dock: the window's picture
// travels to/from its icon in the dock (zc's flyer animation).
static const NSTimeInterval LCDockAnimationDuration = 0.45;
static const CGFloat LCDockFadeShare = 0.35;
// The quick bar off, a small window goes into its Home Screen icon
// the macOS way (the genie, 神奇缩放) -- as ONE picture, not a sheet
// of strips. The strip versions stuttered frame by frame on device
// twice over (48 bands, then fewer in two stages), and the cost was
// structural, not a parameter: the flattened picture of a remote
// guest scene can come back without the guest in it, and the
// fallback then animated two dozen live snapshot trees -- the
// guest's remote host layer and the traffic lights' glass backdrop
// cloned per band, each clipped and group-faded, so the render
// server re-composited the remote scene and re-blurred the glass
// per band per frame -- on top of a synchronous drawViewHierarchy
// capture on the main thread before the first frame and well over
// ten thousand keyframe values (bands x position/transform/opacity
// x samples, every transform a perspective matrix for the server
// to decompose) in one transaction. No layout ran per frame and
// the guest itself was hidden; the sheet alone was the load.
//
// So the shape is carried by a single quad instead: the same one
// snapshot picture the dock flyer already animates smoothly
// (pictureOfWindow), its leading edge setting off first, stretching
// to the icon and standing there icon-narrow as the neck while the
// far edge still stands wide, then the far edge accelerating in --
// a trapezoid with the genie's stretch, neck and suck, if not its
// curved funnel. One layer tree, three keyframe animations, a few
// dozen values, no capture beyond the snapshot the flyer takes:
// smooth first, Mac-like as far as one quad goes.
static const NSTimeInterval LCGenieDuration = 0.55;
// Shape samples handed to the one layer as keyframes. The easings
// below are smoothsteps, so linear steps between 17 samples over
// 0.55s change speed by less than a frame can show; denser sampling
// was the strip versions' habit and buys nothing on one quad.
static const NSInteger LCGenieSampleCount = 17;
// How much of the trip the picture fades over. Into a showing
// icon only the last tenth, where the icon's own art takes over.
// Across pages there is no art to hand over to -- the floating
// small window is sucked to a small empty rect a third of the
// way down the glass (lc_crossPageGenieRectInHost:) -- so the
// fade carries the last 38 percent instead, and the neck is
// gone before it can be seen to land on nothing. Same picture,
// same keyframes, one number different: nothing else is taken,
// timed or blurred for the cross-page trip.
static const CGFloat LCGenieIconFadeShare = 0.10;
static const CGFloat LCGenieCrossPageFadeShare = 0.38;
// The empty rect that trip is sucked into: 28 points square,
// well under an icon, since nothing stands there to become.
static const CGFloat LCGenieCrossPageSide = 28.0;

/// Smoothstep, clamped: the genie's one easing, bent per edge below.
static CGFloat LCGenieSmooth(CGFloat u) {
    u = MIN(MAX(u, 0), 1);
    return u * u * (3 - 2 * u);
}
// The gap between the two halves of a split screen, where the
// divider pill sits. Kept narrow; the divider's touch area reaches
// into the windows around the pill instead.
static const CGFloat LCSplitGap = 4;
// The least room a half of a split screen gets along the split,
// which bounds how far the divider slides.
static const CGFloat LCSplitMinimumLength = 160;
// How close to an edge the finger has to come for a dragged window
// to snap there, as zContainer's snap manager has it. The bottom's
// reaches furthest, since a finger holding a tall window's top
// strip can't get near the bottom edge.
static const CGFloat LCSnapTopZone = 44;
static const CGFloat LCSnapBottomZone = 110;
static const CGFloat LCSnapSideZone = 40;
// Leaving a snap zone takes travelling 24 points back out
// of it (bottom 110 -> 134, top 44 -> 68, side 40 -> 64):
// with one boundary, a finger resting near it flickered
// the preview in and out on every move, and each flicker
// restarted the preview's blur animation — the stutter
// dragging toward the lower half. Entering still takes
// the zones above; only leaving is lazier.
static const CGFloat LCSnapExitHysteresis = 24;
// How long the controls stay expanded when a window first opens,
// before shrinking back to the small capsule on their own. That is
// the only timed collapse: controls opened by hand stay until
// something else is touched. Full screen is no different: the
// small capsule stays showing below the clock, never hidden.
static const NSTimeInterval LCControlsFirstOpenDuration = 6.0;
// The resize handle draws itself in the Home indicator's
// luma-dodging material (ResizeHandleView, as zContainer):
// black over a light guest, white over a dark one, gray
// while it cannot tell. No snapshot sampling here.
// A touch inside the guest app goes straight to it, past this
// window, so the guest says so with a Darwin notification named
// for its container, as zContainer's guest hook does
// (UIApplication sendEvent: posting
// "com.kdt.ncontainer.windowTouched.<dataUUID>"), and the
// controls collapse for it without the touch being touched.
static const char *LCWindowTouchedNotificationPrefix = "com.kdt.ncontainer.windowTouched.";
// How far in from each screen edge a full-screen window's sensor strip
// reaches: enough for a finger starting at the edge, narrow enough that the
// guest keeps its own edge controls. The left strip only claims a touch when
// the guest is not confirmed able to go back; the right always goes home.
static const CGFloat LCZoomEdgeStripWidth = 24;
// The first half's share of the screen along the split, shared by
// the two snapped windows and the divider between them. A new pair
// starts even; the divider moves it; swapping flips it.
static CGFloat LCSplitRatio = 0.5;

/// A window's outer view. Its one job beyond UIStackView's is
/// the resize handle's reach past the window's bottom-right
/// corner: a finger aiming at the arc, which sits a few points
/// inside the corner, often lands just outside the window,
/// where the desktop or the guest behind would take it. As
/// zContainer's LCWindowView does, the window claims that
/// strip and hands it to the handle. Nowhere while the handle
/// doesn't show, as full screen or in a half.
@interface LCWindowView : UIStackView
@property(nonatomic, weak) UIView *resizeHandle;
@end

@implementation LCWindowView
- (CGRect)resizeGrabArea {
    UIView *handle = self.resizeHandle;
    if (!handle || handle.hidden || handle.alpha < 0.01 || !handle.userInteractionEnabled) {
        return CGRectNull;
    }
    CGRect area = handle.frame;
    area.size.width += LCResizeHandleOuterSlop;
    area.size.height += LCResizeHandleOuterSlop;
    return area;
}

- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return [super pointInside:point withEvent:event]
        || CGRectContainsPoint([self resizeGrabArea], point);
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (!self.hidden && self.alpha >= 0.01 && self.userInteractionEnabled
        && CGRectContainsPoint([self resizeGrabArea], point)) {
        return self.resizeHandle;
    }
    return [super hitTest:point withEvent:event];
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
static UIImage *LCTrafficGreenGlyph(BOOL inward) {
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
@interface LCTrafficLightButton : UIButton
/// How far past this button's right edge a touch still
/// counts as inside it. The green button carries the
/// capsule's wider right slop (22); the others keep 16.
@property(nonatomic) CGFloat rightSlop;
@end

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
/// leaving each button only its own small square (as zContainer's
/// capsule does). While closed the buttons are disabled and the
/// capsule as a whole takes the tap that expands it.
@interface LCTrafficLightsView : UIView
@property(nonatomic) NSArray<UIButton *> *buttons;
@property(nonatomic) BOOL expanded;
@end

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

/// Holds the capsule's long-press menu where the capsule is,
/// undoing the safe-area clamp that drops it when the window
/// fills the screen.
///
/// The menu is entirely the system's UIContextMenuInteraction,
/// and the anchor it is handed is right: full screen the window
/// stands at the screen's own origin (the zoom cover's bounds),
/// so the capsule converts to the window exactly where it is
/// drawn. What moves is the system's own platter layout, which
/// has no public opt-out (no margins, anchor or clamp switch; a
/// targeted preview is laid out by the same platter, a target
/// above the clamp is clamped to the same minimum, and padding
/// inside the preview is clamped with it -- the dock's
/// calibrator, HomeDockContextMenuCalibrator, has the whole
/// story): the lifted copy is laid out inside the safe area
/// with padding of its own around it. Full screen the capsule
/// deliberately stands in that unsafe band -- its top a few
/// points under the status bar's height, well above the safe
/// area's top (see layoutTrafficLightsAnimated:) -- so on the
/// long press the system pushes the platter, and the menu under
/// it, a status bar's worth down the screen. A small window's
/// capsule ordinarily stands clear of the band and never moves,
/// which is why only the maximized menu read wrong. Moving the
/// capsule itself down to suit was ruled out, a proxy preview
/// drawn above its own legal rect would leave the menu hanging
/// a clamp's width below the lights, and a button or hand-drawn
/// menu would lose the lifted capsule, the title and the
/// slider's own presentation.
///
/// The first two rounds here cancelled the clamp by feedback:
/// a display link read the platter's presentation centre every
/// frame and set the container's transform against it, the
/// second round adding a frame of measured velocity. On device
/// the menu still went down and then up, and by construction it
/// had to: a correction sampled in a display-link callback is
/// committed for a later render than the one sampled (the
/// link's targetTimestamp is when the frame being prepared
/// shows, not a promise that this callback's transaction makes
/// that frame), the container's first frame can render before
/// any callback has seen it, and a spring's velocity between
/// the sampled frame and the shown one is not the velocity
/// measured. No horizon fixes a loop whose delay is not known
/// to the frame; it only changes the size of the dip.
///
/// So nothing is fed back any more. The clamp's whole travel is
/// known the moment the system lays the menu out -- the
/// platter's model centre against the capsule's, measured, not
/// guessed -- and the counter-shift is handed to the very
/// animation that carries the travel, so the render server
/// interpolates the two together in every frame, including the
/// first:
///
/// 1. In the delegate's willDisplay, an animations block is
///    added to the system's own animator
///    (UIContextMenuInteractionAnimating addAnimations:). It
///    runs inside the presentation's animation context, after
///    the container and platter are set up and before that
///    transaction renders, so setting the container's
///    transform to the measured shift there animates it with
///    the morph's own duration, curve or spring, scrub and
///    all. Dismissal is the same block in reverse.
/// 2. Should that block run before the platter's model stands
///    clamped (the order inside UIKit's presentation is not
///    documented), a bounded display link -- detection only,
///    never correction -- waits for the model to stand final
///    and then copies the morph's own CAAnimation off the
///    platter's layer chain (the position animation whose
///    travel is the clamp, where one can be recognised) onto
///    the container, key path and endpoints swapped for the
///    counter-shift but begin time, duration, timing function
///    or spring kept whole. Added a frame late it still
///    evaluates at the morph's own clock, so from that frame
///    on the two cancel exactly rather than approximately.
/// 3. Only if neither can be had does the settled menu get the
///    shift outright at the entrance's completion, logged as
///    the fallback it is -- the menu at least stands against
///    the lights, and the log says which path a device took.
///
/// The container is the view shifted because it is the one view
/// the system is not animating, and its full-screen backdrop is
/// shifted back by the same amount in the same animation, so no
/// undimmed strip opens at the bottom. While the entrance runs
/// the link also checks the container's model transform once a
/// frame: a layout pass of the system's that reset it would
/// otherwise land as a jump when the animation is removed, and
/// writing the model back under a running animation changes
/// nothing on the glass.
///
/// Narrower than the dock's, on purpose. Only the height is
/// held: the clamp that bites here is the top one, and the
/// menu's own leading margin is the system's to keep. And the
/// watch only starts when the capsule stands in or just under
/// the unsafe top band with the screen's lower half free under
/// it -- full screen, the top split half (the same band, the
/// same drop), a small window dragged to the very top -- where
/// the menu provably opens below the capsule and fits. A
/// capsule anywhere else is left entirely to the system,
/// including every place the system relocates a platter so its
/// menu fits at all; pinning one of those could push the menu
/// off the screen. The link pauses once the entrance completes
/// and runs again only to see the dismissal's container leave,
/// so it costs a second or so of hierarchy checks per menu and
/// nothing while the menu simply stands, slider and all; the
/// counter-shift itself is one render-server animation, no
/// per-frame work at all.
///
/// The private hierarchy is found by name where it can be and
/// by shape where it cannot, in the dock's tiers, so a rename
/// degrades rather than breaks. If nothing is found, or the
/// model asks for more shift than any top clamp could need,
/// nothing is touched and the menu is exactly the system's,
/// clamp and all. Every outcome is written to the [LCNav] log,
/// since none of this can be seen from anywhere but the device.
@interface LCLightsMenuAnchor : NSObject
/// The menu was asked for on this capsule (the long press
/// recognised, before even the highlight lifts): record where
/// the capsule stands and, if that is in the top band, start
/// looking for the system's container, so it is already known
/// when the presentation begins.
- (void)beginForCapsule:(UIView *)capsule;
/// The menu itself is about to display: the counter-shift is
/// added to the system's own animator, and the detection link
/// gets its time over as the second path.
- (void)menuWillDisplayForCapsule:(UIView *)capsule
                         animator:(id<UIContextMenuInteractionAnimating>)animator;
/// The menu is going away: the shift is handed back inside the
/// dismissal's own animator, so it walks back with the platter
/// instead of landing the capsule a clamp's width high.
- (void)menuWillEndWithAnimator:(id<UIContextMenuInteractionAnimating>)animator;
/// Ends the watch now, restoring anything shifted.
- (void)stop;
@end

/// The most height any top safe-area clamp could ask for: the
/// capsule stands a status bar's height less a few points
/// down, the safe area and the system's padding end a little
/// below that, and no phone or pad puts the two more than this
/// far apart. Asked for more, the view measured is not the
/// capsule's platter, and it is left alone.
static const CGFloat LCLightsMenuMaximumShift = 88;
/// The copied morph animation's key on the container and its
/// backdrops, so cleanup can take exactly it back off.
static NSString *const LCLightsMenuShiftKey = @"lcLightsMenuShift";

@implementation LCLightsMenuAnchor {
    CADisplayLink *_displayLink;
    __weak UIWindow *_sourceWindow;
    /// The capsule's centre in the source window, as the menu
    /// was asked for -- fixed for the menu, so a collapse or a
    /// layout pass behind it cannot move the target.
    CGPoint _targetCenter;
    CGSize _capsuleSize;
    CFTimeInterval _beganAt;
    /// When willDisplay reported the menu, or 0 through the
    /// highlight: before it, only an animation provably
    /// carrying the clamp's own travel may be copied, since a
    /// highlight's lift is not the menu's morph.
    CFTimeInterval _menuDisplayAt;
    /// When the dismissal began, or 0 while the menu stands.
    CFTimeInterval _endingAt;
    __weak UIView *_container;
    __weak UIView *_platter;
    CFTimeInterval _containerSeenAt;
    CGAffineTransform _containerBase;
    /// The container's full-screen backdrop views and the
    /// transforms they were found with, held strongly only
    /// until cleanup.
    NSArray<UIView *> *_backdrops;
    NSArray<NSValue *> *_backdropBases;
    /// The measured counter-shift, once installed by any path.
    CGFloat _appliedShiftY;
    BOOL _installed;
    /// How many times a container left the window soon after
    /// appearing and was looked for again: the highlight's
    /// container being swapped for the menu's must not end the
    /// watch, but a dismissal must.
    NSInteger _containerLosses;
    BOOL _didLogMissing;
    BOOL _didLogWildShift;
    BOOL _didLogReset;
}

- (void)beginForCapsule:(UIView *)capsule {
    [self stop];
    UIWindow *window = capsule.window;
    if (!window || capsule.bounds.size.width < 1) return;
    CGRect rect = [capsule convertRect:capsule.bounds toView:window];
    // In or just under the unsafe top band, with the screen's
    // lower half free below: the one place the clamp drops the
    // menu and the menu still provably fits under the capsule.
    // Anywhere else the system is left alone whole -- a small
    // window standing clear, the bottom half, and every
    // relocation the system makes so a menu fits at all.
    if (CGRectGetMinY(rect) >= window.safeAreaInsets.top + 24
        || CGRectGetMaxY(rect) > window.bounds.size.height * 0.45) {
        return;
    }
    _sourceWindow = window;
    _targetCenter = CGPointMake(CGRectGetMidX(rect), CGRectGetMidY(rect));
    _capsuleSize = rect.size;
    _beganAt = CACurrentMediaTime();
    _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    _displayLink.preferredFrameRateRange = CAFrameRateRangeMake(60, 120, 120);
    [_displayLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    LCNavLogF(@"[LCNav] lights menu: capsule %.0f,%.0f %.0fx%.0f safeTop %.0f, holding its height",
              rect.origin.x, rect.origin.y, rect.size.width, rect.size.height,
              window.safeAreaInsets.top);
}

- (void)menuWillDisplayForCapsule:(UIView *)capsule
                         animator:(id<UIContextMenuInteractionAnimating>)animator {
    if (!_displayLink) [self beginForCapsule:capsule];
    if (!_displayLink) return;
    _beganAt = CACurrentMediaTime();
    _menuDisplayAt = _beganAt;
    _endingAt = 0;
    _displayLink.paused = NO;
    __weak typeof(self) weakSelf = self;
    // Inside the presentation's own animation context: the one
    // place a transform written now is carried by the morph
    // itself, first frame included.
    [animator addAnimations:^{
        [weakSelf installInAnimatorBlock];
    }];
    [animator addCompletion:^{
        [weakSelf entranceCompleted];
    }];
}

- (void)menuWillEndWithAnimator:(id<UIContextMenuInteractionAnimating>)animator {
    if (!_displayLink || _endingAt) return;
    _endingAt = CACurrentMediaTime();
    _displayLink.paused = NO;
    if (!_installed || !_container) return;
    __weak typeof(self) weakSelf = self;
    [animator addAnimations:^{
        [weakSelf restoreInAnimatorBlock];
    }];
    [animator addCompletion:^{
        [weakSelf stop];
    }];
}

- (void)stop {
    [self restore];
    [_displayLink invalidate];
    _displayLink = nil;
    _container = nil;
    _platter = nil;
    _backdrops = nil;
    _backdropBases = nil;
    _appliedShiftY = 0;
    _installed = NO;
    _menuDisplayAt = 0;
    _endingAt = 0;
    _containerLosses = 0;
    _didLogMissing = NO;
    _didLogWildShift = NO;
    _didLogReset = NO;
}

#pragma mark - Installing the counter-shift

/// The system's container and the capsule's platter inside it,
/// found if they are not known yet. A platter that left without
/// its container -- the highlight's swapped for the menu's --
/// is adopted again.
- (BOOL)locateContainerAndPlatter {
    if (!_container) {
        UIView *found = [self findContainer];
        if (!found) return NO;
        _container = found;
        _containerBase = found.transform;
        _containerSeenAt = CACurrentMediaTime();
        LCNavLogF(@"[LCNav] lights menu: container %@ frame %.0f,%.0f %.0fx%.0f in %@ window",
                  NSStringFromClass(found.class), found.frame.origin.x, found.frame.origin.y,
                  found.frame.size.width, found.frame.size.height,
                  found.window == _sourceWindow ? @"source" : @"other");
    }
    UIWindow *window = _container.window;
    if (!window) return NO;
    if (_platter && _platter.window != window) _platter = nil;
    if (!_platter) [self adoptPlatterIn:_container window:window];
    return _platter != nil;
}

/// The clamp's whole travel, as the counter-shift that undoes
/// it: the capsule's recorded height against the platter's
/// model centre -- where the morph is going, which is exactly
/// what an animation's end point needs, however far the
/// presentation has got. Any shift already on the container is
/// taken back out, so the measure is the system's alone. NAN
/// while there is nothing to measure.
- (CGFloat)modelShiftY {
    UIWindow *window = _container.window;
    if (!window || !_platter) return NAN;
    CGPoint center = [_platter convertPoint:CGPointMake(CGRectGetMidX(_platter.bounds),
                                                         CGRectGetMidY(_platter.bounds))
                                      toView:window];
    CGFloat unshiftedY = center.y - (_container.transform.ty - _containerBase.ty);
    return [self targetCenterIn:window].y - unshiftedY;
}

/// Whether a measured shift is a top clamp's, logging the one
/// wild measure a menu may produce rather than acting on it.
- (BOOL)shiftIsAClamp:(CGFloat)shiftY {
    if (!isfinite(shiftY) || fabs(shiftY) < 0.5) return NO;
    if (fabs(shiftY) > LCLightsMenuMaximumShift) {
        if (!_didLogWildShift) {
            _didLogWildShift = YES;
            LCNavLogF(@"[LCNav] lights menu: model shift %.1f past any clamp, left alone", shiftY);
        }
        return NO;
    }
    return YES;
}

/// Path 1, inside the presentation animator's animations
/// block. The transforms are written plainly -- no disabled
/// actions -- so the animation context the block runs in
/// carries them with the morph's own timing. If the container
/// is not up yet, or the platter's model does not stand clamped
/// yet, nothing is written and the detection link takes the
/// second path; the log says which.
- (void)installInAnimatorBlock {
    if (_endingAt || !_displayLink) return;
    if (![self locateContainerAndPlatter]) {
        LCNavLogF(@"[LCNav] lights menu: animator block before any container/platter, link takes it");
        return;
    }
    CGFloat shiftY = [self modelShiftY];
    if (![self shiftIsAClamp:shiftY]) {
        if (!_installed) {
            LCNavLogF(@"[LCNav] lights menu: animator block with model shift %.1f, link takes it", shiftY);
        }
        return;
    }
    // Already installed through the highlight's own travel, the
    // menu's layout may clamp a little further; the difference
    // is written here too, so the morph carries it rather than
    // the settled menu jumping it.
    if (_installed && fabs(shiftY - _appliedShiftY) < 0.5) return;
    if (!_backdrops.count) [self refreshBackdropsIn:_container window:_container.window];
    // A copied animation still running from the highlight must
    // not fight the animator's own.
    [_container.layer removeAnimationForKey:LCLightsMenuShiftKey];
    for (UIView *backdrop in _backdrops) {
        [backdrop.layer removeAnimationForKey:LCLightsMenuShiftKey];
    }
    _container.transform = CGAffineTransformConcat(_containerBase,
                                                   CGAffineTransformMakeTranslation(0, shiftY));
    for (NSInteger index = 0; index < (NSInteger)_backdrops.count; index++) {
        _backdrops[index].transform = CGAffineTransformConcat(_backdropBases[index].CGAffineTransformValue,
                                                               CGAffineTransformMakeTranslation(0, -shiftY));
    }
    _appliedShiftY = shiftY;
    _installed = YES;
    LCNavLogF(@"[LCNav] lights menu: shift %.1f installed in the system animator, backdrops %ld",
              shiftY, (long)_backdrops.count);
}

/// The dismissal animator's block: the transforms handed back
/// plainly, so the dismissal carries the shift home with the
/// platter. The copied animation of the second path, if one is
/// somehow still running, is taken off first -- the animator's
/// own animation is the one that must show.
- (void)restoreInAnimatorBlock {
    if (!_container) return;
    [_container.layer removeAnimationForKey:LCLightsMenuShiftKey];
    _container.transform = _containerBase;
    for (NSInteger index = 0; index < (NSInteger)_backdrops.count; index++) {
        [_backdrops[index].layer removeAnimationForKey:LCLightsMenuShiftKey];
        _backdrops[index].transform = _backdropBases[index].CGAffineTransformValue;
    }
    _appliedShiftY = 0;
    _installed = NO;
    LCNavLogF(@"[LCNav] lights menu: shift handed back in the dismissal animator");
}

/// Path 2: the morph's own CAAnimation, copied onto the
/// container and its backdrops with the counter-shift as its
/// travel. Begin time, duration and curve or spring are the
/// morph's, so the render server evaluates the two at one
/// clock however late the copy was added. Before willDisplay
/// only an animation whose own travel is the clamp may be
/// copied -- a highlight's lift must not be mistaken for the
/// menu's morph and lock in a partial shift.
- (BOOL)installCopyingMorphAnimationForShift:(CGFloat)shiftY {
    BOOL exactTravel = NO;
    CABasicAnimation *source = [self morphAnimationForShift:shiftY exactTravel:&exactTravel];
    if (!source || (!_menuDisplayAt && !exactTravel)) return NO;
    if (!_backdrops.count) [self refreshBackdropsIn:_container window:_container.window];
    // The model stands at the end, as the system's does; the
    // copied animation is what shows on the way there.
    [self applyShiftY:shiftY];
    _installed = YES;
    [self addCopyOf:source toLayer:_container.layer
              fromY:_containerBase.ty toY:_containerBase.ty + shiftY];
    for (NSInteger index = 0; index < (NSInteger)_backdrops.count; index++) {
        CGFloat baseY = _backdropBases[index].CGAffineTransformValue.ty;
        [self addCopyOf:source toLayer:_backdrops[index].layer fromY:baseY toY:baseY - shiftY];
    }
    LCNavLogF(@"[LCNav] lights menu: shift %.1f copied from %@ %@ begin %+.0fms dur %.2f%@, backdrops %ld",
              shiftY, NSStringFromClass(source.class), source.keyPath,
              source.beginTime ? (source.beginTime - CACurrentMediaTime()) * 1000 : 0,
              source.duration, exactTravel ? @" exact travel" : @"", (long)_backdrops.count);
    return YES;
}

- (void)addCopyOf:(CABasicAnimation *)source toLayer:(CALayer *)layer
            fromY:(CGFloat)fromY toY:(CGFloat)toY {
    CABasicAnimation *copy = [source copy];
    copy.keyPath = @"transform.translation.y";
    copy.fromValue = @(fromY);
    copy.toValue = @(toY);
    copy.byValue = nil;
    copy.additive = NO;
    copy.delegate = nil;
    // Held at its start if the morph's clock has not reached it,
    // gone when it ends: the model already stands shifted.
    copy.fillMode = kCAFillModeBoth;
    copy.removedOnCompletion = YES;
    [layer addAnimation:copy forKey:LCLightsMenuShiftKey];
}

/// The animation carrying the morph, from the platter up to the
/// container: the position animation whose vertical travel is
/// the clamp itself where one can be recognised, then any
/// position, transform or bounds animation of the chain -- one
/// animation context made them all, so their clock is the
/// morph's -- and only last an opacity fade, whose timing the
/// system may keep shorter. Shadow and corner work is not the
/// morph and is never taken.
- (CABasicAnimation *)morphAnimationForShift:(CGFloat)shiftY exactTravel:(BOOL *)outExact {
    CABasicAnimation *best = nil;
    NSInteger bestScore = 0;
    BOOL bestExact = NO;
    for (UIView *view = _platter; view; view = view.superview) {
        for (NSString *key in view.layer.animationKeys) {
            if ([key isEqualToString:LCLightsMenuShiftKey]) continue;
            CAAnimation *animation = [view.layer animationForKey:key];
            if (![animation isKindOfClass:CABasicAnimation.class]) continue;
            CABasicAnimation *basic = (CABasicAnimation *)animation;
            NSString *keyPath = basic.keyPath ?: @"";
            NSInteger score = 0;
            BOOL exact = NO;
            CGFloat travel;
            if ([self yTravel:&travel ofAnimation:basic]) {
                // The platter travels down the clamp; the shift
                // that undoes it is that travel negated.
                exact = fabs(travel + shiftY) < 2;
                score = exact ? 1000 : 500;
            } else if ([keyPath hasPrefix:@"position"] || [keyPath hasPrefix:@"transform"]) {
                score = 300;
            } else if ([keyPath hasPrefix:@"bounds"]) {
                score = 200;
            } else if ([keyPath isEqualToString:@"opacity"]) {
                score = 50;
            }
            if (score > bestScore) {
                best = basic;
                bestScore = score;
                bestExact = exact;
            }
        }
        if (view == _container) break;
    }
    if (outExact) *outExact = bestExact;
    return best;
}

/// An animation's vertical travel, where its key path and
/// endpoints state one plainly.
- (BOOL)yTravel:(CGFloat *)outTravel ofAnimation:(CABasicAnimation *)animation {
    NSString *keyPath = animation.keyPath ?: @"";
    if ([keyPath isEqualToString:@"position.y"]
        || [keyPath isEqualToString:@"transform.translation.y"]) {
        if (![animation.fromValue isKindOfClass:NSNumber.class]
            || ![animation.toValue isKindOfClass:NSNumber.class]) return NO;
        *outTravel = [animation.toValue doubleValue] - [animation.fromValue doubleValue];
        return YES;
    }
    if ([keyPath isEqualToString:@"position"]) {
        NSValue *from = animation.fromValue;
        NSValue *to = animation.toValue;
        if (![from isKindOfClass:NSValue.class] || ![to isKindOfClass:NSValue.class]
            || strcmp(from.objCType, @encode(CGPoint)) || strcmp(to.objCType, @encode(CGPoint))) {
            return NO;
        }
        *outTravel = to.CGPointValue.y - from.CGPointValue.y;
        return YES;
    }
    return NO;
}

/// The entrance is over. Installed, the link sleeps until the
/// dismissal; not installed by either synchronous path, the
/// settled menu gets its measured shift outright rather than
/// stand clamped for as long as it is up -- one jump, logged,
/// where the old feedback at least ended in the same place.
- (void)entranceCompleted {
    if (!_displayLink || _endingAt) return;
    if ([self locateContainerAndPlatter]) {
        CGFloat shiftY = [self modelShiftY];
        if ([self shiftIsAClamp:shiftY]
            && (!_installed || fabs(shiftY - _appliedShiftY) > 1)) {
            if (!_backdrops.count) [self refreshBackdropsIn:_container window:_container.window];
            [self applyShiftY:shiftY];
            _installed = YES;
            LCNavLogF(@"[LCNav] lights menu: shift %.1f applied settled (no sync path, or a stale one)", shiftY);
        }
    }
    if (_installed) {
        _displayLink.paused = YES;
        LCNavLogF(@"[LCNav] lights menu: entrance complete at shift %.1f, link asleep", _appliedShiftY);
    }
}

#pragma mark - The detection link

/// Detection only: find the container, wait for the model to
/// stand clamped, install once, then watch for a swap, a reset
/// model or the dismissal. It never writes a correction for a
/// frame it sampled -- that was the dip.
- (void)step:(CADisplayLink *)link {
    CFTimeInterval now = CACurrentMediaTime();
    if (_container && !_container.window) {
        // A container that leaves soon after appearing, with no
        // dismissal reported, may be the highlight's, swapped
        // for the menu's own; look again a couple of times, the
        // search given its time over and any shift installed on
        // the old one discarded with it. A reported dismissal,
        // or a container that lived a while, is the menu going.
        if (!_endingAt && _containerLosses < 2 && now - _containerSeenAt < 2) {
            _containerLosses++;
            LCNavLogF(@"[LCNav] lights menu: container left after %dms, looking again",
                      (int)((now - _containerSeenAt) * 1000));
            [self restore];
            _container = nil;
            _platter = nil;
            _backdrops = nil;
            _backdropBases = nil;
            _appliedShiftY = 0;
            _installed = NO;
            _beganAt = now;
        } else {
            LCNavLogF(@"[LCNav] lights menu: gone, transforms restored");
            [self stop];
            return;
        }
    }
    if (_endingAt) {
        // The dismissal animator carries the shift home; the
        // link only sees the container leave (above), or hands
        // a container the system kept back unshifted.
        if (!_container || now - _endingAt > 2) [self stop];
        return;
    }
    if (_installed) {
        if (!_container) {
            [self stop];
            return;
        }
        if (_container.window && !_backdrops.count) {
            [self refreshBackdropsIn:_container window:_container.window];
        }
        // A layout pass of the system's that reset the model
        // transform under the running animation would land as a
        // jump the moment the animation is removed. Writing the
        // model back changes nothing the animation shows.
        if (fabs(_container.transform.ty - (_containerBase.ty + _appliedShiftY)) > 0.5) {
            if (!_didLogReset) {
                _didLogReset = YES;
                LCNavLogF(@"[LCNav] lights menu: container model reset to %.1f, shift %.1f rewritten",
                          _container.transform.ty, _appliedShiftY);
            }
            [self applyShiftY:_appliedShiftY];
        }
        if (now - _beganAt > 1.2) {
            // The entrance's completion ordinarily sleeps the
            // link first; this is the bound if it never came.
            _displayLink.paused = YES;
            LCNavLogF(@"[LCNav] lights menu: settled at shift %.1f, link asleep", _appliedShiftY);
        }
        return;
    }
    if (![self locateContainerAndPlatter]) {
        if (_container && !_didLogMissing && now - _containerSeenAt > 0.5) {
            _didLogMissing = YES;
            LCNavLogF(@"[LCNav] lights menu: no platter recognised; hierarchy: %@",
                      [self dump:_container]);
        }
        if (now - _beganAt > 1.2) {
            LCNavLogF(@"[LCNav] lights menu: no context-menu container/platter found, system menu left alone");
            [self stop];
        }
        return;
    }
    CGFloat shiftY = [self modelShiftY];
    if (![self shiftIsAClamp:shiftY]) {
        // The model does not stand clamped yet -- the highlight,
        // or the presentation not laid out. A menu that never
        // clamps at all is the system's to keep.
        if (now - _beganAt > 1.2) [self stop];
        return;
    }
    if ([self installCopyingMorphAnimationForShift:shiftY]) return;
    // The model stands clamped but no animation of the morph's
    // can be copied yet. The entrance's completion is the
    // settled fallback; this bound only keeps a menu whose
    // completion never came from standing clamped, and a press
    // that never became a menu from holding the link.
    if (_menuDisplayAt && now - _menuDisplayAt > 1.2) {
        [self entranceCompleted];
        if (!_installed) [self stop];
    } else if (!_menuDisplayAt && now - _beganAt > 1.2) {
        [self stop];
    }
}

- (void)applyShiftY:(CGFloat)shiftY {
    if (!_container) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _container.transform = CGAffineTransformConcat(_containerBase,
                                                   CGAffineTransformMakeTranslation(0, shiftY));
    for (NSInteger index = 0; index < (NSInteger)_backdrops.count; index++) {
        _backdrops[index].transform = CGAffineTransformConcat(_backdropBases[index].CGAffineTransformValue,
                                                               CGAffineTransformMakeTranslation(0, -shiftY));
    }
    [CATransaction commit];
    _appliedShiftY = shiftY;
}

- (void)restore {
    if (!_container && !_backdrops.count) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    [_container.layer removeAnimationForKey:LCLightsMenuShiftKey];
    _container.transform = _containerBase;
    for (NSInteger index = 0; index < (NSInteger)_backdrops.count; index++) {
        [_backdrops[index].layer removeAnimationForKey:LCLightsMenuShiftKey];
        _backdrops[index].transform = _backdropBases[index].CGAffineTransformValue;
    }
    [CATransaction commit];
}

- (CGPoint)targetCenterIn:(UIWindow *)window {
    if (!_sourceWindow || _sourceWindow == window) return _targetCenter;
    return [_sourceWindow convertPoint:_targetCenter toWindow:window];
}

// Finding the system's menu, in the dock calibrator's tiers:
// the capsule's window first, then its scene's, then any
// other. Only one context menu is ever on screen, and this
// watch runs only from this capsule's menu displaying, so a
// menu found now is this capsule's.
- (UIView *)findContainer {
    NSMutableArray<UIWindow *> *windows = [NSMutableArray array];
    if (_sourceWindow) {
        [windows addObject:_sourceWindow];
        for (UIWindow *window in _sourceWindow.windowScene.windows) {
            if (window != _sourceWindow) [windows addObject:window];
        }
    }
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (![windows containsObject:window]) [windows addObject:window];
        }
    }
    for (UIWindow *window in windows) {
        UIView *found = [self findContainerIn:window];
        if (found) return found;
    }
    return nil;
}

- (UIView *)findContainerIn:(UIWindow *)window {
    // The container the system adds to the window itself
    // (_UIContextMenuContainerView, still so named on iOS 27)
    // is asked for first; a presented controller named for the
    // context menu need not hold the platter at all, and taking
    // it first locked the dock's watch onto a view its search
    // could never succeed in. Large, below, so a hold's
    // highlight is never taken for the menu.
    NSArray<UIView *> *views = [self descendantsOf:window depth:3 limit:400];
    for (UIView *view in views) {
        if ([NSStringFromClass(view.class) containsString:@"ContextMenuContainer"]) return view;
    }
    for (UIView *view in views) {
        if ([NSStringFromClass(view.class) containsString:@"ContextMenu"]
            && view.bounds.size.width >= window.bounds.size.width / 2
            && view.bounds.size.height >= window.bounds.size.height / 2) {
            return view;
        }
    }
    for (UIViewController *presented = window.rootViewController.presentedViewController;
         presented; presented = presented.presentedViewController) {
        NSString *presentation = presented.presentationController
            ? NSStringFromClass(presented.presentationController.class) : @"";
        if (([NSStringFromClass(presented.class) containsString:@"ContextMenu"]
             || [presentation containsString:@"ContextMenu"])
            && presented.view.window == window
            && presented.view.bounds.size.width >= window.bounds.size.width / 2
            && presented.view.bounds.size.height >= window.bounds.size.height / 2) {
            return presented.view;
        }
    }
    return nil;
}

/// About the capsule's size -- the platter's own bounds may
/// carry its glass and shadow padding, and its growth is a
/// transform over them -- and near the capsule it was clamped
/// from. The menu's list is far wider and taller than any
/// slack here, so it is never taken for the capsule.
- (BOOL)view:(UIView *)view isCapsuleSizedIn:(UIWindow *)window reach:(CGFloat)reach slack:(CGFloat)slack {
    CGSize size = view.bounds.size;
    if (size.width < _capsuleSize.width * 0.7 || size.width > _capsuleSize.width + slack
        || size.height < _capsuleSize.height * 0.7 || size.height > _capsuleSize.height + slack) {
        return NO;
    }
    CGPoint center = [view convertPoint:CGPointMake(CGRectGetMidX(view.bounds),
                                                     CGRectGetMidY(view.bounds)) toView:window];
    CGPoint target = [self targetCenterIn:window];
    return hypot(center.x - target.x, center.y - target.y) <= reach;
}

- (void)adoptPlatterIn:(UIView *)container window:(UIWindow *)window {
    NSMutableArray<UIView *> *views = [NSMutableArray array];
    for (UIView *view in [self descendantsOf:container depth:8 limit:500]) {
        if (!view.hidden) [views addObject:view];
    }
    // Breadth first throughout, so the shallowest match wins:
    // the platter itself, not the snapshot inside it. A platter
    // by name is allowed the widest slack -- its bounds may
    // carry a soft shadow around a 41-point capsule, and its
    // centre is the capsule's however much padding is symmetric
    // around it. The shift limit still refuses anything whose
    // centre is not really the capsule's.
    UIView *found = nil;
    NSString *tier = nil;
    for (UIView *view in views) {
        if ([NSStringFromClass(view.class) containsString:@"Platter"]
            && [self view:view isCapsuleSizedIn:window reach:200 slack:120]) {
            found = view; tier = @"platter name"; break;
        }
    }
    if (!found) {
        for (UIView *view in views) {
            NSString *name = NSStringFromClass(view.class);
            if ([name containsString:@"ContextMenu"] && [name containsString:@"Preview"]
                && [self view:view isCapsuleSizedIn:window reach:160 slack:80]) {
                found = view; tier = @"preview name"; break;
            }
        }
    }
    if (!found) {
        for (UIView *view in views) {
            if ([self view:view isCapsuleSizedIn:window reach:120 slack:48]
                && ![self isInsideMenuList:view container:container]) {
                found = view; tier = @"capsule-sized"; break;
            }
        }
    }
    if (!found) return;
    _platter = found;
    // On a second adoption the old backdrops still carry the
    // inverse shift; put them back before their transforms are
    // read as bases again, then re-apply the shift in force so
    // the new set is held against it from this frame.
    for (NSInteger index = 0; index < (NSInteger)_backdrops.count; index++) {
        _backdrops[index].transform = _backdropBases[index].CGAffineTransformValue;
    }
    _backdrops = nil;
    _backdropBases = nil;
    [self refreshBackdropsIn:container window:window];
    LCNavLogF(@"[LCNav] lights menu: platter %@ (%@) bounds %.0fx%.0f, backdrops %ld",
              NSStringFromClass(found.class), tier,
              found.bounds.size.width, found.bounds.size.height, (long)_backdrops.count);
}

/// The backdrops standing now, held against the shift in
/// force from this frame. Asked again while none stand: a
/// platter adopted through the highlight may predate the
/// menu's own dimming, and a backdrop never counter-shifted
/// leaves an undimmed strip a clamp's width tall at the bottom
/// of the screen for as long as the menu stands.
- (void)refreshBackdropsIn:(UIView *)container window:(UIWindow *)window {
    NSMutableArray<UIView *> *backdrops = [NSMutableArray array];
    NSMutableArray<NSValue *> *bases = [NSMutableArray array];
    [self collectBackdropsIn:container depth:3 window:window platter:_platter
                  backdrops:backdrops bases:bases];
    _backdrops = backdrops;
    _backdropBases = bases;
    if (_appliedShiftY) [self applyShiftY:_appliedShiftY];
}

- (BOOL)isInsideMenuList:(UIView *)view container:(UIView *)container {
    for (UIView *current = view; current && current != container; current = current.superview) {
        NSString *name = NSStringFromClass(current.class);
        if ([name containsString:@"Actions"] || [name containsString:@"MenuList"]
            || [name containsString:@"ListView"]
            || [current isKindOfClass:UICollectionView.class]
            || [current isKindOfClass:UITableView.class]) {
            return YES;
        }
    }
    return NO;
}

/// The container's full-screen backdrop views, shallowest only,
/// so a wrapper and the blur inside it are never both shifted
/// back. A backdrop is named for one, is an effect view, or
/// draws nothing but itself -- a full-screen wrapper holding
/// the menu must not be taken for one, or the menu would stay
/// where the clamp put it.
- (void)collectBackdropsIn:(UIView *)view depth:(NSInteger)depth window:(UIWindow *)window
                   platter:(UIView *)platter backdrops:(NSMutableArray<UIView *> *)backdrops
                     bases:(NSMutableArray<NSValue *> *)bases {
    if (depth <= 0) return;
    for (UIView *child in view.subviews) {
        if (child.hidden) continue;
        NSString *name = NSStringFromClass(child.class);
        BOOL isBackdrop = ![platter isDescendantOfView:child]
            && child.bounds.size.width >= window.bounds.size.width * 0.9
            && child.bounds.size.height >= window.bounds.size.height * 0.9
            && ([child isKindOfClass:UIVisualEffectView.class] || !child.subviews.count
                || [name containsString:@"Background"] || [name containsString:@"Backdrop"]
                || [name containsString:@"Blur"] || [name containsString:@"Dim"]
                || [name containsString:@"Effect"]);
        if (isBackdrop) {
            [backdrops addObject:child];
            [bases addObject:[NSValue valueWithCGAffineTransform:child.transform]];
        } else {
            [self collectBackdropsIn:child depth:depth - 1 window:window platter:platter
                          backdrops:backdrops bases:bases];
        }
    }
}

- (NSArray<UIView *> *)descendantsOf:(UIView *)root depth:(NSInteger)depth limit:(NSInteger)limit {
    NSMutableArray<UIView *> *result = [NSMutableArray array];
    NSMutableArray<UIView *> *queue = [root.subviews mutableCopy];
    NSMutableArray<NSNumber *> *depths = [NSMutableArray array];
    for (NSInteger index = 0; index < (NSInteger)queue.count; index++) [depths addObject:@1];
    while (queue.count && (NSInteger)result.count < limit) {
        UIView *view = queue.firstObject;
        NSInteger viewDepth = depths.firstObject.integerValue;
        [queue removeObjectAtIndex:0];
        [depths removeObjectAtIndex:0];
        [result addObject:view];
        if (viewDepth < depth) {
            for (UIView *child in view.subviews) {
                [queue addObject:child];
                [depths addObject:@(viewDepth + 1)];
            }
        }
    }
    return result;
}

- (NSString *)dump:(UIView *)root {
    NSMutableArray<NSString *> *lines = [NSMutableArray array];
    for (UIView *view in [@[root] arrayByAddingObjectsFromArray:[self descendantsOf:root depth:4 limit:50]]) {
        [lines addObject:[NSString stringWithFormat:@"%@(%.0f,%.0f %.0fx%.0f)",
                          NSStringFromClass(view.class), view.frame.origin.x, view.frame.origin.y,
                          view.frame.size.width, view.frame.size.height]];
    }
    return [lines componentsJoinedByString:@" | "];
}
@end

@interface DecoratedAppSceneViewController() <UIContextMenuInteractionDelegate>
@property(nonatomic) NSArray* activatedVerticalConstraints;
@property(nonatomic, readwrite) NSString* dataUUID;
@property(nonatomic) int pid;
@property(nonatomic) CGRect originalFrame;

// zContainer-style window controls: the red/yellow/green dots live
// in a Liquid Glass capsule floating over the window's top-left
// corner (closed, a small 41x22 capsule with three muted dots;
// tapped, 80x32 with three bright buttons). It is an overlay only
// and never takes layout space from the app. A long press on it
// shows the window menu (full screen / halves / small window, PID,
// picture in picture, scale), as in zContainer.
@property(nonatomic) LCTrafficLightsView *lightsView;
@property(nonatomic) UIVisualEffectView *lightsGlassView;
/// The closed capsule's expand tap. Disabled while expanded,
/// so it never competes with the buttons' own touches.
@property(nonatomic) UITapGestureRecognizer *lightsTapGesture;
@property(nonatomic) NSArray<UIButton *> *trafficButtons;
@property(nonatomic) NSArray<UIView *> *trafficDots;
/// The iPad-style glyphs inside the enlarged red/yellow/green buttons
/// (xmark / minus / diagonal expand arrows). Hidden while the capsule is
/// closed, they show only when the controls are expanded.
@property(nonatomic) NSArray<UIImageView *> *trafficGlyphs;
/// One clear white circle inside each dot, the press light (see
/// trafficLightButtonPressed:). Its own layer, never the dot's
/// backgroundColor: the layout animates that colour between the
/// expanded and closed states, and an animation of ours on the
/// same key path would be overridden by the collapse the green
/// tap starts on the very next turn.
@property(nonatomic) NSArray<UIView *> *trafficPressLights;
/// Dots whose press light is fading out after a tap. A state
/// change clearing the lights (the green tap collapsing the
/// capsule, say) leaves these alone, or the fade the finger
/// lifting was meant to reveal would be taken off before its
/// first frame.
@property(nonatomic) NSMutableIndexSet *trafficPressFadeIndexes;
@property(nonatomic) BOOL lightsExpanded;
/// Counts timed collapses/hides, so only the latest one's timer
/// acts; any interaction with the controls cancels the pending one
/// by bumping the count.
@property(nonatomic) NSUInteger lightsTimerGeneration;
/// When the controls last expanded or shrank, so the several
/// paths a single touch can take (host hit test, guest touch
/// notification) do not undo the transition it just caused.
@property(nonatomic) NSTimeInterval lastLightsTransitionTime;

// Split-screen snap: 0 = floating small window, 1 = first half
// (top in portrait, left in landscape), 2 = second half.
// frameBeforeSnap is the small-window frame to return to, so a
// window can be both split and small. While one half waits for
// its app, splitPickerVC shows the installed apps in it.
@property(nonatomic, readwrite) NSInteger snapSlot;
@property(nonatomic) CGRect frameBeforeSnap;
@property(nonatomic) UIView *snapPreviewView;
/// The half the snap preview is showing for, 0 when it is not
/// showing, so a drag along an edge does not restart its
/// appearance animation on every move.
@property(nonatomic) NSInteger snapPreviewSlot;
@property(nonatomic) UIViewController *splitPickerVC;
@property(nonatomic) NSInteger splitPickerSlot;
@property(nonatomic) bool isAppTerminationRequested;
@property(nonatomic) BOOL isMinimizing;
/// Tucked into the left or right screen edge, showing only a sliver with a
/// glass handle; a tap or pull brings it back out.
@property(nonatomic, readwrite) BOOL isStashed;
/// Whether a tucked-away window is tucked into the left side.
@property(nonatomic) BOOL stashesLeft;
/// The handle over the sliver left on screen while stashed.
@property(nonatomic) UIVisualEffectView *stashTab;
/// The picture of the window while it flies into the multitask dock.
@property(nonatomic, weak) UIView *dockFlyer;
/// The window's one picture from the last genie into its Home
/// Screen icon (the quick bar off), kept so the way back out is the
/// same trip in reverse. Kept rather than retaken: the window is
/// hidden by then, and a snapshot of a hidden guest scene can come
/// back blank (lc_captureZoomSnapshot keeps its last picture for
/// the same reason). Dropped once the window is back.
@property(nonatomic) UIView *lc_geniePicture;
/// A genie back out of the icon is in flight: the window itself is
/// still hidden under it, so a second icon tap must not start the
/// restore again.
@property(nonatomic) BOOL lc_genieRestoring;
/// Which genie trip is the current one, so the completion of a trip
/// whose animations were pulled out from under it (a restore landing
/// mid-minimize, say) cannot take the picture down for its successor.
@property(nonatomic) NSUInteger lc_genieGeneration;
/// A small window's entrance is running and its icon rect has not
/// arrived yet (LCUtils sets it on the window it just got back, right
/// after init). With the quick bar off the entrance is replaced, the
/// moment the rect lands, by growing out of that icon; with it on, or
/// with no icon showing, the plain entrance stands.
@property(nonatomic) BOOL entranceAwaitingIconRect;
/// The system zoom presentation standing in for this window: a snapshot
/// picture the system grows out of the icon and shrinks back into.
@property(nonatomic, strong) LCZoomSnapshotViewController *zoomSnapshotVC;
/// The invisible view the system reads its geometry from: it sits where the
/// tapped icon was, for exactly as long as the presentation lives.
@property(nonatomic, weak) UIView *zoomSourceView;
/// A full-screen window waits one runloop for its icon rect (LCUtils sets it on
/// the window it just got back) before it starts its entrance.
@property(nonatomic) BOOL pendingZoomOpen;
/// The two edge sensors inside this container, above the guest scene, for
/// exactly as long as the zoom presentation lives.
@property(nonatomic) NSArray<UIView *> *zoomEdgeStrips;
/// The one cached picture of the scene: retaken before every close, grown back
/// out of the icon on a reopen. Nil until the guest has shown a frame.
@property(nonatomic, strong) UIView *lastZoomSnapshotView;
/// The app switcher's own copy of that picture, cloned at the same
/// instant and never installed anywhere: the zoom's copy lives in
/// its cover, is resized with it (the cover's layout sets its frame
/// whole, a torn-down cover can leave it at no size), and lending
/// that to a card is what left the cards behind the front one on
/// their icon placeholder on device, twice. This one keeps the
/// bounds it was captured at, in no hierarchy, keyed by being this
/// window's own — no registry key to mismatch.
@property(nonatomic, strong) UIView *lc_switcherPictureView;
/// When the picture above was captured at an edge touch-down, so the
/// swipe that follows can use it instead of capturing again on its
/// first moved frame. 0 when no touch-down capture is standing.
@property(nonatomic) NSTimeInterval zoomSnapshotCapturedAt;
/// Whether this window's share is in the manager's zoom count, so it is added
/// and removed exactly once however the presentation ends.
@property(nonatomic) BOOL zoomCountedInManager;
/// A presentation is being put up (or another window's taken down first), so a
/// second open landing meanwhile does not present twice.
@property(nonatomic) BOOL zoomPresenting;
/// The window size the icon rect was measured in: a rotation makes that rect
/// another screen's, and the source is re-anchored rather than trusted.
@property(nonatomic) CGSize zoomWindowSize;
/// The Darwin registration for the guest's navigation state: one token,
/// registered for dispatch, so the same registration both answers
/// notify_get_state synchronously and hears the guest post a change.
@property(nonatomic) int guestNavNotifyToken;
@property(nonatomic) BOOL hasGuestNavNotifyToken;
/// The last navigation state read, so the diagnostic line prints on a
/// change and not on every hit test.
@property(nonatomic) uint64_t lastGuestNavState;
@property(nonatomic) BOOL hasLastGuestNavState;
/// A close gesture has begun and not yet settled: the strip carrying it
/// must not be hidden or shown under the finger, whatever the guest
/// publishes meanwhile.
@property(nonatomic) BOOL zoomInteractionInFlight;
/// Host siblings (other windows, the split backdrop) hidden while the zoom
/// picture is what the system is animating: the desktop shows around a
/// growing or shrinking picture, and another window floating full-size over
/// it is not the desktop the icon belongs to. Restored the moment the live window is
/// back, or the presentation is gone.
@property(nonatomic) NSArray<UIView *> *zoomHiddenSiblings;
/// The Home Screen controller this window belongs to on the stage, remembered
/// while the zoom snapshot controller is its parent instead (see
/// lc_adoptIntoZoomPresentation). Weak: the root outlives every window.
@property(nonatomic, weak) UIViewController *zoomStageParent;
/// The generation of the foreground lifecycle hold standing over a
/// swap (see LCSceneHoldForeground), so its release timer can only
/// ever lift its own hold — never a newer swap's, and never the
/// background hold a trip home put in its place.
@property(nonatomic) NSUInteger zoomForegroundHoldGeneration;
/// The pause standing over a close gesture: a deactivated hold's
/// generation, or the background fallback when no real deactivation
/// value was ever observed. Lifted by a spring-back; a dismissal
/// leaves it for cleanup's background hold to replace.
@property(nonatomic) NSUInteger zoomPauseHoldGeneration;
@property(nonatomic) BOOL zoomPauseHoldIsBackground;
/// The entrance landed under a close gesture that interrupted it:
/// the finish waits for the gesture to settle instead of showing
/// the live scene under the finger.
@property(nonatomic) BOOL zoomFinishPending;
/// The transparent drag strip over the content's top edge.
@property(nonatomic) UIView *topStripView;
/// The half this window was dragged out of, while a drag runs, so
/// letting go over the other half swaps with its window.
@property(nonatomic) NSInteger dragOriginSlot;
/// The Darwin-notification registration for guest-app touches.
@property(nonatomic) int guestTouchNotifyToken;
@property(nonatomic) BOOL isListeningForGuestTouches;
/// Whether the capsule's long-press menu is up: touches on it
/// must not collapse the controls under it.
@property(nonatomic) BOOL lightsMenuUp;
/// Holds that menu at the capsule's height when the capsule
/// stands in the top safe-area band (full screen above all),
/// where the system's platter clamp would drop it. Made on
/// the first menu, idle -- no link, no views -- between them.
@property(nonatomic) LCLightsMenuAnchor *lightsMenuAnchor;
/// Split-screen linkage: while this window fills the screen
/// because its split partner closed, minimized or shrank to a
/// small window, the partner's container — so the partner coming
/// back (or snapping again) puts this window back in its half.
/// Nil for a window maximized by hand, and when the partner
/// closed for good.
@property(nonatomic, copy) NSString *splitLinkagePartnerUUID;
/// Set while another window takes this window's half and floats
/// it to make room: the partner in the other half stays put
/// instead of taking the whole screen.
@property(nonatomic) BOOL suppressSplitLinkage;
/// Opening straight into a half from the split-screen picker.
/// The launch path centres every non-maximized window after
/// creating it, which would pull this one out of its half to the
/// middle of the screen and then snap it back; while this is set,
/// layout puts the frame back in the half at once, so the
/// entrance animation lands in the half directly.
@property(nonatomic) BOOL isOpeningIntoSplitSlot;
/// A floating-window drag is running: layout passes the
/// drag itself triggers must not re-place the capsule on
/// every move (it does not move with the window), so
/// viewDidLayoutSubviews skips it until the drag ends.
@property(nonatomic) BOOL isDraggingFloatingWindow;
/// The drag's finger tracking, in the host's coordinates:
/// where the finger last was, and the whole travel since
/// the drag began. The travel rides on the view's
/// transform while the drag runs (see moveWindow:) and is
/// baked into the frame when it ends, so a move never
/// writes the frame — no layout pass, no safe-area
/// recompute, no scene-geometry sync per move.
@property(nonatomic) CGPoint dragLastFingerLocation;
@property(nonatomic) CGPoint dragTranslation;
/// The transform the window carried when the drag began
/// (identity in every resting state), restored when the
/// travel is baked into the frame at the drag's end.
@property(nonatomic) CGAffineTransform dragBaseTransform;
/// The snap half the drag last previewed (-1 before the
/// first judgement), so a move inside one zone does not
/// re-ask the preview to show or hide itself.
@property(nonatomic) NSInteger dragSnapSlot;
/// The capsule state layoutTrafficLightsAnimated: last
/// laid out, so a layout pass that changes nothing the
/// capsule depends on writes nothing (see there).
@property(nonatomic) BOOL lastLightsLayoutExpanded;
@property(nonatomic) BOOL hasLaidOutLights;
/// A frame animation (restore / maximize either way /
/// settings-driven windowed placement) is running: scene
/// settings callbacks arriving mid-flight must not grab
/// the frame back, so they apply insets only and the
/// animation's completion writes the final frame.
@property(nonatomic) BOOL isWindowFrameTransitioning;
/// Where the resizing finger last was, in the host's
/// coordinates, so each move applies its own delta.
@property(nonatomic) CGPoint lastResizeLocation;
- (UIButton *)trafficLightButtonWithColor:(UIColor *)color action:(SEL)action;
- (void)trafficLightButtonTapped:(UIButton *)sender;
- (void)trafficLightButtonPressed:(UIButton *)sender;
- (void)trafficLightButtonReleased:(UIButton *)sender;
- (void)clearTrafficLightPressHighlights;
- (void)bounceTrafficLightAtIndex:(NSInteger)index;
- (void)performTrafficLightActionAtIndex:(NSInteger)index;
- (void)layoutTrafficLightsAnimated:(BOOL)animated;
- (void)setLightsExpanded:(BOOL)expanded animated:(BOOL)animated;
- (void)updateLightsVisibility;
- (void)dismissLights;
- (void)scheduleLightsAutoDismissAfter:(NSTimeInterval)duration;
- (void)cancelLightsAutoDismiss;
- (CGRect)snapFrameForSlot:(NSInteger)slot;
- (NSInteger)snapSlotForFingerLocation:(CGPoint)location;
- (void)restoreSmallWindow;
- (void)hideSnapPreview;
- (void)lc_openFullScreenWithZoomAnimated:(BOOL)animated;
- (void)lc_adoptIntoZoomPresentation;
- (void)lc_returnToStageFromZoom;
- (void)lc_detachFromParentViewController;
- (UIViewController *)lc_viewControllerOwningView:(UIView *)view;
- (UIViewController *)lc_stageViewControllerForHost:(UIView *)host;
+ (NSArray<DecoratedAppSceneViewController *> *)lc_allWindows;
- (void)lc_dismissZoomAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion;
- (void)lc_cleanupZoomGoesHome:(BOOL)goesHome;
- (void)lc_settleZoomSwapShield:(UIView *)shield host:(UIView *)host attemptsLeft:(NSInteger)attemptsLeft completion:(void (^)(void))completion;
- (void)lc_syncZoomPresentationForFullScreen;
- (void)lc_layoutZoomEdgeStrips;
- (CGRect)lc_validatedZoomIconRectInWindow:(UIWindow *)window;
- (BOOL)lc_guestLeftEdgeShouldGoHome;
- (UIView *)lc_captureZoomSnapshot;
- (void)lc_installZoomEdgeStrips;
- (void)lc_removeZoomEdgeStrips;
- (void)lc_restoreLiveParts;
- (void)lc_beginZoomInteraction;
- (void)lc_prepareZoomInteraction;
- (void)lc_finishCloseWindow;
- (void)lc_resumeLiveAfterZoomCancel;
- (DecoratedAppSceneViewController *)lc_otherZoomPresentedWindow;
- (void)lc_hideSiblingsForZoom;
- (void)lc_restoreSiblingsAfterZoom;
- (void)lc_applyLeftEdgeStripVisibility;
- (void)lc_finishZoomPresentation:(LCZoomSnapshotViewController *)vc;
- (void)lc_clearZoomHiddenIconIfOwn;
- (NSUInteger)lc_beginSceneForegroundHold;
- (void)lc_scheduleSceneForegroundHoldReleaseAfter:(NSTimeInterval)delay;
- (void)lc_scheduleSceneForegroundHoldReleaseGeneration:(NSUInteger)generation after:(NSTimeInterval)delay;
- (void)lc_clearSceneHoldForReopen;
- (void)lc_parkSceneVC;
- (void)lc_unparkSceneVC;
- (void)lc_pauseGuestForZoomInteraction;
- (void)lc_resumeGuestAfterZoomInteraction;
- (void)showSplitPickerForOtherHalf;
- (void)dismissSplitPicker;
- (NSArray<UIMenuElement *> *)windowMenuElements;
- (void)applyWindowedInsetsToSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)refreshSplitDivider;
- (void)raiseWindowForTouch;
- (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot;
- (void)relayoutSplitFrameAnimated:(BOOL)animated updateInsets:(BOOL)updateInsets;
- (void)promoteSplitPartnerToFullScreenCanReturn:(BOOL)canReturn;
- (DecoratedAppSceneViewController *)splitLinkagePartnerWindow;
- (BOOL)restoreSplitLinkagePartnerToSlot:(NSInteger)slot;
- (void)clearSplitLinkageMarkersForPartnerUUID:(NSString *)partnerUUID;
- (void)listenForGuestTouches;
- (void)guestAppWasTouched;
// Declared here so every call site sees a prototype, including
// the ones above these methods' definitions further down the
// file (an undeclared method on a typed receiver only warns,
// with the return type defaulting to id).
- (void)setupDecoratedView;
- (void)updateWindowCornerMask;
- (void)cancelSplitPicker;
- (void)lightsCapsuleTapped;
- (UIView *)scaleSliderViewWithTitle:(NSString *)title min:(CGFloat)minValue max:(CGFloat)maxValue value:(CGFloat)initialValue stepInterval:(CGFloat)step;
- (void)scaleSliderChanged:(_UIPrototypingMenuSlider *)slider;
- (void)showSnapPreviewForSlot:(NSInteger)slot;
- (BOOL)isSnapSlotOccupied:(NSInteger)slot;
- (void)splitPickerPickedContainer:(NSString *)container bundlePath:(NSString *)bundlePath slot:(NSInteger)slot;
- (void)tapOutsideScrimTapped;
- (void)moveWindow:(UIPanGestureRecognizer *)sender;
- (void)lc_applyDragTranslation;
- (void)lc_bakeDragTranslation;
- (void)lc_updateSnapPreviewForFingerLocation:(CGPoint)finger;
- (void)resizeWindow:(UILongPressGestureRecognizer *)sender;
- (void)updateOriginalFrame;
- (CGRect)lc_clampedFloatingFrame:(CGRect)frame;
- (CGRect)lc_originalFrameForFloatingFrame:(CGRect)frame;
- (CGRect)lc_floatingFrameFromOriginalFrame;
- (void)lc_ensureSnapPreviewView;
- (void)lc_settleFloatingWindowAfterDrag;
- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (UIView *)pictureOfWindow;
- (void)hideInDock;
- (void)restoreFromDock;
- (CGRect)lc_desktopIconRectInHost:(UIView *)hostView;
- (CGRect)lc_minimizeTargetRectInHost:(UIView *)hostView;
- (void)lc_growLiveWindowFromRect:(CGRect)icon;
- (CGRect)lc_crossPageGenieRectInHost:(UIView *)hostView;
- (void)lc_animateGeniePicture:(UIView *)picture windowRect:(CGRect)windowRect iconRect:(CGRect)icon reverse:(BOOL)reverse fadeShare:(CGFloat)fadeShare completion:(void (^)(void))completion;
- (CGFloat)scaleIntoRect:(CGRect)rect;
- (CGRect)stashArea;
- (NSInteger)stashSideForVelocity:(CGPoint)velocity flung:(BOOL)flung;
- (CGRect)stashedFrameIntoLeftSide:(BOOL)left fromFrame:(CGRect)frame;
- (CGRect)frameOutOfStash:(CGRect)frame;
- (void)stashIntoLeftSide:(BOOL)left;
- (void)unstashAnimated:(BOOL)animated;
- (void)leaveStashForDrag;
- (void)stashTabTapped;
- (void)showStashTab;
+ (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot hostView:(UIView *)hostView excluding:(DecoratedAppSceneViewController *)excluded;
+ (CGFloat)clampedSplitRatio:(CGFloat)ratio length:(CGFloat)length;
@end

/// The one window whose zoom presentation is up. While it is, that window is
/// a child of the snapshot controller, not of the Home Screen, so scanning
/// the window host alone cannot find it (another app opening, a split
/// partner, a picker pick). Weak: a closed window drops out by itself.
static __weak DecoratedAppSceneViewController *LCZoomPresentedWindow;

@implementation DecoratedAppSceneViewController

/// Every window on the stage: the host's, plus the zoom-presented one while
/// the snapshot controller holds it.
+ (NSArray<DecoratedAppSceneViewController *> *)lc_allWindows {
    NSMutableArray<DecoratedAppSceneViewController *> *windows = [NSMutableArray array];
    for (UIView *subview in [MultitaskDockManager shared].windowHostingView.subviews) {
        DecoratedAppSceneViewController *vc = (id)subview._viewDelegate;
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
    _appSceneVC = [[AppSceneViewController alloc] initWithBundleId:bundleId dataUUID:dataUUID delegate:self];
    self.title = windowName;
    [self setupDecoratedView];

    [MultitaskDockManager.shared addRunningApp:windowName appUUID:dataUUID view:self.view];

    // The traffic-light capsule, zContainer style: a Liquid Glass
    // capsule holding the red/yellow/green dots. Closed it is a
    // small 41x22 capsule with three muted 6pt dots; a tap opens
    // it to 80x32 with three bright 18pt buttons (close /
    // minimize / full screen, zContainer's phone metrics). It
    // floats over the content and takes no layout space. Before
    // iOS 26 the capsule is a thin material blur, as zContainer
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
    lightsView.backgroundColor = [UIColor colorWithWhite:1 alpha:0.01];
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
    // Muted while closed, bright while open: zContainer's iPadOS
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
    // A long press shows the window menu, as in zContainer; there
    // is no separate chevron button any more.
    [lightsView addInteraction:[[UIContextMenuInteraction alloc] initWithDelegate:self]];
    [self.view addSubview:lightsView];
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

    // A full-screen window does not animate its own entrance: the system's
    // zoom transition does it, out of the icon the user tapped (see
    // lc_openFullScreenWithZoomAnimated:). It stays out of sight until then, so
    // nothing of it shows under or beside the growing picture.
    BOOL defersToSystemZoom = NO;
    if (@available(iOS 18.0, *)) {
        defersToSystemZoom = _isMaximized && self.snapSlot == 0 && !UIAccessibilityIsReduceMotionEnabled();
    }

    // The window grows in gently rather than appearing over a
    // black flash: its background is the system background (set
    // in setupDecoratedView, and on the scene view there), and a
    // window brought back from the dock or the home screen grows
    // out of the tapped icon (the dock's appearance animation).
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
            // Pouring out of its icon instead (the first-open
            // genie): that trip shows the window where it lands,
            // and this entrance must not put it up whole first.
            if (strongSelf.lc_genieRestoring) return;
            if (!strongSelf.view.hidden) {
                strongSelf.view.alpha = 1;
                strongSelf.view.transform = CGAffineTransformIdentity;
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
    self.view.hidden = defersToSystemZoom;
    if (defersToSystemZoom) {
        self.view.alpha = 1;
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
    [self.view.superview bringSubviewToFront:self.view];
    // Opening straight into a half completes the pair: the divider
    // between the halves shows from the start.
    [self refreshSplitDivider];

    return self;
}

- (void)dealloc {
    self.lightsTimerGeneration++;
    // A window going away under its own menu must not leave the
    // anchor's link holding a container nobody will dismiss.
    [self.lightsMenuAnchor stop];
    if (self.isListeningForGuestTouches) {
        self.isListeningForGuestTouches = NO;
        notify_cancel(self.guestTouchNotifyToken);
    }
    if (self.hasGuestNavNotifyToken) {
        self.hasGuestNavNotifyToken = NO;
        notify_cancel(self.guestNavNotifyToken);
    }
    // A window that goes away without its cleanup landing (the guest
    // exited under a dismissal) must not leave its desktop icon hidden
    // for the rest of the session.
    NSString *bundleId = self.appSceneVC.bundleId;
    if (bundleId.length) {
        dispatch_async(dispatch_get_main_queue(), ^{
            LCZoomHiddenIconState *hidden = [LCZoomHiddenIconState shared];
            if ([hidden.bundleId isEqualToString:bundleId]) {
                hidden.bundleId = nil;
            }
        });
    }
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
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
    if (self.snapSlot != 0 && !self.isMaximized && !self.isMinimizing && !self.view.hidden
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
    if (self.lightsView && !self.isDraggingFloatingWindow
        && !self.lightsView.layer.animationKeys.count
        && !self.view.layer.animationKeys.count) {
        [self layoutTrafficLightsAnimated:NO];
    }
    [self lc_layoutZoomEdgeStrips];
    // Rotation needs no re-anchoring: SwiftUI's zoom source is the real
    // icon, wherever the desktop puts it now.
    if (self.splitPickerVC) {
        CGRect pickerFrame = [self snapFrameForSlot:self.splitPickerSlot];
        if (!CGRectEqualToRect(self.splitPickerVC.view.frame, pickerFrame)) {
            self.splitPickerVC.view.frame = pickerFrame;
        }
    }
}

#pragma mark - Window menu

// The long-press menu on the capsule, as zContainer's screenshot:
// titled "App name (PID: n)", then full screen / the halves /
// small window as the current state calls for, copy PID, picture
// in picture, and the scale slider. Built fresh each time it
// opens, so the PID, the state and the scale are current.
- (NSArray<UIMenuElement *> *)windowMenuElements {
    if (!self.appSceneVC.isAppRunning) {
        UIAction *terminated = [UIAction actionWithTitle:NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", nil) image:nil identifier:nil handler:^(UIAction * _Nonnull action) {}];
        terminated.attributes = UIMenuElementAttributesDisabled;
        return @[terminated];
    }
    __weak typeof(self) weakSelf = self;
    NSMutableArray<UIMenuElement *> *items = [NSMutableArray array];
    if (!self.isMaximized) {
        [items addObject:[UIAction actionWithTitle:@"全屏" image:[UIImage systemImageNamed:@"arrow.up.left.and.arrow.down.right"] identifier:nil handler:^(UIAction * _Nonnull action) {
            [weakSelf maximizeWindow];
        }]];
    }
    if (self.isMaximized || self.snapSlot != 0) {
        [items addObject:[UIAction actionWithTitle:@"小窗" image:[UIImage systemImageNamed:@"pip"] identifier:nil handler:^(UIAction * _Nonnull action) {
            [weakSelf restoreSmallWindow];
        }]];
    }
    // The halves: top/bottom in portrait, left/right in landscape.
    // Picking one puts this window there and offers the apps for
    // the other half.
    [items addObject:[UIAction actionWithTitle:@"上半屏" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction * _Nonnull action) {
        [weakSelf snapToSlot:1 showPicker:YES];
    }]];
    [items addObject:[UIAction actionWithTitle:@"下半屏" image:[UIImage systemImageNamed:@"rectangle.split.1x2"] identifier:nil handler:^(UIAction * _Nonnull action) {
        [weakSelf snapToSlot:2 showPicker:YES];
    }]];
    [items addObject:[UIAction actionWithTitle:@"lc.multitask.copyPid".loc image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction * _Nonnull action) {
        UIPasteboard.generalPasteboard.string = @(weakSelf.appSceneVC.pid).stringValue;
    }]];
    [items addObject:[UIAction actionWithTitle:@"lc.multitask.enablePip".loc image:[UIImage systemImageNamed:@"pip.enter"] identifier:nil handler:^(UIAction * _Nonnull action) {
        AppSceneViewController *appSceneVC = weakSelf.appSceneVC;
        if ([PiPManager.shared isPiPWithVC:appSceneVC]) {
            [PiPManager.shared stopPiP];
        } else {
            [PiPManager.shared startPiPWithVC:appSceneVC];
        }
    }]];
    [items addObject:[UICustomViewMenuElement elementWithViewProvider:^UIView *(UICustomViewMenuElement *element) {
        NSString *title = [NSString stringWithFormat:@"%@ %.2f", @"lc.multitask.scale".loc, weakSelf.scaleRatio];
        return [weakSelf scaleSliderViewWithTitle:title min:0.5 max:2.0 value:weakSelf.scaleRatio stepInterval:0.01];
    }]];
    return items;
}

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configurationForMenuAtLocation:(CGPoint)location {
    // The anchor starts here, at the press, not at willDisplay:
    // the capsule's height is recorded before anything lifts,
    // and the system's container is already known when the
    // presentation begins, so the counter-shift can go into
    // the presentation's own animator (see LCLightsMenuAnchor).
    // A press slid off the capsule ends the watch with the
    // interaction, having shifted nothing that stands.
    if (!self.lightsMenuAnchor) self.lightsMenuAnchor = [LCLightsMenuAnchor new];
    [self.lightsMenuAnchor beginForCapsule:interaction.view];
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggestedActions) {
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return [UIMenu menuWithChildren:@[]];
        NSString *title = [NSString stringWithFormat:@"%@ (PID: %d)", strongSelf.title ?: @"", strongSelf.pid];
        return [UIMenu menuWithTitle:title children:[strongSelf windowMenuElements]];
    }];
}

/// The capsule lifts as itself while its menu is up.
- (UITargetedPreview *)contextMenuInteraction:(UIContextMenuInteraction *)interaction configuration:(UIContextMenuConfiguration *)configuration highlightPreviewForItemWithIdentifier:(id<NSCopying>)identifier {
    UIView *capsule = interaction.view;
    UIPreviewParameters *parameters = [UIPreviewParameters new];
    parameters.visiblePath = [UIBezierPath bezierPathWithRoundedRect:capsule.bounds cornerRadius:capsule.bounds.size.height / 2];
    return [[UITargetedPreview alloc] initWithView:capsule parameters:parameters];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willDisplayMenuForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    // Using the menu is interacting with the controls: no timed
    // first-open collapse while it is up.
    [self cancelLightsAutoDismiss];
    self.lightsMenuUp = YES;
    // The long press already cancelled the button's touch, which
    // unlit its dot; unlight once more here, so the capsule never
    // lifts into its menu with a dot still bright from the press
    // that opened it.
    [self clearTrafficLightPressHighlights];
    [self raiseWindowForTouch];
    // Full screen (and the top half) the capsule stands in the
    // top safe-area band, and the system's platter clamp drops
    // the menu a status bar's worth below the lights; the
    // anchor, watching since the press, holds it at the
    // capsule's height there and does nothing anywhere else
    // (see LCLightsMenuAnchor). The entrance gets its time
    // from here, however long the highlight was held.
    if (!self.lightsMenuAnchor) self.lightsMenuAnchor = [LCLightsMenuAnchor new];
    [self.lightsMenuAnchor menuWillDisplayForCapsule:interaction.view animator:animator];
}

- (void)contextMenuInteraction:(UIContextMenuInteraction *)interaction willEndForConfiguration:(UIContextMenuConfiguration *)configuration animator:(id<UIContextMenuInteractionAnimating>)animator {
    // Nothing to re-arm: expanded controls stay until something
    // else is touched, menu or no menu.
    self.lightsMenuUp = NO;
    // The anchor runs again through the dismissal, so its shift
    // walks back to nothing as the platter morphs into the
    // capsule instead of landing it high and jumping.
    [self.lightsMenuAnchor menuWillEndWithAnimator:animator];
}

#pragma mark - Traffic-light capsule

// One traffic-light button: a solid dot with no glyph, centred in
// its slot by layoutTrafficLightsAnimated:.
- (UIButton *)trafficLightButtonWithColor:(UIColor *)color action:(SEL)action {
    UIButton *button = [LCTrafficLightButton buttonWithType:UIButtonTypeCustom];
    // Load-bearing tint, as on the capsule itself: the button's
    // whole hit frame must claim its touches over the guest,
    // not just the dot drawn in its middle.
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.01];
    UIView *dot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 6, 6)];
    dot.backgroundColor = color;
    dot.layer.cornerRadius = 3;
    dot.layer.cornerCurve = kCACornerCurveContinuous;
    dot.userInteractionEnabled = NO;
    // The press light, inside the dot and clear at rest: it
    // scales with the dot's pop, the glyph (a sibling added
    // later) stays dark on top of it, and the layout keeps its
    // frame and radius the dot's own. Three clear 18pt circles
    // for the window's life; nothing draws while they rest.
    UIView *pressLight = [[UIView alloc] initWithFrame:dot.bounds];
    pressLight.backgroundColor = UIColor.whiteColor;
    pressLight.alpha = 0;
    pressLight.layer.cornerRadius = 3;
    pressLight.layer.cornerCurve = kCACornerCurveContinuous;
    pressLight.userInteractionEnabled = NO;
    [dot addSubview:pressLight];
    [button addSubview:dot];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    // The press light, apart from the tap itself: bright the
    // moment the finger lands (or slides back in), home the
    // moment it slides out or is cancelled -- the long press
    // that opens the capsule's menu cancels the button's
    // touch, so the menu never fights it. Touch-up-inside is
    // deliberately NOT a release here: the tap handler fades
    // the light out instead (see there for why an instant
    // release was invisible on device). The tap above keeps
    // its own timing untouched: pop and action still run on
    // touch-up-inside, the window moving at once.
    [button addTarget:self action:@selector(trafficLightButtonPressed:)
     forControlEvents:UIControlEventTouchDown | UIControlEventTouchDragEnter];
    [button addTarget:self action:@selector(trafficLightButtonReleased:)
     forControlEvents:UIControlEventTouchUpOutside
                      | UIControlEventTouchCancel | UIControlEventTouchDragExit];
    return button;
}

// iPadOS's press: the dot under the finger brightens at once
// and stays bright while it is held (until the long press's
// menu cancels the touch). Only the pressed dot, and only
// expanded -- closed, the buttons take no touches at all.
//
// Why the first version showed nothing on device, from the
// code alone: the light lived only while the finger was down
// and was removed in the touch-up-inside turn, but an 18pt
// dot is wholly under the finger that presses it, so no
// uncovered frame of it was ever drawn -- and on the next
// turn the action collapsed the capsule (green), pictured
// the window (red) or hid it (yellow), each already unlit.
// The touch path itself is clean: the capsule's hit test
// hands the touch to the nearest button, the glass is below
// the buttons and takes no touches, the tap recognizer is
// disabled while expanded, the window touch observer delays
// and cancels nothing, and no scroll view stands above. The
// log line below is the one device check of that: a press
// with no line would mean touch-down never arrives, and the
// tap's own fade (trafficLightButtonTapped:) lights the dot
// either way.
- (void)trafficLightButtonPressed:(UIButton *)sender {
    if (!self.lightsExpanded) return;
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficPressLights.count) return;
    LCNavLogF(@"[LCNav] traffic press down index=%ld", (long)index);
    // A fade from an earlier tap never dims a fresh press:
    // index first, so the fade's completion sees it superseded
    // and leaves this press alone.
    [self.trafficPressFadeIndexes removeIndex:(NSUInteger)index];
    UIView *light = self.trafficPressLights[index];
    [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
    light.alpha = LCTrafficPressLightAlpha;
}

// The finger slid out, lifted outside or was cancelled (the
// long press's menu): that dot goes home at once. A tap that
// lands fades instead -- see trafficLightButtonTapped:.
- (void)trafficLightButtonReleased:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficPressLights.count) return;
    [self.trafficPressFadeIndexes removeIndex:(NSUInteger)index];
    UIView *light = self.trafficPressLights[index];
    [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
    light.alpha = 0;
}

/// The tap landed: the light the finger was covering stands
/// a beat after it lifts, then fades -- the first uncovered
/// frames are the whole effect, and they run beside the pop
/// and the window's own motion, delaying neither. Lit here
/// as well as on touch-down, so the paths that never send a
/// touch-down (the status-bar band sending touch-up-inside
/// alone) light the same. The model alpha stays lit until
/// the fade ends, so the picture red and yellow take of the
/// window on the next turn carries the bright dot into the
/// close/minimize animation; the completion then puts it
/// home. One short opacity animation on one small layer, no
/// timer, nothing running at rest.
- (void)fadeTrafficLightPressAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.trafficPressLights.count) return;
    UIView *light = self.trafficPressLights[index];
    [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
    light.alpha = LCTrafficPressLightAlpha;
    [self.trafficPressFadeIndexes addIndex:(NSUInteger)index];
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(LCTrafficPressLightAlpha);
    fade.toValue = @0;
    fade.beginTime = [light.layer convertTime:CACurrentMediaTime() fromLayer:nil] + 0.08;
    fade.duration = 0.34;
    fade.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    fade.fillMode = kCAFillModeBoth;
    fade.removedOnCompletion = NO;
    __weak typeof(self) weakSelf = self;
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        typeof(self) strongSelf = weakSelf;
        // Superseded by a fresh press or release (which took
        // the index, then the animation): not ours to unlight.
        if (!strongSelf || ![strongSelf.trafficPressFadeIndexes containsIndex:(NSUInteger)index]
            || ![light.layer animationForKey:@"lcTrafficPressFade"]) return;
        [strongSelf.trafficPressFadeIndexes removeIndex:(NSUInteger)index];
        [light.layer removeAnimationForKey:@"lcTrafficPressFade"];
        light.alpha = 0;
    }];
    [light.layer addAnimation:fade forKey:@"lcTrafficPressFade"];
    [CATransaction commit];
}

/// Every resting dot home at once: the capsule's menu coming
/// up, or the controls changing state under a resting finger
/// (the first-open timer shrinking them, say), where no
/// button event is owed. A dot fading from the tap that
/// caused the state change is left to finish -- the green
/// tap collapses the capsule on the next turn, and clearing
/// it there was half of why the press never showed.
- (void)clearTrafficLightPressHighlights {
    for (NSInteger index = 0; index < (NSInteger)self.trafficPressLights.count; index++) {
        if ([self.trafficPressFadeIndexes containsIndex:(NSUInteger)index]) continue;
        self.trafficPressLights[index].alpha = 0;
    }
}

// A tap on an expanded control gives that colour's dot (and the glyph
// inside it) an iPad-style rubbery pop before the action runs, so red
// closing or yellow minimizing still shows the press.
- (void)trafficLightButtonTapped:(UIButton *)sender {
    NSInteger index = sender.tag;
    if (index < 0 || index >= (NSInteger)self.trafficButtons.count) {
        index = [self.trafficButtons indexOfObject:sender];
    }
    if (index == NSNotFound) return;
    if (!self.lightsExpanded) return;
    // The control acts on the tap itself: the pop is a flourish on the dot,
    // not a wait before the window closes or minimizes. The action runs on
    // the next turn of the run loop only so the pop has a frame to start in.
    // The press light fades from here, beside the pop and the
    // action below, never in front of either.
    [self fadeTrafficLightPressAtIndex:index];
    if (!UIAccessibilityIsReduceMotionEnabled()) {
        [self bounceTrafficLightAtIndex:index];
    }
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf performTrafficLightActionAtIndex:index];
    });
}

- (void)bounceTrafficLightAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.trafficDots.count) return;
    UIView *dot = self.trafficDots[index];
    CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform.scale"];
    // Swell quickly, overshoot smaller than rest, rebound past rest,
    // then settle: the q弹 feel of iPadOS's window controls.
    pop.values = @[@1.0, @1.34, @0.90, @1.08, @1.0];
    pop.keyTimes = @[@0.0, @0.26, @0.50, @0.74, @1.0];
    pop.duration = 0.42;
    pop.timingFunctions = @[
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut],
        [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut]
    ];
    [dot.layer removeAnimationForKey:@"lcTrafficPop"];
    [dot.layer addAnimation:[pop copy] forKey:@"lcTrafficPop"];
    if (index < (NSInteger)self.trafficGlyphs.count) {
        UIImageView *glyph = self.trafficGlyphs[index];
        if (glyph.alpha > 0.01) {
            [glyph.layer removeAnimationForKey:@"lcTrafficPop"];
            [glyph.layer addAnimation:[pop copy] forKey:@"lcTrafficPop"];
        }
    }
}

- (void)performTrafficLightActionAtIndex:(NSInteger)index {
    if (index == 0) {
        [self closeWindow];
    } else if (index == 1) {
        [self minimizeWindow];
    } else if (index == 2) {
        [self maximizeWindow];
    }
}

// Places the capsule and lays its dots out for the closed or open
// state, with zContainer's phone metrics: open 80x32 at (12, 10);
// closed 41x22 at (21, 15) — zContainer's iPad closed x, a little
// further left than the phone metrics' 31.5, which sat too far
// in from a small window's corner. A window filling the screen
// or the top half of it keeps the capsule just below the clock:
// its top a few points under the status bar's height, rather
// than a whole status bar plus the floating offset down, so the
// expanded capsule clears the app's own top bar. There the
// closed capsule keeps zContainer's phone metric x=31.5
// (plus the leading safe area) instead of aligning with
// the clock (54pt read too far right on device), and the
// expanded capsule sits at x=17: zc's x=12 read too far
// left against the guest's content once expanded, so it
// steps 5pt right and 2pt down from the phone metrics —
// its centre y then matches the closed capsule's, so
// expanding morphs around the same height. The split
// halves use the same x; the bottom half's y is not
// stepped down (no status bar above it). The small
// window's own origin (12, 10) is untouched.
- (void)layoutTrafficLightsAnimated:(BOOL)animated {
    if (!self.lightsView) return;
    BOOL expanded = self.lightsExpanded;
    CGSize capsuleSize = expanded ? CGSizeMake(80, 32) : CGSizeMake(41, 22);
    CGPoint origin = expanded ? CGPointMake(12, 10) : CGPointMake(21, 15);
    BOOL fillsArea = self.isMaximized || self.snapSlot != 0;
    CGFloat statusBarClearance = 0;
    if (fillsArea) {
        CGFloat windowTop = CGRectGetMinY([self.view convertRect:self.view.bounds toView:nil]);
        UIStatusBarManager *statusBar = self.view.window.windowScene.statusBarManager;
        // Full screen and both split halves: expanded
        // x=17, closed x=31.5 (zc's phone metric),
        // clear of the leading safe area. A maximized
        // window counts wherever its frame's top sits
        // — the safe-area inset can hold it below 1.
        origin.x = (expanded ? 17 : 31.5) + self.view.safeAreaInsets.left;
        if (windowTop < 1 && statusBar && !statusBar.isStatusBarHidden) {
            // Full screen / top half: expanded top =
            // status-bar height - 12, closed = height
            // - 7, just under the clock without
            // touching it. The expanded capsule's
            // centre (height + 4) then matches the
            // closed one's, so the morph grows around
            // one height. The drag strip keeps its
            // old clearance so its touch band does
            // not slide up under the status bar.
            CGFloat stripTop = CGRectGetHeight(statusBar.statusBarFrame) - (expanded ? 8 : 1);
            statusBarClearance = MAX(stripTop - origin.y, 0);
            origin.y = CGRectGetHeight(statusBar.statusBarFrame) - (expanded ? 12 : 7);
        } else if (self.snapSlot != 0 && windowTop >= 1) {
            // Bottom half of a split: no status bar
            // above it, so lift the capsule 4pt
            // toward the divider instead. A floating
            // small window keeps its origin untouched.
            origin.y -= 4;
        }
    }
    CGFloat dotSide = expanded ? 18 : 6;
    CGFloat pitch = expanded ? 24 : 10.25;
    CGFloat inset = expanded ? 7 : 7.25;
    // Built once: this runs on layout passes, and three
    // fresh colours plus an array per pass was pure churn.
    static NSArray<UIColor *> *expandedColors;
    static NSArray<UIColor *> *closedColors;
    static dispatch_once_t colorsOnce;
    dispatch_once(&colorsOnce, ^{
        expandedColors = @[
            [UIColor colorWithRed:1.000 green:0.045 blue:0.096 alpha:1],
            [UIColor colorWithRed:1.000 green:0.790 blue:0.000 alpha:1],
            [UIColor colorWithRed:0.000 green:0.794 blue:0.281 alpha:1],
        ];
        closedColors = @[
            [UIColor colorWithRed:0.878 green:0.451 blue:0.400 alpha:1],
            [UIColor colorWithRed:0.933 green:0.761 blue:0.380 alpha:1],
            [UIColor colorWithRed:0.478 green:0.765 blue:0.380 alpha:1],
        ];
    });
    NSArray<UIColor *> *colors = expanded ? expandedColors : closedColors;
    // The green glyph's direction, before the unchanged-
    // layout return below can skip it: full screen points
    // inward (the tap puts the window back, small or in its
    // half), a small or split window points outward (the
    // tap fills the screen). Two cached images, compared by
    // identity, so a layout pass that changes nothing
    // writes nothing.
    if (self.trafficGlyphs.count > 2) {
        UIImage *green = LCTrafficGreenGlyph(self.isMaximized);
        if (self.trafficGlyphs[2].image != green) {
            self.trafficGlyphs[2].image = green;
        }
    }
    // The drag strip runs the window's whole top edge under the
    // capsule, full screen nowhere.
    // In the top half the strip sits below the status bar with
    // the capsule, where a finger can actually reach it; the
    // guest's top inset covers both.
    CGRect topStripFrame = CGRectMake(0, statusBarClearance, self.view.bounds.size.width, LCWindowTopStripHeight);
    CGRect capsuleFrame = CGRectMake(origin.x, origin.y, capsuleSize.width, capsuleSize.height);
    // Nothing the capsule or the strip depends on has
    // changed since the last layout — same state, same
    // frames, same glass: writing the same frames, colours
    // and corner radius again only invalidated layout and
    // the glass's backdrop. A capsule spring already
    // running toward this frame is left to finish, too:
    // its model frame already stands here.
    if (self.hasLaidOutLights && self.lastLightsLayoutExpanded == expanded
        && CGRectEqualToRect(self.lightsView.frame, capsuleFrame)
        && CGRectEqualToRect(self.lightsGlassView.frame, self.lightsView.bounds)
        && self.lightsGlassView.alpha == (expanded ? 1 : 0.85)
        && (!self.topStripView
            || (CGRectEqualToRect(self.topStripView.frame, topStripFrame)
                && self.topStripView.hidden == self.isMaximized))) {
        return;
    }
    self.hasLaidOutLights = YES;
    self.lastLightsLayoutExpanded = expanded;
    if (self.topStripView) {
        self.topStripView.frame = topStripFrame;
        self.topStripView.hidden = self.isMaximized;
    }
    void (^changes)(void) = ^{
        self.lightsView.frame = CGRectMake(origin.x, origin.y, capsuleSize.width, capsuleSize.height);
        self.lightsGlassView.frame = self.lightsView.bounds;
        self.lightsGlassView.alpha = expanded ? 1 : 0.85;
        if (@available(iOS 26.0, *)) {
            // The capsule corner configuration set at creation
            // follows the frame on its own.
        } else {
            self.lightsGlassView.layer.cornerRadius = capsuleSize.height / 2;
        }
        for (NSInteger index = 0; index < (NSInteger)self.trafficButtons.count; index++) {
            UIButton *button = self.trafficButtons[index];
            UIView *dot = self.trafficDots[index];
            CGFloat dotX = inset + index * pitch;
            if (expanded) {
                // A 32x44 hit frame centred on each 18pt dot —
                // wider than the 24pt pitch, so neighbours
                // overlap and the capsule's nearest-centre hit
                // test splits them, and taller than the capsule,
                // so a finger a little high or low is still on
                // the button. The dot stays where it was drawn.
                CGFloat centerX = dotX + dotSide / 2;
                button.frame = CGRectMake(centerX - LCLightsButtonHitSize.width / 2,
                                          (capsuleSize.height - LCLightsButtonHitSize.height) / 2,
                                          LCLightsButtonHitSize.width, LCLightsButtonHitSize.height);
                dot.frame = CGRectMake((LCLightsButtonHitSize.width - dotSide) / 2,
                                       (LCLightsButtonHitSize.height - dotSide) / 2, dotSide, dotSide);
            } else {
                button.frame = CGRectMake(dotX, (capsuleSize.height - dotSide) / 2, dotSide, dotSide);
                dot.frame = button.bounds;
            }
            dot.backgroundColor = colors[index];
            dot.layer.cornerRadius = dotSide / 2;
            if (index < (NSInteger)self.trafficPressLights.count) {
                // The press light is the dot, in both states and
                // all the way between: same frame, same radius,
                // in the one spring, so a light fading through
                // the green tap's collapse never shows a corner.
                UIView *light = self.trafficPressLights[index];
                light.frame = dot.bounds;
                light.layer.cornerRadius = dotSide / 2;
            }
            if (index < (NSInteger)self.trafficGlyphs.count) {
                UIImageView *glyph = self.trafficGlyphs[index];
                // Centred on the dot in BOTH states, sized to
                // it, clear while closed. Closed used to hide
                // the glyph and leave its frame wherever the
                // last expanded layout (or its own creation)
                // put it -- in the expanded hit frame's
                // coordinates, far past the closed 6pt button
                // -- so the spring unhid it there and every
                // glyph grew in from its dot's bottom-right
                // corner. Now dot and glyph frames animate in
                // the one spring from concentric to concentric,
                // so each glyph scales and fades about its own
                // dot's centre the whole way, either direction.
                CGFloat glyphSide = expanded ? 9.5 : 9.5 * dotSide / 18.0;
                glyph.alpha = expanded ? 0.78 : 0;
                glyph.frame = CGRectMake(CGRectGetMidX(dot.frame) - glyphSide / 2,
                                         CGRectGetMidY(dot.frame) - glyphSide / 2,
                                         glyphSide, glyphSide);
            }
        }
    };
    if (!animated || UIAccessibilityIsReduceMotionEnabled()) {
        changes();
        return;
    }
    // zContainer's capsule spring: 0.45s, damping 0.82.
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.82 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:nil];
}

- (void)setLightsExpanded:(BOOL)expanded animated:(BOOL)animated {
    if (self.lightsExpanded == expanded) return;
    // A state change under a resting finger (the first-open
    // timer shrinking the controls it holds, say) owes the
    // button no event, so no dot carries its press light into
    // the other state. The pop's own animations stay.
    [self clearTrafficLightPressHighlights];
    self.lightsExpanded = expanded;
    self.lightsView.expanded = expanded;
    self.lightsTapGesture.enabled = !expanded;
    for (UIButton *button in self.trafficButtons) {
        button.userInteractionEnabled = expanded;
    }
    self.lastLightsTransitionTime = NSDate.timeIntervalSinceReferenceDate;
    [self layoutTrafficLightsAnimated:animated];
}

- (void)lightsCapsuleTapped {
    // Only the closed capsule takes this tap (open, the buttons
    // take theirs, and the nearest-button hit test routes taps
    // near the capsule to a button). Expanding by hand cancels
    // the first-open timer: it stays open until something else
    // is touched or a button runs.
    [self raiseWindowForTouch];
    if (!self.lightsExpanded) {
        [self cancelLightsAutoDismiss];
        [self setLightsExpanded:YES animated:YES];
    }
}

/// The capsule always shows — over a small or split window, and
/// full screen as the small capsule below the clock. The drag
/// strip and the guest's top inset follow the window's state:
/// both are there whenever the window is not full screen, so the
/// app keeps the strip clear and the capsule floats in the clear
/// space; full screen there is no strip and the capsule alone
/// floats over the app's top-left, below the time.
- (void)updateLightsVisibility {
    if (self.isStashed) {
        // Tucked into a side: the handle covers the sliver the controls
        // would sit on; they come back with the window.
        if (self.topStripView) {
            self.topStripView.hidden = YES;
        }
        self.lightsView.hidden = YES;
        self.resizeHandle.alpha = 0;
        if (self.stashTab && self.stashTab.superview == self.view) {
            [self.view bringSubviewToFront:self.stashTab];
        }
        return;
    }
    if (self.topStripView) {
        self.topStripView.hidden = self.isMaximized;
        [self.view bringSubviewToFront:self.topStripView];
    }
    if (self.appSceneVC) {
        // Only a floating window adds the drag strip to the
        // guest's safe area. In a half, the guest already keeps
        // clear of the status bar the half covers (see
        // applyWindowedInsetsToSettings:), and adding the strip
        // on top pushed the top half's content a strip's height
        // too far down, as zContainer's phone split has it.
        BOOL addsStrip = !self.isMaximized && self.snapSlot == 0;
        UIEdgeInsets insets = UIEdgeInsetsMake(addsStrip ? LCWindowTopStripHeight : 0, 0, 0, 0);
        if (!UIEdgeInsetsEqualToEdgeInsets(self.appSceneVC.additionalSafeAreaInsets, insets)) {
            self.appSceneVC.additionalSafeAreaInsets = insets;
        }
    }
    // The tap-outside scrim, while up, stays over the strip (its
    // tap collapses the dock instead of dragging the window) and
    // under the controls.
    if (self.tapOutsideScrim) {
        [self.view bringSubviewToFront:self.tapOutsideScrim];
    }
    if (!self.lightsView) return;
    self.lightsView.hidden = NO;
    self.lightsView.alpha = 1;
    [self.view bringSubviewToFront:self.lightsView];
    [self.view bringSubviewToFront:self.resizeHandle];
    [self layoutTrafficLightsAnimated:NO];
}

/// Brings the window to the front for a touch on it, keeping the
/// split divider above both halves.
- (void)raiseWindowForTouch {
    if (self.view.hidden || !self.view.superview) return;
    [self.view.superview bringSubviewToFront:self.view];
    [self refreshSplitDivider];
}

/// Asks the host view to show, hide or reposition the divider
/// between the snapped windows.
- (void)refreshSplitDivider {
    UIView *hostView = self.view.superview;
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDivider];
    }
}

/// Something else was touched: expanded controls shrink back to
/// the small capsule, full screen included — the small capsule
/// itself never hides.
- (void)dismissLights {
    [self cancelLightsAutoDismiss];
    if (self.lightsExpanded) {
        [self setLightsExpanded:NO animated:YES];
    }
}

- (void)scheduleLightsAutoDismissAfter:(NSTimeInterval)duration {
    NSUInteger generation = ++self.lightsTimerGeneration;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(duration * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || generation != strongSelf.lightsTimerGeneration) return;
        if (strongSelf.view.hidden) return;
        // Only the first-open expansion is timed, full screen
        // included. Controls opened by hand never shrink on a
        // timer (opening them cancels the pending one).
        if (strongSelf.lightsExpanded) {
            [strongSelf setLightsExpanded:NO animated:YES];
        }
    });
}

- (void)cancelLightsAutoDismiss {
    self.lightsTimerGeneration++;
}

/// Listens for the guest app's touch notification (see the prefix
/// above). A touch inside the app is the one touch the host can
/// never see itself: it goes straight to the guest's scene, past
/// the host view, its hit test and any window-level gesture. The
/// guest posting this is what lets expanded controls collapse
/// when the app itself is touched, with the touch reaching the
/// app untouched.
- (void)listenForGuestTouches {
    if (!self.dataUUID.length) return;
    NSString *name = [NSString stringWithFormat:@"%s%@", LCWindowTouchedNotificationPrefix, self.dataUUID];
    __weak typeof(self) weakSelf = self;
    int token = 0;
    uint32_t status = notify_register_dispatch(name.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
        [weakSelf guestAppWasTouched];
    });
    if (status == NOTIFY_STATUS_OK) {
        self.guestTouchNotifyToken = token;
        self.isListeningForGuestTouches = YES;
    }
}

/// The guest app was touched: its window comes to the front and
/// every window's expanded controls shrink back to the small
/// capsule, since something else was touched for them. The touch
/// itself already reached the app; nothing here consumes or moves
/// it.
- (void)guestAppWasTouched {
    if (self.view.hidden || self.view.alpha < 0.1) return;
    // The touch that just expanded the capsule may also reach
    // the guest under it; it must not shrink it again in the
    // same instant.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) return;
    for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
        // A window off stage is not touched by this: its capsule
        // keeps the state it went into the dock with.
        if (other != self && !other.view.hidden && !other.lightsMenuUp) {
            [other dismissLights];
        }
    }
    if (!self.lightsMenuUp) {
        [self dismissLights];
    }
    [self raiseWindowForTouch];
}

/// A touch anywhere else, reported by the host view's hit test and
/// by its window-level touch observer (which sees the desktop, the
/// dock and other windows, and consumes nothing). Expanded
/// controls shrink back to the small capsule, full screen
/// included; the small capsule itself stays. Touches inside the
/// guest app arrive through guestAppWasTouched instead.
- (void)hostViewDidReceiveTouchAtPoint:(CGPoint)point isFrontmost:(BOOL)isFrontmost {
    if (self.view.hidden || self.view.alpha < 0.1 || !self.lightsView || self.lightsMenuUp) return;
    if (!self.lightsExpanded) return;
    // One touch can be hit-tested more than once; the transition
    // it just caused must not be undone by its own second look.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) return;
    UIView *hostView = self.view.superview;
    if (!hostView) return;
    CGRect capsuleRect = [hostView convertRect:self.lightsView.frame fromView:self.view];
    // The capsule's whole hit ground, slop included: a touch
    // the capsule is about to route to a button must not shrink
    // the controls on its way down.
    CGRect capsuleGround = CGRectMake(CGRectGetMinX(capsuleRect) - LCLightsExpandedSlopX,
                                      CGRectGetMinY(capsuleRect) - LCLightsExpandedSlopY,
                                      CGRectGetWidth(capsuleRect) + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                                      CGRectGetHeight(capsuleRect) + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
    if (!self.lightsView.hidden && CGRectContainsPoint(capsuleGround, point)) {
        return;
    }
    [self setLightsExpanded:NO animated:YES];
    [self cancelLightsAutoDismiss];
}

/// A status bar tap never reaches this window as a touch —
/// the system intercepts the whole status bar band, which
/// the capsule overlaps (its top sits a few points inside
/// the band, just under the clock). So the tap is sorted
/// out here. Full screen, or in the first half of a split
/// (the top half in portrait, the left in landscape), the
/// band's clock stretch — x up to the leading safe area
/// plus 119 — toggles the capsule and nothing else: the
/// expanded controls shrink, the small capsule expands,
/// the tap is consumed, and it never maximizes and never
/// scrolls the guest. That is the whole of the clock's
/// job; the buttons keep their precise ground below the
/// band (and in it, when the tap carries a y — see below).
/// Past the clock stretch the tap is not ours at all: it
/// forwards to the guest as scroll-to-top, as in a plain
/// full-screen app, neither expanding nor shrinking.
///
/// Telling a tap on a button's sliver inside the band from
/// a tap on the clock above it needs the tap's y: the two
/// share their x stretch. The action is known to carry
/// xPosition (the private key the old tap-the-clock reveal
/// read); a yPosition, if the system sends one, is read
/// the same guarded way. The x is required — without it
/// nothing is claimed and the guest scrolls. The y is
/// optional: with one, a tap inside the capsule's ground
/// (its frame, horizontal slop included — 16 left and 22
/// right expanded, 12 closed) runs the nearest button or
/// expands the small capsule, exactly as the same tap a
/// few points lower would; without one, or outside that
/// ground, the clock-stretch rule above decides by x
/// alone. Guessing a button from x alone is what once ran
/// the green button for a clock tap, so x alone only ever
/// toggles the capsule.
- (BOOL)handleStatusBarTapAction:(UIAction *)action {
    if (self.view.hidden || !self.lightsView) return NO;
    // While the capsule's menu is up a band tap is neither
    // the guest's scroll-to-top nor an outside tap shrinking
    // the controls under the menu; it is simply swallowed, as
    // before.
    if (self.lightsMenuUp) return YES;
    // Only a capsule standing under the clock owns the band:
    // full screen, or the first half of a split. For any
    // other window — floating, or the second half — the band
    // is simply outside its capsule, so expanded controls
    // shrink for the tap as they do for any outside touch
    // below the band, and the guest does not scroll.
    if (!self.isMaximized && self.snapSlot != 1) {
        if (!self.lightsExpanded) return NO;
        [self dismissLights];
        return YES;
    }
    CGFloat windowTop = CGRectGetMinY([self.view convertRect:self.view.bounds toView:nil]);
    UIStatusBarManager *statusBar = self.view.window.windowScene.statusBarManager;
    if (windowTop >= 1 || !statusBar || statusBar.isStatusBarHidden) return NO;
    NSNumber *tapX = nil;
    NSNumber *tapY = nil;
    @try {
        id value = [action valueForKey:@"xPosition"];
        if ([value isKindOfClass:NSNumber.class]) tapX = value;
    } @catch (NSException *exception) {
    }
    @try {
        id value = [action valueForKey:@"yPosition"];
        if ([value isKindOfClass:NSNumber.class]) tapY = value;
    } @catch (NSException *exception) {
    }
    // No x, no claim: there is nothing to sort the tap by,
    // and it belongs to the guest.
    if (!tapX) return NO;
    if (tapY) {
        CGRect capsule = [self.view convertRect:self.lightsView.frame toView:nil];
        // The capsule's own frame vertically — the clock sits
        // above it — with the same horizontal slop its hit
        // test allows below the band: 16 left / 22 right
        // expanded, 12 closed.
        CGFloat slopLeft = self.lightsExpanded ? LCLightsExpandedSlopX : 12;
        CGFloat slopRight = self.lightsExpanded ? LCLightsExpandedSlopRight : 12;
        CGRect capsuleGround = CGRectMake(CGRectGetMinX(capsule) - slopLeft, CGRectGetMinY(capsule),
                                          CGRectGetWidth(capsule) + slopLeft + slopRight, CGRectGetHeight(capsule));
        if (CGRectContainsPoint(capsuleGround, CGPointMake(tapX.doubleValue, tapY.doubleValue))) {
            if (!self.lightsExpanded) {
                [self lightsCapsuleTapped];
                return YES;
            }
            // Expanded: the nearest button by centre x, as the
            // capsule's hit test splits them below the band. The
            // buttons' own actions run, so close / minimize / full
            // screen behave exactly as a tap on the dot itself.
            [self raiseWindowForTouch];
            UIButton *nearest = nil;
            CGFloat nearestDistance = CGFLOAT_MAX;
            for (UIButton *button in self.trafficButtons) {
                CGFloat centerX = [self.lightsView convertPoint:button.center toView:nil].x;
                CGFloat distance = fabs(tapX.doubleValue - centerX);
                if (distance < nearestDistance) {
                    nearestDistance = distance;
                    nearest = button;
                }
            }
            if (nearest) {
                [nearest sendActionsForControlEvents:UIControlEventTouchUpInside];
                return YES;
            }
        }
    }
    // The clock stretch toggles the capsule only — expanded
    // shrinks, closed expands — consumed either way, never
    // a maximize and never forwarded. Past it, the guest's
    // scroll-to-top, untouched.
    CGFloat safeLeft = self.view.window ? self.view.window.safeAreaInsets.left : self.view.safeAreaInsets.left;
    if (tapX.doubleValue <= safeLeft + 119) {
        if (self.lightsExpanded) {
            [self dismissLights];
        } else {
            [self lightsCapsuleTapped];
        }
        return YES;
    }
    return NO;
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
    // The small window as measured in zContainer on a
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
    // The system background, never black: while the guest scene
    // is still rendering its first frame, the window shows this
    // instead of a black flash.
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    self.view.layer.cornerRadius = _isMaximized ? 0 : LCWindowCornerRadius;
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
    topStrip.backgroundColor = [UIColor colorWithWhite:1 alpha:0.01];
    topStrip.hidden = _isMaximized;
    UIPanGestureRecognizer *moveGesture = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
    moveGesture.minimumNumberOfTouches = 1;
    moveGesture.maximumNumberOfTouches = 1;
    [topStrip addGestureRecognizer:moveGesture];
    [self.view addSubview:topStrip];
    self.topStripView = topStrip;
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
/// off the screen, which rounds them itself), none full screen.
/// This is also where the guest scene's corners are synced to
/// the window's: the scene is told the same per-corner radii
/// (28 where a corner rounds, 0 where it does not) and its
/// views clip to the same masked corners, so growing the
/// window does not leave black corners where the guest still
/// drew square ones. Every state change — snap, restore,
/// maximize either way, drag out of a half, swap, promote —
/// passes through here, inside its animation where it has
/// one, so the layers animate with the window.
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
    CGFloat radius = self.isMaximized ? 0 : LCWindowCornerRadius;
    self.view.layer.maskedCorners = maskedCorners;
    // The host's own radius is set by the state changes
    // themselves, inside their animations; it is not reset
    // here, so an entrance animation growing the window
    // out of an icon keeps the radius it is animating.
    // Masks-to-bounds is re-asserted: the exit path turns
    // it off, and no window may come back without it.
    self.view.layer.masksToBounds = YES;
    [self.appSceneVC setSceneCornerRadiiTopLeft:(maskedCorners & kCALayerMinXMinYCorner) ? radius : 0
                                     bottomLeft:(maskedCorners & kCALayerMinXMaxYCorner) ? radius : 0
                                    bottomRight:(maskedCorners & kCALayerMaxXMaxYCorner) ? radius : 0
                                       topRight:(maskedCorners & kCALayerMaxXMinYCorner) ? radius : 0
                                  maskedCorners:maskedCorners
                            layerCornerRadius:radius];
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

    _UIPrototypingMenuSlider *slider = [[_UIPrototypingMenuSlider alloc] init];
    slider.minimumValue = minValue;
    slider.maximumValue = maxValue;
    slider.value = initialValue;
    slider.stepSize = step;

    NSLayoutConstraint *sliderHeight = [slider.heightAnchor constraintEqualToConstant:40.0];
    sliderHeight.active = YES;

    [stackView addArrangedSubview:slider];

    [slider addTarget:self action:@selector(scaleSliderChanged:) forControlEvents:UIControlEventValueChanged];

    return containerView;
}

- (void)scaleSliderChanged:(_UIPrototypingMenuSlider *)slider {
    self.scaleRatio = slider.value;
    self.appSceneVC.scaleRatio = _scaleRatio;
    // The menu shows the scale as it changes, as in the screenshot.
    UILabel *label = (UILabel *)[slider.superview viewWithTag:1];
    if ([label isKindOfClass:UILabel.class]) {
        label.text = [NSString stringWithFormat:@"%@ %.2f", @"lc.multitask.scale".loc, slider.value];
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

#pragma mark - Split screen

+ (CGFloat)splitRatio {
    return LCSplitRatio;
}

+ (CGFloat)splitGap {
    return LCSplitGap;
}

/// The visible window filling `slot` in `hostView`, if any. A
/// maximized window keeps its slot for the way back but does not
/// fill the half meanwhile.
+ (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot hostView:(UIView *)hostView excluding:(DecoratedAppSceneViewController *)excluded {
    for (UIView *subview in hostView.subviews) {
        if (subview.hidden || subview.alpha < 0.1) continue;
        DecoratedAppSceneViewController *other = (id)subview._viewDelegate;
        if ([other isKindOfClass:DecoratedAppSceneViewController.class]
            && other != excluded && !other.isMaximized && other.snapSlot == slot) {
            return other;
        }
    }
    return nil;
}

- (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot {
    return [DecoratedAppSceneViewController windowInSnapSlot:slot hostView:[MultitaskDockManager shared].windowHostingView excluding:self];
}

/// Split-screen linkage: this window is leaving its half — it
/// closed, minimized, shrank to a small window or was dragged
/// out — so the window in the other half takes the whole screen
/// instead of staying in its half over the desktop. With
/// `canReturn`, the partner remembers whose leaving promoted it,
/// so this window coming back or snapping again restores the
/// pair; a close is final and leaves it plain full screen. A
/// partner already full screen, minimized or absent needs
/// nothing.
- (void)promoteSplitPartnerToFullScreenCanReturn:(BOOL)canReturn {
    if (self.snapSlot == 0 || self.suppressSplitLinkage) return;
    DecoratedAppSceneViewController *partner = [self windowInSnapSlot:3 - self.snapSlot];
    if (!partner) return;
    partner.splitLinkagePartnerUUID = canReturn ? self.dataUUID : nil;
    [partner maximizeWindow];
    // Plain full screen from here: the half it came from is the
    // pair's to restore through the marker above, not a slot it
    // still claims (the divider and the picker must not treat
    // the other half as filled meanwhile). frameBeforeSnap
    // survives, so 小窗 still returns it to its small window.
    partner.snapSlot = 0;
    [partner updateWindowCornerMask];
    [partner refreshSplitDivider];
}

/// The full-screen window this window's leaving promoted, if it
/// is still up.
- (DecoratedAppSceneViewController *)splitLinkagePartnerWindow {
    if (!self.dataUUID.length) return nil;
    for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
        if (other.view.hidden || other.view.alpha < 0.1) continue;
        if (other != self && other.isMaximized
            && [other.splitLinkagePartnerUUID isEqualToString:self.dataUUID]) {
            return other;
        }
    }
    return nil;
}

/// Puts the promoted partner back into `slot`, completing the
/// pair again. Returns whether there was one to restore.
- (BOOL)restoreSplitLinkagePartnerToSlot:(NSInteger)slot {
    DecoratedAppSceneViewController *partner = [self splitLinkagePartnerWindow];
    if (!partner || (slot != 1 && slot != 2)) return NO;
    partner.splitLinkagePartnerUUID = nil;
    partner.snapSlot = slot;
    // Toggling out of full screen lands in the half just set,
    // with the capsule showing again.
    [partner maximizeWindow];
    [partner refreshSplitDivider];
    return YES;
}

/// Drops every promotion marker naming `partnerUUID`: that
/// window is gone, so nothing may pull a full-screen window
/// back into a half for it later.
- (void)clearSplitLinkageMarkersForPartnerUUID:(NSString *)partnerUUID {
    if (!partnerUUID.length) return;
    for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
        if ([other.splitLinkagePartnerUUID isEqualToString:partnerUUID]) {
            other.splitLinkagePartnerUUID = nil;
        }
    }
}

/// Coming back from the dock into a half whose partner took the
/// whole screen when this window minimized: the partner returns
/// to its half and the pair is whole again.
- (void)prepareToReturnToStage {
    // Before the entrance animation grows the window back
    // in: the exit path turns masks-to-bounds off, and a
    // window returning with it still off shows square,
    // unclipped corners while it grows.
    self.view.layer.masksToBounds = YES;
    // A window coming back from home carries a background hold;
    // it comes off here, before the entrance, whatever slot the
    // window returns to.
    [self lc_clearSceneHoldForReopen];
    if (self.snapSlot == 0) return;
    [self restoreSplitLinkagePartnerToSlot:3 - self.snapSlot];
    // This window is still hidden while it grows back in, so
    // the divider cannot see the pair yet; refresh it once the
    // entrance has landed.
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakSelf refreshSplitDivider];
    });
}

+ (BOOL)hasSplitPairInHostView:(UIView *)hostView {
    return [self windowInSnapSlot:1 hostView:hostView excluding:nil] != nil
        && [self windowInSnapSlot:2 hostView:hostView excluding:nil] != nil;
}

/// The ratio kept so both halves get at least the least room a
/// half gets along the split.
+ (CGFloat)clampedSplitRatio:(CGFloat)ratio length:(CGFloat)length {
    if (length <= 0) return 0.5;
    CGFloat minimum = MIN(0.45, (LCSplitMinimumLength + LCSplitGap / 2) / length);
    return MAX(minimum, MIN(1 - minimum, ratio));
}

+ (void)setSplitRatio:(CGFloat)ratio inHostView:(UIView *)hostView animated:(BOOL)animated updateInsets:(BOOL)updateInsets {
    if (!hostView) return;
    BOOL stacksVertically = hostView.bounds.size.height >= hostView.bounds.size.width;
    CGFloat length = stacksVertically ? hostView.bounds.size.height : hostView.bounds.size.width;
    LCSplitRatio = [self clampedSplitRatio:ratio length:length];
    for (NSInteger slot = 1; slot <= 2; slot++) {
        DecoratedAppSceneViewController *window = [self windowInSnapSlot:slot hostView:hostView excluding:nil];
        [window relayoutSplitFrameAnimated:animated updateInsets:updateInsets];
    }
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDividerAnimated:animated];
    }
}

+ (void)swapSplitWindowsInHostView:(UIView *)hostView {
    DecoratedAppSceneViewController *first = [self windowInSnapSlot:1 hostView:hostView excluding:nil];
    DecoratedAppSceneViewController *second = [self windowInSnapSlot:2 hostView:hostView excluding:nil];
    if (!first || !second) return;
    [first dismissLights];
    [second dismissLights];
    first.snapSlot = 2;
    second.snapSlot = 1;
    // Each window keeps the size it had; the split flips with them.
    LCSplitRatio = 1 - LCSplitRatio;
    [first relayoutSplitFrameAnimated:YES updateInsets:YES];
    [second relayoutSplitFrameAnimated:YES updateInsets:YES];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
        [(VirtualWindowsHostView *)hostView refreshSplitDividerAnimated:YES];
    }
}

/// Puts a snapped window in the frame its half now has — as the
/// divider moves, the halves swap, or the screen rotates — and
/// optionally tells the guest its new safe area.
- (void)relayoutSplitFrameAnimated:(BOOL)animated updateInsets:(BOOL)updateInsets {
    if (self.snapSlot == 0 || self.isMaximized) return;
    CGRect frame = [self snapFrameForSlot:self.snapSlot];
    void (^place)(void) = ^{
        self.view.frame = frame;
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    };
    void (^finish)(void) = ^{
        [self updateLightsVisibility];
        if (updateInsets) {
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.86 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:place completion:^(BOOL finished) {
            finish();
        }];
    } else {
        place();
        finish();
    }
}

// The frame a snapped window fills: its share of the whole host
// view — edge to edge, status bar and Dynamic Island area
// included, nothing avoided — with the narrow split gap between
// the halves where the divider pill sits. The guest is told the
// safe area it covers (applyWindowedInsetsToSettings:), so its
// own layout keeps clear of the status bar.
- (CGRect)snapFrameForSlot:(NSInteger)slot {
    UIView *hostView = self.view.superview;
    CGRect host = hostView ? hostView.bounds : self.view.window.bounds;
    // Clamped for this length too, so a rotation into a shorter
    // split never leaves a half below the least room.
    CGFloat length = host.size.height >= host.size.width ? host.size.height : host.size.width;
    CGFloat ratio = [DecoratedAppSceneViewController clampedSplitRatio:LCSplitRatio length:length];
    if (host.size.height >= host.size.width) {
        CGFloat split = round(host.size.height * ratio);
        if (slot == 1) {
            return CGRectMake(host.origin.x, host.origin.y, host.size.width, split - LCSplitGap / 2);
        }
        CGFloat y = host.origin.y + split + LCSplitGap / 2;
        return CGRectMake(host.origin.x, y, host.size.width, CGRectGetMaxY(host) - y);
    }
    CGFloat split = round(host.size.width * ratio);
    if (slot == 1) {
        return CGRectMake(host.origin.x, host.origin.y, split - LCSplitGap / 2, host.size.height);
    }
    CGFloat x = host.origin.x + split + LCSplitGap / 2;
    return CGRectMake(x, host.origin.y, CGRectGetMaxX(host) - x, host.size.height);
}

// Which half a finger at `location` (in the host view) would snap
// to, or 0 away from the edges: the top 44pt, the bottom 110pt
// (a finger holding the top strip of a tall window can't reach
// the bottom edge), 40pt at the sides in landscape. While a
// preview is already showing for a half, that half's zone
// stretches by the exit hysteresis, so the preview holds
// until the finger has clearly left — the same rule at
// drag end, where the preview is still up when this runs.
- (NSInteger)snapSlotForFingerLocation:(CGPoint)location {
    UIView *hostView = self.view.superview;
    if (!hostView) return 0;
    CGRect host = hostView.bounds;
    CGFloat topZone = LCSnapTopZone + (self.snapPreviewSlot == 1 ? LCSnapExitHysteresis : 0);
    CGFloat bottomZone = LCSnapBottomZone + (self.snapPreviewSlot == 2 ? LCSnapExitHysteresis : 0);
    CGFloat sideZoneFirst = LCSnapSideZone + (self.snapPreviewSlot == 1 ? LCSnapExitHysteresis : 0);
    CGFloat sideZoneSecond = LCSnapSideZone + (self.snapPreviewSlot == 2 ? LCSnapExitHysteresis : 0);
    if (host.size.height >= host.size.width) {
        if (location.y <= host.origin.y + topZone) return 1;
        if (location.y >= CGRectGetMaxY(host) - bottomZone) return 2;
    } else {
        if (location.x <= host.origin.x + sideZoneFirst) return 1;
        if (location.x >= CGRectGetMaxX(host) - sideZoneSecond) return 2;
    }
    return 0;
}

/// Builds the snap preview once, without putting it on
/// screen: a drag pre-creates it at its start, so the
/// first move into a snap zone does not pay for the blur
/// view's creation mid-drag.
- (void)lc_ensureSnapPreviewView {
    if (self.snapPreviewView) return;
    UIView *preview = [[UIView alloc] initWithFrame:CGRectZero];
    preview.userInteractionEnabled = NO;
    preview.alpha = 0;
    preview.clipsToBounds = YES;
    preview.layer.borderColor = [UIColor.whiteColor colorWithAlphaComponent:0.45].CGColor;
    preview.layer.borderWidth = 1;
    preview.layer.cornerRadius = LCWindowCornerRadius;
    preview.layer.cornerCurve = kCACornerCurveContinuous;
    UIVisualEffectView *glass = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
    glass.frame = preview.bounds;
    glass.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:glass];
    // A light wash, so it reads as a place for the window
    // rather than glass alone.
    UIView *wash = [[UIView alloc] initWithFrame:preview.bounds];
    wash.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
    wash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [preview addSubview:wash];
    self.snapPreviewView = preview;
}

/// The glass outline of where a dragged window would go, as
/// zContainer draws it: an ultra-thin material blur with a light
/// white wash over it, so the half reads as frosted glass rather
/// than a clear tint the desktop shows sharply through, and a
/// white border. It grows into place out of a little smaller,
/// under the dragged window and over the others. The frame
/// lands in one step and only transform and alpha animate:
/// animating the frame re-laid-out and re-blurred the whole
/// half on every animation frame, which is what stuttered.
- (void)showSnapPreviewForSlot:(NSInteger)slot {
    UIView *hostView = self.view.superview;
    if (!hostView) return;
    // Already showing for this half: every drag move inside
    // the zone lands here, and none of them may touch the
    // view hierarchy or restart anything.
    if (slot == self.snapPreviewSlot && self.snapPreviewView.superview == hostView) return;
    [self lc_ensureSnapPreviewView];
    UIView *preview = self.snapPreviewView;
    NSArray<UIView *> *subviews = hostView.subviews;
    if (preview.superview != hostView || [subviews indexOfObject:preview] > [subviews indexOfObject:self.view]) {
        [preview removeFromSuperview];
        [hostView insertSubview:preview belowSubview:self.view];
    }
    preview.hidden = NO;
    BOOL isAppearing = self.snapPreviewSlot == 0;
    self.snapPreviewSlot = slot;
    // Caught mid-fade-out (model alpha already 0, the fade
    // still running): kill the fade outright rather than
    // letting begin-from-current-state blend two animations
    // over the blur.
    if (preview.alpha == 0 && preview.layer.animationKeys.count) {
        [preview.layer removeAllAnimations];
    }
    preview.frame = [self snapFrameForSlot:slot];
    if (isAppearing) {
        preview.transform = CGAffineTransformMakeScale(0.92, 0.92);
        preview.alpha = 0;
    }
    [UIView animateWithDuration:0.35 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        preview.alpha = 1;
        preview.transform = CGAffineTransformIdentity;
    } completion:nil];
}

- (void)hideSnapPreview {
    // Not showing: nothing to fade. (A fade-out already
    // running has slot 0 too, and needs no second one.)
    if (self.snapPreviewSlot == 0) return;
    self.snapPreviewSlot = 0;
    UIView *preview = self.snapPreviewView;
    // Alpha only: the frame and transform stay where they
    // are while it fades, so hiding never re-blurs.
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState animations:^{
        preview.alpha = 0;
    } completion:^(BOOL finished) {
        if (self.snapPreviewSlot == 0 && preview.alpha == 0) {
            [preview removeFromSuperview];
            preview.transform = CGAffineTransformIdentity;
        }
    }];
}

// Snaps into a half, remembering the floating small-window frame
// first so restoreSmallWindow (and dragging the snapped window)
// can go back to it. With `showPicker`, the other half then
// offers the installed apps to open beside this one, unless a
// window already fills it.
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker {
    if (slot != 1 && slot != 2) return;
    if (self.zoomSnapshotVC) {
        // Out of full screen first, app still running, then the half as usual:
        // a split window under a zoom picture would keep the picture's strips
        // and source for a state that has no edges to swipe.
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf snapToSlot:slot showPicker:showPicker];
        }];
        return;
    }
    self.isOpeningIntoSplitSlot = NO;
    // Snapping again ends any promotion this window itself was
    // under; the pair it forms now is the one that counts.
    self.splitLinkagePartnerUUID = nil;
    // A partner this window's leaving promoted to full screen
    // comes back into the other half, unless a window already
    // fills it — then the marker is dropped and that window is
    // the partner. Either way no picker is offered for a half
    // that is spoken for.
    DecoratedAppSceneViewController *linkagePartner = [self splitLinkagePartnerWindow];
    BOOL restoresLinkagePartner = linkagePartner && ![self windowInSnapSlot:3 - slot];
    if (linkagePartner && !restoresLinkagePartner) {
        linkagePartner.splitLinkagePartnerUUID = nil;
    }
    // A half already filled: from the other half this swaps with
    // its window; from a floating or full-screen window, that
    // window floats again to make room, as zContainer's snap
    // manager has it. Two windows never share a half. The
    // occupant floating to make room must not promote the other
    // half: this window is about to fill the half it leaves.
    DecoratedAppSceneViewController *occupant = [self windowInSnapSlot:slot];
    if (occupant) {
        if (self.snapSlot == 3 - slot && !self.isMaximized) {
            [DecoratedAppSceneViewController swapSplitWindowsInHostView:self.view.superview];
            return;
        }
        occupant.suppressSplitLinkage = YES;
        [occupant restoreSmallWindow];
        occupant.suppressSplitLinkage = NO;
    } else if (![self windowInSnapSlot:3 - slot] && !restoresLinkagePartner) {
        // No partner yet: a new split starts even, whatever share
        // a previous pair ended on. A restored pair keeps the
        // share it had.
        LCSplitRatio = 0.5;
    }
    if (restoresLinkagePartner) {
        [self restoreSplitLinkagePartnerToSlot:3 - slot];
        showPicker = NO;
    }
    [self dismissLights];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.snapSlot == 0 && !self.isMaximized) {
        self.frameBeforeSnap = self.view.frame;
    }
    BOOL wasMaximized = self.isMaximized;
    self.snapSlot = slot;
    self.isMaximized = NO;
    self.view.hidden = NO;
    self.view.alpha = 1;
    if (wasMaximized) {
        [self updateVerticalConstraints];
    }
    [self.view.superview bringSubviewToFront:self.view];
    CGRect frame = [self snapFrameForSlot:slot];
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.frame = frame;
        self.view.layer.borderWidth = 1;
        self.view.layer.cornerRadius = LCWindowCornerRadius;
        self.resizeHandle.alpha = 0;
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        if (self.snapSlot != 0 && !self.isMaximized) {
            self.view.frame = [self snapFrameForSlot:self.snapSlot];
        }
        [self updateLightsVisibility];
        // Now the frame is final, the safe area it covers is
        // known; tell the guest.
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
    }];
    [self refreshSplitDivider];
    if (showPicker) {
        [self showSplitPickerForOtherHalf];
    }
}

/// Whether another visible window already fills `slot`.
- (BOOL)isSnapSlotOccupied:(NSInteger)slot {
    return [self windowInSnapSlot:slot] != nil;
}

// The other half while it waits for its app: a home-screen-style
// grid of the installed apps that can run with multitasking.
// Picking one opens it in that half — a running window moves
// there, a new one opens straight into it. The close button
// dismisses the picker and leaves this window in its half.
- (void)showSplitPickerForOtherHalf {
    NSInteger otherSlot = 3 - self.snapSlot;
    UIView *hostView = self.view.superview;
    if (!hostView || [self isSnapSlotOccupied:otherSlot]) return;
    __weak typeof(self) weakSelf = self;
    UIViewController *pickerVC = [MultitaskManager makeSplitScreenPickerWithExcludingContainer:self.dataUUID onPick:^(NSString * _Nullable container, NSString *bundlePath, NSString *name) {
        [weakSelf splitPickerPickedContainer:container bundlePath:bundlePath slot:otherSlot];
    } onCancel:^{
        [weakSelf cancelSplitPicker];
    }];
    self.splitPickerVC = pickerVC;
    self.splitPickerSlot = otherSlot;
    pickerVC.view.frame = [self snapFrameForSlot:otherSlot];
    pickerVC.view.layer.cornerRadius = LCWindowCornerRadius;
    pickerVC.view.layer.cornerCurve = kCACornerCurveContinuous;
    pickerVC.view.clipsToBounds = YES;
    // Rounded toward this window's half, as the app it waits for
    // will be; the outer corners run off the screen.
    BOOL stacksVertically = hostView.bounds.size.height >= hostView.bounds.size.width;
    BOOL pickerIsFirst = otherSlot == 1;
    if (stacksVertically) {
        pickerVC.view.layer.maskedCorners = pickerIsFirst
            ? (kCALayerMinXMaxYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMaxXMinYCorner);
    } else {
        pickerVC.view.layer.maskedCorners = pickerIsFirst
            ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner)
            : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
    }
    // The controller that owns the view the picker lands in, by
    // construction -- never this window's parent read blind, which
    // is the zoom snapshot controller whenever a cover holds this
    // window, and a child of that may not stand in the stage's host.
    UIViewController *parentVC = [self lc_viewControllerOwningView:hostView]
        ?: self.parentViewController ?: self;
    [parentVC addChildViewController:pickerVC];
    [hostView addSubview:pickerVC.view];
    [pickerVC didMoveToParentViewController:parentVC];
    // The picker fades in over the desktop behind the empty half.
    pickerVC.view.alpha = 0;
    [UIView animateWithDuration:0.25 animations:^{
        pickerVC.view.alpha = 1;
    }];
}

- (void)dismissSplitPicker {
    UIViewController *pickerVC = self.splitPickerVC;
    if (!pickerVC) return;
    self.splitPickerVC = nil;
    self.splitPickerSlot = 0;
    [pickerVC willMoveToParentViewController:nil];
    [UIView animateWithDuration:0.2 animations:^{
        pickerVC.view.alpha = 0;
    } completion:^(BOOL finished) {
        [pickerVC.view removeFromSuperview];
        [pickerVC removeFromParentViewController];
    }];
}

/// The picker was cancelled with the other half still
/// empty: rather than leaving this window in its half over
/// the desktop, it takes the whole screen, in the same
/// order a partner promoted by the other half leaving
/// does — maximize, then drop the slot, then corners and
/// divider. frameBeforeSnap survives maximizeWindow while
/// a slot is held, so 小窗 still returns to the small
/// window. If the other half has since been filled, or
/// this window is not in a half any more, cancelling only
/// dismisses the picker.
- (void)cancelSplitPicker {
    [self dismissSplitPicker];
    if (self.snapSlot == 0 || self.isMaximized) return;
    if ([self windowInSnapSlot:3 - self.snapSlot]) return;
    [self maximizeWindow];
    self.snapSlot = 0;
    [self updateWindowCornerMask];
    [self refreshSplitDivider];
}

- (void)splitPickerPickedContainer:(NSString *)container bundlePath:(NSString *)bundlePath slot:(NSInteger)slot {
    [self dismissSplitPicker];
    // Already running: its window moves into the half.
    if (container.length > 0) {
        for (DecoratedAppSceneViewController *other in DecoratedAppSceneViewController.lc_allWindows) {
            if (other != self && [other.dataUUID isEqualToString:container]) {
                [other snapToSlot:slot showPicker:NO];
                return;
            }
        }
    }
    // Otherwise it opens there: the pending slot puts the new
    // window straight into the half.
    [MultitaskManager requestPendingSplitSlot:slot];
    [MultitaskManager launchSplitScreenCandidateWithBundlePath:bundlePath container:container];
}

// Back to the floating small window: the frame from before it
// snapped or maximized, or a default centred small window when
// there is none.
- (void)restoreSmallWindow {
    // The menu's small window is the green dot's shrink by another
    // name, and stands under the same hold from before the cover
    // comes down or the frame moves (see maximizeWindow).
    NSUInteger holdGeneration = self.view.hidden ? 0 : [self lc_beginSceneForegroundHold];
    if (self.zoomSnapshotVC) {
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf restoreSmallWindow];
        }];
        return;
    }
    if (self.isStashed) {
        [self unstashAnimated:NO];
    }
    [self dismissLights];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    self.splitLinkagePartnerUUID = nil;
    // Shrinking out of a half: the other half takes the whole
    // screen (unless this window is only floating to make room
    // for another window snapping into its half).
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    BOOL wasMaximized = self.isMaximized;
    self.snapSlot = 0;
    self.isMaximized = NO;
    if (wasMaximized) {
        [self updateVerticalConstraints];
    }
    CGRect frame = self.frameBeforeSnap;
    if (CGRectIsEmpty(frame)) {
        BOOL isLandscape = UIInterfaceOrientationIsLandscape(UIApp.statusBarOrientation);
        CGSize size = isLandscape ? CGSizeMake(423, 320 + LCWindowTopStripHeight) : CGSizeMake(320, 423 + LCWindowTopStripHeight);
        CGPoint center = self.view.superview ? self.view.superview.center : self.view.center;
        frame = CGRectMake(center.x - size.width / 2, center.y - size.height / 2, size.width, size.height);
        if (!isLandscape) {
            // The same measured offset as a first-open
            // small window (see setupDecoratedView).
            frame.origin.x -= 2.7;
            frame.origin.y -= 10.8;
        }
    }
    frame = [self lc_clampedFloatingFrame:frame];
    [self.view.superview bringSubviewToFront:self.view];
    [self refreshSplitDivider];
    self.isWindowFrameTransitioning = YES;
    // The resize sync inside the animation, not debounced into it
    // (see maximizeWindow).
    self.appSceneVC.shouldSkipDebounceOnce = YES;
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.frame = frame;
        self.view.layer.borderWidth = 1;
        self.view.layer.cornerRadius = LCWindowCornerRadius;
        self.resizeHandle.alpha = 1;
        [self updateWindowCornerMask];
        [self.view layoutIfNeeded];
        [self layoutTrafficLightsAnimated:NO];
    } completion:^(BOOL finished) {
        // Unconditional: however the animation ended, the
        // transition is over and the final frame stands.
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:frame];
        [self updateLightsVisibility];
        [self updateOriginalFrame];
        __weak typeof(self) weakSelf = self;
        [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
            [weakSelf applyWindowedInsetsToSettings:settings];
        }];
        [self lc_scheduleSceneForegroundHoldReleaseGeneration:holdGeneration after:0.5];
    }];
}

// The window's mode, noted where it changes: the green dot before
// the app's desktop name (HomeIconDots) stands exactly while the
// window is a small one, and entering or leaving a split half —
// by the picker, a drag, a partner closing — refreshed nothing
// before, so a dot read only on the dock's other refreshes would
// have outlived the mode it named. Both setters ask for that same
// refresh on a real change and nothing more; it reads the windows
// on the next turn of the main run loop, so a change that sets the
// slot and the maximized flag together is read once, settled, and
// a mode that did not change costs nothing. Init writes the ivars
// directly, before the window is in the dock's list; being added
// there runs the refresh that first reads it.

- (void)setIsMaximized:(BOOL)isMaximized {
    if (_isMaximized == isMaximized) return;
    _isMaximized = isMaximized;
    [[MultitaskDockManager shared] refreshWindowVisibility];
}

- (void)setSnapSlot:(NSInteger)snapSlot {
    if (_snapSlot == snapSlot) return;
    _snapSlot = snapSlot;
    [[MultitaskDockManager shared] refreshWindowVisibility];
}

#pragma mark - System zoom open / close (full screen)
//
// One state machine for a full-screen window, the Settings/app-source way: the
// system's zoom presentation is up exactly while the window is full screen and
// on stage, and every way out of that state — green dot, small window, a split
// half, picture in picture, red dot, the app exiting, another app opening —
// takes it down through lc_dismissZoomAnimated:goesHome:completion: first, so
// no snapshot, sensor strip or driver outlives the state that needed it. Small
// and split windows never have one and keep their own paths untouched.
//
// The edge swipes are sensor strips inside this window's container, above the
// guest scene. A gesture on the host window cannot work here: the system routes
// a scene touch straight to the guest process (the drag strip, the tap-outside
// scrim and the guest's windowTouched notification all exist for that reason),
// so a window-level driver over an app never sees a finger. Settings is all host
// views, which is the only reason the same driver works there untouched.

- (BOOL)isZoomPresented {
    return self.zoomSnapshotVC != nil;
}

- (BOOL)lc_isDead {
    // Asked to terminate (the red dot, SIGTERM still in flight), or a
    // process that once had a pid and is gone — whose exit report can be
    // lost for good when the scene's delegate was cleared on the way out
    // of the window, leaving this window in the dock's list to be
    // "brought back" by every later tap instead of a fresh launch.
    return _isAppTerminationRequested
        || (self.appSceneVC.pid > 0 && !self.appSceneVC.isAppRunning);
}

- (void)setZoomIconRect:(CGRect)zoomIconRect {
    _zoomIconRect = zoomIconRect;
    if (self.pendingZoomOpen) {
        self.pendingZoomOpen = NO;
        [self lc_openFullScreenWithZoomAnimated:YES];
        return;
    }
    // A small window just launched: it comes out of the icon just
    // tapped, quick bar on or off -- the icon tapped is on the Home
    // Screen either way -- instead of fading up in the middle. The
    // rect arrives synchronously right after init (LCUtils), before
    // the plain entrance has shown a frame worth keeping; no icon
    // on screen (a URL, a link), a split half, full screen or
    // Reduce Motion leaves that entrance alone.
    if (!self.entranceAwaitingIconRect) return;
    self.entranceAwaitingIconRect = NO;
    if (self.isMaximized || self.snapSlot != 0 || self.view.hidden
        || UIAccessibilityIsReduceMotionEnabled()) return;
    UIView *hostView = self.view.superview;
    CGRect icon = [self lc_desktopIconRectInHost:hostView];
    if (CGRectIsNull(icon)) return;
    // A first launch has no guest frame to picture yet, so what
    // pours out of the icon is the window it is becoming: a
    // container the window's own size and corners, the app's icon
    // centred in it, on the genie's reverse trip -- the same trip
    // a restore takes, so the first open and every later one read
    // as one motion. Only the icon already in memory or saved is
    // used, never one drawn for this; with none to hand the live
    // window simply grows out of the icon, as it always did.
    UIImage *iconImage = [[MultitaskDockManager shared] cachedIconImageForAppUUID:self.dataUUID ?: @""
                                                                          appName:self.title ?: @""];
    if (!iconImage) {
        [self.view.layer removeAllAnimations];
        self.view.transform = CGAffineTransformIdentity;
        self.view.alpha = 1;
        [self lc_growLiveWindowFromRect:icon];
        return;
    }
    // Said before the entrance's animations come off, so its
    // completion -- whenever it lands -- leaves the window to
    // this trip (see the entrance), and a second tap mid-flight
    // leaves the trip to land (restoreFromDock).
    self.lc_genieRestoring = YES;
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    // Out of sight, not hidden: the guest is launching under the
    // picture, and a hidden scene is one the system may not give
    // a first frame to at all. Shown only where the picture
    // lands -- any earlier, its whole rectangle would stand where
    // the neck has not reached yet.
    self.view.alpha = 0;
    CGRect windowRect = self.view.frame;
    UIView *picture = [[UIView alloc] initWithFrame:windowRect];
    picture.userInteractionEnabled = NO;
    UIView *body = [[UIView alloc] initWithFrame:picture.bounds];
    body.backgroundColor = self.view.backgroundColor ?: UIColor.systemBackgroundColor;
    body.layer.cornerRadius = self.view.layer.cornerRadius;
    body.clipsToBounds = YES;
    CGFloat iconSide = MIN(icon.size.width, icon.size.height);
    UIImageView *iconView = [[UIImageView alloc] initWithImage:iconImage];
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.frame = CGRectMake((picture.bounds.size.width - iconSide) / 2,
                                (picture.bounds.size.height - iconSide) / 2,
                                iconSide, iconSide);
    [body addSubview:iconView];
    [picture addSubview:body];
    CALayer *windowLayer = self.view.layer;
    picture.layer.shadowColor = windowLayer.shadowColor;
    picture.layer.shadowOpacity = windowLayer.shadowOpacity;
    picture.layer.shadowRadius = windowLayer.shadowRadius;
    picture.layer.shadowOffset = windowLayer.shadowOffset;
    picture.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:picture.bounds cornerRadius:windowLayer.cornerRadius].CGPath;
    [hostView addSubview:picture];
    self.dockFlyer = picture;
    __weak typeof(self) weakSelf = self;
    [self lc_animateGeniePicture:picture
                      windowRect:windowRect
                        iconRect:icon
                         reverse:YES
                       fadeShare:LCGenieIconFadeShare
                      completion:^{
        // Only the current trip's completion runs (the generation
        // guard in lc_animateGeniePicture:).
        __strong typeof(weakSelf) strongSelf = weakSelf;
        [picture removeFromSuperview];
        if (!strongSelf) return;
        strongSelf.lc_genieRestoring = NO;
        if (strongSelf.dockFlyer == picture) strongSelf.dockFlyer = nil;
        // Gone or hidden meanwhile (the app exited, or was put
        // away under the animation): nothing to show here; the
        // way back sets its own alpha.
        if (!strongSelf.view.superview || strongSelf.view.hidden) return;
        strongSelf.view.alpha = 1;
        [strongSelf refreshSplitDivider];
        [[MultitaskDockManager shared] updateStatusBarFix];
    }];
}

- (void)lc_openFullScreenWithZoomFromRect:(CGRect)rect {
    BOOL unanimated = self.lc_nextZoomOpenUnanimated;
    self.lc_nextZoomOpenUnanimated = NO;
    self.zoomIconRect = rect;
    self.pendingZoomOpen = NO;
    if (self.zoomSnapshotVC) {
        if (self.zoomPresenting
            || self.zoomSnapshotVC.view.window) { // the cover's child: in a window is up
            // Its picture is really up (or on its way up): the live window
            // goes back on top of it.
            [self lc_restoreLiveParts];
            self.view.hidden = NO;
            [self lc_adoptIntoZoomPresentation];
            [self lc_layoutZoomEdgeStrips];
            [self lc_applyLeftEdgeStripVisibility];
            return;
        }
        // A picture that is in no window and presented by nobody is a
        // leftover, not a presentation — a dismissal that never reported,
        // a presenter torn down under it. Trusting it here reported
        // success while showing nothing, and the icon took tap after tap.
        // It comes down properly and the app opens afresh below.
        LCZoomSnapshotViewController *dead = self.zoomSnapshotVC;
        self.zoomSnapshotVC = nil;
        [dead dismissZoomAnimated:NO completion:nil]; // clears any stale cover item
        [self lc_cleanupZoomGoesHome:YES];
    }
    // Already on stage (a dock tap on a window nothing covered): the
    // presentation goes up under it unanimated, never replaying an entrance
    // over a window the user is looking at.
    // Unanimated where a grown card already stands as the full
    // screen over this: zooming out of the desktop icon under it
    // would only be a second entrance to wait out, and the still
    // picture going before it landed is the jump.
    [self lc_openFullScreenWithZoomAnimated:!unanimated && (self.view.hidden || self.view.alpha < 0.1)];
}

/// Whether the left edge goes home, read synchronously from the state the
/// guest publishes (see TweakLoader's guest hooks). Only a confirmed
/// can-go-back answers NO — then the left strip is physically hidden (and
/// declines in its hit test besides), so the guest's own interactive pop
/// gets the touch untouched. Root and unknown both go home: unknown used
/// to hide the strip too, and on device that read as a left edge that
/// simply never reacted in any app whose structure could not be proven,
/// which was most of them. The trade is stated plainly: a self-drawn
/// stack the guest cannot see into (Flutter, a game) goes home from its
/// second level on the left as well as the right, because nothing here
/// can tell its levels apart. A missing uuid or a failed notify call is
/// unknown like any other, never a dead edge.
- (BOOL)lc_guestLeftEdgeShouldGoHome {
    if (!self.dataUUID.length) return YES;
    if (!self.hasGuestNavNotifyToken) {
        // One registration, for dispatch: its token answers
        // notify_get_state synchronously here, and its handler hears the
        // guest post every change (the guest posts after setting the
        // state), which is what physically hides and shows the left
        // strip below. Registering check and dispatch separately would
        // leave two tokens for one name and one of them to lose.
        NSString *name = [NSString stringWithFormat:@"%s%@", LC_GUEST_NAV_STATE_NOTIFICATION_PREFIX, self.dataUUID];
        __weak typeof(self) weakSelf = self;
        int token = 0;
        uint32_t status = notify_register_dispatch(name.UTF8String, &token, dispatch_get_main_queue(), ^(int receivedToken) {
            [weakSelf lc_applyLeftEdgeStripVisibility];
        });
        if (status != NOTIFY_STATUS_OK) return YES;
        self.guestNavNotifyToken = token;
        self.hasGuestNavNotifyToken = YES;
    }
    uint64_t state = LC_GUEST_NAV_STATE_UNKNOWN;
    if (notify_get_state(self.guestNavNotifyToken, &state) != NOTIFY_STATUS_OK) return YES;
    if (!self.hasLastGuestNavState || state != self.lastGuestNavState) {
        self.hasLastGuestNavState = YES;
        self.lastGuestNavState = state;
        LCNavLogF(@"[LCNav] state=%llu (0 unknown, 1 root, 2 can-go-back) uuid=%@", state, self.dataUUID);
    }
    return state != LC_GUEST_NAV_STATE_CAN_GO_BACK;
}

/// The left strip, physically present unless the guest can go back.
///
/// Declining the touch in `pointInside` was not enough on device: the
/// strip is a tinted host view above a remote scene, and once the window
/// stack has routed an edge touch to the host, no hit-test answer hands
/// it on to the guest process — level 2 went home anyway. A hidden view
/// is not in the routing at all, so the guest's own interactive pop gets
/// the edge exactly as if no strip existed. The guest posts its state on
/// every change and the dispatch registration above lands here; the
/// strip's own gate stays as the synchronous second opinion.
///
/// Never under a finger: while a close gesture is in flight the strips
/// stand as they are, and the settle re-applies this.
- (void)lc_applyLeftEdgeStripVisibility {
    if (self.zoomEdgeStrips.count != 2 || self.zoomInteractionInFlight) return;
    self.zoomEdgeStrips.firstObject.hidden = ![self lc_guestLeftEdgeShouldGoHome];
}

/// A picture of the guest scene as it is this instant, and the window's one
/// cached snapshot from here on. The scene view alone, which is full-bleed in
/// every state: no traffic lights, no sensor strips, no scrim can be in it by
/// construction, and nothing has to be hidden to take it — hiding the strip
/// that owns the closing gesture, even for a synchronous instant, is how that
/// gesture gets cancelled. A hidden or empty scene keeps the last picture
/// rather than replacing it with a blank.
- (UIView *)lc_captureZoomSnapshot {
    UIView *scene = self.appSceneVC.view;
    if (!scene || self.view.hidden || scene.hidden
        || scene.bounds.size.width < 8 || scene.bounds.size.height < 8) {
        return self.lastZoomSnapshotView;
    }
    UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
    if (snapshot.bounds.size.width < 8 || snapshot.bounds.size.height < 8) {
        return self.lastZoomSnapshotView;
    }
    self.lastZoomSnapshotView = snapshot;
    // The switcher's clone, of the scene itself at this same
    // instant (a snapshot of a snapshot view can come back empty),
    // never put in any hierarchy. Only a usable one replaces the
    // last, so a failed clone cannot blank a card that had one.
    UIView *clone = [scene snapshotViewAfterScreenUpdates:NO];
    if (clone.bounds.size.width >= 8 && clone.bounds.size.height >= 8) {
        clone.autoresizingMask = UIViewAutoresizingNone;
        self.lc_switcherPictureView = clone;
    }
    return snapshot;
}

/// The app switcher's picture of this window (see the header). The
/// scene view alone, as lc_captureZoomSnapshot takes it, so no traffic
/// lights, sensor strip or scrim can stand in the card; but a capture
/// of its own, never written over the cache: the cache is what the
/// next close gesture shrinks and what a reopen grows, and the
/// switcher looking in is neither. Hidden, the guest cannot be
/// pictured again (a snapshot of a hidden remote scene can come back
/// blank), so the last picture taken stands in — the zoom's cache,
/// which minimizeWindow now keeps for a small or split window too, or
/// failing that the genie's flyer from the trip into the icon. A
/// picture still in a hierarchy is never lent: the genie's mid-flight
/// belongs to that trip, whose completion would take it out of the
/// card, and the zoom's under a cover belongs to the cover. Nil is a
/// perfectly good answer — a window never pictured, in picture in
/// picture since launch, say — and the card shows the icon.
- (UIView *)lc_switcherSnapshotView {
    UIView *scene = self.appSceneVC.view;
    if (scene && !self.view.hidden && self.view.alpha >= 0.1 && !scene.hidden
        && scene.bounds.size.width >= 8 && scene.bounds.size.height >= 8) {
        UIView *snapshot = [scene snapshotViewAfterScreenUpdates:NO];
        if (snapshot.bounds.size.width >= 8 && snapshot.bounds.size.height >= 8) {
            snapshot.autoresizingMask = UIViewAutoresizingNone;
            self.lc_switcherPictureView = snapshot;
            return snapshot;
        }
        // Nothing fresh worth showing: the last picture below, if it
        // can be lent, beats an empty card.
    }
    UIView *own = self.lc_switcherPictureView;
    if (own && own.bounds.size.width >= 8 && own.bounds.size.height >= 8 && !own.window) {
        return own;
    }
    UIView *cached = self.lastZoomSnapshotView;
    if (cached && cached.bounds.size.width >= 8 && cached.bounds.size.height >= 8) {
        // In a hierarchy is the ordinary case, not a refusal: the
        // zoom installs this very picture in its cover and the
        // cover is torn down around it, so every window that ever
        // went home by an edge kept its picture in a dead cover's
        // view — and refusing it here is why the card behind the
        // front one stood blank on device. Off the glass, it is
        // lent whole; the next open installs it afresh
        // (updateSnapshot puts a picture with no superview back).
        // On the glass it belongs to a cover standing, so a copy
        // goes to the card and the cover keeps its own.
        if (cached.window) {
            UIView *copy = [cached snapshotViewAfterScreenUpdates:NO];
            if (copy.bounds.size.width >= 8 && copy.bounds.size.height >= 8) return copy;
        } else {
            return cached;
        }
    }
    UIView *genie = self.lc_geniePicture;
    if (genie && !genie.superview
        && genie.bounds.size.width >= 8 && genie.bounds.size.height >= 8) {
        return genie;
    }
    LCNavLogF(@"[LCNav] switcher picture MISSING uuid=%@ cached=%@ genie=%@",
              self.dataUUID, cached ? @"unusable" : @"none", genie ? @"unusable" : @"none");
    return nil;
}

/// Where the system grows from: the tapped icon, checked whole — finite, a
/// plausible icon's size and shape, and actually on this window — because a
/// stale rect from another orientation or a page since scrolled away sends the
/// zoom to a corner of nowhere. Anything else is a small square in the middle.
- (CGRect)lc_validatedZoomIconRectInWindow:(UIWindow *)window {
    CGRect bounds = window.bounds;
    CGRect icon = self.zoomIconRect;
    BOOL valid = !CGRectIsNull(icon) && !CGRectIsEmpty(icon)
        && isfinite(icon.origin.x) && isfinite(icon.origin.y)
        && isfinite(icon.size.width) && isfinite(icon.size.height)
        && icon.size.width >= 8 && icon.size.height >= 8
        && icon.size.width <= 200 && icon.size.height <= 200
        && icon.size.width < bounds.size.width * 0.9
        && icon.size.height < bounds.size.height * 0.9
        && icon.size.width / icon.size.height > 0.5
        && icon.size.width / icon.size.height < 2.0
        && CGRectIntersectsRect(icon, bounds);
    if (!valid) {
        CGFloat side = 60;
        return CGRectMake((bounds.size.width - side) / 2, (bounds.size.height - side) / 2, side, side);
    }
    // Wholly on screen: an icon half off a page edge still anchors the zoom
    // where the finger was, without handing the system off-window geometry.
    icon.origin.x = MIN(MAX(icon.origin.x, 0), MAX(0, bounds.size.width - icon.size.width));
    icon.origin.y = MIN(MAX(icon.origin.y, 0), MAX(0, bounds.size.height - icon.size.height));
    return icon;
}

/// Puts the two sensors where they belong: inside this container, above the
/// scene, below the traffic lights and the resize handle, 24 points of each
/// edge for the whole height. The guest keeps everything between them, and the
/// left one never claims a touch the guest is confirmed able to go back from.
- (void)lc_installZoomEdgeStrips {
    if (self.zoomEdgeStrips.count == 2) {
        [self lc_layoutZoomEdgeStrips];
        [self lc_applyLeftEdgeStripVisibility];
        return;
    }
    NSArray<UIView *> *strips = [self.zoomSnapshotVC edgeSensorViews];
    if (strips.count != 2) return;
    for (UIView *strip in strips) {
        [self.view addSubview:strip];
    }
    self.zoomEdgeStrips = strips;
    [self lc_layoutZoomEdgeStrips];
    if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
    [self.view bringSubviewToFront:self.lightsView];
    if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
    // Also what registers the navigation dispatch handler, so changes
    // are heard from the presentation's first moment, not from the first
    // edge touch. Only a confirmed can-go-back starts with no left strip.
    [self lc_applyLeftEdgeStripVisibility];
}

- (void)lc_layoutZoomEdgeStrips {
    if (self.zoomEdgeStrips.count != 2) return;
    CGFloat width = self.view.bounds.size.width;
    CGFloat height = self.view.bounds.size.height;
    self.zoomEdgeStrips.firstObject.frame = CGRectMake(0, 0, LCZoomEdgeStripWidth, height);
    self.zoomEdgeStrips.lastObject.frame = CGRectMake(MAX(0, width - LCZoomEdgeStripWidth), 0, LCZoomEdgeStripWidth, height);
}

- (void)lc_removeZoomEdgeStrips {
    for (UIView *strip in self.zoomEdgeStrips) {
        [strip removeFromSuperview];
    }
    self.zoomEdgeStrips = nil;
}

/// The live window's own parts back on: scene, background, controls. The
/// window's hidden state is the caller's to decide.
- (void)lc_restoreLiveParts {
    [self lc_restoreLivePartsKeepingSceneHidden:NO];
}

/// `keepingSceneHidden` for a trip home: everything is put back as it
/// was except the one thing that must not happen — the scene showing
/// again, even for the turn before the window is hidden. A visible
/// scene back in a window is exactly what earns a foreground diff,
/// and cleanup used to stage the window, unhide the scene here, and
/// only then hide the window.
- (void)lc_restoreLivePartsKeepingSceneHidden:(BOOL)keepingSceneHidden {
    if (!keepingSceneHidden) {
        // Every caller here means the live scene showing (an
        // entrance landed, a spring-back, a cover found still
        // up on a reopen), so a scene somehow still parked --
        // a reopen landing inside a teardown's last beat --
        // goes back into the shell rather than showing it
        // empty. The parked paths proper never reach this:
        // cleanup home keeps the scene hidden, and the cards'
        // and cross-page teardowns own their covers until it
        // runs. No-op whenever the scene stands in place.
        [self lc_unparkSceneVC];
        self.appSceneVC.view.hidden = NO;
    }
    // The live scene is what shows now; the full-screen picture under it
    // leaves the render tree until a close capture shows it again.
    [self.zoomSnapshotVC setSnapshotHidden:YES];
    // The strips' faint tint back with the live window (clear while the
    // system scaled the cover). Every return passes here — spring-back,
    // entrance, cleanup — and a nil controller simply has no strips.
    [self.zoomSnapshotVC setEdgeSensorTintVisible:YES];
    self.view.backgroundColor = UIColor.systemBackgroundColor;
    [self updateLightsVisibility];
    if (self.zoomEdgeStrips.count == 2) {
        // updateLightsVisibility re-orders the strip, scrim and controls; the
        // sensors stay above the scene and under the lights either way.
        for (UIView *strip in self.zoomEdgeStrips) {
            [self.view insertSubview:strip aboveSubview:self.appSceneVC.view];
        }
        [self lc_layoutZoomEdgeStrips];
        if (self.tapOutsideScrim) [self.view bringSubviewToFront:self.tapOutsideScrim];
        [self.view bringSubviewToFront:self.lightsView];
        if (self.resizeHandle) [self.view bringSubviewToFront:self.resizeHandle];
    }
}

/// Another window whose zoom presentation is up, if any. Only one can be: a
/// second would present from the first's picture and the two would tear each
/// other's host placement down.
- (DecoratedAppSceneViewController *)lc_otherZoomPresentedWindow {
    DecoratedAppSceneViewController *other = LCZoomPresentedWindow;
    return (other && other != self && other.zoomSnapshotVC) ? other : nil;
}

/// The guest held in the foreground for the length of a swap. The
/// one-shot pin this replaces was written after the damage and raced
/// the hosting controller's own diff: a window changing parents,
/// hiding, or waiting for the stage to come back under a dismissed
/// cover earned a background diff whoever wrote last, and a playing
/// video paused, then resumed when the pin landed. A hold opened
/// before anything moves answers that diff inside its own update
/// (UIKitHooks.m), so the guest is simply never told it left.
/// Geometry still flows, so the resize itself — and any hitch the
/// guest's own relayout makes of it — is untouched.
- (NSUInteger)lc_beginSceneForegroundHold {
    self.zoomForegroundHoldGeneration = LCSceneHoldForeground(self.appSceneVC.presenter.scene);
    if (self.zoomForegroundHoldGeneration == 0) {
        LCNavLogF(@"[LCNav] scene foreground hold: no scene yet bundleId=%@", self.appSceneVC.bundleId);
    }
    return self.zoomForegroundHoldGeneration;
}

/// The hold lifted a beat after the window stands where it is going,
/// long enough for the hosting controller's last word on the move to
/// have arrived and been answered. Only this generation: a newer
/// swap or a trip home in the meantime keeps its own hold. If
/// LiveContainer itself went to the background under the hold, the
/// background diff the hold swallowed is written once, unheld, so
/// the system's foreground diff on return still lands.
- (void)lc_scheduleSceneForegroundHoldReleaseAfter:(NSTimeInterval)delay {
    [self lc_scheduleSceneForegroundHoldReleaseGeneration:self.zoomForegroundHoldGeneration after:delay];
}

/// The same release, for a generation the caller took itself: a
/// green-dot switch whose cover then opens a newer hold must not
/// have its timer lift the cover's — this one simply finds its
/// generation gone and does nothing, and a switch no cover follows
/// (refused, Reduce Motion, a small window) is still released.
- (void)lc_scheduleSceneForegroundHoldReleaseGeneration:(NSUInteger)generation after:(NSTimeInterval)delay {
    if (generation == 0) return;
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        FBScene *scene = strongSelf.appSceneVC.presenter.scene;
        if (!LCSceneReleaseForegroundHold(scene, generation)) return;
        if (UIApplication.sharedApplication.applicationState == UIApplicationStateBackground) {
            LCSceneWriteBackgroundOnce(scene);
        }
    });
}

/// The scene controller out of this window whole, the shell
/// left standing on the stage. The one-turn replay, read off
/// the device logs whole: a window re-staged hidden is still
/// a view-controller appearance, so _UISceneHostingController
/// answers it with updateSettings: carrying a block, and
/// UIKit runs the activation half AFTER that block, inside
/// the same call -- the hold forced the block 1->0, the
/// door-exit reassert found 1 standing again and pushed it
/// back, and the guest had been told foreground for one turn
/// in between: a video playing a beat at home, and the same
/// beat as a card settled. No wrapping or reasserting can
/// govern what UIKit does after its own block, and rerouting
/// that call without activation is the run #66 door that took
/// the host down, never to be used again. What can be shown
/// safe is there being nothing to appear: with the scene
/// controller parked out of the shell, the shell's trip back
/// to the stage, the cover's spring-back and its teardown
/// are appearances of an empty window, and the hosting
/// controller is asked nothing at all. The FBScene, its
/// presenter and the background hold stand exactly as they
/// were -- nothing is invalidated, no process touched -- and
/// the shell keeps the window's place, frame and identity, so
/// every scan that finds windows by the host's subviews (the
/// cards above all) finds this one still. Pictures are safe
/// by the old guards: the scene view is hidden here and the
/// shell hidden on every parked path, so a snapshot asked for
/// answers the cache, never a blank. Idempotent: parked
/// already is a no-op, which the cards' teardown relies on
/// (parked at the cards, cleanup parks again on its way
/// home). Cost: one containment removal on a trip home, one
/// put back on a reopen; nothing resident, and a parked
/// scene joins no layout or appearance pass at all.
- (void)lc_parkSceneVC {
    AppSceneViewController *sceneVC = self.appSceneVC;
    if (!sceneVC) return;
    if (!sceneVC.parentViewController && !sceneVC.view.superview) return;
    // Hidden first, whatever the caller left: no snapshot
    // guard may ever read a parked scene as showing.
    sceneVC.view.hidden = YES;
    if (sceneVC.parentViewController) [sceneVC willMoveToParentViewController:nil];
    // Taking the view out takes its constraints to the shell
    // with it; the stored vertical pair is dropped below so
    // the way back builds a live one instead of trusting
    // deactivated objects.
    [sceneVC.view removeFromSuperview];
    if (sceneVC.parentViewController) [sceneVC removeFromParentViewController];
    self.activatedVerticalConstraints = nil;
    // viewDidMoveToWindow:nil cleared the delegate on the way
    // out. Put back in so many words: a guest that exits or is
    // killed while parked -- the red dot's close, a card
    // swiped up, a crash at home -- must still report its exit
    // to this window, or the corpse stays on the stage and
    // every later tap brings it back instead of launching.
    // (The delegate is strong, so this is a cycle while
    // parked; appSceneVCAppDidExit: breaks it for a window
    // that dies parked, and unparking returns to the ordinary
    // in-window state every build has shipped.)
    sceneVC.delegate = self;
    LCNavLogF(@"[LCNav] scene parked bundleId=%@ shellHidden=%@",
              sceneVC.bundleId, self.view.hidden ? @"yes" : @"no");
}

/// The scene controller back into the shell, in setup's own
/// order and shape: child first, its view under everything
/// (index 0, below strip, lights and handle), didMove, then
/// the same four pins setupDecoratedView and
/// updateVerticalConstraintsAnimated: build -- built directly
/// here rather than through that method, whose maximised
/// branch also writes scene settings and refreshes the
/// lights, neither of which a window still hidden on its way
/// back should be poked with; the frame sync below and the
/// reopen's own placement tell the guest its size. The
/// debounce is skipped once, so the layout this forces syncs
/// the frame in this turn instead of 50ms into an entrance.
/// Idempotent, and a stray parent is formally detached first
/// rather than added over, which is the crash itself.
- (void)lc_unparkSceneVC {
    AppSceneViewController *sceneVC = self.appSceneVC;
    if (!sceneVC) return;
    if (sceneVC.parentViewController == self && sceneVC.view.superview == self.view) return;
    if (sceneVC.parentViewController && sceneVC.parentViewController != self) {
        [sceneVC willMoveToParentViewController:nil];
        [sceneVC.view removeFromSuperview];
        [sceneVC removeFromParentViewController];
        self.activatedVerticalConstraints = nil;
    }
    if (sceneVC.view.superview && sceneVC.view.superview != self.view) {
        [sceneVC.view removeFromSuperview];
        self.activatedVerticalConstraints = nil;
    }
    sceneVC.shouldSkipDebounceOnce = YES;
    if (sceneVC.parentViewController != self) [self addChildViewController:sceneVC];
    if (sceneVC.view.superview != self.view) [self.view insertSubview:sceneVC.view atIndex:0];
    [sceneVC didMoveToParentViewController:self];
    sceneVC.view.translatesAutoresizingMaskIntoConstraints = NO;
    if (!self.activatedVerticalConstraints) {
        self.activatedVerticalConstraints = @[
            [sceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
            [sceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
        ];
        [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];
        [NSLayoutConstraint activateConstraints:@[
            [sceneVC.view.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
            [sceneVC.view.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
        ]];
    }
    sceneVC.delegate = self;
    [self.view layoutIfNeeded];
    LCNavLogF(@"[LCNav] scene unparked bundleId=%@ frame=%.0fx%.0f",
              sceneVC.bundleId, sceneVC.view.frame.size.width, sceneVC.view.frame.size.height);
}

/// Coming back: whatever hold stood over this window — the
/// background one a trip home left, above all — comes off, and the
/// guest is told it is in the foreground in so many words, since a
/// window merely unhidden may earn no diff of its own. No hold, no
/// write: a small window out of the dock keeps its old path exactly.
- (void)lc_clearSceneHoldForReopen {
    // Never under a cover up or on its way: the hold standing then
    // is the swap's own foreground one.
    if (self.zoomSnapshotVC || self.zoomPresenting) return;
    // A trip home leaves the scene itself hidden (cleanup no longer
    // unhides it on the way) and now parked out of the shell whole
    // (lc_parkSceneVC), and not every way back passes
    // lc_restoreLiveParts — a refused zoom, Reduce Motion, the dock,
    // a tapped card all merely unhide the window. Coming back is the
    // one place they share, so the whole way back stands here, in
    // this order: the hold off FIRST, so the appearance unparking
    // earns is answered by nobody forcing it back to background;
    // the scene controller back into the shell, hold or no hold (a
    // window parked under a hold since lifted elsewhere must not
    // reopen as an empty shell); the scene unhidden; and only where
    // a hold really stood, the foreground pin in so many words, as
    // before. The shell is still hidden here on every path that
    // parked, so nothing shows early and the open's capture still
    // takes the last picture (its guard reads the shell). No cover
    // up (the guard above) means no close gesture is holding the
    // scene aside either. A URL scheme handed over just before this
    // (the dock passes it, then reopens in the same turn) went to
    // the FBScene itself, which parking never touched, under the
    // same background hold it always arrived under.
    BOOL cleared = LCSceneClearHold(self.appSceneVC.presenter.scene);
    [self lc_unparkSceneVC];
    self.appSceneVC.view.hidden = NO;
    if (cleared) {
        [self.appSceneVC lc_pinSceneForeground];
    }
}

/// A close gesture has the finger: the guest pauses now, the way iOS
/// deactivates an app under the home gesture — foreground but
/// inactive, so video and games pause on resigning active and resume
/// on becoming active, which a full backgrounding does not promise.
/// Only when no real deactivation value was ever observed does the
/// background hold stand in. The picture was captured before this,
/// so what the system scales is the screen as the finger found it.
/// This hold also supersedes the opening's foreground hold, whose
/// release timer then finds its generation gone mid-gesture instead
/// of lifting anything under the finger.
- (void)lc_pauseGuestForZoomInteraction {
    if (self.zoomPauseHoldGeneration || self.zoomPauseHoldIsBackground) return;
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (!scene) return;
    self.zoomPauseHoldGeneration = LCSceneHoldDeactivated(scene);
    if (!self.zoomPauseHoldGeneration) {
        LCSceneHoldBackground(scene);
        self.zoomPauseHoldIsBackground = YES;
    }
}

/// The gesture sprang back (or the window is staying by another
/// path): the pause comes off and the guest is told it is in front
/// and active in so many words — a merely unhidden scene may earn
/// no diff of its own, and the pin writes only when the scene really
/// stands deactivated or in the background.
- (void)lc_resumeGuestAfterZoomInteraction {
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (self.zoomPauseHoldIsBackground) {
        self.zoomPauseHoldIsBackground = NO;
        if (LCSceneClearHold(scene)) [self.appSceneVC lc_pinSceneForeground];
    } else if (self.zoomPauseHoldGeneration) {
        NSUInteger generation = self.zoomPauseHoldGeneration;
        self.zoomPauseHoldGeneration = 0;
        LCSceneReleaseForegroundHold(scene, generation);
        [self.appSceneVC lc_pinSceneForeground];
    }
}

/// The cards are up and this window is going home under them;
/// the pause becomes the background hold NOW, in the release's
/// own breath, before the driver hands the system its cancelled
/// (2026-12-20 device: paused under the finger, the guest
/// played again the moment the card formed, then paused). Read
/// off the hooks, that blip was guaranteed: the gesture pause
/// is foreground-with-deactivation-reasons, and
/// LCSceneSuppressActivation swallows activations only under a
/// BACKGROUND hold -- so the cancelled dismissal's spring-back
/// reappearing let the hosting controller activate the scene
/// in so many words, the settings still read inactive so the
/// door-exit reassert pushed nothing, and only the teardown's
/// background hold, a spring later, paused it again. Under the
/// background hold that same activation is suppressed whole
/// (its update block run without activation, the activation
/// remembered and repaid on reopen by LCSceneClearHold) --
/// the proven trip-home path, merely taken before the
/// spring-back instead of after it. Not the voided close-commit
/// upgrade: no system dismissal is in flight here, the cover
/// is hidden, the cards own the glass, and the teardown below
/// was going to take this exact hold either way. A spring-back
/// never reaches here (cards refused = ordinary release, pause
/// untouched, resume as accepted), and small/split windows
/// have no cover to pause.
- (void)lc_holdGuestBackgroundForSwitcher {
    FBScene *scene = self.appSceneVC.presenter.scene;
    if (!scene) return;
    self.zoomPauseHoldGeneration = 0;
    self.zoomPauseHoldIsBackground = YES;
    LCSceneHoldBackground(scene);
    // And parked in the same breath (lc_parkSceneVC): the card
    // is already up over a copied picture and the cover is
    // about to be quarantined in this same turn, so nothing
    // visible moves -- and the spring-back, the settle and the
    // teardown under the cards are then appearances of an
    // empty shell, which is the whole point: the hosting
    // controller's updateSettings: activation has no scene
    // controller to arrive at, so the guest is never told it
    // is in front for the one turn that replayed it. The
    // cross-page close comes through here too, for the same
    // hold and the same parking before its cover hides.
    [self lc_parkSceneVC];
    LCNavLogF(@"[LCNav] guest hold: background hold taken and scene parked, before the spring-back");
}

/// Presents a snapshot of this window through the system's zoom transition. The
/// system does all of the animating — the curve, the spring, the interactive
/// dismissal — out of and back into the icon, exactly as it does for the
/// Settings and app-source pages. Unanimated is the same presentation put up
/// under a window already full screen (the green dot, a promoted split partner,
/// a cancelled split picker), so those get the edge swipes too instead of a
/// full screen with no way home but the dots.
- (void)lc_openFullScreenWithZoomAnimated:(BOOL)animated {
    // Opening is coming back, whichever way it ends below — zoom,
    // plain, or refused: the background hold a trip home left comes
    // off first, or every foreground diff this open earns would be
    // forced straight back to background. Only with no cover up or
    // on its way: a second open landing mid-swap must not lift the
    // foreground hold that swap is standing under.
    if (!self.zoomSnapshotVC && !self.zoomPresenting) [self lc_clearSceneHoldForReopen];
    if (!self.isMaximized || self.zoomSnapshotVC || self.zoomPresenting) {
        if (!self.zoomSnapshotVC && !self.zoomPresenting) self.view.hidden = NO;
        return;
    }
    if (@available(iOS 18.0, *)) {
    } else {
        self.view.hidden = NO;
        return;
    }
    if (UIAccessibilityIsReduceMotionEnabled()) {
        // No zoom to drive and no picture to shrink: the window simply shows,
        // as it did before any of this, and the dots take it home.
        self.view.hidden = NO;
        return;
    }
    DecoratedAppSceneViewController *other = [self lc_otherZoomPresentedWindow];
    if (other) {
        // That app goes home without an animation, then this one opens on a
        // clean stage rather than from inside its picture.
        self.zoomPresenting = YES;
        __weak typeof(self) weakSelf = self;
        [other lc_dismissZoomAnimated:NO goesHome:YES completion:^{
            typeof(self) strongSelf = weakSelf;
            if (!strongSelf) return;
            strongSelf.zoomPresenting = NO;
            [strongSelf lc_openFullScreenWithZoomAnimated:animated];
        }];
        return;
    }
    UIWindow *window = self.view.window;
    // The real desktop icon, by item id, noted at tap time. No icon on
    // screen (search, a link, the dock's quick switch) or a cover already
    // up: the window simply shows, as before any of this, rather than a
    // zoom from nowhere or two covers tearing each other down.
    NSString *sourceID = [[LCZoomCoverState shared] sourceIDForBundleId:self.appSceneVC.bundleId];
    if (!window || !sourceID.length || [LCZoomCoverState shared].isCoverUp) {
        self.view.hidden = NO;
        return;
    }
    self.zoomWindowSize = window.bounds.size;

    // What the system scales: the scene this instant when it is on screen, the
    // last picture taken when reopening from home, and nothing but the plain
    // system background on a cold launch.
    UIView *snapshot = [self lc_captureZoomSnapshot];

    LCZoomSnapshotViewController *vc = [[LCZoomSnapshotViewController alloc] initWithSnapshotView:snapshot];
    __weak typeof(self) weakSelf = self;
    vc.leftEdgeShouldClaim = ^BOOL { return [weakSelf lc_guestLeftEdgeShouldGoHome]; };
    // A close gesture started: the picture is retaken now, of exactly what is
    // on screen, and only then does the live scene step aside for it.
    vc.onInteractionBegan = ^{ [weakSelf lc_beginZoomInteraction]; };
    vc.onInteractionTouchBegan = ^{ [weakSelf lc_prepareZoomInteraction]; };
    vc.onInteractionCancelled = ^{ [weakSelf lc_resumeLiveAfterZoomCancel]; };
    __weak LCZoomSnapshotViewController *weakVC = vc;
    vc.onDismissed = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf || strongSelf.zoomSnapshotVC != weakVC) return;
        strongSelf.zoomSnapshotVC = nil;
        [strongSelf lc_cleanupZoomGoesHome:YES];
    };

    vc.onPresented = ^{ [weakSelf lc_finishZoomPresentation:weakVC]; };
    self.zoomSnapshotVC = vc;
    LCZoomPresentedWindow = self;
    self.zoomPresenting = YES;
    if (!self.zoomCountedInManager) {
        self.zoomCountedInManager = YES;
        [MultitaskDockManager shared].zoomPresentationCount++;
    }
    [self lc_installZoomEdgeStrips];
    // A window already full screen and showing (the green dot, a promoted
    // partner, a cancelled split picker) is not opening — only its cover
    // is. Hiding it, adopting it into a controller not yet in any window
    // and waiting for SwiftUI to put that cover up took the guest out of
    // the window across runloops with its view hidden, and UIKit answered
    // with a background diff: the screen flashed and a playing video
    // paused. So the live window stays exactly where and as it is, the
    // cover (carrying a picture of this instant) goes up over it
    // unanimated, and lc_finishZoomPresentation adopts it in the same
    // turn the cover reports itself up. Siblings stay too: a full-screen
    // cover takes the stage out of the window anyway, a close gesture
    // hides them itself, and the finish has nothing to restore. The
    // strips are already in, as they must be — the mirror knows a guest
    // cover by them from viewWillAppear on, and its gate is shut until
    // the cover settles.
    BOOL liveSwap = !animated && !self.view.hidden;
    LCNavLogF(@"[LCNav] zoom open animated=%@ liveSwap=%@", animated ? @"yes" : @"no", liveSwap ? @"yes" : @"no");
    // Before anything that can earn a background diff — hiding,
    // adopting into a controller in no window yet, the cover taking
    // the stage out of the window, the adoption at the finish — and
    // held until half a second after that finish stands the live
    // window back in front.
    [self lc_beginSceneForegroundHold];
    if (!liveSwap) {
        [self lc_hideSiblingsForZoom];
        self.view.hidden = YES;
        // The window is adopted by the snapshot controller while nothing of it
        // shows, not after the entrance: re-parenting a visible guest scene at
        // the end of the zoom is a flash of whatever was under it.
        [self lc_adoptIntoZoomPresentation];
    }
    if (![[LCZoomCoverState shared] presentController:vc sourceID:sourceID animated:animated]) {
        // The cover refused (another landed first): tear this down and
        // simply show the window, never strand it adopted and hidden.
        self.zoomSnapshotVC = nil;
        [self lc_cleanupZoomGoesHome:NO];
        [self lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
        return;
    }
    if (liveSwap) {
        // The live window is waiting under (or, full-screen cover up,
        // out of the window behind) a still picture, so its finish must
        // not wait on a three-second timeout if only the appearance
        // report went missing: half a second on, a cover in the window
        // still presenting is finished here. lc_finishZoomPresentation
        // is once-only, so a real report landing first makes this a
        // no-op, and a cover not in the window is the timeout's below.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            typeof(self) strongSelf = weakSelf;
            LCZoomSnapshotViewController *presented = weakVC;
            if (!strongSelf || !presented || strongSelf.zoomSnapshotVC != presented || !strongSelf.zoomPresenting) return;
            if (!presented.view.window) return;
            LCNavLogF(@"[LCNav] live swap finish insurance fired");
            [strongSelf lc_finishZoomPresentation:presented];
        });
    }
    // A presentation whose completion never lands must not wedge this
    // window: `zoomPresenting` stuck on refuses every later open, which
    // on device is an icon that takes tap after tap and does nothing.
    // Seconds after any real entrance, still presenting means either the
    // picture never reached a window — tear it down and simply show the
    // window, as every other unsound presentation here does — or it is
    // up and only the completion went missing, so finish the open.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *presented = weakVC;
        if (!strongSelf || !presented || strongSelf.zoomSnapshotVC != presented || !strongSelf.zoomPresenting) return;
        if (presented.view.window) {
            [strongSelf lc_finishZoomPresentation:presented];
            return;
        }
        strongSelf.zoomSnapshotVC = nil;
        [presented dismissZoomAnimated:NO completion:^{
            [strongSelf lc_cleanupZoomGoesHome:NO];
            [strongSelf lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
        }];
    });
}

/// The entrance is over (or its completion went missing and the timeout
/// above found the picture up): the live window shows above the picture,
/// and the picture leaves the render tree. Idempotent by the callers'
/// `zoomPresenting` checks and by clearing it first here.
- (void)lc_finishZoomPresentation:(LCZoomSnapshotViewController *)vc {
    // Once only: a real completion landing after the timeout already
    // finished the open must not restore the live scene over a close
    // gesture the user has since begun.
    if (!self.zoomPresenting) return;
    if (self.zoomInteractionInFlight) {
        // The entrance landed under a swipe that interrupted it (or
        // a timeout found it up mid-gesture): showing the live scene
        // now would put a remote layer into the system's dismissal
        // and restore the window under the finger. The spring-back
        // runs this finish; a dismissal cleans up instead.
        self.zoomFinishPending = YES;
        return;
    }
    self.zoomPresenting = NO;
    if (self.zoomSnapshotVC != vc) {
        [self lc_restoreSiblingsAfterZoom];
        [self lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
        return;
    }
    // Already the snapshot's child on the animated path; on a live
    // swap this is the adoption itself. Either way it lands before
    // the settled report below: that report's pan scan used to run
    // while the window was still on the stage, cache whatever part
    // of the system's dismissal existed then, and stand for every
    // later scan — the dismissal the adoption provoked was never
    // suppressed, and a left swipe had two drivers.
    [self lc_adoptIntoZoomPresentation];
    [self lc_restoreSiblingsAfterZoom];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    [self lc_layoutZoomEdgeStrips];
    [self lc_applyLeftEdgeStripVisibility];
    // The entrance is over by whichever report landed here, so the edge
    // driver comes off its transition gate even when viewDidAppear was
    // the report that went missing — now that the hierarchy the scan
    // reads is the finished one.
    [vc notePresentationSettled];
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
    // The window stands full screen and live; the foreground hold
    // covers the hosting controller's last word on the move, then goes.
    [self lc_scheduleSceneForegroundHoldReleaseAfter:0.5];
    // Prewarm, a beat on, with no finger anywhere: the remote-scene
    // snapshot taken and installed hidden at the back, the pan cache
    // and pinch targets asked for again. The first swipe after
    // opening used to be the first to pay for all of it — a cold
    // snapshot path at touch-down, a hierarchy swap inside the began
    // the system anchors on, scans and logs around it — and it was
    // the one that ran to the corner; later swipes, everything warm,
    // behaved. Now the first swipe's path is the later ones' path:
    // touch-down recaptures and re-installs hidden (the screen as
    // the finger found it), began only unhides. What cannot be
    // prewarmed is the system's own first dismissal anchor — a
    // synthetic pinch would start a real dismissal — so that much
    // stays the system's. Guarded whole: a gesture, a dismissal or
    // another cover meanwhile and this does nothing.
    __weak typeof(self) weakSelf = self;
    __weak LCZoomSnapshotViewController *weakVC = vc;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        LCZoomSnapshotViewController *cover = weakVC;
        if (!strongSelf || !cover || strongSelf.zoomSnapshotVC != cover
            || strongSelf.zoomPresenting || strongSelf.zoomInteractionInFlight
            || strongSelf.view.hidden) return;
        [cover prepareSnapshot:[strongSelf lc_captureZoomSnapshot]];
        [cover prewarmInteraction];
    });
}

/// The desktop icon back, but only this window's: another app's
/// presentation may already have claimed the one hidden place.
- (void)lc_clearZoomHiddenIconIfOwn {
    LCZoomHiddenIconState *hidden = [LCZoomHiddenIconState shared];
    if (self.appSceneVC.bundleId.length
        && [hidden.bundleId isEqualToString:self.appSceneVC.bundleId]) {
        hidden.bundleId = nil;
    }
}

- (void)lc_hideSiblingsForZoom {
    if (self.zoomHiddenSiblings) return;
    NSMutableArray<UIView *> *hidden = [NSMutableArray array];
    for (UIView *sibling in [MultitaskDockManager shared].windowHostingView.subviews) {
        if (sibling != self.view && !sibling.hidden) {
            sibling.hidden = YES;
            [hidden addObject:sibling];
        }
    }
    self.zoomHiddenSiblings = hidden;
}

- (void)lc_restoreSiblingsAfterZoom {
    for (UIView *sibling in self.zoomHiddenSiblings) {
        // Still in the host only: a window closed meanwhile stays gone.
        if (sibling.superview) sibling.hidden = NO;
    }
    self.zoomHiddenSiblings = nil;
}

/// A finger landed on an edge strip: take the close picture now, hide
/// nothing. A tap that never becomes a swipe has cost one capture and
/// changed nothing on screen; a swipe's first moved frame no longer
/// waits on a synchronous remote-scene snapshot before the system gets
/// its began.
- (void)lc_prepareZoomInteraction {
    if (!self.zoomSnapshotVC || self.zoomInteractionInFlight) return;
    // Mid-entrance the picture on screen is the opening snapshot and
    // the live window is hidden inside it: there is nothing to
    // capture, and preparing (hiding) that picture would blank the
    // cover the finger is about to drive.
    if (self.zoomPresenting) return;
    UIView *before = self.lastZoomSnapshotView;
    UIView *captured = [self lc_captureZoomSnapshot];
    // Only a picture really taken now is stamped: a failed capture hands
    // the last one back, and stamping that would pass a stale screen off
    // as this instant's.
    self.zoomSnapshotCapturedAt = (captured && captured != before)
        ? CFAbsoluteTimeGetCurrent() : 0;
    // Installed hidden at the back and laid out now, a whole
    // recognition gate before began: began unhides a picture whose
    // layer has been through an ordinary commit, instead of swapping
    // the hierarchy in the event the system anchors on. A tap that
    // never becomes a swipe leaves it hidden under the live window,
    // which is where the prewarm left one anyway.
    if (captured && captured != before) [self.zoomSnapshotVC prepareSnapshot:captured];
}

/// A close gesture has the finger: the picture first, then the scene and the
/// controls step aside. The window itself stays visible and clear — the strip
/// carrying the gesture is inside it, and hiding the window would cancel the
/// touch the system is being driven by.
- (void)lc_beginZoomInteraction {
    if (!self.zoomSnapshotVC) return;
    self.zoomInteractionInFlight = YES;
    // The touch-down picture when it is this touch's (the screen exactly
    // as the finger found it), a fresh capture otherwise.
    BOOL fresh = self.zoomSnapshotCapturedAt > 0
        && CFAbsoluteTimeGetCurrent() - self.zoomSnapshotCapturedAt < 0.6
        && self.lastZoomSnapshotView;
    self.zoomSnapshotCapturedAt = 0;
    // updateSnapshot also shows the picture again, hidden while live.
    [self.zoomSnapshotVC updateSnapshot:fresh ? self.lastZoomSnapshotView
                                               : [self lc_captureZoomSnapshot]];
    // The picture stands; the guest pauses under it (deactivated,
    // as iOS does under the home gesture). A spring-back resumes it,
    // a dismissal leaves it paused for cleanup's background hold.
    [self lc_pauseGuestForZoomInteraction];
    // The strips stay in the container carrying the touch — hiding one
    // would cancel it — but their tint goes clear, so no band scales
    // along with the cover. Colour only; the touch is untouched.
    [self.zoomSnapshotVC setEdgeSensorTintVisible:NO];
    [self lc_hideSiblingsForZoom];
    self.appSceneVC.view.hidden = YES;
    self.lightsView.hidden = YES;
    self.topStripView.hidden = YES;
    self.tapOutsideScrim.hidden = YES;
    self.view.backgroundColor = UIColor.clearColor;
}

- (void)lc_resumeLiveAfterZoomCancel {
    self.zoomInteractionInFlight = NO;
    // Sprung back: the guest plays again, whichever state the cover
    // is in below.
    [self lc_resumeGuestAfterZoomInteraction];
    if (!self.zoomSnapshotVC) return;
    if (self.zoomFinishPending) {
        // The entrance landed under this gesture; its deferred
        // finish is the whole restore — live window, settled report,
        // prewarm — in the order an uninterrupted opening runs it.
        self.zoomFinishPending = NO;
        [self lc_finishZoomPresentation:self.zoomSnapshotVC];
        return;
    }
    if (self.zoomPresenting) {
        // Sprung back while the entrance is still growing: the
        // snapshot stays the picture and the live window stays hidden
        // inside it, exactly as the opening had them. The finish
        // shows the live scene when the entrance lands; a remote
        // layer shown mid-zoom is what the snapshot exists to avoid.
        // The strips' tint back on for that finish to inherit.
        [self.zoomSnapshotVC setEdgeSensorTintVisible:YES];
        return;
    }
    [self lc_restoreSiblingsAfterZoom];
    [self lc_restoreLiveParts];
    self.view.hidden = NO;
    [self lc_adoptIntoZoomPresentation];
    // Whatever the guest published under the finger applies now.
    [self lc_applyLeftEdgeStripVisibility];
    [[MultitaskDockManager shared] updateStatusBarFix];
}

/// The live window has to sit above the snapshot the system is presenting,
/// and the only legal place above a presented controller's picture is inside
/// that controller. Moving the whole window host into the UIWindow instead —
/// the first version — crashed on device the moment a maximized app opened:
/// every window in the host is a child of the SwiftUI root controller, and a
/// child controller's view may not live outside its parent's hierarchy
/// ("should have parent view controller:(null) but actual parent is
/// UIHostingController"). So this one window changes parents properly —
/// willMove, view out, removeFromParent, addChild, view in, didMove — and
/// changes back in lc_returnToStageFromZoom when the presentation comes down,
/// whichever way it comes down. The guest's remote layer is never touched;
/// only its container's parent changes. Idempotent: the open completion and
/// a cancelled gesture call it again just to re-front the window.
- (void)lc_adoptIntoZoomPresentation {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    if (!vc) return;
    if (self.parentViewController == vc) {
        // Already this cover's child; its view back inside it too if
        // anything took the view out on its own (an exit path removes
        // the view and leaves the containment standing).
        if (self.view.superview != vc.view) {
            [self.view removeFromSuperview];
            if (!CGRectIsEmpty(vc.view.bounds)) self.view.frame = vc.view.bounds;
            [vc.view addSubview:self.view];
        }
        [vc.view bringSubviewToFront:self.view];
        self.appSceneVC.delegate = self;
        [self.appSceneVC lc_pinSceneForeground];
        return;
    }
    // Only a real stage is remembered as the stage. A window reopened
    // while its last cover's teardown was still in flight is adopted
    // straight out of that old snapshot controller, and recording
    // *it* here is the red-dot crash: the return below then made the
    // window the old snapshot's child again and put its view in the
    // SwiftUI root's host -- "child view controller should have
    // parent view controller:<UIHostingController> but actual parent
    // is:<LCZoomSnapshotViewController>". Out of a cover, whatever
    // stage was remembered before it stands.
    UIViewController *parent = self.parentViewController;
    if (parent && ![parent isKindOfClass:LCZoomSnapshotViewController.class]) {
        self.zoomStageParent = parent;
    }
    [self lc_detachFromParentViewController];
    if (self.parentViewController) return; // never addChild over a standing parent
    [vc addChildViewController:self];
    if (!CGRectIsEmpty(vc.view.bounds)) self.view.frame = vc.view.bounds;
    self.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [vc.view addSubview:self.view];
    [self didMoveToParentViewController:vc];
    // Leaving a window for an instant clears the scene delegate (its way out
    // of a retain cycle when a window really closes); this window never left
    // the stage, so it goes straight back.
    self.appSceneVC.delegate = self;
    // And whatever background diff that instant out of the window earned
    // the guest is answered in the same turn: this window is full screen
    // and in front, and its video does not pause for changing parents.
    [self.appSceneVC lc_pinSceneForeground];
    LCNavLogF(@"[LCNav] zoom swap adopted into cover, coverInWindow=%@", vc.view.window ? @"yes" : @"no");
}

/// Out of whatever parent stands, in containment's one legal order --
/// willMove to nil, the view out, removeFromParent -- and nothing is
/// added anywhere until this has run. Idempotent: no parent only takes
/// the view out, and a second call does nothing at all.
- (void)lc_detachFromParentViewController {
    if (self.parentViewController) {
        [self willMoveToParentViewController:nil];
        [self.view removeFromSuperview];
        [self removeFromParentViewController];
    } else {
        [self.view removeFromSuperview];
    }
}

/// The nearest controller above a view -- the only parent UIKit accepts
/// for a child whose view lands in that view.
- (UIViewController *)lc_viewControllerOwningView:(UIView *)view {
    for (UIResponder *responder = view.nextResponder; responder; responder = responder.nextResponder) {
        if ([responder isKindOfClass:UIViewController.class]) return (UIViewController *)responder;
    }
    return nil;
}

/// Who a window standing in the host must be the child of: the host's
/// own owner read off the hierarchy as it is now (the SwiftUI root,
/// in or out of the window -- a full-screen cover takes the root's
/// view out of the window, not the host out of the root), and only
/// with the host owned by nobody the stage remembered at adoption.
/// A zoom snapshot controller is never the answer, remembered or
/// read: that answer is what crashed.
- (UIViewController *)lc_stageViewControllerForHost:(UIView *)host {
    UIViewController *owner = [self lc_viewControllerOwningView:host];
    if (owner && owner != self && ![owner isKindOfClass:LCZoomSnapshotViewController.class]) {
        return owner;
    }
    UIViewController *saved = self.zoomStageParent;
    if (saved && saved != self && ![saved isKindOfClass:LCZoomSnapshotViewController.class]) {
        return saved;
    }
    return nil;
}

/// The presentation is gone: this window goes back to the Home Screen
/// controller and the window host, by the same containment steps. A window
/// whose app exited while presented had its view taken off the stage already
/// (appSceneVCAppDidExit:) — it is only detached from the snapshot, never
/// put back on a stage it left.
///
/// Every state a teardown can actually find, not just the tidy one,
/// and idempotent over all of them: already the stage's child in the
/// host is a no-op (a cover that never adopted, a second cleanup);
/// a cover's child, a stray view in a cover under some other parent,
/// a view in the host under the wrong parent -- each is formally
/// detached whole first (lc_detachFromParentViewController) and only
/// then made the stage's child and put in the host, the stage being
/// the host's own owner rather than a remembered name that can be a
/// snapshot controller (see lc_adoptIntoZoomPresentation for how it
/// once was, and the crash that followed on the red dot).
- (void)lc_returnToStageFromZoom {
    if (LCZoomPresentedWindow == self) LCZoomPresentedWindow = nil;
    UIView *host = [MultitaskDockManager shared].windowHostingView;
    BOOL parentIsCover = [self.parentViewController isKindOfClass:LCZoomSnapshotViewController.class];
    if (!self.view.superview) {
        // The app exited while presented and its view was taken off
        // already: out of the snapshot, never back on a stage it left.
        if (parentIsCover) [self lc_detachFromParentViewController];
        self.zoomStageParent = nil;
        return;
    }
    UIViewController *stage = [self lc_stageViewControllerForHost:host];
    if (!stage) {
        // Nowhere legal to land: a cover's child is detached rather
        // than left to crash a later add, anything else stands as is.
        if (parentIsCover) [self lc_detachFromParentViewController];
        self.zoomStageParent = nil;
        return;
    }
    if (self.parentViewController == stage && self.view.superview == host) {
        self.zoomStageParent = nil;
        return;
    }
    [self lc_detachFromParentViewController];
    self.zoomStageParent = nil;
    if (self.parentViewController) {
        // The detachment did not take; adding a child or its view
        // anywhere from here is the crash itself, so nothing is added.
        LCNavLogF(@"[LCNav] zoom return: window still parented after detach, left detached");
        return;
    }
    self.view.autoresizingMask = UIViewAutoresizingNone;
    [stage addChildViewController:self];
    if (self.isMaximized && !CGRectIsEmpty(host.bounds)) self.view.frame = host.bounds;
    [host addSubview:self.view];
    [self didMoveToParentViewController:stage];
    self.appSceneVC.delegate = self;
}

/// The one way a zoom presentation comes down by code. `goesHome` leaves the
/// stage (edge swipe, yellow dot, another app opening), and cleanup puts
/// the guest under a background hold before it is staged again, so it
/// stops instead of playing on at home. Otherwise the caller places the
/// window — a small window, a half, picture in picture — from the completion,
/// with the presentation, strips and source already gone.
- (void)lc_dismissZoomAnimated:(BOOL)animated goesHome:(BOOL)goesHome completion:(void (^)(void))completion {
    LCZoomSnapshotViewController *vc = self.zoomSnapshotVC;
    if (!vc) {
        if (goesHome) [self lc_cleanupZoomGoesHome:YES];
        if (completion) completion();
        return;
    }
    // Cleared before the dismissal runs, so a state change landing mid-animation
    // sees no presentation to tear down twice, and the picture's own
    // viewDidDisappear cannot report this a second time.
    self.zoomSnapshotVC = nil;
    self.zoomPresenting = NO;
    if (animated) {
        // The yellow dot and its kin shrink the screen as it is now, not as it
        // was when the window opened.
        [vc updateSnapshot:[self lc_captureZoomSnapshot]];
        [self lc_hideSiblingsForZoom];
    }
    UIWindow *window = vc.view.window ?: self.view.window;
    if (!animated && !goesHome && window) {
        // Full screen to a small window, a half or picture in picture:
        // the app never leaves, so nothing about this may look like
        // leaving. The old path hid the live window, dismissed the
        // cover and only cleaned up in a completion a runloop or more
        // later — the guest out of the window and hidden across that
        // gap, which UIKit answered with a background diff: a flash, a
        // hitch, a playing video paused. Here the swap is one turn:
        // the window is back on the stage, visible, before the cover is
        // even asked to go, the scene is pinned foreground, and the
        // caller's completion runs exactly once, from exactly one of
        // the two branches below (the cover's own dismissal is handed
        // no completion at all, so its onDismiss and its fallback have
        // nothing to run twice). Cleanup cannot re-enter this: the
        // snapshot controller was cleared above, so anything it calls
        // that asks for a dismissal finds no presentation.
        //
        // The foreground hold opens before cleanup moves anything,
        // because the same-turn swap alone did not stop the hosting
        // controller answering the re-parenting (or the stage's
        // absence) with a background diff — the video paused, then
        // the pin resumed it. Under the hold that diff is answered
        // inside its own update. It lifts about half a second after
        // the caller's placement animation lands (the wrapper below:
        // a small window or a half takes some 0.3s to get there),
        // and the placement's first frame sync skips the resize
        // debounce, so the guest is told its new size in the turn the
        // frame starts moving instead of 50ms into the animation.
        [self lc_beginSceneForegroundHold];
        __weak typeof(self) weakDownSelf = self;
        void (^placeAndRelease)(void) = ^{
            typeof(self) strongSelf = weakDownSelf;
            if (!strongSelf) {
                if (completion) completion();
                return;
            }
            strongSelf.appSceneVC.shouldSkipDebounceOnce = YES;
            if (completion) completion();
            [strongSelf lc_scheduleSceneForegroundHoldReleaseAfter:0.8];
        };
        UIView *host = [MultitaskDockManager shared].windowHostingView;
        BOOL hostInWindow = host.window != nil;
        LCNavLogF(@"[LCNav] zoom swap down hostInWindow=%@ viewHidden=%@",
              hostInWindow ? @"yes" : @"no", self.view.hidden ? @"yes" : @"no");
        if (hostInWindow) {
            // The stage never left the window: the live window moves
            // onto it in this turn, the now-empty cover is hidden so
            // SwiftUI taking its time over the removal shows nothing,
            // and the caller places the window at once.
            [self lc_cleanupZoomGoesHome:NO];
            vc.view.hidden = YES;
            [vc dismissZoomAnimated:NO completion:nil];
            [self.appSceneVC lc_pinSceneForeground];
            placeAndRelease();
            return;
        }
        // A full-screen cover took the presenter — stage and all — out
        // of the window, so the stage only returns when SwiftUI takes
        // the cover down. A picture of the window as it is this instant
        // stands in the window for that gap (never a flash of desktop,
        // never the cover's older picture), the live window is put back
        // on the stage and pinned foreground in this same turn, and the
        // shield comes down the moment the stage is in the window again.
        UIView *shield = self.view.hidden ? nil : [self pictureOfWindow];
        if (shield) {
            if (self.view.superview) {
                shield.frame = [self.view.superview convertRect:self.view.frame toView:window];
            }
            shield.userInteractionEnabled = NO;
            [window addSubview:shield];
        }
        [self lc_cleanupZoomGoesHome:NO];
        [self.appSceneVC lc_pinSceneForeground];
        [vc dismissZoomAnimated:NO completion:nil];
        [self lc_settleZoomSwapShield:shield host:host attemptsLeft:20 completion:placeAndRelease];
        return;
    }
    // Going home, or a down-swap with no window to swap in: the
    // latter still never leaves, so it stands under the same hold
    // until its placement has had its beat. Going home gets the
    // background hold in cleanup, before the window is put back on
    // the stage visible.
    if (!goesHome) [self lc_beginSceneForegroundHold];
    self.view.hidden = YES;
    __weak typeof(self) weakSelf = self;
    [vc dismissZoomAnimated:animated completion:^{
        typeof(self) strongSelf = weakSelf;
        if (strongSelf) [strongSelf lc_cleanupZoomGoesHome:goesHome];
        if (completion) completion();
        if (!goesHome) [strongSelf lc_scheduleSceneForegroundHoldReleaseAfter:0.8];
    }];
}

/// The stage coming back under a dismissed full-screen cover, watched a
/// frame at a time: the snapshot shield comes down, the scene is pinned
/// foreground again now that its view is really in the window, and the
/// caller's completion runs — once, here or at the deadline, never
/// wedged behind a stage that does not return.
- (void)lc_settleZoomSwapShield:(UIView *)shield host:(UIView *)host attemptsLeft:(NSInteger)attemptsLeft completion:(void (^)(void))completion {
    if (host.window || attemptsLeft <= 0) {
        LCNavLogF(@"[LCNav] zoom swap settled hostInWindow=%@ attemptsLeft=%ld",
              host.window ? @"yes" : @"no", (long)attemptsLeft);
        [shield removeFromSuperview];
        [self.appSceneVC lc_pinSceneForeground];
        if (completion) completion();
        return;
    }
    __weak typeof(self) weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.016 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) {
            [shield removeFromSuperview];
            if (completion) completion();
            return;
        }
        [strongSelf lc_settleZoomSwapShield:shield host:host attemptsLeft:attemptsLeft - 1 completion:completion];
    });
}

/// Closes through the system: the picture shrinks into the icon, the same
/// transition played backwards, and the app goes home.
- (void)lc_closeFullScreenWithZoomAnimated:(BOOL)animated completion:(void (^)(void))completion {
    [self lc_dismissZoomAnimated:animated goesHome:YES completion:completion];
}

/// The presentation is gone: strips, source and this window's share of the
/// manager's count go with it, the live parts are put back as they were, and
/// the host returns under the Home Screen. Going home also leaves the stage —
/// process, state and the last snapshot kept, so tapping the icon again grows
/// that picture back out.
- (void)lc_cleanupZoomGoesHome:(BOOL)goesHome {
    // A newer cover owns this window: this teardown is an old
    // dismissal reporting late (its completion block, an onDismiss, a
    // timeout -- every caller clears zoomSnapshotVC before asking, so
    // a cover standing here can only be a later one). Running it would
    // tear the new presentation's window out of its snapshot, hold a
    // reopened guest in the background and uncount a presentation
    // still up; the new cover's own teardown does all of this, once.
    // The caller's completion still runs where it was handed one.
    if (self.zoomSnapshotVC) {
        LCNavLogF(@"[LCNav] zoom cleanup skipped: a newer cover owns the window");
        return;
    }
    if (goesHome) {
        // Background before the stage, and held there. Cleanup puts
        // the window back in the host visible, restores its live
        // parts, and only then hides it — and hidden revokes no
        // appearance, so the guest's last word was foreground active
        // and its video played on at the Home Screen, after the pause
        // the dismissal itself had earned it. The hold reads the
        // scene as it stands, forces foreground off with the
        // deactivation reasons the system was really last seen
        // writing (never an invented bit), and answers every
        // foreground diff the staging below provokes inside its own
        // update. It stands until a reopen clears it. Edge swipe and
        // the full-screen yellow dot both come through here; a small
        // window into the dock (hideInDock) does not, and keeps
        // playing exactly as it always has.
        LCSceneHoldBackground(self.appSceneVC.presenter.scene);
        // Hidden before the stage, window and scene alike: re-parenting
        // a visible window into the host is an appearance, and the
        // foreground diff it earns should never be provoked in the
        // first place, hold or no hold. The restore below keeps the
        // scene hidden too; a reopen unhides both on its own path.
        self.view.hidden = YES;
        self.appSceneVC.view.hidden = YES;
        // Parked before the stage (lc_parkSceneVC): hidden was
        // not enough, on device -- re-parenting even a hidden
        // window is an appearance, and the hosting controller
        // answered it with an activating updateSettings: whose
        // after-the-block half no hold can govern, one turn of
        // foreground and a beat of video at home. An empty
        // shell re-staged earns no such call. Already parked
        // (the cards, a cross-page close) is a no-op. Staying
        // -- a small window, a half, picture in picture,
        // goesHome NO -- never parks: that window never leaves
        // and its guest keeps playing exactly as accepted.
        [self lc_parkSceneVC];
    }
    // Back on the stage first: everything below (hidden, sent to back, the
    // caller's small window or half) is stage placement, and the snapshot
    // controller this window was a child of is already gone.
    [self lc_returnToStageFromZoom];
    [self lc_restoreSiblingsAfterZoom];
    [self lc_removeZoomEdgeStrips];
    [self.zoomSourceView removeFromSuperview];
    self.zoomSourceView = nil;
    self.zoomPresenting = NO;
    self.zoomInteractionInFlight = NO;
    self.zoomFinishPending = NO;
    // Going home, cleanup's background hold above already replaced
    // the gesture's pause — the guest stays paused into the icon.
    // Staying (a small window, a half), no pause may outlive the
    // cover it was taken for.
    if (goesHome) {
        self.zoomPauseHoldGeneration = 0;
        self.zoomPauseHoldIsBackground = NO;
    } else {
        [self lc_resumeGuestAfterZoomInteraction];
    }
    [self lc_clearZoomHiddenIconIfOwn];
    if (self.zoomCountedInManager) {
        self.zoomCountedInManager = NO;
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        dock.zoomPresentationCount = MAX(0, dock.zoomPresentationCount - 1);
    }
    [self lc_restoreLivePartsKeepingSceneHidden:goesHome];
    self.view.alpha = 1;
    self.view.transform = CGAffineTransformIdentity;
    if (goesHome) {
        self.view.hidden = YES;
        self.view.layer.cornerRadius = self.isMaximized ? 0 : LCWindowCornerRadius;
        [self setTapOutsideScrimVisible:NO];
        [self.view.superview sendSubviewToBack:self.view];
    } else {
        // The caller places it from here, on stage and running.
        self.view.hidden = NO;
    }
    // The host back above the desktop, as on every open: the presentation
    // that covered it is gone.
    [[MultitaskDockManager shared] ensureWindowHostingViewOnStage];
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
    // No tap-outside scrim to re-sync here: the zc dock never raises one
    // (the window's own scrim is dropped with the window above).
}

/// A window that has just become full screen by some path other than opening —
/// green dot, promoted partner, cancelled split picker, back from picture in
/// picture — gets the presentation (and with it the edge swipes) put up under
/// it, unanimated, once its frame has settled.
- (void)lc_syncZoomPresentationForFullScreen {
    if (!self.isMaximized || self.view.hidden || self.zoomSnapshotVC || self.zoomPresenting) return;
    [self lc_openFullScreenWithZoomAnimated:NO];
}

#pragma mark - Close / minimize / maximize

- (void)closeWindow {
    // zContainer 2.0's red dot: the window fades out shrinking a
    // touch, full screen and small alike. A picture of it, in the
    // window on top of everything, does the fading while the real
    // close below runs exactly as it always did and at once -- no
    // termination delayed behind an animation, no zoom teardown
    // raced, and the desktop is simply revealed as the picture
    // goes. Reduce Motion, or nothing to picture, closes plain.
    if (!_isAppTerminationRequested && !self.view.hidden
        && !UIAccessibilityIsReduceMotionEnabled() && self.view.window) {
        UIView *picture = [self pictureOfWindow];
        if (picture) {
            UIWindow *window = self.view.window;
            picture.frame = [self.view.superview convertRect:self.view.frame toView:window];
            [window addSubview:picture];
            [UIView animateWithDuration:0.28 delay:0
                                options:UIViewAnimationOptionCurveEaseIn
                             animations:^{
                picture.alpha = 0;
                picture.transform = CGAffineTransformMakeScale(0.94, 0.94);
            } completion:^(BOOL finished) {
                [picture removeFromSuperview];
            }];
        }
    }
    // The app is leaving: take its zoom presentation down at once, never
    // animating a picture of something that is about to stop existing —
    // and only then terminate. Terminating in the same breath raced the
    // presentation's asynchronous cleanup: the window was still out of
    // its window with the scene's delegate cleared, so a guest that died
    // quickly reported its exit to nobody, stayed in the dock's list,
    // and every later tap brought the corpse back instead of launching.
    // The unanimated completion is guaranteed (onDismiss, or its
    // fallback), with the window back on stage and the delegate restored.
    if (self.zoomSnapshotVC) {
        __weak typeof(self) weakSelf = self;
        [self lc_closeFullScreenWithZoomAnimated:NO completion:^{
            [weakSelf lc_finishCloseWindow];
        }];
        return;
    }
    [self lc_finishCloseWindow];
}

- (void)lc_finishCloseWindow {
    // Once: a second close landing while the first termination is in
    // flight must not promote partners or terminate twice.
    if (_isAppTerminationRequested) return;
    if (self.stashTab) {
        [self.stashTab removeFromSuperview];
        self.stashTab = nil;
    }
    self.isStashed = NO;
    [self cancelLightsAutoDismiss];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    // Closing one half: the other takes the whole screen, for
    // good — and no marker naming this window survives it.
    [self promoteSplitPartnerToFullScreenCanReturn:NO];
    [self clearSplitLinkageMarkersForPartnerUUID:self.dataUUID];
    // The divider goes with the pair; refresh once the window is
    // actually gone too (appSceneVCAppDidExit:).
    [self refreshSplitDivider];
    _isAppTerminationRequested = true;
    // Dead from here (lc_isDead), whatever the exit report's
    // timing: the green dot before its desktop name goes with
    // the close itself, not whenever the process is heard from.
    [[MultitaskDockManager shared] refreshWindowVisibility];
    if ([_appSceneVC isAppRunning]) {
        [_appSceneVC terminate];
    } else {
        [self appSceneVCAppDidExit:self.appSceneVC];
    }
}

- (void)minimizeWindow {
    // The capsule stays as it was left -- expanded stays expanded
    // through the dock and back out; only its first-open timer
    // stops, so nothing shrinks it unseen. A touch anywhere else
    // still shrinks it, exactly as before.
    [self cancelLightsAutoDismiss];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    if (self.view.hidden || self.isMinimizing) return;
    // Still pouring out of its icon on a first open (the window
    // at alpha 0 under the picture): that trip ends here, whole,
    // or its superseded completion would never clear the flag and
    // no restore would ever bring this window back.
    if (self.lc_genieRestoring) {
        self.lc_genieRestoring = NO;
        [self.dockFlyer removeFromSuperview];
        self.dockFlyer = nil;
        self.view.alpha = 1;
    }
    // A full-screen window has an icon to go back to: it goes home the way the
    // edge swipe does, the system shrinking its picture into that icon.
    if (self.isMaximized && self.zoomSnapshotVC) {
        self.isOpeningIntoSplitSlot = NO;
        [self lc_closeFullScreenWithZoomAnimated:YES completion:nil];
        return;
    }
    self.isOpeningIntoSplitSlot = NO;
    // The window's one cached picture, taken while it still shows: a
    // full-screen window's cover captures its own on the way down
    // (the branch above), but a small or split window, or a full
    // screen with no cover up, used to hide with whatever picture an
    // earlier zoom left, or none — and hidden, the guest cannot be
    // pictured again. The app switcher's card is what reads it.
    [self lc_captureZoomSnapshot];
    // Minimizing one half: the other takes the whole screen until this
    // window comes back to its half.
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    // zc's minimize: a picture of the window goes into the dock in its
    // place, and the window itself hides at once, untouched — nothing that
    // moves or resizes the window meanwhile can throw the animation off, and
    // the app isn't scaled on the way.
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    self.view.alpha = 1;
    UIView *hostView = self.view.superview;
    CGRect icon = hostView ? [self lc_minimizeTargetRectInHost:hostView] : CGRectNull;
    // A floating small window whose icon plainly stands on
    // another page: the remembered rect is an empty slot (or
    // somebody else's icon) on the page showing, so the genie
    // is sucked to the middle of the glass, a third down, and
    // fades there instead -- iOS's own landing with the icon
    // nowhere on the glass, in this window's own motion. Null
    // for everything else (full screen, a split half, the quick
    // bar on, the dock, a folder, this page, nobody able to
    // swear), and those keep the target above whole.
    CGRect crossPageRect = hostView ? [self lc_crossPageGenieRectInHost:hostView] : CGRectNull;
    BOOL crossPage = !CGRectIsNull(crossPageRect);
    if (crossPage) icon = crossPageRect;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    // The quick bar off and a small or split window with its icon
    // showing: the macOS genie into that icon, below. The bar on
    // keeps zc's flyer into the bar exactly as it was, full screen
    // keeps the system's zoom (or, with no cover up, the flyer it
    // always had), and Reduce Motion and a missing icon keep the
    // fade in place.
    CGRect windowRect = self.view.frame;
    BOOL genie = hostView && !self.isMaximized && !reduceMotion
        && !CGRectIsNull(icon)
        && ![MultitaskDockManager shared].isQuickBarEnabled;
    // One snapshot picture either way -- the flyer's own. The genie
    // deforms that one quad (lc_animateGeniePicture:); it takes no
    // second capture, and nothing synchronous stands between the
    // tap and the first frame but the snapshot the flyer always took.
    UIView *flyer = hostView ? [self pictureOfWindow] : nil;
    genie = genie && flyer != nil;
    if (genie) {
        // Kept for the way back out: hidden, the guest scene cannot
        // be pictured again (lc_geniePicture).
        self.lc_geniePicture = flyer;
    }
    if (flyer) {
        // Over the other windows, under the dock it goes into.
        [hostView addSubview:flyer];
    }
    // Full screen with no cover up (the zoom never landed, or was
    // refused): the yellow dot still goes home, so it still gets the
    // background hold the cover path takes in cleanup — this branch
    // used to hide the window and leave the guest foreground active,
    // video playing on at the Home Screen. After the picture, so the
    // flyer is of the screen as it was; a small or split window into
    // the dock keeps playing exactly as it always has, and a reopen
    // clears the hold (restoreFromDock, the open path).
    if (self.isMaximized) {
        LCSceneHoldBackground(self.appSceneVC.presenter.scene);
    }
    [self hideInDock];
    if (!flyer) return;
    self.dockFlyer = flyer;

    void (^landed)(BOOL) = ^(BOOL finished) {
        [flyer removeFromSuperview];
    };
    // Not the system's .zoom, on any of these paths: that transition
    // maps a whole full-screen cover onto the source icon, so a small
    // window pictured inside one would land as a sliver at a
    // proportional offset inside the icon, never as the icon, and
    // putting the one guest cover up would also take the full-screen
    // state machine (siblings, edge strips, the scene background
    // hold a small window must not get) with it.
    if (genie) {
        // Into the Home Screen icon as a Mac window goes into the
        // Dock. The window is already hidden and untouched, exactly
        // as under the flyer: no hold, no resize, a video in a small
        // window plays on behind the picture as it always has.
        LCNavLogF(@"[LCNav] small genie minimize crossPage=%@ snap=%ld target=%.0f,%.0f %.0fx%.0f fade=%.2f uuid=%@",
                  crossPage ? @"yes" : @"no", (long)self.snapSlot,
                  icon.origin.x, icon.origin.y, icon.size.width, icon.size.height,
                  crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare, self.dataUUID);
        [self lc_animateGeniePicture:flyer
                          windowRect:windowRect
                            iconRect:icon
                             reverse:NO
                           fadeShare:crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare
                          completion:^{
            // Off the stage only: the picture stays in
            // lc_geniePicture for the way back out. A restore that
            // landed mid-flight superseded this trip, and the
            // generation guard in lc_animateGeniePicture: keeps
            // this completion from running at all then.
            [flyer removeFromSuperview];
        }];
        return;
    }
    if (CGRectIsNull(icon) || reduceMotion) {
        // With nowhere showing to go, or with Reduce Motion on, it fades away
        // where it is.
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
            flyer.alpha = 0;
            if (!reduceMotion) {
                flyer.transform = CGAffineTransformMakeScale(0.85, 0.85);
            }
        } completion:landed];
        return;
    }
    // Into its app's icon, as a Mac window goes into the Dock: it shrinks
    // as it sets off, follows into the icon, and fades there.
    CGFloat scale = [self scaleIntoRect:icon];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        flyer.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    } completion:landed];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:UIViewAnimationOptionCurveEaseOut animations:^{
        flyer.transform = CGAffineTransformMakeScale(scale, scale);
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare delay:LCDockAnimationDuration * (1 - LCDockFadeShare) options:UIViewAnimationOptionCurveEaseIn animations:^{
        flyer.alpha = 0;
    } completion:nil];
}

/// A picture of the window where it is, with its corners and shadow, to go
/// into the dock in its place. Nil when there's nothing to picture.
- (UIView *)pictureOfWindow {
    if (CGRectIsEmpty(self.view.bounds)) return nil;
    UIView *picture = [self.view snapshotViewAfterScreenUpdates:NO];
    if (!picture) return nil;
    UIView *flyer = [[UIView alloc] initWithFrame:self.view.frame];
    flyer.userInteractionEnabled = NO;
    picture.frame = flyer.bounds;
    // The window's own corners, on the picture itself: a snapshot of
    // a remote guest scene comes back square whatever the window
    // masked, and the red dot's fade -- shrinking in plain sight --
    // showed every square corner of it. Radius, continuous curve and
    // which corners (a split half rounds only its inner two) read
    // off the window as it stands. Full screen the window's radius
    // is 0 and its visible corners are the screen's, so the screen's
    // radius is what the picture shrinks with, as iOS's own does.
    // Clipped here, never on the flyer, whose shadow clipping would
    // take whole.
    CALayer *windowLayer = self.view.layer;
    CGFloat cornerRadius = windowLayer.cornerRadius;
    if (cornerRadius <= 0 && self.isMaximized) cornerRadius = LCDisplayCornerRadius();
    picture.layer.cornerRadius = cornerRadius;
    picture.layer.cornerCurve = kCACornerCurveContinuous;
    picture.layer.maskedCorners = windowLayer.maskedCorners;
    picture.clipsToBounds = YES;
    [flyer addSubview:picture];
    // The picture stops at the window's edges, so its shadow goes around it.
    flyer.layer.shadowColor = windowLayer.shadowColor;
    flyer.layer.shadowOpacity = windowLayer.shadowOpacity;
    flyer.layer.shadowRadius = windowLayer.shadowRadius;
    flyer.layer.shadowOffset = windowLayer.shadowOffset;
    flyer.layer.shadowPath = [UIBezierPath bezierPathWithRoundedRect:flyer.bounds cornerRadius:cornerRadius].CGPath;
    return flyer;
}

#pragma mark - The genie into the Home Screen icon (quick bar off)

/// The window's one picture between the window's rect and the
/// icon's, deformed as a single quad -- into the icon, or in
/// reverse back out of it, the same samples read the other way, so
/// the way out is the way in undone and neither can drift from the
/// other. Keyframes in the render server rather than a display link
/// here: the desktop relayouts behind a minimize and a restore, and
/// a main thread busy with that must not be able to hold a frame.
///
/// The shape is worked out at the quad's two edges across the trip.
/// The edge nearest the icon sets off at once, is stretched out to
/// the icon by four fifths of the duration and stands there
/// icon-narrow as the neck; the far edge barely moves for the first
/// sixth, stays near the window's width while it stands, then
/// accelerates in, so the picture first stretches, then is sucked
/// through the neck rather than melted down evenly. Across the trip
/// an edge gives up the window's width by how far it has actually
/// travelled, the far edge later and sharper, and each edge's centre
/// bends toward the icon's by its own progress -- wide where it
/// still stands, icon-narrow at the neck, whichever way the icon
/// lies, since the trip's axis is whichever the icon is mostly
/// along and the leading end is whichever it is past. What one quad
/// cannot do is curve: the funnel's sides are straight lines from
/// the wide end to the neck where a Mac's bow inward. That is the
/// settled trade -- the curved sheet was the stutter.
///
/// The quad is the exact trapezoid between its two edges -- shear
/// for the centres standing apart, the perspective term for the
/// widths differing (the perspective also foreshortens the picture
/// toward the neck, which is most of the suck) -- and it ends as the
/// picture squeezed exactly onto the icon's rect, fading over
/// `fadeShare` of the trip -- the last tenth into a showing icon,
/// where the icon's own art takes over, wider across pages, where
/// nothing does; in reverse that share is the first of the trip,
/// out of the art (or out of the empty glass), the far edge shooting
/// out first the way a Mac's does. Only the one layer's position,
/// transform and opacity move: no bounds, no layout, the guest never
/// re-laid out, and the picture's own size stays the size it was
/// taken at, whatever rect it is poured between -- a window whose
/// frame changed while it was away still lands exactly on it.
///
/// A trip supersedes whatever trip the picture was on: the
/// generation moves first, so the old trip's completion, fired by
/// its animations being removed, runs into the guard and does
/// nothing.
- (void)lc_animateGeniePicture:(UIView *)picture windowRect:(CGRect)windowRect iconRect:(CGRect)icon reverse:(BOOL)reverse fadeShare:(CGFloat)fadeShare completion:(void (^)(void))completion {
    NSUInteger generation = ++self.lc_genieGeneration;
    if (!picture || CGRectIsEmpty(windowRect) || CGRectIsEmpty(icon)) {
        if (completion) completion();
        return;
    }
    // Along the trip (primary) and across it (secondary). Mostly
    // above or below is a vertical trip; mostly beside, a horizontal
    // one; a diagonal short of mostly-sideways keeps the axis a
    // Mac's genie has.
    BOOL vertical = fabs(CGRectGetMidY(icon) - CGRectGetMidY(windowRect))
        >= fabs(CGRectGetMidX(icon) - CGRectGetMidX(windowRect)) * 0.6;
    CGFloat windowPrimary = vertical ? CGRectGetMinY(windowRect) : CGRectGetMinX(windowRect);
    CGFloat windowPrimaryLength = vertical ? windowRect.size.height : windowRect.size.width;
    CGFloat windowSecondaryCenter = vertical ? CGRectGetMidX(windowRect) : CGRectGetMidY(windowRect);
    CGFloat windowSecondaryLength = vertical ? windowRect.size.width : windowRect.size.height;
    CGFloat iconPrimary = vertical ? CGRectGetMinY(icon) : CGRectGetMinX(icon);
    CGFloat iconPrimaryLength = vertical ? icon.size.height : icon.size.width;
    CGFloat iconSecondaryCenter = vertical ? CGRectGetMidX(icon) : CGRectGetMidY(icon);
    CGFloat iconSecondaryLength = vertical ? icon.size.width : icon.size.height;
    // Which end of the window the icon is past: that edge leads.
    BOOL leadingAtEnd = iconPrimary + iconPrimaryLength / 2
        >= windowPrimary + windowPrimaryLength / 2;
    CGSize natural = picture.bounds.size;
    CGFloat naturalWidth = MAX(natural.width, 0.5);
    CGFloat naturalHeight = MAX(natural.height, 0.5);

    const NSInteger samples = LCGenieSampleCount;
    CGFloat fade = MIN(MAX(fadeShare, 0.05), 0.90);
    NSMutableArray<NSValue *> *positions = [NSMutableArray arrayWithCapacity:samples];
    NSMutableArray<NSValue *> *transforms = [NSMutableArray arrayWithCapacity:samples];
    NSMutableArray<NSNumber *> *opacities = [NSMutableArray arrayWithCapacity:samples];
    NSMutableArray<NSNumber *> *keyTimes = [NSMutableArray arrayWithCapacity:samples];

    for (NSInteger sample = 0; sample < samples; sample++) {
        CGFloat played = (CGFloat)sample / (samples - 1);
        // Where the picture stands between window (0) and icon (1),
        // whichever way it is travelling.
        CGFloat t = reverse ? 1 - played : played;
        [keyTimes addObject:@(played)];
        [opacities addObject:@(1 - LCGenieSmooth((t - (1 - fade)) / fade))];
        // The two edges' windows of the duration: the leading edge
        // there by four fifths and standing as the neck, the far
        // edge late to leave and fast to land.
        CGFloat leadingProgress = LCGenieSmooth(t / 0.80);
        CGFloat farProgress = pow(LCGenieSmooth((t - 0.16) / 0.84), 1.25);

        CGFloat edgePrimary[2];
        CGFloat edgeCenter[2];
        CGFloat edgeLength[2];
        for (NSInteger j = 0; j < 2; j++) {
            BOOL leading = (j == 1) == leadingAtEnd;
            CGFloat q = leading ? leadingProgress : farProgress;
            CGFloat from = windowPrimary + j * windowPrimaryLength;
            CGFloat to = iconPrimary + j * iconPrimaryLength;
            edgePrimary[j] = from + (to - from) * q;
            edgeCenter[j] = windowSecondaryCenter
                + (iconSecondaryCenter - windowSecondaryCenter) * LCGenieSmooth(q);
            // Width by ground covered, the far edge keeping the
            // window's width longer and giving it up sharper.
            CGFloat narrowing = leading
                ? pow(LCGenieSmooth((q - 0.05) / 0.95), 1.1)
                : pow(LCGenieSmooth((q - 0.10) / 0.90), 1.3);
            edgeLength[j] = windowSecondaryLength
                + (iconSecondaryLength - windowSecondaryLength) * narrowing;
        }
        // An icon the window already covers can send the edges past
        // each other mid-flight; they keep their order, a point
        // apart. Both ends of the trip are ordered already, so
        // neither the window nor the icon rect is touched by this.
        edgePrimary[1] = MAX(edgePrimary[1], edgePrimary[0] + 1);

        CGFloat primaryCenter = (edgePrimary[0] + edgePrimary[1]) / 2;
        CGFloat primaryLength = MAX(edgePrimary[1] - edgePrimary[0], 1);
        CGFloat secondaryCenter = (edgeCenter[0] + edgeCenter[1]) / 2;
        CGFloat offset0 = edgeCenter[0] - secondaryCenter;
        CGFloat offset1 = edgeCenter[1] - secondaryCenter;
        CGFloat length0 = MAX(edgeLength[0], 1);
        CGFloat length1 = MAX(edgeLength[1], 1);
        // The trapezoid in one number: the perspective denominator
        // stands at 1 - taper across the first edge and 1 + taper
        // across the second, which is exactly the ratio of their
        // widths, and stays inside (-1, 1) however narrow the neck
        // gets.
        CGFloat ratio = length0 / length1;
        CGFloat taper = (ratio - 1) / (ratio + 1);
        CATransform3D transform = CATransform3DIdentity;
        if (vertical) {
            transform.m11 = length0 * (1 - taper) / naturalWidth;
            transform.m22 = primaryLength / naturalHeight;
            transform.m21 = (offset1 * (1 + taper) - offset0 * (1 - taper)) / naturalHeight;
            transform.m41 = (offset0 * (1 - taper) + offset1 * (1 + taper)) / 2;
            transform.m42 = primaryLength * taper / 2;
            transform.m24 = 2 * taper / naturalHeight;
        } else {
            transform.m22 = length0 * (1 - taper) / naturalHeight;
            transform.m11 = primaryLength / naturalWidth;
            transform.m12 = (offset1 * (1 + taper) - offset0 * (1 - taper)) / naturalWidth;
            transform.m42 = (offset0 * (1 - taper) + offset1 * (1 + taper)) / 2;
            transform.m41 = primaryLength * taper / 2;
            transform.m14 = 2 * taper / naturalWidth;
        }
        CGPoint center = vertical
            ? CGPointMake(secondaryCenter, primaryCenter)
            : CGPointMake(primaryCenter, secondaryCenter);
        [positions addObject:[NSValue valueWithCGPoint:center]];
        [transforms addObject:[NSValue valueWithCATransform3D:transform]];
    }

    CALayer *layer = picture.layer;
    [CATransaction begin];
    if (completion) {
        __weak typeof(self) weakSelf = self;
        [CATransaction setCompletionBlock:^{
            // Superseded trips do nothing (see above); a window gone
            // altogether still gets its completion, which only ever
            // takes the picture down or finds nothing to show.
            __strong typeof(weakSelf) strongSelf = weakSelf;
            if (strongSelf && strongSelf.lc_genieGeneration != generation) return;
            completion();
        }];
    }
    // Whatever trip the picture was last on ends here.
    [layer removeAllAnimations];
    // The model stands where the trip lands, so the animations can
    // simply be removed on completion (the default) and nothing
    // snaps back -- no fill mode, no removedOnCompletion to keep
    // alive past the trip.
    layer.position = positions.lastObject.CGPointValue;
    layer.transform = transforms.lastObject.CATransform3DValue;
    layer.opacity = opacities.lastObject.floatValue;
    NSDictionary<NSString *, NSArray *> *tracks = @{
        @"position": positions,
        @"transform": transforms,
        @"opacity": opacities,
    };
    for (NSString *keyPath in tracks) {
        CAKeyframeAnimation *animation = [CAKeyframeAnimation animationWithKeyPath:keyPath];
        animation.values = tracks[keyPath];
        animation.keyTimes = keyTimes;
        animation.duration = LCGenieDuration;
        animation.calculationMode = kCAAnimationLinear;
        [layer addAnimation:animation forKey:[@"lcGenie." stringByAppendingString:keyPath]];
    }
    [CATransaction commit];
}

/// Hides the window as it goes into the dock, and sends it behind the
/// others, so the dock brings it back in front.
- (void)hideInDock {
    self.isMinimizing = NO;
    self.view.hidden = YES;
    // A window that leaves the stage drops its tap-outside scrim with it —
    // a hidden window must never carry one back in when it returns.
    [self setTapOutsideScrimVisible:NO];
    [self.view.superview sendSubviewToBack:self.view];
    // A tucked-away window comes back out while it's hidden, so it shows on
    // screen when the multitask dock brings it back.
    if (self.isStashed) {
        [self unstashAnimated:NO];
    }
    [self refreshSplitDivider];
    [[MultitaskDockManager shared] updateStatusBarFix];
}

- (void)restoreFromDock {
    // Back on stage is back in the foreground: a background hold
    // left by a trip home (a maximized window shrunk since, say)
    // comes off before the window shows.
    [self lc_clearSceneHoldForReopen];
    // Already pouring back out of its icon, the window still hidden
    // under the sheet: a second tap leaves that trip to land.
    if (self.lc_genieRestoring) return;
    // A window brought back before its picture reached the dock comes
    // straight back out.
    [self.dockFlyer removeFromSuperview];
    [self.view.layer removeAllAnimations];
    self.view.transform = CGAffineTransformIdentity;
    UIView *hostView = self.view.superview;
    CGRect icon = hostView ? [self lc_minimizeTargetRectInHost:hostView] : CGRectNull;
    // The minimize's cross-page landing, asked afresh: brought
    // back while its icon is still on another page (the cards, a
    // search), the window pours back out of that same empty rect
    // a third down, the trip in reverse with the same wider fade
    // now at its start. Tapped on its own page the answer is
    // plainly no, and it comes out of the real icon as always.
    CGRect crossPageRect = hostView ? [self lc_crossPageGenieRectInHost:hostView] : CGRectNull;
    BOOL crossPage = !CGRectIsNull(crossPageRect);
    if (crossPage) icon = crossPageRect;
    BOOL reduceMotion = UIAccessibilityIsReduceMotionEnabled();
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction;
    if (CGRectIsNull(icon) || reduceMotion) {
        // With nowhere showing to come from, or with Reduce Motion on, it
        // fades in where it is.
        self.view.alpha = 0;
        if (!reduceMotion) {
            self.view.transform = CGAffineTransformMakeScale(0.85, 0.85);
        }
        self.view.hidden = NO;
        [UIView animateWithDuration:0.25 delay:0 options:options | UIViewAnimationOptionCurveEaseOut animations:^{
            self.view.alpha = 1;
            self.view.transform = CGAffineTransformIdentity;
        } completion:nil];
        return;
    }
    // The quick bar off, and the picture this window went in as still
    // kept: back out of the icon the same way, the trip in reverse,
    // and the live window shown only where the picture lands
    // — shown under it any earlier, its whole rectangle would stand
    // where the neck has not reached yet. No picture (minimized
    // into the bar before it was turned off, out of picture in
    // picture, a first launch, whose guest has no frame to picture
    // yet) keeps the live window growing out of the icon below,
    // which needs no picture at all.
    if (!self.isMaximized && self.lc_geniePicture
        && ![MultitaskDockManager shared].isQuickBarEnabled) {
        UIView *picture = self.lc_geniePicture;
        [hostView addSubview:picture];
        self.dockFlyer = picture;
        self.lc_genieRestoring = YES;
        __weak typeof(self) weakSelf = self;
        LCNavLogF(@"[LCNav] small genie restore crossPage=%@ snap=%ld source=%.0f,%.0f %.0fx%.0f fade=%.2f uuid=%@",
                  crossPage ? @"yes" : @"no", (long)self.snapSlot,
                  icon.origin.x, icon.origin.y, icon.size.width, icon.size.height,
                  crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare, self.dataUUID);
        [self lc_animateGeniePicture:picture
                          windowRect:self.view.frame
                            iconRect:icon
                             reverse:YES
                           fadeShare:crossPage ? LCGenieCrossPageFadeShare : LCGenieIconFadeShare
                          completion:^{
            // Only the current trip's completion runs (the
            // generation guard in lc_animateGeniePicture:), so a
            // trip that superseded this one is never undone here.
            __strong typeof(weakSelf) strongSelf = weakSelf;
            [picture removeFromSuperview];
            if (!strongSelf) return;
            strongSelf.lc_genieRestoring = NO;
            strongSelf.lc_geniePicture = nil;
            // Gone from the stage meanwhile (the app exited under the
            // animation): nothing to show.
            if (!strongSelf.view.superview) return;
            strongSelf.view.alpha = 1;
            strongSelf.view.hidden = NO;
            // The divider refresh prepareToReturnToStage scheduled
            // ran while the window was still hidden under the picture,
            // and the status bar was read the same way: both again,
            // now that it shows.
            [strongSelf refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
        }];
        return;
    }
    if (crossPage) {
        // No kept picture to pour (minimized into the bar, say):
        // the live window still grows from that same empty rect
        // rather than from a slot on this page that is not its.
        LCNavLogF(@"[LCNav] small restore crossPage=yes no picture, growing from %.0f,%.0f uuid=%@",
                  icon.origin.x, icon.origin.y, self.dataUUID);
    }
    [self lc_growLiveWindowFromRect:icon];
}

/// Out of an icon — the quick bar's, or the Home Screen's with the bar
/// off — the way the window went in: it leaves the icon small and grows
/// as it gets back to where it was. Its size stays as it is, so the app
/// isn't resized on the way; only the transform moves, never bounds, so
/// the guest scene is never re-laid out for an animation.
- (void)lc_growLiveWindowFromRect:(CGRect)icon {
    UIViewAnimationOptions options = UIViewAnimationOptionAllowUserInteraction;
    CGPoint center = self.view.center;
    self.view.center = CGPointMake(CGRectGetMidX(icon), CGRectGetMidY(icon));
    CGFloat scale = [self scaleIntoRect:icon];
    self.view.transform = CGAffineTransformMakeScale(scale, scale);
    self.view.alpha = 0;
    self.view.hidden = NO;
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:options | UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.center = center;
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration delay:0 options:options | UIViewAnimationOptionCurveEaseIn animations:^{
        self.view.transform = CGAffineTransformIdentity;
    } completion:nil];
    [UIView animateWithDuration:LCDockAnimationDuration * LCDockFadeShare delay:0 options:options | UIViewAnimationOptionCurveEaseOut animations:^{
        self.view.alpha = 1;
    } completion:nil];
}

/// This window's icon on the Home Screen, in the host's coordinates, or
/// null when there is none to aim at. The rect is the one last handed
/// over by a tap (launch, or any later icon tap on a small window —
/// MultitaskDockManager notes it afresh), checked whole the way the
/// zoom's is, but with no middle-of-the-screen stand-in: a flyer
/// shrinking into a square in the middle of nowhere reads as a bug,
/// where fading in place reads as a minimize. What it cannot know is
/// a desktop changed since that tap — another page, a moved icon, a
/// rotation the size check below does not catch — so it can aim at
/// where the icon was; a live lookup would have to come from the Home
/// Screen model, which this file cannot see.
- (CGRect)lc_desktopIconRectInHost:(UIView *)hostView {
    UIWindow *window = hostView.window ?: self.view.window;
    if (!hostView || !window) return CGRectNull;
    CGRect bounds = window.bounds;
    CGRect icon = self.zoomIconRect;
    BOOL valid = !CGRectIsNull(icon) && !CGRectIsEmpty(icon)
        && isfinite(icon.origin.x) && isfinite(icon.origin.y)
        && isfinite(icon.size.width) && isfinite(icon.size.height)
        && icon.size.width >= 8 && icon.size.height >= 8
        && icon.size.width <= 200 && icon.size.height <= 200
        && icon.size.width < bounds.size.width * 0.9
        && icon.size.height < bounds.size.height * 0.9
        && icon.size.width / icon.size.height > 0.5
        && icon.size.width / icon.size.height < 2.0
        && CGRectIntersectsRect(icon, bounds);
    if (!valid) return CGRectNull;
    icon.origin.x = MIN(MAX(icon.origin.x, 0), MAX(0, bounds.size.width - icon.size.width));
    icon.origin.y = MIN(MAX(icon.origin.y, 0), MAX(0, bounds.size.height - icon.size.height));
    return [hostView convertRect:icon fromView:window];
}

/// Where this window minimizes to and comes back from: its icon in the
/// quick bar while the bar is on (null while the bar is not showing,
/// exactly as before), its Home Screen icon while the bar is off.
- (CGRect)lc_minimizeTargetRectInHost:(UIView *)hostView {
    if (!hostView) return CGRectNull;
    if ([MultitaskDockManager shared].isQuickBarEnabled) {
        return [MultitaskDockManager.shared iconFrameForAppUUID:self.dataUUID in:hostView];
    }
    return [self lc_desktopIconRectInHost:hostView];
}

/// Where a floating small window's genie lands when its icon
/// plainly stands on another page, in the host's coordinates, or
/// null whenever that is not sworn to. The question is the
/// full-screen close's own, read through LCCrossPageBridge
/// (`HomeCrossPageClose.isCrossPage` over the desktop's layout
/// and page showing): the dock and its recents count as showing,
/// a folder's icon, an id no page holds and Reduce Motion all
/// answer no, so only a plain other page takes the landing away
/// from the remembered icon rect -- which, unasked, was the same
/// coordinates on the page showing, an empty slot or somebody
/// else's icon. The app is named the way the zoom names it, the
/// desktop item id noted at tap time for this window's bundle
/// (`sourceIDForBundleId:`), so a window no tap ever noted (a
/// link, a URL) simply keeps what it had. Floating only, and
/// the quick bar off only: full screen has the system's close
/// and its own cross-page shrink, a split half is not touched
/// here at all, and the bar on keeps its flyer into the bar.
/// The rect itself is iOS's measured landing with the icon
/// nowhere on the glass -- centred, 30 percent of the way down
/// -- 28 points square, since nothing stands there to become.
- (CGRect)lc_crossPageGenieRectInHost:(UIView *)hostView {
    if (!hostView || self.isMaximized || self.snapSlot != 0
        || [MultitaskDockManager shared].isQuickBarEnabled) return CGRectNull;
    UIWindow *window = hostView.window ?: self.view.window;
    if (!window || CGRectIsEmpty(window.bounds)) return CGRectNull;
    NSString *sourceID = [[LCZoomCoverState shared] sourceIDForBundleId:self.appSceneVC.bundleId];
    if (![LCCrossPageBridge isCrossPage:sourceID]) return CGRectNull;
    CGRect bounds = window.bounds;
    CGFloat side = LCGenieCrossPageSide;
    CGRect target = CGRectMake(CGRectGetMinX(bounds) + bounds.size.width * 0.50 - side / 2,
                               CGRectGetMinY(bounds) + bounds.size.height * 0.30 - side / 2,
                               side, side);
    return [hostView convertRect:target fromView:window];
}

/// How much to shrink the window for it to fit in `rect`.
- (CGFloat)scaleIntoRect:(CGRect)rect {
    CGSize size = self.view.bounds.size;
    return MIN(rect.size.width, rect.size.height) / MAX(MAX(size.width, size.height), 1);
}

- (void)minimizeWindowPiP {
    if (self.zoomSnapshotVC) {
        // Picture in picture keeps the guest running in the foreground; the
        // zoom picture, genie picture and drivers do not go with it.
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf minimizeWindowPiP];
        }];
        return;
    }
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    [self promoteSplitPartnerToFullScreenCanReturn:YES];
    [self refreshSplitDivider];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.alpha = 0;
    } completion:^(BOOL finished) {
        self.view.hidden = YES;
        [self setTapOutsideScrimVisible:NO];
    }];
}

- (void)unminimizeWindowPiP {
    self.view.layer.masksToBounds = YES;
    [self prepareToReturnToStage];
    [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
        self.view.hidden = NO;
        self.view.alpha = 1;
    } completion:^(BOOL finished) {
        [self refreshSplitDivider];
        // Back full screen from picture in picture: the edge swipes return
        // with it. A small or split window syncs to nothing.
        [self lc_syncZoomPresentationForFullScreen];
    }];
}

// The green button and the menu's 全屏: full screen from a small
// or split window, and back to exactly that state from full
// screen (a split window returns to its half, a small one to its
// frame). The menu's 小窗 always lands on the small window.
- (void)maximizeWindow {
    // Held in the foreground from before anything moves, either
    // way. This switch used to stand under no hold at all: growing,
    // the first hold opened only in the cover swap after the frame
    // animation had already landed, so whatever the hosting
    // controller answered the resize, the corners and the safe-area
    // change with — a deactivation, a background diff — reached the
    // guest unanswered and a playing video paused, then resumed on
    // the swap's pin. Shrinking with no cover up had no hold from
    // end to end. With a cover up the dismissal and the recursive
    // call below each open a newer generation over this one, which
    // is why the releases name theirs. A hidden window is not
    // woken: whatever is placing it, it is not on stage.
    NSUInteger holdGeneration = self.view.hidden ? 0 : [self lc_beginSceneForegroundHold];
    [self cancelLightsAutoDismiss];
    [self hideSnapPreview];
    [self dismissSplitPicker];
    self.isOpeningIntoSplitSlot = NO;
    [self.view layoutIfNeeded];
    if (self.isMaximized && self.zoomSnapshotVC) {
        // The green dot out of full screen (and a promoted partner put back in
        // its half, which comes through here): presentation down first, app
        // still running, then the frame animation below from a clean stage.
        __weak typeof(self) weakSelf = self;
        [self lc_dismissZoomAnimated:NO goesHome:NO completion:^{
            [weakSelf maximizeWindow];
        }];
        return;
    }
    if (self.isMaximized) {
        // Leaving full screen by hand ends any promotion: the
        // window it was promoted for no longer restores it.
        // (Restoring a promoted partner clears the marker
        // before calling this, so that path is unaffected.)
        self.splitLinkagePartnerUUID = nil;
        self.isMaximized = NO;
        [self setLightsExpanded:NO animated:NO];
        CGRect newFrame;
        if (self.snapSlot != 0) {
            newFrame = [self snapFrameForSlot:self.snapSlot];
        } else {
            newFrame = [self lc_floatingFrameFromOriginalFrame];
        }
        [self updateVerticalConstraints];
        [self refreshSplitDivider];
        __weak typeof(self) weakSelf = self;
        self.isWindowFrameTransitioning = YES;
        // The guest told its new size inside the animation, not 50ms
        // into it. On the hosting-controller path the settings write
        // below only sets the content view to the scene's old frame;
        // the real resize is the layout callback's frame sync, and
        // debounced it landed a twentieth of a second into a 0.3s
        // animation as one unanimated jump of the whole guest —
        // the visible hitch in the middle of every switch. Skipping
        // the debounce once runs that sync from layoutIfNeeded
        // inside the animation block, so the guest's frame animates
        // with the window's.
        self.appSceneVC.shouldSkipDebounceOnce = YES;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.view.frame = newFrame;
            self.view.layer.borderWidth = 1;
            self.view.layer.cornerRadius = LCWindowCornerRadius;
            self.resizeHandle.alpha = self.snapSlot != 0 ? 0 : 1;
            [self updateWindowCornerMask];
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            // Unconditional clear, and the settled frame
            // written back over anything a settings sync
            // tried to place mid-flight.
            self.isWindowFrameTransitioning = NO;
            if (self.isMaximized) {
                CGRect hostBounds = self.view.superview.bounds;
                if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
            } else if (self.snapSlot == 0) {
                self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
                [self updateOriginalFrame];
            }
            [self updateLightsVisibility];
            [self refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
            [self lc_scheduleSceneForegroundHoldReleaseGeneration:holdGeneration after:0.5];
        }];
    } else {
        if (self.isStashed) {
            [self unstashAnimated:NO];
        }
        if (self.snapSlot == 0) {
            // Where 小窗 returns to from full screen.
            self.frameBeforeSnap = self.view.frame;
            [self updateOriginalFrame];
        }
        self.isWindowFrameTransitioning = YES;
        // As shrinking above: the resize sync inside the animation,
        // never a debounced jump 50ms into it.
        self.appSceneVC.shouldSkipDebounceOnce = YES;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            self.isMaximized = YES;
            [self setLightsExpanded:NO animated:NO];
            [self updateVerticalConstraints];
            [self refreshSplitDivider];

            self.view.layer.borderWidth = 0;
            self.view.layer.cornerRadius = 0;
            self.resizeHandle.alpha = 0;
            [self updateWindowCornerMask];

            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];

            [self.view layoutIfNeeded];
            [self layoutTrafficLightsAnimated:NO];
        } completion:^(BOOL finished) {
            // Unconditional clear, and the settled frame
            // written back over anything a settings sync
            // tried to place mid-flight.
            self.isWindowFrameTransitioning = NO;
            if (self.isMaximized) {
                CGRect hostBounds = self.view.superview.bounds;
                if (!CGRectIsEmpty(hostBounds)) self.view.frame = hostBounds;
            } else if (self.snapSlot == 0) {
                self.view.frame = [self lc_clampedFloatingFrame:self.view.frame];
                [self updateOriginalFrame];
            }
            [self updateLightsVisibility];
            [self refreshSplitDivider];
            [[MultitaskDockManager shared] updateStatusBarFix];
            // Full screen however it was reached — green dot, a partner
            // promoted, a split picker cancelled: the presentation and its
            // edge swipes go up under the settled window, unanimated.
            [self lc_syncZoomPresentationForFullScreen];
            // A cover that went up opened its own generation and
            // releases that; this timer then finds nothing of its
            // own. No cover (refused, no icon, Reduce Motion) and
            // this is the release.
            [self lc_scheduleSceneForegroundHoldReleaseGeneration:holdGeneration after:0.5];
        }];
    }
}

#pragma mark - App scene delegate

- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc {
    BOOL skipTerminationScreen = [NSUserDefaults.lcSharedDefaults boolForKey:@"LCSkipTerminatedScreen"];
    BOOL isManual = _isAppTerminationRequested;
    if (self.zoomSnapshotVC) {
        // A crash that shows the terminated screen keeps its window on stage,
        // plain, as it always has; only a window really leaving goes home.
        [self lc_dismissZoomAnimated:NO goesHome:isManual || skipTerminationScreen completion:nil];
    }
    if (isManual || skipTerminationScreen) {
        // The app leaving its half — closed by hand (already
        // promoted in closeWindow, so this finds no partner) or
        // exited on its own — leaves the other half the whole
        // screen.
        [self promoteSplitPartnerToFullScreenCanReturn:NO];
        [self clearSplitLinkageMarkersForPartnerUUID:self.dataUUID];
        MultitaskDockManager *dock = [MultitaskDockManager shared];
        [dock removeRunningApp:self.dataUUID];
        if (self.stashTab) {
            [self.stashTab removeFromSuperview];
            self.stashTab = nil;
        }
        self.isStashed = NO;
        self.dockFlyer = nil;

        [self cancelLightsAutoDismiss];
        [self dismissSplitPicker];
        [self hideSnapPreview];
        self.view.layer.masksToBounds = NO;
        // No exit animation: whether the red dot closed it or the
        // app exited on its own, the window is simply removed.
        self.view.hidden = YES;
        UIView *hostView = self.view.superview;
        [self.view removeFromSuperview];
        if ([hostView isKindOfClass:VirtualWindowsHostView.class]) {
            [(VirtualWindowsHostView *)hostView refreshSplitDivider];
        }

        if (skipTerminationScreen) {
            [MultitaskRelaunchManager scheduleRelaunchIfNeededWithBundleId:self.appSceneVC.bundleId dataUUID:self.dataUUID isManualTermination:isManual];
        }
    } else {
        UILabel *label = [[UILabel alloc] initWithFrame:self.view.bounds];
        label.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.numberOfLines = 0;
        label.text = NSLocalizedString(@"lc.multitaskAppWindow.appTerminated", @"");
        label.textAlignment = NSTextAlignmentCenter;
        [self.view insertSubview:label atIndex:0];
    }
    // Died parked: the scene view is in no window, so no
    // viewDidMoveToWindow:nil will ever clear the strong
    // delegate lc_parkSceneVC restored for exactly this
    // report. The report has landed; the cycle goes with it,
    // or every window killed at home or in the cards would
    // stand in memory for the process's life.
    if (!vc.parentViewController && !vc.view.superview) vc.delegate = nil;
}

- (void)appSceneVC:(AppSceneViewController*)vc didInitializeWithError:(NSError *)error {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (error) {
            [vc appTerminationCleanUp];
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"lc.common.error".loc message:error.localizedDescription preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleCancel handler:nil]];
            [alert addAction:[UIAlertAction actionWithTitle:@"lc.common.copy".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
                UIPasteboard.generalPasteboard.string = error.localizedDescription;
            }]];
            [self presentViewController:alert animated:YES completion:nil];
        } else {
            self.pid = vc.pid;
            [self updateOriginalFrame];
            if (self.pidAvailableHandler) {
                self.pidAvailableHandler(@(self.pid), nil);
            }
        }
    });
}

- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc {
    // Set up initial settings such as frame, safe area, etc
    [self appSceneVC:vc didUpdateFromSettings:vc.presenter.scene.settings.mutableCopy transitionContext:nil lifecycleActionType:0];
}

- (void)appSceneVC:(AppSceneViewController*)vc didUpdateFromSettings:(UIMutableApplicationSceneSettings *)baseSettings transitionContext:(id)newContext lifecycleActionType:(uint32_t)actionType {
    // A background-held guest is not poked at all: this update
    // writes foreground=YES with its frame, and answering a
    // settings diff that arrived while the window is home — the
    // hosting controller's return propagation above all — is one
    // of the doors that set a held app playing again. The hold
    // alone, not mere hiddenness: willActivate and the zoom cover
    // legitimately run this with the live view hidden, and small
    // or split windows carry no background hold, so nothing on
    // stage changes. A reopen clears the hold before it shows the
    // window, and the frame syncs then.
    if (LCSceneIsBackgroundHeld(vc.presenter.scene)) return;
    [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
        settings.userInterfaceStyle = baseSettings.userInterfaceStyle;
        settings.interfaceOrientation = baseSettings.interfaceOrientation;
        settings.deviceOrientation = baseSettings.deviceOrientation;
        settings.foreground = YES;

        if (self.isMaximized) {
            [self updateMaximizedFrameWithSettings:settings];
        } else {
            [self updateWindowedFrameWithSettings:settings];
        }
        CGRect newFrame = CGRectMake(0, 0, self.view.bounds.size.width, self.view.bounds.size.height);

        if (UIInterfaceOrientationIsLandscape(baseSettings.interfaceOrientation)) {
            settings.frame = CGRectMake(0, 0, newFrame.size.height, newFrame.size.width);
        } else {
            settings.frame = CGRectMake(0, 0, newFrame.size.width, newFrame.size.height);
        }
    }];
}

#pragma mark - Tap-outside scrim

- (void)setTapOutsideScrimVisible:(BOOL)visible {
    if (visible) {
        if (self.tapOutsideScrim) return;
        UIView *scrim = [[UIView alloc] initWithFrame:self.view.bounds];
        scrim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        // Fade in with the dock's expansion instead of snapping
        // on: an instant full-screen dim reads as a black flash.
        scrim.alpha = 0;
        // The scrim must carry a slight tint: fully clear views
        // do not claim touches in this window stack. Black 0.20
        // while the dock is expanded, matching the quick
        // switch's dim.
        scrim.backgroundColor = [UIColor colorWithWhite:0 alpha:0.20];
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapOutsideScrimTapped)];
        [scrim addGestureRecognizer:tap];
        // Above the scene view, below the window controls and the
        // resize handle, which must stay interactive.
        NSInteger targetIndex = (NSInteger)self.view.subviews.count;
        for (UIView *above in @[self.lightsView ?: [NSNull null], self.resizeHandle ?: [NSNull null]]) {
            if ([above isKindOfClass:UIView.class]) {
                NSInteger index = [self.view.subviews indexOfObject:above];
                if (index != NSNotFound) {
                    targetIndex = MIN(targetIndex, index);
                }
            }
        }
        [self.view insertSubview:scrim atIndex:targetIndex];
        self.tapOutsideScrim = scrim;
        [UIView animateWithDuration:0.3 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 1;
        } completion:nil];
    } else {
        UIView *scrim = self.tapOutsideScrim;
        if (!scrim) return;
        self.tapOutsideScrim = nil;
        [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseInOut animations:^{
            scrim.alpha = 0;
        } completion:^(BOOL finished) {
            [scrim removeFromSuperview];
        }];
    }
}

- (void)tapOutsideScrimTapped {
    // The tap is consumed by the scrim (the guest app never sees
    // it); all it does is collapse the dock.
    [[MultitaskDockManager shared] toggleDockCollapse];
}

#pragma mark - Tucking away (zc2.0 side pull)

/// The screen's safe area, in the view the windows are in.
- (CGRect)lc_screenSafeArea {
    UIView *hostView = self.view.superview;
    CGRect bounds = hostView ? hostView.bounds : self.view.window.bounds;
    if (CGRectIsEmpty(bounds)) {
        bounds = UIScreen.mainScreen.bounds;
    }
    return UIEdgeInsetsInsetRect(bounds, self.view.window.safeAreaInsets);
}

/// The part of the screen a window tucks against: its safe area.
- (CGRect)stashArea {
    return [self lc_screenSafeArea];
}

/// Which side to tuck the window into as it's let go: the side it's flung
/// toward, or the one it's past half way. -1 for the left, 1 for the right,
/// 0 for neither.
- (NSInteger)stashSideForVelocity:(CGPoint)velocity flung:(BOOL)flung {
    if (flung) {
        return velocity.x < 0 ? -1 : 1;
    }
    CGRect area = [self stashArea];
    CGRect frame = self.view.frame;
    if (frame.size.width <= 0) {
        return 0;
    }
    if ((CGRectGetMinX(area) - CGRectGetMinX(frame)) / frame.size.width >= LCStashOffscreenShare) {
        return -1;
    }
    if ((CGRectGetMaxX(frame) - CGRectGetMaxX(area)) / frame.size.width >= LCStashOffscreenShare) {
        return 1;
    }
    return 0;
}

/// Where a window tucked into a side sits: past it, all but the handle, at
/// the same height.
- (CGRect)stashedFrameIntoLeftSide:(BOOL)left fromFrame:(CGRect)frame {
    CGRect area = [self stashArea];
    frame.origin.x = left ? CGRectGetMinX(area) - frame.size.width + LCStashTabWidth : CGRectGetMaxX(area) - LCStashTabWidth;
    frame.origin.y = MAX(CGRectGetMinY(area), MIN(frame.origin.y, CGRectGetMaxY(area) - frame.size.height));
    return frame;
}

/// Where a window brought back out of a side sits: fully on screen, against
/// that side, at the same height.
- (CGRect)frameOutOfStash:(CGRect)frame {
    CGRect area = [self stashArea];
    if (frame.size.width >= area.size.width - LCStashReturnMargin * 2) {
        frame.origin.x = CGRectGetMinX(area);
    } else {
        frame.origin.x = self.stashesLeft ? CGRectGetMinX(area) + LCStashReturnMargin : CGRectGetMaxX(area) - frame.size.width - LCStashReturnMargin;
    }
    frame.origin.y = MAX(CGRectGetMinY(area), MIN(frame.origin.y, CGRectGetMaxY(area) - frame.size.height));
    return frame;
}

/// Tucks the window into a side, as iPadOS tucks away a Stage Manager window.
- (void)stashIntoLeftSide:(BOOL)left {
    self.isStashed = YES;
    self.stashesLeft = left;
    [self showStashTab];
    CGRect frame = [self stashedFrameIntoLeftSide:left fromFrame:self.view.frame];
    [[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
    [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        self.view.frame = frame;
        self.stashTab.alpha = 1;
        self.resizeHandle.alpha = 0;
        [self updateLightsVisibility];
    } completion:nil];
}

- (void)unstashAnimated:(BOOL)animated {
    if (!self.isStashed) {
        return;
    }
    self.isStashed = NO;
    CGRect frame = [self frameOutOfStash:self.view.frame];
    UIView *tab = self.stashTab;
    void (^changes)(void) = ^{
        self.view.frame = frame;
        tab.alpha = 0;
        self.resizeHandle.alpha = self.isMaximized ? 0 : 1;
        [self updateLightsVisibility];
    };
    void (^completion)(BOOL) = ^(BOOL finished) {
        if (!self.isStashed) {
            [tab removeFromSuperview];
        }
    };
    if (animated) {
        [UIView animateWithDuration:0.45 delay:0 usingSpringWithDamping:0.85 initialSpringVelocity:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:changes completion:completion];
    } else {
        changes();
        completion(YES);
    }
    [self updateOriginalFrame];
    [self layoutTrafficLightsAnimated:NO];
}

/// A drag on the handle pulls the window out wherever the finger takes it.
- (void)leaveStashForDrag {
    self.isStashed = NO;
    UIView *tab = self.stashTab;
    [UIView animateWithDuration:0.2 delay:0 options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction animations:^{
        tab.alpha = 0;
        self.resizeHandle.alpha = 1;
        [self updateLightsVisibility];
    } completion:^(BOOL finished) {
        if (!self.isStashed) {
            [tab removeFromSuperview];
        }
    }];
}

- (void)stashTabTapped {
    [self unstashAnimated:YES];
}

/// The handle over the sliver of a tucked-away window left on screen: glass,
/// with a chevron pointing back onto the screen.
- (void)showStashTab {
    if (!self.stashTab) {
        UIVisualEffectView *tab = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThinMaterialDark]];
        tab.clipsToBounds = YES;
        tab.layer.cornerRadius = LCWindowCornerRadius;
        tab.layer.cornerCurve = kCACornerCurveContinuous;
        tab.alpha = 0;

        UIImageView *chevron = [[UIImageView alloc] init];
        chevron.translatesAutoresizingMaskIntoConstraints = NO;
        chevron.tintColor = [UIColor colorWithWhite:1.0 alpha:0.9];
        chevron.tag = 1;
        [tab.contentView addSubview:chevron];
        [NSLayoutConstraint activateConstraints:@[
            [chevron.centerXAnchor constraintEqualToAnchor:tab.contentView.centerXAnchor],
            [chevron.centerYAnchor constraintEqualToAnchor:tab.contentView.centerYAnchor],
        ]];

        [tab addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(stashTabTapped)]];
        UIPanGestureRecognizer *pull = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(moveWindow:)];
        pull.maximumNumberOfTouches = 1;
        [tab addGestureRecognizer:pull];

        tab.isAccessibilityElement = YES;
        tab.accessibilityTraits = UIAccessibilityTraitButton;
        self.stashTab = tab;
    }
    UIVisualEffectView *tab = self.stashTab;
    BOOL left = self.stashesLeft;
    CGRect bounds = self.view.bounds;
    // Over the part left on screen, rounded on that side as the window is.
    tab.frame = left ? CGRectMake(bounds.size.width - LCStashTabWidth, 0, LCStashTabWidth, bounds.size.height) : CGRectMake(0, 0, LCStashTabWidth, bounds.size.height);
    tab.autoresizingMask = UIViewAutoresizingFlexibleHeight | (left ? UIViewAutoresizingFlexibleLeftMargin : UIViewAutoresizingFlexibleRightMargin);
    tab.layer.maskedCorners = left ? (kCALayerMaxXMinYCorner | kCALayerMaxXMaxYCorner) : (kCALayerMinXMinYCorner | kCALayerMinXMaxYCorner);
    UIImageView *chevron = (UIImageView *)[tab.contentView viewWithTag:1];
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:22 weight:UIImageSymbolWeightSemibold];
    chevron.image = [[UIImage systemImageNamed:left ? @"chevron.compact.right" : @"chevron.compact.left"] imageWithConfiguration:configuration];
    tab.accessibilityLabel = @"Show Window";
    if (tab.superview != self.view) {
        [self.view addSubview:tab];
    }
    [self.view bringSubviewToFront:tab];
}

#pragma mark - Drag and resize

// The window drags by the transparent strip along its top edge
// (topStripView, above the guest scene and below the capsule, so
// capsule taps still reach the buttons and everything below the
// strip is the app's). Dragging to the top or bottom of the
// screen previews the half it would fill; letting go there snaps
// it into that half and offers the apps for the other half.
// Full screen the strip is hidden and there is no drag.
- (void)moveWindow:(UIPanGestureRecognizer*)sender {
    if (_isMaximized) return;
    // A window on its way out — minimizing, or fading into
    // picture in picture (model alpha already 0) — is not
    // grabbed back by its strip: the exit finishes and the
    // drag never starts. An entrance's model alpha is
    // already 1, so a window grabbed while it grows in
    // still drags (below).
    if (self.isMinimizing || self.view.alpha < 0.99) return;

    CGPoint finger = [sender locationInView:self.view.superview];
    if (sender.state == UIGestureRecognizerStateBegan) {
        // The finger takes the window over from whatever
        // transition was running — entrance, snap, restore,
        // settle: finish it now (their completions write
        // the settled frame unconditionally) rather than
        // fighting its animation for the transform the
        // drag is about to drive.
        if (self.view.layer.animationKeys.count) {
            [self.view.layer removeAllAnimations];
        }
        if (self.isStashed) {
            // Pulling a tucked-away window out: it comes fully on screen
            // under the finger, and the handle goes away.
            self.view.frame = [self frameOutOfStash:self.view.frame];
            [self leaveStashForDrag];
        }
        [self dismissLights];
        [self dismissSplitPicker];
        [self raiseWindowForTouch];
        // Built now, inserted only if a snap zone is
        // reached: creating the blur view on the first
        // move into a zone stuttered the drag.
        [self lc_ensureSnapPreviewView];
        self.isDraggingFloatingWindow = YES;
        self.dragOriginSlot = self.snapSlot;
        self.dragLastFingerLocation = finger;
        self.dragTranslation = CGPointZero;
        self.dragBaseTransform = self.view.transform;
        self.dragSnapSlot = -1;
        // The resize arc's luminance sampling watches the
        // guest corner under it, which travels with the
        // window: sampling it again on every move is work
        // for a colour that cannot change by moving.
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:YES];
        if (self.snapSlot == 0) {
            // The floating frame this drag started from, so a
            // snap at the end of it can return here.
            self.frameBeforeSnap = self.view.frame;
        } else {
            // Dragging a snapped window takes it out of its half,
            // back at its small-window size under the finger at
            // the same point along its top strip; letting go at
            // an edge snaps it again (below), so split and small
            // window are both reachable by drag. The other half
            // takes the whole screen behind the drag; letting go
            // at an edge snaps this window back in and restores
            // the pair (or swaps the halves) in snapToSlot:.
            self.isOpeningIntoSplitSlot = NO;
            [self promoteSplitPartnerToFullScreenCanReturn:YES];
            CGRect snapped = self.view.frame;
            CGSize size = CGRectIsEmpty(self.frameBeforeSnap) ? snapped.size : self.frameBeforeSnap.size;
            CGFloat along = snapped.size.width > 0 ? (finger.x - CGRectGetMinX(snapped)) / snapped.size.width : 0.5;
            along = MAX(0, MIN(1, along));
            self.snapSlot = 0;
            self.resizeHandle.alpha = 1;
            [self updateWindowCornerMask];
            self.view.frame = CGRectMake(finger.x - along * size.width,
                                         finger.y - LCWindowTopStripHeight / 2,
                                         size.width, size.height);
            [self refreshSplitDivider];
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf applyWindowedInsetsToSettings:settings];
            }];
        }
        if (self.dragOriginSlot == 0) {
            // The pan only began once the finger had
            // travelled its recognition threshold; that
            // travel is the drag's first step, applied
            // now so the window keeps the grab offset it
            // was touched at, exactly as the old
            // frame-writing drag applied it. A window
            // dragged out of a half was just placed under
            // the finger above, so it starts from zero
            // instead of overshooting by the threshold.
            self.dragTranslation = [sender translationInView:self.view.superview];
            [self lc_applyDragTranslation];
        }
        // The finger may already stand in a snap zone (a
        // snapped window grabbed by its strip at the top
        // edge): preview that half from the first moment,
        // as the old frame-writing drag did.
        [self lc_updateSnapPreviewForFingerLocation:finger];
        return;
    }

    if (!self.isDraggingFloatingWindow) return;

    if (sender.state == UIGestureRecognizerStateChanged) {
        CGPoint delta = CGPointMake(finger.x - self.dragLastFingerLocation.x,
                                    finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        // A move that went nowhere (coalesced touch
        // samples repeat) writes nothing and re-judges
        // nothing: the snap zone cannot have changed
        // under a still finger.
        if (delta.x == 0 && delta.y == 0) return;
        self.dragTranslation = CGPointMake(self.dragTranslation.x + delta.x,
                                           self.dragTranslation.y + delta.y);
        [self lc_applyDragTranslation];
        // The remembered frame updates once, when the drag
        // ends — not on every move.
        [self lc_updateSnapPreviewForFingerLocation:finger];
    } else if (sender.state == UIGestureRecognizerStateEnded) {
        // The finger's last step, between the final move
        // and lifting, is travel too.
        self.dragTranslation = CGPointMake(self.dragTranslation.x + finger.x - self.dragLastFingerLocation.x,
                                           self.dragTranslation.y + finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        // Judged while the preview is still up, so the
        // exit hysteresis applies to letting go too.
        CGPoint velocity = [sender velocityInView:self.view.superview];
        NSInteger slot = [self snapSlotForFingerLocation:finger];
        BOOL isFlungSideways = fabs(velocity.x) > LCStashFlingVelocity && fabs(velocity.x) > fabs(velocity.y) * 1.5;
        [self hideSnapPreview];
        self.isDraggingFloatingWindow = NO;
        [self lc_bakeDragTranslation];
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:NO];
        if (slot != 0 && !isFlungSideways) {
            // frameBeforeSnap must stay the floating frame from
            // before this drag reached the edge.
            CGRect floatingFrame = self.frameBeforeSnap;
            if (self.dragOriginSlot == 3 - slot && [self windowInSnapSlot:slot]) {
                // Dragged from one half onto the other: the two
                // windows swap halves instead of one floating.
                self.snapSlot = self.dragOriginSlot;
            }
            [self snapToSlot:slot showPicker:YES];
            if (!CGRectIsEmpty(floatingFrame)) {
                self.frameBeforeSnap = floatingFrame;
            }
        } else {
            // Flung to a side, or mostly past it: tuck into the edge like
            // zc2.0. Otherwise it settles wholly back on screen.
            NSInteger side = [self stashSideForVelocity:velocity flung:isFlungSideways];
            if (side != 0) {
                [self stashIntoLeftSide:side < 0];
            } else {
                [self lc_settleFloatingWindowAfterDrag];
            }
        }
        self.dragOriginSlot = 0;
        self.dragSnapSlot = -1;
    } else if (sender.state == UIGestureRecognizerStateCancelled || sender.state == UIGestureRecognizerStateFailed) {
        self.dragTranslation = CGPointMake(self.dragTranslation.x + finger.x - self.dragLastFingerLocation.x,
                                           self.dragTranslation.y + finger.y - self.dragLastFingerLocation.y);
        self.dragLastFingerLocation = finger;
        [self hideSnapPreview];
        self.isDraggingFloatingWindow = NO;
        [self lc_bakeDragTranslation];
        [(ResizeHandleView *)self.resizeHandle setLuminanceSamplingSuspended:NO];
        [self lc_settleFloatingWindowAfterDrag];
        self.dragOriginSlot = 0;
        self.dragSnapSlot = -1;
    }
}

/// Puts the drag's travel on the view's transform. The
/// travel rides there, not on the frame: writing the
/// centre every move made UIKit recompute the window's
/// safe area as it crossed the screen's edges — a layout
/// pass through the whole window, the guest's layout
/// callback and its debounced scene sync behind it —
/// exactly where the snap zones are. A transform is the
/// compositor's alone: no layout, no safe area, no scene
/// geometry until the drop bakes it into the frame once.
/// Rounded to the pixel grid, so the guest's layer is
/// never resampled at a fractional offset while it
/// travels.
- (void)lc_applyDragTranslation {
    static CGFloat screenScale;
    static dispatch_once_t scaleOnce;
    dispatch_once(&scaleOnce, ^{
        screenScale = UIScreen.mainScreen.scale;
    });
    CGPoint applied = CGPointMake(round(self.dragTranslation.x * screenScale) / screenScale,
                                  round(self.dragTranslation.y * screenScale) / screenScale);
    self.view.transform = CGAffineTransformConcat(self.dragBaseTransform,
                                                  CGAffineTransformMakeTranslation(applied.x, applied.y));
}

/// Shows or hides the snap preview for where the finger
/// stands, only when the half it stands in has changed
/// since the last move: inside one zone every move used
/// to re-ask, and each ask walked the host's subviews to
/// confirm the preview was already where it belonged.
- (void)lc_updateSnapPreviewForFingerLocation:(CGPoint)finger {
    NSInteger slot = [self snapSlotForFingerLocation:finger];
    if (slot == self.dragSnapSlot) return;
    self.dragSnapSlot = slot;
    if (slot != 0) {
        [self showSnapPreviewForSlot:slot];
    } else {
        [self hideSnapPreview];
    }
}

/// Lands the drag's travel in the frame, once, where the
/// finger let go: the transform goes back to what it was
/// when the drag began and the centre takes the travel,
/// pixel-rounded as it was applied, so the window does
/// not jump by the rounding at the drop. Everything
/// after the drag — snap, settle, the remembered frame,
/// the guest's safe area — reads the frame as it always
/// did.
- (void)lc_bakeDragTranslation {
    CGPoint translation = self.dragTranslation;
    self.dragTranslation = CGPointZero;
    self.view.transform = self.dragBaseTransform;
    if (translation.x == 0 && translation.y == 0) return;
    CGFloat screenScale = UIScreen.mainScreen.scale;
    CGPoint applied = CGPointMake(round(translation.x * screenScale) / screenScale,
                                  round(translation.y * screenScale) / screenScale);
    self.view.center = CGPointMake(self.view.center.x + applied.x,
                                   self.view.center.y + applied.y);
}

/// A floating drag ended without snapping: the window may
/// have been pulled partly off screen, so it settles
/// wholly back inside over 0.25s, and only then is its
/// remembered frame updated and the capsule re-placed
/// (layout skipped both while the drag ran).
- (void)lc_settleFloatingWindowAfterDrag {
    CGRect settled = [self lc_clampedFloatingFrame:self.view.frame];
    if (CGRectEqualToRect(settled, self.view.frame)) {
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
        return;
    }
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState animations:^{
        self.view.frame = settled;
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:settled];
        [self updateOriginalFrame];
        [self layoutTrafficLightsAnimated:NO];
    }];
}

- (void)resizeWindow:(UILongPressGestureRecognizer*)sender {
    if (_isMaximized || self.snapSlot != 0) return;
    // The finger in the host's coordinates: the window's
    // top-left stays put while it resizes, so the finger's
    // delta is the size's delta, with no rounding and no
    // threshold to travel first.
    CGPoint location = [sender locationInView:self.view.superview];
    if (sender.state == UIGestureRecognizerStateBegan) {
        self.lastResizeLocation = location;
        [self dismissLights];
        [self hideSnapPreview];
        [self raiseWindowForTouch];
        return;
    }
    if (sender.state == UIGestureRecognizerStateEnded
        || sender.state == UIGestureRecognizerStateCancelled
        || sender.state == UIGestureRecognizerStateFailed) {
        [self updateOriginalFrame];
        return;
    }
    if (sender.state != UIGestureRecognizerStateChanged) return;

    CGPoint delta = CGPointMake(location.x - self.lastResizeLocation.x,
                                location.y - self.lastResizeLocation.y);
    self.lastResizeLocation = location;

    CGRect frame = self.view.frame;
    // At least 50, and never past the host's right or
    // bottom edge: the corner the finger holds stays on
    // screen, so the window cannot grow off it.
    CGRect host = self.view.superview ? self.view.superview.bounds : CGRectZero;
    CGFloat maxWidth = CGRectIsEmpty(host) ? CGFLOAT_MAX : MAX(50, CGRectGetMaxX(host) - frame.origin.x);
    CGFloat maxHeight = CGRectIsEmpty(host) ? CGFLOAT_MAX : MAX(50, CGRectGetMaxY(host) - frame.origin.y);
    frame.size.width = MIN(maxWidth, MAX(50, frame.size.width + delta.x));
    frame.size.height = MIN(maxHeight, MAX(50, frame.size.height + delta.y));
    self.view.frame = frame;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    [super touchesBegan:touches withEvent:event];
    // A touch on the window but not its controls — the drag strip
    // included — closes them, as a touch on the app does. The
    // host's touch observer runs for the same touch too, so a
    // transition it just made is not undone here.
    if (NSDate.timeIntervalSinceReferenceDate - self.lastLightsTransitionTime < 0.35) {
        [self raiseWindowForTouch];
        return;
    }
    for (UITouch *touch in touches) {
        CGPoint location = [touch locationInView:self.view];
        CGRect capsuleGround = CGRectMake(CGRectGetMinX(self.lightsView.frame) - LCLightsExpandedSlopX,
                                          CGRectGetMinY(self.lightsView.frame) - LCLightsExpandedSlopY,
                                          CGRectGetWidth(self.lightsView.frame) + LCLightsExpandedSlopX + LCLightsExpandedSlopRight,
                                          CGRectGetHeight(self.lightsView.frame) + LCLightsExpandedSlopY + LCLightsExpandedSlopBottom);
        if (!self.lightsView || self.lightsView.hidden
            || !CGRectContainsPoint(capsuleGround, location)) {
            [self dismissLights];
            break;
        }
    }
    [self raiseWindowForTouch];
}

#pragma mark - Layout and scene settings

- (void)updateVerticalConstraints {
    [self updateVerticalConstraintsAnimated:YES];
}

// The content is full-bleed in every state — small, split and
// full screen alike — with the capsule floating over it. This
// only re-pins the scene view to the window and refreshes the
// controls' visibility; the name is the one callers already use.
- (void)updateVerticalConstraintsAnimated:(BOOL)animated {
    // Parked (lc_parkSceneVC) there is no scene view in this
    // window to pin: activating constraints between views
    // with no common ancestor throws, and a hidden window at
    // home has no layout to refresh either. The reopen builds
    // the pins as it puts the scene back.
    if (self.appSceneVC && self.appSceneVC.parentViewController != self) return;
    [self.view layoutIfNeeded];
    void (^changes)(void) = ^{
        if (self.isMaximized) {
            self.appSceneVC.shouldSkipDebounceOnce = YES;
            __weak typeof(self) weakSelf = self;
            [self.appSceneVC updateSettingsWithBlock:^(UIMutableApplicationSceneSettings *settings) {
                [weakSelf updateMaximizedFrameWithSettings:settings];
            }];
        }

        // The scene view is pinned to the window's top and
        // bottom in every state, so the pair is built once
        // and left active: tearing it down and rebuilding
        // the same two constraints on every state change
        // only invalidated the layout it then forced.
        if (!self.activatedVerticalConstraints) {
            self.activatedVerticalConstraints = @[
                [self.appSceneVC.view.topAnchor constraintEqualToAnchor:self.view.topAnchor],
                [self.appSceneVC.view.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor]
            ];
            [NSLayoutConstraint activateConstraints:self.activatedVerticalConstraints];
        }

        [self.view layoutIfNeeded];
    };
    if (animated) {
        [UIView animateWithDuration:0.3 animations:changes];
    } else {
        // Initial layout is not animated: a maximized window
        // would otherwise slide in from the top of the screen.
        [UIView performWithoutAnimation:^{
            changes();
            [self.view layoutIfNeeded];
        }];
    }
    [self updateLightsVisibility];
}

// Full screen the guest gets the screen's safe area as its
// periphery insets and the window fills the screen edge to edge.
- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings {
    UIEdgeInsets safeAreaInsets = self.view.window.safeAreaInsets;
    settings.peripheryInsets = safeAreaInsets;

    // scale peripheryInsets to match the scale ratio
    settings.peripheryInsets = UIEdgeInsetsMake(settings.peripheryInsets.top/_scaleRatio, settings.peripheryInsets.left/_scaleRatio, settings.peripheryInsets.bottom/_scaleRatio, settings.peripheryInsets.right/_scaleRatio);
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        UIInterfaceOrientation currentOrientation = UIApp.statusBarOrientation;
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(settings.peripheryInsets, currentOrientation);
    } else {
        settings.safeAreaInsetsPortrait = UIEdgeInsetsMake(settings.peripheryInsets.top, settings.peripheryInsets.left, settings.peripheryInsets.bottom, settings.peripheryInsets.right);
    }

    return UIEdgeInsetsZero;
}

- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    // The host's bounds, not the window's frame: the host
    // is the area windows actually live in, and the two
    // disagreeing (rotation, a host not yet full size) put
    // the maximized window off its own stage. The safe
    // area still goes to the guest as periphery insets.
    [self updateMaximizedSafeAreaWithSettings:settings];
    CGRect hostBounds = self.view.superview ? self.view.superview.bounds : CGRectZero;
    self.view.frame = CGRectIsEmpty(hostBounds) ? self.view.window.frame : hostBounds;
}

/// What a windowed guest is told about the screen around it: a
/// floating window's drag strip along its top, which its layout
/// keeps clear so the capsule floats over empty space and the
/// strip never covers its top UI; or, in a half of a split
/// screen, only the status bar or home indicator that half
/// covers — no strip on top of it, so the top half's content
/// starts just below the clock with the capsule floating over
/// that clear space, as zContainer's phone split has it. The
/// halves themselves still fill the screen edge to edge,
/// Dynamic Island area included — only the guest's own layout
/// keeps clear.
- (void)applyWindowedInsetsToSettings:(UIMutableApplicationSceneSettings *)settings {
    UIEdgeInsets insets = UIEdgeInsetsZero;
    if (self.snapSlot != 0 && !self.isMaximized) {
        insets = self.view.safeAreaInsets;
    } else if (!self.isMaximized) {
        insets.top = LCWindowTopStripHeight;
    }
    insets = UIEdgeInsetsMake(insets.top/_scaleRatio, insets.left/_scaleRatio, insets.bottom/_scaleRatio, insets.right/_scaleRatio);
    settings.peripheryInsets = insets;
    if (UIDevice.currentDevice.userInterfaceIdiom != UIUserInterfaceIdiomPad) {
        settings.safeAreaInsetsPortrait = LCUIEdgeInsetsRotateToOrientation(insets, UIApp.statusBarOrientation);
    } else {
        settings.safeAreaInsetsPortrait = insets;
    }
}

- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings {
    if (self.isWindowFrameTransitioning || self.isDraggingFloatingWindow) {
        // A restore / maximize / settle animation owns the
        // frame right now — or the finger does, through
        // the drag's transform, with the frame still
        // standing where the drag began. A settings sync
        // arriving mid-flight applies its insets and
        // leaves the frame to the animation's completion,
        // or to the drop that bakes the travel into it;
        // animating the frame to the remembered place
        // under the finger would fight the drag.
        [self applyWindowedInsetsToSettings:settings];
        return;
    }
    if (self.snapSlot != 0 && !self.isMaximized) {
        // A snapped window keeps to its half, as when the screen
        // rotates; the picker in the other half follows.
        self.view.frame = [self snapFrameForSlot:self.snapSlot];
        [self updateWindowCornerMask];
        if (self.splitPickerVC) {
            self.splitPickerVC.view.frame = [self snapFrameForSlot:self.splitPickerSlot];
        }
        [self.view layoutIfNeeded];
        [self applyWindowedInsetsToSettings:settings];
        [self layoutTrafficLightsAnimated:NO];
        return;
    }
    [self applyWindowedInsetsToSettings:settings];
    if (self.isStashed) {
        // A tucked-away window stays tucked into its side through rotation
        // and settings syncs.
        CGRect stashed = [self stashedFrameIntoLeftSide:self.stashesLeft fromFrame:self.view.frame];
        [UIView animateWithDuration:0.3 animations:^{
            self.view.frame = stashed;
        }];
        return;
    }
    // Back where it floated, by travel ratio, wholly on
    // screen — no out-of-bounds allowance: a window the
    // settings sync places is never parked off the edge.
    CGRect frame = [self lc_floatingFrameFromOriginalFrame];
    self.isWindowFrameTransitioning = YES;
    [UIView animateWithDuration:0.3 animations:^{
        self.view.frame = frame;
    } completion:^(BOOL finished) {
        self.isWindowFrameTransitioning = NO;
        self.view.frame = [self lc_clampedFloatingFrame:frame];
    }];
}

- (void)updateOriginalFrame {
    // A maximized or snapped window keeps where it last floated.
    if (_isMaximized || self.snapSlot != 0 || self.isStashed) return;
    if (!self.view.superview || CGRectIsEmpty(self.view.superview.bounds)) return;
    // Clamped first, then stored as travel ratios, so the
    // remembered frame is always one that fits on screen.
    self.originalFrame = [self lc_originalFrameForFloatingFrame:self.view.frame];
}

@end
