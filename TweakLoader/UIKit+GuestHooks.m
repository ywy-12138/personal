@import UIKit;
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "../LiveContainer/utils.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import "Localization.h"
#include <notify.h>
#import <mach-o/dyld.h>
#import <objc/message.h>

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

// MARK: - Guest true pause (maximized edge gesture and commit away)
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
// gesture takes the finger: held means truly pause, clear means
// coming back -- a spring-back, a card or icon tapped. Only a
// maximized window ever posts held; a small or split window
// keeps playing wherever it goes and no signal is made for it,
// so nothing here can pause one.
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
// and this side, after pausing the players, tells the app it
// resigns active in the public lifecycle words below, so its
// own UI pauses over a picture still being drawn. The
// spring-back tells it it becomes active again and resumes what
// was paused, with no scene cycle to flash; a commit retires
// the resign without a become-active and the real background
// transition follows it. Where real deactivation reasons are
// known the scene itself deactivates and none of this is
// synthesised -- the app resigns for real, once.
//
// Pausing is the players themselves plus the audio session. Every
// AVPlayer that plays is remembered (weakly) through hooks on
// play / playImmediatelyAtRate: / setRate:, installed when
// AVFoundation loads -- nothing here links it into guests that do
// not use it, the WebKit lookup's rule. At the hold, players
// standing in a layer on screen are found too, for one that was
// already playing before the hooks landed. A player that was
// playing is paused and remembered; one the app tries to start
// while held is held instead, at the rate it asked for. The audio
// session deactivates over all of it, which is what stops a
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
// what the app has not already resumed itself. A player the app
// itself paused while held stays remembered: off screen there is
// no user pause to honour, only the app reacting to leaving, and
// reopening is the user asking it back.
//
// Honest limits: media in a web view plays in the web process,
// where neither the player hooks nor this process's audio session
// reach; and a player that is neither AVPlayer nor audible through
// the session cannot be stopped from here at all. The synthetic
// resign is the public words only -- delegate and notifications;
// it does not move UIKit's own activation state, so an app
// reading scene.activationState, applicationState or SwiftUI's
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

static NSObject *LCGuestPauseLock(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

/// Held by a maximized edge gesture or commit, as the host last
/// said. Read by the player hooks on whatever thread the app
/// plays from, so every access is under the lock.
static BOOL LCGuestBackgroundHeld = NO;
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
/// app itself stops one while fully active -- pause or setRate:0,
/// a user pause, honoured --
/// a pause taken while resigning/backgrounding keeps the entry,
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

static BOOL LCGuestIsBackgroundHeld(void) {
    @synchronized (LCGuestPauseLock()) {
        return LCGuestBackgroundHeld;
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

/// The app stopped a player itself (pause, setRate:0): honoured
/// as the user's own stop only while fully active and not held.
/// Under the hold, or while resigning/backgrounding, the stop is
/// the lifecycle's -- wanted and the hold's memory both stand,
/// so the hold still knows this player was playing when the
/// window was taken away, and a become-active handler that
/// stops it on the way back is honoured by the resume finding
/// it already gone from the remembered set.
static void LCGuestNotePlayerStopped(id player) {
    if (LCGuestIsBackgroundHeld() || !LCGuestIsFullyActive()) return;
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersWanted() removeObjectForKey:player];
        [LCGuestPlayersPausedByHold() removeObjectForKey:player];
    }
}

/// A player asked to play at `rate`: remembered either way, and
/// held instead of started while the commit stands.
static BOOL LCGuestNotePlayerWantsToPlay(id player, float rate) {
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersSeen() addObject:player];
        if (rate > 0) {
            [LCGuestPlayersWanted() setObject:@(rate) forKey:player];
        }
        if (!LCGuestBackgroundHeld) return NO;
        if (rate > 0) {
            [LCGuestPlayersPausedByHold() setObject:@(rate) forKey:player];
        }
        return YES;
    }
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
        }
    }
    for (CALayer *sublayer in layer.sublayers) {
        LCGuestCollectLayerPlayers(sublayer, depth + 1);
    }
}

