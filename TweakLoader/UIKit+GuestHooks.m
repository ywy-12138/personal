@import UIKit;
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "../LiveContainer/utils.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import "Localization.h"
#include <notify.h>
#import <mach-o/dyld.h>
#import <dlfcn.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <math.h>
#include <stdlib.h>
#include <string.h>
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
/// TweakLoader links none of it. Off unless the user turned the
/// diagnostic log on in Settings > Advanced, the host's rule: the
/// macro asks before the line is even formatted, and
/// appendNavLogLine: itself refuses while off, so no guest line
/// reaches the file -- or NSLog -- by default.
static BOOL LCGuestDiagnosticLogEnabled(void) {
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    return [sharedUtils respondsToSelector:@selector(diagnosticLogEnabled)]
        && [sharedUtils diagnosticLogEnabled];
}
static void LCGuestNavLogImpl(NSString *line) {
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    if([sharedUtils respondsToSelector:@selector(appendNavLogLine:)]) {
        [sharedUtils appendNavLogLine:line];
    }
}
#define LCGuestNavLog(...) do { \
    if (LCGuestDiagnosticLogEnabled()) LCGuestNavLogImpl(__VA_ARGS__); \
} while (0)

/// The scene probe's guest half (LCSceneProbeEnabled, off by
/// default; see LCSharedUtils): whether the resign / active /
/// background signals actually reach this guest, and what
/// state the app and its scenes stand in when they do, into
/// the same LCNav.log as the host's [LCSceneProbe] lines.
/// The observers stand from the constructor either way, so
/// the switch can be turned on under a running guest; off,
/// each delivery is one defaults bool and out, and nothing
/// here answers, swallows or re-posts a signal -- the app's
/// own handlers see exactly what they saw before.
static BOOL LCGuestIsMinimized(void);
static BOOL LCGuestSceneProbeEnabled(void) {
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    return [sharedUtils respondsToSelector:@selector(sceneProbeEnabled)]
        && [sharedUtils sceneProbeEnabled];
}
static void LCGuestSceneProbeLogImpl(NSString *line) {
    Class sharedUtils = NSClassFromString(@"LCSharedUtils");
    if([sharedUtils respondsToSelector:@selector(appendSceneProbeLine:)]) {
        [sharedUtils appendSceneProbeLine:line];
    }
}
#define LCGuestSceneProbeLog(...) do { \
    if (LCGuestSceneProbeEnabled()) LCGuestSceneProbeLogImpl(__VA_ARGS__); \
} while (0)

static NSString *LCGuestSceneProbeActivationName(UISceneActivationState state) {
    switch (state) {
        case UISceneActivationStateForegroundActive: return @"foregroundActive";
        case UISceneActivationStateForegroundInactive: return @"foregroundInactive";
        case UISceneActivationStateBackground: return @"background";
        case UISceneActivationStateUnattached: return @"unattached";
    }
    return [NSString stringWithFormat:@"state%ld", (long)state];
}

static void LCInstallGuestSceneProbe(void) {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void (^probe)(NSNotification *) = ^(NSNotification *note) {
            if (!LCGuestSceneProbeEnabled()) return;
            NSMutableArray<NSString *> *scenes = [NSMutableArray array];
            if ([note.object isKindOfClass:UIScene.class]) {
                UIScene *scene = note.object;
                [scenes addObject:[NSString stringWithFormat:@"%@:%@",
                    NSStringFromClass(scene.class),
                    LCGuestSceneProbeActivationName(scene.activationState)]];
            } else {
                for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
                    [scenes addObject:[NSString stringWithFormat:@"%@:%@",
                        NSStringFromClass(scene.class),
                        LCGuestSceneProbeActivationName(scene.activationState)]];
                }
            }
            UIApplicationState appState = UIApplication.sharedApplication.applicationState;
            LCGuestSceneProbeLogImpl([NSString stringWithFormat:
                @"[LCSceneProbe] guest signal=%@ bundleId=%@ appState=%@ "
                @"scenes=[%@] minimized=%@",
                note.name, NSBundle.mainBundle.bundleIdentifier,
                appState == UIApplicationStateActive ? @"active"
                    : appState == UIApplicationStateInactive ? @"inactive"
                    : @"background",
                [scenes componentsJoinedByString:@","],
                LCGuestIsMinimized() ? @"yes" : @"no"]);
        };
        NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
        for (NSNotificationName name in @[
                UIApplicationWillResignActiveNotification,
                UIApplicationDidBecomeActiveNotification,
                UIApplicationDidEnterBackgroundNotification,
                UIApplicationWillEnterForegroundNotification,
                UISceneWillDeactivateNotification,
                UISceneDidActivateNotification,
                UISceneDidEnterBackgroundNotification,
                UISceneWillEnterForegroundNotification]) {
            [center addObserverForName:name object:nil
                                 queue:NSOperationQueue.mainQueue
                            usingBlock:probe];
        }
        // One line where the probe already stands on at
        // launch, so a round with no resign line after it
        // reads as "not delivered", not "probe missing".
        // Turned on under a running guest there is no such
        // line; the first signal line is the proof instead.
        LCGuestSceneProbeLog([NSString stringWithFormat:
            @"[LCSceneProbe] guest probe installed bundleId=%@",
            NSBundle.mainBundle.bundleIdentifier]);
    });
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
    // No WebKit in the process, no web view to find: the walk
    // below used to visit every subview of the visible screen
    // anyway, on every touch (throttled) and every appearance,
    // in guests that never show a web page.
    if (!webViewClass) return NO;
    if ([view isKindOfClass:webViewClass] && LCNavViewIsOnScreen(view)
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

// MARK: - Guest minimized state (maximized commit only)
//
// Minimizing a maximized guest is true background: the host
// hides the window, keeps its scene foreground, and this
// process keeps running exactly as it stood -- nothing is
// suspended, frozen or paused whole. The host says where the
// window stands in so many words, as the *state* of a Darwin
// notification named for this container (the guestNavState
// pattern in the other direction): minimized at the commit
// that takes the window away, foreground again on the reopen
// or the spring-back. No resign or become-active word is
// synthesized here or sent by the host: those are the
// system's alone, and an app's own cover on a real resign is
// its own business. The one thing minimized stops is video: a
// player standing in an AVPlayerLayer is paused at the commit and
// remembered, and resumes at its rate when the clear lands. Audio
// is never touched: an AVAudioPlayer, and an AVPlayer with no
// layer, keep playing at the desktop, a play asked for while
// minimized is let through (the door a Control Center restart
// comes in by), and a pause asked for is respected. The audio
// session is never deactivated, and no hold, park or freeze
// stands behind any of it. Only a maximized window ever
// posts minimized; a small, split or picture-in-picture window
// keeps playing wherever it goes and no signal is made for it,
// so nothing here can pause one.
//
// Classification is by layer membership, recorded when a player
// is put into an AVPlayerLayer (hooked setter) and again by
// collecting the layers on screen at the commit, for a player
// already standing in one before the hooks landed. Once a video
// player, always one for its life: a layer taken down while
// minimized does not turn its player into audio. An AVPlayer
// that never stood in a layer is audio. Every AVPlayer and
// AVAudioPlayer that plays is remembered (weakly) through hooks
// on their play / pause doors (and AVPlayer's
// playImmediatelyAtRate: / setRate: -- a negative rate is
// reverse turning and is held like a positive one, its owed
// resume kept at the forward rate -- AVAudioPlayer's stop),
// installed when AVFoundation loads -- nothing here links it
// into guests that do not use it, the WebKit lookup's rule.
// A video player that was playing is paused and remembered; one
// the app tries to start while minimized is held instead, at
// the rate it asked for. Coming back resumes exactly what the
// minimize paused, once this app is fully active and its own
// become-active handlers have run -- the clear can land while
// the scene is still foreground-inactive under the reopening
// picture, and playing then, straight past the app's state
// machine, left its handler to find a player already turning
// (or to pause it again) with its UI still showing paused. So
// the resume waits for foreground-active, lets the become-active
// delivery finish, and only then plays what the app has not
// already resumed itself. A video pause while minimized keeps
// the owed resume: off screen there is no user pause to honour,
// only the app reacting to leaving, and reopening is the user
// asking it back. An audio pause is the opposite: honoured
// whenever it comes, minimized included -- that is the remote
// pause -- and wanted clears with it.
//
// This side also publishes the cap word, as the state of a
// Darwin notification named for this container (the
// guestAudioPlaying pattern): 1 while audio is turning (sound
// actually made, never taken by the cap), 2 while no audio
// turns but a video player stands paused by a minimize with
// its resume owed (taken only after every silent guest), 0
// otherwise, posted on change. Honest limits there: AVPlayer
// and AVAudioPlayer only -- a custom player's or a web view's
// sound is invisible to it, as is a player already turning
// before the hooks landed and never asked to play since. An
// AVPlayer that ends without a pause is caught by its item's
// end notification, an AVAudioPlayer by a one-shot check at
// its expected end, and one simply let go while turning by a
// lifetime sentinel that re-publishes as it dies, so no
// exemption outlives its player.
//
// Honest limits: media in a web view plays in the web process,
// where the player hooks do not reach, so web video is not
// paused by a minimize and web audio is not published; and a
// custom player that is neither AVPlayer nor AVAudioPlayer
// cannot be paused or published from here at all. A video
// player the app itself moves to audio-only playback in the
// background (the same AVPlayer, layer taken down) still reads
// as video here and is paused -- layer membership is the only
// classification this side can see.

static const char *LCGuestMinimizedStateName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_MINIMIZED_STATE_NOTIFICATION_PREFIX, folder.UTF8String);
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

