@import UIKit;
#import "LCSharedUtils.h"
#import "UIKitPrivate.h"
#import "../LiveContainer/utils.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import "Localization.h"
#include <notify.h>
#import <objc/runtime.h>

UIInterfaceOrientation LCOrientationLock = UIInterfaceOrientationUnknown;
NSMutableArray<NSString*>* LCSupportedUrlSchemes = nil;
BOOL launchURLProcessed = NO;

/// Tells zContainer a touch began on this app, in its multitasking window,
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

static void LCScheduleGuestNavStateUpdate(void);

/// In-page navigation appears no controller and begins no
/// touch the host can route by: a link tap refreshed the
/// published state before the navigation landed (canGoBack
/// still false), nothing published after it, and the host
/// kept claiming the left edge over a page that could go
/// back -- the second level's back swipe went home instead.
/// So every web view the evaluation meets is observed:
/// canGoBack (and the gesture switch beside it) changing
/// schedules the same coalesced publish every other door
/// uses, and the host reads the new state synchronously at
/// its next edge. No timer and no polling; a web view that
/// never navigates never fires. Registration is main-thread
/// only, as the evaluation that meets the web view is, and
/// every step degrades to the old touch/appear publish
/// rather than risking the guest: no WebKit class, no
/// canGoBack, no safe observer removal (below), or an
/// exception registering, and nothing is observed.
static char LCGuestNavWebViewObservedKey;

@interface LCGuestNavWebViewObserver : NSObject
+ (instancetype)shared;
@end

@implementation LCGuestNavWebViewObserver
+ (instancetype)shared {
    static LCGuestNavWebViewObserver *observer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ observer = [LCGuestNavWebViewObserver new]; });
    return observer;
}
- (void)observeValueForKeyPath:(NSString *)keyPath ofObject:(id)object
                        change:(NSDictionary<NSKeyValueChangeKey, id> *)change
                       context:(void *)context {
    if (context != &LCGuestNavWebViewObservedKey) {
        [super observeValueForKeyPath:keyPath ofObject:object
                               change:change context:context];
        return;
    }
    // Coalesced to the next runloop pass, as every publish
    // is: the value is final by then, and nothing here
    // evaluates a hierarchy inside WebKit's own update.
    LCScheduleGuestNavStateUpdate();
}
@end

