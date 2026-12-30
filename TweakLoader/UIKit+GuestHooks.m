@import UIKit;
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "../LiveContainer/utils.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import "Localization.h"
#include <notify.h>
#import <mach-o/dyld.h>
#import <mach/mach.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#include <errno.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <unistd.h>

UIInterfaceOrientation LCOrientationLock = UIInterfaceOrientationUnknown;
NSMutableArray<NSString*>* LCSupportedUrlSchemes = nil;
BOOL launchURLProcessed = NO;
static void LCInstallFBSSceneParametersOrientationHook(void);

/// Tells Ncontainer a touch began on this app, in its multitasking window,
/// so the window comes to the front. The notification is named for the app's
/// container: the last part of the home folder it was given.
static void LCPostWindowTouched(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *home = getenv("HOME");
        NSString *folder = home ? @(home).lastPathComponent : @"";
        snprintf(name, sizeof(name), "%s%s", LC_WINDOW_TOUCHED_NOTIFICATION_PREFIX, folder.UTF8String);
    });
    notify_post(name);
}

// MARK: - Guest navigation state (left-edge arbitration)
//
// The host cannot see inside this process, and a touch on the guest scene goes
// straight here, so the guest itself says whether its visible screen can go
// back. It publishes the answer as the *state* of a Darwin notification named
// for its container (notify_set_state), which the host reads synchronously
// (notify_get_state) inside its left-edge sensor's pointInside. Only a
// confirmed can-go-back takes the sensor away, so the guest's own interactive
// pop gets that edge untouched; root and unknown both go home, because
// unknown hiding the strip read on device as a left edge that never reacted.
//
// That makes can-go-back the claim that has to be exact, so it is only ever
// about the screen actually on display: a presented controller is evaluated,
// not assumed; a page controller is no claim at all; a web view must be in
// the window and intersecting it; and the window read is the app's own
// normal-level one, not whatever alert or overlay sits highest.
//
// Honest limits: only UIKit structure is visible here. A self-drawn navigation
// stack, a game, a Flutter/React Native surface or a custom container that
// shows no navigation/tab/split controller reports unknown, so its left edge
// goes home from every level — nothing here can tell its levels apart. A web
// view only counts when its own back/forward gestures are on, since otherwise
// the edge does nothing in the app either. SwiftUI NavigationStack/TabView do
// show up, as the navigation/tab controllers they are built on.


/// [LCNav] lines into the host's Documents/LCNav.log (this process holds a
/// bookmark for that one file), through LCSharedUtils looked up by name:
/// TweakLoader links none of it. NSLog alone when the class is absent.
static void LCGuestNavLog(NSString *line) {
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    if([sharedUtils respondsToSelector:@selector(appendNavLogLine:)]) {
        [sharedUtils appendNavLogLine:line];
    } else {
        NSLog(@"%@", line);
    }
}

static const char *LCGuestNavStateName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The bootstrap names the container outright: HOME does not end in
        // the data uuid for a bookmarked container, and a name built from
        // it then publishes where no host is listening. HOME is only the
        // fallback for a process started without it.
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s", LC_GUEST_NAV_STATE_NOTIFICATION_PREFIX, folder.UTF8String);
    });
    return name;
}

/// In a window, showing, and actually intersecting that window: a cached
/// page or a web view parked off to the side is in the hierarchy and in no
/// sense on screen, and it used to claim the left edge for a screen nobody
/// was looking at.
static BOOL LCNavViewIsOnScreen(UIView *view) {
    if (!view || view.hidden || view.alpha <= 0.01 || !view.window) return NO;
    CGRect frame = [view convertRect:view.bounds toView:view.window];
    return !CGRectIsEmpty(frame) && CGRectIntersectsRect(frame, view.window.bounds);
}

/// A visible web view that can go back *and* takes the edge gesture itself.
/// WebKit is looked up by name so nothing here links it into guests that do
/// not use it.
static BOOL LCNavWebViewCanGoBack(UIView *view, NSInteger depth) {
    if (!view || depth > 40 || view.hidden || view.alpha < 0.01) return NO;
    // Not dispatch_once: WebKit may only load when the app first shows a web
    // page, long after the first evaluation. Main thread only, as published.
    static Class webViewClass;
    if (!webViewClass) webViewClass = NSClassFromString(@"WKWebView");
    if (webViewClass && [view isKindOfClass:webViewClass] && LCNavViewIsOnScreen(view)
        && [[view valueForKey:@"canGoBack"] boolValue]
        && [[view valueForKey:@"allowsBackForwardNavigationGestures"] boolValue]) {
        return YES;
    }
    for (UIView *subview in view.subviews) {
        if (LCNavWebViewCanGoBack(subview, depth + 1)) return YES;
    }
    return NO;
}

/// Walks only what is on screen: modal, navigation depth, the selected tab,
/// split columns, visible children, then the web views in the visible view.
/// Returns can-go-back or unknown; `sawStructure` says a real navigation, tab
/// or split controller was met, which is what turns unknown into root — a plain
/// controller alone proves nothing about what it draws.
static uint64_t LCNavEvaluateController(UIViewController *vc, BOOL *sawStructure, NSInteger depth) {
    if (!vc || depth > 16) return LC_GUEST_NAV_STATE_UNKNOWN;
    // A presented controller owns the screen, so it is the screen that is
    // evaluated — never assumed able to go back, which took the left edge
    // away under every plain sheet, picker and full-screen page, and never
    // fallen through to the covered presenter either. An alert is the one
    // exception: it has no structure to read and the app is waiting on it.
    UIViewController *presented = vc.presentedViewController;
    if (presented && !presented.isBeingDismissed) {
        if ([presented isKindOfClass:UIAlertController.class]) {
            return LC_GUEST_NAV_STATE_CAN_GO_BACK;
        }
        return LCNavEvaluateController(presented, sawStructure, depth + 1);
    }
    if ([vc isKindOfClass:UINavigationController.class]) {
        *sawStructure = YES;
        UINavigationController *nav = (UINavigationController *)vc;
        // Depth past the root: the edge is the interactive pop's, even when the
        // app customised or disabled that gesture — guessing here would eat
        // the app's own back swipe.
        if (nav.viewControllers.count > 1) return LC_GUEST_NAV_STATE_CAN_GO_BACK;
        UIViewController *visible = nav.visibleViewController ?: nav.topViewController;
        return visible && visible != vc
            ? LCNavEvaluateController(visible, sawStructure, depth + 1)
            : LC_GUEST_NAV_STATE_UNKNOWN;
    }
    if ([vc isKindOfClass:UITabBarController.class]) {
        *sawStructure = YES;
        UIViewController *selected = ((UITabBarController *)vc).selectedViewController;
        return selected ? LCNavEvaluateController(selected, sawStructure, depth + 1)
                        : LC_GUEST_NAV_STATE_UNKNOWN;
    }
    if ([vc isKindOfClass:UISplitViewController.class]) {
        *sawStructure = YES;
        for (UIViewController *column in ((UISplitViewController *)vc).viewControllers) {
            if (column.isViewLoaded && LCNavViewIsOnScreen(column.view)
                && LCNavEvaluateController(column, sawStructure, depth + 1) == LC_GUEST_NAV_STATE_CAN_GO_BACK) {
                return LC_GUEST_NAV_STATE_CAN_GO_BACK;
            }
        }
        return LC_GUEST_NAV_STATE_UNKNOWN;
    }
    // No page-controller claim: any UIPageViewController anywhere on the
    // screen — a banner, an onboarding strip, a photo cell — used to take
    // the whole left edge. Its visible children are walked below like any
    // other container's, which is all the evidence there is.
    for (UIViewController *child in vc.childViewControllers) {
        if (child.isViewLoaded && LCNavViewIsOnScreen(child.view)
            && LCNavEvaluateController(child, sawStructure, depth + 1) == LC_GUEST_NAV_STATE_CAN_GO_BACK) {
            return LC_GUEST_NAV_STATE_CAN_GO_BACK;
        }
    }
    if (vc.isViewLoaded && LCNavWebViewCanGoBack(vc.view, 0)) {
        return LC_GUEST_NAV_STATE_CAN_GO_BACK;
    }
    return LC_GUEST_NAV_STATE_UNKNOWN;
}

/// The app's own window: foreground first, normal level before any overlay,
/// then the largest, then key. The old pick — key, else the highest level —
/// read an alert, a keyboard or a status overlay's root controller whenever
/// one was up, and answered for a screen that was not the app's.
static UIWindow *LCNavMainWindow(void) {
    UIWindow *best = nil;
    NSInteger bestForeground = -1;
    BOOL bestNormal = NO;
    CGFloat bestArea = 0;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        NSInteger foreground = scene.activationState == UISceneActivationStateForegroundActive ? 2
            : scene.activationState == UISceneActivationStateForegroundInactive ? 1 : 0;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.hidden || candidate.alpha <= 0.01 || !candidate.rootViewController) continue;
            CGFloat area = candidate.bounds.size.width * candidate.bounds.size.height;
            if (area <= 0) continue;
            BOOL normal = candidate.windowLevel == UIWindowLevelNormal;
            BOOL better;
            if (!best) better = YES;
            else if (foreground != bestForeground) better = foreground > bestForeground;
            else if (normal != bestNormal) better = normal;
            else if (area != bestArea) better = area > bestArea;
            else better = candidate.isKeyWindow && !best.isKeyWindow;
            if (better) {
                best = candidate;
                bestForeground = foreground;
                bestNormal = normal;
                bestArea = area;
            }
        }
    }
    return best;
}

static void LCPublishGuestNavState(BOOL force) {
    UIWindow *window = LCNavMainWindow();
    uint64_t state = LC_GUEST_NAV_STATE_UNKNOWN;
    if (window.rootViewController) {
        BOOL sawStructure = NO;
        state = LCNavEvaluateController(window.rootViewController, &sawStructure, 0);
        if (state == LC_GUEST_NAV_STATE_UNKNOWN && sawStructure) {
            state = LC_GUEST_NAV_STATE_ROOT;
        }
    }
    static int token = 0;
    static BOOL registered = NO;
    if (!registered) {
        registered = notify_register_check(LCGuestNavStateName(), &token) == NOTIFY_STATUS_OK;
        if (!registered) return;
    }
    static uint64_t lastState = UINT64_MAX;
    // Forced on becoming active: the host may have put its strip up against
    // a state this process published before it went away, or missed the
    // post entirely, and an unchanged answer would otherwise never be
    // said again.
    if (force || state != lastState) {
        lastState = state;
        notify_set_state(token, state);
        notify_post(LCGuestNavStateName());
        LCGuestNavLog([NSString stringWithFormat:@"[LCNav] guest publish state=%llu (0 unknown, 1 root, 2 can-go-back) force=%d name=%s",
                       state, force, LCGuestNavStateName()]);
    }
}

/// Coalesced to once per runloop pass: a push fires viewDidAppear on half the
/// hierarchy, and the answer is only final once it settles.
static void LCScheduleGuestNavStateUpdate(void) {
    static BOOL scheduled = NO;
    if (scheduled) return;
    scheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        scheduled = NO;
        LCPublishGuestNavState(NO);
    });
}

/// Web navigation appears no controller, so a touch beginning anywhere in the
/// app refreshes the answer for the next edge swipe (throttled; the touch
/// itself was already routed before it got here).
static void LCRefreshGuestNavStateOnTouch(void) {
    static NSTimeInterval lastRefresh = 0;
    NSTimeInterval now = NSDate.timeIntervalSinceReferenceDate;
    if (now - lastRefresh < 0.3) return;
    lastRefresh = now;
    LCScheduleGuestNavStateUpdate();
}

// MARK: - Guest desired orientation (full-screen video under portrait lock)
//
// A player going landscape asks inside this process: a geometry request
// on its window scene, a landscape-only supportedInterfaceOrientations
// on the presented controller, or the old forced device orientation.
// None of that reaches the host on its own -- the hosted scene's
// settings diffs only echo the orientation the host already gave this
// guest, so under a portrait lock they said portrait however hard the
// player asked, and full-screen video stayed portrait with black bars.
// So the guest publishes the ask itself, as the *state* of a Darwin
// notification named for its container (the guestNavState pattern):
// the host hears the post, and can still read an ask that is standing
// when its window is maximized or reopened. Only a landscape-only or
// portrait-only mask is an ask; a mask allowing both says nothing by
// itself, and must not cancel an explicit landscape request made by
// the controller still on screen (players commonly allow both and
// request landscape explicitly).

static const char *LCGuestOrientationStateName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_ORIENTATION_STATE_NOTIFICATION_PREFIX, folder.UTF8String);
    });
    return name;
}

static UIInterfaceOrientation LCLastPublishedOrientation = UIInterfaceOrientationUnknown;
/// The controller whose landscape ask is standing, while it (or
/// anything it presents) is still on screen: a mixed mask over it
/// is not the player closing.
static __weak UIViewController *LCStandingLandscapeController = nil;

static void LCPublishGuestOrientation(UIInterfaceOrientation orientation,
                                      UIInterfaceOrientationMask mask,
                                      NSString *source, BOOL force) {
    if (orientation == UIInterfaceOrientationUnknown) return;
    static int token = 0;
    static BOOL registered = NO;
    if (!registered) {
        registered = notify_register_check(LCGuestOrientationStateName(), &token) == NOTIFY_STATUS_OK;
        if (!registered) return;
    }
    if (!force && orientation == LCLastPublishedOrientation) return;
    LCLastPublishedOrientation = orientation;
    uint64_t state = (uint64_t)orientation | ((uint64_t)mask << 8);
    notify_set_state(token, state);
    notify_post(LCGuestOrientationStateName());
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest publish orientation=%ld mask=%lu source=%@ name=%s",
        (long)orientation, (unsigned long)mask, source,
        LCGuestOrientationStateName()]);
}

static UIInterfaceOrientation LCLandscapeSideForMask(UIInterfaceOrientationMask mask) {
    BOOL left = (mask & UIInterfaceOrientationMaskLandscapeLeft) != 0;
    BOOL right = (mask & UIInterfaceOrientationMaskLandscapeRight) != 0;
    if (left && !right) return UIInterfaceOrientationLandscapeLeft;
    if (right && !left) return UIInterfaceOrientationLandscapeRight;
    // Both sides allowed: follow the device if it is already
    // turned, else the side players conventionally pick.
    UIDeviceOrientation device = UIDevice.currentDevice.orientation;
    if (device == UIDeviceOrientationLandscapeLeft) return UIInterfaceOrientationLandscapeRight;
    if (device == UIDeviceOrientationLandscapeRight) return UIInterfaceOrientationLandscapeLeft;
    return UIInterfaceOrientationLandscapeRight;
}

/// An explicit ask (geometry request, forced device orientation):
/// publish it standing, anchored at the controller on screen, and
/// post even when unchanged so a host that refused or missed the
/// first turn hears the ask again.
static void LCNoteExplicitOrientationMask(UIInterfaceOrientationMask mask, NSString *source);

static UIViewController *LCTopViewController(void) {
    UIViewController *vc = LCNavMainWindow().rootViewController;
    for (NSInteger depth = 0; vc && depth < 32; depth++) {
        if (vc.presentedViewController) {
            vc = vc.presentedViewController;
        } else if ([vc isKindOfClass:UINavigationController.class]
                   && ((UINavigationController *)vc).visibleViewController) {
            vc = ((UINavigationController *)vc).visibleViewController;
        } else if ([vc isKindOfClass:UITabBarController.class]
                   && ((UITabBarController *)vc).selectedViewController) {
            vc = ((UITabBarController *)vc).selectedViewController;
        } else {
            break;
        }
    }
    return vc;
}

static void LCNoteExplicitOrientationMask(UIInterfaceOrientationMask mask, NSString *source) {
    BOOL landscape = (mask & UIInterfaceOrientationMaskLandscape) != 0;
    BOOL portrait = (mask & (UIInterfaceOrientationMaskPortrait
                             | UIInterfaceOrientationMaskPortraitUpsideDown)) != 0;
    if (landscape && !portrait) {
        LCStandingLandscapeController = LCTopViewController();
        LCPublishGuestOrientation(LCLandscapeSideForMask(mask), mask, source, YES);
    } else if (portrait && !landscape) {
        LCStandingLandscapeController = nil;
        LCPublishGuestOrientation(UIInterfaceOrientationPortrait, mask, source, YES);
    } else {
        // Allowing everything is permission, not an ask.
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest orientation ask ignored mask=%lu source=%@ (allows both)",
            (unsigned long)mask, source]);
    }
}

/// Read the ask off the controller actually on screen. Runs on
/// appear/disappear, on setNeedsUpdateOfSupportedInterfaceOrientations
/// and on becoming active, coalesced to once per runloop pass.
static void LCEvaluateGuestOrientation(NSString *source) {
    UIViewController *top = LCTopViewController();
    if (!top) return;
    UIInterfaceOrientationMask mask = top.supportedInterfaceOrientations;
    id<UIApplicationDelegate> delegate = UIApplication.sharedApplication.delegate;
    if ([delegate respondsToSelector:@selector(application:supportedInterfaceOrientationsForWindow:)]) {
        UIInterfaceOrientationMask appMask =
            [delegate application:UIApplication.sharedApplication
                supportedInterfaceOrientationsForWindow:LCNavMainWindow()];
        if (appMask != 0) mask &= appMask;
    }
    BOOL landscape = (mask & UIInterfaceOrientationMaskLandscape) != 0;
    BOOL portrait = (mask & (UIInterfaceOrientationMaskPortrait
                             | UIInterfaceOrientationMaskPortraitUpsideDown)) != 0;
    if (landscape && !portrait) {
        LCStandingLandscapeController = top;
        LCPublishGuestOrientation(LCLandscapeSideForMask(mask), mask, source, NO);
        return;
    }
    if (portrait && !landscape) {
        LCStandingLandscapeController = nil;
        LCPublishGuestOrientation(UIInterfaceOrientationPortrait, mask, source, NO);
        return;
    }
    // Both allowed. A presented controller that prefers landscape
    // for its presentation is asking, mask notwithstanding.
    UIInterfaceOrientation preferred = top.preferredInterfaceOrientationForPresentation;
    if (top.presentingViewController && UIInterfaceOrientationIsLandscape(preferred)) {
        LCStandingLandscapeController = top;
        LCPublishGuestOrientation(preferred, mask, source, NO);
        return;
    }
    // The standing landscape controller, or anything it presents,
    // is still on screen: this mixed mask is not it closing.
    for (UIViewController *vc = top; vc; vc = vc.presentingViewController) {
        if (vc == LCStandingLandscapeController) return;
    }
    LCStandingLandscapeController = nil;
    LCPublishGuestOrientation(UIInterfaceOrientationPortrait, mask, source, NO);
}

static void LCScheduleGuestOrientationEvaluation(NSString *source) {
    static BOOL scheduled = NO;
    if (scheduled) return;
    scheduled = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        scheduled = NO;
        LCEvaluateGuestOrientation(source);
    });
}

// MARK: - Guest background hold, two tiers (maximized edge / commit)
//
// The host's scene settings never reach a player keeping its own
// time, and the deactivated half of them cannot even be written
// the first time: the host will not invent deactivation reasons,
// and none have been observed on a scene that has never been
// through a host deactivation, so a fresh maximized guest played
// on under the edge finger until the commit paused it. So the
// host says so in so many words, as the *state* of a Darwin
// notification named for this container (the guestNavState
// pattern in the other direction), from the moment the edge
// gesture takes the finger. The base state says held (or held
// inactive) versus clear -- coming back, a spring-back, a card
// or icon tapped -- and one bit above it says the guest's own
// bundle declares the audio background mode. That bit splits
// every hold into two tiers. Forced (held, no bit): truly
// pause, players and audio session, exactly as this section
// always has. Audio-allowed (held with the bit): lifecycle
// only -- the synthetic resign/become-active below still
// happens, but no player is paused, no play is blocked, the
// session is never deactivated, and a stop is honoured as the
// user's (a remote/control-centre pause), so sound the guest
// declared it may keep in the background keeps playing at the
// desktop. The bit rides on clear posts too, so foreground
// with the bit is a clear, never a hold: every decode here
// masks the base state out first. Only a maximized window
// ever posts held; a small or split window keeps playing
// wherever it goes and no signal is made for it, so nothing
// here can pause one.
//
// Pausing the player behind the app's back was not the whole
// pause (device, first edge swipe before any iOS swipe home and
// back: the log showed the player paused, deactivationReasons
// still 0, the scene background-held at foreground 0 -- and no
// pause button over the frozen frame, then a flash sliding
// back). A background scene draws nothing, so the app never
// showed its paused UI, and the spring-back was a whole
// background/foreground cycle. So that first edge gesture is
// held *inactive* instead: the host keeps the scene foreground,
// and this side -- after pausing the players, in the forced
// tier; the audio tier pauses nothing -- tells the app it
// resigns active in the public lifecycle words below, so its
// own UI pauses over a picture still being drawn. The
// spring-back tells it it becomes active again and resumes what
// was paused, with no scene cycle to flash; a commit retires
// the resign without a become-active and the real background
// transition follows it. Where real deactivation reasons are
// known the scene itself deactivates and none of this is
// synthesised -- the app resigns for real, once.
//
// Forced pausing is the players themselves plus the audio
// session; the audio tier skips the collect, the pause and
// the deactivation together (one entry gate), while the hooks
// below still record what plays and what stops, so a tier
// flip to forced mid-hold pauses a player remote-started
// during the audio phase, and a flip back reactivates a
// session an earlier forced phase deactivated -- session
// only, never an unprompted play: players the forced phase
// paused stay owed to the clear's resume, or to the user
// pressing play, which discharges that player's entry once
// the play itself has actually started. Every AVPlayer and
// AVAudioPlayer that plays is remembered (weakly) through
// hooks on their play / pause doors (and AVPlayer's
// playImmediatelyAtRate: / setRate: -- a negative rate is
// reverse turning and is held like a positive one, its owed
// resume kept at the forward rate -- AVAudioPlayer's stop),
// installed when AVFoundation loads -- nothing here links it
// into guests that do not use it, the WebKit lookup's rule.
// At a forced hold, AVPlayers standing in a layer on screen
// are found too, for one
// that was already playing before the hooks landed. A player
// that was playing is paused and remembered; one the app tries
// to start while forced-held is held instead, at the rate it
// asked for. The audio session deactivates over all of it,
// which is what stops a
// custom player's sound (its picture may keep decoding silently --
// no hook here can reach inside it) and any audio with no player
// behind it. Coming back reverses exactly what was done: the
// session reactivates where deactivating it was ours to undo, and
// the remembered players play again at their rate, once this app
// is fully active and its own become-active handlers have run --
// the clear can land while the scene is still foreground-inactive
// under the reopening picture, and playing then, straight past
// the app's state machine, left its handler to find a player
// already turning (or to pause it again) with its UI still
// showing paused. So the resume waits for foreground-active,
// lets the become-active delivery finish, and only then plays
// what the app has not already resumed itself. The resume is
// owed-only, with no tier gate of its own: a pure audio hold
// creates no owed entry and deactivates nothing, so its clear
// queues a resume that snapshots empty and touches neither
// player nor session -- no forced resume. A player the app
// itself paused while forced-held stays remembered: off
// screen there is no user pause to honour, only the app
// reacting to leaving, and reopening is the user asking it
// back. A stop while audio-held is the opposite: honoured
// where the player was actually turning, wanted and any
// stale owed entry cleared, or a later forced hold would
// resurrect a player the user had stopped; an idempotent
// pause of a player already still says nothing and clears
// nothing. A stop in a become-active handler after the
// host has posted its clear is honoured the same way, even
// where this side has not applied the clear yet.
//
// This side also publishes whether a hooked player is
// currently turning, as the state of a Darwin notification
// named for this container (the guestAudioPlaying pattern),
// for the host's cap on guest sound: 1 while any hooked
// player is playing or waiting to play, 0 when none is,
// posted on change. Honest limits there: AVPlayer and
// AVAudioPlayer only -- a custom player's or a web view's
// sound is invisible to it, as is a player already turning
// before the hooks landed and never asked to play since.
// An AVPlayer that ends without a pause is caught by its
// item's end notification, an AVAudioPlayer by a one-shot
// check at its expected end, and one simply let go while
// turning by a lifetime sentinel that re-publishes as it
// dies, so no exemption outlives its player. The audio
// session standing in Playback is deliberately not a second
// signal: a session can stand active and silent, and that
// would exempt a guest making no sound at all.
//
// Honest limits: media in a web view plays in the web process,
// where neither the player hooks nor this process's audio session
// reach; and a player that is neither AVPlayer nor audible through
// the session cannot be stopped from here at all (in the audio
// tier it is not stopped either -- its session stays live).
// The synthetic resign is the public words only -- delegate
// and notifications; it does not move UIKit's own activation
// state, so an app reading scene.activationState,
// applicationState or SwiftUI's
// scenePhase still sees active until the scene really
// deactivates, and a commit after a synthetic resign delivers
// the real resign a second time on its way to the background
// (pause handlers are the idempotent kind; the alternative, a
// become-active beat under the cards, is worse).

