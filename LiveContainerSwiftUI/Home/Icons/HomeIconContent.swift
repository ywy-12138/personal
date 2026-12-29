//
//  HomeIconContent.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// What an icon shows: the app's icon, the Settings icon or a folder's, with
/// its name under it unless it is in the dock, in a frame the width of its
/// column so long names have room.
struct HomeIconContent: View {
    /// The icon to show.
    let item: HomeItem
    /// The app behind the icon, or nil for Settings.
    let app: LCAppModel?
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon.
    let showsLabel: Bool
    /// Whether an app's icon shows in its dark version, as the dark icons
    /// setting asks. The views showing many icons read the setting once and
    /// pass it down, rather than each icon reading it.
    let darkModeIcon: Bool
    /// The namespace screens zoom out of this icon in, or nil where none does,
    /// such as in search.
    var zoomNamespace: Namespace.ID?
    /// Hides a folder's own tile while leaving its name on the Home Screen:
    /// used when the folder is open and the desktop name must stay visible.
    var hidesFolderTile = false
    /// An app icon's label while the app is being updated; see
    /// HomeAppIcon. The other icons never carry one.
    var labelOverride: String? = nil

    @Environment(HomeScreenModel.self) private var model
    /// The icon a card-raised screen is standing in for, hidden
    /// while that screen stands and while it shrinks back into
    /// this place (`LCZoomHiddenIconState`): the picture goes,
    /// the name stays, as iOS leaves it. Read here, once, so
    /// every icon kind answers the same state the same way.
    @ObservedObject private var hiddenIcon = LCZoomHiddenIconState.shared

    private var hidesArtwork: Bool { hiddenIcon.itemID == item.id }

    var body: some View {
        Group {
            switch item {
            case .settings:
                HomeSettingsIcon(metrics: metrics, showsLabel: showsLabel, zoomSource: zoomSource, hidesArtwork: hidesArtwork)
            case .sources:
                HomeSourcesIcon(metrics: metrics, showsLabel: showsLabel, zoomSource: zoomSource, hidesArtwork: hidesArtwork)
            case .app:
                if let app {
                    HomeAppIcon(app: app, metrics: metrics, showsLabel: showsLabel, darkModeIcon: darkModeIcon, zoomSource: zoomSource, labelOverride: labelOverride, hidesArtwork: hidesArtwork)
                }
            case .folder(let id):
                HomeFolderIcon(
                    folder: model.displayedLayout.folders[id],
                    metrics: metrics,
                    showsLabel: showsLabel,
                    darkModeIcon: darkModeIcon,
                    hidesTile: hidesFolderTile
                )
            case .widget:
                // Widgets draw as HomeWidgetCell, not as icons.
                EmptyView()
            case .blank:
                // An empty place holds a page's gap and draws nothing.
                EmptyView()
            }
        }
        .frame(
            width: showsLabel ? metrics.cellWidth : metrics.iconSize,
            height: showsLabel ? metrics.cellHeight : metrics.iconSize,
            alignment: .top
        )
    }

    private var zoomSource: HomeZoomSource {
        HomeZoomSource(id: item.id, namespace: zoomNamespace,
                       cornerRadius: metrics.iconCornerRadius)
    }
}