/// Minimized, as the host last said: a maximized window taken
/// away at a commit, its scene still foreground and this
/// process still running. Read by the player hooks on whatever
/// thread the app plays from, so every access is under the lock.
static BOOL LCGuestMinimized = NO;
/// The clear landed before this app became fully active (or the
/// post-handler play is queued): the resume is still owed.
static BOOL LCGuestResumePending = NO;
/// One resume/recheck block is already queued on the main queue,
/// so a second word (the scene and app activations both
/// arriving) cannot queue a second play. Main queue only, like
/// the resume itself.
static BOOL LCGuestResumeScheduled = NO;
/// The registration token, kept so the standing state can be
/// read back synchronously, not only when a post is delivered
/// (the become-active sync, and a stop hook asking whether
/// the host has already posted its clear). Written at
/// registration and read on whatever thread a player hook
/// runs on, so every access is under the pause lock, through
/// the accessor below; a zero only loses the clear-posted
/// word and every other rule still stands.
static int LCGuestMinimizedStateToken = 0;
static int LCGuestMinimizedStateTokenValue(void) {
    @synchronized (LCGuestPauseLock()) {
        return LCGuestMinimizedStateToken;
    }
}

/// Every player seen playing. Weak: a player the app let go is
/// nobody's to resume.
static NSHashTable *LCGuestPlayersSeen(void) {
    static NSHashTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ players = [NSHashTable weakObjectsHashTable]; });
    return players;
}
/// Players the app last asked to play, with that rate, until a
/// stop the rules honour: an audio stop always (the remote
/// pause included), a video stop while fully active. A video
/// pause taken while minimized or resigning/backgrounding keeps
/// the entry, because that pause is the leaving's, not the
/// user's, and a minimize signal that lands after it must still
/// know this player was playing when the window was taken away.
/// Without it the minimize only remembered players still turning
/// at its own instant; one the app had already paused on
/// resigning active was nobody's to resume, and reopening stood
/// paused for good.
static NSMapTable *LCGuestPlayersWanted(void) {
    static NSMapTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSMapTable weakToStrongObjectsMapTable];
    });
    return players;
}
/// Video players a minimize paused (or refused to start), with
/// the rate each was playing at: the resume owed on the clear.
/// Audio never stands here -- it is never paused by a minimize.
/// Weak keys, like Wanted.
static NSMapTable *LCGuestPlayersOwedResume(void) {
    static NSMapTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        players = [NSMapTable weakToStrongObjectsMapTable];
    });
    return players;
}
/// Where a scheduled AVAudioPlayer stood when a pause stopped
/// it to cancel its not-yet-due playAtTime: schedule (pause is
/// not documented to cancel one; stop is, and stop alone would
/// lose the position). Restored before the app's next play;
/// cleared by an honoured stop, an end, or the app starting
/// the player itself. Weak keys, like owed.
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
/// the deadline can, and the app's own pause reads it before
/// deciding a not-yet-playing AVAudioPlayer is still a
/// schedule to cancel. Weak keys.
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
/// at the next minimize or publish, is that natural stop, and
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
static void LCGuestResumeVideoAfterMinimize(void);
/// Players currently turning -- asked to play and not since
/// stopped, paused by a minimize, or ended -- for the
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

/// Players that have stood in an AVPlayerLayer: the video
/// class. Recorded by the layer's hooked setter and by the
/// layer collect at a minimize commit; never removed while the
/// player lives, so taking the layer down does not turn a video
/// player into audio. Weak, under the pause lock. An AVPlayer
/// that never stood in a layer, and every AVAudioPlayer, is
/// audio.
static NSHashTable *LCGuestVideoPlayers(void) {
    static NSHashTable *players;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ players = [NSHashTable weakObjectsHashTable]; });
    return players;
}
static void LCGuestNoteVideoPlayer(id player) {
    if (!player || LCGuestPlayerIsAudioPlayer(player)) return;
    @synchronized (LCGuestPauseLock()) {
        [LCGuestVideoPlayers() addObject:player];
        [LCGuestPlayersSeen() addObject:player];
    }
    LCGuestWatchPlayerLifetime(player);
}
static BOOL LCGuestPlayerIsVideo(id player) {
    if (!player || LCGuestPlayerIsAudioPlayer(player)) return NO;
    @synchronized (LCGuestPauseLock()) {
        return [LCGuestVideoPlayers() containsObject:player];
    }
}

/// Publish the cap word: 1 while audio is turning, 2 while no
/// audio turns but a minimized video stands paused with its
/// resume owed, 0 otherwise, set as the notification's state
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
                // turning entry, or a later minimize would
                // fabricate a forward resume for it.
                if ([LCGuestPlayersReverseWanted()
                        containsObject:player]
                        && ![LCGuestPlayersOwedResume()
                                objectForKey:player]) {
                    [LCGuestPlayersReverseWanted()
                        removeObject:player];
                    [LCGuestPlayersWanted()
                        removeObjectForKey:player];
                }
            }
        }
        // State 1 is audio actually turning: an AVAudioPlayer,
        // or an AVPlayer with no layer. A video player turning
        // in front of the user is not the cap's business, and
        // minimized it stands paused below instead. State 2:
        // no audio turning, but a minimize paused a video and
        // its resume is owed -- the cap takes that guest only
        // after every silent one; sound actually made (1) it
        // never takes.
        BOOL audioTurning = NO;
        for (id player in LCGuestPlayersTurning().allObjects) {
            if (![LCGuestVideoPlayers() containsObject:player]) {
                audioTurning = YES;
                break;
            }
        }
        BOOL videoOwed = LCGuestMinimized
            && LCGuestPlayersOwedResume().count > 0;
        state = audioTurning ? 1 : videoOwed ? 2 : 0;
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
/// minimize fabricate an owed resume and restart a player
/// the app had already finished with (or chosen not to
/// resume). The publish settles the audio-playing word.
static void LCGuestNotePlayerEnded(id player) {
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersTurning() removeObject:player];
        [LCGuestPlayersWanted() removeObjectForKey:player];
        [LCGuestPlayersOwedResume() removeObjectForKey:player];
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
/// looped past the estimate) re-arms; one stopped short of
/// its end (an interruption) drops only its turning entry;
/// one at its end is ended, whole -- minimized included,
/// since audio is never paused by a minimize and an ended
/// player's exemption must not stand silent for good.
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
                    || [LCGuestPlayersOwedResume()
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
/// Installed once, with the minimized-state channel itself.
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

static BOOL LCGuestIsMinimized(void) {
    @synchronized (LCGuestPauseLock()) {
        return LCGuestMinimized;
    }
}


/// Fully active, strictly: the app active, a scene foreground-
/// active, and no scene foreground-inactive. Background and
/// unattached scenes say nothing either way -- counting them
/// against it (the old pause test) meant a second, background
/// scene made every user pause look like a lifecycle pause, so
/// wanted was never cleared and a later minimize resurrected a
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
/// the standing state rather than the applied flag: on a
/// reopen the clear and the become-active delivery race, and
/// a handler that stops a video player in that window -- clear
/// posted, this side still reading minimized -- is the app's
/// own choice on the way back, not the leaving's. No
/// registration to read is no word, and the flag decides.
static BOOL LCGuestClearPosted(void) {
    int token = LCGuestMinimizedStateTokenValue();
    if (token == 0) return NO;
    uint64_t state = LC_GUEST_MINIMIZED_STATE_FOREGROUND;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) return NO;
    return state == LC_GUEST_MINIMIZED_STATE_FOREGROUND;
}

/// The app stopped a player itself (pause, setRate:0, an
/// AVAudioPlayer stop). The player is not turning either way,
/// so the publish drops it first, whatever the stop then
/// means. Audio is respected whenever it comes, minimized
/// included: that stop is the user's (the remote pause) or
/// the app's own, wanted clears, and no reopen resurrects
/// it. Video is honoured while fully active, and in a
/// become-active handler after the host has posted its clear
/// (or while a resume is pending): the app's own choice on
/// the way back. A video pause while minimized, or while
/// resigning/backgrounding with no minimize standing, is the
/// leaving's -- wanted and the owed resume both stand, so
/// the minimize still knows this player was playing when the
/// window was taken away and the reopen resumes it.
static void LCGuestNotePlayerStopped(id player) {
    BOOL minimized, resumePending, clearPosted;
    @synchronized (LCGuestPauseLock()) {
        minimized = LCGuestMinimized;
        resumePending = LCGuestResumePending;
        // Read inside this same lock hold, before the publish
        // below: the clear-posted word and the flags it is
        // weighed against are one reading, and a clear landing
        // between them cannot split the truth table.
        clearPosted = LCGuestClearPosted();
        [LCGuestPlayersTurning() removeObject:player];
        // A stop door was used: whatever this stop means in
        // the truth table below, it is not a reverse player
        // reaching the start on its own, so the natural-stop
        // reading is taken away before it can be misread.
        [LCGuestPlayersReverseWanted() removeObject:player];
    }
    LCGuestPublishGuestAudioPlaying();
    if (LCGuestPlayerIsVideo(player)) {
        if (minimized && !clearPosted) return;
        // A standing foreground state with no minimize applied
        // and no resume pending is just the ordinary
        // foreground, not a clear racing a handler: a resign
        // pause there is the leaving's and wanted stands.
        if (!minimized && !resumePending && !LCGuestIsFullyActive()) {
            return;
        }
    }
    @synchronized (LCGuestPauseLock()) {
        [LCGuestPlayersWanted() removeObjectForKey:player];
        [LCGuestPlayersOwedResume() removeObjectForKey:player];
        [LCGuestPlayersPausedPositions() removeObjectForKey:player];
        [LCGuestPlayersScheduledDeadlines()
            removeObjectForKey:player];
    }
    // Honoured: any end check an earlier play armed is
    // superseded, so it cannot land on a later restart.
    LCGuestBumpAudioPlayerEndCheckGeneration(player);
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
/// app's next play restores).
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
/// and held instead of started only where it is a video
/// player and a minimize stands. Audio is never held: a play
/// asked for while minimized is let through, the Control
/// Center restart's door. Seen and wanted are recorded
/// either way, and the player's lifetime is watched from
/// here so a death while turning re-publishes. Nothing is
/// discharged or marked turning yet: the play has only been
/// asked for, and a remote play that then fails to start
/// must not discharge an owed resume, or that player stays
/// stopped for good. The hook confirms the start after the
/// original method answers (`LCGuestConfirmPlayerStarted`).
/// A blocked play changes no turning entry: it started
/// nothing, and a player somehow already turning while
/// minimized is still turning.
static BOOL LCGuestNotePlayerWantsToPlay(id player, float rate) {
    BOOL blocked;
    // A negative rate turns the player in reverse: a video
    // player held while minimized exactly as a positive one
    // is, or setRate:-1 would sound (and scrub) on the
    // desktop. The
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
        blocked = LCGuestMinimized
            && [LCGuestVideoPlayers() containsObject:player];
        if (blocked && forwardRate > 0
                && (rate > 0
                    || ![LCGuestPlayersOwedResume()
                            objectForKey:player])) {
            [LCGuestPlayersOwedResume() setObject:@(forwardRate)
                                              forKey:player];
        }
    }
    LCGuestWatchPlayerLifetime(player);
    return blocked;
}