static const char *LCGuestBackgroundStateName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_BACKGROUND_STATE_NOTIFICATION_PREFIX, folder.UTF8String);
    });
    return name;
}

/// The guest-audio-playing name, built the same way as the
/// background-state name above: the container folder, from
/// LC_DATA_UUID with HOME only as the fallback.
static const char *LCGuestAudioPlayingName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_AUDIO_PLAYING_NOTIFICATION_PREFIX, folder.UTF8String);
    });
    return name;
}

/// The guest-keep-screen-awake name, built the same way as the
/// audio-playing name above: the container folder, from
/// LC_DATA_UUID with HOME only as the fallback.
static const char *LCGuestKeepScreenAwakeName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_KEEP_SCREEN_AWAKE_NOTIFICATION_PREFIX,
                 folder.UTF8String);
    });
    return name;
}

static NSObject *LCGuestPauseLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

/// Held by a maximized edge gesture or commit, as the host last
/// said, in either tier: the lifecycle half of the hold
/// (synthetic resign/become-active, commit retirement, the
/// become-active sync). Read by the player hooks on whatever
/// thread the app plays from, so every access is under the
/// lock.
static BOOL LCGuestBackgroundHeld = NO;
/// Held and not audio-allowed: the forcing half (player pause,
/// play blocking, session deactivation, owed resume). The
/// audio tier is Held without Forced. Invariant: Forced
/// implies Held; both are only ever set together, under the
/// same lock, from one masked decode of the host's state, so
/// tier, held and inactive can never be read out of sync.
static BOOL LCGuestBackgroundForced = NO;
/// The stand-down ladder's rungs as last applied: downgraded
/// (priority lowered, memory warning taken) and suspended
/// (threads frozen, watcher aside). Both imply Held, both are
/// set from the same masked decode under the same lock, and
/// the clear takes both back in the one word.
static BOOL LCGuestBackgroundDowngraded = NO;
static BOOL LCGuestBackgroundSuspended = NO;
/// The process priority standing before the downgrade lowered
/// it, and whether that lowering is ours to undo. Read and
/// written under the pause lock on the apply side; the watcher
/// thread restores from its own copies below, in pure C, while
/// every other thread stands frozen.
static int LCGuestSavedPriority = 0;
static BOOL LCGuestPriorityLowered = NO;
/// The clear landed before this app became fully active (or the
/// post-handler play is queued): the resume is still owed.
static BOOL LCGuestResumePending = NO;
/// One resume/recheck block is already queued on the main queue,
/// so a second word (the synthetic become's own notification,
/// the scene and app activations both arriving) cannot queue a
/// second play. Main queue only, like the resume itself.
static BOOL LCGuestResumeScheduled = NO;
/// The audio session was deactivated by the hold, and the
/// category it stood in then (whether reactivating is ours).
static BOOL LCGuestAudioDeactivated = NO;
static NSString *LCGuestAudioCategory = nil;
/// A reactivation attempt already failed once: the retry
/// attempts again even where the first attempt's reason
/// (players resuming) no longer stands, instead of the
/// solo-ambient skip discharging a debt that was tried and
/// refused. Cleared with the debt, and by a fresh
/// deactivation, which is a new debt.
static BOOL LCGuestAudioReactivationFailed = NO;
/// The registration token, kept so the standing state can be
/// read back synchronously, not only when a post is delivered
/// (the become-active sync, and a stop hook asking whether
/// the host has already posted its clear). Written at
/// registration and read on whatever thread a player hook
/// runs on, so every access is under the pause lock, through
/// the accessor below; a zero only loses the clear-posted
/// word and every other rule still stands.
static int LCGuestBackgroundStateToken = 0;
static int LCGuestBackgroundStateTokenValue(void) {
    @synchronized (LCGuestPauseLock()) {
        return LCGuestBackgroundStateToken;
    }
}

/// Every player seen playing, and the ones the hold paused (or
/// refused to start), with the rate each was playing at. Weak:
/// a player the app let go is nobody's to resume.
static NSHashTable *LCGuestPlayersSeen(void) {
    static NSHashTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ players = [NSHashTable weakObjectsHashTable]; });
    return players;
}
/// Players the app last asked to play, with that rate, until the
/// app itself stops one while fully active or audio-held --
/// pause or setRate:0, a user pause (the remote one included),
/// honoured. A pause taken while forced-held or
/// resigning/backgrounding keeps the entry,
/// because that pause is the lifecycle's, not the user's, and a
/// hold signal that lands after it must still know this player
/// was playing when the window was taken away. Without it the
/// hold only remembered players still turning at its own
/// instant; one the app had already paused on resigning active
/// (the real-deactivation door, signal a beat behind) was
/// nobody's to resume, and reopening stood paused for good.
static NSMapTable *LCGuestPlayersWanted(void) {
    static NSMapTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSMapTable weakToStrongObjectsMapTable];
    });
    return players;
}
static NSMapTable *LCGuestPlayersPausedByHold(void) {
    static NSMapTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSMapTable weakToStrongObjectsMapTable];
    });
    return players;
}
/// Where a scheduled AVAudioPlayer stood when a forced hold
/// stopped it to cancel its not-yet-due playAtTime: schedule
/// (pause is not documented to cancel one; stop is, and stop
/// alone would lose the position). Restored before the owed
/// resume plays it; cleared by an honoured stop, an end, or
/// the app starting the player itself. Weak keys, like owed.
static NSMapTable *LCGuestPlayersPausedPositions(void) {
    static NSMapTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSMapTable weakToStrongObjectsMapTable];
    });
    return players;
}
/// When a confirmed playAtTime: schedule is due, in system
/// uptime. The turning set alone cannot tell a schedule still
/// ahead of its device time from one whose instant passed
/// while the player was interrupted or played to its end;
/// the deadline can, and both the app's own pause and the
/// forced commit read it before deciding a not-yet-playing
/// AVAudioPlayer is still a schedule to cancel. Weak keys.
static NSMapTable *LCGuestPlayersScheduledDeadlines(void) {
    static NSMapTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSMapTable weakToStrongObjectsMapTable];
    });
    return players;
}
/// AVPlayers whose last ask was reverse turning, with no
/// stop door since. A reverse player that reaches the start
/// stops with no pause and no item-end word the hooks hear;
/// still standing here, not turning and with nothing owed,
/// at the next hold or publish, is that natural stop, and
/// wanted clears with it instead of fabricating a forward
/// resume. Any stop note takes the player out first, so a
/// lifecycle pause of a reverse player is never read as the
/// natural stop. Weak, like Turning.
static NSHashTable *LCGuestPlayersReverseWanted(void) {
    static NSHashTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSHashTable weakObjectsHashTable];
    });
    return players;
}
/// The end-check generation, bumped by every play ask --
/// blocked ones included -- and by every honoured stop, not
/// only by scheduling a check: a check armed by an earlier
/// play must never land on a later ask's owed entry or on a
/// player the app has since stopped and restarted.
static char LCGuestAudioPlayerEndCheckKey;
static void LCGuestBumpAudioPlayerEndCheckGeneration(id player) {
    @synchronized (LCGuestPauseLock()) {
        NSUInteger generation = [objc_getAssociatedObject(
            player, &LCGuestAudioPlayerEndCheckKey)
            unsignedIntegerValue] + 1;
        objc_setAssociatedObject(player, &LCGuestAudioPlayerEndCheckKey,
                                 @(generation),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
static void LCGuestResumeFromBackgroundHold(void);
static void LCGuestRetrySessionDebtBeforePlay(void);
/// Players currently turning -- asked to play and not since
/// stopped, paused by a forced hold, or ended -- for the
/// guest-audio-playing publish below. Weak, like Seen, and
/// under the same lock: the hooks update it on whatever
/// thread the app plays from. Waiting to play counts as
/// turning; the publish is about sound the host should
/// expect, not samples already out.
static NSHashTable *LCGuestPlayersTurning(void) {
    static NSHashTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ players = [NSHashTable weakObjectsHashTable]; });
    return players;
}
/// The audio-playing registration and last word published,
/// under LCGuestPauseLock. The last word starts at no word at
/// all, so the first publish -- the install's reset -- always
/// posts, and a 1 a previous run of this container left
/// standing never claims sound before this run has made any.
static int LCGuestAudioPlayingToken = 0;
static BOOL LCGuestAudioPlayingRegistered = NO;
static uint64_t LCGuestAudioPlayingPublished = UINT64_MAX;

/// The keep-screen-awake registration and last word published,
/// under LCGuestPauseLock, the audio-playing pattern. The last
/// word starts at no word at all, so the install's reset to 0
/// always posts, and a 1 a previous run of this container left
/// standing never keeps the screen awake before this run has
/// asked for anything.
static int LCGuestKeepScreenAwakeToken = 0;
static BOOL LCGuestKeepScreenAwakeRegistered = NO;
static uint64_t LCGuestKeepScreenAwakePublished = UINT64_MAX;

static void LCGuestPublishGuestAudioPlaying(void);

/// A player let go while turning sends no stop through the
/// hooks, and the weak turning set alone never re-publishes:
/// the host would be told sound is playing for good and the
/// cap would exempt a silent guest forever. So every player
/// seen playing carries this sentinel as an associated
/// object; it holds no reference back (that would keep the
/// player alive), and its own death -- which is the player's
/// death, associated objects going with it -- re-publishes
/// from the set as it then stands, the dead player's weak
/// entry already zeroed out of it.
@interface LCGuestPlayerLifetimeSentinel : NSObject
@end
@implementation LCGuestPlayerLifetimeSentinel
- (void)dealloc {
    LCGuestPublishGuestAudioPlaying();
}
@end

static char LCGuestPlayerSentinelKey;
static void LCGuestWatchPlayerLifetime(id player) {
    @synchronized (LCGuestPauseLock()) {
        if (!objc_getAssociatedObject(player, &LCGuestPlayerSentinelKey)) {
            objc_setAssociatedObject(player, &LCGuestPlayerSentinelKey,
                                     [LCGuestPlayerLifetimeSentinel new],
                                     OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
}

/// The two player kinds the hooks stand on, told apart by
/// class so no state read ever asks one kind for the other's
/// words (an AVAudioPlayer has no timeControlStatus, and
/// KVC for it would throw). Looked up by name: nothing here
/// links AVFoundation into a guest that does not use it.
static BOOL LCGuestPlayerIsAudioPlayer(id player) {
    Class audioPlayerClass = NSClassFromString(@"AVAudioPlayer");
    return audioPlayerClass && [player isKindOfClass:audioPlayerClass];
}
static float LCGuestPlayerRate(id player) {
    if (![player respondsToSelector:@selector(rate)]) return 0;
    return ((float (*)(id, SEL))objc_msgSend)(player, @selector(rate));
}
/// Turning, in each kind's own words: an AVAudioPlayer
/// playing, an AVPlayer at a rate or waiting to play
/// (timeControlStatus 1) -- waiting counts, as the publish
/// below has always said.
static BOOL LCGuestPlayerIsTurning(id player) {
    if (LCGuestPlayerIsAudioPlayer(player)) {
        return [player respondsToSelector:@selector(isPlaying)]
            && ((BOOL (*)(id, SEL))objc_msgSend)(player, @selector(isPlaying));
    }
    float rate = LCGuestPlayerRate(player);
    if (isfinite(rate) && rate != 0) return YES;
    if (![player respondsToSelector:@selector(timeControlStatus)]) return NO;
    NSInteger status = ((NSInteger (*)(id, SEL))objc_msgSend)(
        player, @selector(timeControlStatus));
    return status == 1 || status == 2;
}

/// Publish the turning truth: 1 while any hooked player is
/// turning, 0 when none is, set as the notification's state
/// and posted only on change, so the host can read it
/// synchronously and also hear it move. Recomputed from the
/// set under the lock at publish time, never from a snapshot
/// taken earlier, so play/stop notes racing on two threads
/// cannot post a stale word over a newer one: whichever
/// publish runs last reads the set as it then stands, and an
/// unchanged word posts nothing. notify_set_state/post are
/// thread-safe; the log line goes out after the lock, so a
/// player hook never waits on the log file. Hooked players
/// only -- custom and web-view players are invisible here,
/// as the section header says. An AVPlayer entry that no
/// longer turns (it ended with no pause the hooks saw) is
/// pruned at the read, so the word never claims it; an
/// AVAudioPlayer entry stands until its stop, its expected
/// end or its death says otherwise, because a play scheduled
/// for a future device time is not playing yet and is still
/// the host's sound to expect.
static void LCGuestPublishGuestAudioPlaying(void) {
    uint64_t state;
    @synchronized (LCGuestPauseLock()) {
        for (id player in LCGuestPlayersTurning().allObjects) {
            if (!LCGuestPlayerIsAudioPlayer(player)
                    && !LCGuestPlayerIsTurning(player)) {
                [LCGuestPlayersTurning() removeObject:player];
                // A reverse player still standing here, not
                // turning and with nothing owed, reached the
                // start on its own: wanted clears with the
                // turning entry, or a later hold would
                // fabricate a forward resume for it.
                if ([LCGuestPlayersReverseWanted()
                        containsObject:player]
                        && ![LCGuestPlayersPausedByHold()
                                objectForKey:player]) {
                    [LCGuestPlayersReverseWanted()
                        removeObject:player];
                    [LCGuestPlayersWanted()
                        removeObjectForKey:player];
                }
            }
        }
        // State 2: nothing turning, but an audio-tier hold
        // stands over a wanted or hold-paused player -- the
        // paused video the Control Center can restart, which
        // only a live guest can answer. The suspend rung reads
        // it as an exemption; the cap reads 1 alone, sound
        // actually made. A forced hold publishes no 2: its
        // session is deactivated and no remote play is owed.
        BOOL remoteResumable = LCGuestBackgroundHeld
            && !LCGuestBackgroundForced
            && (LCGuestPlayersWanted().count > 0
                || LCGuestPlayersPausedByHold().count > 0);
        state = LCGuestPlayersTurning().allObjects.count > 0 ? 1
            : remoteResumable ? 2 : 0;
        if (!LCGuestAudioPlayingRegistered) {
            int token = 0;
            if (notify_register_check(LCGuestAudioPlayingName(), &token)
                    != NOTIFY_STATUS_OK) {
                return;
            }
            LCGuestAudioPlayingToken = token;
            LCGuestAudioPlayingRegistered = YES;
        }
        if (state == LCGuestAudioPlayingPublished) return;
        LCGuestAudioPlayingPublished = state;
        notify_set_state(LCGuestAudioPlayingToken, state);
        notify_post(LCGuestAudioPlayingName());
    }
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest publish audioPlaying=%llu name=%s",
        state, LCGuestAudioPlayingName()]);
}

/// Publish the app's screen-awake ask: 1 while it has
/// idleTimerDisabled set, 0 while it does not, set as the
/// notification's state and posted only on change, so the host
/// can read it standing and also hear it move. The ask is the
/// app's own word, taken from its setter (see
/// hook_setIdleTimerDisabled: below) -- nothing here guesses
/// from playback, so music alone never claims the screen and a
/// navigation or reading app's ask counts exactly as a video
/// player's does. Registration or set-state failure records
/// nothing as published, so the next setter -- even one asking
/// for the same value -- retries instead of the word standing
/// stale for the run, and the become-active republish in the
/// constructor retries it from the app's own current value
/// even where no next setter comes (a failed install reset
/// included). notify_set_state/post are thread-safe
/// and the registration and last word sit under the lock; the
/// log line goes out after it, one per change.
static void LCGuestPublishKeepScreenAwake(BOOL awake) {
    uint64_t state = awake ? 1 : 0;
    @synchronized (LCGuestPauseLock()) {
        if (!LCGuestKeepScreenAwakeRegistered) {
            int token = 0;
            if (notify_register_check(LCGuestKeepScreenAwakeName(),
                                      &token)
                    != NOTIFY_STATUS_OK) {
                return;
            }
            LCGuestKeepScreenAwakeToken = token;
            LCGuestKeepScreenAwakeRegistered = YES;
        }
        if (state == LCGuestKeepScreenAwakePublished) return;
        if (notify_set_state(LCGuestKeepScreenAwakeToken, state)
                != NOTIFY_STATUS_OK) {
            return;
        }
        LCGuestKeepScreenAwakePublished = state;
        notify_post(LCGuestKeepScreenAwakeName());
    }
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest publish keepScreenAwake=%llu name=%s",
        state, LCGuestKeepScreenAwakeName()]);
}

/// A player played to its end: not turning, not wanted, and
/// nothing owed -- a natural finish is the app's own last
/// word, and a wanted entry left standing would let a later
/// forced hold fabricate an owed resume and restart a player
/// the app had already finished with (or chosen not to
/// resume). The publish settles the audio-playing word.
static void LCGuestNotePlayerEnded(id player) {
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersTurning() removeObject:player];
        [LCGuestPlayersWanted() removeObjectForKey:player];
        [LCGuestPlayersPausedByHold() removeObjectForKey:player];
        [LCGuestPlayersPausedPositions() removeObjectForKey:player];
        [LCGuestPlayersScheduledDeadlines()
            removeObjectForKey:player];
        [LCGuestPlayersReverseWanted() removeObject:player];
    }
    LCGuestBumpAudioPlayerEndCheckGeneration(player);
    LCGuestPublishGuestAudioPlaying();
}

/// An AVAudioPlayer sends no end word this side can hear
/// without taking its delegate over, so a confirmed play
/// arms one check at the expected end instead: remaining
/// time over the loops still to run, at the standing rate
/// where rate is enabled, plus any future start the play
/// was scheduled for. An infinite loop arms to the end of
/// the current pass instead of never: still turning there,
/// it re-arms for the next pass; not turning, its turning
/// entry drops and the publish settles. One timer per play,
/// holding the player weakly -- it neither polls nor keeps
/// the player alive, and a newer play supersedes an older
/// check by generation. A wait past a day is clamped to a
/// day and re-armed from the player's then-standing state,
/// so a huge loop count or a far-future schedule cannot
/// overflow the timer or be mistaken for an end a day in.
/// At the check, a player still playing (seeked, slowed,
/// looped past the estimate) re-arms; one still under a
/// forced hold or a pending resume was paused by the
/// lifecycle, not ended, and its wanted and owed entries
/// stand for the resume -- unless it is standing at its
/// natural end, which is ended whole even then, or the
/// resume would restart a finished player (an audio-held
/// player ending in the background is ended whole either
/// way, or its exemption would stand silent for good); one
/// stopped short of its end (an interruption) drops only
/// its turning entry; one at its end is ended, whole.
static void LCGuestScheduleAudioPlayerEndCheck(id player,
                                               NSTimeInterval startDelay) {
    if (![player respondsToSelector:@selector(duration)]
            || ![player respondsToSelector:@selector(currentTime)]) {
        return;
    }
    double duration = ((double (*)(id, SEL))objc_msgSend)(
        player, @selector(duration));
    double current = ((double (*)(id, SEL))objc_msgSend)(
        player, @selector(currentTime));
    if (!isfinite(duration) || !isfinite(current) || duration <= 0) return;
    NSInteger loops = [player respondsToSelector:@selector(numberOfLoops)]
        ? ((NSInteger (*)(id, SEL))objc_msgSend)(player, @selector(numberOfLoops))
        : 0;
    // Infinite loops: the current pass only. The check at
    // its end re-arms while the player still turns.
    double remaining = MAX(0, duration - current)
        + (loops > 0 ? loops * duration : 0);
    BOOL enableRate = [player respondsToSelector:@selector(enableRate)]
        && ((BOOL (*)(id, SEL))objc_msgSend)(player, @selector(enableRate));
    float rate = LCGuestPlayerRate(player);
    // Rate only bends the clock where the player enabled it;
    // a rate standing on a player that never did is not the
    // speed it is playing at.
    if (enableRate && isfinite(rate) && rate > 0) remaining /= rate;
    if (!isfinite(startDelay) || startDelay < 0) startDelay = 0;
    double totalDelay = startDelay + remaining + 0.25;
    const double day = 24 * 60 * 60;
    BOOL clamped = !isfinite(totalDelay) || totalDelay > day;
    double wait = clamped ? day : totalDelay;
    NSUInteger generation;
    @synchronized (LCGuestPauseLock()) {
        generation = [objc_getAssociatedObject(
            player, &LCGuestAudioPlayerEndCheckKey) unsignedIntegerValue] + 1;
        objc_setAssociatedObject(player, &LCGuestAudioPlayerEndCheckKey,
                                 @(generation),
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    __weak id weakPlayer = player;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(wait * NSEC_PER_SEC)),
                   dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        id player = weakPlayer;
        if (!player) return;
        @synchronized (LCGuestPauseLock()) {
            if ([objc_getAssociatedObject(
                    player, &LCGuestAudioPlayerEndCheckKey)
                    unsignedIntegerValue] != generation) {
                return;
            }
        }
        if (clamped) {
            // The estimate has not run out; this wake is only
            // the clamp. Re-arm from where the player stands
            // now while anything still expects sound from it
            // -- turning, scheduled in the turning set, wanted
            // or owed. A player the app stopped meanwhile has
            // none of those and is left alone.
            BOOL expected;
            @synchronized (LCGuestPauseLock()) {
                expected = [LCGuestPlayersTurning() containsObject:player]
                    || [LCGuestPlayersWanted() objectForKey:player] != nil
                    || [LCGuestPlayersPausedByHold()
                           objectForKey:player] != nil;
            }
            if (expected || LCGuestPlayerIsTurning(player)) {
                LCGuestScheduleAudioPlayerEndCheck(
                    player, MAX(0, startDelay - day));
            }
            return;
        }
        if (LCGuestPlayerIsTurning(player)) {
            LCGuestScheduleAudioPlayerEndCheck(player, 0);
            return;
        }
        double duration = ((double (*)(id, SEL))objc_msgSend)(
            player, @selector(duration));
        double current = ((double (*)(id, SEL))objc_msgSend)(
            player, @selector(currentTime));
        NSInteger loops = [player respondsToSelector:@selector(numberOfLoops)]
            ? ((NSInteger (*)(id, SEL))objc_msgSend)(
                  player, @selector(numberOfLoops))
            : 0;
        // An infinite loop has no natural end to stand at:
        // not turning at a pass boundary is a stop or a
        // pause, never a finish.
        BOOL naturalEnd = loops >= 0 && isfinite(duration)
            && isfinite(current) && duration > 0
            && current >= duration - 0.25;
        BOOL forced, resumePending;
        @synchronized (LCGuestPauseLock()) {
            forced = LCGuestBackgroundForced;
            resumePending = LCGuestResumePending;
        }
        if (forced || resumePending) {
            if (naturalEnd) LCGuestNotePlayerEnded(player);
            return;
        }
        if (naturalEnd) {
            LCGuestNotePlayerEnded(player);
        } else {
            @synchronized (LCGuestPauseLock()) {
                [LCGuestPlayersTurning() removeObject:player];
            }
            LCGuestPublishGuestAudioPlaying();
        }
    });
}

/// A player that plays to its end sends no pause through the
/// hooks, and its turning entry would stand -- the host told
/// sound is playing for good. Its item's end notification is
/// the word instead: looked up by name, nothing links
/// AVFoundation for it, and delivered on whatever thread the
/// item ends on, which the lock and the publish both allow.
/// Installed once, with the hold itself.
static void LCGuestInstallAudioPlayingEndObserver(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        [NSNotificationCenter.defaultCenter
            addObserverForName:@"AVPlayerItemDidPlayToEndTimeNotification"
                        object:nil
                         queue:nil
                    usingBlock:^(NSNotification *note) {
                        id item = note.object;
                        NSArray *seen;
                        @synchronized (LCGuestPauseLock()) {
                            seen = LCGuestPlayersSeen().allObjects;
                        }
                        for (id player in seen) {
                            if (LCGuestPlayerIsAudioPlayer(player)
                                    || ![player respondsToSelector:
                                            @selector(currentItem)]) {
                                continue;
                            }
                            id current = ((id (*)(id, SEL))objc_msgSend)(
                                player, @selector(currentItem));
                            if (current != item) continue;
                            if (LCGuestPlayerIsTurning(player)) {
                                // A looper or queue player whose
                                // item ended under it and which is
                                // already turning on the next
                                // pass: not ended, and wanted and
                                // owed stand. It stands as turning
                                // for the publish, which prunes
                                // only entries no longer turning.
                                @synchronized (LCGuestPauseLock()) {
                                    [LCGuestPlayersTurning()
                                        addObject:player];
                                }
                                LCGuestWatchPlayerLifetime(player);
                                LCGuestPublishGuestAudioPlaying();
                            } else {
                                LCGuestNotePlayerEnded(player);
                            }
                        }
                    }];
    });
}

static BOOL LCGuestIsBackgroundHeld(void) {
    @synchronized (LCGuestPauseLock()) {
        return LCGuestBackgroundHeld;
    }
}

static BOOL LCGuestIsBackgroundForced(void) {
    @synchronized (LCGuestPauseLock()) {
        return LCGuestBackgroundForced;
    }
}

