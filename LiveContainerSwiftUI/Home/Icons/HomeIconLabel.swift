//
//  HomeIconLabel.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// An icon's name under it: one line in white, cut short with an ellipsis when
/// it doesn't fit, with a soft shadow over the wallpaper. Like iOS, the Home
/// Screen keeps names at one size whatever the text size setting, so they
/// always fit their column.
struct HomeIconLabel: View {
    /// The name, shown as it is.
    let title: String
    /// The dot standing before the name, when the app carries one
    /// (HomeIconDots): new, updated, or a small window minimized.
    /// Nil — every other icon, and an app with nothing to say —
    /// draws the name exactly as it always did.
    var dot: HomeIconDot? = nil

    @Environment(WallpaperStore.self) private var wallpaper

    var body: some View {
        // Dot and name as one group, centred together under the
        // icon as iOS centres them: the name gives up the dot's
        // width and shifts over, rather than the dot hanging off a
        // name still centred on its own. A name too long for its
        // column truncates as before, the dot keeping its size.
        HStack(spacing: 4) {
            if let dot {
                Circle()
                    .fill(dot.color)
                    // About two thirds of the name's cap height, as
                    // in the reference screenshot.
                    .frame(width: 8, height: 8)
                    .shadow(color: wallpaper.image == nil ? .clear : HomeDesign.labelShadow, radius: HomeDesign.labelShadowRadius, y: 0.5)
                    .accessibilityHidden(true)
            }
            name
        }
    }

    private var name: some View {
        Text(verbatim: title)
            .font(.system(size: HomeDesign.labelFontSize, weight: HomeDesign.labelWeight))
            .foregroundStyle(HomeDesign.labelColor)
            .lineLimit(1)
            .truncationMode(.tail)
            // Only once the wallpaper, the halo or a photo, has loaded: on the
            // black shown until then it would cost drawing for nothing.
            .shadow(color: wallpaper.image == nil ? .clear : HomeDesign.labelShadow, radius: HomeDesign.labelShadowRadius, y: 0.5)
    }
}
