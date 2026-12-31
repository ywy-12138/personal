#import "DecoratedAppSceneViewController.h"
#import "ResizeHandleView.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "AppSceneViewController.h"
#import "UIKitPrivate+MultitaskSupport.h"
#import "PiPManager.h"
#import "VirtualWindowsHostView.h"
#import "../LiveContainer/Localization.h"
#import "utils.h"
#import "../LiveContainerSwiftUI/Utilities/LCUtils.h"
#import "LCSharedUtils.h"

#pragma once

#include <notify.h>

// The claim tints, defined once: the remote scene's
// compositor/hit path hands no touch to a fully clear host
// view over the guest scene (it goes to the guest process
// past the window), so every strip, capsule, button and
// handle there carries a non-clear tint. Two device-verified
// values, neither lowered nor unified: edge sensors mid
// grey 0.004 (LCEdgeSensorView.tint mirrors it in Swift,
// which cannot see this header), window chrome white 0.01.
static inline UIColor *LCEdgeClaimColor(void) {
    return [UIColor colorWithWhite:0.5 alpha:0.004];
}
static inline UIColor *LCChromeClaimColor(void) {
    return [UIColor colorWithWhite:1 alpha:0.01];
}

// The strip along the top of a window that drags it, as in
// Ncontainer: a transparent view over the content's top edge — the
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
// The capsule menu's lift, ours because a control menu has no
// platter to lift with (see LCLightsMenuButton), and the same in
// every window state -- full screen, either split half, a small
// window wherever it stands: the real capsule grows about its
// own centre by about what a plain interaction grew its copy --
// a touch more closed, where 41x22 at the expanded scale barely
// reads -- and the menu's clear anchor is a thin strip standing
// this far clear of the GROWN capsule, under it or over it by
// where the menu fits, so a menu morphing out of the strip
// toward the room it was given cannot reach back over the
// buttons.
static const CGFloat LCLightsMenuLiftScaleExpanded = 1.12;
static const CGFloat LCLightsMenuLiftScaleClosed = 1.18;
// And how far past that resting grown size the capsule first
// swells before shrinking back onto it, the glass rebound the
// plain interaction's lifted copy had. A spring
// aimed straight at the grown size cannot show it here: the whole
// travel is 0.12 (0.18 closed), so a damping that settles in one
// breath overshoots by about two percent of that -- a tenth of a
// point, growth only, as it read on device -- and a damping loose
// enough to overshoot visibly would wobble through several
// crossings. So the peak is named outright, two thirds of the
// travel again past the target in both states: expanded 80x32
// peaks at 96x38.4 and rebounds 6.4 points of width onto 89.6,
// closed 41x22 peaks at 53.3x28.6 and rebounds 4.9 onto 48.4.
// The peak's underside stands only some 1.3 points under the
// grown capsule's in either state, so of the anchor's 12-point
// gap below it some 10.7 remain at the fattest frame -- the menu
// hangs off that strip and the rebound never reaches it, which is
// why the anchor is still sorted from the resting grown size and
// not moved for the peak. Sideways and up the peak takes at most
// 8 and 3.3 points more than rest, inside every window the
// capsule stands in. The swell lands 0.19 seconds in and the
// shrink back takes the remaining 0.29 -- long enough that the
// rebound is still travelling as the finger that pressed lifts
// off a capsule it half covers, about a plain interaction's
// own lift; one keyframe animation on the scale
// and one on the shadow, nothing per frame.
static const CGFloat LCLightsMenuLiftPeakScaleExpanded = 1.20;
static const CGFloat LCLightsMenuLiftPeakScaleClosed = 1.30;
static const NSTimeInterval LCLightsMenuLiftDuration = 0.48;
static const CGFloat LCLightsMenuLiftPeakShare = 0.40;
static const CGFloat LCLightsMenuAnchorGap = 12;
static const CGFloat LCLightsMenuAnchorHeight = 4;
static const CGFloat LCWindowCornerRadius = 28;
// Small window <-> full screen (and into/out of a half): one
// clock for the frame and the corners. 0.30s ease-in-out read
// slow on device not for its length alone -- ease-in-out spends
// its first third barely moving, so the window answered the tap
// late and then hurried. Ease-out at 0.24 starts at once and
// settles into the landing: about 90% of the travel is done by
// ~0.13s (against ~0.22s for the old curve), while the tail
// still lands gently and nothing overshoots the screen edge or
// the small frame. The guest resize sync and the cover swap
// around it are untouched -- none of that was the wait the
// hand felt.
static const NSTimeInterval LCWindowTransitionDuration = 0.24;

