//
//  SystemAppearance.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Whether zContainer is in Dark Mode: as iOS is, or as chosen in Settings >
/// Appearance, which this gives every one of zContainer's scenes through the
/// system's own trait overrides -- Automatic removes the override whole, so
/// iOS itself answers. No window carries an override of ours any more (the
/// main window stood dark over the wallpaper until 2026-12-21, which is
/// exactly why every system menu presented in it -- an icon's long-press
/// menu, the window controls' menu -- and every dynamic colour and material
/// in it, the split screen's included, stayed dark whatever was chosen:
/// a window's override outranks its scene's trait). So the scene's trait is
/// now the one answer every window, menu and material follows, and this
/// follows the scene for the SwiftUI that must ask. The Home Screen's own
/// drawing still stands in a dark SwiftUI environment over the wallpaper
/// (HomeScreenView); `homeChosenColorScheme()` below is how a surface
/// inside that environment -- a system menu, the split screen's panel --
/// steps back out to the chosen appearance.
@MainActor
@Observable
final class SystemAppearance {
    /// Whether Dark Mode is on, for zContainer.
    private(set) var isDark = UITraitCollection.current.userInterfaceStyle == .dark

    /// The scene whose appearance this follows. When it disconnects, which
    /// on iPad can happen while zContainer is in the background, the main
    /// window's next scene takes over.
    @ObservationIgnored private weak var followedScene: UIWindowScene?
    @ObservationIgnored private var registration: (any UITraitChangeRegistration)?
    /// The appearance chosen in Settings, which every scene is given.
    @ObservationIgnored private var chosen = AppAppearance.saved

    init() {
        // A scene that connects later, such as a second window on iPad, gets
        // the choice too.
        NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { [weak self] notification in
            MainActor.assumeIsolated {
                guard let self, let scene = notification.object as? UIWindowScene else {
                    return
                }
                Self.give(self.chosen, to: scene)
            }
        }
    }

    /// Follows the appearance of the scene zContainer's main window shows in,
    /// from now on, in place of the one it followed before. Calling it again
    /// for the same scene only reads the appearance afresh.
    func follow(_ scene: UIWindowScene) {
        Self.give(chosen, to: scene)
        update(from: scene)
        guard scene !== followedScene else {
            return
        }
        if let registration {
            followedScene?.unregisterForTraitChanges(registration)
        }
        followedScene = scene
        registration = scene.registerForTraitChanges([UITraitUserInterfaceStyle.self]) { [weak self] (scene: UIWindowScene, _: UITraitCollection) in
            self?.update(from: scene)
        }
    }

    /// Gives every one of zContainer's scenes the appearance chosen in Settings.
    func choose(_ appearance: AppAppearance) {
        chosen = appearance
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            Self.give(appearance, to: scene)
        }
        if let followedScene {
            update(from: followedScene)
        }
    }

    /// Makes a scene light or dark as chosen, or lets it follow iOS.
    private static func give(_ appearance: AppAppearance, to scene: UIWindowScene) {
        if let style = appearance.interfaceStyle {
            scene.traitOverrides.userInterfaceStyle = style
        } else if scene.traitOverrides.contains(UITraitUserInterfaceStyle.self) {
            scene.traitOverrides.remove(UITraitUserInterfaceStyle.self)
        }
    }

    /// Reads whether a scene is in Dark Mode, changing `isDark` only when the
    /// answer is new, so the views reading it don't redraw for nothing.
    private func update(from scene: UIWindowScene) {
        let isDark = scene.traitCollection.userInterfaceStyle == .dark
        if isDark != self.isDark {
            self.isDark = isDark
        }
    }
}

/// The chosen appearance, put back over a view standing inside the Home
/// Screen's dark SwiftUI environment. The window and scene already carry
/// the choice as a system trait, which is what UIKit's menus, materials
/// and dynamic colours read; this only stops the dark environment around
/// the desktop from telling SwiftUI otherwise, so the two never disagree.
/// A menu's own content keeps the desktop's dark environment by naming it
/// again inside, closer to the icon than this stands -- the icon, its white
/// name and its glass draw exactly as they did, and only the menu the
/// system presents follows the choice, as on the iPhone's Home Screen.
/// Cost: one environment value, redrawn only when the choice or iOS
/// changes it; no timer, no link, nothing resident.
private struct HomeChosenColorScheme: ViewModifier {
    @Environment(SystemAppearance.self) private var system: SystemAppearance?
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        content.environment(\.colorScheme, system.map { $0.isDark ? ColorScheme.dark : .light } ?? colorScheme)
    }
}

extension View {
    /// Follows Settings > Appearance -- Light, Dark, or iOS itself on
    /// Automatic -- rather than the dark environment the Home Screen draws
    /// in. See `HomeChosenColorScheme`.
    func homeChosenColorScheme() -> some View {
        modifier(HomeChosenColorScheme())
    }
}
