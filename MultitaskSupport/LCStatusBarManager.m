//
//  LCStatusBarManager.m
//  LiveContainer
//
//  Created by Duy Tran on 20/2/26.
//
#import "LCStatusBarManager.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "VirtualWindowsHostView.h"
#import "DecoratedAppSceneViewController.h"
#import "LCSharedUtils.h"
#import <objc/message.h>
#import <objc/runtime.h>

/// The switcher's claim on the bar, read by the effective-view-
/// controller substitution below every time UIKit asks who decides
/// the bar's visibility. The per-app status bar fix keeps its own
/// claim on the scene-wide private override, unanimated as it
/// always was; the bar hides while either asks, so the switcher
/// going home can never unhide a status-bar-fix app.
static BOOL LCFixStatusBarHidden = NO;
static BOOL LCSwitcherStatusBarHidden = NO;
static BOOL LCAppliedOverrideHidden = NO;
/// Whether the view-controller route stood up. Decided once, at
/// the switcher's first ask: the private effective-controller
/// getter is either on `UIViewController` or it is not, and where
/// it is not the switcher's claim joins the override's instead.
static BOOL LCStatusBarRouteDecided = NO;
static BOOL LCStatusBarViewControllerRoute = NO;

/// The controller UIKit is handed while the switcher's claim
/// stands: the bar hidden, by fade. Never put in a window -- it
/// exists only to answer the two questions the effective
/// controller is asked, which is all the documented fade needs:
/// `prefersStatusBarHidden` changed, `preferredStatusBarUpdate
/// Animation` of fade, and `setNeedsStatusBarAppearanceUpdate`
/// called inside an animation block of the wanted length. That is
/// the one route Apple documents for a status bar fade, and the
/// system runs it out of process on its own clock.
@interface LCStatusBarFadeViewController : UIViewController
+ (instancetype)shared;
@end

@implementation LCStatusBarFadeViewController
+ (instancetype)shared {
    static LCStatusBarFadeViewController *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [LCStatusBarFadeViewController new]; });
    return shared;
}
- (BOOL)prefersStatusBarHidden {
    return YES;
}
- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation {
    return UIStatusBarAnimationFade;
}
@end

/// The status bar's style, answered from the appearance
/// chosen in Settings > Appearance -- white over Dark,
/// black over Light, iOS itself on Automatic -- for every
/// door the bar stands over: the desktop, a Settings or
/// Sources cover, a maximized guest cover, the multitask
/// window if it ever stands key. Left to the screens
/// themselves it did not hold: the desktop draws in a dark
/// SwiftUI environment over the wallpaper whatever is
/// chosen, and SwiftUI reads that environment for the bar,
/// so Light kept a white bar; a guest cover's controller
/// answers the default style, which is the system's to
/// resolve and not the chosen appearance's to name; the
/// switcher's own controller names white outright. The
/// chosen appearance already reaches every scene as a
/// trait (SystemAppearance gives it to each scene, and
/// removes the override on Automatic so iOS answers), so
/// the key window's trait IS the choice resolved, and this
/// controller only reads it back as a style. Substituted
/// at the same effective-controller door as the switcher's
/// hidden claim below, for the same reason: appearance
/// belongs to the key window's hierarchy, and this is the
/// one place that answers for desktop, cover and guest
/// alike without touching any of their code. Where the
/// private getter is missing nothing is substituted and
/// the screens answer as they did -- AppRootView's
/// preferred colour scheme still holds the main window.
/// Host process only, as the hidden claim is. Cost: one
/// exchanged method asked only when UIKit recomputes the
/// bar, and one small controller resident.
@interface LCStatusBarStyleViewController : UIViewController
+ (instancetype)shared;
@end

@implementation LCStatusBarStyleViewController
+ (instancetype)shared {
    static LCStatusBarStyleViewController *shared;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ shared = [LCStatusBarStyleViewController new]; });
    return shared;
}
- (UIStatusBarStyle)preferredStatusBarStyle {
    UIWindow *keyWindow = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *window in ((UIWindowScene *)scene).windows) {
            if (window.isKeyWindow) {
                keyWindow = window;
                break;
            }
        }
        if (keyWindow) break;
    }
    UIUserInterfaceStyle style = keyWindow
        ? keyWindow.traitCollection.userInterfaceStyle
        : UITraitCollection.currentTraitCollection.userInterfaceStyle;
    return style == UIUserInterfaceStyleDark
        ? UIStatusBarStyleLightContent
        : UIStatusBarStyleDarkContent;
}
- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation {
    return UIStatusBarAnimationFade;
}
@end