/// The commit: every playing player paused and remembered, then
/// the audio session deactivated over whatever else is sounding.
/// Main thread (the signal's dispatch queue).
static void LCGuestPauseForBackgroundHold(void) {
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
        float rate = [[player valueForKey:@"rate"] floatValue];
        // timeControlStatus: 0 paused, 1 waiting to play, 2 playing.
        NSInteger status = [[player valueForKey:@"timeControlStatus"] integerValue];
        float wanted = 0;
        @synchronized (LCGuestPauseLock()) {
            wanted = [[LCGuestPlayersWanted() objectForKey:player] floatValue];
        }
        // Still turning, waiting to turn, or wanted until the
        // lifecycle paused it a beat before this signal: all
        // three were playing when the window was taken away.
        if (rate <= 0 && status == 0 && wanted <= 0) continue;
        @synchronized (LCGuestPauseLock()) {
            [LCGuestPlayersPausedByHold() setObject:@(rate > 0 ? rate
                                                       : wanted > 0 ? wanted : 1)
                                             forKey:player];
        }
        if (rate > 0 || status != 0) {
            ((void (*)(id, SEL))objc_msgSend)(player, @selector(pause));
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
        }
    }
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
/// re-engaging in between finds it intact. Main queue only.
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
        NSString *category;
        // Player/rate pairs, not a dictionary: a player is no
        // dictionary key (it does not copy), and the snapshot
        // must hold it strongly only for this resume.
        NSMutableArray *paused = [NSMutableArray array];
        @synchronized (LCGuestPauseLock()) {
            LCGuestResumePending = NO;
            reactivate = LCGuestAudioDeactivated;
            category = LCGuestAudioCategory;
            LCGuestAudioDeactivated = NO;
            LCGuestAudioCategory = nil;
            for (id player in LCGuestPlayersPausedByHold()) {
                NSNumber *rate = [LCGuestPlayersPausedByHold() objectForKey:player];
                if (rate) [paused addObject:@[player, rate]];
            }
            [LCGuestPlayersPausedByHold() removeAllObjects];
        }
        // Reactivating is ours only where deactivating could
        // have silenced something: a player resumes below, or
        // the session stood in a category an app activates to
        // be heard. A solo-ambient session nobody was playing
        // through is left alone, so reopening an app that never
        // made a sound does not silence whatever is playing
        // elsewhere; an app that was sounding in it reactivates
        // its own on becoming active, as it always has.
        if (reactivate && (paused.count > 0
                || (category && ![category isEqualToString:@"AVAudioSessionCategorySoloAmbient"]))) {
            LCGuestSetAudioSessionActive(LCGuestAudioSession(), YES, 0);
        }
        NSUInteger resumed = 0;
        NSUInteger already = 0;
        for (NSArray *entry in paused) {
            id player = entry[0];
            float rate = [entry[1] floatValue];
            // The app's become-active handler had its turn
            // first: a player already turning (or waiting to
            // turn, timeControlStatus 1) is the app's own
            // resume, and playing it again would only stomp
            // the rate it chose.
            float currentRate = [[player valueForKey:@"rate"] floatValue];
            NSInteger status = [[player valueForKey:@"timeControlStatus"] integerValue];
            if (currentRate > 0 || status == 1 || status == 2) {
                already++;
                continue;
            }
            if (rate > 0 && rate != 1
                    && [player respondsToSelector:@selector(playImmediatelyAtRate:)]) {
                ((void (*)(id, SEL, float))objc_msgSend)(
                    player, @selector(playImmediatelyAtRate:), rate);
            } else {
                ((void (*)(id, SEL))objc_msgSend)(player, @selector(play));
            }
            resumed++;
        }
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

