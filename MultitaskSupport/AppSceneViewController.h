#pragma once

//
//  AppSceneView.h
//  LiveContainer
//
//  Created by s s on 2025/5/17.
//
#import "UIKitPrivate+MultitaskSupport.h"
#import "FoundationPrivate.h"
@import UIKit;
@import Foundation;


@class AppSceneViewController;

API_AVAILABLE(ios(16.0))
@protocol AppSceneViewControllerDelegate <NSObject>
- (void)appSceneVCAppDidExit:(AppSceneViewController*)vc;
- (void)appSceneVC:(AppSceneViewController*)vc didInitializeWithError:(NSError*)error;
@optional
- (void)appSceneVC:(AppSceneViewController*)vc didUpdateFromSettings:(UIMutableApplicationSceneSettings *)settings transitionContext:(id)context lifecycleActionType:(uint32_t)actionType;
- (void)appSceneVCWillActivateScene:(AppSceneViewController *)vc;
@end

API_AVAILABLE(ios(16.0))
@interface AppSceneViewController : UIViewController<_UISceneSettingsDiffAction>
@property(nonatomic) NSString* bundleId;
@property(nonatomic) NSString* dataUUID;
@property(nonatomic) int pid;
@property(nonatomic) id<AppSceneViewControllerDelegate> delegate;
@property(nonatomic) BOOL isAppRunning;
@property(nonatomic) BOOL shouldIgnoreSceneUpdates, shouldSkipDebounceOnce;
@property(nonatomic) CGFloat scaleRatio;
@property(nonatomic) UIView* contentView;
@property(nonatomic) _UIScenePresenter *presenter;
@property(nonatomic) _UISceneHostingController *hostingController API_AVAILABLE(ios(17.0));
- (instancetype)initWithBundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID delegate:(id<AppSceneViewControllerDelegate>)delegate;
- (void)setBackgroundNotificationEnabled:(bool)enabled;
/// The guest scene told, in so many words, that it is in the
/// foreground and deactivated for no reason. Moving a live window
/// between the stage and a zoom cover takes its view out of the
/// window for an instant (or, full-screen cover down, until the
/// presenter returns), and UIKit answers that with a background
/// settings diff — a playing video pauses for a swap the user
/// never left. Called the moment the window lands where it is
/// going, and again once the stage is back in the window; never
/// on a window going home, which should pause. Deliberately not
/// setBackgroundNotificationEnabled:, whose other branch rewires
/// the extension's background observers.
- (void)lc_pinSceneForeground;
/// Scene state owned here, in the window source: sent home and not
/// yet reopened. Frame syncs while home must not write foreground
/// back on; reopening clears it and unhides, letting the hosting
/// controller activate as upstream. No scene door is intercepted.
@property(nonatomic, readonly) BOOL lc_sceneSentHome;
- (BOOL)lc_clearSceneSentHome;
- (void)lc_sendSceneHome;
- (void)lc_writeSceneBackgroundOnce;
/// Foreground but deactivated, only with reasons the scene really
/// stands in or a diff really carried. NO when none were seen.
- (BOOL)lc_pauseSceneDeactivated;
- (void)lc_noteDeactivationReasons:(NSUInteger)reasons;
/// The window's corners as the guest scene must draw them:
/// the per-corner radii for its cornerRadiusConfiguration
/// (all 28 floating, none full screen, only the divider-side
/// pair in a split half), plus the uniform radius and masked
/// corners for this controller's view and content view, so
/// the scene's own layers clip to the same shape the window
/// does instead of leaving black corners while it grows.
/// Stored here and re-applied on every settings update, and
/// pushed to the scene at once when they change.
- (void)setSceneCornerRadiiTopLeft:(CGFloat)topLeft bottomLeft:(CGFloat)bottomLeft bottomRight:(CGFloat)bottomRight topRight:(CGFloat)topRight maskedCorners:(CACornerMask)maskedCorners layerCornerRadius:(CGFloat)layerCornerRadius;
- (void)updateFrameWithSettingsBlock:(void (^)(UIMutableApplicationSceneSettings *settings))block;
- (void)updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
- (void)appTerminationCleanUp;
- (void)terminate;
- (void)openURLScheme:(NSString *)urlString;
- (void)handleStatusBarTapAction:(UIAction *)action;
- (BOOL)usesHostingControllerAPI;
@end

