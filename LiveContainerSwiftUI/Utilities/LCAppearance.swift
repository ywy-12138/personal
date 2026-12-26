//
//  LCAppearance.swift
//  LiveContainerSwiftUI
//
//  Whether icons use their dark variant, for callers without
//  a view. Settings > Appearance writes ZCAppearance and
//  SystemAppearance gives that choice to every scene as a
//  system trait (Automatic removes the override, so iOS
//  itself answers), so the scene trait already IS the
//  choice. Views read their colour scheme, which is the
//  same answer and refreshes them when it changes; this
//  is only the non-view form of that reading.
//

import UIKit

enum LCAppearance {
    /// Whether guest/desktop icons should use their dark
    /// variant right now: the scene's trait collection --
    /// the chosen appearance, Automatic included -- falling
    /// back to the ambient trait collection when no scene
    /// exists yet.
    static var isDarkIcon: Bool {
        let sceneStyle = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.traitCollection.userInterfaceStyle
        return (sceneStyle
            ?? UITraitCollection.current.userInterfaceStyle) == .dark
    }
}
