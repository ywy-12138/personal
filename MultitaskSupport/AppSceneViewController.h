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
/// A host rotation transition is in flight and its
/// coordinator owns this scene's geometry: the decorated
/// window animates the window, this view and the content
/// view to the turned size alongside the rotation, and
/// plain frame syncs stand down until it lands, when the
/// window syncs the guest once at the final size. Without
/// this, layout and diffs arriving mid-turn wrote the
/// turned size instantly, anchored top-left, while the
/// screen was still turning -- landscape back to portrait
/// the picture shrank to the left first and the desktop
/// flashed on the right. Set and cleared by the decorated
/// window around the transition coordinator.
@property(nonatomic) BOOL lcRotationTransitionInFlight;
/// The orientation the guest last asked for itself (its
/// published ask, relayed by the decorated window), or
/// Unknown where it never asked. The frame sync reads it
/// when the host's standing orientation still names the
/// old class while this view's bounds already stand turned:
/// the orientation handed to the guest must be of the
/// bounds' class, on the side the guest asked for, or a
/// player that sends no diff after the turn is left with a
/// landscape frame under a portrait orientation and never
/// commits its fullscreen.
@property(nonatomic) UIInterfaceOrientation lcGuestDesiredOrientation;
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
/// The window's corners as the guest scene must draw them:
/// the per-corner radii for its cornerRadiusConfiguration
/// (28 floating, the display's radius full screen, only the
/// divider-side pair in a split half), plus the uniform
/// radius and masked corners for this controller's view and
/// content view, so the scene's own layers clip to the same
/// shape the window does instead of leaving black corners
/// while it grows. Stored here and re-applied on every
/// settings update, and pushed to the scene at once when
/// they change -- unless `pushToScene` is NO, the growing
/// window's flight, where the layers take the target radius
/// (and interpolate to it) while the guest keeps drawing
/// the radii it was last pushed until the landing re-syncs
/// with a push. Settings updates meanwhile carry the pushed
/// radii, never the deferred target.
- (void)setSceneCornerRadiiTopLeft:(CGFloat)topLeft bottomLeft:(CGFloat)bottomLeft bottomRight:(CGFloat)bottomRight topRight:(CGFloat)topRight maskedCorners:(CACornerMask)maskedCorners layerCornerRadius:(CGFloat)layerCornerRadius pushToScene:(BOOL)pushToScene;
- (void)updateFrameWithSettingsBlock:(void (^)(UIMutableApplicationSceneSettings *settings))block;
- (void)updateSettingsWithBlock:(void(^)(UIMutableApplicationSceneSettings *settings))block;
- (void)appTerminationCleanUp;
- (void)terminate;
- (void)openURLScheme:(NSString *)urlString;
- (void)handleStatusBarTapAction:(UIAction *)action;
- (BOOL)usesHostingControllerAPI;
@end