/// The original play answered and the player is actually
/// starting -- turning in its own words, or an AVAudioPlayer
/// play that returned YES for a scheduled start. Only now
/// does it stand as turning, and only now does a started
/// play discharge any owed-resume entry standing, or the
/// clear's deferred resume would resurrect it after it had
/// ended naturally.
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
        [LCGuestPlayersOwedResume() removeObjectForKey:player];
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
/// taken back where nothing is owed, or a later minimize
/// would fabricate an owed resume for a player that never
/// sounded. An owed entry standing -- the resume's own play
/// failing, a blocked play's memory -- keeps wanted with
/// it: that resume is still owed.
static void LCGuestNotePlayerPlayFailed(id player) {
    @synchronized (LCGuestPauseLock()) {
        if (![LCGuestPlayersOwedResume() objectForKey:player]) {
            [LCGuestPlayersWanted() removeObjectForKey:player];
            [LCGuestPlayersReverseWanted() removeObject:player];
        }
    }
}

/// Players standing in a layer on screen, for one already
/// playing before the hooks landed (an autoplay the app
/// started before AVFoundation was hooked, a player view
/// controller's own): each is recorded as a video player.
/// Main thread, at the minimize commit only.
static void LCGuestCollectLayerPlayers(CALayer *layer, NSInteger depth) {
    if (!layer || depth > 40) return;
    if ([NSStringFromClass(layer.class) isEqualToString:@"AVPlayerLayer"]) {
        id player = [layer valueForKey:@"player"];
        if (player) LCGuestNoteVideoPlayer(player);
    }
    for (CALayer *sublayer in layer.sublayers) {
        LCGuestCollectLayerPlayers(sublayer, depth + 1);
    }
}

/// The minimize commit: every video player playing paused and
/// remembered, audio untouched, the session untouched. The
/// entry gate is the whole rule here: not minimized, no layer
/// collect and no pause -- and gating the function, not its
/// call sites, is what makes every caller safe, the
/// become-active resync included, so a handler restarting
/// audio during the delivery is never re-paused. Main thread
/// (the signal's dispatch queue).
static void LCGuestPauseVideoForMinimize(void) {
    if (!LCGuestIsMinimized()) return;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            LCGuestCollectLayerPlayers(window.layer, 0);
        }
    }
    NSArray *seen;
    @synchronized (LCGuestPauseLock()) {
        seen = LCGuestVideoPlayers().allObjects;
    }
    NSUInteger paused = 0;
    for (id player in seen) {
        BOOL turning = LCGuestPlayerIsTurning(player);
        float rate = LCGuestPlayerRate(player);
        // timeControlStatus: 0 paused, 1 waiting to play, 2 playing.
        NSInteger status = [player respondsToSelector:@selector(timeControlStatus)]
            ? ((NSInteger (*)(id, SEL))objc_msgSend)(
                  player, @selector(timeControlStatus))
            : 0;
        if (!isfinite(rate)) rate = 0;
        float wanted = 0;
        BOOL inTurningSet;
        BOOL reverseWanted;
        BOOL owedStanding;
        @synchronized (LCGuestPauseLock()) {
            wanted = [[LCGuestPlayersWanted() objectForKey:player] floatValue];
            inTurningSet = [LCGuestPlayersTurning() containsObject:player];
            reverseWanted = [LCGuestPlayersReverseWanted()
                                containsObject:player];
            owedStanding = [LCGuestPlayersOwedResume()
                               objectForKey:player] != nil;
        }
        // A reverse player not turning, with no stop door
        // since its ask and nothing owed, reached the start
        // on its own. That is a natural stop, whole: no
        // owed entry is fabricated for it here.
        if (!turning && rate == 0 && status == 0
                && reverseWanted && !owedStanding) {
            LCGuestNotePlayerEnded(player);
            continue;
        }
        // Still turning, waiting to turn, wanted until the
        // leaving paused it a beat before this signal, or
        // standing in the turning set: all were playing when
        // the window was taken away.
        if (rate == 0 && status == 0 && wanted <= 0 && !inTurningSet) {
            // Not turning, whatever an earlier play note left
            // standing (it ended with no pause the hooks saw):
            // the publish must not claim it.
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
                : rate < 0 ? fabsf(rate) : 1;
            [LCGuestPlayersOwedResume() setObject:@(forwardRate)
                                             forKey:player];
        }
        if (rate != 0 || status != 0) {
            // The pause re-enters the stop hook, which under a
            // minimize keeps wanted and owed standing and drops
            // the turning entry.
            ((void (*)(id, SEL))objc_msgSend)(player, @selector(pause));
        }
        // Paused by the minimize, or already still and only
        // remembered: not turning either way.
        @synchronized (LCGuestPauseLock()) {
            [LCGuestPlayersTurning() removeObject:player];
        }
        paused++;
    }
    LCGuestPublishGuestAudioPlaying();
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] guest minimized: paused %lu video player(s)",
        (unsigned long)paused]);
}