/// Fully active, strictly: the app active, a scene foreground-
/// active, and no scene foreground-inactive. Background and
/// unattached scenes say nothing either way -- counting them
/// against it (the old pause test) meant a second, background
/// scene made every user pause look like a lifecycle pause, so
/// wanted was never cleared and a later hold resurrected a
/// player the user had stopped. A resign handler runs with its
/// scene already foreground-inactive, so it still fails this,
/// as it must. No scenes at all (a classic app-delegate guest):
/// the application state is the only word there is.
static BOOL LCGuestIsFullyActive(void) {
    if (UIApplication.sharedApplication.applicationState
            != UIApplicationStateActive) {
        return NO;
    }
    BOOL anyScene = NO;
    BOOL anyForegroundActive = NO;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        anyScene = YES;
        if (scene.activationState
                == UISceneActivationStateForegroundInactive) {
            return NO;
        }
        if (scene.activationState
                == UISceneActivationStateForegroundActive) {
            anyForegroundActive = YES;
        }
    }
    return anyForegroundActive || !anyScene;
}

/// Whether the host has already posted its clear, read off
/// the standing state rather than the applied flags: on a
/// reopen the clear and the become-active delivery race, and
/// a handler that stops a player in that window -- clear
/// posted, this side still reading held or forced -- is the
/// app's own choice on the way back, not the lifecycle's.
/// No registration to read is no word, and the flags decide.
static BOOL LCGuestClearPosted(void) {
    int token = LCGuestBackgroundStateTokenValue();
    if (token == 0) return NO;
    uint64_t state = LC_GUEST_BACKGROUND_STATE_FOREGROUND;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return NO;
    return lc_guest_background_base_state(state)
        == LC_GUEST_BACKGROUND_STATE_FOREGROUND;
}

/// The app stopped a player itself (pause, setRate:0, an
/// AVAudioPlayer stop). The player is not turning either
/// way, so the audio-playing publish drops it first,
/// whatever the stop then means. Honoured as the user's own
/// stop while fully active; while audio-held where the
/// player was actually turning -- inactive or committed,
/// there is no owed resume to protect in that tier, so the
/// stop is the user's (the remote pause) or the app's own
/// lifecycle choice (pausing itself in its synthetic-resign
/// handler), and wanted and any stale owed entry are
/// cleared, or a later forced hold would resurrect it. An
/// idempotent pause of a player already still while
/// audio-held clears nothing: after a tier flip the resign
/// handler pauses what the forced phase already stopped,
/// and reading that as a remote pause used to clear the
/// owed resume for good. An explicit AVAudioPlayer stop is
/// honoured turning or not -- it resets the player, which
/// no idempotent pause does. Under a forced hold, or while
/// resigning/backgrounding with no hold standing, the stop
/// is the lifecycle's -- wanted and the hold's memory both
/// stand, so the hold still knows this player was playing
/// when the window was taken away -- unless the host has
/// already posted its clear or a resume is pending: then a
/// become-active handler stopping the player on the way
/// back is honoured at once, and the resume re-reads the
/// owed set before each play besides. Held, forced, resume
/// pending, was-turning and the clear-posted word are read
/// in one lock hold, so a tier flip cannot split the truth
/// table.
static void LCGuestNotePlayerStoppedExplicit(id player, BOOL explicitStop) {
    BOOL held, forced, resumePending, wasTurning, clearPosted;
    @synchronized (LCGuestPauseLock()) {
        held = LCGuestBackgroundHeld;
        forced = LCGuestBackgroundForced;
        resumePending = LCGuestResumePending;
        // Turning in the set, or turning in its own words
        // before the original stop runs: a player already
        // turning before the hooks landed, or one whose set
        // entry an earlier publish pruned, is still a player
        // this stop actually stopped. A scheduled
        // AVAudioPlayer is the set's word alone -- not
        // playing yet, and still turning for this truth
        // table.
        wasTurning = [LCGuestPlayersTurning() containsObject:player]
            || LCGuestPlayerIsTurning(player);
        // Read inside this same lock hold, before the
        // publish below: the clear-posted word and the flags
        // it is weighed against are one reading, and a clear
        // landing between them cannot split the truth table.
        clearPosted = LCGuestClearPosted();
        [LCGuestPlayersTurning() removeObject:player];
        // A stop door was used: whatever this stop means in
        // the truth table below, it is not a reverse player
        // reaching the start on its own, so the natural-stop
        // reading is taken away before it can be misread.
        [LCGuestPlayersReverseWanted() removeObject:player];
    }
    LCGuestPublishGuestAudioPlaying();
    if (forced && !clearPosted) return;
    if (held && !forced && !wasTurning && !explicitStop
            && !clearPosted) {
        return;
    }
    // A standing foreground state with no hold applied and
    // no resume pending is just the ordinary foreground, not
    // a clear racing a handler: a resign pause there is the
    // lifecycle's and wanted stands. The clear-posted word
    // only speaks while a hold still stands applied above.
    if (!held && !resumePending && !LCGuestIsFullyActive()) {
        return;
    }
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersWanted() removeObjectForKey:player];
        [LCGuestPlayersPausedByHold() removeObjectForKey:player];
        [LCGuestPlayersPausedPositions() removeObjectForKey:player];
        [LCGuestPlayersScheduledDeadlines()
            removeObjectForKey:player];
    }
    // Honoured: any end check an earlier play armed is
    // superseded, so it cannot land on a later restart.
    LCGuestBumpAudioPlayerEndCheckGeneration(player);
}
static void LCGuestNotePlayerStopped(id player) {
    LCGuestNotePlayerStoppedExplicit(player, NO);
}

/// The app paused an AVAudioPlayer whose playAtTime:
/// schedule still stands ahead of its deadline. Pause is
/// not documented to cancel that schedule, so the pause
/// would leave it to sound at its device time under a
/// publish already saying nothing is turning. The schedule
/// is cancelled the documented way instead: position saved,
/// stop sent before the original pause, saved position
/// stored after the stop hook has had its truth-table say
/// (an honoured stop clears wanted, owed and any older
/// saved position; this pause's own position is what the
/// app's next play restores). Under a forced hold or a
/// lifecycle pause the stop hook keeps wanted and owed
/// standing, and the resume restores the same position.
/// Turning is removed and published by the stop hook, so
/// publish and wanted stay consistent with the schedule
/// actually being gone. NO where no schedule stands ahead:
/// a deadline already passed is an interruption or an
/// end, and the ordinary pause path owns it.
static BOOL LCGuestCancelScheduledAudioPlayerForPause(id player) {
    if (!LCGuestPlayerIsAudioPlayer(player)
            || LCGuestPlayerIsTurning(player)
            || ![player respondsToSelector:@selector(stop)]) {
        return NO;
    }
    NSNumber *deadline;
    @synchronized (LCGuestPauseLock()) {
        deadline = [LCGuestPlayersScheduledDeadlines()
                       objectForKey:player];
    }
    if (!deadline
            || deadline.doubleValue
                <= NSProcessInfo.processInfo.systemUptime) {
        return NO;
    }
    double position = -1;
    if ([player respondsToSelector:@selector(currentTime)]) {
        position = ((double (*)(id, SEL))objc_msgSend)(
            player, @selector(currentTime));
    }
    ((void (*)(id, SEL))objc_msgSend)(player, @selector(stop));
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersScheduledDeadlines()
            removeObjectForKey:player];
        if (isfinite(position) && position >= 0) {
            [LCGuestPlayersPausedPositions()
                setObject:@(position) forKey:player];
        }
    }
    return YES;
}

/// A player asked to play at `rate`: remembered either way,
/// and held instead of started only while a forced hold
/// stands. Seen and wanted are recorded in both tiers, so a
/// flip to forced later -- or in the same hold -- still knows
/// this player was playing, and its lifetime is watched from
/// here so a death while turning re-publishes. Nothing is
/// discharged or marked turning yet: the play has only been
/// asked for, and an audio-held remote play that then fails
/// to start must not discharge the owed resume an earlier
/// forced phase left, or that player stays stopped for good.
/// The hook confirms the start after the original method
/// answers (`LCGuestConfirmPlayerStarted`). A blocked play
/// changes no turning entry: it started nothing, and a
/// player somehow already turning under a forced hold is
/// still turning.
static BOOL LCGuestNotePlayerWantsToPlay(id player, float rate) {
    BOOL blocked;
    // A negative rate turns the player in reverse: held under
    // a forced hold exactly as a positive one is, or
    // setRate:-1 would sound (and scrub) on the desktop. The
    // wanted and owed entries only ever carry a forward
    // rate: a reverse ask keeps a forward rate already
    // standing, and where none stands records its magnitude,
    // so the clear's resume plays forward, never in reverse.
    float forwardRate = isfinite(rate) ? fabsf(rate) : 0;
    // Every ask supersedes an earlier play's end check,
    // blocked asks included: the check armed for the last
    // start must not land on this ask's owed entry.
    LCGuestBumpAudioPlayerEndCheckGeneration(player);
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersSeen() addObject:player];
        if (isfinite(rate) && rate < 0) {
            [LCGuestPlayersReverseWanted() addObject:player];
        } else if (isfinite(rate) && rate > 0) {
            [LCGuestPlayersReverseWanted() removeObject:player];
        }
        if (forwardRate > 0
                && (rate > 0
                    || ![LCGuestPlayersWanted() objectForKey:player])) {
            [LCGuestPlayersWanted() setObject:@(forwardRate)
                                        forKey:player];
        }
        blocked = LCGuestBackgroundForced;
        if (blocked && forwardRate > 0
                && (rate > 0
                    || ![LCGuestPlayersPausedByHold()
                            objectForKey:player])) {
            [LCGuestPlayersPausedByHold() setObject:@(forwardRate)
                                              forKey:player];
        }
    }
    LCGuestWatchPlayerLifetime(player);
    return blocked;
}

/// The original play answered and the player is actually
/// starting -- turning in its own words, or an AVAudioPlayer
/// play that returned YES for a scheduled start. Only now
/// does it stand as turning, and only now does an audio-held
/// play discharge any stale owed-resume entry an earlier
/// forced hold left, or the clear's deferred resume would
/// resurrect it after it had ended naturally.
static void LCGuestConfirmPlayerStarted(id player,
                                        NSTimeInterval scheduledDelay) {
    BOOL turning = LCGuestPlayerIsTurning(player);
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersTurning() addObject:player];
        // A scheduled start records its deadline here, at
        // confirm: until that instant a not-yet-playing
        // player is a schedule to cancel; past it, it is an
        // interruption or an end, and neither pause door may
        // read it as a schedule again. An immediate start
        // clears any deadline an earlier schedule left.
        if (scheduledDelay > 0 && isfinite(scheduledDelay)) {
            [LCGuestPlayersScheduledDeadlines()
                setObject:@(NSProcessInfo.processInfo.systemUptime
                            + scheduledDelay)
                   forKey:player];
        } else {
            [LCGuestPlayersScheduledDeadlines()
                removeObjectForKey:player];
        }
        // A saved position clears only once the player is
        // truly turning. A scheduled start answers YES
        // before it sounds; clearing there would lose the
        // position if the schedule is then cancelled, and
        // the play doors restore it before the original
        // only while the player is still not playing, so a
        // position standing over a playing player is never
        // rewound into it.
        if (turning) {
            [LCGuestPlayersPausedPositions()
                removeObjectForKey:player];
        }
        if (LCGuestBackgroundHeld && !LCGuestBackgroundForced) {
            [LCGuestPlayersPausedByHold() removeObjectForKey:player];
        }
    }
    LCGuestPublishGuestAudioPlaying();
}

/// A saved position goes back before the original play,
/// while the player is still not playing. Where the
/// player's own currentTime has moved since the stop that
/// saved it -- the app seeked while paused -- the seek is
/// the app's word and the saved position is not restored
/// over it; it clears at confirm, once truly turning. A
/// failed or blocked play keeps the entry: nothing here
/// clears it.
static void LCGuestRestoreSavedPositionBeforePlay(id player) {
    if (!LCGuestPlayerIsAudioPlayer(player)
            || LCGuestPlayerIsTurning(player)) {
        return;
    }
    NSNumber *saved;
    @synchronized (LCGuestPauseLock()) {
        saved = [LCGuestPlayersPausedPositions()
                    objectForKey:player];
    }
    if (!saved
            || ![player respondsToSelector:@selector(currentTime)]
            || ![player respondsToSelector:
                    @selector(setCurrentTime:)]) {
        return;
    }
    double current = ((double (*)(id, SEL))objc_msgSend)(
        player, @selector(currentTime));
    if (!isfinite(current)) return;
    // Stop resets the position to the start (or leaves it
    // where it stood); either standing is the saved
    // position's own. Anything else is a seek.
    if (current > 0.25
            && fabs(current - saved.doubleValue) > 0.25) {
        return;
    }
    ((void (*)(id, SEL, double))objc_msgSend)(
        player, @selector(setCurrentTime:), saved.doubleValue);
}

/// A play that did not take -- an AVAudioPlayer answering
/// NO, an AVPlayer still not turning after the original --
/// started nothing: the wanted entry the ask recorded is
/// taken back where nothing is owed, or a later forced
/// hold would fabricate an owed resume for a player that
/// never sounded. An owed entry standing -- the resume's
/// own play failing, a blocked play's memory -- keeps
/// wanted with it: that resume is still owed. Where a
/// failed session reactivation debt stands, the failure
/// itself becomes owed, below.
static void LCGuestNotePlayerPlayFailed(id player, float rate) {
    BOOL retryDebt = NO;
    @synchronized (LCGuestPauseLock()) {
        if (LCGuestAudioDeactivated
                && LCGuestAudioReactivationFailed
                && !LCGuestBackgroundForced) {
            // The session this side deactivated is the
            // likely reason the start did not take: the
            // ask stays owed, with the resume pending, so
            // the debt retry below -- or the next clear or
            // activation -- plays it once the session
            // lands, instead of wanted rolling back and
            // the player standing stopped for good.
            float forwardRate = isfinite(rate) && rate != 0
                ? fabsf(rate) : 1;
            [LCGuestPlayersWanted() setObject:@(forwardRate)
                                        forKey:player];
            if (![LCGuestPlayersPausedByHold()
                    objectForKey:player]) {
                [LCGuestPlayersPausedByHold()
                    setObject:@(forwardRate) forKey:player];
            }
            LCGuestResumePending = YES;
            retryDebt = YES;
        } else if (![LCGuestPlayersPausedByHold()
                       objectForKey:player]) {
            [LCGuestPlayersWanted() removeObjectForKey:player];
            [LCGuestPlayersReverseWanted() removeObject:player];
        }
    }
    if (retryDebt) LCGuestRetrySessionDebtBeforePlay();
}

static id LCGuestAudioSession(void) {
    Class sessionClass = NSClassFromString(@"AVAudioSession");
    if (!sessionClass || ![sessionClass respondsToSelector:@selector(sharedInstance)]) {
        return nil;
    }
    return ((id (*)(Class, SEL))objc_msgSend)(sessionClass, @selector(sharedInstance));
}

static BOOL LCGuestSetAudioSessionActive(id session, BOOL active, NSUInteger options) {
    if (!session || ![session respondsToSelector:@selector(setActive:withOptions:error:)]) {
        return NO;
    }
    NSError *error = nil;
    BOOL done = ((BOOL (*)(id, SEL, BOOL, NSUInteger, NSError **))objc_msgSend)(
        session, @selector(setActive:withOptions:error:), active, options, &error);
    if (!done) {
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest audio session setActive=%d failed: %@",
            active, error.localizedDescription ?: @"no error given"]);
    }
    return done;
}

/// A session deactivation debt whose reactivation already
/// failed once, retried at the next play ask -- before the
/// original play, so the start the app is asking for is not
/// refused by a session this side took -- and, where that
/// retry also fails, once more after a bounded delay, so a
/// session that refuses in the activation beat is not
/// asked in a loop and not left deactivated for good. A
/// landed retry discharges the debt and, where players
/// stand owed and no hold stands, runs the resume that
/// repays them. Never under a forced hold: there the
/// deactivation is the hold's own standing word.
static BOOL LCGuestSessionDebtRetryScheduled = NO;
static void LCGuestRetrySessionDebt(BOOL maySchedule) {
    @synchronized (LCGuestPauseLock()) {
        if (!LCGuestAudioDeactivated
                || !LCGuestAudioReactivationFailed
                || LCGuestBackgroundForced) {
            return;
        }
    }
    if (LCGuestSetAudioSessionActive(LCGuestAudioSession(),
                                     YES, 0)) {
        BOOL resumeOwed = NO;
        @synchronized (LCGuestPauseLock()) {
            if (!LCGuestBackgroundHeld
                    && !LCGuestBackgroundForced) {
                LCGuestAudioDeactivated = NO;
                LCGuestAudioCategory = nil;
                LCGuestAudioReactivationFailed = NO;
                resumeOwed =
                    LCGuestPlayersPausedByHold().count > 0;
                if (resumeOwed) LCGuestResumePending = YES;
            }
        }
        if (resumeOwed) LCGuestResumeFromBackgroundHold();
        return;
    }
    if (!maySchedule) return;
    @synchronized (LCGuestPauseLock()) {
        if (LCGuestSessionDebtRetryScheduled) return;
        LCGuestSessionDebtRetryScheduled = YES;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(1.0 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        @synchronized (LCGuestPauseLock()) {
            LCGuestSessionDebtRetryScheduled = NO;
        }
        LCGuestRetrySessionDebt(NO);
    });
}
static void LCGuestRetrySessionDebtBeforePlay(void) {
    LCGuestRetrySessionDebt(YES);
}

/// Players standing in a layer on screen, for one already playing
/// before the hooks landed (an autoplay the app started before
/// AVFoundation was hooked, a player view controller's own).
/// Main thread, at the commit only.
static void LCGuestCollectLayerPlayers(CALayer *layer, NSInteger depth) {
    if (!layer || depth > 40) return;
    if ([NSStringFromClass(layer.class) isEqualToString:@"AVPlayerLayer"]) {
        id player = [layer valueForKey:@"player"];
        if (player) {
            @synchronized (LCGuestPauseLock()) {
                [LCGuestPlayersSeen() addObject:player];
            }
            LCGuestWatchPlayerLifetime(player);
        }
    }
    for (CALayer *sublayer in layer.sublayers) {
        LCGuestCollectLayerPlayers(sublayer, depth + 1);
    }
}

/// The forced commit: every playing player paused and
/// remembered, then the audio session deactivated over
/// whatever else is sounding. The entry gate is the whole
/// audio tier here: not forced, no layer collect, no pause,
/// no session touch -- and gating the function, not its call
/// sites, is what makes every caller safe, the become-active
/// resync included, so an audio guest's handler restarting a
/// player during the delivery is never re-paused. Main thread
/// (the signal's dispatch queue).
static void LCGuestPauseForBackgroundHold(void) {
    if (!LCGuestIsBackgroundForced()) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            LCGuestCollectLayerPlayers(window.layer, 0);
        }
    }
    NSArray *seen;
    @synchronized (LCGuestPauseLock()) {
        seen = LCGuestPlayersSeen().allObjects;
    }
    NSUInteger paused = 0;
    for (id player in seen) {
        // Each kind in its own words: an AVAudioPlayer has no
        // timeControlStatus to ask, and its rate stands even
        // paused, so turning is isPlaying and the rate only
        // counts while it turns.
        BOOL audioPlayer = LCGuestPlayerIsAudioPlayer(player);
        BOOL turning = LCGuestPlayerIsTurning(player);
        float rate = audioPlayer
            ? (turning ? LCGuestPlayerRate(player) : 0)
            : LCGuestPlayerRate(player);
        // timeControlStatus: 0 paused, 1 waiting to play, 2 playing.
        NSInteger status = audioPlayer ? (turning ? 2 : 0)
            : ([player respondsToSelector:@selector(timeControlStatus)]
                ? ((NSInteger (*)(id, SEL))objc_msgSend)(
                      player, @selector(timeControlStatus))
                : 0);
        if (!isfinite(rate)) rate = 0;
        float wanted = 0;
        BOOL inTurningSet;
        BOOL reverseWanted;
        BOOL owedStanding;
        NSNumber *scheduledDeadline;
        @synchronized (LCGuestPauseLock()) {
            wanted = [[LCGuestPlayersWanted() objectForKey:player] floatValue];
            inTurningSet = [LCGuestPlayersTurning() containsObject:player];
            reverseWanted = [LCGuestPlayersReverseWanted()
                                containsObject:player];
            owedStanding = [LCGuestPlayersPausedByHold()
                               objectForKey:player] != nil;
            scheduledDeadline = [LCGuestPlayersScheduledDeadlines()
                                    objectForKey:player];
        }
        NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
        BOOL scheduleAhead = scheduledDeadline
            && scheduledDeadline.doubleValue > now;
        // A reverse player not turning, with no stop door
        // since its ask and nothing owed, reached the start
        // on its own. That is a natural stop, whole: no
        // owed entry is fabricated for it here.
        if (!audioPlayer && !turning && rate == 0 && status == 0
                && reverseWanted && !owedStanding) {
            LCGuestNotePlayerEnded(player);
            continue;
        }
        // A schedule whose deadline has passed and which
        // stands at its natural end already finished: ended
        // whole, never resurrected as owed. Past the
        // deadline short of the end is an interruption, not
        // an end and not a schedule: it falls through to
        // the owed pause below, with no stop sent to cancel
        // a schedule that no longer stands.
        if (audioPlayer && !turning && scheduledDeadline
                && !scheduleAhead
                && [player respondsToSelector:@selector(duration)]
                && [player respondsToSelector:@selector(currentTime)]) {
            double duration = ((double (*)(id, SEL))objc_msgSend)(
                player, @selector(duration));
            double current = ((double (*)(id, SEL))objc_msgSend)(
                player, @selector(currentTime));
            NSInteger loops = [player respondsToSelector:
                                    @selector(numberOfLoops)]
                ? ((NSInteger (*)(id, SEL))objc_msgSend)(
                      player, @selector(numberOfLoops))
                : 0;
            if (loops >= 0 && isfinite(duration)
                    && isfinite(current) && duration > 0
                    && current >= duration - 0.25) {
                LCGuestNotePlayerEnded(player);
                continue;
            }
        }
        if (turning) {
            // Truly turning: the player's own position is
            // authoritative, and no schedule stands ahead
            // of it. A saved position or deadline from an
            // earlier schedule must not rewind or re-cancel
            // this turn at the resume.
            @synchronized (LCGuestPauseLock()) {
                [LCGuestPlayersPausedPositions()
                    removeObjectForKey:player];
                [LCGuestPlayersScheduledDeadlines()
                    removeObjectForKey:player];
            }
        }
        // Still turning, waiting to turn, wanted until the
        // lifecycle paused it a beat before this signal, or
        // standing in the turning set: all were playing -- or,
        // for an AVAudioPlayer scheduled with playAtTime: and
        // not yet at its device time, about to play -- when
        // the window was taken away. isPlaying alone misses
        // that scheduled player entirely.
        if (rate == 0 && status == 0 && wanted <= 0 && !inTurningSet) {
            // Not turning, whatever an earlier play note left
            // standing (it ended with no pause the hooks saw):
            // the audio-playing word must not claim it.
            @synchronized (LCGuestPauseLock()) {
                [LCGuestPlayersTurning() removeObject:player];
            }
            continue;
        }
        @synchronized (LCGuestPauseLock()) {
            // Owed forward only: a player turning in reverse
            // (rate < 0) resumes forward at its wanted rate,
            // or its reverse magnitude where no wanted stands.
            float forwardRate = rate > 0 ? rate
                : wanted > 0 ? wanted
                : rate < 0 && isfinite(rate) ? fabsf(rate) : 1;
            [LCGuestPlayersPausedByHold() setObject:@(forwardRate)
                                             forKey:player];
        }
        // An AVAudioPlayer in the turning set but not yet
        // playing is a playAtTime: schedule standing under a
        // forced hold: it must not sound at its device time
        // on the desktop. Pause is not documented to cancel
        // a not-yet-due schedule, so it is stopped -- with
        // its currentTime saved beside the owed entry and
        // restored before the resume plays it, which is what
        // stop alone would have lost. The scheduled instant
        // itself is not carried: the resume plays it at the
        // clear, as a blocked playAtTime: already did. The
        // stop re-enters the stop hook, which under a forced
        // hold keeps wanted and owed standing. Where the
        // position cannot be read, pause and the session
        // deactivation below are the backstop, as before.
        // Every other turning or wanted player is paused,
        // which keeps its position where it stands.
        // Only a deadline still ahead is a schedule to
        // cancel by stop. No deadline, or one already
        // passed short of the end, is paused and owed
        // below like any other wanted player.
        BOOL scheduledAudioPlayer = audioPlayer && !turning
            && inTurningSet && scheduleAhead
            && [player respondsToSelector:@selector(currentTime)]
            && [player respondsToSelector:@selector(stop)];
        if (scheduledAudioPlayer) {
            double position = ((double (*)(id, SEL))objc_msgSend)(
                player, @selector(currentTime));
            if (isfinite(position) && position >= 0) {
                @synchronized (LCGuestPauseLock()) {
                    [LCGuestPlayersPausedPositions()
                        setObject:@(position) forKey:player];
                }
                ((void (*)(id, SEL))objc_msgSend)(player, @selector(stop));
                @synchronized (LCGuestPauseLock()) {
                    [LCGuestPlayersScheduledDeadlines()
                        removeObjectForKey:player];
                }
            } else {
                ((void (*)(id, SEL))objc_msgSend)(player, @selector(pause));
            }
        } else if (rate != 0 || status != 0
                || (audioPlayer && (inTurningSet || wanted > 0))) {
            ((void (*)(id, SEL))objc_msgSend)(player, @selector(pause));
        }
        // Paused by the hold, or already still and only
        // remembered: not turning either way. The pause above
        // re-enters the stop hook, which drops it too; this
        // covers the wanted-but-still player no pause is sent
        // to. The publish after the loop settles the word at
        // 0 where the hold stopped the last turning player
        // (each pause's own stop note may already have).
        @synchronized (LCGuestPauseLock()) {
            [LCGuestPlayersTurning() removeObject:player];
        }
        paused++;
    }
    id session = LCGuestAudioSession();
    NSString *category = [session valueForKey:@"category"];
    // Notify others on deactivation: whatever this app was
    // silencing may come back, as it would had the app truly
    // gone to the background.
    if (LCGuestSetAudioSessionActive(session, NO, 1)) {
        @synchronized (LCGuestPauseLock()) {
            LCGuestAudioDeactivated = YES;
            LCGuestAudioCategory = [category copy];
            LCGuestAudioReactivationFailed = NO;
        }
    }
    LCGuestPublishGuestAudioPlaying();
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest background held: paused %lu player(s), audio category=%@",
        (unsigned long)paused, category ?: @"none"]);
}

