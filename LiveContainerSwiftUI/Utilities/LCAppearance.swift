//
//  LCAppearance.swift
//  LiveContainerSwiftUI
//
//  Appearance mode (Ncontainer-style settings round,
//  2026-12-13): one three-state choice — automatic
//  (follow iOS), light, or dark — replaces the old
//  "dark mode icon" switch. The mode is stored in the
//  app-group defaults under LCAppearanceMode
//  (0 automatic / 1 light / 2 dark; absent means
//  automatic, so the old darkModeIcon value is simply
//  ignored) and applied at window level through
//  overrideUserInterfaceStyle, so the whole host UI —
//  desktop, settings, dock — switches together and
//  SwiftUI's colorScheme follows. Icons do NOT rely
//  on that override reaching their window: every icon
//  source observes the stored mode itself and resolves
//  it through isDarkIcon(modeRawValue:systemIsDark:)
//  (manual light/dark answer directly, automatic
//  follows the system), so a mode change re-renders
//  them at once even where colorScheme has not moved.
//  Non-view callers use LCAppearance.isDarkIcon.
//

import SwiftUI
import UIKit

enum LCAppearanceMode: Int {
    case automatic = 0
    case light = 1
    case dark = 2
}

enum LCAppearance {
    static let defaultsKey = "LCAppearanceMode"

    /// The stored mode; anything missing or unknown
    /// reads as automatic.
    static var mode: LCAppearanceMode {
        LCAppearanceMode(rawValue: LCUtils.appGroupUserDefault.integer(forKey: defaultsKey)) ?? .automatic
    }

    /// The one icon-variant rule, shared by every icon
    /// source: explicit light/dark answer directly and
    /// never consult the system; automatic follows it.
    /// Views pass their colorScheme as systemIsDark —
    /// in automatic the window carries no override, so
    /// colorScheme IS the system appearance there.
    static func isDarkIcon(modeRawValue: Int, systemIsDark: Bool) -> Bool {
        // The mode is not consulted any more. Settings > Appearance
        // writes ZCAppearance and SystemAppearance gives it to every
        // scene as a system trait, so the colour scheme a view reads --
        // and the scene trait the caller below reads -- already IS the
        // choice, Automatic included. LCAppearanceMode has had no
        // writer since that change, and a value an older build left in
        // the app group must not hold icons in an appearance nobody
        // chose. The parameter stays for legacy callers. Icon artwork
        // itself follows the effective answer below, not this.
        systemIsDark
    }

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