/// Coming back: the video players a minimize paused, at their
/// rate -- but only once fully active, and only after the
/// become-active delivery that got us here has finished. The
/// clear lands while the scene is still foreground-inactive
/// under the reopening picture; playing at that word, straight
/// past the app's state machine, is what left its become-active
/// handler to find a player already turning under a paused UI
/// (or to pause it again). So foreground-inactive waits, the
/// play itself is queued one main-queue turn past the gate --
/// every synchronous handler of the become-active delivery, and
/// any main-queue observer enqueued by it, runs first -- and at
/// the play moment each owed player is read again: one the
/// app's handler already resumed is left turning, not played a
/// second time, and one it stopped is already out of the owed
/// set (the stop hooks honour it while active). The owed set
/// is only taken at that moment, so a minimize re-engaging in
/// between finds it intact. Audio is never owed and never
/// touched here. Main queue only.
static void LCGuestResumeVideoAfterMinimize(void) {
    @synchronized (LCGuestPauseLock()) {
        if (LCGuestMinimized) return;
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
                if (LCGuestMinimized || !LCGuestResumePending) return;
            }
            if (LCGuestIsFullyActive()) LCGuestResumeVideoAfterMinimize();
        });
        return;
    }
    dispatch_async(dispatch_get_main_queue(), ^{
        @synchronized (LCGuestPauseLock()) {
            LCGuestResumeScheduled = NO;
            if (LCGuestMinimized) return;
        }
        if (!LCGuestIsFullyActive()) {
            // Resigned again inside the deferral: still owed,
            // and the next becoming active runs this again.
            @synchronized (LCGuestPauseLock()) {
                LCGuestResumePending = YES;
            }
            return;
        }
        // Player/rate pairs, not a dictionary: a player is no
        // dictionary key (it does not copy), and the snapshot
        // must hold it strongly only for this resume. The owed
        // map itself is not emptied here: each entry is
        // re-read before its play below, so a stop or an end
        // that lands mid-resume takes that player out of this
        // resume instead of being played over.
        NSMutableArray *paused = [NSMutableArray array];
        NSMutableArray *wantedPlayers = [NSMutableArray array];
        @synchronized (LCGuestPauseLock()) {
            LCGuestResumePending = NO;
            for (id player in LCGuestPlayersOwedResume()) {
                NSNumber *rate = [LCGuestPlayersOwedResume() objectForKey:player];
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
        // expires here -- left standing, a later minimize
        // would fabricate an owed resume and restart it
        // against the app's own paused UI. A turning one's
        // wanted stands: the leaving may pause it a beat
        // before the next minimize signal, and that signal
        // must still know it was playing. So does a scheduled
        // AVAudioPlayer's: standing in the turning set with
        // its device time still ahead, isPlaying is NO and
        // it is not a player the app chose not to resume.
        for (id player in wantedPlayers) {
            BOOL owed, inTurningSet;
            @synchronized (LCGuestPauseLock()) {
                owed = [LCGuestPlayersOwedResume()
                           objectForKey:player] != nil;
                inTurningSet = [LCGuestPlayersTurning()
                                   containsObject:player];
            }
            if (owed || inTurningSet
                    || LCGuestPlayerIsTurning(player)) continue;
            @synchronized (LCGuestPauseLock()) {
                if (![LCGuestPlayersOwedResume() objectForKey:player]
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
        NSUInteger resumed = 0;
        NSUInteger already = 0;
        for (NSArray *entry in paused) {
            id player = entry[0];
            float rate = [entry[1] floatValue];
            // Owed, re-read at this player's own moment: an
            // entry a stop or an end already took is not
            // played, and a minimize re-engaged mid-resume
            // leaves the rest owed to its own pause and the
            // next clear.
            BOOL stillOwed, minimizedAgain;
            @synchronized (LCGuestPauseLock()) {
                stillOwed = [LCGuestPlayersOwedResume()
                                objectForKey:player] != nil;
                minimizedAgain = LCGuestMinimized;
            }
            if (minimizedAgain) break;
            if (!stillOwed) continue;
            // The app's become-active handler had its turn
            // first: a player already turning (or waiting to
            // turn) is the app's own resume, and playing it
            // again would only stomp the rate it chose. The
            // owed entry is repaid by that turn -- unless a
            // minimize re-engaged under it, whose own pause
            // loop owns the player and the owed entry.
            if (LCGuestPlayerIsTurning(player)) {
                BOOL minimizedNow;
                @synchronized (LCGuestPauseLock()) {
                    minimizedNow = LCGuestMinimized;
                    if (!minimizedNow) {
                        [LCGuestPlayersTurning() addObject:player];
                        [LCGuestPlayersOwedResume()
                            removeObjectForKey:player];
                        [LCGuestPlayersReverseWanted()
                            removeObject:player];
                    }
                }
                if (minimizedNow) break;
                LCGuestWatchPlayerLifetime(player);
                already++;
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
            // minimize re-engaged under it, the hook blocked
            // the play and re-recorded the owed entry, and
            // that entry is the next clear's to repay --
            // marking the player turning or deleting the
            // entry here would lose the resume for good.
            // Where the play simply did not take, the player
            // is not turning and the entry likewise stands.
            // Only a player actually turning, under no
            // minimize, is marked, repaid and counted.
            BOOL minimizedNow;
            @synchronized (LCGuestPauseLock()) {
                minimizedNow = LCGuestMinimized;
                if (!minimizedNow && LCGuestPlayerIsTurning(player)) {
                    [LCGuestPlayersTurning() addObject:player];
                    [LCGuestPlayersOwedResume()
                        removeObjectForKey:player];
                    [LCGuestPlayersReverseWanted()
                        removeObject:player];
                    resumed++;
                }
            }
        }
        // Anything still owed after this pass -- a play that
        // did not take -- keeps the resume pending, so the
        // next clear or activation sync answers it instead of
        // the owed entry standing with no word left to repay
        // it. A minimize re-engaged mid-resume owns the rest
        // itself; its clear queues the next resume.
        @synchronized (LCGuestPauseLock()) {
            if (!LCGuestMinimized
                    && LCGuestPlayersOwedResume().count > 0) {
                LCGuestResumePending = YES;
            }
        }
        if (paused.count > 0) {
            LCGuestPublishGuestAudioPlaying();
            LCGuestNavLog([NSString stringWithFormat:
                @"[LCNav] guest minimized cleared: resumed %lu video player(s), %lu already playing",
                (unsigned long)resumed, (unsigned long)already]);
        }
    });
}

// MARK: - Guest card still (self-capture)
//
// The card's standing picture is captured here, in the
// guest, of its own key window -- the one process whose
// draw of that window is a real bitmap. Host-side, a
// remote scene's snapshot composites whole when lent
// whole, but extracting or re-rendering a bitmap from it
// comes back black, which is how both card doors went
// black when they started copying the standing snapshot.
// So the bitmap crosses as a transfer file in this
// container's Caches and a Darwin word (utils.h): the
// host decodes it, stands it in memory as the one still,
// and deletes the file. Nothing is sampled, gated on
// brightness, or kept on disk, and no resign word is
// synthesized to make the app cover itself: a privacy
// mask the app already stands is captured as it stands,
// and one it does not stand is not invented here.
//
// Triggers are leaving decisions only: the maximized
// commit's minimized word (captured before video pauses,
// so the frame is the one the hand left, not a paused
// decoder's), and the host's capture-request post for a
// small or split minimize, which carries no minimized
// semantics -- video keeps playing, only the still is
// taken. Entering the cards captures nothing anywhere.

static const char *LCGuestStillName(BOOL captureRequest) {
    // One buffer per prefix, built once: the container
    // name is the minimized word's own (LC_DATA_UUID, HOME
    // only as the fallback), so every channel names the
    // same container the same way.
    static char captureRequestName[256];
    static char stillWrittenName[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(captureRequestName, sizeof(captureRequestName),
                 "%s%s",
                 LC_GUEST_STILL_CAPTURE_REQUEST_NOTIFICATION_PREFIX,
                 folder.UTF8String);
        snprintf(stillWrittenName, sizeof(stillWrittenName),
                 "%s%s",
                 LC_GUEST_STILL_WRITTEN_NOTIFICATION_PREFIX,
                 folder.UTF8String);
    });
    return captureRequest ? captureRequestName : stillWrittenName;
}

/// The pending write's identity, under the pause lock: a
/// newer capture supersedes an older write whole, and a
/// foreground clear invalidates a minimized capture's
/// write that has not posted yet (the reopen beat it).
/// A small-window request's write is no minimize's, so a
/// clear never invalidates it.
static uint64_t LCGuestStillWriteToken = 0;
static BOOL LCGuestStillWriteFromMinimize = NO;
/// The last capture-request generation answered, so a
/// post heard twice (or a state re-read) captures once.
static uint64_t LCGuestStillRequestAnswered = 0;
static int LCGuestStillCaptureRequestToken = 0;

/// Whether a captured frame is fully uniform -- every
/// channel's spread across an 8x8 draw-down under 10 --
/// judged on uniformity alone, never brightness: a dark
/// interface with anything in it stands, and only a frame
/// with nothing in it at all (a blank draw, a decoder's
/// empty frame) is refused, so it can never overwrite
/// the last good still host-side. The honest tradeoff: a
/// genuinely uniform screen -- a pure-black or pure-white
/// full-screen picture -- is refused with the blanks and
/// the previous still stands for that card.
static BOOL LCGuestStillIsUniform(UIImage *image) {
    if (!image || image.size.width < 1 || image.size.height < 1) {
        return YES;
    }
    enum { kProbe = 8 };
    uint8_t pixels[kProbe * kProbe * 4] = {0};
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(
        pixels, kProbe, kProbe, 8, kProbe * 4, space,
        kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    if (!context) return NO;
    CGContextDrawImage(context,
                       CGRectMake(0, 0, kProbe, kProbe),
                       image.CGImage);
    CGContextRelease(context);
    for (int channel = 0; channel < 3; channel++) {
        int low = 255, high = 0;
        for (int i = channel; i < kProbe * kProbe * 4; i += 4) {
            if (pixels[i] < low) low = pixels[i];
            if (pixels[i] > high) high = pixels[i];
        }
        if (high - low >= 10) return NO;
    }
    return YES;
}

/// The key window drawn whole at a scale capped at 2: a
/// card and a cover read it shrunk, and a full @3x bitmap
/// per leaving is memory and encode time for pixels no
/// door shows. drawHierarchy first -- it draws what the
/// window stands, remote layers in this process included
/// -- and the layer render behind it where the hierarchy
/// draw answers empty or uniform (a surface only the
/// layer tree carries). Nil where both answer uniform:
/// the refusal the caller logs, never a blank shipped.
static UIImage *LCGuestCaptureStillImage(void) {
    UIWindow *window = LCNavMainWindow();
    if (!window || window.bounds.size.width < 8
            || window.bounds.size.height < 8) {
        return nil;
    }
    CGSize size = window.bounds.size;
    CGFloat displayScale = window.traitCollection.displayScale;
    if (!(displayScale > 0) || !isfinite(displayScale)) {
        displayScale = UIScreen.mainScreen.scale;
    }
    UIGraphicsImageRendererFormat *format =
        [UIGraphicsImageRendererFormat preferredFormat];
    format.scale = MIN(2.0, displayScale);
    format.opaque = YES;
    UIGraphicsImageRenderer *renderer =
        [[UIGraphicsImageRenderer alloc] initWithSize:size
                                               format:format];
    UIColor *ground = window.backgroundColor;
    UIImage *drawn = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        if (ground) {
            [ground setFill];
            UIRectFill(CGRectMake(0, 0, size.width, size.height));
        }
        [window drawViewHierarchyInRect:
            CGRectMake(0, 0, size.width, size.height)
                    afterScreenUpdates:NO];
    }];
    if (!LCGuestStillIsUniform(drawn)) return drawn;
    UIImage *rendered = [renderer imageWithActions:
        ^(UIGraphicsImageRendererContext *context) {
        if (ground) {
            [ground setFill];
            UIRectFill(CGRectMake(0, 0, size.width, size.height));
        }
        [window.layer renderInContext:context.CGContext];
    }];
    return LCGuestStillIsUniform(rendered) ? nil : rendered;
}

/// One capture, whole: the frame taken on the main queue
/// in this breath (the leaving decision's frame, before
/// any pause), then the JPEG encode and the transfer
/// write in the background, so neither stands in front of
/// the minimize or the cards. The generation is the
/// host's word where it named one; a capture with no
/// generation named (a host that set none) counts its
/// own, and the host's check simply will not match it --
/// the previous still stands rather than a wrong one.
static void LCGuestCaptureStill(uint64_t generation,
                                BOOL fromMinimize) {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            LCGuestCaptureStill(generation, fromMinimize);
        });
        return;
    }
    static uint64_t ownGeneration = 0;
    if (generation == 0) generation = ++ownGeneration;
    UIImage *image = LCGuestCaptureStillImage();
    if (!image) {
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest still refused uniform gen=%llu fromMinimize=%@",
            generation, fromMinimize ? @"yes" : @"no"]);
        return;
    }
    uint64_t token;
    @synchronized (LCGuestPauseLock()) {
        token = ++LCGuestStillWriteToken;
        LCGuestStillWriteFromMinimize = fromMinimize;
    }
    CGSize size = image.size;
    dispatch_async(dispatch_get_global_queue(
            QOS_CLASS_UTILITY, 0), ^{
        NSData *jpeg = UIImageJPEGRepresentation(image, 0.8);
        const char *home = getenv("HOME");
        if (!jpeg.length || !home || !home[0]) return;
        NSString *caches = [@(home) stringByAppendingPathComponent:
            @"Library/Caches"];
        [NSFileManager.defaultManager
            createDirectoryAtPath:caches
      withIntermediateDirectories:YES
                       attributes:nil
                            error:nil];
        NSString *path = [caches stringByAppendingPathComponent:
            [NSString stringWithFormat:@"LCGuestStill-%llu.jpg",
                                       generation]];
        if (![jpeg writeToFile:path atomically:YES]) return;
        @synchronized (LCGuestPauseLock()) {
            if (token != LCGuestStillWriteToken) {
                // Superseded, or a foreground clear took the
                // leaving back before this write posted: the
                // transfer file goes with the refusal, so
                // no still outlives its leaving on disk.
                [NSFileManager.defaultManager removeItemAtPath:path
                                                         error:nil];
                return;
            }
        }
        static int writtenToken = 0;
        static BOOL writtenRegistered = NO;
        @synchronized (LCGuestPauseLock()) {
            if (!writtenRegistered) {
                writtenRegistered = notify_register_check(
                    LCGuestStillName(NO),
                    &writtenToken) == NOTIFY_STATUS_OK;
            }
            if (!writtenRegistered) return;
            notify_set_state(writtenToken, generation);
        }
        notify_post(LCGuestStillName(NO));
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest still written gen=%llu size=%.0fx%.0f bytes=%lu",
            generation, size.width, size.height,
            (unsigned long)jpeg.length]);
    });
}

