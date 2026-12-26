//
//  AppRootView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The main window's root: the Home Screen.
struct AppRootView: View {
    @EnvironmentObject private var sceneDelegate: SceneDelegate
    @Environment(SystemAppearance.self) private var systemAppearance

    var body: some View {
        HomeScreenView()
        // Where the Home button goes, on the Home Screen and every screen
        // over it: beside an iPad's Home button, as the iPad is turned.
        .environment(\.homeButtonEdge, HomeButtonEdge(sceneDelegate.interfaceOrientation))
        .appIconAppearance()
        // Buttons and links take the brand tint. Switches are restyled only
        // inside settings/form screens: applying a switch ToggleStyle at the
        // root also hits the Home long-press menu, whose Toggles are native
        // check-mark menu rows and would render as oversized switches.
        .tint(AppAccent.color)
        // The status bar follows Settings > Appearance: white
        // over Dark, black over Light, iOS itself on Automatic
        // (SystemAppearance.isDark is that choice resolved, and
        // it moves when iOS does on Automatic). Named here, at
        // the main window's root, because the Home Screen
        // inside draws in a dark SwiftUI environment over the
        // wallpaper whatever is chosen -- left to that, SwiftUI
        // kept the bar white in Light. The desktop's own
        // drawing is untouched: its dark environment is named
        // closer in and still wins there. A screen or guest
        // cover presented over this window inherits the same
        // resolved appearance as a trait, and
        // LCStatusBarManager answers the style question itself
        // for the covers and windows this root does not reach.
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
        .task {
            // The Sources badge, after the desktop's first frames: touching
            // the monitor first creates the source store, which decodes
            // every cached source catalogue synchronously on the main actor
            // and then matches it against the installed apps -- work the
            // first frame should not wait behind, for a badge that reads
            // the same a moment later. The six-hour staleness check and any
            // fetch it starts are the store's own, unchanged, just begun
            // here instead of in the first frame.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else {
                return
            }
            NCSourceUpdateMonitor.shared.refresh()
        }
    }
}