/// Coming back: the session first, then the remembered players
/// at their rate -- but only once fully active, and only after
/// the become-active delivery that got us here has finished.
/// The clear lands while the scene is still foreground-inactive
/// under the reopening picture; playing at that word, straight
/// past the app's state machine, is what left its become-active
/// handler to find a player already turning under a paused UI
/// (or to pause it again). So foreground-inactive waits, the
/// play itself is queued one main-queue turn past the gate --
/// every synchronous handler of the become-active delivery, and
/// any main-queue observer enqueued by it, runs first -- and at
/// the play moment each remembered player's rate is read again:
/// one the app's handler already resumed is left turning, not
/// played a second time, and one it stopped is already out of
/// the remembered set (the stop hooks honour it while active).
/// The remembered set is only taken at that moment, so a hold
/// re-engaging in between finds it intact. No tier gate here,
/// by design: at clear time forced is already NO in both
/// tiers, and none is needed -- this acts only on what is
/// owed (the remembered set, a session deactivation of ours),
/// which a pure audio hold never creates, so an audio clear
/// resumes nothing and touches no session. An owed entry an
/// earlier forced hold left, deferred across an intervening
/// audio hold, is still this function's to repay at the
/// clear. Main queue only.
static void LCGuestResumeFromBackgroundHold(void) {
    @synchronized (LCGuestPauseLock()) {
        if (LCGuestBackgroundHeld) return;
        LCGuestResumePending = YES;
        if (LCGuestResumeScheduled) return;
        LCGuestResumeScheduled = YES;
    }
    if (!LCGuestIsFullyActive()) {
        // One recheck a runloop on, beside the becoming-active
        // observers: an activation whose notification was
        // consumed before this pending was set (the clear and
        // the activation racing on this same main queue) sends
        // no second word, and the resume stood pending for
        // good. The recheck does not re-arm itself: still not
        // fully active there, the pending resume waits for the
        // becoming-active word proper instead of spinning the
        // main queue for the whole transition.
        dispatch_async(dispatch_get_main_queue(), ^{
            @synchronized (LCGuestPauseLock()) {
                LCGuestResumeScheduled = NO;
                if (LCGuestBackgroundHeld || !LCGuestResumePending) return;
            }
            if (LCGuestIsFullyActive()) LCGuestResumeFromBackgroundHold();
        });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized (LCGuestPauseLock()) {
            LCGuestResumeScheduled = NO;
            if (LCGuestBackgroundHeld) return;
        }
        if (!LCGuestIsFullyActive()) {
            // Resigned again inside the deferral: still owed,
            // and the next becoming active runs this again.
            @synchronized (LCGuestPauseLock()) {
                LCGuestResumePending = YES;
            }
            return;
        }
        BOOL reactivate;
        BOOL reactivationFailed;
        NSString *category;
        // Player/rate pairs, not a dictionary: a player is no
        // dictionary key (it does not copy), and the snapshot
        // must hold it strongly only for this resume. The owed
        // map itself is not emptied here: each entry is
        // re-read before its play below, so a stop or an end
        // that lands mid-resume -- a handler answering the
        // session reactivation, an earlier player's play hook
        // -- takes that player out of this resume instead of
        // being played over.
        NSMutableArray *paused = [NSMutableArray array];
        NSMutableArray *wantedPlayers = [NSMutableArray array];
        @synchronized (LCGuestPauseLock()) {
            LCGuestResumePending = NO;
            // Read, not taken: the deactivation debt is only
            // discharged below, once reactivating has
            // actually landed (or been deliberately skipped
            // as not ours to undo). Clearing it here lost
            // the debt whenever setActive then failed, and
            // the session stayed deactivated by us for good.
            reactivate = LCGuestAudioDeactivated;
            reactivationFailed = LCGuestAudioReactivationFailed;
            category = LCGuestAudioCategory;
            for (id player in LCGuestPlayersPausedByHold()) {
                NSNumber *rate = [LCGuestPlayersPausedByHold() objectForKey:player];
                if (rate) [paused addObject:@[player, rate]];
            }
            for (id player in LCGuestPlayersWanted()) {
                [wantedPlayers addObject:player];
            }
        }
        // The become-active delivery has had its turn: a
        // wanted player that is neither owed nor turning now
        // is one the app chose not to resume (or that ended
        // with no word the hooks heard), and its wanted entry
        // expires here -- left standing, a later forced hold
        // would fabricate an owed resume and restart it
        // against the app's own paused UI. A turning one's
        // wanted stands: the lifecycle may pause it a beat
        // before the next hold signal, and that hold must
        // still know it was playing. So does a scheduled
        // AVAudioPlayer's: standing in the turning set with
        // its device time still ahead, isPlaying is NO and
        // it is not a player the app chose not to resume --
        // expiring its wanted here would leave the schedule
        // to sound with no word standing for the next hold.
        for (id player in wantedPlayers) {
            BOOL owed, inTurningSet;
            @synchronized (LCGuestPauseLock()) {
                owed = [LCGuestPlayersPausedByHold()
                           objectForKey:player] != nil;
                inTurningSet = [LCGuestPlayersTurning()
                                   containsObject:player];
            }
            if (owed || inTurningSet
                    || LCGuestPlayerIsTurning(player)) continue;
            @synchronized (LCGuestPauseLock()) {
                if (![LCGuestPlayersPausedByHold() objectForKey:player]
                        && ![LCGuestPlayersTurning()
                                containsObject:player]) {
                    [LCGuestPlayersWanted() removeObjectForKey:player];
                    [LCGuestPlayersReverseWanted()
                        removeObject:player];
                    [LCGuestPlayersScheduledDeadlines()
                        removeObjectForKey:player];
                }
            }
        }
        // Reactivating is ours only where deactivating could
        // have silenced something: a player resumes below, or
        // the session stood in a category an app activates to
        // be heard. A solo-ambient session nobody was playing
        // through is left alone, so reopening an app that never
        // made a sound does not silence whatever is playing
        // elsewhere; an app that was sounding in it reactivates
        // its own on becoming active, as it always has.
        if (reactivate && (paused.count > 0 || reactivationFailed
                || (category && ![category isEqualToString:@"AVAudioSessionCategorySoloAmbient"]))) {
            if (LCGuestSetAudioSessionActive(LCGuestAudioSession(),
                                             YES, 0)) {
                @synchronized (LCGuestPauseLock()) {
                    // Only where no new hold has taken the
                    // session since: a forced re-engagement
                    // deactivated it again, and that debt is
                    // the next clear's, not discharged here.
                    if (!LCGuestBackgroundHeld) {
                        LCGuestAudioDeactivated = NO;
                        LCGuestAudioCategory = nil;
                        LCGuestAudioReactivationFailed = NO;
                    }
                }
            } else {
                // Debt stands, flag and category with it, and
                // the resume stays pending: the next clear or
                // become-active sync retries it. Nothing is
                // re-queued here, so a session that keeps
                // refusing is asked once per activation, never
                // in a loop.
                @synchronized (LCGuestPauseLock()) {
                    LCGuestAudioReactivationFailed = YES;
                    if (!LCGuestBackgroundHeld) {
                        LCGuestResumePending = YES;
                    }
                }
            }
        } else if (reactivate) {
            // Deliberately not reactivated (solo-ambient, no
            // player resuming): not a failure, and the app
            // reactivates its own session on becoming active
            // as it always has, so the debt is discharged
            // rather than retried against that choice forever.
            @synchronized (LCGuestPauseLock()) {
                if (!LCGuestBackgroundHeld) {
                    LCGuestAudioDeactivated = NO;
                    LCGuestAudioCategory = nil;
                    LCGuestAudioReactivationFailed = NO;
                }
            }
        }
        NSUInteger resumed = 0;
        NSUInteger already = 0;
        for (NSArray *entry in paused) {
            id player = entry[0];
            float rate = [entry[1] floatValue];
            // Owed, re-read at this player's own moment: an
            // entry a stop or an end already took is not
            // played, and a hold re-engaged mid-resume leaves
            // the rest owed to its own pause and the next
            // clear.
            BOOL stillOwed, heldAgain;
            @synchronized (LCGuestPauseLock()) {
                stillOwed = [LCGuestPlayersPausedByHold()
                                objectForKey:player] != nil;
                heldAgain = LCGuestBackgroundHeld;
            }
            if (heldAgain) break;
            if (!stillOwed) continue;
            // A schedule whose deadline passed and which
            // stands at its natural end finished while owed
            // stood: ended whole here, never played again.
            // Short of the end it is an interruption and the
            // owed play below is still its resume.
            if (LCGuestPlayerIsAudioPlayer(player)
                    && !LCGuestPlayerIsTurning(player)) {
                NSNumber *deadline;
                @synchronized (LCGuestPauseLock()) {
                    deadline = [LCGuestPlayersScheduledDeadlines()
                                   objectForKey:player];
                }
                if (deadline
                        && deadline.doubleValue
                            <= NSProcessInfo.processInfo.systemUptime
                        && [player respondsToSelector:
                                @selector(duration)]
                        && [player respondsToSelector:
                                @selector(currentTime)]) {
                    double duration =
                        ((double (*)(id, SEL))objc_msgSend)(
                            player, @selector(duration));
                    double current =
                        ((double (*)(id, SEL))objc_msgSend)(
                            player, @selector(currentTime));
                    NSInteger loops = [player respondsToSelector:
                                            @selector(numberOfLoops)]
                        ? ((NSInteger (*)(id, SEL))objc_msgSend)(
                              player, @selector(numberOfLoops))
                        : 0;
                    if (loops >= 0 && isfinite(duration)
                            && isfinite(current) && duration > 0
                            && current >= duration - 0.25) {
                        LCGuestNotePlayerEnded(player);
                        continue;
                    }
                }
            }
            // The app's become-active handler had its turn
            // first: a player already turning (or waiting to
            // turn) is the app's own resume, and playing it
            // again would only stomp the rate it chose.
            if (LCGuestPlayerIsTurning(player)) {
                // Turning, whoever started it: the audio-
                // playing word says so even where no play note
                // did (it was already turning before the hooks),
                // and the owed entry is repaid by that turn --
                // unless a hold re-engaged under it, whose own
                // pause loop owns the player and the owed entry
                // from here.
                BOOL heldNow;
                @synchronized (LCGuestPauseLock()) {
                    heldNow = LCGuestBackgroundHeld
                        || LCGuestBackgroundForced;
                    if (!heldNow) {
                        [LCGuestPlayersTurning() addObject:player];
                        [LCGuestPlayersPausedByHold()
                            removeObjectForKey:player];
                        [LCGuestPlayersPausedPositions()
                            removeObjectForKey:player];
                        [LCGuestPlayersScheduledDeadlines()
                            removeObjectForKey:player];
                        [LCGuestPlayersReverseWanted()
                            removeObject:player];
                    }
                }
                if (heldNow) break;
                LCGuestWatchPlayerLifetime(player);
                already++;
                continue;
            }
            if (LCGuestPlayerIsAudioPlayer(player)) {
                // Its rate stands as the app left it; play
                // answers whether the start took, and only a
                // taken start is marked turning and repaid. A
                // YES from the hook alone is not that word: a
                // play blocked by a hold re-engaged mid-resume
                // answers YES too (the transparent hold), with
                // the owed entry re-recorded by the hook. Only
                // a player actually turning, under no hold, is
                // repaid here; anything else stays owed.
                // A saved position goes back inside the play
                // hook, before the original, with its seek
                // guard; confirm clears it only once truly
                // turning, and a failed or re-held play
                // leaves it standing for the next resume.
                BOOL started = ((BOOL (*)(id, SEL))objc_msgSend)(
                    player, @selector(play));
                BOOL heldNow;
                @synchronized (LCGuestPauseLock()) {
                    heldNow = LCGuestBackgroundHeld
                        || LCGuestBackgroundForced;
                }
                if (started && !heldNow
                        && LCGuestPlayerIsTurning(player)) {
                    LCGuestScheduleAudioPlayerEndCheck(player, 0);
                    @synchronized (LCGuestPauseLock()) {
                        if (!LCGuestBackgroundHeld
                                && !LCGuestBackgroundForced) {
                            [LCGuestPlayersTurning() addObject:player];
                            [LCGuestPlayersPausedByHold()
                                removeObjectForKey:player];
                            [LCGuestPlayersPausedPositions()
                                removeObjectForKey:player];
                            [LCGuestPlayersScheduledDeadlines()
                                removeObjectForKey:player];
                            resumed++;
                        }
                    }
                }
                continue;
            }
            // Owed forward only, whatever an older entry
            // recorded: a non-positive rate resumes as play.
            if (rate > 0 && rate != 1
                    && [player respondsToSelector:@selector(playImmediatelyAtRate:)]) {
                ((void (*)(id, SEL, float))objc_msgSend)(
                    player, @selector(playImmediatelyAtRate:), rate);
            } else {
                ((void (*)(id, SEL))objc_msgSend)(player, @selector(play));
            }
            // The play above re-enters the play hook. Where a
            // hold re-engaged under it, the hook blocked the
            // play and re-recorded the owed entry, and that
            // entry is the next clear's to repay -- marking
            // the player turning or deleting the entry here
            // would lose the resume for good. Where the play
            // simply did not take, the player is not turning
            // and the entry likewise stands. Only a player
            // actually turning, under no hold, is marked,
            // repaid and counted; the publish after the loop
            // settles the already-playing entries with it.
            BOOL heldNow;
            @synchronized (LCGuestPauseLock()) {
                heldNow = LCGuestBackgroundHeld
                    || LCGuestBackgroundForced;
                if (!heldNow && LCGuestPlayerIsTurning(player)) {
                    [LCGuestPlayersTurning() addObject:player];
                    [LCGuestPlayersPausedByHold()
                        removeObjectForKey:player];
                    [LCGuestPlayersReverseWanted()
                        removeObject:player];
                    resumed++;
                }
            }
        }
        // Anything still owed after this pass -- a play
        // that did not take, a session that refused -- keeps
        // the resume pending, so the next clear, activation
        // sync or debt retry answers it instead of the owed
        // entry standing with no word left to repay it. A
        // hold re-engaged mid-resume owns the rest itself;
        // its clear queues the next resume.
        @synchronized (LCGuestPauseLock()) {
            if (!LCGuestBackgroundHeld
                    && LCGuestPlayersPausedByHold().count > 0) {
                LCGuestResumePending = YES;
            }
        }
        if (paused.count > 0) LCGuestPublishGuestAudioPlaying();
        if (paused.count > 0) {
            LCGuestNavLog([NSString stringWithFormat:
                @"[LCNav] guest background cleared: resumed %lu player(s), %lu already playing",
                (unsigned long)resumed, (unsigned long)already]);
        }
    });
}

/// A synthetic resign-active is standing: this side told the
/// app it resigned, because the scene could not be deactivated
/// for real, and owes it the matching become-active if the
/// gesture springs back -- or a silent retirement if it
/// commits and the real background transition takes over. Main
/// queue only (the dispatch handler and the becoming-active
/// observers all run there), so no lock.
static BOOL LCGuestSyntheticResignStanding = NO;
/// Inside a become-active observer's standing-state sync: a
/// clear applied from there is answered by the real become-
/// active already being delivered, so a synthetic one on top
/// would run the app's handler twice. Main queue only.
static BOOL LCGuestInBecomeActiveSync = NO;

/// The app told it resigns active, in the words UIKit itself
/// uses: the scene delegate and UISceneWillDeactivateNotification
/// per active scene, UIApplicationWillResignActiveNotification
/// for the app, and the app delegate only where no scene
/// delegate took it -- a scene app's applicationWillResignActive:
/// is not UIKit's to call, and calling both would pause twice
/// in an app that implements both expecting one. NO, and
/// nothing delivered, where the app is not active to begin
/// with: a real deactivation already standing (iOS took the
/// host mid-gesture) resigns the app itself, and a second,
/// synthetic one would leave a become-active owed that the
/// real activation then doubles.
static BOOL LCGuestDeliverSyntheticResign(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (app.applicationState != UIApplicationStateActive) return NO;
    NSUInteger scenes = 0;
    BOOL sceneDelegateDelivered = NO;
    for (UIScene *scene in app.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        scenes++;
        id<UISceneDelegate> delegate = scene.delegate;
        if ([delegate respondsToSelector:@selector(sceneWillResignActive:)]) {
            [delegate sceneWillResignActive:scene];
            sceneDelegateDelivered = YES;
        }
        [NSNotificationCenter.defaultCenter
            postNotificationName:UISceneWillDeactivateNotification object:scene];
    }
    if (!sceneDelegateDelivered
            && [app.delegate respondsToSelector:@selector(applicationWillResignActive:)]) {
        [app.delegate applicationWillResignActive:app];
    }
    [NSNotificationCenter.defaultCenter
        postNotificationName:UIApplicationWillResignActiveNotification object:app];
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest synthetic resign delivered scenes=%lu sceneDelegate=%@",
        (unsigned long)scenes, sceneDelegateDelivered ? @"yes" : @"no"]);
    return YES;
}

/// The matching become-active, same words, same exclusivity.
/// NO where the app is no longer active -- a real deactivation
/// landed under the synthetic resign, and the real activation
/// is the one that must answer it; the resume then waits for
/// becoming active as it always has.
static BOOL LCGuestDeliverSyntheticBecomeActive(void) {
    UIApplication *app = UIApplication.sharedApplication;
    if (app.applicationState != UIApplicationStateActive) return NO;
    NSUInteger scenes = 0;
    BOOL sceneDelegateDelivered = NO;
    for (UIScene *scene in app.connectedScenes) {
        if (scene.activationState != UISceneActivationStateForegroundActive) continue;
        scenes++;
        id<UISceneDelegate> delegate = scene.delegate;
        if ([delegate respondsToSelector:@selector(sceneDidBecomeActive:)]) {
            [delegate sceneDidBecomeActive:scene];
            sceneDelegateDelivered = YES;
        }
        [NSNotificationCenter.defaultCenter
            postNotificationName:UISceneDidActivateNotification object:scene];
    }
    if (!sceneDelegateDelivered
            && [app.delegate respondsToSelector:@selector(applicationDidBecomeActive:)]) {
        [app.delegate applicationDidBecomeActive:app];
    }
    [NSNotificationCenter.defaultCenter
        postNotificationName:UIApplicationDidBecomeActiveNotification object:app];
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest synthetic become-active delivered scenes=%lu sceneDelegate=%@",
        (unsigned long)scenes, sceneDelegateDelivered ? @"yes" : @"no"]);
    return YES;
}

/// One resource sample of this process, at a transition the
/// caller names, in the same fields the host logs from its
/// side: the difference between the held and foreground lines
/// is what the background spell burned. From inside, the
/// numbers need no one's permission -- getrusage for CPU,
/// task_info for the footprint -- so they stand even where
/// the host's proc_pid_rusage is refused by the sandbox.
/// Event-driven only; nothing here polls.
static void LCGuestLogResourceSample(const char *event) {
    struct rusage usage;
    double userSec = -1, sysSec = -1;
    if (getrusage(RUSAGE_SELF, &usage) == 0) {
        userSec = usage.ru_utime.tv_sec
            + usage.ru_utime.tv_usec / 1e6;
        sysSec = usage.ru_stime.tv_sec
            + usage.ru_stime.tv_usec / 1e6;
    }
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    double footprintMB = -1;
    if (task_info(mach_task_self(), TASK_VM_INFO,
                  (task_info_t)&info, &count) == KERN_SUCCESS) {
        footprintMB = (double)info.phys_footprint
            / (1024.0 * 1024.0);
    }
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest resource sample event=%s pid=%d cpuUserSec=%.3f cpuSysSec=%.3f footprintMB=%.1f source=guest",
        event, (int)getpid(), userSec, sysSec, footprintMB]);
}

/// The downgrade rung, taken once per spell: process priority
/// down, and a synthetic memory warning so caches the app
/// would shed under real pressure go now instead of standing
/// against the host's cap. The private _performMemoryWarning
/// is the whole warning -- delegate, view controllers and
/// notification, as the system delivers it; where it does not
/// answer, the notification alone is posted, which reaches
/// observers but not applicationDidReceiveMemoryWarning: or
/// the view-controller door, and the log says which stood.
/// Priority is the blunt half: setpriority moves the whole
/// process, every thread the app runs, which is the point --
/// a background guest's timers and network keep working, they
/// just stop competing with the window on the glass.
static void LCGuestApplyDowngrade(void) {
    errno = 0;
    int standing = getpriority(PRIO_PROCESS, 0);
    if (standing == -1 && errno != 0) standing = 0;
    @synchronized (LCGuestPauseLock()) {
        if (!LCGuestPriorityLowered) {
            LCGuestSavedPriority = standing;
            LCGuestPriorityLowered = YES;
        }
    }
    int lowered = setpriority(PRIO_PROCESS, 0, 10);
    UIApplication *app = UIApplication.sharedApplication;
    SEL warning = NSSelectorFromString(@"_performMemoryWarning");
    BOOL wholeWarning = [app respondsToSelector:warning];
    if (wholeWarning) {
        ((void (*)(id, SEL))objc_msgSend)(app, warning);
    } else {
        [NSNotificationCenter.defaultCenter
            postNotificationName:
                UIApplicationDidReceiveMemoryWarningNotification
                          object:app];
    }
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest downgrade applied priority %d->10 result=%d errno=%d memoryWarning=%@",
        standing, lowered, lowered == 0 ? 0 : errno,
        wholeWarning ? @"whole" : @"notification-only"]);
}

/// The downgrade taken back, on the clear: priority restored
/// to what stood before it. The memory warning is not
/// un-taken -- caches shed stay shed, as after a real one.
static void LCGuestRestorePriority(void) {
    int saved;
    BOOL lowered;
    @synchronized (LCGuestPauseLock()) {
        saved = LCGuestSavedPriority;
        lowered = LCGuestPriorityLowered;
        LCGuestPriorityLowered = NO;
    }
    if (!lowered) return;
    int restored = setpriority(PRIO_PROCESS, 0, saved);
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest downgrade restored priority->%d result=%d errno=%d",
        saved, restored, restored == 0 ? 0 : errno]);
}

// MARK: - Guest self-suspend (the ladder's last rung)
//
// The host cannot freeze this process -- no one here holds
// RunningBoard's privilege over another process -- so the
// guest freezes itself: every thread suspended but one
// watcher, which blocks on the host's clear signal and
// resumes the rest. The watcher is pure C and preallocated:
// while the other threads stand frozen, one of them may hold
// the malloc or ObjC runtime lock, so the watcher calls no
// ObjC, allocates nothing and logs nothing; it reads the
// notify fd, checks the standing state, resumes the threads
// it was handed and restores the priority from plain globals.
// The log line for the resume is the apply's, delivered on
// the main queue the moment the main thread runs again.
//
// Honest limits: a thread born after the enumeration is not
// frozen -- with the main thread and every worker suspended
// there is ordinarily nobody left to birth one, the watcher
// aside, and it creates none. Timers, sockets and clocks
// stand still and answer late on resume, exactly as under
// iOS's own suspension; a guest holding a file lock frozen
// is the 0xdead10cc shape if the host itself backgrounds,
// which the switch and the device checklist exist to catch.
// The suspend word only ever arrives about seventy seconds
// into a background spell, so the resign and background
// callbacks have long since run; nothing here races them.