/// The generation the host expects, read standing off the
/// capture-request word: a maximized commit sets it and
/// posts only the minimized word, so the minimized
/// capture reads it here. Zero where no word stands.
static uint64_t LCGuestStillRequestedGeneration(void) {
    int token = 0;
    @synchronized (LCGuestPauseLock()) {
        token = LCGuestStillCaptureRequestToken;
    }
    if (token == 0) {
        if (notify_register_check(LCGuestStillName(YES),
                &token) != NOTIFY_STATUS_OK) {
            return 0;
        }
        @synchronized (LCGuestPauseLock()) {
            if (LCGuestStillCaptureRequestToken == 0) {
                LCGuestStillCaptureRequestToken = token;
            } else {
                token = LCGuestStillCaptureRequestToken;
            }
        }
    }
    uint64_t generation = 0;
    if (notify_get_state(token, &generation) != NOTIFY_STATUS_OK) {
        return 0;
    }
    return generation;
}

/// Listen for the small/split minimize's capture request:
/// the post is the trigger, the state the generation.
/// No minimized word rides it and nothing here pauses,
/// resumes or flags anything -- the still alone. One
/// dispatch registration for the process's life, retried
/// where a first attempt failed.
static void LCInstallGuestStillCaptureRequest(void) {
    static BOOL installed = NO;
    @synchronized (LCGuestPauseLock()) {
        if (installed) return;
    }
    int token = 0;
    if (notify_register_dispatch(
            LCGuestStillName(YES),
            &token, dispatch_get_main_queue(),
            ^(int receivedToken) {
                uint64_t generation = 0;
                if (notify_get_state(receivedToken, &generation)
                        != NOTIFY_STATUS_OK
                        || generation == 0) {
                    return;
                }
                @synchronized (LCGuestPauseLock()) {
                    if (generation
                            == LCGuestStillRequestAnswered) {
                        return;
                    }
                    LCGuestStillRequestAnswered = generation;
                }
                LCGuestCaptureStill(generation, NO);
            }) != NOTIFY_STATUS_OK) {
        LCGuestNavLog(@"[LCNav] guest still capture request: notify registration failed, will retry");
        return;
    }
    @synchronized (LCGuestPauseLock()) {
        installed = YES;
        LCGuestStillCaptureRequestToken = token;
    }
}

/// The host's word, read off the state so a post this process
/// was not yet listening for is still obeyed. Minimized: the
/// flag set in the one lock hold before any pause below --
/// the ordering the hooks rely on: a video play asked for
/// from here on is blocked and remembered, an audio one
/// passes and its pause is honoured. Foreground: the video
/// resume. Nothing else is delivered: no resign, no
/// become-active, no background word.
static void LCGuestApplyMinimizedState(uint64_t state) {
    BOOL minimized = state == LC_GUEST_MINIMIZED_STATE_MINIMIZED;
    BOOL changed;
    @synchronized (LCGuestPauseLock()) {
        changed = LCGuestMinimized != minimized;
        LCGuestMinimized = minimized;
        if (minimized) LCGuestResumePending = NO;
    }
    if (minimized) {
        if (changed) {
            // The leaving decision's frame, before the
            // video pause below can change it. Once per
            // transition: an unchanged re-apply (becoming
            // active under the cards) captures nothing, so
            // the still is the commit's, never a later
            // sync's. The generation is the host's standing
            // capture-request word.
            LCGuestCaptureStill(
                LCGuestStillRequestedGeneration(), YES);
        }
        // Even unchanged: becoming active under the cards can
        // restart a video player a handler owns, and the
        // minimize standing is the answer to that too. Pausing
        // what is already paused costs nothing. The publish
        // after it settles state 2, the owed video, so the
        // host's cap reads this spell's truth.
        LCGuestPauseVideoForMinimize();
    } else if (changed) {
        // The leaving taken back before its still posted:
        // the pending write is invalidated whole, file
        // included, so the reopen is never answered with
        // a still from a leaving that did not stand. A
        // write already posted stands -- it is the last
        // leaving's still, and the next leaving replaces
        // it at its own commit.
        @synchronized (LCGuestPauseLock()) {
            if (LCGuestStillWriteFromMinimize) {
                LCGuestStillWriteToken++;
                LCGuestStillWriteFromMinimize = NO;
            }
        }
        LCGuestPublishGuestAudioPlaying();
        LCGuestResumeVideoAfterMinimize();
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
        if (pending) LCGuestResumeVideoAfterMinimize();
    }
}

/// Listen for the host's word. Retryable, not dispatch_once: a
/// registration that failed at launch used to leave this channel
/// dead for the life of the process, with the first minimize
/// simply never arriving. `applyStanding` is for a retry once
/// the app is up and possibly playing; at launch a minimize
/// already standing (relaunched at the desktop) is obeyed from
/// the first play, without pausing an app that has not started
/// anything yet.
static BOOL LCGuestRegisterMinimizedState(BOOL applyStanding) {
    if (LCGuestMinimizedStateTokenValue() != 0) return YES;
    int token = 0;
    if (notify_register_dispatch(LCGuestMinimizedStateName(), &token,
            dispatch_get_main_queue(), ^(int receivedToken) {
                uint64_t state = LC_GUEST_MINIMIZED_STATE_FOREGROUND;
                if (notify_get_state(receivedToken, &state) == NOTIFY_STATUS_OK) {
                    LCGuestApplyMinimizedState(state);
                }
            }) != NOTIFY_STATUS_OK) {
        LCGuestNavLog(@"[LCNav] guest minimized state: notify registration failed, will retry on becoming active");
        return NO;
    }
    @synchronized (LCGuestPauseLock()) {
        LCGuestMinimizedStateToken = token;
    }
    uint64_t state = LC_GUEST_MINIMIZED_STATE_FOREGROUND;
    if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
        if (applyStanding) {
            LCGuestApplyMinimizedState(state);
        } else if (state == LC_GUEST_MINIMIZED_STATE_MINIMIZED) {
            // Minimized at launch: obeyed from the first play.
            // A video play is blocked and remembered; audio
            // passes, and its pause is honoured.
            @synchronized (LCGuestPauseLock()) {
                LCGuestMinimized = YES;
            }
        }
    }
    return YES;
}

/// The standing state, applied now rather than when its post is
/// delivered. A Darwin post is not a queue: on a reopen the
/// clear and the scene's becoming active race on this same main
/// queue, and reading only the cached flag there re-paused a
/// guest the host had already released. The state is the truth
/// either way, so becoming active asks it. NO when there is no
/// registration to read, and the caller falls back to the flag.
static BOOL LCGuestSyncMinimizedStateFromStanding(void) {
    int token = LCGuestMinimizedStateTokenValue();
    if (token == 0) return NO;
    uint64_t state = LC_GUEST_MINIMIZED_STATE_FOREGROUND;
    if (notify_get_state(token, &state) != NOTIFY_STATUS_OK) {
        return NO;
    }
    LCGuestApplyMinimizedState(state);
    return YES;
}

