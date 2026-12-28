@import UIKit;
#import "LCSidebarAppList.h"

NS_ASSUME_NONNULL_BEGIN

// The strip that slides out over a running app when the sidebar is on: a
// vertical bar in a plain solid dark material with a light rim (drawn in
// LCSidebarView.m; no blur/glass backdrop sampling the guest's windows),
// holding the Home button
// first and then every installed app, icon over name, scrolling when
// they don't fit. The app running now is ringed.
// LCHomeButtonViewController places and animates it; this view only draws
// and reports taps.
@interface LCSidebarView : UIView

// How wide the strip is.
@property (class, nonatomic, readonly) CGFloat stripWidth;

// Called when the Home item at the top is tapped.
@property (nonatomic, copy, nullable) void (^homeHandler)(void);
// Called when an app other than the one running is tapped.
@property (nonatomic, copy, nullable) void (^appHandler)(LCSidebarApp *app);

// Shows these apps under the Home item, in the order given. Called only
// once the strip has finished sliding out and settled empty (the Home
// item alone), so applying a list never stacks onto the slide. Rows are
// built in small chunks across runloop turns, and icon decoding starts
// only after every row exists, then lands one icon at a time off the
// main thread, replacing each row's letter tile.
- (void)setApps:(NSArray<LCSidebarApp *> *)apps;

// Takes the app rows and their icons back out, stopping any row building
// or icon loading still running. Called when the strip has slid away, so
// a hidden strip retains no app list, rows or icon bitmaps inside the
// guest process between openings.
- (void)clearApps;

@end

// The small pill resting against the screen edge the sidebar slides out
// from, as an Android edge panel's handle: a short solid capsule. It is
// the one part of the sidebar that takes touches while the strip is
// away, and only a tap in its own narrow frame, so the app underneath
// keeps every other touch, edge gestures included: there is deliberately
// no pan on it, so no touch is ever tracking on the handle while the
// strip and its scrim come to the front over it, and no inward swipe
// competes with the guest app's own edge gestures.
@interface LCSidebarHandleView : UIControl
@end

NS_ASSUME_NONNULL_END