/// This screen's own corner radius, as iOS gives it (the same key the
/// Home Screen's dock reads, HomeMetrics.systemDisplayCornerRadius),
/// 0 where it does not. A full-screen window's picture shrinks with
/// these corners; the window itself stands square behind the glass.
static inline CGFloat LCDisplayCornerRadius(void) {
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
/// The flight's full-screen corner endpoint: the display's
/// own radius, as a full-screen app's scene is given by iOS.
/// At rest a full-screen window stands square (0) behind the
/// glass, which rounds it itself -- that square form is the
/// landed shape, never a flight endpoint. Square as an
/// endpoint was the sharp-cornered switch on device: growing,
/// the radius interpolated 28 -> 0 against a frame still short
/// of the glass, so four points stood out against the desktop
/// the whole way; shrinking, it started square at full size
/// and rounded only as the frame left the glass. With the
/// display radius as the endpoint both ways the corners round
/// further as the window fills the glass and come back to the
/// small window's 28 as it leaves, one interpolation with the
/// frame; the snap between this radius and square happens
/// only at the full glass, where it cannot show. A display
/// that reports no radius keeps the window's 28 -- still
/// never square mid-flight.
static inline CGFloat LCMaximizedCornerRadius(void) {
    CGFloat display = LCDisplayCornerRadius();
    return display > 0 ? display : LCWindowCornerRadius;
}
// Tucking a floating window into the screen edge: past half the
// window out of the safe area, or flung sideways, it tucks away.
// The standing mode leaves a sliver covered by a full-height glass
// label; iPad Slide Over mode takes the window wholly offscreen
// and leaves only a small glass arrow on the host. The mode is
// captured at each tuck, so changing Settings never moves a
// window already tucked away.
static const CGFloat LCStashTabWidth = 30.0;
static const CGFloat LCStashArrowWidth = 30.0;
static const CGFloat LCStashArrowHeight = 72.0;
static const CGFloat LCStashArrowHitWidth = 44.0;
static const CGFloat LCStashPullDistance = 56.0;
static const CGFloat LCStashPullFlickDistance = 12.0;
static const CGFloat LCStashPullFlickVelocity = 600.0;
static const CGFloat LCStashFlingVelocity = 1100.0;
static const CGFloat LCStashOffscreenShare = 0.5;
static const CGFloat LCStashReturnMargin = 6.0;
// A finger's release velocity as a spring's
// initialSpringVelocity, in UIKit's own units: the whole
// animation distance travelled per second, so the throw's
// points-per-second projected on the displacement still to
// travel, over that displacement's length -- in one axis
// simply velocity over signed distance. A throw headed away
// from the target reads negative and is fed as zero: the
// spring starts from rest rather than first running the
// wrong way. A hard flick over a short remainder is clamped
// at twice the distance per second, past which the spring
// only overshoots further instead of leaving any faster.
// Under a point of travel there is nothing to carry the
// velocity into.
static inline CGFloat LCSpringVelocityForThrow(CGPoint velocity, CGPoint displacement) {
    CGFloat lengthSquared = displacement.x * displacement.x
        + displacement.y * displacement.y;
    if (lengthSquared < 1) return 0;
    CGFloat ratio = (velocity.x * displacement.x
        + velocity.y * displacement.y) / lengthSquared;
    return MAX(0, MIN(2, ratio));
}
// Going into / coming out of the multitask dock: the window's picture
// travels to/from its icon in the dock (nc's flyer animation).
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
// So the shape is carried by a single quad instead: a copy
// of the standing picture, its leading edge setting off first, stretching
// to the icon and standing there icon-narrow as the neck while the
// far edge still stands wide, then the far edge accelerating in --
// a trapezoid with the genie's stretch, neck and suck, if not its
// curved funnel. One layer tree, three keyframe animations, a few
// dozen values, and no capture at all: smooth first,
// Mac-like as far as one quad goes.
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
static inline CGFloat LCGenieSmooth(CGFloat u) {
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
// to snap there, as Ncontainer's snap manager has it. The bottom's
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
// The resize handle draws itself in the Home indicator's
// luma-dodging material (ResizeHandleView, as Ncontainer):
// black over a light guest, white over a dark one, gray
// while it cannot tell. No snapshot sampling here.
// A touch inside the guest app goes straight to it, past this
// window, so the guest says so with a Darwin notification named
// for its container, as Ncontainer's guest hook does
// (UIApplication sendEvent: posting
// "com.kdt.ncontainer.windowTouched.<dataUUID>"), and the
// controls collapse for it without the touch being touched.
static const char *LCWindowTouchedNotificationPrefix = LC_WINDOW_TOUCHED_NOTIFICATION_PREFIX;
// How far in from each screen edge a full-screen window's sensor strip
// reaches: enough for a finger starting at the edge, narrow enough that the
// guest keeps its own edge controls. The left strip only claims a touch when
// the guest is not confirmed able to go back; the right always goes home.
// It was 24, and at 24 the strip stood over the guest's own edge
// controls whole -- a video player's fullscreen button at the
// bottom corner, the ends of its progress bar -- so taps meant
// for them landed on the strip, which claimed the touch at
// touch-down and could not hand it on to the guest process
// afterwards: the button simply never answered, and in
// landscape a tap to raise the progress bar did nothing
// whenever it landed in the rim. 16 keeps a finger starting
// at the very edge (its contact centre lands inside that)
// while giving the guest back the outer half of its edge
// controls' targets. What still lands inside 16 is the
// strip's by construction -- a host view claiming the touch
// is the only door an edge swipe has over a remote scene --
// but a tap there no longer swaps the picture or pauses the
// guest either (see LCZoomSnapshotViewController: the swap
// arms on inboard travel, not on touch-down).
static const CGFloat LCZoomEdgeStripWidth = 16;
// How far up from the bottom rim the experimental bottom
// swipe's sensor reaches, where its switch is on (see
// LCBottomSwipeHome in Swift): the home-indicator rim
// itself, under where a tab bar's buttons sit, so a tap on
// the bar never lands on it and only a finger starting in
// the rim is claimed. Taller would stand over the bar's
// own targets whole, as the edge strips at 24 once stood
// over the guest's edge controls; shorter would miss a
// thumb starting on the indicator, whose contact centre
// lands a little above the glass's edge.
static const CGFloat LCZoomBottomStripHeight = 24;
// The first half's share of the screen along the split, shared by
// the two snapped windows and the divider between them. A new pair
// starts even; the divider moves it; swapping flips it.

extern CGFloat LCSplitRatio;

// The green dot's glyph image, drawn in the main file and used by the
// traffic-lights file as well (see its definition for the drawing).
UIImage *LCTrafficGreenGlyph(BOOL inward);

// The one window whose zoom presentation is up, set by the zoom file and
// read wherever windows are gathered. Weak: a closed window drops out.
extern __weak DecoratedAppSceneViewController *LCZoomPresentedWindow;

@interface LCWindowView : UIStackView
@property(nonatomic, weak) UIView *resizeHandle;
/// The drag strip and the capsule, the window's chrome.
/// Weak: the controller owns both, as it owns the handle.
@property(nonatomic, weak) UIView *topStripView;
@property(nonatomic, weak) UIView *lightsView;
/// The dock's tap-outside scrim while it stands: in the
/// hierarchy it sits over the strip and under the capsule,
/// and the routing below keeps exactly that order.
@property(nonatomic, weak) UIView *tapOutsideScrim;
/// The two edge sensor strips inside this window, above the
/// guest scene and under the chrome, while a zoom
/// presentation lives. Weak: the controller's zoomEdgeStrips
/// owns both. Hit-testing below hands each strip its own
/// ground -- the left strip's pointInside asks its gate, so
/// a guest confirmed able to go back keeps its left edge.
@property(nonatomic, weak) UIView *leftStrip;
@property(nonatomic, weak) UIView *rightStrip;
/// The experimental bottom sensor, beside the pair and
/// never counted among them; nil where its switch is off,
/// which is the standing shape whole.
@property(nonatomic, weak) UIView *bottomStrip;
@end

@interface LCTrafficLightButton : UIButton
/// How far past this button's right edge a touch still
/// counts as inside it. The green button carries the
/// capsule's wider right slop (22); the others keep 16.
@property(nonatomic) CGFloat rightSlop;
@end

@interface LCTrafficLightsView : UIView
@property(nonatomic) NSArray<UIButton *> *buttons;
@property(nonatomic) BOOL expanded;
@end

@interface LCLightsMenuButton : UIButton
@property(nonatomic, copy) void (^menuWillDisplay)(void);
@property(nonatomic, copy) void (^menuWillEnd)(id<UIContextMenuInteractionAnimating> animator);
@end

@interface DecoratedAppSceneViewController() <UIGestureRecognizerDelegate> {
    // Ivars the category files write directly (custom setters in
    // Split/Zoom, reads in DragResize/Genie): a category cannot see
    // autosynthesized ivars, so they are declared here, where every
    // category file imports them.
    AppSceneViewController *_appSceneVC;
    BOOL _isMaximized;
    CGFloat _scaleRatio;
    CGRect _zoomIconRect;
    NSInteger _snapSlot;
    bool _isAppTerminationRequested;
}
@property(nonatomic) NSArray* activatedVerticalConstraints;
@property(nonatomic, readwrite) NSString* dataUUID;
@property(nonatomic) int pid;
@property(nonatomic) CGRect originalFrame;

// Ncontainer-style window controls: the red/yellow/green dots live
// in a Liquid Glass capsule floating over the window's top-left
// corner (closed, a small 41x22 capsule with three muted dots;
// tapped, 80x32 with three bright buttons). It is an overlay only
// and never takes layout space from the app. A long press on it
// shows the window menu (full screen / halves / small window, PID,
// picture in picture, scale), as in Ncontainer.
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
/// Expanded controls or the small dots: expanded at every
/// opening and on growing to full screen, shrunk to the dots
/// by a touch elsewhere, expanded again by tapping them.
/// No timer and no orientation stands over this state.
@property(nonatomic) BOOL lightsExpanded;
/// When the controls last expanded or shrank, so the several
/// paths a single touch can take do not undo the transition it
/// just caused.
@property(nonatomic) NSTimeInterval lastLightsTransitionTime;
/// Restored declarations the fixed14 merge dropped (the #246
/// errors were the first three the compiler reached): every
/// property below is written by a category file and synthesized
/// in the main implementation, as before the merge.
@property(nonatomic) BOOL zoomInteractionInFlight;
@property(nonatomic) NSArray<UIView *> *zoomHiddenSiblings;
@property(nonatomic, weak) UIViewController *zoomStageParent;
@property(nonatomic) BOOL zoomFinishPending;
@property(nonatomic) UIGestureRecognizer *topStripGesture;
@property(nonatomic) NSInteger dragOriginSlot;
@property(nonatomic) BOOL lightsMenuUp;
@property(nonatomic) UILongPressGestureRecognizer *lightsMenuLongPress;
@property(nonatomic) LCLightsMenuButton *lightsMenuButton;
@property(nonatomic) BOOL lightsMenuLifted;
@property(nonatomic, copy) NSString *splitLinkagePartnerUUID;
@property(nonatomic) BOOL suppressSplitLinkage;
@property(nonatomic) BOOL isOpeningIntoSplitSlot;
@property(nonatomic) BOOL isDraggingFloatingWindow;
@property(nonatomic) CGPoint dragLastFingerLocation;
@property(nonatomic) CGPoint dragTranslation;
@property(nonatomic) NSTimeInterval dragLastMoveTime;
@property(nonatomic) CGPoint dragVelocity;
@property(nonatomic) CGAffineTransform dragBaseTransform;
@property(nonatomic) NSInteger dragSnapSlot;
@property(nonatomic) BOOL lastLightsLayoutExpanded;
@property(nonatomic) BOOL hasLaidOutLights;
@property(nonatomic) BOOL isWindowFrameTransitioning;
/// Which maximize/small-window transition stands, so the
/// completion of one reversed mid-flight cannot clear
/// the flag, collapse the capsule or sync the cover
/// under its successor -- the successor's landing does
/// all three, once.
@property(nonatomic) NSUInteger lc_windowFrameTransitionGeneration;
/// Which rotation transition stands, so the completion
/// of a turn superseded by a second turn cannot clear
/// the flag (appSceneVC.lcRotationTransitionInFlight,
/// the single storage -- this window writes it, the
/// scene sync reads it) and resume the instant frame
/// writers while its successor is still flying.
@property(nonatomic) NSUInteger lcRotationTransitionGeneration;
/// A windowed (floating, stashed or split) rotation stands:
/// the coordinator's alongside block owns the frame, the
/// picker, the divider and the capsule until its completion
/// settles them, so layout, trait and settings-diff writers
/// stand down instead of writing the turned values instantly
/// or on a clock of their own. Separate from the maximized
/// flag on appSceneVC, whose guest-sync gates are that
/// window state's own.
@property(nonatomic) BOOL lcWindowedRotationInFlight;
@property(nonatomic) NSUInteger lcWindowedRotationGeneration;
@property(nonatomic) CGPoint lastResizeLocation;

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
/// The close's terminal half (promote, terminate) has run.
/// Separate from isAppTerminationRequested, which is set when
/// the close is decided -- before the live window's fade --
/// so a second close, a dock tap or the guest dying on its
/// own mid-fade cannot run the terminal half twice.
@property(nonatomic) BOOL lc_closeFinished;
@property(nonatomic) BOOL isMinimizing;
/// Tucked into the left or right screen edge; a tap or pull on
/// its handle brings it back out.
@property(nonatomic, readwrite) BOOL isStashed;
/// Whether a tucked-away window is tucked into the left side.
@property(nonatomic) BOOL stashesLeft;
/// Whether this tuck captured iPad Slide Over mode. Read from
/// Settings only when the window tucks, never while it stands.
@property(nonatomic) BOOL stashSlideOver;
/// The standing handle: the full-height label inside the window,
/// or the small arrow standing on the host while the window is
/// wholly offscreen. The glass itself is its tagged subview.
@property(nonatomic) UIView *stashTab;
/// The handle's pan: the standing drag in label mode, the
/// finger-following pull in Slide Over mode.
@property(nonatomic) UIPanGestureRecognizer *stashPullGesture;
/// A Slide Over pull is under the finger.
@property(nonatomic) BOOL stashPullActive;
/// Inward travel of that pull, and the travel that would land
/// the window wholly back on screen from where it was grabbed.
@property(nonatomic) CGFloat stashPullDistance;
@property(nonatomic) CGFloat stashPullMaxDistance;
/// The picture of the window while it flies into the multitask dock.
@property(nonatomic, weak) UIView *dockFlyer;
/// The standing picture copy a genie into its Home Screen
/// icon flew (the quick bar off), kept so the way back out is
/// the same trip in reverse. Never retaken: no leaving but
/// the slow slide into the cards captures. Dropped once the
/// window is back.
@property(nonatomic) UIView *lc_geniePicture;
/// The frame a live-window genie trip is flying to or from.
/// The trip writes the layer's model position, transform and
/// opacity to its landing, so a trip interrupted mid-flight
/// (a restore landing on a minimize, a minimize on a restore)
/// puts the window back at this frame whole before the next
/// trip reads it.
@property(nonatomic) CGRect lc_genieFlightRect;
/// A genie back out of the icon is in flight: the live window
/// is the thing flying, so a second icon tap must not start
/// the restore again.
@property(nonatomic) BOOL lc_genieRestoring;
/// Which genie trip is the current one, so the completion of a trip
/// whose animations were pulled out from under it (a restore landing
/// mid-minimize, say) cannot take the picture down for its successor.
@property(nonatomic) NSUInteger lc_genieGeneration;
/// A small window is flying back from its icon with the
/// capsule held at alpha 0 (lc_holdLightsForFlight): the
/// deforming/scaling window would stretch the resident
/// glass, so the capsule stands clear of the trip and
/// fades in whole at the landing. While this stands, the
/// one alpha writer refuses to raise the capsule; the
/// landing (or whatever supersedes the trip) releases it.
@property(nonatomic) BOOL lc_lightsHeldForFlight;
/// A small window's entrance is running and its icon rect has not
/// arrived yet (LCUtils sets it on the window it just got back, right
/// after init). With the quick bar off the entrance is replaced, the
/// moment the rect lands, by growing out of that icon; with it on, or
/// with no icon showing, the plain entrance stands.
@property(nonatomic) BOOL entranceAwaitingIconRect;
/// The first launch's entrance cover, standing inside the window
/// over the guest scene (below the strip, the capsule and the
/// handle): the guest's own launch picture where it declared
/// one, the opaque systemBackground ground where it declared
/// none -- never a picture of ours. It stands from the window's
/// birth until the guest's first frame lands
/// (`lc_noteGuestFrameLanded:`), then crossfades out, so the
/// entrance never hands over to the bare ground for the frames
/// between the picture leaving and the guest arriving. Nil once
/// it has handed over, and on a maximized window the system
/// zoom's own cover stands instead.
@property(nonatomic, strong) UIView *lc_entranceCoverView;
/// The guest's first frame has landed, by the closest signals
/// the host has (see `lc_noteGuestFrameLanded:`): no entrance
/// cover stands or is installed again for this window.
@property(nonatomic) BOOL lc_guestFrameLanded;
/// The system zoom presentation standing in for this window: a snapshot
/// picture the system grows out of the icon and shrinks back into.
@property(nonatomic, strong) LCZoomSnapshotViewController *zoomSnapshotVC;
/// The standing cover came through the card gate, and
/// its settled report is deferred until its own
/// dismissal interaction attaches to the driver.
@property(nonatomic) BOOL lc_currentZoomFromCard;
@property(nonatomic) BOOL lc_openSettledDeferredForDismissal;
/// A full-screen window waits one runloop for its icon rect (LCUtils sets it on
/// the window it just got back) before it starts its entrance.
@property(nonatomic) BOOL pendingZoomOpen;
/// The two edge sensors inside this container, above the guest scene, for
/// exactly as long as the zoom presentation lives.
@property(nonatomic) NSArray<UIView *> *zoomEdgeStrips;
/// The experimental bottom sensor, for the same span and
/// only where its switch is on; nil otherwise. Kept apart
/// from the pair above so every standing count/first/last
/// reading of the pair answers as it always has.
@property(nonatomic) UIView *zoomBottomStrip;
/// The one cached picture of the scene: taken only at the
/// slow slide into the cards, grown back out of the icon on
/// a reopen. Nil until such a still stands.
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
/// The guest's own launch screen, rendered once for a cover that
/// has no still to grow (cold, cap-terminated, shed or consumed):
/// iOS shows that picture while an app's first frame is coming,
/// never a host-invented one -- and where the guest declared
/// none, no picture stands at all, never a synthesised white or
/// system-background ground. Keyed by the size and appearance it
/// was rendered at, the absence cached at the same key so the
/// lookup is not retried on every empty capture, and dropped as
/// soon as a real still stands (a fresh capture)
/// or the cached pictures are shed, so it is never a second
/// standing bitmap tier.
@property(nonatomic, strong) UIView *lc_launchScreenPictureView;
@property(nonatomic) CGSize lc_launchScreenPictureSize;
@property(nonatomic) NSInteger lc_launchScreenPictureStyle;
@property(nonatomic) BOOL lc_launchScreenPictureAbsent;
/// Whether the picture the last `lc_captureZoomSnapshot` handed
/// out is that launch screen rather than a still of the guest.
@property(nonatomic) BOOL lc_lastCoverPictureWasLaunchScreen;
/// An entrance is asking for its picture and a launch-picture
/// render must not stand in front of the animation's first
/// frame: a cache hit answers at once, a miss renders on the
/// next runloop -- the zoom already growing on the black
/// ground -- and `lc_launchPictureLateBlock` is handed the
/// picture to stand where the entrance still wants it. Set
/// by the entrance door around its capture, cleared behind
/// it; every other door renders where it stands.
@property(nonatomic) BOOL lc_deferLaunchPictureRender;
@property(nonatomic, copy) void (^lc_launchPictureLateBlock)(UIView *picture);
/// This leaving's commit already landed whole -- minimized
/// word posted, use noted, and (where a swipe release or
/// the cards hold decided the leaving) the still captured
/// once. A second
/// commit door (cleanup behind the release, a card teardown
/// behind the cards) captures nothing and posts nothing.
/// Cleared when the window stands again (reopen, spring-back,
/// staying).
@property(nonatomic) BOOL lc_commitStanding;
/// Darwin check registrations for the minimized word and the
/// guest's published playing state, cancelled in dealloc.
@property(nonatomic) int guestMinimizedNotifyToken;
@property(nonatomic) BOOL hasGuestMinimizedNotifyToken;
@property(nonatomic) int guestAudioNotifyToken;
@property(nonatomic) BOOL hasGuestAudioNotifyToken;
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
/// The Darwin registration for guest touches, so expanded controls
/// collapse when the guest app itself is touched.
@property(nonatomic) int guestTouchNotifyToken;
@property(nonatomic) BOOL isListeningForGuestTouches;
/// The last navigation state read, so the diagnostic line prints on a
/// change and not on every hit test.
@property(nonatomic) uint64_t lastGuestNavState;
@property(nonatomic) BOOL hasLastGuestNavState;
/// Whether this window is the one that turned the host
/// landscape for the guest's standing ask. The ask itself
/// (published on its Darwin channel, the settings diff as
/// fallback for a guest whose hooks never publish -- a
/// video player going landscape, then back to portrait)
/// stands in the one storage, appSceneVC.
/// lcGuestDesiredOrientation, noted and read there.
/// Portrait lock stops the host
/// rotating on its own, so a full-screen guest's landscape ask
/// has to be turned into a host geometry request by hand -- and
/// turned back by the same hand on every way out of full screen,
/// or the desktop stands landscape under a portrait lock with no
/// way back. Only a landscape this window asked for is ever
/// undone: a host already landscape because the phone was turned
/// with the lock off is the user's, and stays.
@property(nonatomic) BOOL lc_forcedHostLandscape;
@property(nonatomic) NSTimeInterval lc_lastOrientationRequestTime;
/// Which host geometry request stands, so the refusal of a
/// request a newer one superseded cannot rewrite
/// lc_forcedHostLandscape under it: a stale landscape
/// refusal landing after a restore and a fresh landscape
/// ask cleared the flag the fresh ask had set, and the
/// desktop then stood landscape with nothing left to undo
/// it. Bumped by the one request door; its error handler
/// acts only while its generation still stands.
@property(nonatomic) NSUInteger lc_orientationRequestGeneration;
/// The Darwin registration for the guest's desired orientation (see
/// LC_GUEST_ORIENTATION_STATE_NOTIFICATION_PREFIX), and whether that
/// channel has ever spoken for this window: once it has, it outranks
/// the scene settings diff, which only ever echoes the orientation
/// the host already handed the guest.
@property(nonatomic) int guestOrientationNotifyToken;
@property(nonatomic) BOOL hasGuestOrientationNotifyToken;
@property(nonatomic) BOOL hasGuestOrientationState;
/// Full screen again (reopen, maximize landing, back from PiP):
/// re-ask for the guest's standing landscape, if it has one.
- (void)lc_reapplyGuestOrientationIfNeeded;
/// Leaving full screen by any door: if this window turned the
/// host landscape, ask for portrait back.
- (void)lc_restoreHostOrientationIfForced:(NSString *)reason;
- (void)lc_layoutZoomEdgeStrips;
- (BOOL)lc_guestLeftEdgeShouldGoHome;
- (UIView * _Nullable)lc_captureZoomSnapshot;
/// The cover picture when no fresh capture can be taken: the
/// last zoom still, then a copy of the switcher picture, then
/// the guest's own launch screen -- nil where none answers
/// and the guest declared no launch picture of its own.
- (UIView * _Nullable)lc_cachedCoverPicture;
- (UIView * _Nullable)lc_launchScreenPicture;
/// Stands the entrance cover (above) in the window at its birth,
/// and registers for the guest's activation word that ends it.
- (void)lc_installEntranceCover;
/// The guest's first frame has landed: the entrance cover
/// crossfades out over it. Idempotent; the doors that hear it
/// are the guest's own activation publish, the scene settings
/// diff that names the foreground, and a touch inside the guest.
- (void)lc_noteGuestFrameLanded:(NSString *)source;
/// Takes the entrance cover down whole, no crossfade: the zoom
/// cover, the icon pour, the guest's exit and its failed spawn
/// each stand something else where it stood, in the same breath.
- (void)lc_dropEntranceCover;
- (void)lc_installZoomEdgeStrips;
- (void)lc_removeZoomEdgeStrips;
- (void)lc_restoreLiveParts;
- (void)lc_sinkCoverPictureAtZoomFinish:(LCZoomSnapshotViewController *)cover;
- (void)lc_buildTrafficLightsIfNeeded;
- (void)lc_beginZoomInteraction;
- (void)lc_finishCloseWindow;
/// The live window fades itself out (0.28s, maximized
/// and small alike), then the terminal close runs.
- (void)lc_fadeLiveWindowThenFinishClose;
- (void)lc_resumeLiveAfterZoomCancel;
- (DecoratedAppSceneViewController *)lc_otherZoomPresentedWindow;
- (void)lc_hideSiblingsForZoom;
- (void)lc_restoreSiblingsAfterZoom;
- (void)lc_applyLeftEdgeStripVisibility;
- (void)lc_finishZoomPresentation:(LCZoomSnapshotViewController *)vc;
- (void)lc_scheduleCoverLandingScanForCover:(LCZoomSnapshotViewController *)vc;
- (void)lc_clearGuestMinimizedForReopen;
/// The maximized commit, whole: minimized word posted
/// (video stops in the guest, audio and the process keep
/// running), use noted. `captureStill` is YES at a swipe
/// release decided home or cards and at the slow slide's
/// hold into the cards: one still at that decision, never
/// during the follow, read by both card doors afterwards.
/// Code leavings capture, sample, encode and write
/// nothing. No hiding and no detaching: the scene
/// controller stays in the shell and the caller owns the
/// visual leaving. Answers the captured picture where one
/// was taken, else nil.
- (UIView * _Nullable)lc_commitGuestMinimizedCaptureStill:(BOOL)captureStill;
- (void)lc_clearGuestMinimizedForStaying;
- (uint64_t)lc_guestAudioPlayingState;
- (void)lc_signalGuestMinimized:(BOOL)minimized;
/// A copy of the standing still (clone first, then the
/// zoom picture) for a borrower to own -- the genie flyer
/// flies this instead of capturing the window a second
/// time beside the capture that made the clone.
- (UIView * _Nullable)lc_standingPictureCopy;
- (void)lc_minimizeWindowNow;
- (void)showSplitPickerForOtherHalf;
- (void)dismissSplitPicker;
- (NSArray<UIMenuElement *> *)windowMenuElements;
- (void)applyWindowedInsetsToSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)refreshSplitDivider;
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
- (void)moveWindow:(UIGestureRecognizer *)sender;
- (void)lc_applyDragTranslation;
- (void)lc_bakeDragTranslation;
- (void)lc_updateSnapPreviewForFingerLocation:(CGPoint)finger;
- (void)resizeWindow:(UILongPressGestureRecognizer *)sender;
- (void)updateOriginalFrame;
- (CGRect)lc_clampedFloatingFrame:(CGRect)frame;
- (CGRect)lc_originalFrameForFloatingFrame:(CGRect)frame;
- (CGRect)lc_floatingFrameFromOriginalFrame;
- (void)lc_ensureSnapPreviewView;
- (void)lc_settleFloatingWindowAfterDragWithVelocity:(CGPoint)velocity;
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker velocity:(CGPoint)velocity;
- (UIEdgeInsets)updateMaximizedSafeAreaWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)updateMaximizedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings;
- (void)updateWindowedFrameWithSettings:(UIMutableApplicationSceneSettings *)settings;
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
- (void)stashIntoLeftSide:(BOOL)left velocity:(CGPoint)velocity;
- (void)unstashAnimated:(BOOL)animated;
- (void)leaveStashForDrag;
- (void)stashTabTapped;
- (void)showStashTab;
- (void)lc_layoutStashHandle;
- (void)stashHandlePanned:(UIPanGestureRecognizer *)sender;
+ (DecoratedAppSceneViewController *)windowInSnapSlot:(NSInteger)slot hostView:(UIView *)hostView excluding:(DecoratedAppSceneViewController *)excluded;
+ (CGFloat)clampedSplitRatio:(CGFloat)ratio length:(CGFloat)length;
/// Declarations the fixed14 merge dropped, restored by systematic
/// reconciliation of every category file against this header (the
/// #246/#247 errors were only the first the compiler reached).
/// The transparent drag strip over the content's top edge.
@property(nonatomic) UIView *topStripView;
- (UIButton *)trafficLightButtonWithColor:(UIColor *)color action:(SEL)action;
- (void)trafficLightButtonTapped:(UIButton *)sender;
- (void)trafficLightButtonPressed:(UIButton *)sender;
- (void)trafficLightButtonReleased:(UIButton *)sender;
- (void)clearTrafficLightPressHighlights;
- (void)bounceTrafficLightAtIndex:(NSInteger)index;
- (void)performTrafficLightActionAtIndex:(NSInteger)index;
- (void)layoutTrafficLightsAnimated:(BOOL)animated;
- (void)lc_layoutTrafficLightsAnimated:(BOOL)animated;
- (void)setLightsExpanded:(BOOL)expanded animated:(BOOL)animated;
- (void)updateLightsVisibility;
/// The capsule's alpha has one writer. Every path that
/// stands the capsule up or down -- rotation, visibility,
/// a flight back from the icon, whatever supersedes that
/// flight -- writes through here, never lightsView.alpha
/// directly, so no two animations or passes can fight
/// over the same property. The glass inside is resident
/// for the window's life, its effect assigned once at
/// build; nothing here touches the glass or its effect,
/// the whole capsule fades as the one view it is.
- (void)lc_setLightsAlpha:(CGFloat)alpha;
/// Hold the capsule clear of a small window's flight back
/// from its icon: alpha 0 for the trip, however the
/// window deforms or scales under it.
- (void)lc_holdLightsForFlight;
/// The flight landed, or was superseded: the capsule
/// comes back whole -- faded in at a landing, put back
/// at once where a minimize/close/plain restore takes
/// over, and left down where the stash stands it down.
- (void)lc_releaseLightsAfterFlightAnimated:(BOOL)animated;
/// The same release at the landing's own fade length: the
/// small window's first-open landing fades its capsule in
/// quicker than a flight back does, and routing it through
/// the hold must not slow that fade down.
- (void)lc_releaseLightsAfterFlightAnimated:(BOOL)animated
                                   duration:(NSTimeInterval)duration;