static void LCInstallGuestMinimizedState(void) {
    // The audio-playing word starts at 0, posted now: a 1 a
    // previous run of this container left standing must not
    // tell the host this run is sounding before it has played
    // anything. The end observer goes in with it, before any
    // player can end unnoticed.
    LCGuestInstallAudioPlayingEndObserver();
    LCGuestPublishGuestAudioPlaying();
    LCGuestRegisterMinimizedState(NO);
    LCInstallGuestStillCaptureRequest();
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void (^becameActive)(NSNotification *) = ^(NSNotification *note) {
            (void)note;
            // A registration that failed at launch is retried
            // here, applying whatever stands; otherwise the
            // standing state is synced before any decision, so
            // a clear already posted is never answered with a
            // re-pause. Syncing a standing minimize pauses in
            // the apply itself; syncing an unchanged clear does
            // nothing, and a resume left pending by a clear
            // that landed before activation is run below.
            // A capture-request registration that failed at
            // launch is retried here too; installed, it
            // answers with one flag read.
            LCInstallGuestStillCaptureRequest();
            BOOL synced = LCGuestMinimizedStateTokenValue() != 0
                ? LCGuestSyncMinimizedStateFromStanding()
                : LCGuestRegisterMinimizedState(YES);
            if (!synced && LCGuestIsMinimized()) {
                // No state to read, and the flag says minimized:
                // active under a standing minimize is a reopen
                // the clear has not reached yet, and the
                // minimize answers it.
                LCGuestPauseVideoForMinimize();
            } else if (!LCGuestIsMinimized()) {
                BOOL pending;
                @synchronized (LCGuestPauseLock()) {
                    pending = LCGuestResumePending;
                }
                if (pending) LCGuestResumeVideoAfterMinimize();
            }
            if (LCGuestIsMinimized()) {
                // This observer is one handler among the app's
                // own, in no promised order: a handler running
                // after it can restart a video player under a
                // minimize that still stands. Sync once more
                // after this delivery has finished, so the
                // standing word, whichever it is by then, is
                // the last one applied: still minimized
                // re-pauses what the handler restarted, a clear
                // landed meanwhile resumes past the handler.
                dispatch_async(dispatch_get_main_queue(), ^{
                    BOOL resynced = LCGuestMinimizedStateTokenValue() != 0
                        ? LCGuestSyncMinimizedStateFromStanding()
                        : NO;
                    if (!resynced && LCGuestIsMinimized()) {
                        LCGuestPauseVideoForMinimize();
                        return;
                    }
                    if (!LCGuestIsMinimized()) {
                        BOOL pending;
                        @synchronized (LCGuestPauseLock()) {
                            pending = LCGuestResumePending;
                        }
                        if (pending) LCGuestResumeVideoAfterMinimize();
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
/// door both share whole. AVPlayerLayer's player setter (and
/// its init-with-player door) is hooked beside them: putting
/// a player in a layer is what makes it a video player.
static void LCInstallGuestPlayerHooks(void) {
    @synchronized (LCGuestPauseLock()) {
        static BOOL playerInstalled = NO;
        static BOOL audioPlayerInstalled = NO;
        static BOOL layerInstalled = NO;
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
        if (!layerInstalled) {
            Class layerClass = NSClassFromString(@"AVPlayerLayer");
            if (layerClass) {
                layerInstalled = YES;
                swizzle(layerClass, @selector(setPlayer:),
                        @selector(hook_lcPlayerLayerSetPlayer:));
                swizzle(layerClass, @selector(initWithPlayer:),
                        @selector(hook_lcPlayerLayerInitWithPlayer:));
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
    (void)slide;
    // This callback runs for every image the guest loads, on
    // its cold-start path: only AVFoundation's arrival can
    // make the player classes exist, so every other image
    // answers with one path check instead of a lock and three
    // class lookups. AVAudioPlayer lives in AVFAudio, which an
    // audio-only guest may load without the AVFoundation
    // umbrella, so its arrival counts too. Classes already
    // loaded at constructor time were installed by the direct
    // call there.
    Dl_info info;
    if (!dladdr(header, &info) || !info.dli_fname
            || (!strstr(info.dli_fname, "AVFoundation")
                && !strstr(info.dli_fname, "AVFAudio"))) {
        return;
    }
    LCInstallGuestPlayerHooks();
}

/// A player that became a video player while minimized,
/// already turning: paused and owed on the spot, because it
/// became a picture nobody can see in that instant.
static void LCGuestPauseVideoPlayerIfMinimized(id player) {
    if (!player || !LCGuestIsMinimized()
            || !LCGuestPlayerIsTurning(player)) {
        return;
    }
    float rate = LCGuestPlayerRate(player);
    @synchronized (LCGuestPauseLock()) {
        float wanted = [[LCGuestPlayersWanted()
                            objectForKey:player] floatValue];
        float forwardRate = rate > 0 ? rate
            : wanted > 0 ? wanted
            : rate < 0 && isfinite(rate) ? fabsf(rate) : 1;
        [LCGuestPlayersOwedResume() setObject:@(forwardRate)
                                         forKey:player];
        [LCGuestPlayersTurning() removeObject:player];
    }
    ((void (*)(id, SEL))objc_msgSend)(player, @selector(pause));
    LCGuestPublishGuestAudioPlaying();
}

@interface NSObject (LCGuestPlayerHook)
- (void)hook_lcPlayerPlay;
- (void)hook_lcPlayerPlayImmediatelyAtRate:(float)rate;
- (void)hook_lcPlayerSetRate:(float)rate;
- (void)hook_lcPlayerPause;
- (BOOL)hook_lcAudioPlayerPlay;
- (BOOL)hook_lcAudioPlayerPlayAtTime:(double)time;
- (void)hook_lcAudioPlayerStop;
- (void)hook_lcPlayerLayerSetPlayer:(id)player;
- (id)hook_lcPlayerLayerInitWithPlayer:(id)player;
@end

@implementation NSObject (LCGuestPlayerHook)
- (void)hook_lcPlayerPlay {
    if (LCGuestNotePlayerWantsToPlay(self, 1)) return;
    [self hook_lcPlayerPlay];
    // Confirmed only where the original actually started it:
    // a play that left the player still discharges nothing,
    // and its wanted entry rolls back where nothing is owed.
    if (LCGuestPlayerIsTurning(self)) {
        LCGuestConfirmPlayerStarted(self, 0);
    } else {
        LCGuestNotePlayerPlayFailed(self);
    }
}
- (void)hook_lcPlayerPlayImmediatelyAtRate:(float)rate {
    // A non-finite rate is no ask at all: filtered at the
    // entry, never recorded as wanted or owed, never
    // confirmed. A minimized video player does not reach
    // the original either; anything else, the original
    // answers for it alone.
    if (!isfinite(rate)) {
        if (!(LCGuestIsMinimized() && LCGuestPlayerIsVideo(self))) {
            [self hook_lcPlayerPlayImmediatelyAtRate:rate];
        }
        return;
    }
    // Any non-zero rate turns the player, reverse included:
    // a minimized video player held, confirmed turning
    // outside it.
    if (rate != 0 && LCGuestNotePlayerWantsToPlay(self, rate)) return;
    // A rate of zero is a stop, whichever door it came through:
    // without this, wanted kept the old rate and a later
    // minimize resurrected a player the user had stopped
    // with setRate:0.
    if (rate == 0) LCGuestNotePlayerStopped(self);
    [self hook_lcPlayerPlayImmediatelyAtRate:rate];
    if (rate != 0 && LCGuestPlayerIsTurning(self)) {
        LCGuestConfirmPlayerStarted(self, 0);
    } else if (rate != 0) {
        LCGuestNotePlayerPlayFailed(self);
    }
}
- (void)hook_lcPlayerSetRate:(float)rate {
    if (!isfinite(rate)) {
        if (!(LCGuestIsMinimized() && LCGuestPlayerIsVideo(self))) {
            [self hook_lcPlayerSetRate:rate];
        }
        return;
    }
    if (rate != 0 && LCGuestNotePlayerWantsToPlay(self, rate)) return;
    if (rate == 0) LCGuestNotePlayerStopped(self);
    [self hook_lcPlayerSetRate:rate];
    if (rate != 0 && LCGuestPlayerIsTurning(self)) {
        LCGuestConfirmPlayerStarted(self, 0);
    } else if (rate != 0) {
        LCGuestNotePlayerPlayFailed(self);
    }
}
- (BOOL)hook_lcAudioPlayerPlay {
    float rate = LCGuestPlayerRate(self);
    if (!isfinite(rate) || rate <= 0) rate = 1;
    // An AVAudioPlayer is audio: never blocked, minimized
    // or not. The wants-to-play note answers blocked only
    // for a minimized video player, which this never is;
    // the check stands so the door reads whole.
    if (LCGuestNotePlayerWantsToPlay(self, rate)) return YES;
    LCGuestRestoreSavedPositionBeforePlay(self);
    BOOL started = [self hook_lcAudioPlayerPlay];
    if (started) {
        LCGuestConfirmPlayerStarted(self, 0);
        LCGuestScheduleAudioPlayerEndCheck(self, 0);
    } else {
        LCGuestNotePlayerPlayFailed(self);
    }
    return started;
}
- (BOOL)hook_lcAudioPlayerPlayAtTime:(double)time {
    float rate = LCGuestPlayerRate(self);
    if (!isfinite(rate) || rate <= 0) rate = 1;
    // Audio again: never blocked, as the plain play above.
    if (LCGuestNotePlayerWantsToPlay(self, rate)) return YES;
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
        LCGuestNotePlayerPlayFailed(self);
    }
    return started;
}
- (void)hook_lcAudioPlayerStop {
    // An explicit stop resets the player: honoured as the
    // app's own word, turning or not, minimized or not.
    LCGuestNotePlayerStopped(self);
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
    // An audio pause is respected whenever it comes, the
    // remote pause included. A video pause while fully
    // active is the user's: the player stops being wanted,
    // and no reopen resumes it. A video pause while
    // minimized, or while resigning/backgrounding with no
    // minimize standing, is the leaving's: wanted stands, so
    // the minimize -- whenever its signal lands -- still
    // remembers a player that was playing when the window
    // was taken away.
    LCGuestNotePlayerStopped(self);
    [self hook_lcPlayerPause];
}
- (void)hook_lcPlayerLayerSetPlayer:(id)player {
    // Standing in a layer is what makes a player a video
    // player, recorded before the original so a play asked
    // for in the same breath is already classified.
    LCGuestNoteVideoPlayer(player);
    [self hook_lcPlayerLayerSetPlayer:player];
    LCGuestPauseVideoPlayerIfMinimized(player);
}
- (id)hook_lcPlayerLayerInitWithPlayer:(id)player {
    // The init door may set the player without the setter;
    // either way it stands in a layer from here, and a
    // turning player handed in while minimized is answered
    // as the setter's case is.
    LCGuestNoteVideoPlayer(player);
    id layer = [self hook_lcPlayerLayerInitWithPlayer:player];
    LCGuestPauseVideoPlayerIfMinimized(player);
    return layer;
}
@end

// MARK: - Bottom swipe up (experimental, guest side)
//
// The host cannot see a finger that starts on this scene, so
// the swipe up from the bottom rim is recognised here, on
// this app's own windows, and only its verdict crosses to
// the host as a Darwin trigger word (see utils.h): fast
// home, slow or dwelt into the cards, judged host-side.
// Trigger-only by construction -- a Darwin post is not a
// queue and posts merge, so no position stream rides it and
// the picture never follows the finger. The host arms this
// door only while this guest stands maximized under its
// cover with the switch on, and defers the bottom system
// gesture in the same breath, so the first swipe up is this
// pan's to read and the second -- over the desktop or the
// cards, where the gate is off -- is the system's home
// gesture again, no extra mechanism. Disarmed, the pan
// receives nothing and this app stands exactly as it did.
//
// The pan stands on the window itself, no overlay view: an
// overlay would have to claim the bottom rim whole, tab bar
// included, and could never hand a tap back. Instead the
// recognizer delays the touches it is offered and a 42ms
// hold timeout fails it if the hand has not plainly swiped
// up by then, which returns the delayed touch to the app
// whole -- a tab tap in the bottom zone lands about 42ms
// late, and that delay is the price of the door, stated
// plainly. A hand that does swipe up inside the window
// begins the pan, which steals the touch: every other
// recognizer tracking it is cancelled in that breath, the
// scroll pan included, so the app does not scroll or tap
// under a swipe that is leaving it. Tab-bar and toolbar
// recognizers are waited on (the pan must see them fail),
// the scroll pan is not: waiting on it would hand every
// bottom-origin scroll the swipe, and competing with it is
// what the direction gate and the steal are for.
//
// Known limit, by construction: this file is injected into
// every LiveProcess guest, so the door stands wherever the
// host arms it -- but a guest the user marked dontInject,
// or a classic (non-LiveProcess) guest, has no pan and no
// bottom door; its first swipe up stays the system's.

/// The host's armed word, as last heard or read standing.
/// Main queue only: the listener, the observers and every
/// recognizer callback land there.
static BOOL LCGuestBottomSwipeArmed = NO;
static int LCGuestBottomSwipeStateToken = 0;
static uint16_t LCGuestBottomSwipeSequence = 0;

static const char *LCGuestBottomSwipeStateName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_BOTTOM_SWIPE_STATE_NOTIFICATION_PREFIX,
                 folder.UTF8String);
    });
    return name;
}

static const char *LCGuestBottomSwipeTriggerName(void) {
    static char name[256];
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        const char *uuid = getenv("LC_DATA_UUID");
        const char *home = getenv("HOME");
        NSString *folder = (uuid && uuid[0]) ? @(uuid)
            : (home ? @(home).lastPathComponent : @"");
        snprintf(name, sizeof(name), "%s%s",
                 LC_GUEST_BOTTOM_SWIPE_TRIGGER_NOTIFICATION_PREFIX,
                 folder.UTF8String);
    });
    return name;
}

/// One recognised swipe, packed and posted whole (the
/// packing is utils.h's). The sequence counts every
/// trigger this process sends, so the host can tell a
/// fresh swipe from the same word heard twice.
static void LCGuestBottomSwipePostTrigger(uint64_t kind,
                                          CGFloat velocityY,
                                          CGFloat travel) {
    static int token = 0;
    static BOOL registered = NO;
    if (!registered) {
        registered = notify_register_check(
            LCGuestBottomSwipeTriggerName(), &token)
            == NOTIFY_STATUS_OK;
        if (!registered) return;
    }
    uint64_t travelByte = (uint64_t)MIN(MAX(travel, 0), 255);
    uint64_t velocityByte =
        (uint64_t)MIN(fabs(velocityY) / 10.0, 255.0);
    uint64_t sequence = ++LCGuestBottomSwipeSequence;
    uint64_t word = travelByte
        | (velocityByte << 8)
        | ((kind & 0xFF) << 16)
        | (sequence << 24);
    notify_set_state(token, word);
    notify_post(LCGuestBottomSwipeTriggerName());
    LCGuestNavLog([NSString stringWithFormat:
        @"[LCNav] bottomSwipe guest trigger seq=%llu kind=%llu "
         "vy=%.0f travel=%.0f",
        sequence, kind, velocityY, travel]);
}

/// The pan itself, a subclass only so the hold timeout can
/// fail it from outside: a recognizer's state is writable
/// by its subclass alone, and failing is how the delayed
/// touch is handed back to the app.
@interface LCBottomSwipePan : UIPanGestureRecognizer
- (void)lc_failIfPossible;
@end

@implementation LCBottomSwipePan
- (void)lc_failIfPossible {
    if (self.state == UIGestureRecognizerStatePossible) {
        self.state = UIGestureRecognizerStateFailed;
    }
}
@end

@interface LCBottomSwipePanDelegate : NSObject <UIGestureRecognizerDelegate>
/// Which touch the hold timeout and the dwell belong to,
/// counted at every touch the pan is offered: a timer
/// armed under an older touch may not fail or fire under
/// the one that replaced it.
@property(nonatomic) NSUInteger touchGeneration;
@property(nonatomic) BOOL triggered;
@property(nonatomic) BOOL dwellArmed;
@property(nonatomic) CGPoint dwellAnchor;
- (void)lc_panChanged:(LCBottomSwipePan *)pan;
@end

@implementation LCBottomSwipePanDelegate

+ (instancetype)shared {
    static LCBottomSwipePanDelegate *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [LCBottomSwipePanDelegate new]; });
    return shared;
}

