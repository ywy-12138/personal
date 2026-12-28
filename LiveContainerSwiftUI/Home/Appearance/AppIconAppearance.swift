//
//  AppIconAppearance.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Works out how apps' icons show -- Default, Dark, Clear or Tinted, always
/// or following Light and Dark Mode, with or without their names, as chosen
/// in edit mode's Customize panel (HomeCustomizeSheet) -- for every view
/// under it, and follows Ncontainer's appearance from the scene it shows in:
/// iOS's, or the app theme chosen in Settings > Appearance, which it hands on
/// to the scenes. The resolved style is handed down as environment values
/// (`homeIconStyle`, `homeIconLabelsHidden`, and `prefersDarkAppIcons` for
/// the artwork's own light or dark version), so the pages, the dock, folders
/// and search all draw the one choice with no view reading the settings
/// itself. The dark-artwork answer is also saved as LiveContainer's dark
/// icon setting, which its multitasking windows read.
struct AppIconAppearance: ViewModifier {
    @AppStorage(AppAppearance.storageKey, store: LCUtils.appGroupUserDefault) private var appearance = AppAppearance.automatic
    @AppStorage(HomeIconStyleChoice.storageKey, store: LCUtils.appGroupUserDefault) private var iconStyle = HomeIconStyleChoice.standard
    @AppStorage(HomeIconStyleMode.storageKey, store: LCUtils.appGroupUserDefault) private var iconStyleMode = HomeIconStyleMode.automatic
    @AppStorage(HomeIconShadeMode.clearStorageKey, store: LCUtils.appGroupUserDefault) private var clearShade = HomeIconShadeMode.automatic
    @AppStorage(HomeIconShadeMode.tintedStorageKey, store: LCUtils.appGroupUserDefault) private var tintedShade = HomeIconShadeMode.automatic
    @AppStorage(HomeIconTint.hueStorageKey, store: LCUtils.appGroupUserDefault) private var tintHue = HomeIconTint.defaultHue
    @AppStorage(HomeIconTint.intensityStorageKey, store: LCUtils.appGroupUserDefault) private var tintIntensity = HomeIconTint.defaultIntensity
    @AppStorage(HomeIconStyleChoice.hideLabelsKey, store: LCUtils.appGroupUserDefault) private var hideIconLabels = false
    @Environment(SystemAppearance.self) private var system
    @Environment(\.scenePhase) private var scenePhase
    @EnvironmentObject private var sceneDelegate: SceneDelegate

    func body(content: Content) -> some View {
        let effective = HomeIconEffectiveStyle.resolve(choice: iconStyle, mode: iconStyleMode,
                                                       clearShade: clearShade, tintedShade: tintedShade,
                                                       tintHue: tintHue, tintIntensity: tintIntensity,
                                                       systemIsDark: system.isDark)
        let prefersDark = effective.isDarkArtwork

        content
            .environment(\.prefersDarkAppIcons, prefersDark)
            .environment(\.homeIconStyle, effective)
            .environment(\.homeIconLabelsHidden, hideIconLabels)
            .onAppear(perform: followScene)
            .onChange(of: scenePhase) {
                if scenePhase == .active {
                    followScene()
                }
            }
            .onChange(of: prefersDark, initial: true) {
                LCUtils.appGroupUserDefault.set(prefersDark, forKey: Self.liveContainerKey)
            }
            .onChange(of: appearance) {
                system.choose(appearance)
            }
    }

    /// LiveContainer's own dark icon setting.
    private static let liveContainerKey = "darkModeIcon"

    /// Has the system appearance follow this view's own scene, when it's the
    /// main window's. On iPad other scenes can be connected too, and a second
    /// window that opens only to close again mustn't take it over. Coming to
    /// the front follows again, which picks up a scene iPadOS reconnected.
    private func followScene() {
        let scene = sceneDelegate.window?.windowScene
            ?? UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }.first
        if let scene, MainWindow.isMain(scene) {
            system.follow(scene)
        }
    }
}

extension View {
    /// Picks the light or dark versions of apps' icons for this view and the
    /// views under it. Apply it once, to the main window's root.
    func appIconAppearance() -> some View {
        modifier(AppIconAppearance())
    }
}