static volatile int LCGuestSuspendWatcherStarted = 0;
static volatile int LCGuestSuspendWatcherReady = 0;
static pthread_t LCGuestSuspendWatcherThread;
static char LCGuestSuspendStateName[256];
// Preallocated, never malloc'd or free'd by the watcher: a
// frozen thread may hold the malloc lock, and a watcher
// blocked in free() after resuming everyone would still be
// a watcher lost to the next spell.
static thread_act_t LCGuestSuspendedThreadStorage[1024];
static thread_act_t *LCGuestSuspendedThreads = NULL;
static mach_msg_type_number_t LCGuestSuspendedThreadCount = 0;
static volatile int LCGuestThreadsSuspended = 0;
static volatile int LCGuestWatcherSavedPriority = 0;
static volatile int LCGuestWatcherPriorityLowered = 0;

static void *LCGuestSuspendWatcherMain(void *unused) {
    (void)unused;
    int token = 0;
    int fd = -1;
    if (notify_register_file_descriptor(LCGuestSuspendStateName,
                                        &fd, 0, &token)
            != NOTIFY_STATUS_OK || fd < 0) {
        return NULL;
    }
    // Ready only once the fd stands: the suspend side waits
    // for this before freezing anything, so a clear posted
    // in the registration gap cannot be missed whole and
    // leave the process frozen past its reopen.
    LCGuestSuspendWatcherReady = 1;
    for (;;) {
        int32_t delivered = 0;
        ssize_t readCount = read(fd, &delivered, sizeof(delivered));
        if (readCount <= 0) {
            if (readCount < 0 && errno == EINTR) continue;
            return NULL;
        }
        if (!LCGuestThreadsSuspended) continue;
        uint64_t state = 0;
        if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) {
            continue;
        }
        if ((state & LC_GUEST_BACKGROUND_STATE_BASE_MASK)
                != LC_GUEST_BACKGROUND_STATE_FOREGROUND) {
            continue;
        }
        thread_act_t *threads = LCGuestSuspendedThreads;
        mach_msg_type_number_t count = LCGuestSuspendedThreadCount;
        LCGuestSuspendedThreads = NULL;
        LCGuestSuspendedThreadCount = 0;
        LCGuestThreadsSuspended = 0;
        for (mach_msg_type_number_t i = 0; i < count; i++) {
            thread_resume(threads[i]);
            mach_port_deallocate(mach_task_self(), threads[i]);
        }
        if (LCGuestWatcherPriorityLowered) {
            setpriority(PRIO_PROCESS, 0,
                        LCGuestWatcherSavedPriority);
            LCGuestWatcherPriorityLowered = 0;
        }
    }
    return NULL;
}

/// Freeze every thread but the watcher, the calling (main)
/// thread last: this call returns only when the host's clear
/// has resumed the process, so the apply that asked for it
/// must treat everything after as a new spell. Idempotent by
/// the flag -- a second suspend word cannot even be delivered
/// while frozen, and the standing state it would read on
/// delivery is the clear that woke it. NO where the watcher
/// could not be stood up or the enumeration failed, with the
/// guest left running downgraded rather than half-frozen.
static BOOL LCGuestSuspendSelf(void) {
    if (LCGuestThreadsSuspended) return YES;
    if (!LCGuestSuspendWatcherStarted) {
        const char *name = LCGuestBackgroundStateName();
        strncpy(LCGuestSuspendStateName, name,
                sizeof(LCGuestSuspendStateName) - 1);
        LCGuestSuspendStateName[sizeof(LCGuestSuspendStateName) - 1]
            = '\0';
        if (pthread_create(&LCGuestSuspendWatcherThread, NULL,
                           LCGuestSuspendWatcherMain, NULL) != 0) {
            LCGuestNavLog(@"[LCNav] guest suspend refused reason=watcher-create-failed");
            return NO;
        }
        pthread_detach(LCGuestSuspendWatcherThread);
        LCGuestSuspendWatcherStarted = 1;
        for (int attempt = 0;
             attempt < 200 && !LCGuestSuspendWatcherReady;
             attempt++) {
            usleep(1000);
        }
        if (!LCGuestSuspendWatcherReady) {
            LCGuestNavLog(@"[LCNav] guest suspend refused reason=watcher-not-ready");
            return NO;
        }
    }
    thread_act_array_t threads = NULL;
    mach_msg_type_number_t count = 0;
    kern_return_t result = task_threads(mach_task_self(),
                                        &threads, &count);
    if (result != KERN_SUCCESS || !threads || count == 0) {
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest suspend refused reason=task-threads kr=%d",
            result]);
        return NO;
    }
    thread_act_t watcher =
        pthread_mach_thread_np(LCGuestSuspendWatcherThread);
    thread_act_t selfThread = mach_thread_self();
    if (count > 1024) {
        for (mach_msg_type_number_t i = 0; i < count; i++) {
            mach_port_deallocate(mach_task_self(), threads[i]);
        }
        vm_deallocate(mach_task_self(), (vm_address_t)threads,
                      count * sizeof(thread_act_t));
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest suspend refused reason=too-many-threads count=%u",
            (unsigned)count]);
        return NO;
    }
    thread_act_t *frozen = LCGuestSuspendedThreadStorage;
    mach_msg_type_number_t frozenCount = 0;
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        if (threads[i] == watcher) {
            mach_port_deallocate(mach_task_self(), threads[i]);
            continue;
        }
        frozen[frozenCount++] = threads[i];
    }
    vm_deallocate(mach_task_self(), (vm_address_t)threads,
                  count * sizeof(thread_act_t));
    @synchronized (LCGuestPauseLock()) {
        LCGuestWatcherSavedPriority = LCGuestSavedPriority;
        LCGuestWatcherPriorityLowered = LCGuestPriorityLowered;
    }
    LCGuestSuspendedThreads = frozen;
    LCGuestSuspendedThreadCount = frozenCount;
    // Logged before anyone freezes: the log's own lock is
    // exactly the kind a frozen thread could be holding.
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest suspend freezing threads=%u",
        (unsigned)frozenCount]);
    LCGuestThreadsSuspended = 1;
    for (mach_msg_type_number_t i = 0; i < frozenCount; i++) {
        if (frozen[i] == selfThread) continue;
        thread_suspend(frozen[i]);
    }
    // The calling thread last: from here the process stands
    // until the watcher's clear. A suspend of self that
    // somehow fails leaves the others frozen with the watcher
    // still answering the clear, so the spell still ends.
    thread_suspend(selfThread);
    LCGuestNavLog(@"[LCNav] guest suspend resumed");
    return YES;
}

/// The switcher still, taken by the guest itself. The host
/// picturing the remote scene from outside too often gets the
/// mask, the paused UI or a decoder's black frame, and the card
/// stands black; this process still has the real window, so on
/// the held edge -- before the pause below freezes the player
/// and before the synthetic resign lets the app cover itself --
/// it snapshots its own main window and writes the picture to
/// `LCSwitcherStill.jpg` at the container root ($HOME), the one
/// file the host's still store reads back. The audio tier
/// captures too: nothing is paused there, but the resign is
/// still delivered and its handler may mask just the same, so
/// the capture stands in the apply, never inside the pause.
///
/// Only the held edge captures. Plain-held applies repeat for
/// reasons that picture nothing new -- a tier flip, the
/// become-active sync, a ladder word -- and by then the resign
/// has been delivered, so re-capturing would risk writing the
/// mask over the good still the edge took, besides spending a
/// full-screen snapshot on a finger's breath for nothing. The
/// one exception is a single retry: an edge capture that failed
/// or sampled as no real picture arms `LCGuestStillRetryArmed`,
/// and the next plain-held apply tries once more. A retry that
/// still samples blank writes nothing -- a blank never replaces
/// the still already on disk -- and the clear disarms the retry
/// either way. Main thread only, like the apply itself.
///
/// Honest limits: a plain-held first word can arrive after a
/// real deactivation already resigned the app, and if the app
/// masked itself with a logo on a flat ground the sampler below
/// reads that as a real picture and the mask is written -- the
/// black judge cannot tell a logo mask from a splash screen.
/// And protected (DRM) video snapshots black by platform rule:
/// a uniform frame is refused and the old still stands, but a
/// protected rectangle inside otherwise real UI is written as
/// the black rectangle it is. Neither is fixable from here.
static BOOL LCGuestStillRetryArmed = NO;
/// Bumped by every queued capture, under the pause lock: a
/// newer capture supersedes one still queued or encoding, so
/// the older picture never lands behind the newer word.
static NSUInteger LCGuestStillGeneration = 0;

#ifndef LC_GUEST_STILL_WRITTEN_NOTIFICATION_PREFIX
#define LC_GUEST_STILL_WRITTEN_NOTIFICATION_PREFIX \
    "com.kdt.ncontainer.guestStillWritten."
#endif

/// The still-written name, built the same way as the
/// background-state name above: the container folder, from
/// LC_DATA_UUID with HOME only as the fallback.
static const char *LCGuestStillWrittenName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_STILL_WRITTEN_NOTIFICATION_PREFIX,
                 folder.UTF8String);
    });
    return name;
}

/// The guest's own serial utility queue for the redraw, encode
/// and write: none of that belongs on the main thread the held
/// signal arrived on, where the pause and resign are waiting.
static dispatch_queue_t LCGuestStillQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        queue = dispatch_queue_create(
            "com.kdt.ncontainer.guest-still",
            dispatch_queue_attr_make_with_qos_class(
                DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    });
    return queue;
}

/// Capture the main window for the switcher card and queue the
/// write. YES where a real picture was queued; NO where the
/// capture failed or sampled blank, in which case nothing is
/// written and the still on disk stands. Main thread (the
/// signal's dispatch queue), and the main thread's whole share
/// is the bounds check, the snapshot and the 16x16 sample: the
/// redraw, JPEG and file write run on the still queue.
///
/// The sample is the host's own real-picture read
/// (`lc_sampleLiveSceneUniformBlack:`), same crop and same
/// thresholds, so guest and host agree on what blank means:
/// the middle 80% of the frame on a 16x16 grid, alpha at least
/// 32 for a pictured point, unpremultiplied luminance at most
/// 24 near-black and at least 231 near-white, and a real
/// picture needs mean alpha over 8 with at least three pictured
/// points clear of each flat extreme. A snapshot whose contents
/// are not a CGImage fails whole rather than falling back to
/// drawing the hierarchy: a hierarchy draw renders video and
/// decoder layers black, and the surrounding UI would carry
/// that black rectangle past the sampler and over a good still.
static BOOL LCGuestCaptureSwitcherStill(BOOL inactive, BOOL forced,
                                        BOOL audioAllowed, BOOL retry) {
    NSTimeInterval start = NSProcessInfo.processInfo.systemUptime;
    NSString *base = inactive ? @"held-inactive" : @"held";
    UIWindow *window = LCNavMainWindow();
    CGSize bounds = window ? window.bounds.size : CGSizeZero;
    NSInteger sceneState = window.windowScene
        ? (NSInteger)window.windowScene.activationState : -1;
    // The container this capture answers for, on every line:
    // host and guest lines join on the uuid, and a capture
    // logged without it cannot be told from another guest's.
    const char *uuidEnv = getenv("LC_DATA_UUID");
    const char *homeEnv = getenv("HOME");
    NSString *logUUID = (uuidEnv && uuidEnv[0]) ? @(uuidEnv)
        : (homeEnv ? @(homeEnv).lastPathComponent : @"(none)");
    // One failure line, with the reason: what the window stood
    // as is the first thing a black card asks about.
    BOOL (^fail)(NSString *) = ^BOOL(NSString *reason) {
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest still capture failed uuid=%@ base=%@ forced=%@ "
            @"audioAllowed=%@ appState=%ld sceneState=%ld "
            @"window=%.0fx%.0f level=%.0f key=%@ reason=%@ retry=%@",
            logUUID, base, forced ? @"yes" : @"no",
            audioAllowed ? @"yes" : @"no",
            (long)UIApplication.sharedApplication.applicationState,
            (long)sceneState, bounds.width, bounds.height,
            window ? window.windowLevel : 0,
            window.isKeyWindow ? @"yes" : @"no", reason,
            retry ? @"yes" : @"no"]);
        return NO;
    };
    if (!window) return fail(@"no-window");
    if (bounds.width < 8 || bounds.height < 8) {
        return fail(@"window-too-small");
    }
    // $HOME is the container root the host reads the still
    // from; without it there is nowhere honest to write, and
    // guessing a container path from the uuid would write
    // where no host looks.
    const char *home = getenv("HOME");
    if (!home || !home[0]) return fail(@"home-empty");
    NSString *homePath = @(home);
    const char *uuid = getenv("LC_DATA_UUID");
    NSString *homeLast = homePath.lastPathComponent ?: @"";
    BOOL homeMatchesUUID = uuid && uuid[0]
        && [homeLast isEqualToString:@(uuid)];
    // Read on the main thread, spent on the queue: the redraw
    // is capped at @2x because the host's load restores scale
    // 2.0 by hand (JPEG carries no scale), so the pixels on
    // disk must stand at twice the bounds or the card lays the
    // picture out at the wrong point size.
    CGFloat targetScale = MIN(2.0, UIScreen.mainScreen.scale);

    UIView *snapshot = [window snapshotViewAfterScreenUpdates:NO];
    if (!snapshot) return fail(@"no-snapshot");
    id contents = snapshot.layer.contents;
    UIImage *hierarchyImage = nil;
    if (!contents
            || CFGetTypeID((__bridge CFTypeRef)contents)
                != CGImageGetTypeID()) {
        // Contents that are not a plain CGImage (a remote or
        // video-backed window) used to fail whole, and the
        // host gate failed the same windows the same way, so
        // those guests could never picture a card. Draw the
        // hierarchy instead and let the sampling below judge
        // it: a black video rectangle in a real interface
        // still has to pass the same real-picture gate.
        UIGraphicsImageRendererFormat *format =
            [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = targetScale;
        format.opaque = YES;
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:bounds
                                                   format:format];
        hierarchyImage = [renderer imageWithActions:
            ^(UIGraphicsImageRendererContext *rendererContext) {
                [window drawViewHierarchyInRect:window.bounds
                              afterScreenUpdates:NO];
            }];
        if (!hierarchyImage.CGImage) {
            return fail(@"contents-not-cgimage");
        }
        contents = (__bridge id)hierarchyImage.CGImage;
    }
    CGImageRef image = (__bridge CGImageRef)contents;
    const size_t grid = 16;
    uint8_t pixels[16 * 16 * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels, grid, grid, 8, grid * 4, space,
        kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return fail(@"sample-context-failed");
    // The middle of the frame, as the host samples it: a tenth
    // in from every edge, so a bright status bar over a black
    // decoder cannot answer for the picture.
    CGFloat pixelWidth = CGImageGetWidth(image);
    CGFloat pixelHeight = CGImageGetHeight(image);
    CGRect crop = CGRectMake(pixelWidth * 0.1, pixelHeight * 0.1,
                             pixelWidth * 0.8, pixelHeight * 0.8);
    CGImageRef middle = CGImageCreateWithImageInRect(image, crop);
    if (middle) {
        CGContextDrawImage(context, CGRectMake(0, 0, grid, grid),
                           middle);
        CGImageRelease(middle);
    }
    CGContextRelease(context);
    if (!middle) return fail(@"sample-crop-failed");
    NSUInteger brightest = 0;
    NSUInteger total = 0;
    NSUInteger alphaTotal = 0;
    NSUInteger pictured = 0;
    NSUInteger nearBlack = 0;
    NSUInteger nearWhite = 0;
    for (size_t i = 0; i < grid * grid; i++) {
        NSUInteger alpha = pixels[i * 4 + 3];
        NSUInteger luminance = (pixels[i * 4] * 54
                                + pixels[i * 4 + 1] * 182
                                + pixels[i * 4 + 2] * 19) >> 8;
        total += luminance;
        alphaTotal += alpha;
        if (luminance > brightest) brightest = luminance;
        if (alpha >= 32) {
            // Unpremultiply, as the host does: a
            // half-transparent white frame is still a white
            // frame, not a grey picture.
            NSUInteger plain = MIN((NSUInteger)255,
                                   luminance * 255 / alpha);
            pictured++;
            if (plain <= 24) nearBlack++;
            if (plain >= 231) nearWhite++;
        }
    }
    BOOL hasReal = alphaTotal / (grid * grid) > 8
        && pictured - nearBlack >= 3
        && pictured - nearWhite >= 3;
    double mainMs = (NSProcessInfo.processInfo.systemUptime - start)
        * 1000;
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest still capture uuid=%@ base=%@ forced=%@ "
        @"audioAllowed=%@ appState=%ld sceneState=%ld "
        @"window=%.0fx%.0f level=%.0f key=%@ snapshotPx=%lux%lu "
        @"meanLum=%lu brightest=%lu nearBlackShare=%.3f "
        @"hasReal=%@ mainMs=%.1f retry=%@%@",
        logUUID, base, forced ? @"yes" : @"no",
        audioAllowed ? @"yes" : @"no",
        (long)UIApplication.sharedApplication.applicationState,
        (long)sceneState, bounds.width, bounds.height,
        window.windowLevel, window.isKeyWindow ? @"yes" : @"no",
        (unsigned long)CGImageGetWidth(image),
        (unsigned long)CGImageGetHeight(image),
        (unsigned long)(total / (grid * grid)),
        (unsigned long)brightest,
        pictured ? (double)nearBlack / pictured : 0,
        hasReal ? @"yes" : @"no", mainMs,
        retry ? @"yes" : @"no",
        hasReal ? @"" : @" reason=not-real-picture"]);
    // Judged blank, nothing is written: the still already on
    // disk, however old, is a picture of this app, and this
    // frame is not.
    if (!hasReal) return NO;

    // The wrap retains the bitmap; the snapshot view itself is
    // nobody's after this. Scale 1 here is only the wrap's --
    // the queue redraws into the bounds at the @2x cap, over
    // black, mirroring the host's flatten: alpha in the clone
    // is where the guest drew nothing, and the card's dark
    // ground is what stands there.
    UIImage *source = [UIImage imageWithCGImage:image
                                          scale:1
                                    orientation:UIImageOrientationUp];
    if (!source) return fail(@"wrap-failed");
    NSUInteger generation;
    @synchronized (LCGuestPauseLock()) {
        generation = ++LCGuestStillGeneration;
    }
    // The host parks this guest right after the held word;
    // without an assertion the encode/write/notify below can
    // be frozen by suspension and land only at reopen, a
    // raise too late for the card. The assertion is the
    // system's own mechanism for exactly this tail of work.
    __block UIBackgroundTaskIdentifier stillTask =
        [UIApplication.sharedApplication
            beginBackgroundTaskWithName:@"LCSwitcherStill"
                      expirationHandler:^{
                          [UIApplication.sharedApplication
                              endBackgroundTask:stillTask];
                          stillTask = UIBackgroundTaskInvalid;
                      }];
    dispatch_async(LCGuestStillQueue(), ^{
        void (^finishTask)(void) = ^{
            if (stillTask != UIBackgroundTaskInvalid) {
                [UIApplication.sharedApplication
                    endBackgroundTask:stillTask];
                stillTask = UIBackgroundTaskInvalid;
            }
        };
        BOOL (^superseded)(void) = ^BOOL {
            @synchronized (LCGuestPauseLock()) {
                return LCGuestStillGeneration != generation;
            }
        };
        if (superseded()) {
            LCGuestNavLog(@"[LCNav] guest still write superseded");
            finishTask();
            return;
        }
        NSTimeInterval queueStart =
            NSProcessInfo.processInfo.systemUptime;
        UIGraphicsImageRendererFormat *format =
            [UIGraphicsImageRendererFormat preferredFormat];
        format.scale = targetScale;
        format.opaque = YES;
        UIGraphicsImageRenderer *renderer =
            [[UIGraphicsImageRenderer alloc] initWithSize:bounds
                                                   format:format];
        UIImage *redrawn = [renderer imageWithActions:
            ^(UIGraphicsImageRendererContext *rendererContext) {
                (void)rendererContext;
                [UIColor.blackColor setFill];
                UIRectFill(CGRectMake(0, 0, bounds.width,
                                      bounds.height));
                [source drawInRect:CGRectMake(0, 0, bounds.width,
                                              bounds.height)];
            }];
        NSData *jpeg = redrawn
            ? UIImageJPEGRepresentation(redrawn, 0.85) : nil;
        NSString *path = [homePath
            stringByAppendingPathComponent:@"LCSwitcherStill.jpg"];
        NSURL *fileURL = [NSURL fileURLWithPath:path];
        NSError *error = nil;
        BOOL wrote = NO;
        // Asked again at the write: a newer capture that landed
        // while this encoded owns the file, and this older
        // picture must not come back behind it. A write-side
        // failure arms no retry -- by now the pause and resign
        // have been delivered, and a recapture would picture
        // the mask; the next held edge captures afresh.
        if (!jpeg.length) {
            error = [NSError errorWithDomain:@"LCGuestStill"
                                        code:redrawn ? 2 : 1
                                    userInfo:nil];
        } else if (superseded()) {
            LCGuestNavLog(@"[LCNav] guest still write superseded");
            finishTask();
            return;
        } else {
            // Atomic, so a card never reads half a still, and
            // under complete file protection: it is the guest's
            // screen at rest, in a folder the guest can see.
            wrote = [jpeg writeToURL:fileURL
                             options:NSDataWritingAtomic
                                 | NSDataWritingFileProtectionComplete
                               error:&error];
        }
        if (wrote) {
            // A cache the next capture remakes has no business
            // in backups; failing to exclude it is not failing
            // the still.
            NSError *backupError = nil;
            if (![fileURL setResourceValue:@YES
                                    forKey:NSURLIsExcludedFromBackupKey
                                     error:&backupError]) {
                LCGuestNavLog([NSString stringWithFormat:
                    @"[LCNav] guest still backup-exclusion failed "
                    @"error=%@", backupError]);
            }
        }
        double encodeMs =
            (NSProcessInfo.processInfo.systemUptime - queueStart)
            * 1000;
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest still wrote uuid=%@ homeLast=%@ "
            @"homeMatchesUUID=%@ bytes=%lu encodeMs=%.1f "
            @"result=%@%@",
            logUUID, homeLast, homeMatchesUUID ? @"yes" : @"no",
            (unsigned long)jpeg.length, encodeMs,
            wrote ? @"ok" : @"error",
            wrote ? @"" : [NSString stringWithFormat:
                @" error=%@:%ld", error.domain, (long)error.code]]);
        // Told only once the file stands whole, and after the
        // log line, so the host's load answers after this line
        // in the shared log rather than before it.
        if (wrote) notify_post(LCGuestStillWrittenName());
        finishTask();
    });
    return YES;
}

/// The privacy mask an app stands over itself on resigning,
/// kept in the still. The held edge captures the clear
/// picture before the resign -- rightly, that is the app as
/// the hand left it -- but an app that then covers itself
/// with a blur or an opaque screen means that cover to be
/// what the switcher shows, as iOS's own snapshot shows it.
/// Left alone, the clear still stood on the card and the
/// mask was for nothing. So the visible hierarchy of the
/// main window is recorded whole before the resign, and
/// after it -- immediately, on the next runloop, and at
/// the plain-held commit -- any NEW visible view covering
/// at least 90% of the window that is a blur effect view or
/// an opaque mask is the app covering itself: the still is
/// recaptured with the mask standing, its generation
/// invalidating the queued clear write before the capture
/// is even attempted, so a recapture that samples blank
/// still never lets the clear frame land behind it. The
/// write and its notification are the capture's own, above.
///
/// Honest limits: a mask already standing before the held
/// word (a real deactivation resigned the app first) is in
/// the baseline and is never detected; a mask that is a
/// clear container with a centred logo and no opaque or
/// blurred full-screen layer is not detected either; and a
/// full-screen opaque view an app stands for its paused UI
/// reads as a mask, which is at least the picture the app
/// itself chose to leave standing. One recapture per hold
/// spell; the clear disarms the whole watch.
static NSHashTable<UIView *> *LCGuestPrivacyBaseline;
static BOOL LCGuestPrivacyArmed = NO;
static BOOL LCGuestPrivacyDetected = NO;
static BOOL LCGuestPrivacyRecaptured = NO;
static BOOL LCGuestPrivacyWasInactive = NO;
static NSUInteger LCGuestPrivacySpell = 0;

static void LCGuestPrivacyCollectVisible(UIView *view,
                                         NSHashTable<UIView *> *into,
                                         NSUInteger *visited) {
    if (!view || view.hidden || view.alpha <= 0.01) return;
    if (++(*visited) > 6000) return;
    [into addObject:view];
    for (UIView *subview in view.subviews) {
        LCGuestPrivacyCollectVisible(subview, into, visited);
    }
}

