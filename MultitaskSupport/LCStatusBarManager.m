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
#import <objc/message.h>

/// A view controller that exists only to be asked how the system
/// fades a status bar: `preferredStatusBarUpdateAnimation` is the
/// public half, and UIKit's own hide-animation parameters for it
/// (the private getter every view controller answers) the other.
/// Nothing of the parameters' shape is guessed here -- the object
/// is the system's, made by the system, and only its duration is
/// set, where it answers to that by name.
@interface LCStatusBarFadeViewController : UIViewController
@end

@implementation LCStatusBarFadeViewController
- (UIStatusBarAnimation)preferredStatusBarUpdateAnimation {
    return UIStatusBarAnimationFade;
}
@end

/// The two claims on the one overriding setter, and what was last
/// actually put to the scenes. The bar hides while either claim
/// asks; a claim that changes nothing on the glass runs no setter
/// and no animation, so a fade already travelling is never
/// restarted by a second door asking for the same thing.
static BOOL LCFixStatusBarHidden = NO;
static BOOL LCSwitcherStatusBarHidden = NO;
static BOOL LCAppliedStatusBarHidden = NO;

@interface LCStatusBarManager ()
+ (BOOL)lc_applyStatusBarClaimsWithFadeDuration:(NSTimeInterval)duration;
@end

@implementation LCStatusBarManager
+ (BOOL)lc_setOverridingStatusBarHidden:(BOOL)hidden {
    LCFixStatusBarHidden = hidden;
    // Unanimated, as it always was: bringing an app to front
    // should not run an extra status bar transition.
    return [self lc_applyStatusBarClaimsWithFadeDuration:0];
}

+ (void)lc_setSwitcherStatusBarHidden:(BOOL)hidden fadeDuration:(NSTimeInterval)duration {
    LCSwitcherStatusBarHidden = hidden;
    [self lc_applyStatusBarClaimsWithFadeDuration:duration];
}

/// Puts the claims' answer to every connected window scene, where
/// it differs from what stands there. A fade asks the animated
/// setter with the system's own fade parameters, made inside a
/// `UIView` animation of the same length -- the breath
/// `setNeedsStatusBarAppearanceUpdate` is documented to be wrapped
/// in, so whichever of the two UIKit reads its clock from, it reads
/// this one. No parameters, no animated setter, or an exception
/// from either falls back to the plain setter in that same breath:
/// the bar still goes where it was asked, at worst without the
/// fade. Said plainly: the fade itself is the system's to run or
/// not -- there is no public clock for an overriding status bar --
/// so its length on the glass is a device question, never a promise
/// made here. Cost: one setter per change of mind, no timer, no
/// display link, nothing resident but three booleans and the fade
/// view controller, which is never put in a window.
/// Returns YES where the answer stands: applied to at least one
/// scene, or already standing.
+ (BOOL)lc_applyStatusBarClaimsWithFadeDuration:(NSTimeInterval)duration {
    BOOL hidden = LCFixStatusBarHidden || LCSwitcherStatusBarHidden;
    if (hidden == LCAppliedStatusBarHidden) return YES;
    __block BOOL applied = NO;
    void (^apply)(void) = ^{
        SEL plain = NSSelectorFromString(@"_setOverridingStatusBarHidden:");
        SEL animated = NSSelectorFromString(@"_setOverridingStatusBarHidden:animationParameters:");
        id parameters = nil;
        if (duration > 0) {
            @try {
                static LCStatusBarFadeViewController *fade;
                static dispatch_once_t once;
                dispatch_once(&once, ^{ fade = [LCStatusBarFadeViewController new]; });
                SEL getter = NSSelectorFromString(@"_preferredStatusBarHideAnimationParameters");
                if ([fade respondsToSelector:getter]) {
                    parameters = ((id (*)(id, SEL))objc_msgSend)(fade, getter);
                }
                if ([parameters respondsToSelector:@selector(setDuration:)]) {
                    ((void (*)(id, SEL, NSTimeInterval))objc_msgSend)(
                        parameters, @selector(setDuration:), duration);
                }
            } @catch (NSException *exception) {
                parameters = nil;
            }
        }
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
                } else if ([manager respondsToSelector:animated]) {
                    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(manager, animated, hidden, nil);
                    applied = YES;
                }
            } @catch (NSException *exception) {
                // The animated door refused what it was handed:
                // the plain one, once, so the bar is never left
                // standing where nobody asked for it.
                @try {
                    if ([manager respondsToSelector:plain]) {
                        ((void (*)(id, SEL, BOOL))objc_msgSend)(manager, plain, hidden);
                        applied = YES;
                    }
                } @catch (NSException *refused) {
                }
            }
        }
    };
    if (duration > 0) {
        [UIView animateWithDuration:duration delay:0
                            options:UIViewAnimationOptionCurveEaseInOut
                                  | UIViewAnimationOptionBeginFromCurrentState
                         animations:apply completion:nil];
    } else {
        apply();
    }
    // Only what a scene actually took is remembered as standing:
    // no scene yet leaves the claims unapplied, and the next door
    // to ask -- either claim, either way -- puts them again.
    if (applied) LCAppliedStatusBarHidden = hidden;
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