/// The capsule's share of a windowed rotation, called inside
/// the coordinator's alongside block: it stands in every
/// orientation, so this only re-places it on the turn's own
/// curve. The completion's updateLightsVisibility lands
/// hidden/interaction whole.
- (void)lc_applyLightsWindowedRotationAlongside;
- (void)dismissLights;
- (CGRect)snapFrameForSlot:(NSInteger)slot;
- (NSInteger)snapSlotForFingerLocation:(CGPoint)location;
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
- (void)lc_settleZoomSwapShield:(UIView *)shield host:(UIView *)host deadline:(NSTimeInterval)deadline completion:(void (^)(void))completion;
- (void)lc_syncZoomPresentationForFullScreen;
- (void)lc_noteGuestDesiredOrientation:(UIInterfaceOrientation)orientation source:(NSString *)source;
- (void)lc_listenForGuestOrientation;
- (void)lc_readGuestOrientationState;
- (void)lc_requestHostOrientationMask:(UIInterfaceOrientationMask)mask reason:(NSString *)reason;
/// A maximized window fills its host; re-pin it when the host
/// turns under it (see the definition in the main file).
- (void)lc_repinMaximizedWindowToHostIfNeeded;
/// The landed rotation settled once (flag down, squeeze
/// off, re-pin, guest sync), idempotent by generation:
/// the coordinator completion and its watchdog both
/// come here. See viewWillTransitionToSize.
- (void)lc_settleRotationGeneration:(NSUInteger)generation
                          cancelled:(BOOL)cancelled
                             source:(NSString *)source;
/// A windowed rotation joining its coordinator (see
/// viewWillTransitionToSize): frame, picker, divider and
/// capsule written alongside, settled once at completion.
- (void)lc_beginWindowedRotationWithCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator;
- (void)lc_settleWindowedRotationGeneration:(NSUInteger)generation
                                  cancelled:(BOOL)cancelled
                                     source:(NSString *)source;
@end


@interface DecoratedAppSceneViewController (SplitInternal)
- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc;
- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc;
- (void)lightsMenuWillDisplay;
- (void)restoreSmallWindow;
- (void)applyLightsMenuLift;
- (void)liftLightsCapsuleForMenu;
- (void)lowerLightsCapsuleFromMenuWithAnimator:(id<UIContextMenuInteractionAnimating>)animator;
- (CGFloat)lightsMenuEstimatedHeight:(UIMenu *)menu;
- (void)lightsCapsuleLongPressed:(UILongPressGestureRecognizer *)sender;
- (void)fadeTrafficLightPressAtIndex:(NSInteger)index;
@end
