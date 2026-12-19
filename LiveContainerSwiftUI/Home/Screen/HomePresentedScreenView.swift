//
//  HomePresentedScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The screen open over the Home Screen: zContainer's Settings, or an app's
/// settings. The Home button at the bottom goes back to the Home Screen from
/// any of its pages, or on an iPad, beside the edge the iPad's own Home
/// button is on as it's turned. Settings on an iPad wide enough for its
/// sidebar shows the button at the bottom of the sidebar instead, while that
/// edge is the bottom.
struct HomePresentedScreenView: View {
    /// Which screen to show.
    let screen: HomePresentedScreen

    @Environment(HomeScreenModel.self) private var model
    @Environment(SystemAppearance.self) private var systemAppearance
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    /// This screen's whole size, measured on iPad only and handed down as
    /// `presentedScreenSize`. It stays nil on iPhone.
    @State private var size: CGSize?
    var body: some View {
        Group {
            switch screen {
            case .settings:
                SettingsView()
            case .sources:
                NCSourcesView()
            case .appSettings(let app):
                HomeAppSettingsScreen(app: app)
            }
        }
        // No Home button bar over Settings, Sources or App Settings: each
        // has its own in-page back/done control, as asked.
        .homeButtonBar(isShown: false, action: model.goHome)
        .background {
            if !SharedModel.isPhone {
                Color.clear
                    .ignoresSafeArea()
                    .onGeometryChange(for: CGSize.self, of: { $0.size }, action: sizeChanged)
            }
        }
        // Opaque, in the appearance the chosen theme resolves to. The hosting
        // view itself is also given an opaque system background by
        // HomeNativeZoomHost, so no safe-area strip is ever transparent.
        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
        .environment(\.presentedScreenSize, size)
        // A screen presented over the Home Screen doesn't keep the tint given
        // the window's root, so it's given again for buttons and links.
        .tint(AppAccent.color)
        .background {
            HomeNativeZoomHost(enabled: true, diagnosticLabel: diagnosticLabel)
                .frame(width: 0, height: 0)
        }
        .onDisappear {
            HomeNativeZoomMirror.tearDownActive()
        }

    }

    private func sizeChanged(_ newSize: CGSize) {
        size = newSize
    }

    /// Every screen over the Home Screen closes with the same two
    /// edges and the same driver, an app's settings included: it was
    /// the one cover left to the system's own left pan alone, with no
    /// right edge at all. The driver's own navigation check keeps a
    /// pushed page's left edge for going back, exactly as in Settings.
    private var diagnosticLabel: String {
        switch screen {
        case .settings: "settings"
        case .sources: "sources"
        case .appSettings: "appSettings"
        }
    }

}
