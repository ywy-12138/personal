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
/// when there is none to show (the card stands its plain ground).
/// The caller owns what comes back and never gives it back, but it is
/// a copy: the standing clone (or cached zoom/genie picture) stays
/// with the window, so a later card raise pictures the guest again
/// instead of falling to the disk tier or the plain ground. On
/// stage it is a
/// fresh capture of the guest scene.
- (nullable UIView *)lc_takeSwitcherPicture;
/// When the newest real picture this window keeps in memory
/// (the switcher clone, the cached zoom picture) was captured,
/// in seconds since 1970 so it compares directly with the disk
/// still's file modification time; 0 where no real picture
/// stands. A tier whose bitmap is not a real picture -- uniform
/// black/white, transparent, unverifiable -- does not count:
/// a black frame in memory must never outrank an older good
/// still on disk (the guest's own, say) merely for being newer.
- (NSTimeInterval)lc_memoryPictureCaptureTime;
/// This window's container folder, where one stands under
/// the probed roots, for the switcher card's disk-still
/// ask: the card names this folder instead of probing by
/// uuid alone, so card and window resolve one folder.
/// Nil where none stands (a bookmark container).
- (nullable NSString *)lc_switcherStillContainerFolderPath;
/// One resource sample of this window's guest, logged at a state
/// transition the caller names (the background cap's enforcement):
/// CPU time and footprint read from the host by pid where the
/// sandbox allows it, the failure logged with its errno where it
/// does not. Event-driven only -- nothing polls.
- (void)lc_logGuestResourceSample:(NSString *)event;
/// Drops the still pictures this window keeps cached for the
/// switcher and the zoom (the switcher clone, the cached zoom
/// picture, the genie picture), for a memory warning: the next
/// card for this window stands plain or loads disk, and the next
/// capture clones afresh. Refused -- nothing dropped, NO -- while
/// the zoom cover is up or the window stands visible, so nothing
/// on the glass blanks. YES only where a cached picture really
/// went.
- (BOOL)lc_dropCachedPictures;
/// Data-wipe picture clearing: unconditional, unlike the
/// memory-warning shed above. The switcher clone, zoom
/// picture and genie picture go even while visible or under
/// the cover, any disk-still load standing loses its right
/// to install, and this window captures/persists no further
/// still for the wiped state (a transient close picture may
/// still be taken, never cached or written).
- (void)lc_wipeCachedPictures;
/// Whether the guest says its audio is playing right now, read
/// off the standing state it publishes for its container (see
/// LC_GUEST_AUDIO_PLAYING_NOTIFICATION_PREFIX in utils.h), for
/// the background cap: a guest making sound is not the one taken
/// away. NO where nothing is published or the read fails -- and
/// NO is not proof of silence, only of no published playback.
- (BOOL)lc_guestAudioPlaying;
/// Told once how an open settled: standing YES where the live
/// window stands on the glass (a zoom presentation finished, a
/// plain restore landed, a cover already up), NO where the open
/// ended without it (dismissed home, closed, exited, hidden into
/// the dock, no window to stand in). Every terminal open path
/// reports through `lc_reportOpenSettled:reason:` -- the grown
/// card's handoff waits on this signal alone, with no deadline
/// retry behind it, so a path that ends an open without
/// reporting strands that still. Set before the open; cleared
/// behind the call; nil takes a standing handler back.
@property(nonatomic, copy, nullable) void (^lc_onOpenSettled)(BOOL standing, NSString * _Nonnull reason);
/// Reports the open settled, once, to whoever waits on
/// `lc_onOpenSettled`; nothing where nobody waits. The reason is
/// logged at the report, so a device log names the exact path
/// that settled (or failed) a grown card's handoff. It is never
/// nil: every reporting path names itself.
- (void)lc_reportOpenSettled:(BOOL)standing reason:(NSString * _Nonnull)reason;
/// The same report, standing read off the glass as it stands
/// this instant (in a window, unhidden, alpha up): for the open
/// paths that end by simply showing the window plain, where
/// standing is a fact to read, not a promise to make.
- (void)lc_reportOpenStandingOrFailed:(NSString * _Nonnull)reason;
/// Whether the live guest scene, pictured by the render server
/// this instant, is uniform black -- the decoder's black stretch
/// after a foreground diff, read off the content itself. There
/// is no host signal for a remote scene's first real frame: the
/// presenter/hosting headers this target builds against expose
/// activation and the presentation view, no delegate, no
/// contents-ready callback, and the decoder's layer lives in the
/// guest process, so the server snapshot is the one content read
/// the host has. NO where no usable picture can be taken (a
/// hidden scene snapshots blank, which proves nothing) and NO
/// for a scene with any real picture in it, however dark: only
/// a frame that is black across the whole sampled grid answers
/// YES. The grown card's handoff holds its still on this alone,
/// and only where the still itself was not black.
- (BOOL)lc_liveSceneIsUniformBlack;
/// Whether the live guest scene already shows a real picture:
/// pictured content with variation in it, not no contents, a
/// transparent frame, the decoder's uniform black or the empty
/// uniform white before the first frame. The same sampled read
/// as `lc_liveSceneIsUniformBlack`; NO where no usable picture
/// can be taken. The card handoff's still dissolve and the zoom
/// cover's picture hide both wait on this, bounded.
- (BOOL)lc_liveSceneHasRealPicture;
/// Three-state content read off one sampled snapshot:
/// 0 unsampled (no usable picture), 1 sampled-blank
/// (uniform black/white/transparent), 2 sampled-real.
- (NSNumber *)lc_liveSceneContentState;
/// Adopts a card-installed disk still into the clone and
/// zoom tiers, arbitrated by capture time.
- (void)lc_adoptCardDiskStill:(UIImage *)image
                  capturedAt:(NSNumber *)capturedAt;