/// The baseline, taken before the resign: every visible
/// view in the main window, weakly held so a view the app
/// takes down leaves the set with it and no address reuse
/// can stand in for a view that is gone. A new spell (the
/// held edge) resets the watch whole; a refresh before a
/// later resign in the same spell keeps a detection
/// already made, whose mask a fresh baseline would
/// otherwise swallow.
static void LCGuestPrivacyRecordBaseline(BOOL newSpell) {
    if (newSpell) {
        LCGuestPrivacySpell++;
        LCGuestPrivacyDetected = NO;
        LCGuestPrivacyRecaptured = NO;
    }
    if (LCGuestPrivacyDetected) return;
    UIWindow *window = LCNavMainWindow();
    if (!window) {
        LCGuestPrivacyArmed = NO;
        LCGuestPrivacyBaseline = nil;
        return;
    }
    NSHashTable<UIView *> *baseline =
        [NSHashTable weakObjectsHashTable];
    NSUInteger visited = 0;
    LCGuestPrivacyCollectVisible(window, baseline, &visited);
    LCGuestPrivacyBaseline = baseline;
    LCGuestPrivacyArmed = YES;
}

static UIView *LCGuestPrivacyFindMask(UIView *view, UIWindow *window,
                                      CGFloat parentAlpha,
                                      NSUInteger *visited) {
    if (!view || view.hidden || view.alpha <= 0.01) return nil;
    if (++(*visited) > 6000) return nil;
    CGFloat alpha = parentAlpha * view.alpha;
    if (view != window
        && ![LCGuestPrivacyBaseline containsObject:view]) {
        CGRect frame = [view convertRect:view.bounds toView:window];
        CGRect covered = CGRectIntersection(frame, window.bounds);
        CGFloat windowArea = window.bounds.size.width
            * window.bounds.size.height;
        BOOL fullScreen = windowArea > 0
            && covered.size.width * covered.size.height
                >= windowArea * 0.9;
        if (fullScreen && alpha >= 0.99) {
            BOOL blur = [view isKindOfClass:UIVisualEffectView.class]
                && [((UIVisualEffectView *)view).effect
                    isKindOfClass:UIBlurEffect.class];
            UIColor *background = view.backgroundColor;
            BOOL opaque = background
                && CGColorGetAlpha(background.CGColor) >= 0.99;
            BOOL image = [view isKindOfClass:UIImageView.class]
                && ((UIImageView *)view).image != nil;
            if (blur || opaque || image) return view;
        }
    }
    // Topmost last: a mask stands over the app, so the
    // search reads the stack from the top down and the
    // first new full-screen cover it meets is the mask,
    // never a full-screen layer of the app under it that
    // happened to be rebuilt in the same breath.
    for (UIView *subview in view.subviews.reverseObjectEnumerator) {
        UIView *found = LCGuestPrivacyFindMask(subview, window,
                                               alpha, visited);
        if (found) return found;
    }
    return nil;
}

/// One check, at one of the three doors the apply calls it
/// from. Main thread, like the apply and the capture.
static void LCGuestPrivacyMaskCheck(NSString *when, BOOL inactive,
                                    BOOL forced, BOOL audioAllowed) {
    if (!LCGuestPrivacyArmed || LCGuestPrivacyRecaptured) return;
    UIWindow *window = LCNavMainWindow();
    if (!window) return;
    NSUInteger visited = 0;
    UIView *mask = LCGuestPrivacyFindMask(window, window, 1, &visited);
    if (!mask) return;
    if (!LCGuestPrivacyDetected) {
        LCGuestPrivacyDetected = YES;
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest privacy mask detected when=%@ view=%@ "
            @"frame=%.0fx%.0f window=%.0fx%.0f",
            when, NSStringFromClass(mask.class),
            mask.bounds.size.width, mask.bounds.size.height,
            window.bounds.size.width, window.bounds.size.height]);
    }
    // The queued clear write dies here, before the capture:
    // whatever the recapture makes of the mask, the clear
    // frame the edge pictured must not land behind it.
    @synchronized (LCGuestPauseLock()) {
        LCGuestStillGeneration++;
    }
    BOOL captured = LCGuestCaptureSwitcherStill(inactive, forced,
                                                audioAllowed, YES);
    if (captured) {
        LCGuestPrivacyRecaptured = YES;
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest privacy mask recaptured when=%@", when]);
    } else {
        // The mask sampled as no real picture (a flat
        // opaque cover with nothing in it): nothing is
        // written, the clear write already invalidated
        // above, and a later door may try once more.
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest privacy mask recapture failed when=%@",
            when]);
    }
}

/// The next-runloop check: a resign handler that stands
/// its mask up a breath after the delivery -- an animation
/// completion, a queued main-queue block of the app's own
/// -- is still this spell's mask. Guarded by the spell and
/// the armed flag, so a clear (or a new hold) in between
/// answers it with nothing.
static void LCGuestPrivacyScheduleRunloopCheck(BOOL inactive,
                                               BOOL forced,
                                               BOOL audioAllowed) {
    if (!LCGuestPrivacyArmed || LCGuestPrivacyRecaptured) return;
    NSUInteger spell = LCGuestPrivacySpell;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (spell != LCGuestPrivacySpell
            || !LCGuestPrivacyArmed
            || !LCGuestIsBackgroundHeld()) {
            return;
        }
        LCGuestPrivacyMaskCheck(@"next-runloop", inactive, forced,
                                audioAllowed);
    });
}

/// The host's word, read off the state so a post this process
/// was not yet listening for is still obeyed. The base state
/// and the audio bit are decoded apart, always: foreground
/// with the bit is a clear, held with the bit is the audio
/// tier (held, not forced), held without it is forced. Both
/// flags are set in the one lock hold, before any pause or
/// resign below, which is the ordering the hooks rely on: a
/// forced resign handler's play is blocked and remembered, an
/// audio one's passes and its pause is honoured. `changed`
/// stays held-only, so a tier flip inside a hold delivers
/// neither a second resign nor a spurious become-active; the
/// resign standing below is keyed on inactive alone, in both
/// tiers.
static void LCGuestApplyBackgroundState(uint64_t state) {
    uint64_t base = lc_guest_background_base_state(state);
    BOOL audioAllowed = lc_guest_background_audio_allowed(state);
    BOOL held = base == LC_GUEST_BACKGROUND_STATE_HELD
        || base == LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE;
    BOOL inactive = base == LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE;
    BOOL forced = held && !audioAllowed;
    // The stand-down bits stand only beside plain held: a
    // downgrade or suspend word arriving on any other base is
    // no rung at all, and the clear below takes both back.
    BOOL downgraded = base == LC_GUEST_BACKGROUND_STATE_HELD
        && lc_guest_background_downgraded(state);
    BOOL suspended = base == LC_GUEST_BACKGROUND_STATE_HELD
        && lc_guest_background_suspended(state);
    BOOL changed;
    BOOL downgradeChanged = NO;
    BOOL suspendChanged = NO;
    BOOL reactivateStaleSession = NO;
    @synchronized (LCGuestPauseLock()) {
        changed = LCGuestBackgroundHeld != held;
        // Forced to audio while still held, or an audio hold
        // after a forced clear whose resume never ran: the
        // session deactivation standing is ours, and now wrong
        // -- it would silence the very remote play the audio
        // tier exists to allow. Reactivated below, session
        // only; the players stay paused until the user or the
        // app plays, or the clear's owed resume repays them.
        reactivateStaleSession = held && !forced && LCGuestAudioDeactivated;
        downgradeChanged = LCGuestBackgroundDowngraded != downgraded;
        suspendChanged = LCGuestBackgroundSuspended != suspended;
        LCGuestBackgroundHeld = held;
        LCGuestBackgroundForced = forced;
        LCGuestBackgroundDowngraded = downgraded;
        LCGuestBackgroundSuspended = suspended;
        if (held) LCGuestResumePending = NO;
    }
    // A clear ends the still retry's spell with the hold's:
    // the next held edge captures afresh, and a retry armed
    // under this hold must not fire under the next one, after
    // its resign. The privacy watch ends with it too, its
    // spell advanced so a queued runloop check answers
    // nothing under the next hold.
    if (!held) {
        LCGuestStillRetryArmed = NO;
        LCGuestPrivacyArmed = NO;
        LCGuestPrivacyBaseline = nil;
        LCGuestPrivacyDetected = NO;
        LCGuestPrivacyRecaptured = NO;
        LCGuestPrivacyWasInactive = NO;
        LCGuestPrivacySpell++;
    }
    if (held) {
        BOOL staleSessionReactivated = NO;
        if (reactivateStaleSession) {
            staleSessionReactivated =
                LCGuestSetAudioSessionActive(LCGuestAudioSession(), YES, 0);
            if (!staleSessionReactivated) {
                @synchronized (LCGuestPauseLock()) {
                    LCGuestAudioReactivationFailed = YES;
                }
            }
            if (staleSessionReactivated) {
                // Only a reactivation that landed discharges
                // the debt: one that failed leaves the flag
                // standing, so the next held apply -- or the
                // clear's resume -- tries again instead of the
                // session staying deactivated by us for good.
                @synchronized (LCGuestPauseLock()) {
                    LCGuestAudioDeactivated = NO;
                    LCGuestAudioCategory = nil;
                    LCGuestAudioReactivationFailed = NO;
                }
            }
        }
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest background held apply inactive=%@ audioAllowed=%@ forced=%@ staleSessionReactivated=%@",
            inactive ? @"yes" : @"no",
            audioAllowed ? @"yes" : @"no",
            forced ? @"yes" : @"no",
            staleSessionReactivated ? @"yes" : @"no"]);
        // The privacy baseline, before the pause and the
        // resign below: the visible hierarchy as the hand
        // left it, against which a mask the resign stands
        // up is new. The held edge opens a spell; a resign
        // about to be delivered later in the same spell
        // refreshes it, unless a mask was already detected
        // (whose retry must still find it new).
        if (changed) {
            LCGuestPrivacyRecordBaseline(YES);
        } else if (inactive && !LCGuestSyntheticResignStanding) {
            LCGuestPrivacyRecordBaseline(NO);
        }
        // The switcher still, before the pause and the resign
        // below: after either, the picture is the paused UI or
        // the app's own mask. The held edge captures; a plain
        // held word after it only spends the one retry an edge
        // failure armed, and spends it whatever it finds.
        if (changed) {
            LCGuestStillRetryArmed =
                !LCGuestCaptureSwitcherStill(inactive, forced,
                                             audioAllowed, NO);
        } else if (!inactive && LCGuestStillRetryArmed) {
            LCGuestStillRetryArmed = NO;
            LCGuestCaptureSwitcherStill(inactive, forced,
                                        audioAllowed, YES);
        }
        // Even unchanged: becoming active under the cards (the
        // spring-back's replay) can restart a custom player or
        // reactivate the session, and the hold standing is the
        // answer to that too. Pausing what is already paused
        // costs nothing, and an audio-to-forced flip mid-hold
        // pauses here, a remote-started player included. In
        // the audio tier the call stands and the gate inside
        // answers it.
        LCGuestPauseForBackgroundHold();
        BOOL resignDelivered = NO;
        if (inactive && !LCGuestSyntheticResignStanding) {
            // Players first, resign second: in the forced
            // tier the app's resign handler finds its player
            // already paused and remembered, and draws its
            // paused UI over it; a handler that tries to play
            // is held by the hooks. In the audio tier nothing
            // was paused, and whatever the handler plays or
            // pauses is its own call, honoured either way.
            // Standing is set before delivery so a handler
            // that somehow re-enters here cannot resign twice,
            // and taken back if nothing was delivered.
            LCGuestSyntheticResignStanding = YES;
            resignDelivered = LCGuestDeliverSyntheticResign();
            if (!resignDelivered) {
                LCGuestSyntheticResignStanding = NO;
            }
        } else if (!inactive && LCGuestSyntheticResignStanding) {
            // The gesture committed: the resign is retired
            // with no become-active in between, and the real
            // background transition the host is taking follows
            // it. Whatever the reopen later clears, it clears
            // a plain hold and resumes on the real activation.
            LCGuestSyntheticResignStanding = NO;
            LCGuestNavLog(@"[LCNav] guest synthetic resign retired, real background follows");
        }
        // The privacy mask, at its three doors: immediately
        // after the resign delivery (the handler has run,
        // in this breath), on the next runloop (a handler
        // that stands its mask up a breath later), and at
        // the plain-held commit, where the real background
        // transition's resign may have stood one up since.
        // A recapture supersedes the queued clear still
        // whole; see the watch above.
        // The plain-held commit alone, not every plain word:
        // the ladder's later words would re-read a baseline
        // a whole spell old and call the app's own rebuilt
        // full-screen layers a mask.
        BOOL plainCommit = !inactive && LCGuestPrivacyWasInactive;
        LCGuestPrivacyWasInactive = inactive;
        if (resignDelivered) {
            LCGuestPrivacyMaskCheck(@"resign", inactive, forced,
                                    audioAllowed);
            LCGuestPrivacyScheduleRunloopCheck(inactive, forced,
                                               audioAllowed);
        } else if (plainCommit) {
            LCGuestPrivacyMaskCheck(@"plain-held", inactive, forced,
                                    audioAllowed);
            LCGuestPrivacyScheduleRunloopCheck(inactive, forced,
                                               audioAllowed);
        }
        // The audio word republished under the hold as it now
        // stands: state 2, the remote-resumable paused player,
        // exists only while held in the audio tier, and the
        // suspend rung reads it standing.
        LCGuestPublishGuestAudioPlaying();
        if (changed && !inactive) {
            LCGuestLogResourceSample("held");
        }
        if (downgradeChanged && downgraded) {
            LCGuestLogResourceSample("downgrade");
            LCGuestApplyDowngrade();
        } else if (downgradeChanged && !downgraded) {
            // The ladder cancelled under a finger
            // (held-inactive) rather than by the clear: the
            // priority comes back with the word either way.
            LCGuestRestorePriority();
        }
        if (suspendChanged && suspended) {
            // Last, and returning only on the clear: by the
            // time this answers, the spell is over and the
            // clear's own apply is queued behind this one, so
            // nothing below may run on the stale word.
            LCGuestLogResourceSample("suspend");
            LCGuestSuspendSelf();
            return;
        }
    } else if (changed) {
        if (LCGuestSyntheticResignStanding) {
            LCGuestSyntheticResignStanding = NO;
            if (LCGuestInBecomeActiveSync) {
                // The commit's reopen, synced from the real
                // become-active itself: that delivery is the
                // answer to the resign, and a synthetic one
                // here would run the app's handler a second
                // time. The resume below still queues its play
                // past this delivery and reads each rate then.
                LCGuestNavLog(@"[LCNav] guest synthetic resign answered by real become-active");
            } else {
                // Spring-back: the synthetic become-active is
                // delivered first, in full, and only then does
                // the resume queue its play -- the app's handler
                // sees the player as the hold left it and makes
                // its own call before anything plays. NO from
                // the delivery (a real deactivation landed under
                // the synthetic resign) leaves the resume gated
                // on the real becoming active, as it should be.
                LCGuestDeliverSyntheticBecomeActive();
            }
        }
        // The ladder taken back with the hold: priority
        // restored (the watcher may already have, restoring
        // again answers nothing), the audio word settled, and
        // the spell's closing sample on the record.
        if (downgradeChanged || suspendChanged) {
            LCGuestRestorePriority();
        }
        LCGuestPublishGuestAudioPlaying();
        LCGuestLogResourceSample("foreground");
        LCGuestResumeFromBackgroundHold();
    } else {
        if (downgradeChanged || suspendChanged) {
            LCGuestRestorePriority();
            LCGuestPublishGuestAudioPlaying();
        }
        // An unchanged clear still answers a pending resume:
        // the host de-duplicates its signal, so a clear that
        // was posted before the guest could act on it is never
        // posted again, and this sync (becoming active asking
        // the standing state) is the last word either way.
        BOOL pending;
        @synchronized (LCGuestPauseLock()) {
            pending = LCGuestResumePending;
        }
        if (pending) LCGuestResumeFromBackgroundHold();
    }
}

/// Listen for the host's word. Retryable, not dispatch_once: a
/// registration that failed at launch used to leave this channel
/// dead for the life of the process, with the first pause simply
/// never arriving. `applyStanding` is for a retry once the app
/// is up and possibly playing; at launch a hold already standing
/// (relaunched at the desktop) is obeyed from the first play,
/// without pausing an app that has not started anything yet.
static BOOL LCGuestRegisterBackgroundHold(BOOL applyStanding) {
    if (LCGuestBackgroundStateTokenValue() != 0) return YES;
    int token = 0;
    if (notify_register_dispatch(LCGuestBackgroundStateName(), &token,
            dispatch_get_main_queue(), ^(int receivedToken) {
                uint64_t state = LC_GUEST_BACKGROUND_STATE_FOREGROUND;
                if (notify_get_state(receivedToken, &state) == NOTIFY_STATUS_OK) {
                    LCGuestApplyBackgroundState(state);
                }
            }) != NOTIFY_STATUS_OK) {
        LCGuestNavLog(@"[LCNav] guest background hold: notify registration failed, will retry on becoming active");
        return NO;
    }
    @synchronized (LCGuestPauseLock()) {
        LCGuestBackgroundStateToken = token;
    }
    uint64_t state = LC_GUEST_BACKGROUND_STATE_FOREGROUND;
    if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
        if (applyStanding) {
            LCGuestApplyBackgroundState(state);
        } else if (lc_guest_background_base_state(state)
                != LC_GUEST_BACKGROUND_STATE_FOREGROUND) {
            // Held or held inactive at launch, masked: a
            // standing foreground with the audio bit is a
            // clear and lands here never. Obeyed from the
            // first play, with no synthetic resign -- an app
            // still launching was never told it was active in
            // any words of ours, and owes no become-active.
            // Forced: that first play is blocked and
            // remembered. Audio: it passes, and a first pause
            // is honoured.
            @synchronized (LCGuestPauseLock()) {
                LCGuestBackgroundHeld = YES;
                LCGuestBackgroundForced =
                    !lc_guest_background_audio_allowed(state);
            }
        }
    }
    return YES;
}

/// The standing state, applied now rather than when its post is
/// delivered. A Darwin post is not a queue: on a spring-back the
/// clear and the scene's becoming active race on this same main
/// queue, and reading only the cached flag there re-paused a
/// guest the host had already released -- a pause/resume beat on
/// the landing, the flash sliding back. The state is the truth
/// either way, so becoming active asks it. NO when there is no
/// registration to read, and the caller falls back to the flag.
static BOOL LCGuestSyncBackgroundStateFromStanding(void) {
    int token = LCGuestBackgroundStateTokenValue();
    if (token == 0) return NO;
    uint64_t state = LC_GUEST_BACKGROUND_STATE_FOREGROUND;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) {
        return NO;
    }
    LCGuestApplyBackgroundState(state);
    return YES;
}

static void LCInstallGuestBackgroundHold(void) {
    // The audio-playing word starts at 0, posted now: a 1 a
    // previous run of this container left standing must not
    // tell the host this run is sounding before it has played
    // anything. The end observer goes in with it, before any
    // player can end unnoticed.
    LCGuestInstallAudioPlayingEndObserver();
    LCGuestPublishGuestAudioPlaying();
    LCGuestRegisterBackgroundHold(NO);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^becameActive)(NSNotification *) = ^(NSNotification *note) {
            (void)note;
            // A registration that failed at launch is retried
            // here, applying whatever stands; otherwise the
            // standing state is synced before any decision, so
            // a clear already posted is never answered with a
            // re-pause. Syncing a standing hold pauses in the
            // apply itself; syncing an unchanged clear does
            // nothing, and a resume left pending by a clear
            // that landed before activation is run below.
            LCGuestInBecomeActiveSync = YES;
            BOOL synced = LCGuestBackgroundStateTokenValue() != 0
                ? LCGuestSyncBackgroundStateFromStanding()
                : LCGuestRegisterBackgroundHold(YES);
            LCGuestInBecomeActiveSync = NO;
            if (!synced && LCGuestIsBackgroundHeld()) {
                // No state to read, and the flag says held:
                // active under a standing hold is the cards'
                // spring-back replay or a reopen the clear has
                // not reached yet, and the hold answers it.
                LCGuestPauseForBackgroundHold();
            } else if (!LCGuestIsBackgroundHeld()) {
                BOOL pending;
                @synchronized (LCGuestPauseLock()) {
                    pending = LCGuestResumePending;
                }
                if (pending) LCGuestResumeFromBackgroundHold();
            }
            if (LCGuestIsBackgroundHeld()) {
                // This observer is one handler among the app's
                // own, in no promised order: a handler running
                // after it can resume a player (or reactivate
                // the session) under a hold that still stands --
                // the commit's reopen becoming active a beat
                // before its clear, or the cards' replay. Sync
                // once more after this delivery has finished, so
                // the standing word, whichever it is by then, is
                // the last one applied: still held re-pauses what
                // the handler restarted, a clear landed meanwhile
                // resumes past the handler, rate read then.
                dispatch_async(dispatch_get_main_queue(), ^{
                    BOOL resynced = LCGuestBackgroundStateTokenValue() != 0
                        ? LCGuestSyncBackgroundStateFromStanding()
                        : NO;
                    if (!resynced && LCGuestIsBackgroundHeld()) {
                        LCGuestPauseForBackgroundHold();
                        return;
                    }
                    if (!LCGuestIsBackgroundHeld()) {
                        BOOL pending;
                        @synchronized (LCGuestPauseLock()) {
                            pending = LCGuestResumePending;
                        }
                        if (pending) LCGuestResumeFromBackgroundHold();
                    }
                });
            }
        };
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:becameActive];
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:becameActive];
    });
}

/// The player hooks, installed when AVFoundation is actually in
/// the process. The hook methods live on NSObject (below) so
/// nothing here links AVFoundation; the swizzle copies them onto
/// AVPlayer and AVAudioPlayer themselves, and only a player
/// ever receives them. Each class installs on its own word,
/// under the pause lock: image-loaded callbacks can arrive on
/// more than one thread, and two installs racing would swap a
/// hook back off. The swizzle helper itself checks both
/// methods exist with compatible signatures before exchanging,
/// so a renamed or re-typed door degrades to no hook, never a
/// crash. AVAudioPlayer's play answers BOOL where AVPlayer's
/// answers nothing, so the two play hooks are separate
/// methods with each class's own signature; pause is the one
/// door both share whole.
static void LCInstallGuestPlayerHooks(void) {
    @synchronized (LCGuestPauseLock()) {
        static BOOL playerInstalled = NO;
        static BOOL audioPlayerInstalled = NO;
        if (!playerInstalled) {
            Class playerClass = NSClassFromString(@"AVPlayer");
            if (playerClass) {
                playerInstalled = YES;
                swizzle(playerClass, @selector(play),
                        @selector(hook_lcPlayerPlay));
                swizzle(playerClass, @selector(playImmediatelyAtRate:),
                        @selector(hook_lcPlayerPlayImmediatelyAtRate:));
                swizzle(playerClass, @selector(setRate:),
                        @selector(hook_lcPlayerSetRate:));
                swizzle(playerClass, @selector(pause),
                        @selector(hook_lcPlayerPause));
            }
        }
        if (!audioPlayerInstalled) {
            Class audioPlayerClass = NSClassFromString(@"AVAudioPlayer");
            if (audioPlayerClass) {
                audioPlayerInstalled = YES;
                swizzle(audioPlayerClass, @selector(play),
                        @selector(hook_lcAudioPlayerPlay));
                swizzle(audioPlayerClass, @selector(playAtTime:),
                        @selector(hook_lcAudioPlayerPlayAtTime:));
                swizzle(audioPlayerClass, @selector(pause),
                        @selector(hook_lcPlayerPause));
                swizzle(audioPlayerClass, @selector(stop),
                        @selector(hook_lcAudioPlayerStop));
            }
        }
    }
}

static void LCGuestImageLoaded(const struct mach_header *header, intptr_t slide) {
    (void)header;
    (void)slide;
    LCInstallGuestPlayerHooks();
}

@interface NSObject (LCGuestPlayerHook)
- (void)hook_lcPlayerPlay;
- (void)hook_lcPlayerPlayImmediatelyAtRate:(float)rate;
- (void)hook_lcPlayerSetRate:(float)rate;
- (void)hook_lcPlayerPause;
- (BOOL)hook_lcAudioPlayerPlay;
- (BOOL)hook_lcAudioPlayerPlayAtTime:(double)time;
- (void)hook_lcAudioPlayerStop;
@end