/// The bottom 64 points of the window, and only while the
/// host has armed the door. Every other touch is not this
/// pan's at all -- not delayed, not waited on, untouched.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
       shouldReceiveTouch:(UITouch *)touch {
    if (!LCGuestBottomSwipeArmed) return NO;
    if (touch.type != UITouchTypeDirect) return NO;
    UIView *window = gestureRecognizer.view;
    if (!window) return NO;
    CGPoint point = [touch locationInView:window];
    if (point.y < window.bounds.size.height - 64) return NO;
    self.triggered = NO;
    self.dwellArmed = NO;
    NSUInteger generation = ++self.touchGeneration;
    LCBottomSwipePan *pan = (LCBottomSwipePan *)gestureRecognizer;
    // The hold timeout: a hand that has not plainly swiped
    // up within 42ms is the app's -- a tab tap, a scroll
    // starting, a press -- and failing returns its delayed
    // touch whole. A swipe that begins inside the window
    // has already taken the touch by then, and this timer
    // finds nothing possible left to fail.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.042 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (generation == self.touchGeneration) {
            [pan lc_failIfPossible];
        }
    });
    return YES;
}

/// Up, and plainly more up than across: |dy| past twice
/// |dx|, read off the pan's own translation at the moment
/// it would begin. A sideways or downward hand fails here
/// and its touch returns to the app.
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)gestureRecognizer {
    if (!LCGuestBottomSwipeArmed) return NO;
    CGPoint translation =
        [(UIPanGestureRecognizer *)gestureRecognizer
            translationInView:gestureRecognizer.view];
    return translation.y < 0
        && fabs(translation.y) > 2 * fabs(translation.x);
}

/// Tab-bar and toolbar recognizers are waited on: a tap
/// the bar recognises is the bar's, and this pan begins
/// only once that tap has failed under a travelling hand.
/// The scroll pan is the one exception, by name: it is
/// competed with, never waited on, or every scroll that
/// starts in the bottom zone would own the swipe whole.
/// Recognizers standing in the bottom zone on small
/// controls (a bottom bar the app drew itself) are waited
/// on the same way; a full-screen content view's are not,
/// or the pan would wait on the app whole.
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldBeRequiredToFailByGestureRecognizer:
        (UIGestureRecognizer *)other {
    if (other == gestureRecognizer) return NO;
    UIView *otherView = other.view;
    if (!otherView) return NO;
    if ([otherView isKindOfClass:UIScrollView.class]
            && other == [(UIScrollView *)otherView panGestureRecognizer]) {
        return NO;
    }
    for (UIView *view = otherView; view; view = view.superview) {
        if ([view isKindOfClass:UITabBar.class]
                || [view isKindOfClass:UIToolbar.class]) {
            return YES;
        }
    }
    UIView *window = otherView.window;
    if (window && otherView != window) {
        CGRect frame = [otherView convertRect:otherView.bounds
                                       toView:window];
        CGFloat zoneTop = window.bounds.size.height - 64;
        if (frame.origin.y >= zoneTop - 44
                && frame.size.height <= 120) {
            return YES;
        }
    }
    return NO;
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer
    shouldRecognizeSimultaneouslyWithGestureRecognizer:
        (UIGestureRecognizer *)other {
    return NO;
}

/// The swipe began: the touch is this door's now, so every
/// other recognizer tracking it is cancelled in the same
/// breath -- enabled off and back on, the one cancel that
/// leaves each recognizer standing for the next touch.
/// Only recognizers whose view the finger is actually in
/// (the window itself included) are touched; a recognizer
/// elsewhere in the hierarchy keeps its own touch, which
/// is not this one.
- (void)lc_stealTouch:(LCBottomSwipePan *)pan {
    UIView *window = pan.view;
    if (!window) return;
    CGPoint point = [pan locationInView:window];
    NSMutableArray<UIView *> *stack = [NSMutableArray arrayWithObject:window];
    while (stack.count) {
        UIView *view = stack.lastObject;
        [stack removeLastObject];
        if (view.hidden || view.alpha <= 0.01) continue;
        CGPoint local = [window convertPoint:point toView:view];
        if (view == window
                || CGRectContainsPoint(view.bounds, local)) {
            for (UIGestureRecognizer *recognizer
                     in view.gestureRecognizers) {
                if (recognizer == pan || !recognizer.enabled) continue;
                UIGestureRecognizerState state = recognizer.state;
                if (state == UIGestureRecognizerStateEnded
                        || state == UIGestureRecognizerStateCancelled
                        || state == UIGestureRecognizerStateFailed) {
                    continue;
                }
                recognizer.enabled = NO;
                recognizer.enabled = YES;
            }
        }
        [stack addObjectsFromArray:view.subviews];
    }
}

/// The dwell, checked on its own clock because a held hand
/// sends no moved events to check it on: travelled 48
/// points in and still there 0.12 seconds later, within a
/// hand's small wander of where the dwell anchored, is
/// the pause -- cards, early, while the finger is still
/// down, as the edge pause commits under the hand. A hand
/// still travelling re-anchors and dwells afresh; a hand
/// that came back inside 48 ends the dwell whole.
- (void)lc_armDwellCheck:(LCBottomSwipePan *)pan
              generation:(NSUInteger)generation {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW,
                                 (int64_t)(0.12 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (generation != self.touchGeneration || self.triggered
                || !self.dwellArmed) {
            return;
        }
        if (pan.state != UIGestureRecognizerStateBegan
                && pan.state != UIGestureRecognizerStateChanged) {
            self.dwellArmed = NO;
            return;
        }
        CGPoint translation = [pan translationInView:pan.view];
        CGFloat travel = -translation.y;
        if (travel < 48) {
            self.dwellArmed = NO;
            return;
        }
        CGPoint point = [pan locationInView:pan.view];
        if (hypot(point.x - self.dwellAnchor.x,
                  point.y - self.dwellAnchor.y) > 12) {
            self.dwellAnchor = point;
            [self lc_armDwellCheck:pan generation:generation];
            return;
        }
        self.triggered = YES;
        self.dwellArmed = NO;
        CGPoint velocity = [pan velocityInView:pan.view];
        LCGuestBottomSwipePostTrigger(
            LC_GUEST_BOTTOM_SWIPE_KIND_HOLD, velocity.y, travel);
    });
}

