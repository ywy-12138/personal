//
//  LCAppearance.swift
//  LiveContainerSwiftUI
//
//  Appearance mode (zContainer-style settings round,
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

    /// The window override for this mode; automatic
    /// leaves the window following the system.
    var overrideStyle: UIUserInterfaceStyle {
        switch self {
        case .automatic: return .unspecified
        case .light: return .light
        case .dark: return .dark
        }
    }

    var displayName: String {
        switch self {
        case .automatic: return "自动"
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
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
        // the app group must not hold the multitask dock's and the split
        // picker's icons in an appearance nobody chose. The parameter
        // stays for its callers, whose @AppStorage of the old key is
        // simply never written again.
        systemIsDark
    }

    /// Whether guest/desktop icons should use their
    /// dark variant right now, for callers without a
    /// view. Automatic resolves against the scene's
    /// trait collection — the system appearance,
    /// untouched by any window override a previous
    /// manual choice may still be wearing — falling
    /// back to the ambient trait collection when no
    /// scene exists yet.
    static var isDarkIcon: Bool {
        let sceneStyle = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.traitCollection.userInterfaceStyle
        let systemIsDark = (sceneStyle
            ?? UITraitCollection.current.userInterfaceStyle) == .dark
        return isDarkIcon(modeRawValue: mode.rawValue,
                          systemIsDark: systemIsDark)
    }

    /// Formerly stamped the stored mode onto every window. Since the
    /// old-zc desktop transplant (§57) SystemAppearance gives the
    /// choice to every scene through trait overrides, and since
    /// 2026-12-21 no window carries an override of ours at all, so
    /// stamping windows here would fight the scene. Kept as a no-op
    /// for its callers in SceneDelegate.
    static func applyToAllWindows() {}
}
