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
/// The app switcher's claim on the bar, faded over `duration`
/// (nothing where the bar already stands as asked). Not the
/// override above: on the device its animated setter still took
/// the bar whole in one frame, because a scene setting is snapped
/// by the next unanimated appearance update, and standing the
/// cards up always has one in that breath. This is the documented
/// view-controller fade instead -- while the claim stands, the
/// effective status bar controller UIKit walks to from the key
/// window (the desktop, or the guest/Settings cover over it; the
/// switcher's own window is never key and is asked nothing) is a
/// controller that hides the bar by fade, and the update is asked
/// for inside an animation block of `duration`. Where that private
/// getter is missing, the claim joins the override's, parameters
/// built as the system builds its own. Two claims, one bar: it
/// hides while either asks, so the switcher going home can never
/// unhide a status-bar-fix app. Main thread, like its callers.
+ (void)lc_setSwitcherStatusBarHidden:(BOOL)hidden fadeDuration:(NSTimeInterval)duration;
@end
