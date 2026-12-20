#pragma once

//
//  LCStatusBarManager.h
//  LiveContainer
//
//  Created by Duy Tran on 20/2/26.
//
@import UIKit;
#import "AppSceneViewController.h"

@interface UIStatusBarManager(Private)
- (void)handleTapAction:(UIAction *)action;
@end

API_AVAILABLE(ios(16.0))
@interface LCStatusBarManager : UIStatusBarManager
@property(nonatomic) AppSceneViewController *nativeWindowViewController;
/// Hide or show the host status bar on every connected window scene via
/// UIStatusBarManager's private overriding setter (the only entry point
/// on iOS 16+). This is the per-app status bar fix's claim, unanimated.
/// Returns YES when the claim stands recorded -- at least one scene
/// applied it, or the switcher's claim below already had the bar where
/// this one asks.
+ (BOOL)lc_setOverridingStatusBarHidden:(BOOL)hidden;
/// The app switcher's claim on that same override, faded over
/// `duration` (nothing where the bar already stands as asked). The
/// switcher's window is never key, so no view controller of its own
/// can say this -- status bar appearance belongs to the key window's
/// hierarchy, the desktop or whichever cover stands over it -- and
/// the scene-wide override is the one door that reaches the desktop,
/// a guest cover and Settings alike. Two claims, one bar: it hides
/// while either asks, so the switcher going home can never unhide a
/// status-bar-fix app, and that app coming or going under the cards
/// can never flash the bar over them. Main thread, like its callers.
+ (void)lc_setSwitcherStatusBarHidden:(BOOL)hidden fadeDuration:(NSTimeInterval)duration;
@end
