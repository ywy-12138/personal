//
//  LCStatusBarManager.m
//  LiveContainer
//
//  Created by Duy Tran on 20/2/26.
//
#import "LCStatusBarManager.h"
#import "LiveContainerSwiftUI-Swift.h"
#import "VirtualWindowsHostView.h"
#import "DecoratedAppSceneViewController.h"

@implementation LCStatusBarManager

- (void)handleTapAction:(UIAction *)action {
    // Virtual windows first: a stale native-window controller
    // from an earlier native-mode window must not swallow the
    // status bar tap a maximized virtual window's guest should
    // get. The host declines when no virtual window is up
    // (native mode, or the desktop), and only then does the
    // native window — or the system — get the tap.
    // A full-screen app shown through the system's zoom first: the
    // presentation is .fullScreen, so the window host is in no window
    // and the hosting check below can never pass — every clock and
    // capsule tap in the band used to fall through to the system, which
    // read as traffic lights that took several taps and a full screen
    // that answered nothing. The zoom window sorts the tap out exactly
    // as the host's frontmost window does, and what its capsule does not
    // claim is its guest's scroll-to-top, as it was before the zoom.
    DecoratedAppSceneViewController *zoomWindow = DecoratedAppSceneViewController.lc_zoomPresentedWindow;
    if (zoomWindow && zoomWindow.view.window.windowScene.statusBarManager == self) {
        if ([zoomWindow handleStatusBarTapAction:action]) {
            return;
        }
        if (!zoomWindow.view.hidden) {
            [zoomWindow.appSceneVC handleStatusBarTapAction:action];
            return;
        }
    }
    VirtualWindowsHostView *hostingView = MultitaskDockManager.shared.windowHostingView;
    BOOL isHostingScene = hostingView.window.windowScene.statusBarManager == self;
    if(isHostingScene && [hostingView handleStatusBarTapAction:action]) {
        return;
    }
    if(self.nativeWindowViewController) {
        [self.nativeWindowViewController handleStatusBarTapAction:action];
        return;
    }
    [super handleTapAction:action];
}
@end

// The private class UIKit asks for the status bar manager
// class; declared here so the category implementation below
// matches a visible prototype.
@interface UIApplication (LiveContainerStatusBarManagerClass)
+ (Class)_statusBarManagerClass;
@end

@implementation UIApplication(LiveContainer)
+ (Class)_statusBarManagerClass {
    if (@available(iOS 16.0, *)) {
        return LCStatusBarManager.class;
    } else {
        return UIStatusBarManager.class;
    }
}
@end