/// Takes the observation off one web view, whatever of it
/// landed. Each removal stands alone: a key that never
/// registered throws on removal, and that must not leave
/// the other key observing a dying web view.
static void LCUnregisterGuestNavWebView(id webView) {
    if (!objc_getAssociatedObject(webView, &LCGuestNavWebViewObservedKey)) return;
    objc_setAssociatedObject(webView, &LCGuestNavWebViewObservedKey, nil,
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    LCGuestNavWebViewObserver *observer = LCGuestNavWebViewObserver.shared;
    @try {
        [webView removeObserver:observer forKeyPath:@"canGoBack"
                        context:&LCGuestNavWebViewObservedKey];
    } @catch (NSException *exception) { (void)exception; }
    @try {
        [webView removeObserver:observer
                     forKeyPath:@"allowsBackForwardNavigationGestures"
                        context:&LCGuestNavWebViewObservedKey];
    } @catch (NSException *exception) { (void)exception; }
}

/// An observed object deallocating with its observers still
/// registered is a crash in the guest, so observation is
/// only ever taken where removal at dealloc is guaranteed:
/// a dealloc of our own on the web view class itself --
/// added where the class has none of its own (the original
/// implementation then is the superclass's, called whole),
/// exchanged where it has -- which unregisters first and
/// then runs the original. A guest subclass's dealloc
/// reaches it through super, still before NSObject's own
/// observer check. Where even that cannot be installed,
/// nothing is observed at all.
static IMP LCGuestNavWebViewOriginalDealloc;

static void LCGuestNavWebViewDealloc(id self, SEL _cmd) {
    LCUnregisterGuestNavWebView(self);
    if (LCGuestNavWebViewOriginalDealloc) {
        ((void (*)(id, SEL))LCGuestNavWebViewOriginalDealloc)(self, _cmd);
    }
}

static BOOL LCInstallGuestNavWebViewDeallocHook(Class webViewClass) {
    static BOOL installed = NO;
    if (installed) return YES;
    Method deallocMethod = class_getInstanceMethod(webViewClass, NSSelectorFromString(@"dealloc"));
    if (!deallocMethod) return NO;
    IMP original = method_getImplementation(deallocMethod);
    if (!original) return NO;
    unsigned int count = 0;
    Method *methods = class_copyMethodList(webViewClass, &count);
    BOOL ownDealloc = NO;
    for (unsigned int i = 0; i < count; i++) {
        if (method_getName(methods[i]) == NSSelectorFromString(@"dealloc")) ownDealloc = YES;
    }
    free(methods);
    LCGuestNavWebViewOriginalDealloc = original;
    BOOL ok;
    if (ownDealloc) {
        method_setImplementation(deallocMethod, (IMP)LCGuestNavWebViewDealloc);
        ok = YES;
    } else {
        const char *types = method_getTypeEncoding(deallocMethod);
        ok = class_addMethod(webViewClass, NSSelectorFromString(@"dealloc"),
                             (IMP)LCGuestNavWebViewDealloc,
                             types ?: "v@:");
    }
    if (!ok) {
        LCGuestNavWebViewOriginalDealloc = NULL;
        return NO;
    }
    installed = YES;
    return YES;
}

static void LCRegisterGuestNavWebView(UIView *view, Class webViewClass) {
    // Only a guest in a multitasking window has an edge to
    // answer for; a classic guest is never observed.
    if (!NSUserDefaults.isLiveProcess) return;
    if (objc_getAssociatedObject(view, &LCGuestNavWebViewObservedKey)) return;
    if (![view respondsToSelector:@selector(canGoBack)]) return;
    if (!LCInstallGuestNavWebViewDeallocHook(webViewClass)) return;
    @try {
        // Marked before registering, so the dealloc hook and
        // the failure path below both know to unregister
        // whatever of this landed.
        objc_setAssociatedObject(view, &LCGuestNavWebViewObservedKey, @YES,
                                 OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [view addObserver:LCGuestNavWebViewObserver.shared
               forKeyPath:@"canGoBack" options:0
                  context:&LCGuestNavWebViewObservedKey];
        if ([view respondsToSelector:@selector(allowsBackForwardNavigationGestures)]) {
            [view addObserver:LCGuestNavWebViewObserver.shared
                   forKeyPath:@"allowsBackForwardNavigationGestures" options:0
                      context:&LCGuestNavWebViewObservedKey];
        }
    } @catch (NSException *exception) {
        LCUnregisterGuestNavWebView(view);
        LCGuestNavLog([NSString stringWithFormat:
            @"[LCNav] guest web view observation refused (%@); touch/appear publish stands",
            exception.name]);
    }
}

/// A visible web view that can go back *and* takes the edge gesture itself.
/// WebKit is looked up by name so nothing here links it into guests that do
/// not use it. Every web view met is registered for the
/// canGoBack observation above, on screen or not -- one
/// parked off to the side today is the visible page
/// tomorrow, and its navigation then still has to publish;
/// the evaluation itself still only counts it on screen.
static BOOL LCNavWebViewCanGoBack(UIView *view, NSInteger depth) {
    if (!view || depth > 40 || view.hidden || view.alpha < 0.01) return NO;
    // Not dispatch_once: WebKit may only load when the app first shows a web
    // page, long after the first evaluation. Main thread only, as published.
    static Class webViewClass;
    if (!webViewClass) webViewClass = NSClassFromString(@"WKWebView");
    if (webViewClass && [view isKindOfClass:webViewClass]) {
        LCRegisterGuestNavWebView(view, webViewClass);
        BOOL canGoBack = NO;
        BOOL gestures = NO;
        @try {
            canGoBack = [view respondsToSelector:@selector(canGoBack)]
                && [[view valueForKey:@"canGoBack"] boolValue];
            gestures = [view respondsToSelector:@selector(allowsBackForwardNavigationGestures)]
                && [[view valueForKey:@"allowsBackForwardNavigationGestures"] boolValue];
        } @catch (NSException *exception) {
            // A web view that will not answer is no claim at
            // all, never a crash in the guest for asking.
            (void)exception;
            canGoBack = NO;
            gestures = NO;
        }
        if (canGoBack && gestures && LCNavViewIsOnScreen(view)) {
            return YES;
        }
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
            swizzle(FBSSceneParameters.class, @selector(initWithXPCDictionary:), @selector(hook_initWithXPCDictionary:));
            swizzle(UIViewController.class, @selector(__supportedInterfaceOrientations), @selector(hook___supportedInterfaceOrientations));
            swizzle(UIViewController.class, @selector(shouldAutorotateToInterfaceOrientation:), @selector(hook_shouldAutorotateToInterfaceOrientation:));
            swizzle(UIWindow.class, @selector(setAutorotates:forceUpdateInterfaceOrientation:), @selector(hook_setAutorotates:forceUpdateInterfaceOrientation:));
        }

    }
}

NSString* findDefaultContainerWithBundleId(NSString* bundleId) {
    // find app's default container
    NSString *appGroupPath = [NSUserDefaults lcAppGroupPath];
    NSString* appGroupFolder = [appGroupPath stringByAppendingPathComponent:@"LiveContainer"];
    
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"LiveContainer" message:message preferredStyle:UIAlertControllerStyleAlert];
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"LiveContainer" message:message preferredStyle:UIAlertControllerStyleAlert];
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
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"LiveContainer" message:message preferredStyle:UIAlertControllerStyleAlert];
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
            NSString* urlStr = [NSString stringWithFormat:@"%@://livecontainer-launch?bundle-name=%@&container-folder-name=%@", runningLC, bundleName, containerFolderName];
            [UIApplication.sharedApplication openURL:[NSURL URLWithString:urlStr] options:@{} completionHandler:nil];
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
    
    if([urlHost isEqualToString:@"livecontainer-relaunch"]) {
        return LCControlAppURLHandlingStop;
    }
    
    if([urlHost isEqualToString:@"livecontainer-launch"]) {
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
            LCShowSwitchAppConfirmation(url, @"LiveContainer", false);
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

    // A certificate link holds a private key, so only zContainer's own
    // screens take it, after asking.
    if([urlHost isEqualToString:@"certificate"]) {
        LCShowAlert(@"zc.guestTweak.restartToImportCertificate".loc);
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

-(BOOL)hook__handleDelegateCallbacksWithOptions:(id)arg1 isSuspended:(BOOL)arg2 restoreState:(BOOL)arg3 {
    BOOL ans = [self hook__handleDelegateCallbacksWithOptions:arg1 isSuspended:arg2 restoreState:arg3];
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
//        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
            LSApplicationWorkspace* workspace = [objc_lookUpClass("LSApplicationWorkspace") defaultWorkspace];
            [workspace openApplicationWithBundleID:@"com.apple.springboard"];
            [workspace openApplicationWithBundleID:NSUserDefaults.lcMainBundle.bundleIdentifier];
        });

    });


    return ans;
}