@implementation NSObject (LCGuestPlayerHook)
- (void)hook_lcPlayerPlay {
    if (LCGuestNotePlayerWantsToPlay(self, 1)) return;
    LCGuestRetrySessionDebtBeforePlay();
    [self hook_lcPlayerPlay];
    // Confirmed only where the original actually started it:
    // a play that left the player still discharges nothing,
    // and its wanted entry rolls back where nothing is owed.
    if (LCGuestPlayerIsTurning(self)) {
        LCGuestConfirmPlayerStarted(self, 0);
    } else {
        LCGuestNotePlayerPlayFailed(self, 1);
    }
}
- (void)hook_lcPlayerPlayImmediatelyAtRate:(float)rate {
    // A non-finite rate is no ask at all: filtered at the
    // entry, never recorded as wanted or owed, never
    // confirmed. Under a forced hold it does not reach the
    // original either; outside one the original answers
    // for it alone.
    if (!isfinite(rate)) {
        if (!LCGuestIsBackgroundForced()) {
            [self hook_lcPlayerPlayImmediatelyAtRate:rate];
        }
        return;
    }
    // Any non-zero rate turns the player, reverse included:
    // held under a forced hold, confirmed turning outside it.
    if (rate != 0 && LCGuestNotePlayerWantsToPlay(self, rate)) return;
    // A rate of zero is a stop, whichever door it came through:
    // without this, wanted kept the old rate and a later hold
    // resurrected a player the user had stopped with setRate:0.
    if (rate == 0) LCGuestNotePlayerStopped(self);
    if (rate != 0) LCGuestRetrySessionDebtBeforePlay();
    [self hook_lcPlayerPlayImmediatelyAtRate:rate];
    if (rate != 0 && LCGuestPlayerIsTurning(self)) {
        LCGuestConfirmPlayerStarted(self, 0);
    } else if (rate != 0) {
        LCGuestNotePlayerPlayFailed(self, rate);
    }
}
- (void)hook_lcPlayerSetRate:(float)rate {
    if (!isfinite(rate)) {
        if (!LCGuestIsBackgroundForced()) {
            [self hook_lcPlayerSetRate:rate];
        }
        return;
    }
    if (rate != 0 && LCGuestNotePlayerWantsToPlay(self, rate)) return;
    if (rate == 0) LCGuestNotePlayerStopped(self);
    if (rate != 0) LCGuestRetrySessionDebtBeforePlay();
    [self hook_lcPlayerSetRate:rate];
    if (rate != 0 && LCGuestPlayerIsTurning(self)) {
        LCGuestConfirmPlayerStarted(self, 0);
    } else if (rate != 0) {
        LCGuestNotePlayerPlayFailed(self, rate);
    }
}
- (BOOL)hook_lcAudioPlayerPlay {
    float rate = LCGuestPlayerRate(self);
    if (!isfinite(rate) || rate <= 0) rate = 1;
    // Blocked by a forced hold, the play is held, not
    // refused: YES is the transparent word -- the app asked
    // to play and, as far as its own state machine is told,
    // it is playing; the owed entry the ask recorded is
    // what the clear's resume repays. No confirm and no
    // end check: nothing started.
    if (LCGuestNotePlayerWantsToPlay(self, rate)) return YES;
    LCGuestRetrySessionDebtBeforePlay();
    LCGuestRestoreSavedPositionBeforePlay(self);
    BOOL started = [self hook_lcAudioPlayerPlay];
    if (started) {
        LCGuestConfirmPlayerStarted(self, 0);
        LCGuestScheduleAudioPlayerEndCheck(self, 0);
    } else {
        LCGuestNotePlayerPlayFailed(self, rate);
    }
    return started;
}
- (BOOL)hook_lcAudioPlayerPlayAtTime:(double)time {
    float rate = LCGuestPlayerRate(self);
    if (!isfinite(rate) || rate <= 0) rate = 1;
    // Blocked: held transparently, as the plain play above.
    // The scheduled instant itself is not carried -- the
    // owed entry is a rate alone -- so the clear's resume
    // plays it then, not at the device time asked for.
    if (LCGuestNotePlayerWantsToPlay(self, rate)) return YES;
    LCGuestRetrySessionDebtBeforePlay();
    LCGuestRestoreSavedPositionBeforePlay(self);
    double delay = 0;
    if (isfinite(time)
            && [self respondsToSelector:@selector(deviceCurrentTime)]) {
        double deviceNow = ((double (*)(id, SEL))objc_msgSend)(
            self, @selector(deviceCurrentTime));
        if (isfinite(deviceNow)) delay = MAX(0, time - deviceNow);
    }
    BOOL started = [self hook_lcAudioPlayerPlayAtTime:time];
    if (started) {
        // The deadline is recorded at confirm, from the
        // delay this ask actually scheduled.
        LCGuestConfirmPlayerStarted(self, delay);
        LCGuestScheduleAudioPlayerEndCheck(self, delay);
    } else {
        LCGuestNotePlayerPlayFailed(self, rate);
    }
    return started;
}
- (void)hook_lcAudioPlayerStop {
    // An explicit stop resets the player: honoured as the
    // app's own word turning or not, outside a forced hold.
    LCGuestNotePlayerStoppedExplicit(self, YES);
    [self hook_lcAudioPlayerStop];
}
- (void)hook_lcPlayerPause {
    // A pause over a schedule still ahead of its deadline
    // cancels that schedule by stop, position saved, before
    // the original pause; the stop hook has already settled
    // turning, publish and wanted for it.
    if (LCGuestCancelScheduledAudioPlayerForPause(self)) {
        [self hook_lcPlayerPause];
        return;
    }
    // A pause the app takes while fully active, or while
    // audio-held over a player actually turning (the remote
    // pause), is the user's (or the app's own choice in front
    // of them): the player stops being wanted, and no reopen
    // resumes it. A pause under a forced hold, or while
    // resigning/backgrounding with no hold standing, is the
    // lifecycle's: wanted stands, so the hold -- whenever its
    // signal lands -- still remembers a player that was
    // playing when the window was taken away. The fully-active
    // test is the shared one: a background second scene no
    // longer makes a user pause look like a lifecycle pause.
    LCGuestNotePlayerStopped(self);
    [self hook_lcPlayerPause];
}
@end

__attribute__((constructor))
static void UIKitGuestHooksInit() {
    if(!NSUserDefaults.lcGuestAppId) return;
    swizzle(UIApplication.class, @selector(_applicationOpenURLAction:payload:origin:), @selector(hook__applicationOpenURLAction:payload:origin:));
    swizzle(UIApplication.class, @selector(_connectUISceneFromFBSScene:transitionContext:), @selector(hook__connectUISceneFromFBSScene:transitionContext:));
    swizzle(UIApplication.class, @selector(openURL:options:completionHandler:), @selector(hook_openURL:options:completionHandler:));
    swizzle(UIApplication.class, @selector(canOpenURL:), @selector(hook_canOpenURL:));
    swizzle(UIApplication.class, @selector(setDelegate:), @selector(hook_setDelegate:));
    swizzle(UIScene.class, @selector(scene:didReceiveActions:fromTransitionContext:), @selector(hook_scene:didReceiveActions:fromTransitionContext:));
    swizzle(UIScene.class, @selector(openURL:options:completionHandler:), @selector(hook_openURL:options:completionHandler:));
    // Only an app in a multitasking window has one to bring forward.
    if (NSUserDefaults.isLiveProcess) {
        swizzle(UIApplication.class, @selector(sendEvent:), @selector(hook_sendEvent:));
        // The app's screen-awake ask, for the host that owns the
        // idle timer (see LCGuestPublishKeepScreenAwake).
        // LiveProcess only: a classic guest is the app on screen
        // itself and its own idleTimerDisabled already acts.
        // Reset first, so a 1 a previous run of this container
        // left standing never keeps the screen awake before this
        // run asks. The constructor runs before any app code, so
        // no early setter of this run can be overwritten by the
        // reset; the first real ask publishes over it.
        swizzle(UIApplication.class, @selector(setIdleTimerDisabled:),
                @selector(hook_setIdleTimerDisabled:));
        LCGuestPublishKeepScreenAwake(NO);
        // Keep the host's left-edge arbitration current. LiveProcess only: a
        // classic guest has no window and no edge sensors to answer for.
        // Reset first, so a state a previous run of this container left behind
        // never claims an edge before this run has shown anything.
        int navToken = 0;
        if (notify_register_check(LCGuestNavStateName(), &navToken) == NOTIFY_STATUS_OK) {
            notify_set_state(navToken, LC_GUEST_NAV_STATE_UNKNOWN);
            notify_post(LCGuestNavStateName());
        }
        void (^republish)(NSNotification *) = ^(NSNotification *note) {
            (void)note;
            LCPublishGuestNavState(YES);
            LCScheduleGuestOrientationEvaluation(@"become-active");
            // The screen-awake word, republished from the app's
            // own current value: the getter is not hooked, so
            // this reads exactly what the app last set, and a
            // publish that failed earlier -- the install reset
            // to 0, or a setter's 1 or 0 -- is retried here
            // instead of standing stale until the app happens
            // to set it again. An unchanged word posts nothing,
            // so the ordinary become-active costs one compare.
            // This observer is the constructor's one
            // registration, shared with the nav/orientation
            // republish above; nothing polls.
            LCGuestPublishKeepScreenAwake(
                [UIApplication.sharedApplication isIdleTimerDisabled]);
        };
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidBecomeActiveNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:republish];
        [NSNotificationCenter.defaultCenter addObserverForName:UISceneDidActivateNotification
                                                        object:nil
                                                         queue:NSOperationQueue.mainQueue
                                                    usingBlock:republish];
        swizzle(UIViewController.class, @selector(viewDidAppear:), @selector(hook_viewDidAppear:));
        swizzle(UIViewController.class, @selector(viewDidDisappear:), @selector(hook_viewDidDisappear:));
        // The guest's desired orientation, for the host to turn to
        // full screen (see LCEvaluateGuestOrientation). Reset first,
        // like the nav state: a landscape a previous run left
        // standing must not turn the host before this run asks.
        int orientationToken = 0;
        if (notify_register_check(LCGuestOrientationStateName(), &orientationToken) == NOTIFY_STATUS_OK) {
            notify_set_state(orientationToken, 0);
            notify_post(LCGuestOrientationStateName());
        }
        swizzle(UIWindowScene.class, @selector(requestGeometryUpdateWithPreferences:errorHandler:),
                @selector(hook_requestGeometryUpdateWithPreferences:errorHandler:));
        if ([UIViewController instancesRespondToSelector:@selector(setNeedsUpdateOfSupportedInterfaceOrientations)]) {
            swizzle(UIViewController.class, @selector(setNeedsUpdateOfSupportedInterfaceOrientations),
                    @selector(hook_setNeedsUpdateOfSupportedInterfaceOrientations));
        }
        swizzleClassMethod(UIViewController.class, @selector(attemptRotationToDeviceOrientation),
                           @selector(hook_attemptRotationToDeviceOrientation));
        // The pre-iOS-16 forced rotation players still use, often
        // through KVC, which lands in this setter. Only where it
        // exists; the swizzle helper leaves it alone otherwise.
        if ([UIDevice instancesRespondToSelector:@selector(setOrientation:)]) {
            swizzle(UIDevice.class, @selector(setOrientation:), @selector(hook_setOrientation:));
        }
        // The two-tier hold a maximized commit asks for (see
        // LCGuestApplyBackgroundState): listen for the host's
        // word, and hook the players whenever AVFoundation
        // loads -- now, if it already has, and on each image
        // after, for a guest that only loads it at first play.
        LCInstallGuestBackgroundHold();
        LCInstallGuestPlayerHooks();
        _dyld_register_func_for_add_image(LCGuestImageLoaded);
    }
    NSInteger LCOrientationLockDirection = [NSUserDefaults.guestAppInfo[@"LCOrientationLock"] integerValue];
    if(LCOrientationLockDirection != 0 && [UIDevice.currentDevice userInterfaceIdiom] == UIUserInterfaceIdiomPhone) {
        switch (LCOrientationLockDirection) {
            case 1:
                LCOrientationLock = UIInterfaceOrientationLandscapeRight;
                break;
            case 2:
                LCOrientationLock = UIInterfaceOrientationPortrait;
                break;
            default:
                break;
        }
        if(!NSUserDefaults.isLiveProcess && LCOrientationLock != UIInterfaceOrientationUnknown) {
//            swizzle(UIApplication.class, @selector(_handleDelegateCallbacksWithOptions:isSuspended:restoreState:), @selector(hook__handleDelegateCallbacksWithOptions:isSuspended:restoreState:));
            LCInstallFBSSceneParametersOrientationHook();
            swizzle(UIViewController.class, @selector(__supportedInterfaceOrientations), @selector(hook___supportedInterfaceOrientations));
            swizzle(UIViewController.class, @selector(shouldAutorotateToInterfaceOrientation:), @selector(hook_shouldAutorotateToInterfaceOrientation:));
            swizzle(UIWindow.class, @selector(setAutorotates:forceUpdateInterfaceOrientation:), @selector(hook_setAutorotates:forceUpdateInterfaceOrientation:));
        }

    }
}

NSString* findDefaultContainerWithBundleId(NSString* bundleId) {
    // find app's default container
    NSString *appGroupPath = [NSUserDefaults lcAppGroupPath];
    NSString* appGroupFolder = [appGroupPath stringByAppendingPathComponent:@"Ncontainer"];
    
    NSString* bundleInfoPath = [NSString stringWithFormat:@"%@/Applications/%@/LCAppInfo.plist", appGroupFolder, bundleId];
    NSDictionary* infoDict = [NSDictionary dictionaryWithContentsOfFile:bundleInfoPath];
    if(!infoDict) {
        NSString* lcDocFolder = [[NSString stringWithUTF8String:getenv("LC_HOME_PATH")] stringByAppendingPathComponent:@"Documents"];
        
        bundleInfoPath = [NSString stringWithFormat:@"%@/Applications/%@/LCAppInfo.plist", lcDocFolder, bundleId];
        infoDict = [NSDictionary dictionaryWithContentsOfFile:bundleInfoPath];
    }
    
    return infoDict[@"LCDataUUID"];
}

void forEachInstalledNotCurrentLC(BOOL isFree, void (^block)(NSString* scheme, BOOL* isBreak)) {
    for(NSString* scheme in [NSClassFromString(@"LCSharedUtils") lcUrlSchemes]) {
        if([scheme isEqualToString:NSUserDefaults.lcAppUrlScheme]) {
            continue;
        }
        BOOL isInstalled = [UIApplication.sharedApplication canOpenURL:[NSURL URLWithString: [NSString stringWithFormat: @"%@://", scheme]]];
        if(!isInstalled) {
            continue;
        }
        BOOL isBreak = false;
        if(isFree && [NSClassFromString(@"LCSharedUtils") isLCSchemeInUse:scheme]) {
            continue;
        }
        block(scheme, &isBreak);
        if(isBreak) {
            return;
        }
    }
}

void LCShowSwitchAppConfirmation(NSURL *url, NSString* bundleId, bool isSharedApp) {
    NSURLComponents* newUrlComp = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    
    // check if there's any free LiveContainer to run the app
    if(isSharedApp) {
        __block BOOL anotherLCLaunched = false;
        forEachInstalledNotCurrentLC(YES, ^(NSString * scheme, BOOL* isBreak) {
            newUrlComp.scheme = scheme;
            [UIApplication.sharedApplication openURL:newUrlComp.URL options:@{} completionHandler:nil];
            *isBreak = YES;
            anotherLCLaunched = YES;
            return;
        });
        if(anotherLCLaunched) {
            return;
        }
    }
    
    // if LCSwitchAppWithoutAsking is enabled we directly open the app in current lc
    // In the app group, so apps in multitasking windows, which run in the
    // LiveProcess extension, read it too.
    if ([NSUserDefaults.lcSharedDefaults boolForKey:@"LCSwitchAppWithoutAsking"]) {
        [NSClassFromString(@"LCSharedUtils") launchToGuestAppWithURL:url];
        return;
    }

    NSString *message = [@"lc.guestTweak.appSwitchTip %@" localizeWithFormat:bundleId];
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Ncontainer" message:message preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* okAction = [UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        [NSClassFromString(@"LCSharedUtils") launchToGuestAppWithURL:url];
        window.windowScene = nil;
    }];
    [alert addAction:okAction];
    
    if(isSharedApp) {
        forEachInstalledNotCurrentLC(NO, ^(NSString * scheme, BOOL* isBreak) {
            UIAlertAction* openlcAction = [UIAlertAction actionWithTitle:[@"lc.guestTweak.openInLc %@" localizeWithFormat:scheme] style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
                newUrlComp.scheme = scheme;
                [UIApplication.sharedApplication openURL:newUrlComp.URL options:@{} completionHandler:nil];
                window.windowScene = nil;
            }];
            [alert addAction:openlcAction];
        });
    }
    
    UIAlertAction* cancelAction = [UIAlertAction actionWithTitle:@"lc.common.cancel".loc style:UIAlertActionStyleCancel handler:^(UIAlertAction * action) {
        window.windowScene = nil;
    }];
    [alert addAction:cancelAction];
    window.rootViewController = [UIViewController new];
    window.windowLevel = UIApplication.sharedApplication.windows.lastObject.windowLevel + 1;
    window.windowScene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    [window makeKeyAndVisible];
    [window.rootViewController presentViewController:alert animated:YES completion:nil];
    objc_setAssociatedObject(alert, @"window", window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void LCShowAlert(NSString* message) {
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Ncontainer" message:message preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* okAction = [UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        window.windowScene = nil;
    }];
    [alert addAction:okAction];
    window.rootViewController = [UIViewController new];
    window.windowLevel = UIApplication.sharedApplication.windows.lastObject.windowLevel + 1;
    window.windowScene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    [window makeKeyAndVisible];
    [window.rootViewController presentViewController:alert animated:YES completion:nil];
    objc_setAssociatedObject(alert, @"window", window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

void LCShowAppNotFoundAlert(NSString* bundleId) {
    LCShowAlert([@"lc.guestTweak.error.bundleNotFound %@" localizeWithFormat: bundleId]);
}

void openUniversalLink(NSString* decodedUrl) {
    NSURL* urlToOpen = [NSURL URLWithString: decodedUrl];
    if(![urlToOpen.scheme isEqualToString:@"https"] && ![urlToOpen.scheme isEqualToString:@"http"]) {
        NSData *data = [decodedUrl dataUsingEncoding:NSUTF8StringEncoding];
        NSString *encodedUrl = [data base64EncodedStringWithOptions:0];
        
        NSString* finalUrl = [NSString stringWithFormat:@"%@://open-url?url=%@", NSUserDefaults.lcAppUrlScheme, encodedUrl];
        NSURL* url = [NSURL URLWithString: finalUrl];
        
        [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
        return;
    }
    
    UIActivityContinuationManager* uacm = [[UIApplication sharedApplication] _getActivityContinuationManager];
    NSUserActivity* activity = [[NSUserActivity alloc] initWithActivityType:NSUserActivityTypeBrowsingWeb];
    activity.webpageURL = urlToOpen;
    NSDictionary* dict = @{
        @"UIApplicationLaunchOptionsUserActivityKey": activity,
        @"UICanvasConnectionOptionsUserActivityKey": activity,
        @"UIApplicationLaunchOptionsUserActivityIdentifierKey": NSUUID.UUID.UUIDString,
        @"UINSUserActivitySourceApplicationKey": @"com.apple.mobilesafari",
        @"UIApplicationLaunchOptionsUserActivityTypeKey": NSUserActivityTypeBrowsingWeb,
        @"_UISceneConnectionOptionsUserActivityTypeKey": NSUserActivityTypeBrowsingWeb,
        @"_UISceneConnectionOptionsUserActivityKey": activity,
        @"UICanvasConnectionOptionsUserActivityTypeKey": NSUserActivityTypeBrowsingWeb
    };
    
    [uacm handleActivityContinuation:dict isSuspended:nil];
}

void LCOpenWebPage(NSString* webPageUrlString, NSString* originalUrl) {
    if ([NSUserDefaults.lcSharedDefaults boolForKey:@"LCOpenWebPageWithoutAsking"]) {
        openUniversalLink(webPageUrlString);
        return;
    }
    
    NSURLComponents* newUrlComp = [NSURLComponents componentsWithString:originalUrl];
    __block BOOL anotherLCLaunched = false;
    forEachInstalledNotCurrentLC(YES, ^(NSString * scheme, BOOL* isBreak) {
        newUrlComp.scheme = scheme;
        [UIApplication.sharedApplication openURL:newUrlComp.URL options:@{} completionHandler:nil];
        *isBreak = YES;
        anotherLCLaunched = YES;
        return;
    });
    if(anotherLCLaunched) {
        return;
    }
    
    NSString *message = @"lc.guestTweak.openWebPageTip".loc;
    UIWindow *window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Ncontainer" message:message preferredStyle:UIAlertControllerStyleAlert];
    UIAlertAction* okAction = [UIAlertAction actionWithTitle:@"lc.common.ok".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        [NSClassFromString(@"LCSharedUtils") setWebPageUrlForNextLaunch:webPageUrlString];
        [NSClassFromString(@"LCSharedUtils") launchToGuestAppWithClassicMode:0];
    }];
    [alert addAction:okAction];
    UIAlertAction* openNowAction = [UIAlertAction actionWithTitle:@"lc.guestTweak.openInCurrentApp".loc style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
        openUniversalLink(webPageUrlString);
        window.windowScene = nil;
    }];

    forEachInstalledNotCurrentLC(NO, ^(NSString * scheme, BOOL* isBreak) {
        UIAlertAction* openlc2Action = [UIAlertAction actionWithTitle:[@"lc.guestTweak.openInLc %@" localizeWithFormat:scheme] style:UIAlertActionStyleDefault handler:^(UIAlertAction * action) {
            newUrlComp.scheme = scheme;
            [UIApplication.sharedApplication openURL:newUrlComp.URL options:@{} completionHandler:nil];
            window.windowScene = nil;
        }];
        [alert addAction:openlc2Action];
    });
    
    [alert addAction:openNowAction];
    UIAlertAction* cancelAction = [UIAlertAction actionWithTitle:@"lc.common.cancel".loc style:UIAlertActionStyleCancel handler:^(UIAlertAction * action) {
        window.windowScene = nil;
    }];
    [alert addAction:cancelAction];
    window.rootViewController = [UIViewController new];
    window.windowLevel = UIApplication.sharedApplication.windows.lastObject.windowLevel + 1;
    window.windowScene = (id)UIApplication.sharedApplication.connectedScenes.anyObject;
    [window makeKeyAndVisible];
    [window.rootViewController presentViewController:alert animated:YES completion:nil];
    objc_setAssociatedObject(alert, @"window", window, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    

}

void authenticateUser(void (^completion)(BOOL success, NSError *error)) {
    LAContext *context = [[LAContext alloc] init];
    NSError *error = nil;

    if ([context canEvaluatePolicy:LAPolicyDeviceOwnerAuthentication error:&error]) {
        NSString *reason = @"lc.utils.requireAuthentication".loc;

        // Evaluate the policy for both biometric and passcode authentication
        [context evaluatePolicy:LAPolicyDeviceOwnerAuthentication
                localizedReason:reason
                          reply:^(BOOL success, NSError * _Nullable evaluationError) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (success) {
                    completion(YES, nil);
                } else {
                    completion(NO, evaluationError);
                }
            });
        }];
    } else {
        dispatch_async(dispatch_get_main_queue(), ^{
            if([error code] == LAErrorPasscodeNotSet) {
                completion(YES, nil);
            } else {
                completion(NO, error);
            }
        });
    }
}

void handleLiveContainerLaunch(NSString* bundleName, NSString* containerFolderName, NSURL* url) {
    // check if there are other LCs is running this app
        NSString* runningLC = [NSClassFromString(@"LCSharedUtils") getContainerUsingLCSchemeWithFolderName:containerFolderName];
        // the app is running in an lc, that lc is not me, also is not my avatar
        if(runningLC) {
            if([runningLC hasSuffix:@"liveprocess"]) {
                runningLC = runningLC.stringByDeletingPathExtension;
            }
            // The link goes to that LiveContainer as it arrived, only under
            // its scheme, so what it asks for beyond the app and container
            // -- opening with JIT (jit=true), a URL for the app to open --
            // is still asked for there.
            NSURLComponents* forwarded = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
            forwarded.scheme = runningLC;
            BOOL namesContainer = NO;
            for (NSURLQueryItem* queryItem in forwarded.queryItems) {
                if ([queryItem.name isEqualToString:@"container-folder-name"]) {
                    namesContainer = YES;
                }
            }
            if (!namesContainer && containerFolderName) {
                forwarded.queryItems = [forwarded.queryItems ?: @[] arrayByAddingObject:
                    [NSURLQueryItem queryItemWithName:@"container-folder-name" value:containerFolderName]];
            }
            [UIApplication.sharedApplication openURL:forwarded.URL options:@{} completionHandler:nil];
            return;
        }
        
        bool isSharedApp = false;
        NSBundle* bundle = [NSClassFromString(@"LCSharedUtils") findBundleWithBundleId: bundleName isSharedAppOut:&isSharedApp];
        NSDictionary* lcAppInfo;
        if(bundle) {
            lcAppInfo = [NSDictionary dictionaryWithContentsOfURL:[bundle URLForResource:@"LCAppInfo" withExtension:@"plist"]];
        }
        
        if(!bundle || ([lcAppInfo[@"isHidden"] boolValue] && [NSUserDefaults.lcSharedDefaults boolForKey:@"LCStrictHiding"])) {
            LCShowAppNotFoundAlert(bundleName);
        } else if ([lcAppInfo[@"isLocked"] boolValue]) {
            // need authentication
            authenticateUser(^(BOOL success, NSError *error) {
                if (success) {
                    LCShowSwitchAppConfirmation(url, bundleName, isSharedApp);
                } else {
                    if ([error.domain isEqualToString:LAErrorDomain]) {
                        if (error.code != LAErrorUserCancel) {
                            NSLog(@"[LC] Authentication Error: %@", error.localizedDescription);
                        }
                    } else {
                        NSLog(@"[LC] Authentication Error: %@", error.localizedDescription);
                    }
                }
            });
        } else {
            LCShowSwitchAppConfirmation(url, bundleName, isSharedApp);
        }
    
}

