//
//  HomeStatusBarVisibility.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Hides the status bar while edit mode's buttons take its place, using the
/// status bar toolbar placement on iOS 27 and later. That placement only
/// exists in the iOS 27 SDK (SwiftUI 8), so builds with an older SDK, such as
/// the Xcode 26 CI build, use the older modifier on every version.
struct HomeStatusBarVisibility: ViewModifier {
    /// Whether the status bar is hidden.
    let isHidden: Bool

    func body(content: Content) -> some View {
        #if canImport(SwiftUI, _version: 8.0)
        if #available(iOS 27.0, *) {
            content.toolbarVisibility(isHidden ? .hidden : .automatic, for: .statusBar)
        } else {
            content.statusBarHidden(isHidden)
        }
        #else
        content.statusBarHidden(isHidden)
        #endif
    }
}

extension View {
    /// Hides the status bar while `isHidden` is true.
    func homeStatusBarHidden(_ isHidden: Bool) -> some View {
        modifier(HomeStatusBarVisibility(isHidden: isHidden))
    }
}

/// Status bar hidden state, owned by the window source: the app
/// switcher's fade and the per-app status bar fix are two asks on
/// one bar -- it hides while either asks, so the switcher going
/// home can never unhide a status-bar-fix app. View controllers
/// and SwiftUI surfaces read `hidden`; a change asks every window
/// root and cover for an appearance update inside an animation
/// block of the caller's length, which is the documented fade.
@objc final class LCStatusBarState: NSObject, ObservableObject {
    @objc static let shared = LCStatusBarState()

    @Published private(set) var switcherHidden = false
    @Published private(set) var fixHidden = false

    @objc var hidden: Bool { switcherHidden || fixHidden }

    func setSwitcherHidden(_ hidden: Bool, duration: TimeInterval) {
        guard hidden != switcherHidden else { return }
        switcherHidden = hidden
        requestUpdate(duration: duration)
    }

    func setFixHidden(_ hidden: Bool) {
        guard hidden != fixHidden else { return }
        fixHidden = hidden
        requestUpdate(duration: 0)
    }

    private func requestUpdate(duration: TimeInterval) {
        let update = {
            for scene in UIApplication.shared.connectedScenes {
                guard let windowScene = scene as? UIWindowScene else { continue }
                for window in windowScene.windows {
                    var controller = window.rootViewController
                    while let current = controller {
                        current.setNeedsStatusBarAppearanceUpdate()
                        controller = current.presentedViewController
                    }
                }
            }
        }
        if duration > 0 {
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState],
                           animations: update)
        } else {
            update()
        }
    }
}