/// The host's word, read off the state so a post this process
/// was not yet listening for is still obeyed.
static void LCGuestApplyBackgroundState(uint64_t state) {
    BOOL held = state == LC_GUEST_BACKGROUND_STATE_HELD
        || state == LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE;
    BOOL inactive = state == LC_GUEST_BACKGROUND_STATE_HELD_INACTIVE;
    BOOL changed;
    @synchronized (LCGuestPauseLock()) {
        changed = LCGuestBackgroundHeld != held;
        LCGuestBackgroundHeld = held;
        if (held) LCGuestResumePending = NO;
    }
    if (held) {
        // Even unchanged: becoming active under the cards (the
        // spring-back's replay) can restart a custom player or
        // reactivate the session, and the hold standing is the
        // answer to that too. Pausing what is already paused
        // costs nothing.
        LCGuestPauseForBackgroundHold();
        if (inactive && !LCGuestSyntheticResignStanding) {
            // Players first, resign second: the app's resign
            // handler finds its player already paused and
            // remembered, and draws its paused UI over it; a
            // handler that tries to play is held by the hooks.
            // Standing is set before delivery so a handler
            // that somehow re-enters here cannot resign twice,
            // and taken back if nothing was delivered.
            LCGuestSyntheticResignStanding = YES;
            if (!LCGuestDeliverSyntheticResign()) {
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
        LCGuestResumeFromBackgroundHold();
    } else {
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

/// The registration token, kept so the standing state can be
/// read back synchronously, not only when a post is delivered.
/// Main queue only (the constructor, the dispatch handler and
/// the becoming-active observers all run there), so no lock.
static int LCGuestBackgroundStateToken = 0;

/// Listen for the host's word. Retryable, not dispatch_once: a
/// registration that failed at launch used to leave this channel
/// dead for the life of the process, with the first pause simply
/// never arriving. `applyStanding` is for a retry once the app
/// is up and possibly playing; at launch a hold already standing
/// (relaunched at the desktop) is obeyed from the first play,
/// without pausing an app that has not started anything yet.
static BOOL LCGuestRegisterBackgroundHold(BOOL applyStanding) {
    if (LCGuestBackgroundStateToken != 0) return YES;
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
    LCGuestBackgroundStateToken = token;
    uint64_t state = LC_GUEST_BACKGROUND_STATE_FOREGROUND;
    if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
        if (applyStanding) {
            LCGuestApplyBackgroundState(state);
        } else if (state != LC_GUEST_BACKGROUND_STATE_FOREGROUND) {
            // Held or held inactive at launch: obeyed from the
            // first play, with no synthetic resign -- an app
            // still launching was never told it was active in
            // any words of ours, and owes no become-active.
            @synchronized (LCGuestPauseLock()) {
                LCGuestBackgroundHeld = YES;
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
    if (LCGuestBackgroundStateToken == 0) return NO;
    uint64_t state = LC_GUEST_BACKGROUND_STATE_FOREGROUND;
    if (notify_get_state(LCGuestBackgroundStateToken, &state) != NOTIFY_STATUS_OK) {
        return NO;
    }
    LCGuestApplyBackgroundState(state);
    return YES;
}

static void LCInstallGuestBackgroundHold(void) {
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
            BOOL synced = LCGuestBackgroundStateToken != 0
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
                    BOOL resynced = LCGuestBackgroundStateToken != 0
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
/// AVPlayer itself, and only a player ever receives them.
static void LCInstallGuestPlayerHooks(void) {
    static BOOL installed = NO;
    if (installed) return;
    Class playerClass = NSClassFromString(@"AVPlayer");
    if (!playerClass) return;
    installed = YES;
    swizzle(playerClass, @selector(play), @selector(hook_lcPlayerPlay));
    swizzle(playerClass, @selector(playImmediatelyAtRate:),
            @selector(hook_lcPlayerPlayImmediatelyAtRate:));
    swizzle(playerClass, @selector(setRate:), @selector(hook_lcPlayerSetRate:));
    swizzle(playerClass, @selector(pause), @selector(hook_lcPlayerPause));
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
@end

@implementation NSObject (LCGuestPlayerHook)
- (void)hook_lcPlayerPlay {
    if (LCGuestNotePlayerWantsToPlay(self, 1)) return;
    [self hook_lcPlayerPlay];
}
- (void)hook_lcPlayerPlayImmediatelyAtRate:(float)rate {
    if (rate > 0 && LCGuestNotePlayerWantsToPlay(self, rate)) return;
    // A rate of zero is a stop, whichever door it came through:
    // without this, wanted kept the old rate and a later hold
    // resurrected a player the user had stopped with setRate:0.
    if (rate == 0) LCGuestNotePlayerStopped(self);
    [self hook_lcPlayerPlayImmediatelyAtRate:rate];
}
- (void)hook_lcPlayerSetRate:(float)rate {
    if (rate > 0 && LCGuestNotePlayerWantsToPlay(self, rate)) return;
    if (rate == 0) LCGuestNotePlayerStopped(self);
    [self hook_lcPlayerSetRate:rate];
}
- (void)hook_lcPlayerPause {
    // A pause the app takes while fully active is the user's
    // (or the app's own choice in front of them): the player
    // stops being wanted, and no reopen resumes it. A pause
    // under the hold, or while resigning/backgrounding, is the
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
        // The true pause a maximized commit asks for (see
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
