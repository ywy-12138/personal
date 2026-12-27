@import UIKit;
#import "LCSidebarAppList.h"

NS_ASSUME_NONNULL_BEGIN

// The strip that slides out over a running app when the sidebar is on: a
// vertical glass bar in the Home button's own material (dark tinted Liquid
// Glass when the app runs with it, a dark blur with a light rim otherwise),
// holding the Home button first and then every installed app, icon over
// name, scrolling when they don't fit. The app running now is ringed.
// LCHomeButtonViewController places and animates it; this view only draws
// and reports taps.
@interface LCSidebarView : UIView

// How wide the strip is.
@property (class, nonatomic, readonly) CGFloat stripWidth;

// Called when the Home item at the top is tapped.
@property (nonatomic, copy, nullable) void (^homeHandler)(void);
// Called when an app other than the one running is tapped.
@property (nonatomic, copy, nullable) void (^appHandler)(LCSidebarApp *app);

// Shows these apps under the Home item, in the order given.
- (void)setApps:(NSArray<LCSidebarApp *> *)apps;

@end

// The small pill resting against the screen edge the sidebar slides out
// from, as an Android edge panel's handle: a short glass capsule, mostly
// see-through until touched. It is the one part of the sidebar that takes
// touches while the strip is away, and only in its own narrow frame, so
// the app underneath keeps every other touch, edge gestures included.
// LCHomeButtonViewController gives it its gestures.
@interface LCSidebarHandleView : UIControl
@end

NS_ASSUME_NONNULL_END
