//
//  SettingsIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The icon beside a row of Settings: the Settings app's own for the same
/// thing, where `graphicIcon` names one and the system draws it, and
/// otherwise a white symbol on a rounded square of color, shaded lighter at
/// the top, as the Settings app draws them. It grows with the text size.
struct SettingsIcon: View {
    /// The SF Symbol drawn on the tile.
    let systemImage: String
    /// The tile's color.
    let color: Color
    /// The Settings app's icon for the same thing, as an IconServices graphic
    /// icon type, such as com.apple.graphic-icon.gear. The special value
    /// `bundledSourcesIcon` draws the desktop Sources icon artwork instead.
    let graphicIcon: String?

    /// Draws the same bundled artwork the Home Screen's Sources icon uses.
    static let bundledSourcesIcon = "settingsIcon.bundledSources"
    /// Draws the Multitasking tile below, in place of a graphic icon.
    static let multitaskingIcon = "settingsIcon.multitasking"

    @ScaledMetric private var size: Double

    /// An icon `size` points square at the default text size: a row's, unless
    /// it's the larger one at the top of a page.
    init(systemImage: String, color: Color, graphicIcon: String? = nil, size: Double = SettingsDesign.iconSize) {
        self.systemImage = systemImage
        self.color = color
        self.graphicIcon = graphicIcon
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    var body: some View {
        let isBundledSources = graphicIcon == Self.bundledSourcesIcon
        let isMultitasking = graphicIcon == Self.multitaskingIcon
        let key = isBundledSources || isMultitasking ? nil : graphicIcon.map { SettingsGraphicIcons.Key(type: $0, size: size) }

        Group {
            if isBundledSources {
                HomeSourcesArtwork(size: size, cornerRadius: size * SettingsDesign.iconCornerRatio)
                    .accessibilityHidden(true)
            } else if isMultitasking {
                multitaskingTile
            } else if let key, let image = SettingsGraphicIcons.shared.image(key) {
                Image(uiImage: image)
                    .resizable()
                    .frame(width: size, height: size)
                    .accessibilityHidden(true)
            } else {
                tile
            }
        }
        .task(id: key) {
            if let key {
                await SettingsGraphicIcons.shared.load(key)
            }
        }
    }

    /// The symbol on its tile.
    @ViewBuilder
    private var tile: some View {
        let tile = RoundedRectangle(cornerRadius: size * SettingsDesign.iconCornerRatio)

        Image(systemName: systemImage)
            .font(.system(size: size * SettingsDesign.glyphRatio, weight: .medium))
            // Not the larger scale a list gives the icons of its labels.
            .imageScale(.medium)
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background {
                tile
                    .fill(color)
                    .overlay {
                        tile.fill(LinearGradient(
                            stops: [
                                .init(color: .white.opacity(SettingsDesign.iconSheen), location: 0),
                                .init(color: .white.opacity(0), location: SettingsDesign.iconSheenEnd),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ))
                    }
            }
            .accessibilityHidden(true)
    }

    /// Multitasking, as the iPad's Settings app draws its Multitasking &
    /// Gestures row (Apple's iPadOS 27 support screenshot, measured): not
    /// gray and not overlapping windows, but a blue tile carrying three
    /// small white squares stacked at the left — the groups beside the
    /// window — and one large empty window outlined in white at the right.
    /// Drawn here rather than asked of the system: that row is iPad-only,
    /// its graphic-icon type is not published, and the spellings run #88
    /// guessed at answered on iPhone with a blank image that was not a
    /// placeholder, so it was cached as the icon and the symbol tile under
    /// it never showed — the row came out with no icon at all. Shapes
    /// cannot answer blank, carry no Apple artwork, and cost no asset;
    /// the blue is the measured one (#0088FF at the top to #007AFF), fixed
    /// in both appearances, as the graphic icons beside it are drawn in
    /// their light version in Dark Mode too.
    private var multitaskingTile: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * SettingsDesign.iconCornerRatio)
                .fill(LinearGradient(
                    colors: [
                        Color(red: 0, green: 0.533, blue: 1),
                        Color(red: 0, green: 0.478, blue: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                ))

            // The three groups: squares a ninth of the tile, their centres
            // a little under a fifth of it apart.
            ForEach(-1...1, id: \.self) { row in
                RoundedRectangle(cornerRadius: size * 0.028, style: .continuous)
                    .fill(.white)
                    .frame(width: size * 0.11, height: size * 0.11)
                    .offset(x: -size * 0.31, y: Double(row) * size * 0.17)
            }

            // The window they sit beside: just under half the tile wide,
            // a touch less tall, outlined and empty.
            RoundedRectangle(cornerRadius: size * 0.085, style: .continuous)
                .strokeBorder(.white, lineWidth: size * 0.047)
                .frame(width: size * 0.47, height: size * 0.45)
                .offset(x: size * 0.10)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
