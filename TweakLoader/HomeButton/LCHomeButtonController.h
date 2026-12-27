@import UIKit;

NS_ASSUME_NONNULL_BEGIN

// Puts the Home button over an app Ncontainer runs, and takes the person back
// to Ncontainer when they press it. Ncontainer turned into the app when it
// opened it, so going back means opening Ncontainer again with no app chosen:
// LCSharedUtils' launchToGuestAppWithClassicMode:, as the Home Screen uses to
// open apps, which Ncontainer's launch takes as a request for its own screens.
// First it tells the app it is going to the background (LCAppDeparture), as
// pressing Home on the iPhone does, so the app can save before it ends.
//
// With the sidebar on (Settings > Advanced) the same window also carries
// the sidebar: an edge handle that slides out a strip of every installed
// app, the Home button at its top. Choosing an app leaves the same way and
// opens Ncontainer turned into that app instead, through LCSharedUtils'
// launchToGuestAppWithURL: and the launch link the desktop uses, so JIT,
// classic mode and the app's default container are all handled where they
// already are. The app list is read from the folders the apps live in
// (LCSidebarAppList); no host process is asked, because in direct open
// there isn't one: this process is Ncontainer and the app at once.
//
// TweakLoader starts it in every app Ncontainer runs itself. It stays out of
// apps in multitask windows (LiveProcess), which Ncontainer's windows already
// frame. An app whose settings turn the Home button off loses the button,
// not the sidebar.
@interface LCHomeButtonController : NSObject

// The one controller of this app's process.
@property (class, nonatomic, readonly) LCHomeButtonController *sharedController;

// Shows the button as soon as the app's screen is up, and again on whichever
// screen the app comes back to.
- (void)start;

@end

NS_ASSUME_NONNULL_END
