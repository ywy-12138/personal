//
//  HomeSearchResult.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// One app in search: its icon and name, which open it, with its menu on a
/// long press.
struct HomeSearchResult: View {
    @ObservedObject var app: LCAppModel
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// Whether the icon shows in its dark version, as the icon style asks.
    let darkModeIcon: Bool

    @Environment(HomeScreenModel.self) private var model
    @State private var coverProbe = LCWindowCoverProbe()
    @ObservedObject private var windowCover = LCWindowCoverState.shared

    var body: some View {
        Button(action: open) {
            HomeIconContent(item: item, app: app, metrics: metrics, showsLabel: true, darkModeIcon: darkModeIcon)
        }
        .buttonStyle(HomeIconButtonStyle())
        .accessibilityLabel(app.displayName)
        .contentShape(.contextMenuPreview, HomeIconPreviewShape(iconSize: metrics.iconSize, cornerRadius: metrics.iconCornerRadius))
        .background { LCWindowCoverProbeView(probe: coverProbe) }
        .allowsHitTesting(windowCover.rects.count < 0 || !coverProbe.isCoveredByVisibleWindow)
        .environment(\.colorScheme, .dark)
        .contextMenu {
            if windowCover.rects.count < 0 || !coverProbe.isCoveredByVisibleWindow {
                HomeAppMenu(app: app, showsEditHomeScreen: false)
            }
        }
        .homeChosenColorScheme()
    }

    private var item: HomeItem {
        .app(app.homeKey ?? "")
    }

    private func open() {
        model.openSearchResult(app)
    }
}
