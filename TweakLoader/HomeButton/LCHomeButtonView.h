@import UIKit;

NS_ASSUME_NONNULL_BEGIN

// The round Home button drawn over a running app. It is the button
// Ncontainer's own screens show (HomeButton in LiveContainerSwiftUI), drawn
// with UIKit: a dark blur with a tint and a light rim (drawn the same in
// every guest; see addMaterial in LCHomeButtonView.m for why it is not
// Liquid Glass), and AssistiveTouch's rings on top. It
// shrinks a little while pressed, or dims with Reduce Motion on.
@interface LCHomeButtonView : UIControl

// The button's width and height, HomeDesign.homeButtonSize in the SwiftUI app.
@property (class, nonatomic, readonly) CGFloat diameter;

// The same rings and rim over a plain solid dark fill instead of the
// blur, for a place that must not sample another window's content
// through a backdrop -- the sidebar strip's Home row, which slides
// over the guest (see LCSidebarView).
- (instancetype)initWithFrame:(CGRect)frame solidMaterial:(BOOL)solidMaterial;

@end

NS_ASSUME_NONNULL_END