/// Why the switcher does not fade the bar through the private
/// override any more, said plainly. The override's animated
/// setter exists -- `_setOverridingStatusBarHidden:
/// animationParameters:` is on `UIStatusBarManager` in the iOS 17
/// and iOS 26 runtime headers alike, and the text loupe fades the
/// bar through it -- and the parameters handed to it were the
/// system's own, made inside an animation block. On the device
/// the bar still vanished whole, in one frame, at the pause. The
/// override is a scene setting, not an appearance: whatever
/// unanimated appearance update lands after it in the same breath
/// -- the prewarmed switcher window standing up, the blur, a
/// cover settling -- recomputes the bar from that setting and
/// snaps it, and this app always has one of those in that breath.
/// An appearance change is the thing UIKit animates and keeps
/// animating across the updates that follow it, so the switcher
/// asks as an appearance.
///
/// Who decides, and why this reaches every door: the switcher's
/// window is never key, so its own controller is asked nothing.
/// Appearance belongs to the key window's hierarchy -- the
/// desktop's hosting controller, or the full-screen cover over it
/// (a guest, Settings, Sources) -- and UIKit walks from there to
/// the effective controller through
/// `_effectiveStatusBarHiddenViewController`, a base-class method
/// no hosting or container controller overrides (they override
/// the public `childViewControllerForStatusBarHidden` it walks).
/// Substituting there, only while the claim stands, is the one
/// place that answers for desktop, guest and built-in alike
/// without touching any of their code; with no claim the original
/// answer stands untouched, edit mode's and a folder's included.
/// Host process only: guests live in their own processes and
/// never load this. Cost: one exchanged method asked only when
/// UIKit recomputes the bar, no timer, no display link, nothing
/// per frame, and one small controller resident.
@interface UIViewController (LCStatusBarSwitcherClaim)
- (UIViewController *)lc_effectiveStatusBarHiddenViewController;
- (UIViewController *)lc_effectiveStatusBarStyleViewController;
@end

@implementation UIViewController (LCStatusBarSwitcherClaim)
- (UIViewController *)lc_effectiveStatusBarHiddenViewController {
    if (LCSwitcherStatusBarHidden) {
        return LCStatusBarFadeViewController.shared;
    }
    // Exchanged with the private getter, so this selector now
    // carries the system's own answer.
    return [self lc_effectiveStatusBarHiddenViewController];
}
- (UIViewController *)lc_effectiveStatusBarStyleViewController {
    // Always the chosen appearance's answer (see
    // LCStatusBarStyleViewController above): desktop, cover,
    // guest and multitask window alike, so no door can keep
    // a white bar in Light or a black one in Dark.
    return LCStatusBarStyleViewController.shared;
}
@end

/// Stands the style substitution up at load, before any
/// scene asks who decides the bar: the desktop's first
/// frame in Light must already answer black, not correct
/// itself once the switcher or the status bar fix first
/// asks. A missing private getter leaves the screens
/// answering as they did, as the hidden claim's route does.
static void LCInstallStatusBarStyleClaim(void) {
    SEL original = NSSelectorFromString(@"_effectiveStatusBarStyleViewController");
    Method system = class_getInstanceMethod(UIViewController.class, original);
    Method ours = class_getInstanceMethod(UIViewController.class,
                                          @selector(lc_effectiveStatusBarStyleViewController));
    if (system && ours
        && method_getImplementation(system)
               != method_getImplementation(ours)) {
        method_exchangeImplementations(system, ours);
    }
}

@interface LCStatusBarManager ()
+ (BOOL)lc_applyOverrideWithFadeDuration:(NSTimeInterval)duration;
+ (void)lc_decideSwitcherRoute;
@end

@implementation LCStatusBarManager
+ (void)load {
    LCInstallStatusBarStyleClaim();
}

+ (BOOL)lc_setOverridingStatusBarHidden:(BOOL)hidden {
    LCFixStatusBarHidden = hidden;
    // Unanimated, as it always was: bringing an app to front
    // should not run an extra status bar transition.
    return [self lc_applyOverrideWithFadeDuration:0];
}

