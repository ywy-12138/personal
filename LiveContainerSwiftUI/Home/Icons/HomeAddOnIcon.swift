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

    /// The tab badge an AddOn set through the official
    /// `setBadge:forTab:`, where this page was mapped from
    /// its tab registration: the desktop has no tab bar to
    /// draw it on, so the icon carries it, as an iOS icon
    /// carries its badge. Read off the shared model the API
    /// already records it on.
    @ObservedObject private var sharedModel = DataManager.shared.model

    private var badgeText: String? {
        guard let tag = LCAddOnPages.page(id: pageID)?.tabTag,
              let text = sharedModel.tabBadges[tag],
              !text.isEmpty else {
            return nil
        }
        return text
    }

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
                // Outside the zoom source, as the Sources badge
                // stands: the source clips to the icon's bounds
                // and would cut the badge at the corner.
                .overlay(alignment: .topTrailing) {
                    if let badgeText {
                        HomeAddOnBadge(text: badgeText,
                                       iconSize: metrics.iconSize)
                    }
                }
            if showsLabel {
                HomeIconLabel(title: LCAddOnPages.title(id: pageID))
            }
        }
    }
}

/// The red badge a tab-mapped page's icon carries for the
/// AddOn's tab badge text, sized and placed as the Sources
/// count badge is; the text is the AddOn's own, so it is
/// drawn whole rather than counted down to a number.
struct HomeAddOnBadge: View {
    let text: String
    let iconSize: Double

    private var diameter: Double {
        HomeSourcesCountBadge.diameter(iconSize: iconSize)
    }

    var body: some View {
        Text(text)
            .font(.system(size: diameter * 0.60, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, diameter * 0.22)
            .frame(minWidth: diameter, minHeight: diameter)
            .background(Color(red: 1.0, green: 0.23, blue: 0.19), in: Capsule(style: .continuous))
            .overlay(Capsule(style: .continuous).stroke(Color.white.opacity(0.16), lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.18), radius: 1.2, y: 0.6)
            .offset(x: HomeSourcesCountBadge.outset(iconSize: iconSize),
                    y: -HomeSourcesCountBadge.outset(iconSize: iconSize))
            .accessibilityLabel(text)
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
            } else if let systemImage = LCAddOnPages.page(id: pageID)?.systemImageName,
                      !systemImage.isEmpty {
                // A page mapped from an official tab
                // registration: the tab's own SF Symbol on the
                // generic tile, as the tab bar would have
                // drawn it, before the puzzle piece stands
                // for a page that named no picture at all.
                ZStack {
                    Color(uiColor: .secondarySystemFill)
                    Image(systemName: systemImage)
                        .font(.system(size: size * 0.48))
                        .foregroundStyle(.secondary)
                }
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
