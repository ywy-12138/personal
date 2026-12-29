//
//  HomeAddOnIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// An AddOn page's icon with its name under it: the same frame
/// as Settings' and Sources', so a page an AddOn registered
/// sits on the desktop as a built-in does, and zooms open out
/// of this very icon.
struct HomeAddOnIcon: View {
    /// The registered page's id.
    let pageID: String
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon. Icons in the dock have none.
    let showsLabel: Bool
    /// Marks the icon as the place the page zooms out of.
    let zoomSource: HomeZoomSource

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            HomeAddOnArtwork(pageID: pageID, size: metrics.iconSize,
                             cornerRadius: metrics.iconCornerRadius)
                .homeIconStyleTreatment(cornerRadius: metrics.iconCornerRadius)
                // Clipped here as well as inside the artwork: the zoom's
                // snapshot takes the modifier's own shape, as Settings'
                // icon is clipped for the same reason.
                .clipShape(.rect(cornerRadius: metrics.iconCornerRadius))
                .modifier(HomeIconPointerLift(cornerRadius: metrics.iconCornerRadius))
                .modifier(zoomSource)
            if showsLabel {
                HomeIconLabel(title: LCAddOnPages.title(id: pageID))
            }
        }
    }
}

/// The artwork a page registered with, or the generic
/// puzzle-piece tile where it registered none: at the size
/// asked, in the icon's shape, as a folder's small icons and
/// Customize's preview draw it too.
struct HomeAddOnArtwork: View {
    let pageID: String
    let size: Double
    let cornerRadius: Double

    var body: some View {
        Group {
            if let image = LCAddOnPages.icon(id: pageID) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    Color(uiColor: .secondarySystemFill)
                    Image(systemName: "puzzlepiece.extension.fill")
                        .font(.system(size: size * 0.48))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.rect(cornerRadius: cornerRadius))
        .accessibilityHidden(true)
    }
}
