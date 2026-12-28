@import UIKit;
#import "LCSidebarAppList.h"

NS_ASSUME_NONNULL_BEGIN

// The Home button window's root view controller. It keeps the button against
// an edge of the screen, lets it be dragged or flung to another place like
// AssistiveTouch, dims it after a few seconds without a touch, and leaves
// rotation, the status bar, the Home indicator and the screen edge gestures to
// the app underneath.
//
// With the sidebar on (Settings > Advanced) it also keeps the sidebar's
// edge handle against the side the button rests on (the right side when the
// button rests at the top or bottom, or when there is no button), slides
// the empty app strip out when the handle is tapped or the button is
// long-pressed, fills it once it has settled, and slides it away on a tap
// outside it. The handle takes a tap only -- no pan, no inward swipe --
// and its narrow frame is the only touch the sidebar takes while the
// strip is away, so the app keeps its own edge gestures everywhere else
// and no touch is tracking under the strip while it slides.
@interface LCHomeButtonViewController : UIViewController

// Whether the round button itself shows. Off when only the sidebar is on
// and the Home button is not; the sidebar's Home item is then the way back.
@property (nonatomic) BOOL showsHomeButton;
// Whether the sidebar's handle and strip show.
@property (nonatomic) BOOL showsSidebar;

// Called when the button is pressed, and when the sidebar's Home item is.
@property (nonatomic, copy, nullable) void (^pressHandler)(void);
// Called when an app in the sidebar is chosen. The strip is already away
// when this runs, unless the app chosen is the one running, which only
// closes the strip and never calls this.
@property (nonatomic, copy, nullable) void (^appHandler)(LCSidebarApp *app);

// Covers the app in black, as it closes to go back to Ncontainer, and calls
// `completion` once the screen is black.
- (void)fadeOutWithCompletion:(void (^)(void))completion;

// Takes the black cover away again, when Ncontainer didn't open after all.
- (void)fadeBackIn;

@end

NS_ASSUME_NONNULL_END