+ (void)lc_decideSwitcherRoute {
    if (LCStatusBarRouteDecided) return;
    LCStatusBarRouteDecided = YES;
    SEL original = NSSelectorFromString(@"_effectiveStatusBarHiddenViewController");
    Method system = class_getInstanceMethod(UIViewController.class, original);
    Method ours = class_getInstanceMethod(UIViewController.class,
                                          @selector(lc_effectiveStatusBarHiddenViewController));
    // A missing getter is a system this was not read against,
    // and the override below answers there instead.
    if (system && ours
        && method_getImplementation(system)
               != method_getImplementation(ours)) {
        method_exchangeImplementations(system, ours);
        LCStatusBarViewControllerRoute = YES;
    }
    LCNavLogF(@"[LCNav] status bar switcher route: %@",
              LCStatusBarViewControllerRoute ? @"view controller fade"
                                             : @"private override fallback");
}

+ (void)lc_setSwitcherStatusBarHidden:(BOOL)hidden fadeDuration:(NSTimeInterval)duration {
    [self lc_decideSwitcherRoute];
    // Asking for what already stands restarts no fade: the pause
    // faded the bar at its haptic, and the cards standing up a
    // hand's beat later must not start it over.
    if (hidden == LCSwitcherStatusBarHidden
        && LCStatusBarViewControllerRoute) return;
    LCSwitcherStatusBarHidden = hidden;
    if (!LCStatusBarViewControllerRoute) {
        // Asked even for what stands: the override remembers what
        // a scene actually took, so this is nothing once applied
        // and a retry where no scene had taken it yet.
        [self lc_applyOverrideWithFadeDuration:duration];
        return;
    }
    // The documented fade, whole: the answer changed above, and
    // the update is asked for inside an animation block of the
    // caller's length -- the pause's 0.42 with the blur, an exit's
    // or a card's growth's 0.46, a retreat's 0.24 -- so the bar
    // travels on the same clock as the motion it belongs to, in
    // and out alike. Coming back, the effective controller is the
    // screen's own again, whose update animation is fade by
    // default and nowhere overridden in this app. Asked of every
    // window's root and the covers over it, because which of them
    // UIKit holds controlling -- desktop, guest cover, Settings
    // -- is its to say, and asking the rest is nothing. One update
    // per change of mind; the system animates the bar itself, out
    // of process, at no cost here past the ask.
    void (^update)(void) = ^{
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if (![scene isKindOfClass:UIWindowScene.class]) continue;
            for (UIWindow *window in ((UIWindowScene *)scene).windows) {
                for (UIViewController *controller = window.rootViewController;
                     controller;
                     controller = controller.presentedViewController) {
                    [controller setNeedsStatusBarAppearanceUpdate];
                }
            }
        }
    };
    if (duration > 0) {
        [UIView animateWithDuration:duration delay:0
                            options:UIViewAnimationOptionCurveEaseInOut
                                  | UIViewAnimationOptionBeginFromCurrentState
                         animations:update completion:nil];
    } else {
        update();
    }
    LCNavLogF(@"[LCNav] status bar switcher claim: %@ over %.2fs",
              hidden ? @"hidden" : @"shown", duration);
}