/// Opens a full-screen window through the system's zoom transition, growing
/// out of `rect`: a snapshot of the window is presented by iOS itself, and the
/// live window is shown the moment that entrance finishes.
/// One shot, consumed by the next zoom open: the cover arrives
/// unanimated, because something else already played the entrance
/// over the full screen (the app switcher's card grown to the
/// glass). Everything else about the open — cover, strips, edge
/// swipes — is the ordinary one.
@property(nonatomic) BOOL lc_nextZoomOpenUnanimated;
/// One shot beside it: that unanimated open came through
/// the switcher's card gate, so its cover is raised
/// generation-bound and its settled report waits on its
/// own dismissal interaction attaching.
@property(nonatomic) BOOL lc_nextZoomOpenFromCard;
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
/// A background window about to be reopened takes the launch
/// form the setting names now (`LCLaunchMultitaskMaximized`),
/// not the form it was created in: hidden windows only, split
/// and PiP excepted, decided before the door that asked reads
/// `isMaximized` to choose how it comes forward.
- (void)lc_applyLaunchFormSettingForReopenFrom:(NSString *)source
    NS_SWIFT_NAME(lc_applyLaunchFormSettingForReopen(from:));
/// The window is coming back to the stage from the dock: if it
/// left a split screen by minimizing and its partner took the
/// whole screen meanwhile, the partner goes back to its half.
- (void)prepareToReturnToStage;
- (void)minimizeWindow;
/// Brings the window back out of its multitask dock icon, the way it went
/// in (nc's flyer animation).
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
/// Screen's own split picker (old nc desktop) cancels through here.
- (void)cancelSplitPicker;
/// The split screen shared by the two snapped windows: the first
/// half's share of the screen along the split (0.5 when a pair
/// starts), and the gap between the halves where the divider sits.
@property(class, nonatomic, readonly) CGFloat splitRatio;
@property(class, nonatomic, readonly) CGFloat splitGap;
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

/// The switcher still, kept on disk: one JPEG per container,
/// `LCSwitcherStill.jpg` at the container folder's root, beside
/// `LCContainerInfo.plist` and outside the guest's Documents, so
/// it dies with the container and no registry of files is kept.
/// The in-memory clone is taken by the first card that asks and
/// shed whole on a memory warning; this is the tier under it --
/// a card whose picture is gone from memory loads the file by
/// container uuid alone, the one identity every card (running,
/// terminated, shed) still has. The image handed in is the @2x
/// switcher clone, and the image handed back stands at scale 2,
/// so its point size is the scene's bounds and a card lays it
/// out exactly as it lays out the clone. Nothing here is
/// synchronous: encoding, reading and deleting all run on one
/// serial background queue, in call order, so a delete can
/// never be overtaken by a persist queued before it.
/// What the caller knows about the owning container folder.
/// Known: `containerFolderPath` is that folder -- a real
/// directory named for the container; its
/// `LCContainerInfo.plist`, where one stands, is a
/// preference signal only, never a gate (containers made
/// or imported without one still hold the guest's still).
/// ExternalUnknown: the container stands outside the probed
/// roots (a bookmark container) -- persist and load refuse
/// rather than answer from a stranger's folder. NotFound:
/// no container stands. LegacyProbe is the uuid-only doors
/// below, for callers with no window: the probed roots
/// answer with the folder standing there, duplicates
/// chosen by plist app match, then by newest still.
typedef NS_ENUM(NSInteger, LCSwitcherStillContainerState) {
    LCSwitcherStillContainerStateLegacyProbe = 0,
    LCSwitcherStillContainerStateKnown,
    LCSwitcherStillContainerStateExternalUnknown,
    LCSwitcherStillContainerStateNotFound,
};

