#pragma once

//
//  VirtualWindowsHostView.h
//  LiveContainer
//
//  Created by Duy Tran on 22/2/26.
//
@import UIKit;

API_AVAILABLE(ios(16.0))
@interface VirtualWindowsHostView: UIView
@property(nonatomic) BOOL shouldForwardTapAction;
- (BOOL)handleStatusBarTapAction:(UIAction *)action;
/// Shows, hides or repositions the split-screen divider (the white
/// pill between two snapped windows) and the black backdrop
/// behind the pair, to match the windows now in the halves.
/// Called as windows snap, leave, minimize or close.
- (void)refreshSplitDivider;
/// As above, sliding the divider to its new place with the
/// windows when they animate there (a swap, a detent settling).
- (void)refreshSplitDividerAnimated:(BOOL)animated;
@end
