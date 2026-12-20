//
//  NCSourceDynamicColor.swift
//  LiveContainerSwiftUI
//
//  The source app list's dynamic colors, as vaeann/LiveContainer
//  actually does them (checked against its source, ed0cf39,
//  LCSourceAppBanner): NOT the icon's main color — that recipe is
//  only its installed-app list. A source card's color is
//  `lcCardColor`, MD5 of the bundle id into a narrow HSL band, the
//  same function this codebase already carries in
//  AltStoreSource.swift, so the same app wears the same color in
//  every source, on every launch, and as in vaeann. The card is
//  that color at half strength over the system background, the
//  name stays the label color, the smaller text takes the card
//  color pushed 0.4 away from the background's brightness
//  (vaeann's readableTextColor), and the action capsule wears the
//  color at full strength with white text.
//
//  Cost: no image is ever read — no download, no decode, no
//  downsampling, no async work. One MD5 of a bundle id per app,
//  cached below for the process, so scrolling a card back into
//  view is a dictionary hit; the switch off asks for no palette
//  at all and nothing is computed. The cache holds a few Colors
//  per app seen and empties itself rather than growing without
//  bound across many sources.
//

import SwiftUI

/// The one key both the Settings switch and the list read.
/// Standard defaults, like the other source switches beside it —
/// vaeann splits its own across the app group and the standard
/// store, a mismatch not worth copying.
enum NCSourceDynamicColors {
    static let defaultsKey = "LCSourceDynamicColors"
}

/// One app's card colors, decided once: the full-strength color
/// for the capsule, and the smaller text's color in each
/// appearance (the card itself is the primary at half strength,
/// drawn over the system background by the card).
struct NCSourceCardPalette {
    let primary: Color
    /// Text on the full-strength capsule: white, except on the
    /// luminous hues (the golds and greens of the band) where
    /// vaeann's always-white capsule text washes out — black
    /// there, by the same luminance line its source badge uses.
    let onPrimary: Color
    private let secondaryLight: Color
    private let secondaryDark: Color

    func secondaryText(dark: Bool) -> Color {
        dark ? secondaryDark : secondaryLight
    }

    fileprivate init(bundleID: String) {
        let color = lcCardColor(forKey: bundleID)
        primary = color
        // lcCardColor is built in sRGB, so its components read
        // back exactly; the fallback only keeps the text legible
        // if that ever stops being true.
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) else {
            onPrimary = .white
            secondaryLight = .secondary
            secondaryDark = .secondary
            return
        }
        onPrimary = 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.45 ? .black : .white
        secondaryLight = Self.readable(r: r, g: g, b: b, over: 1)
        secondaryDark = Self.readable(r: r, g: g, b: b, over: 0)
    }

    /// vaeann's readableTextColor, with the background named
    /// instead of read out of a dynamic UIColor: the card as it
    /// lands (half color, half system background — white in
    /// light, black in dark), then every channel moved 0.4 away
    /// from that brightness, so small text is a dark shade of the
    /// card on a pale card and a pale shade on a deep one.
    /// Clamped at both ends; vaeann clamps only the top.
    private static func readable(r: CGFloat, g: CGFloat, b: CGFloat, over background: CGFloat) -> Color {
        let mixed = [r, g, b].map { 0.5 * $0 + 0.5 * background }
        let brightness = 0.2126 * mixed[0] + 0.7152 * mixed[1] + 0.0722 * mixed[2]
        let offset: CGFloat = brightness < 0.5 ? 0.4 : -0.4
        let channels = mixed.map { min(max($0 + offset, 0), 1) }
        return Color(red: channels[0], green: channels[1], blue: channels[2])
    }

    // MARK: - Cache

    private static let lock = NSLock()
    private static var cache: [String: NCSourceCardPalette] = [:]

    /// The app's palette, computed on first sight and kept.
    /// Callers ask only while the switch is on, so off costs
    /// nothing; a hit is one locked dictionary read, never a
    /// re-hash per scroll or per frame.
    static func palette(for bundleID: String) -> NCSourceCardPalette {
        lock.lock()
        defer { lock.unlock() }
        if let kept = cache[bundleID] { return kept }
        // Far more apps than any list shows: start over instead
        // of holding every source ever browsed this launch.
        if cache.count >= 1024 { cache.removeAll() }
        let made = NCSourceCardPalette(bundleID: bundleID)
        cache[bundleID] = made
        return made
    }
}