@interface LCSwitcherStillStore : NSObject
/// Keeps `image` as the still for the container `dataUUID`
/// names, replacing whatever stood there. Coalesced per uuid:
/// captures in quick succession encode only the latest. A uuid
/// that names no standing container folder -- or is no folder
/// name at all -- keeps nothing.
+ (void)lc_persistStillImage:(UIImage * _Nonnull)image forDataUUID:(NSString * _Nonnull)dataUUID;
/// The same, with the owning container folder named by
/// the caller that knows it (the window that captured
/// the still): the file lands in that folder whole,
/// never in a same-named folder under another root.
/// A nil folder keeps the identity-verified lookup.
+ (void)lc_persistStillImage:(UIImage * _Nonnull)image
                 forDataUUID:(NSString * _Nonnull)dataUUID
         containerFolderPath:(NSString * _Nullable)containerFolderPath;
+ (void)lc_persistStillImage:(UIImage * _Nonnull)image
                 forDataUUID:(NSString * _Nonnull)dataUUID
         containerFolderPath:(NSString * _Nullable)containerFolderPath
              containerState:(LCSwitcherStillContainerState)containerState
       expectedAppIdentifier:(NSString * _Nullable)expectedAppIdentifier;
/// The same, with the moment the picture was captured: the
/// guest writes this same file with its own still, pictured
/// before it resigns, so a host persist whose capture is no
/// newer than the file already standing is skipped whole
/// rather than overwriting the guest's fresher picture with
/// an older host frame. A nil `capturedAt` is the call itself.
+ (void)lc_persistStillImage:(UIImage * _Nonnull)image
                 forDataUUID:(NSString * _Nonnull)dataUUID
         containerFolderPath:(NSString * _Nullable)containerFolderPath
              containerState:(LCSwitcherStillContainerState)containerState
       expectedAppIdentifier:(NSString * _Nullable)expectedAppIdentifier
                  capturedAt:(NSDate * _Nullable)capturedAt;
/// The still kept for `dataUUID`, decoded off the main queue,
/// or nil where none stands, the file will not decode, or
/// what it decodes to is not a real picture (a black frame
/// kept by an older capture is a miss, not a still).
/// `completion` is called exactly once, on the main queue.
+ (void)lc_loadStillImageForDataUUID:(NSString * _Nonnull)dataUUID completion:(void (^ _Nonnull)(UIImage * _Nullable image))completion;
+ (void)lc_loadStillImageForDataUUID:(NSString * _Nonnull)dataUUID
                 containerFolderPath:(NSString * _Nullable)containerFolderPath
                          completion:(void (^ _Nonnull)(UIImage * _Nullable image))completion;
/// The same, with the file's modification time handed back
/// beside the image (nil where no image stands), so a caller
/// holding a picture in memory can tell whether the disk
/// still -- the guest's own, pictured before it resigned --
/// is the fresher of the two. The two shorter doors above
/// keep their shape and answer through this one.
+ (void)lc_loadStillImageForDataUUID:(NSString * _Nonnull)dataUUID
                 containerFolderPath:(NSString * _Nullable)containerFolderPath
                      containerState:(LCSwitcherStillContainerState)containerState
               expectedAppIdentifier:(NSString * _Nullable)expectedAppIdentifier
                          completion:(void (^ _Nonnull)(UIImage * _Nullable image, NSDate * _Nullable mtime))completion;
/// Takes the still away, from every root it might stand in,
/// and invalidates any persist still queued for the uuid, so
/// a write already on its way cannot resurrect the file
/// behind the delete.
+ (void)lc_deleteStillForDataUUID:(NSString * _Nonnull)dataUUID;
+ (void)lc_deleteStillForDataUUID:(NSString * _Nonnull)dataUUID
              containerFolderPath:(NSString * _Nullable)containerFolderPath;
+ (void)lc_deleteStillForDataUUID:(NSString * _Nonnull)dataUUID
              containerFolderPath:(NSString * _Nullable)containerFolderPath
                   containerState:(LCSwitcherStillContainerState)containerState
            expectedAppIdentifier:(NSString * _Nullable)expectedAppIdentifier;
/// Takes away every still whose container folder is not in
/// `keepDataUUIDs` -- the containers that no longer exist, or
/// no longer stand in the switcher. Kept folders are never
/// touched, and a nil keep set sweeps nothing: without the
/// list of what stands, there is nothing safe to take away.
+ (void)lc_sweepStillFilesKeepingDataUUIDs:(NSSet<NSString *> * _Nonnull)keepDataUUIDs;
@end
