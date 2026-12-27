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
// Tucking a floating window into the screen edge (Ncontainer side pull): past
// half the window out of the safe area, or flung sideways, it tucks away
// leaving a sliver with a glass handle; a tap or pull brings it back.
static const CGFloat LCStashTabWidth = 30.0;
static const CGFloat LCStashFlingVelocity = 1100.0;
static const CGFloat LCStashOffscreenShare = 0.5;
static const CGFloat LCStashReturnMargin = 6.0;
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
// How long the controls stay expanded when a window first opens,
// before shrinking back to the small capsule on their own. That is
// the only timed collapse: controls opened by hand stay until
// something else is touched. Full screen is no different: the
// small capsule stays showing below the clock, never hidden.
static const NSTimeInterval LCControlsFirstOpenDuration = 6.0;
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
static const char *LCWindowTouchedNotificationPrefix = "com.kdt.ncontainer.windowTouched.";
// How far in from each screen edge a full-screen window's sensor strip
// reaches: enough for a finger starting at the edge, narrow enough that the
// guest keeps its own edge controls. The left strip only claims a touch when
// the guest is not confirmed able to go back; the right always goes home.
static const CGFloat LCZoomEdgeStripWidth = 24;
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
/// The interface orientation the guest last asked for through its
/// scene settings diff (a video player going landscape, then back
/// to portrait), and whether this window is the one that turned
/// the host landscape for it. Portrait lock stops the host
/// rotating on its own, so a full-screen guest's landscape ask
/// has to be turned into a host geometry request by hand -- and
/// turned back by the same hand on every way out of full screen,
/// or the desktop stands landscape under a portrait lock with no
/// way back. Only a landscape this window asked for is ever
/// undone: a host already landscape because the phone was turned
/// with the lock off is the user's, and stays.
@property(nonatomic) UIInterfaceOrientation lc_guestDesiredOrientation;
@property(nonatomic) BOOL lc_forcedHostLandscape;
@property(nonatomic) NSTimeInterval lc_lastOrientationRequestTime;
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
/// swap, so its release timer can only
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
/// lc_onOpenSettled is declared in the public header;
/// lc_reportOpenSettled:reason: calls it once, then clears it
/// (a finish deferred under a close gesture tells it only
/// when the finish itself runs; a dismissal or close in its
/// place tells it standing NO instead).
/// The transparent drag strip over the content's top edge.
@property(nonatomic) UIView *topStripView;
@property(nonatomic) UIGestureRecognizer *topStripGesture;
/// The half this window was dragged out of, while a drag runs, so
/// letting go over the other half swaps with its window.
@property(nonatomic) NSInteger dragOriginSlot;
/// The Darwin-notification registration for guest-app touches.
@property(nonatomic) int guestTouchNotifyToken;
@property(nonatomic) BOOL isListeningForGuestTouches;
/// Whether the capsule's long-press menu is up: touches on it
/// must not collapse the controls under it.
@property(nonatomic) BOOL lightsMenuUp;
/// The long press that opens the capsule's menu as a system
/// control menu, wherever the capsule stands (see
/// LCLightsMenuButton). The one recognition of the press:
/// no plain interaction stands beside it any more.
@property(nonatomic) UILongPressGestureRecognizer *lightsMenuLongPress;
/// That menu's clear anchor strip, clear of the grown capsule
/// for exactly as long as its menu is up, nil otherwise.
@property(nonatomic) LCLightsMenuButton *lightsMenuButton;
/// Whether the capsule stands grown for that menu (see
/// liftLightsCapsuleForMenu). Layout reads it: a frame
/// is never written or compared through the lift's transform.
@property(nonatomic) BOOL lightsMenuLifted;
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
/// The drag's last move time and velocity, tracked here:
/// the strip's gesture begins on touch-down (below), so
/// it is no pan and reports no velocity of its own.
@property(nonatomic) NSTimeInterval dragLastMoveTime;
@property(nonatomic) CGPoint dragVelocity;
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
- (void)lc_layoutTrafficLightsAnimated:(BOOL)animated;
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
/// A guest settings diff named the orientation it wants: full
/// screen on a phone, turn the host to match (see
/// lc_guestDesiredOrientation). Small and split windows never
/// turn the host; their guest keeps the host's orientation.
- (void)lc_noteGuestDesiredOrientation:(UIInterfaceOrientation)orientation;
/// Full screen again (reopen, maximize landing, back from PiP):
/// re-ask for the guest's standing landscape, if it has one.
- (void)lc_reapplyGuestOrientationIfNeeded;
/// Leaving full screen by any door: if this window turned the
/// host landscape, ask for portrait back.
- (void)lc_restoreHostOrientationIfForced:(NSString *)reason;
- (void)lc_layoutZoomEdgeStrips;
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
- (void)lc_pauseGuestForZoomInteraction;
- (void)lc_resumeGuestAfterZoomInteraction;
- (void)lc_parkSceneVC;
- (void)lc_unparkSceneVC;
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


@interface DecoratedAppSceneViewController (SplitInternal)
- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc;
- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc;
- (void)lightsMenuWillDisplay;
- (void)applyLightsMenuLift;
- (void)liftLightsCapsuleForMenu;
- (void)lowerLightsCapsuleFromMenuWithAnimator:(id<UIContextMenuInteractionAnimating>)animator;
- (CGFloat)lightsMenuEstimatedHeight:(UIMenu *)menu;
- (void)lightsCapsuleLongPressed:(UILongPressGestureRecognizer *)sender;
- (void)fadeTrafficLightPressAtIndex:(NSInteger)index;
- (void)lc_restoreLivePartsKeepingSceneHidden:(BOOL)keepingSceneHidden;
@end