- (void)hook_openURL:(NSURL *)url options:(NSDictionary<NSString *,id> *)options completionHandler:(void (^)(_Bool))completion {
    BOOL openSelf = canAppOpenItself(url);
    BOOL redirectToHost = shouldRedirectOpenURLToHost(url);;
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

@implementation FBSSceneParameters(LiveContainerHook)
- (instancetype)hook_initWithXPCDictionary:(NSDictionary*)dict {

    FBSSceneParameters* ans = [self hook_initWithXPCDictionary:dict];
    UIMutableApplicationSceneSettings* settings = [ans.settings mutableCopy];
    UIMutableApplicationSceneClientSettings* clientSettings = [ans.clientSettings mutableCopy];
    [settings setInterfaceOrientation:LCOrientationLock];
    [clientSettings setInterfaceOrientation:LCOrientationLock];
    ans.settings = settings;
    ans.clientSettings = clientSettings;
    return ans;
}
@end



@implementation UIViewController(LiveContainerHook)

- (void)hook_viewDidAppear:(BOOL)animated {
    [self hook_viewDidAppear:animated];
    LCScheduleGuestNavStateUpdate();
}

- (void)hook_viewDidDisappear:(BOOL)animated {
    [self hook_viewDidDisappear:animated];
    LCScheduleGuestNavStateUpdate();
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
