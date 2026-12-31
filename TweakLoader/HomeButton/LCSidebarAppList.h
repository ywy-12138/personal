@import UIKit;

NS_ASSUME_NONNULL_BEGIN

// One app Ncontainer has installed, as the sidebar over a running app shows
// it. Read straight from the folders the apps live in, the way the share
// extension reads them: this process is Ncontainer turned into the running
// app, so it can still see Ncontainer's own Documents and the app group's
// Ncontainer folder, and no host process is asked for anything.
@interface LCSidebarApp : NSObject

// The app bundle's folder name ("Foo.app"), which is what a launch names:
// LCBootstrap and LCSharedUtils' launchToGuestAppWithURL: take it as the
// bundle-name, not the bundle identifier.
@property (nonatomic, readonly) NSString *relativeBundlePath;
// The name under the icon, as LCAppInfo's displayName reads it.
@property (nonatomic, readonly) NSString *displayName;
// The app's default container folder (LCAppInfo.plist's LCDataUUID), or nil
// when it has none yet. A launch names it so the app opens in the container
// it always opens in.
@property (nonatomic, readonly, nullable) NSString *containerFolderName;
// Whether the app asks for Face ID / the passcode before it opens
// (LCAppInfo.plist's isLocked). The sidebar asks before switching to it,
// as handleLiveContainerLaunch does for a launch link.
@property (nonatomic, readonly) BOOL isLocked;
// Whether this is the app running now, which the sidebar marks and does
// not switch to.
@property (nonatomic, readonly) BOOL isCurrentApp;

@end

// A running icon load, so the strip can stop it when it closes or a newer
// list replaces the one being loaded. Cancelling is checked between icons;
// an icon already decoding finishes and is dropped.
@interface LCSidebarIconLoad : NSObject
- (void)cancel;
@end

// A running app-list read, so closing or reopening the strip stops the
// read it no longer wants instead of leaving it walking every bundle
// folder (and a second read walking them again beside it) inside the
// guest. Cancelling is checked between entries; a cancelled read
// delivers nothing.
@interface LCSidebarListLoad : NSObject
- (void)cancel;
@end

@interface LCSidebarAppList : NSObject

// Every installed app the sidebar may show, most recently opened first and
// the rest by name: the private apps in Documents/Applications and the
// shared ones in the app group's Ncontainer/Applications, a private app
// winning over a shared one with the same folder name, as findBundleWith-
// BundleId: looks. Hidden apps are left out entirely: the desktop keeps
// them behind authentication, and a strip over another app is no place to
// name them. Metadata only (folders and plists, no icon decoding), read
// off the main thread; `completion` runs on the main queue.
+ (LCSidebarListLoad *)loadWithCompletion:(void (^)(NSArray<LCSidebarApp *> *apps))completion;

// Decodes each app's icon one at a time on a serial utility queue, in list
// order, downsampled to the strip's icon size at `displayScale` (the
// strip's own, so a 2x screen never retains 3x bitmaps for every
// installed app) before it reaches the main thread, and hands each
// finished icon to `progress` on the main queue with the app's index;
// the strip keeps it in the row it lands in. An app with no readable
// icon reports nil and keeps its letter tile. `completion` runs on the
// main queue when the load ends or is cancelled.
+ (LCSidebarIconLoad *)loadIconsForApps:(NSArray<LCSidebarApp *> *)apps
                           displayScale:(CGFloat)displayScale
                               progress:(void (^)(NSUInteger index,
                                                  UIImage * _Nullable icon))progress
                             completion:(void (^)(NSUInteger loaded,
                                                  NSUInteger missing,
                                                  BOOL cancelled))completion;

@end

// Logs the process's physical memory footprint at a named sidebar stage,
// so a jetsam kill after the strip opens can be told from an exception by
// how the footprint moved between stages. Stage logs only; the footprint
// is the guest process's own, which the strip shares.
void LCSidebarLogFootprint(NSString *stage);

// One sidebar stage line, where the diagnostic log is on
// (Settings > Advanced, the switch every other guest line
// answers to; off by default, when nothing here formats or
// writes at all). Written before it returns: appended to
// Documents/LCSidebar.log under LC_HOME_PATH (the same Documents LCNav.log
// lives in) with one synchronous O_APPEND write. No fsync and no NSLog
// mirror: a write that has returned survives the process dying, which
// is the failure these lines exist for, and fsync only buys survival
// of the device losing power -- at a per-line cost paid on the main
// thread for every row and icon the strip builds, inside a running
// guest, which is itself a way to get the process killed. Every line
// carries a millisecond timestamp,
// the pid, whether it ran on the main thread, and the process footprint,
// so the file's last line after a crash names the stage that was running,
// when, and how much memory the process held. Stage lines are logged
// before the work they name, never only after it.
void LCSidebarLogF(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);

NS_ASSUME_NONNULL_END