/// The private scene-wide override: the per-app fix's claim, and
/// the switcher's too only where the view-controller route could
/// not stand up. A fade here hands the animated setter parameters
/// built the way the system builds its own for the text loupe --
/// a fresh `UIStatusBarHideAnimationParameters` from its default
/// parameters, fade named, the length set; the class, the
/// initializer, the `int` hide animation and the duration are all
/// as the iOS 17 and iOS 26 runtime headers have them, and every
/// one is asked for by name at runtime. Anything missing, or an
/// exception from any of it, falls back to the plain setter: the
/// bar still goes where it was asked, at worst without the fade.
/// Not wrapped in a `UIView` animation: the parameters carry
/// their own clock, and an empty animation block around a scene
/// setting is one more thing for UIKit to coalesce away.
/// Returns YES where the answer stands: applied to at least one
/// scene, or already standing.
+ (BOOL)lc_applyOverrideWithFadeDuration:(NSTimeInterval)duration {
    BOOL hidden = LCFixStatusBarHidden
        || (!LCStatusBarViewControllerRoute && LCSwitcherStatusBarHidden);
    if (hidden == LCAppliedOverrideHidden) return YES;
    SEL plain = NSSelectorFromString(@"_setOverridingStatusBarHidden:");
    SEL animated = NSSelectorFromString(@"_setOverridingStatusBarHidden:animationParameters:");
    id parameters = nil;
    if (duration > 0) {
        @try {
            Class parametersClass = NSClassFromString(@"UIStatusBarHideAnimationParameters");
            SEL make = NSSelectorFromString(@"initWithDefaultParameters");
            if (parametersClass && [parametersClass instancesRespondToSelector:make]) {
                parameters = ((id (*)(id, SEL))objc_msgSend)([parametersClass alloc], make);
            }
            SEL setHideAnimation = NSSelectorFromString(@"setHideAnimation:");
            if ([parameters respondsToSelector:setHideAnimation]) {
                ((void (*)(id, SEL, int))objc_msgSend)(
                    parameters, setHideAnimation, (int)UIStatusBarAnimationFade);
            }
            if ([parameters respondsToSelector:@selector(setDuration:)]) {
                ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(
                    parameters, @selector(setDuration:), duration);
            }
        } @catch (NSException *exception) {
            parameters = nil;
        }
    }
    BOOL applied = NO;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        UIStatusBarManager *manager = ((UIWindowScene *)scene).statusBarManager;
        if (!manager) continue;
        @try {
            if (parameters && [manager respondsToSelector:animated]) {
                ((void (*)(id, SEL, BOOL, id))objc_msgSend)(manager, animated, hidden, parameters);
                applied = YES;
            } else if ([manager respondsToSelector:plain]) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(manager, plain, hidden);
                applied = YES;
            }
        } @catch (NSException *exception) {
            // The animated door refused what it was handed: the
            // plain one, once, so the bar is never left standing
            // where nobody asked for it.
            @try {
                if ([manager respondsToSelector:plain]) {
                    ((void (*)(id, SEL, BOOL))objc_msgSend)(manager, plain, hidden);
                    applied = YES;
                }
            } @catch (NSException *refused) {
            }
        }
    }
    // Only what a scene actually took is remembered as standing:
    // no scene yet leaves the claims unapplied, and the next door
    // to ask puts them again.
    if (applied) LCAppliedOverrideHidden = hidden;
    return applied;
}

- (void)handleTapAction:(UIAction *)action {
    // Virtual windows first: a stale native-window controller
    // from an earlier native-mode window must not swallow the
    // status bar tap a maximized virtual window's guest should
    // get. The host declines when no virtual window is up
    // (native mode, or the desktop), and only then does the
    // native window — or the system — get the tap.
    // A full-screen app shown through the system's zoom first: the
    // presentation is .fullScreen, so the window host is in no window
    // and the hosting check below can never pass — every clock and
    // capsule tap in the band used to fall through to the system, which
    // read as traffic lights that took several taps and a full screen
    // that answered nothing. The zoom window sorts the tap out exactly
    // as the host's frontmost window does, and what its capsule does not
    // claim is its guest's scroll-to-top, as it was before the zoom.
    DecoratedAppSceneViewController *zoomWindow = DecoratedAppSceneViewController.lc_zoomPresentedWindow;
    if (zoomWindow && zoomWindow.view.window.windowScene.statusBarManager == self) {
        if ([zoomWindow handleStatusBarTapAction:action]) {
            return;
        }
        if (!zoomWindow.view.hidden) {
            [zoomWindow.appSceneVC handleStatusBarTapAction:action];
            return;
        }
    }
    VirtualWindowsHostView *hostingView = MultitaskDockManager.shared.windowHostingView;
    BOOL isHostingScene = hostingView.window.windowScene.statusBarManager == self;
    if(isHostingScene && [hostingView handleStatusBarTapAction:action]) {
        return;
    }
    if(self.nativeWindowViewController) {
        [self.nativeWindowViewController handleStatusBarTapAction:action];
        return;
    }
    [super handleTapAction:action];
}
@end

// The private class UIKit asks for the status bar manager
// class; declared here so the category implementation below
// matches a visible prototype.
@interface UIApplication (LiveContainerStatusBarManagerClass)
+ (Class)_statusBarManagerClass;
@end

@implementation UIApplication(LiveContainer)
+ (Class)_statusBarManagerClass {
    if (@available(iOS 16.0, *)) {
        return LCStatusBarManager.class;
    } else {
        return UIStatusBarManager.class;
    }
}
@end
