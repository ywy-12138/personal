#pragma once

@import UIKit;
#import "FoundationPrivate.h"
#import "AppSceneViewController.h"

API_AVAILABLE(ios(16.0))
@interface DecoratedAppSceneViewController : UIViewController<AppSceneViewControllerDelegate>
@property(nonatomic) AppSceneViewController* appSceneVC;
@property(nonatomic) UIStackView *view;
@property(nonatomic) UIView *resizeHandle;
@property(nonatomic) UIView *tapOutsideScrim;

@property(nonatomic) BOOL isMaximized;
@property(nonatomic) CGFloat scaleRatio;
/// Where this window's icon is on screen — set right after the window is
/// created, or by the Home Screen as it hands over a tap. A full-screen window
/// uses it as the anchor the system's zoom transition grows out of and shrinks
/// back into; empty means "no icon showing", and the middle of the screen.
@property(nonatomic) CGRect zoomIconRect;
/// Whether the system's zoom presentation is up for this window (the snapshot
/// picture standing in for the live guest while the system animates).
@property(nonatomic, readonly) BOOL isZoomPresented;
/// Termination was asked for, or the process once ran and no longer does:
/// a window no tap should ever bring back. A fresh window whose pid has
/// not been assigned yet is not dead.
@property(nonatomic, readonly) BOOL lc_isDead;
/// A still picture of this window for the app switcher's card, or nil
/// when there is none to show (the card draws the app's icon instead).
/// On stage it is a fresh capture of the guest scene, the window's one
/// cached zoom snapshot left exactly as it was — the switcher opening
/// must not move what a close gesture will shrink. Out of sight it is
/// that cached picture itself, or the genie's, lent rather than copied
/// (a snapshot view has no copy): only while it stands in no hierarchy,
/// and the borrower must put it back with the geometry, transform and
/// opacity it was lent with, which the zoom's install and the genie's
/// trip back out both read.
- (nullable UIView *)lc_switcherSnapshotView;
/// Opens a full-screen window through the system's zoom transition, growing
/// out of `rect`: a snapshot of the window is presented by iOS itself, and the
/// live window is shown the moment that entrance finishes.
/// One shot, consumed by the next zoom open: the cover arrives
/// unanimated, because something else already played the entrance
/// over the full screen (the app switcher's card grown to the
/// glass). Everything else about the open — cover, strips, edge
/// swipes — is the ordinary one.
@property(nonatomic) BOOL lc_nextZoomOpenUnanimated;
- (void)lc_openFullScreenWithZoomFromRect:(CGRect)rect NS_SWIFT_NAME(lc_openFullScreenWithZoom(fromRect:));
/// Closes it the same way, shrinking into the icon. The window hides when
/// the picture is gone; the guest is left exactly as a minimized window
/// leaves it — running, foreground settings untouched.
- (void)lc_closeFullScreenWithZoomAnimated:(BOOL)animated completion:(void (^)(void))completion NS_SWIFT_NAME(lc_closeFullScreenWithZoom(animated:completion:));
/// The cards accepted this window: its gesture pause becomes the
/// background hold now, before the driver is cancelled, so the
/// spring-back's activation is suppressed instead of replaying
/// the guest under the cards.
- (void)lc_holdGuestBackgroundForSwitcher;
/// The container the window's app runs in.
@property(nonatomic, readonly) NSString *dataUUID;
/// Which half of the screen the window is snapped to: 0 floating,
/// 1 first half (top in portrait, left in landscape), 2 second half.
@property(nonatomic, readonly) NSInteger snapSlot;
- (instancetype)initWindowName:(NSString*)windowName bundleId:(NSString*)bundleId dataUUID:(NSString*)dataUUID rootVC:(UIViewController*)rootVC;
- (void)closeWindow;
- (void)maximizeWindow;
/// The window is coming back to the stage from the dock: if it
/// left a split screen by minimizing and its partner took the
/// whole screen meanwhile, the partner goes back to its half.
- (void)prepareToReturnToStage;
- (void)minimizeWindow;
/// Brings the window back out of its multitask dock icon, the way it went
/// in (zc's flyer animation).
- (void)restoreFromDock;
- (void)minimizeWindowPiP;
- (void)unminimizeWindowPiP;
- (void)updateVerticalConstraints;
- (void)updateVerticalConstraintsAnimated:(BOOL)animated;
/// Snaps the window into a half (1 or 2). With `showPicker`, the other
/// half offers the installed apps to open beside it, unless another
/// window already fills that half.
- (void)snapToSlot:(NSInteger)slot showPicker:(BOOL)showPicker NS_SWIFT_NAME(snap(toSlot:showPicker:));
/// The split picker was cancelled with the other half still empty:
/// this window takes the whole screen and drops its slot. The Home
/// Screen's own split picker (old zc desktop) cancels through here.
- (void)cancelSplitPicker;
/// The split screen shared by the two snapped windows: the first
/// half's share of the screen along the split (0.5 when a pair
/// starts), and the gap between the halves where the divider sits.
@property(class, nonatomic, readonly) CGFloat splitRatio;
@property(class, nonatomic, readonly) CGFloat splitGap;
/// Whether a visible window fills each half of `hostView`, so the
/// divider and the black backdrop behind the pair show.
+ (BOOL)hasSplitPairInHostView:(UIView *)hostView;
/// Moves the split to `ratio` (clamped so neither half gets too
/// small), resizing both snapped windows with it. With
/// `updateInsets`, the guests are told their new safe areas too —
/// on the divider letting go, rather than on every move.
+ (void)setSplitRatio:(CGFloat)ratio inHostView:(UIView *)hostView animated:(BOOL)animated updateInsets:(BOOL)updateInsets;
/// Swaps the two snapped windows between the halves, keeping each
/// the size it had (the ratio flips with them).
+ (void)swapSplitWindowsInHostView:(UIView *)hostView;
/// A touch landed at `point` (host coordinates), reported by the
/// host's hit test and by its window-level touch observer, which
/// never consumes the touch: expanded window controls shrink
/// back to the small capsule, which itself always shows, full
/// screen included, below the clock. Touches inside the guest
/// app itself never reach the host — the guest reports those
/// separately (see the implementation).
- (void)hostViewDidReceiveTouchAtPoint:(CGPoint)point isFrontmost:(BOOL)isFrontmost;
/// The traffic-light capsule's whole hit ground — its frame
/// plus the slop its hit test allows — in host coordinates,
/// or CGRectNull with no capsule standing. The host's
/// long-press claim over a floating window leaves exactly
/// this ground to the capsule (its buttons and menu) and
/// claims the rest of the window, top strip included.
@property(nonatomic, readonly) CGRect lc_lightsGroundRect;
/// A status bar tap, as UIStatusBarManager reports it. Returns YES
/// only when the tap lands on the capsule's own ground inside the
/// status bar band (or while its menu is up): the nearest button
/// runs, or the small capsule expands. A tap on the clock or
/// anywhere else in the band neither expands nor shrinks the
/// always-showing controls; it stays the guest app's
/// scroll-to-top, as in a plain full-screen app.
- (BOOL)handleStatusBarTapAction:(UIAction *)action;
/// The one window shown through the system's zoom presentation right
/// now, or nil. While it is, that window is the presented picture's
/// child and the window host is in no window at all, so anything that
/// used to find the frontmost window through the host — the status bar
/// tap above all — must ask here first.
+ (nullable DecoratedAppSceneViewController *)lc_zoomPresentedWindow NS_SWIFT_NAME(lc_zoomPresentedWindow());

// Tap-outside scrim （挡板）: a tinted view over the guest scene, below
// the window controls and resize handle. While the multitask dock is
// expanded, the first outside tap lands on it and collapses the dock.
// Lives in this container — not in the key window — because the
// window-level scrim could not claim scene-area touches (backboardd
// gives them to the scene's remote layer), while views in this
// container above the scene provably receive touches.
- (void)setTapOutsideScrimVisible:(BOOL)visible;
@property(nonatomic, copy) void (^pidAvailableHandler)(NSNumber *pid, NSError *error);
@end
