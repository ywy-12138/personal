//
//  LCAppearance.swift
//  LiveContainerSwiftUI
//
//  Whether guest/desktop icons use their dark variant, for
//  callers without a view. The appearance choice itself lives
//  in Settings > Appearance (ZCAppearance, given to every
//  scene as a system trait by SystemAppearance); this file
//  only reads the resolved dark-artwork answer AppIconAppearance
//  saved in the app group. The old LCAppearanceMode key has
//  no writer and no reader left.
//

import SwiftUI
import UIKit

enum LCAppearance {
    /// The app-group key AppIconAppearance writes the
    /// resolved dark-artwork answer under
    /// (`effective.isDarkArtwork`: icon style choice and
    /// mode resolved against the chosen appearance), for
    /// the multitasking windows and other non-view
    /// callers that stand outside that environment.
    static let darkIconDefaultsKey = "darkModeIcon"

    /// Whether guest/desktop icons should use their
    /// dark variant right now, for callers without a
    /// view. This is the effective style answer
    /// AppIconAppearance saved, NOT the scene trait:
    /// dark system appearance with icons set to their
    /// light version answers false here, as the desktop
    /// draws them. Before that writer has ever run (no
    /// value saved yet), the scene trait is the only
    /// answer there is.
    static var isDarkIcon: Bool {
        if let saved = LCUtils.appGroupUserDefault
            .object(forKey: darkIconDefaultsKey) as? Bool {
            return saved
        }
        let sceneStyle = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.traitCollection.userInterfaceStyle
        return (sceneStyle
            ?? UITraitCollection.current.userInterfaceStyle) == .dark
    }
}

/// Hands `prefersDarkAppIcons` to a hosting root that
/// stands outside AppIconAppearance's environment --
/// the multitask dock's and split picker's own hosting
/// controllers -- from the same saved effective answer,
/// following it as it changes.
struct DarkAppIconsEnvironment<Content: View>: View {
    @AppStorage(LCAppearance.darkIconDefaultsKey,
                store: LCUtils.appGroupUserDefault)
    private var prefersDark = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .environment(\.prefersDarkAppIcons, prefersDark)
    }
}
