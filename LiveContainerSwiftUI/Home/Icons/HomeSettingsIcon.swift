//
//  HomeSettingsIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The Settings icon with its name under it.
struct HomeSettingsIcon: View {
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon. Icons in the dock have none.
    let showsLabel: Bool
    /// Marks the icon as the place Settings zooms out of.
    let zoomSource: HomeZoomSource
    /// The picture hidden while a card-raised Settings stands
    /// in for this icon (`LCZoomHiddenIconState`); the name
    /// stays. No fade: the screen shrinking into this place
    /// is the motion, and the picture returns as it lands.
    var hidesArtwork = false

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            HomeSettingsArtwork(size: metrics.iconSize, cornerRadius: metrics.iconCornerRadius)
                .homeIconStyleTreatment(cornerRadius: metrics.iconCornerRadius)
                // Clipped here as well as inside the artwork: the zoom's
                // snapshot takes the modifier's own shape, and without this
                // the icon came back as a square while the screen collapsed
                // into it.
                .clipShape(.rect(cornerRadius: metrics.iconCornerRadius))
                .modifier(HomeIconPointerLift(cornerRadius: metrics.iconCornerRadius))
                .modifier(zoomSource)
                .opacity(hidesArtwork ? 0 : 1)
                .animation(nil, value: hidesArtwork)
            if showsLabel {
                HomeIconLabel(title: "lc.tabView.settings".loc)
            }
        }
    }
}