- (void)lc_panChanged:(LCBottomSwipePan *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        [self lc_stealTouch:pan];
    }
    switch (pan.state) {
        // Began reads the dwell exactly as Changed does: the
        // began frame can already stand past the dwell line
        // on a fast hand.
        case UIGestureRecognizerStateBegan:
        case UIGestureRecognizerStateChanged: {
            if (self.triggered || self.dwellArmed) break;
            CGPoint translation = [pan translationInView:pan.view];
            if (-translation.y >= 48) {
                self.dwellArmed = YES;
                self.dwellAnchor = [pan locationInView:pan.view];
                [self lc_armDwellCheck:pan
                            generation:self.touchGeneration];
            }
            break;
        }
        case UIGestureRecognizerStateEnded: {
            self.dwellArmed = NO;
            if (self.triggered) break;
            CGPoint translation = [pan translationInView:pan.view];
            CGFloat travel = -translation.y;
            if (travel >= 12) {
                self.triggered = YES;
                CGPoint velocity = [pan velocityInView:pan.view];
                LCGuestBottomSwipePostTrigger(
                    LC_GUEST_BOTTOM_SWIPE_KIND_ENDED,
                    velocity.y, travel);
            }
            break;
        }
        default:
            // Cancelled or failed: the system or the app took
            // the hand back, and no verdict is this door's to
            // send.
            self.dwellArmed = NO;
            break;
    }
}

@end

/// The pan on one window, once: a window already carrying
/// it keeps the one it has. Keyboard windows never carry
/// it -- a swipe over the keyboard is the keyboard's, and
/// the door stands on the app's own windows alone.
static void LCGuestBottomSwipeInstallOnWindow(UIWindow *window) {
    if (!window) return;
    NSString *className = NSStringFromClass(window.class);
    if ([className containsString:@"Keyboard"]
            || [className containsString:@"TextEffects"]) {
        return;
    }
    for (UIGestureRecognizer *recognizer in window.gestureRecognizers) {
        if ([recognizer isKindOfClass:LCBottomSwipePan.class]) return;
    }
    LCBottomSwipePan *pan = [[LCBottomSwipePan alloc]
        initWithTarget:[LCBottomSwipePanDelegate shared]
                action:@selector(lc_panChanged:)];
    pan.delegate = [LCBottomSwipePanDelegate shared];
    pan.maximumNumberOfTouches = 1;
    // The delay is the door's whole arbitration: touches
    // the pan is offered wait the 42ms hold, and return
    // whole when it fails. Began, the touch is cancelled
    // in the view, so no button stays lit under a swipe
    // that is leaving.
    pan.delaysTouchesBegan = YES;
    pan.delaysTouchesEnded = YES;
    pan.cancelsTouchesInView = YES;
    [window addGestureRecognizer:pan];
}

static void LCGuestBottomSwipeInstallOnAllWindows(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in [(UIWindowScene *)scene windows]) {
            LCGuestBottomSwipeInstallOnWindow(window);
        }
    }
}

/// Listen for the host's armed word. Retryable, not
/// dispatch_once: a registration that failed at launch
/// would leave the door disarmed for the life of the
/// process, so becoming active asks again. The word
/// standing before this process listened is read at the
/// registration itself: a guest relaunched under an armed
/// cover reads it here, not at its first swipe.
static BOOL LCGuestBottomSwipeRegisterArmedState(void) {
    if (LCGuestBottomSwipeStateToken != 0) return YES;
    int token = 0;
    if (notify_register_dispatch(
            LCGuestBottomSwipeStateName(), &token,
            dispatch_get_main_queue(), ^(int receivedToken) {
                uint64_t state =
                    LC_GUEST_BOTTOM_SWIPE_STATE_DISARMED;
                if (notify_get_state(receivedToken, &state)
                        != NOTIFY_STATUS_OK) {
                    return;
                }
                BOOL armed =
                    state == LC_GUEST_BOTTOM_SWIPE_STATE_ARMED;
                if (armed != LCGuestBottomSwipeArmed) {
                    LCGuestBottomSwipeArmed = armed;
                    LCGuestNavLog([NSString stringWithFormat:
                        @"[LCNav] bottomSwipe guest armed=%@",
                        armed ? @"yes" : @"no"]);
                }
            }) != NOTIFY_STATUS_OK) {
        LCGuestNavLog(@"[LCNav] bottomSwipe guest: armed-state "
                       "registration failed, will retry on "
                       "becoming active");
        return NO;
    }
    LCGuestBottomSwipeStateToken = token;
    uint64_t state = LC_GUEST_BOTTOM_SWIPE_STATE_DISARMED;
    if (notify_get_state(token, &state) == NOTIFY_STATUS_OK) {
        LCGuestBottomSwipeArmed =
            state == LC_GUEST_BOTTOM_SWIPE_STATE_ARMED;
    }
    return YES;
}

/// The standing armed word, read now: a post is not a
/// queue, so becoming active asks the state itself rather
/// than trusting the last post heard. The same breath
/// stands the pan on any window that appeared while this
/// app was away.
static void LCGuestBottomSwipeResync(void) {
    if (LCGuestBottomSwipeStateToken == 0) {
        LCGuestBottomSwipeRegisterArmedState();
    }
    if (LCGuestBottomSwipeStateToken != 0) {
        uint64_t state = LC_GUEST_BOTTOM_SWIPE_STATE_DISARMED;
        if (notify_get_state(LCGuestBottomSwipeStateToken, &state)
                == NOTIFY_STATUS_OK) {
            BOOL armed = state == LC_GUEST_BOTTOM_SWIPE_STATE_ARMED;
            if (armed != LCGuestBottomSwipeArmed) {
                LCGuestBottomSwipeArmed = armed;
                LCGuestNavLog([NSString stringWithFormat:
                    @"[LCNav] bottomSwipe guest armed=%@ (resync)",
                    armed ? @"yes" : @"no"]);
            }
        }
    }
    LCGuestBottomSwipeInstallOnAllWindows();
}

static void LCInstallGuestBottomSwipe(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // The sequence starts wherever chance puts it, not
        // at one: this process relaunched under the same
        // host window would otherwise recount the numbers
        // its last run already sent, and the host's
        // heard-before check would refuse its first swipes.
        LCGuestBottomSwipeSequence =
            (uint16_t)arc4random_uniform(0xFFFF);
        LCGuestBottomSwipeRegisterArmedState();
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIWindowDidBecomeVisibleNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:^(NSNotification *note) {
                        if ([note.object isKindOfClass:UIWindow.class]) {
                            LCGuestBottomSwipeInstallOnWindow(note.object);
                        }
                    }];
        void (^becameActive)(NSNotification *) =
            ^(NSNotification *note) {
                (void)note;
                LCGuestBottomSwipeResync();
            };
        [NSNotificationCenter.defaultCenter
            addObserverForName:UIApplicationDidBecomeActiveNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:becameActive];
        [NSNotificationCenter.defaultCenter
            addObserverForName:UISceneDidActivateNotification
                        object:nil
                         queue:NSOperationQueue.mainQueue
                    usingBlock:becameActive];
        LCGuestBottomSwipeInstallOnAllWindows();
    });
}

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
        // The minimized word a maximized commit asks for (see
        // LCGuestApplyMinimizedState): listen for the host's
        // word, and hook the players whenever AVFoundation
        // loads -- now, if it already has, and on each image
        // after, for a guest that only loads it at first play.
        LCInstallGuestMinimizedState();
        // The experimental bottom swipe's guest half: the pan
        // on this app's windows and the host's armed word.
        // LiveProcess only, like the rest of this branch -- a
        // classic guest is the app on screen itself and its
        // first swipe up is already the system's home.
        LCInstallGuestBottomSwipe();
        LCInstallGuestSceneProbe();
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
