//
//  AppRootView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The main window's root: the Home Screen.
struct AppRootView: View {
    @EnvironmentObject private var sceneDelegate: SceneDelegate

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
        .task {
            // The Sources badge, after the desktop's first frames: touching
            // the monitor first creates the source store, which reads every
            // cached source catalogue and matches it against the installed
            // apps -- work the first frame should not wait behind, for a
            // badge that reads the same a moment later. (The catalogue
            // decode itself runs off the main actor; the deferral keeps
            // even its reads and the match out of the first frame, and
            // the Sources icon adopts the monitor from here rather than
            // creating it in its own first frame.) The six-hour staleness
            // check and any fetch it starts are the store's own, unchanged,
            // just begun here instead of in the first frame.
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else {
                return
            }
            // Settings' row icons, drawn off the main thread
            // before Settings is first opened, so its rows do
            // not flash their symbol tiles and swap one by one.
            await SettingsGraphicIcons.shared.prewarm()
            // Off, the built-in add-on does not run: the monitor
            // and the store behind it are not even created, so no
            // catalogue is decoded and no source is fetched.
            guard !Task.isCancelled, NCSourceStore.isBuiltInEnabled else {
                return
            }
            NCSourceUpdateMonitor.shared.refresh()
        }
    }
}
