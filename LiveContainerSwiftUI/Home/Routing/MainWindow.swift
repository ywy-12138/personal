//
//  MainWindow.swift
//  LiveContainerSwiftUI
//

import UIKit

/// Finds Ncontainer's main window, the one showing the Home Screen, for the
/// code that adds views to it or presents over it: multitasking's virtual
/// windows and their dock, and app windows launched from Objective-C. On iPad
/// several scenes can be connected at once, such as an app's own window or a
/// second Ncontainer window about to close, so the first connected scene could
/// be any of them. HomeRouter records the scene it accepts as the main window.
@objc final class MainWindow: NSObject {
    /// The scene HomeRouter accepted as the main window, until it disconnects.
    static weak var scene: UIWindowScene?

    /// The main window. Before HomeRouter has accepted one, it's the window of
    /// the scene in the foreground, or of any scene, which on iPhone is always
    /// the only one.
    @objc static var window: UIWindow? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let fallback = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        guard let found = scene ?? fallback else {
            return nil
        }
        // The key window only where it is the desktop's own
        // normal-level window. An overlay above normal -- the
        // switcher one level up, above all -- can be key while
        // it stands, and handing it out as the main window
        // presents over the switcher itself: a built-in screen
        // raised from its card became the switcher controller's
        // presented child, in the switcher's window, and the
        // handoff's own teardown (`rootViewController = nil`,
        // window hidden) dismissed it in the same breath it
        // stood -- card tapped, screen shown, desktop. The
        // desktop is the normal-level window, the same reading
        // the switcher itself takes for its ground
        // (`standGroundForCardOpen`); where no normal-level
        // window stands, the old fallbacks answer whole.
        if let key = found.keyWindow, key.windowLevel == .normal {
            return key
        }
        return found.windows.first {
                $0.windowLevel == .normal && !$0.isHidden
                    && $0.rootViewController != nil
            }
            ?? found.windows.first { $0.windowLevel == .normal }
            ?? found.keyWindow
            ?? found.windows.first
    }

    /// Whether a scene is the main window's, or could be: before HomeRouter
    /// has accepted a scene, any scene counts, so the first window to open
    /// isn't left out while it lays out.
    static func isMain(_ candidate: UIWindowScene?) -> Bool {
        guard let scene else {
            return true
        }
        return scene === candidate
    }
}