BOOL shouldRedirectOpenURLToHost(NSURL* url) {
    NSUserDefaults *ud = NSUserDefaults.lcSharedDefaults;
    return NSUserDefaults.isLiveProcess &&
    [ud boolForKey:@"LCRedirectURLToHost"] &&
    [[ud arrayForKey:@"LCGuestURLSchemes"] containsObject:url.scheme];
}
BOOL canAppOpenItself(NSURL* url) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSDictionary *infoDictionary = [[NSBundle mainBundle] infoDictionary];
        NSArray *urlTypes = [infoDictionary objectForKey:@"CFBundleURLTypes"];
        LCSupportedUrlSchemes = [[NSMutableArray alloc] init];
        for (NSDictionary *urlType in urlTypes) {
            NSArray *schemes = [urlType objectForKey:@"CFBundleURLSchemes"];
            for(NSString* scheme in schemes) {
                [LCSupportedUrlSchemes addObject:[scheme lowercaseString]];
            }
        }
    });
    return [LCSupportedUrlSchemes containsObject:[url.scheme lowercaseString]];
}

// Whether a URL uses one of the schemes the host app's own Info.plist
// declares. Any app can declare those schemes too, so links on them carry
// nothing secret. They are for the host app and never reach the guest app.
static BOOL LCIsHostOwnURL(NSURL *url) {
    static NSSet<NSString *> *hostSchemes = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSBundle *bundle = NSUserDefaults.lcMainBundle;
        if([bundle.bundlePath.pathExtension isEqualToString:@"appex"]) {
            NSURL *appURL = bundle.bundleURL.URLByDeletingLastPathComponent.URLByDeletingLastPathComponent;
            bundle = [NSBundle bundleWithURL:appURL] ?: bundle;
        }
        NSMutableSet<NSString *> *schemes = [NSMutableSet new];
        id urlTypes = bundle.infoDictionary[@"CFBundleURLTypes"];
        if([urlTypes isKindOfClass:NSArray.class]) {
            for(id urlType in urlTypes) {
                id list = [urlType isKindOfClass:NSDictionary.class] ? urlType[@"CFBundleURLSchemes"] : nil;
                if(![list isKindOfClass:NSArray.class]) {
                    continue;
                }
                for(id scheme in list) {
                    if([scheme isKindOfClass:NSString.class]) {
                        [schemes addObject:[scheme lowercaseString]];
                    }
                }
            }
        }
        hostSchemes = schemes;
    });
    return url.scheme.length > 0 && [hostSchemes containsObject:url.scheme.lowercaseString];
}

typedef NS_ENUM(NSInteger, LCControlAppURLHandling) {
    LCControlAppURLHandlingPassThrough,
    LCControlAppURLHandlingReplaceURL,
    LCControlAppURLHandlingStop,
};

static NSString* LCDecodedURLStringFromControlURL(NSURL *url) {
    NSURLComponents* lcUrl = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
    NSString* realUrlEncoded = nil;
    for(NSURLQueryItem *queryItem in lcUrl.queryItems) {
        if([queryItem.name isEqualToString:@"url"]) {
            realUrlEncoded = queryItem.value;
            break;
        }
    }
    if(!realUrlEncoded) {
        realUrlEncoded = lcUrl.queryItems.firstObject.value;
    }
    if(!realUrlEncoded) {
        return nil;
    }
    NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:realUrlEncoded options:0];
    if(!decodedData) {
        return nil;
    }
    return [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];
}

static void resolveLaunchExtensionFileBookmark(void) {
    NSData* bookmarkData = [NSUserDefaults.lcSharedDefaults dataForKey:@"LCLaunchExtensionFileBookmark"];
    if(!bookmarkData) {
        return;
    }
    BOOL isStale = NO;
    NSError* error = nil;
    NSURL* resolvedURL = [NSURL URLByResolvingBookmarkData:bookmarkData
                                                   options:(1UL << 10)
                                             relativeToURL:nil
                                       bookmarkDataIsStale:&isStale
                                                     error:&error];
    if(!resolvedURL) {
        NSLog(@"[LC] Failed to resolve shared file bookmark: %@", error.localizedDescription);
    }
    [NSUserDefaults.lcSharedDefaults removeObjectForKey:@"LCLaunchExtensionFileBookmark"];
    
}

static LCControlAppURLHandling LCHandleControlAppURL(NSURL *url, NSString** modifiedURLStr) {
    if(!url || url.isFileURL) {
        return LCControlAppURLHandlingPassThrough;
    }

    NSString *lcScheme = NSUserDefaults.lcAppUrlScheme;
    // pass through any url that should not be handled by current lc
    if(![url.scheme isEqualToString:lcScheme] && !LCIsHostOwnURL(url)) {
        return LCControlAppURLHandlingPassThrough;
    }
    NSString* urlHost = url.host;
    
    if([urlHost isEqualToString:@"ncontainer-relaunch"]) {
        return LCControlAppURLHandlingStop;
    }
    
    if([urlHost isEqualToString:@"ncontainer-launch"]) {
        // If it's not current app, then switch, otherwise check if we need to open the url
        NSString* bundleName = nil;
        NSString* openUrl = nil;
        NSString* containerFolderName = nil;
        NSURLComponents* components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
        for (NSURLQueryItem* queryItem in components.queryItems) {
            if ([queryItem.name isEqualToString:@"bundle-name"]) {
                bundleName = queryItem.value;
            } else if ([queryItem.name isEqualToString:@"open-url"]) {
                NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:queryItem.value options:0];
                openUrl = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];
            } else if ([queryItem.name isEqualToString:@"container-folder-name"]) {
                containerFolderName = queryItem.value;
            }
        }
        
        // launch to LiveContainerUI
        if([bundleName isEqualToString:@"ui"]) {
            LCShowSwitchAppConfirmation(url, @"Ncontainer", false);
            return LCControlAppURLHandlingStop;
        }
        
        NSString* containerId = [NSString stringWithUTF8String:getenv("HOME")].lastPathComponent;
        if(!containerFolderName) {
            containerFolderName = findDefaultContainerWithBundleId(bundleName);
        }
        // current bundlename and container folder name matches
        if ([bundleName isEqualToString:NSBundle.mainBundle.bundlePath.lastPathComponent] && [containerId isEqualToString:containerFolderName]) {
            if(openUrl) {
                if([openUrl hasPrefix:@"file:"]) {
                    resolveLaunchExtensionFileBookmark();
                    *modifiedURLStr = openUrl;
                    return LCControlAppURLHandlingReplaceURL;
                } else {
                    openUniversalLink(openUrl);
                }
            }
        } else {
            handleLiveContainerLaunch(bundleName, containerFolderName, url);
        }
        
        return LCControlAppURLHandlingStop;
    }

    if([urlHost isEqualToString:@"open-web-page"]) {
        NSString *decodedUrl = LCDecodedURLStringFromControlURL(url);
        if(decodedUrl) {
            LCOpenWebPage(decodedUrl, url.absoluteString);
        }
        return LCControlAppURLHandlingStop;
    }

    if([urlHost isEqualToString:@"open-url"]) {
        NSString *decodedUrl = LCDecodedURLStringFromControlURL(url);
        if(!decodedUrl) {
            return LCControlAppURLHandlingStop;
        }
        // it's a Universal link, let's call -[UIActivityContinuationManager handleActivityContinuation:isSuspended:]
        if([decodedUrl hasPrefix:@"https"]) {
            openUniversalLink(decodedUrl);
            return LCControlAppURLHandlingStop;
        }
        *modifiedURLStr = decodedUrl;
        return LCControlAppURLHandlingReplaceURL;
    }

    if([urlHost isEqualToString:@"install"]) {
        LCShowAlert(@"lc.guestTweak.restartToInstall".loc);
        return LCControlAppURLHandlingStop;
    }

    // A certificate link holds a private key, so only Ncontainer's own
    // screens take it, after asking.
    if([urlHost isEqualToString:@"certificate"]) {
        LCShowAlert(@"nc.guestTweak.restartToImportCertificate".loc);
        return LCControlAppURLHandlingStop;
    }


    return LCControlAppURLHandlingStop;
}

// Handler for AppDelegate
@implementation UIApplication(LiveContainerHook)
/// A touch beginning on the app brings its multitasking window to the front,
/// as a touch on the window's title bar does.
- (void)hook_sendEvent:(UIEvent *)event {
    [self hook_sendEvent:event];
    if (event.type != UIEventTypeTouches) {
        return;
    }
    for (UITouch *touch in event.allTouches) {
        if (touch.phase == UITouchPhaseBegan) {
            LCPostWindowTouched();
            LCRefreshGuestNavStateOnTouch();
            return;
        }
    }
}

/// The app's screen-awake ask, mirrored to the host (see
/// LCGuestPublishKeepScreenAwake): the original setter runs
/// first and whole, so the app's own idleTimerDisabled -- and
/// the getter, which is not hooked -- read exactly what the
/// app set, and only then is the new word published. Setter
/// and publish stand under the one lock together, so asks
/// racing on two threads cannot publish out of order and
/// leave the host holding the older word.
- (void)hook_setIdleTimerDisabled:(BOOL)disabled {
    @synchronized (LCGuestPauseLock()) {
        [self hook_setIdleTimerDisabled:disabled];
        LCGuestPublishKeepScreenAwake(disabled);
    }
}

- (void)hook__applicationOpenURLAction:(id)action payload:(NSDictionary *)payload origin:(id)origin {
    NSURL *url = [NSURL URLWithString:payload[UIApplicationLaunchOptionsURLKey]];
    NSString* replacementURLString = nil;
    LCControlAppURLHandling decision = LCHandleControlAppURL(url, &replacementURLString);
    if(decision == LCControlAppURLHandlingStop) {
        return;
    }
    if(decision == LCControlAppURLHandlingReplaceURL) {
        NSMutableDictionary* newPayload = [payload mutableCopy];
        newPayload[UIApplicationLaunchOptionsURLKey] = replacementURLString;
        [self hook__applicationOpenURLAction:action payload:newPayload origin:origin];
        return;
    }
    [self hook__applicationOpenURLAction:action payload:payload origin:origin];
}

- (void)hook__connectUISceneFromFBSScene:(id)scene transitionContext:(UIApplicationSceneTransitionContext*)context {
#if !TARGET_OS_MACCATALYST
    NSString* decodedUrlStr = launchURLProcessed ? nil : NSUserDefaults.lcLaunchURL;
    launchURLProcessed = YES;
    NSString* urlStr;
        
    if(!decodedUrlStr && context.payload && (urlStr = context.payload[UIApplicationLaunchOptionsURLKey])) {
        do {
            if([urlStr hasPrefix:[NSString stringWithFormat: @"%@://open-url", NSUserDefaults.lcAppUrlScheme]]) {
                NSURLComponents* lcUrl = [NSURLComponents componentsWithString:urlStr];
                NSString* realUrlEncoded = lcUrl.queryItems[0].value;
                if(!realUrlEncoded) break;
                // Convert the base64 encoded url into String
                NSData *decodedData = [[NSData alloc] initWithBase64EncodedString:realUrlEncoded options:0];
                decodedUrlStr = [[NSString alloc] initWithData:decodedData encoding:NSUTF8StringEncoding];
            } else if([urlStr hasPrefix:NSUserDefaults.lcAppUrlScheme] || LCIsHostOwnURL([NSURL URLWithString:urlStr])) {
                context.payload = nil;
                context.actions = nil;
            }
        } while (0);
    }
    
    do {
        if(!decodedUrlStr) break;
        NSURL* decodedUrl = [NSURL URLWithString:decodedUrlStr];
        if(decodedUrl.isFileURL) {
            resolveLaunchExtensionFileBookmark();
        }
        
        NSMutableDictionary* newDict = [context.payload mutableCopy];
        if(!newDict) newDict = [NSMutableDictionary new];
        newDict[UIApplicationLaunchOptionsURLKey] = decodedUrlStr;
        context.payload = newDict;
        
        
        UIOpenURLAction *urlAction = nil;
        for (id obj in context.actions.allObjects) {
            if ([obj isKindOfClass:UIOpenURLAction.class]) {
                urlAction = obj;
                break;
            }
        }
        
        NSMutableSet *newActions = context.actions.mutableCopy;
        if(newActions && urlAction) {
            [newActions removeObject:urlAction];
        }
        if(!newActions) newActions = [NSMutableSet new];
        
        UIOpenURLAction *newUrlAction = [[UIOpenURLAction alloc] initWithURL:decodedUrl];
        [newActions addObject:newUrlAction];
        context.actions = newActions;
        
    } while(0);
    
#endif
    [self hook__connectUISceneFromFBSScene:scene transitionContext:context];
}

- (void)hook_openURL:(NSURL *)url options:(NSDictionary<NSString *,id> *)options completionHandler:(void (^)(_Bool))completion {
    BOOL openSelf = canAppOpenItself(url);
    BOOL redirectToHost = shouldRedirectOpenURLToHost(url);
    if(openSelf || redirectToHost) {
        NSString* schemeToUse = openSelf ? NSUserDefaults.lcAppUrlScheme : [NSClassFromString(@"LCSharedUtils") hostAppUrlScheme];
        NSData *data = [url.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
        NSString *encodedUrl = [data base64EncodedStringWithOptions:0];
        NSString* finalUrlStr = [NSString stringWithFormat:@"%@://open-url?url=%@", schemeToUse, encodedUrl];
        NSURL* finalUrl = [NSURL URLWithString:finalUrlStr];
        [self hook_openURL:finalUrl options:options completionHandler:completion];
    } else {
        [self hook_openURL:url options:options completionHandler:completion];
    }
}
- (BOOL)hook_canOpenURL:(NSURL *) url {
    return canAppOpenItself(url) || shouldRedirectOpenURLToHost(url) || [self hook_canOpenURL:url];
}

- (void)hook_setDelegate:(id<UIApplicationDelegate>)delegate {
    if(![delegate respondsToSelector:@selector(application:configurationForConnectingSceneSession:options:)]) {
        // Fix old apps black screen when UIApplicationSupportsMultipleScenes is YES
        swizzle(UIWindow.class, @selector(makeKeyAndVisible), @selector(hook_makeKeyAndVisible));
        swizzle(UIWindow.class, @selector(makeKeyWindow), @selector(hook_makeKeyWindow));
        swizzle(UIWindow.class, @selector(setHidden:), @selector(hook_setHidden:));
        // Fix apps that do not support UISceneDelegate getting 0 status bar frame
        swizzle(UIApplication.class, @selector(statusBarFrame), @selector(hook_statusBarFrame));
    }
    [self hook_setDelegate:delegate];
}

+ (BOOL)_wantsApplicationBehaviorAsExtension {
    // Fix LiveProcess: Make _UIApplicationWantsExtensionBehavior return NO so delegate code runs in the run loop
    return YES;
}

- (CGRect)hook_statusBarFrame {
    UIStatusBarManager* manager = [(UIWindowScene*)(UIApplication.sharedApplication.connectedScenes.anyObject) statusBarManager];
    if(manager) {
        return manager.statusBarFrame;
    } else {
        return [self hook_statusBarFrame];
    }
}

@end

// Handler for SceneDelegate
@implementation UIScene(LiveContainerHook)
- (void)hook_scene:(id)scene didReceiveActions:(NSSet *)actions fromTransitionContext:(id)context {
    UIOpenURLAction *urlAction = nil;
    for (id obj in actions.allObjects) {
        if ([obj isKindOfClass:UIOpenURLAction.class]) {
            urlAction = obj;
            break;
        }
    }

    if(!urlAction) {
        [self hook_scene:scene didReceiveActions:actions fromTransitionContext:context];
        return;
    }
    NSString* replacementURLString = nil;
    LCControlAppURLHandling decision = LCHandleControlAppURL(urlAction.url, &replacementURLString);
    if(decision == LCControlAppURLHandlingStop) {
        return;
    }
    if(decision == LCControlAppURLHandlingReplaceURL) {
        NSURL* finalURL = [NSURL URLWithString:replacementURLString];
        if(!finalURL) {
            return;
        }
        NSMutableSet *newActions = actions.mutableCopy;
        [newActions removeObject:urlAction];
        UIOpenURLAction *newUrlAction = [[UIOpenURLAction alloc] initWithURL:finalURL];
        [newActions addObject:newUrlAction];
        [self hook_scene:scene didReceiveActions:newActions fromTransitionContext:context];
        return;
    }
    [self hook_scene:scene didReceiveActions:actions fromTransitionContext:context];
}

- (void)hook_openURL:(NSURL *)url options:(UISceneOpenExternalURLOptions *)options completionHandler:(void (^)(BOOL success))completion {
    BOOL openSelf = canAppOpenItself(url);
    BOOL redirectToHost = shouldRedirectOpenURLToHost(url);
    if(openSelf || redirectToHost) {
        NSString* schemeToUse = openSelf ? NSUserDefaults.lcAppUrlScheme : [NSClassFromString(@"LCSharedUtils") hostAppUrlScheme];
        NSData *data = [url.absoluteString dataUsingEncoding:NSUTF8StringEncoding];
        NSString *encodedUrl = [data base64EncodedStringWithOptions:0];
        NSString* finalUrlStr = [NSString stringWithFormat:@"%@://open-url?url=%@", schemeToUse, encodedUrl];
        NSURL* finalUrl = [NSURL URLWithString:finalUrlStr];
        [self hook_openURL:finalUrl options:options completionHandler:completion];
    } else {
        [self hook_openURL:url options:options completionHandler:completion];
    }
}
@end

// FBSSceneParameters is private: no direct class reference (a category or
// .class on it links a class symbol that may not exist on a future iOS).
// The hook is installed on the dynamically looked-up class only when the
// class and -initWithXPCDictionary: exist with the expected shape; when
// they do not, orientation lock simply does not apply to scene parameters
// and nothing crashes. After the exchange, hook_initWithXPCDictionary:
// holds the original implementation, as with the category form.
static id LC_FBSSceneParameters_hook_initWithXPCDictionary(id self, SEL _cmd, NSDictionary *dict) {
    id (*original)(id, SEL, NSDictionary *) = (id (*)(id, SEL, NSDictionary *))objc_msgSend;
    FBSSceneParameters *ans = original(self, @selector(hook_initWithXPCDictionary:), dict);
    if(!ans) return ans;
    if([ans respondsToSelector:@selector(settings)] && [ans respondsToSelector:@selector(setSettings:)]) {
        UIMutableApplicationSceneSettings *settings = [ans.settings mutableCopy];
        if(settings && [settings respondsToSelector:@selector(setInterfaceOrientation:)]) {
            [settings setInterfaceOrientation:LCOrientationLock];
            ans.settings = settings;
        }
    }
    if([ans respondsToSelector:@selector(clientSettings)] && [ans respondsToSelector:@selector(setClientSettings:)]) {
        UIMutableApplicationSceneClientSettings *clientSettings = [ans.clientSettings mutableCopy];
        if(clientSettings && [clientSettings respondsToSelector:@selector(setInterfaceOrientation:)]) {
            [clientSettings setInterfaceOrientation:LCOrientationLock];
            ans.clientSettings = clientSettings;
        }
    }
    return ans;
}

static void LCInstallFBSSceneParametersOrientationHook(void) {
    Class parametersClass = PrivClass(FBSSceneParameters);
    if(!parametersClass) return;
    if([parametersClass instancesRespondToSelector:@selector(hook_initWithXPCDictionary:)]) return;
    Method original = class_getInstanceMethod(parametersClass, @selector(initWithXPCDictionary:));
    if(!original || method_getNumberOfArguments(original) != 3) return;
    char *returnType = method_copyReturnType(original);
    BOOL returnsObject = returnType && returnType[0] == '@';
    free(returnType);
    if(!returnsObject) return;
    if(!class_addMethod(parametersClass, @selector(hook_initWithXPCDictionary:),
                        (IMP)LC_FBSSceneParameters_hook_initWithXPCDictionary,
                        method_getTypeEncoding(original))) return;
    swizzle(parametersClass, @selector(initWithXPCDictionary:), @selector(hook_initWithXPCDictionary:));
}



@implementation UIViewController(LiveContainerHook)

- (void)hook_viewDidAppear:(BOOL)animated {
    [self hook_viewDidAppear:animated];
    LCScheduleGuestNavStateUpdate();
    LCScheduleGuestOrientationEvaluation(@"viewDidAppear");
}

- (void)hook_viewDidDisappear:(BOOL)animated {
    [self hook_viewDidDisappear:animated];
    LCScheduleGuestNavStateUpdate();
    LCScheduleGuestOrientationEvaluation(@"viewDidDisappear");
}

- (void)hook_setNeedsUpdateOfSupportedInterfaceOrientations {
    [self hook_setNeedsUpdateOfSupportedInterfaceOrientations];
    // The mask just changed under the controller on screen -- a
    // player entering or leaving landscape full screen. Read it
    // once the hierarchy settles; an explicit geometry request
    // that follows still outranks a mixed mask.
    LCScheduleGuestOrientationEvaluation(@"setNeedsUpdateOfSupportedInterfaceOrientations");
}

+ (void)hook_attemptRotationToDeviceOrientation {
    [self hook_attemptRotationToDeviceOrientation];
    LCScheduleGuestOrientationEvaluation(@"attemptRotationToDeviceOrientation");
}

- (UIInterfaceOrientationMask)hook___supportedInterfaceOrientations {
    if(LCOrientationLock == UIInterfaceOrientationLandscapeRight) {
        return UIInterfaceOrientationMaskLandscape;
    } else {
        return UIInterfaceOrientationMaskPortrait;
    }

}

- (BOOL)hook_shouldAutorotateToInterfaceOrientation:(NSInteger)orientation {
    return YES;
}

@end

@implementation UIWindow(hook)
- (void)hook_setAutorotates:(BOOL)autorotates forceUpdateInterfaceOrientation:(BOOL)force {
    [self hook_setAutorotates:YES forceUpdateInterfaceOrientation:YES];
}

- (void)hook_makeKeyAndVisible {
    [self updateWindowScene];
    [self hook_makeKeyAndVisible];
}
- (void)hook_makeKeyWindow {
    [self updateWindowScene];
    [self hook_makeKeyWindow];
}
- (void)hook_resignKeyWindow {
    [self updateWindowScene];
    [self hook_resignKeyWindow];
}
- (void)hook_setHidden:(BOOL)hidden {
    [self updateWindowScene];
    [self hook_setHidden:hidden];
}
- (void)updateWindowScene {
    for(UIWindowScene *windowScene in UIApplication.sharedApplication.connectedScenes) {
        if(!self.windowScene && self.screen == windowScene.screen) {
            self.windowScene = windowScene;
            break;
        }
    }
}
@end

@implementation UIWindowScene(LiveContainerHook)

/// The player's own geometry request, heard where it is made: in
/// this process it can only reach the hosted scene, whose host
/// stands portrait under a portrait lock, so the ask is published
/// for the host to make on its own scene. The original still runs;
/// whatever it does here, the host's turn is what shows.
- (void)hook_requestGeometryUpdateWithPreferences:(UIWindowSceneGeometryPreferences *)preferences
                                     errorHandler:(void (^)(NSError *error))errorHandler {
    if ([preferences respondsToSelector:@selector(interfaceOrientations)]) {
        UIInterfaceOrientationMask mask =
            [(UIWindowSceneGeometryPreferencesIOS *)preferences interfaceOrientations];
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest geometry request mask=%lu", (unsigned long)mask]);
        LCNoteExplicitOrientationMask(mask, @"requestGeometryUpdate");
    }
    [self hook_requestGeometryUpdateWithPreferences:preferences errorHandler:errorHandler];
}

@end

@implementation UIDevice(LiveContainerHook)

/// Forced rotation, the old way: publish the ask, then let the
/// original do whatever it still does in a hosted scene.
- (void)hook_setOrientation:(NSInteger)orientation {
    UIInterfaceOrientationMask mask = 0;
    switch ((UIDeviceOrientation)orientation) {
        case UIDeviceOrientationLandscapeLeft:
            mask = UIInterfaceOrientationMaskLandscapeRight;
            break;
        case UIDeviceOrientationLandscapeRight:
            mask = UIInterfaceOrientationMaskLandscapeLeft;
            break;
        case UIDeviceOrientationPortrait:
        case UIDeviceOrientationPortraitUpsideDown:
            mask = UIInterfaceOrientationMaskPortrait;
            break;
        default:
            break;
    }
    if (mask != 0) {
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest forced device orientation=%ld mask=%lu",
            (long)orientation, (unsigned long)mask]);
        LCNoteExplicitOrientationMask(mask, @"setOrientation");
    }
    [self hook_setOrientation:orientation];
}

@end
