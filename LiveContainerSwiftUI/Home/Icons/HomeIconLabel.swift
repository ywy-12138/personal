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
    /// (HomeIconDots): new, updated, or open in a small window.
    /// Nil — every other icon, and an app with nothing to say —
    /// draws the name exactly as it always did.
    var dot: HomeIconDot? = nil

    @Environment(WallpaperStore.self) private var wallpaper
    /// Dark wherever the desktop draws this -- its environment is dark
    /// whatever the appearance, so the name stays white over the wallpaper
    /// as on iOS. Light only on a light system surface, the split screen's
    /// panel in Light, where white would not read at all.
    @Environment(\.colorScheme) private var colorScheme
    /// Customize's no-labels switch. Every name under an icon is this
    /// view -- pages, folders large and small, search, the copies that
    /// zoom and lift, a widget's -- so the switch is answered here, once,
    /// and no place can keep a name the others have put away. The dock
    /// never shows one. VoiceOver still reads the name from the cell's
    /// own label.
    @Environment(\.homeIconLabelsHidden) private var labelsHidden

    /// The dot's width and the gap it keeps from the name: what it
    /// hangs into, on the name's left.
    private static let dotRoom = 12.0

    var body: some View {
        if labelsHidden {
            // The name's place, empty: the cell keeps its height and the
            // grid its places, only the words go.
            Color.clear
                .frame(height: HomeDesign.labelLineHeight)
                .accessibilityHidden(true)
        } else {
            label
        }
    }

    private var label: some View {
        // The name is centred on the icon exactly as it is with no
        // dot at all, and the dot hangs off its left end, outside
        // the layout — an overlay, so it takes no part in the
        // centring and never pushes the name over, as in the iOS
        // reference. It hugs the words actually shown: the overlay
        // is anchored to the text's own frame, so a short name
        // carries it close in and a truncated one at the cut text's
        // left end. While a dot stands, the name gives up the dot's
        // room on both sides alike — symmetric, so its centre never
        // moves; only a name long enough to truncate notices, and
        // it truncates a little sooner rather than the dot running
        // into the neighbouring column or off the screen's edge.
        name
            .overlay(alignment: .leading) {
                if let dot {
                    Circle()
                        .fill(dot.color)
                        // About two thirds of the name's cap height,
                        // as in the reference screenshot.
                        .frame(width: 8, height: 8)
                        .shadow(color: wallpaper.image == nil ? .clear : HomeDesign.labelShadow, radius: HomeDesign.labelShadowRadius, y: 0.5)
                        // Out of the text's frame altogether: the
                        // dot's 8 and a 4 gap to the first letter.
                        .offset(x: -Self.dotRoom)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, dot == nil ? 0 : Self.dotRoom)
            // The dot fades in and out on the one change that brings
            // or takes it — no timer, nothing running between. A
            // long name's truncation eases with it, its centre
            // still; a short name does not move at all.
            .animation(HomeIconDot.fade, value: dot)
    }

    private var name: some View {
        Text(verbatim: title)
            .font(.system(size: HomeDesign.labelFontSize, weight: HomeDesign.labelWeight))
            .foregroundStyle(colorScheme == .dark ? HomeDesign.labelColor : Color.primary)
            .lineLimit(1)
            .truncationMode(.tail)
            // Only once the wallpaper, the halo or a photo, has loaded: on the
            // black shown until then it would cost drawing for nothing.
            .shadow(color: wallpaper.image == nil || colorScheme != .dark ? .clear : HomeDesign.labelShadow, radius: HomeDesign.labelShadowRadius, y: 0.5)
    }
}
