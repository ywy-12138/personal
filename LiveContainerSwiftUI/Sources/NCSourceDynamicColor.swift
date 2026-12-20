//
//  NCSourceDynamicColor.swift
//  LiveContainerSwiftUI
//
//  The source app list's dynamic colors, taken from each app's
//  own icon the way LiveContainer's installed-app list takes
//  them. That list is gone from this codebase (the Home Screen
//  replaced it), so its recipe is carried here unchanged from
//  the local copy that still has it — LCAppBannerView's
//  extractMainHueColor: the icon drawn into one pixel, which
//  averages it, that average's hue and saturation kept with
//  its brightness floored at 0.3, and a near-black, near-grey
//  icon (brightness and saturation both under 0.1) red instead
//  of invisible. Its readableTextColor is the smaller text's
//  shade below, as it was when this file colored cards by
//  bundle id; only where the color comes from changed. The
//  card is still that color at half strength over the system
//  background, the name the label color, the action capsule
//  the color at full strength.
//
//  The old list cached its color on LCAppInfo (`cachedColor`,
//  still in the model, with nothing writing it now) because
//  its icons were files in an installed bundle. A source icon
//  is a remote URL and has no app info to hang a color on, so
//  the cache here is keyed by the icon's URL: the same icon in
//  two sources is one color, and a source that changes an
//  icon's address gets the new icon's color. Memory first,
//  then one small JSON in Caches (three bytes of color per
//  icon, capped), so a list reopened or relaunched is colored
//  on its first frame instead of fading in again.
//
//  Cost: the icon is downloaded once for the picture and the
//  color together (`NCSourceIconLoader` below is what the
//  icon view draws from too, where AsyncImage used to fetch
//  on its own), through URLSession.shared, so the system URL
//  cache serves it whenever the server allows. It is decoded
//  downsampled to the largest size any source row draws it
//  at, never at the file's own size, kept in a bounded
//  NSCache, and the one-pixel average is taken once per icon
//  off the main thread at utility priority — never per frame,
//  per scroll or per appearance. Scrolling a card back is a
//  dictionary hit. The switch off asks for no color at all:
//  no extraction, no cache read, and the icon loads exactly
//  as it would anyway. Until a color arrives the card is the
//  plain one and the color fades over it once; an icon that
//  fails to load leaves the plain card, with no retry until
//  the card is built again.
//

import ImageIO
import SwiftUI

/// The one key both the Settings switch and the list read.
/// Standard defaults, like the other source switches beside it.
enum NCSourceDynamicColors {
    static let defaultsKey = "LCSourceDynamicColors"
}

/// One icon's card colors, decided once: the full-strength
/// color for the capsule, and the smaller text's color in each
/// appearance (the card itself is the primary at half
/// strength, drawn over the system background by the card).
struct NCSourceCardPalette {
    let primary: Color
    /// Text on the full-strength capsule: white, except on the
    /// luminous colors (a pale or gold icon's) where white
    /// washes out — black there, by luminance. The old list
    /// always drew white; a hash never produced a pale card,
    /// an icon can.
    let onPrimary: Color
    private let secondaryLight: Color
    private let secondaryDark: Color

    /// Icon URL -> its color packed as 0xRRGGBB, which is both
    /// the memory cache's and the file's shape: one small
    /// dictionary, no color objects kept per app. (The cache
    /// itself is at the foot of this file; its storage stands
    /// here because an extension holds none.)
    fileprivate static let lock = NSLock()
    fileprivate static var colors: [String: UInt32]?
    fileprivate static var writeScheduled = false

    func secondaryText(dark: Bool) -> Color {
        dark ? secondaryDark : secondaryLight
    }

    fileprivate init(red r: CGFloat, green g: CGFloat, blue b: CGFloat) {
        primary = Color(red: r, green: g, blue: b)
        onPrimary = 0.2126 * r + 0.7152 * g + 0.0722 * b > 0.45 ? .black : .white
        secondaryLight = Self.readable(r: r, g: g, b: b, over: 1)
        secondaryDark = Self.readable(r: r, g: g, b: b, over: 0)
    }

    /// LCAppBannerView's readableTextColor, with the background
    /// named instead of read out of a dynamic UIColor: the card
    /// as it lands (half color, half system background — white
    /// in light, black in dark), then every channel moved 0.4
    /// away from that brightness, so small text is a dark shade
    /// of the card on a pale card and a pale shade on a deep
    /// one.
    private static func readable(r: CGFloat, g: CGFloat, b: CGFloat, over background: CGFloat) -> Color {
        let mixed = [r, g, b].map { 0.5 * $0 + 0.5 * background }
        let brightness = 0.2126 * mixed[0] + 0.7152 * mixed[1] + 0.0722 * mixed[2]
        let offset: CGFloat = brightness < 0.5 ? 0.4 : -0.4
        let channels = mixed.map { min(max($0 + offset, 0), 1) }
        return Color(red: channels[0], green: channels[1], blue: channels[2])
    }
}

// MARK: - The icon's color

extension NCSourceCardPalette {
    /// LCAppBannerView.extractMainHueColor, unchanged but for
    /// its ends: it read an installed bundle's icon and cached
    /// on the app info, this reads the downsampled picture the
    /// row already drew and hands back fixed channels, which
    /// is what the cache below stores. The one-pixel draw, the
    /// 0.3 brightness floor and the red for a near-black icon
    /// are its own, so a source card wears the color the old
    /// app list would have given the same icon — a pale icon a
    /// pale card included. Transparent parts average in as
    /// black, as they did there (premultiplied, nothing behind
    /// them).
    fileprivate static func mainColor(of icon: UIImage) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        guard let cgImage = icon.cgImage else { return nil }

        var pixelData = [UInt8](repeating: 0, count: 4)
        let drawn: Bool = pixelData.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(
                data: bytes.baseAddress,
                width: 1,
                height: 1,
                bitsPerComponent: 8,
                bytesPerRow: 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else {
                return false
            }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return true
        }
        guard drawn else { return nil }

        let averageColor = UIColor(
            red: CGFloat(pixelData[0]) / 255,
            green: CGFloat(pixelData[1]) / 255,
            blue: CGFloat(pixelData[2]) / 255,
            alpha: 1
        )
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        averageColor.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)

        let color: UIColor
        if brightness < 0.1 && saturation < 0.1 {
            // Resolved, because a dynamic system color hands
            // back no channels and the cache stores channels.
            // One red in both appearances, as every other
            // icon's color is one color in both.
            color = UIColor.systemRed.resolvedColor(with: UITraitCollection(userInterfaceStyle: .light))
        } else {
            color = UIColor(hue: hue, saturation: saturation, brightness: max(brightness, 0.3), alpha: 1)
        }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a) else { return nil }
        return (r, g, b)
    }

    // MARK: Cache

    private static var cacheURL: URL {
        URL.cachesDirectory.appending(path: "SourceIconColors.json")
    }

    /// The dictionary, read from Caches on first use. Small
    /// (capped below, tens of kilobytes) and read once, on
    /// whichever card asks first; a missing or unreadable file
    /// is an empty cache, never an error anyone sees.
    private static func loaded() -> [String: UInt32] {
        if let colors { return colors }
        let kept = (try? Data(contentsOf: cacheURL))
            .flatMap { try? JSONDecoder().decode([String: UInt32].self, from: $0) } ?? [:]
        colors = kept
        return kept
    }

    /// A color already known, without touching the network or
    /// the picture — what a card is built with, so a known icon
    /// is colored on its first frame.
    static func cached(for iconURL: URL) -> NCSourceCardPalette? {
        lock.lock()
        defer { lock.unlock() }
        guard let packed = loaded()[iconURL.absoluteString] else { return nil }
        return NCSourceCardPalette(
            red: CGFloat((packed >> 16) & 0xFF) / 255,
            green: CGFloat((packed >> 8) & 0xFF) / 255,
            blue: CGFloat(packed & 0xFF) / 255
        )
    }

    /// The icon's palette: the cache, else the picture the row
    /// is drawing anyway (the same download, joined if it is
    /// still in flight), averaged once off the main thread and
    /// kept. Nil when the icon itself does not load.
    static func palette(for iconURL: URL) async -> NCSourceCardPalette? {
        if let kept = cached(for: iconURL) { return kept }
        guard let icon = await NCSourceIconLoader.image(for: iconURL) else { return nil }
        // Another card with the same icon may have finished
        // while this one waited on the picture.
        if let kept = cached(for: iconURL) { return kept }
        guard let channels = await Task.detached(priority: .utility, operation: { Self.mainColor(of: icon) }).value else {
            return nil
        }
        keep(channels, for: iconURL)
        return NCSourceCardPalette(red: channels.r, green: channels.g, blue: channels.b)
    }

    private static func keep(_ channels: (r: CGFloat, g: CGFloat, b: CGFloat), for iconURL: URL) {
        func byte(_ channel: CGFloat) -> UInt32 {
            UInt32((min(max(channel, 0), 1) * 255).rounded())
        }
        lock.lock()
        var kept = loaded()
        // Far more icons than any list shows: drop a share
        // rather than holding every source ever browsed. Which
        // share does not matter — a dropped color is one
        // one-pixel average to take again, off a picture the
        // row loads anyway.
        if kept.count >= 1024, kept[iconURL.absoluteString] == nil {
            for key in Array(kept.keys.prefix(256)) { kept[key] = nil }
        }
        kept[iconURL.absoluteString] = byte(channels.r) << 16 | byte(channels.g) << 8 | byte(channels.b)
        colors = kept
        let schedule = !writeScheduled
        writeScheduled = true
        lock.unlock()

        guard schedule else { return }
        // One write for a whole screenful of new colors, a
        // little after the first of them, off the main thread.
        // Caches, so the system may take it back under pressure
        // and the colors are simply taken again.
        Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            Self.lock.lock()
            let snapshot = Self.colors ?? [:]
            Self.writeScheduled = false
            Self.lock.unlock()
            if let data = try? JSONEncoder().encode(snapshot) {
                try? data.write(to: Self.cacheURL, options: .atomic)
            }
        }
    }
}

// MARK: - The icon itself

/// The one place a source icon is fetched, for the row's
/// picture and its color alike. AsyncImage fetched each row's
/// icon on its own and handed back a SwiftUI Image nothing
/// could take a color from, so coloring a card from its icon
/// through it would have meant downloading every icon twice.
enum NCSourceIconLoader {
    /// The largest any source row draws an icon is 64 points
    /// (the detail page), so 192 pixels covers it at 3x and a
    /// 1024-pixel file is never decoded whole.
    private static let maximumPixelSize = 192

    /// Decoded icons, bounded and evictable: about 150 KB each
    /// at the size above, so the limit is a few hundred rows'
    /// worth at most and the system takes it back first under
    /// memory pressure.
    private static let images: NSCache<NSURL, UIImage> = {
        let cache = NSCache<NSURL, UIImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    private static let lock = NSLock()
    private static var inFlight: [URL: Task<UIImage?, Never>] = [:]

    /// An icon already decoded, for a row's first frame.
    static func cachedImage(for url: URL) -> UIImage? {
        images.object(forKey: url as NSURL)
    }

    /// The icon, joining the download already running for it
    /// when there is one — the picture and the color ask at the
    /// same moment, and the same app can stand in two sources.
    /// The download is unstructured, so a card scrolled away
    /// mid-flight still leaves the icon cached for its return.
    static func image(for url: URL) async -> UIImage? {
        if let kept = cachedImage(for: url) { return kept }
        lock.lock()
        let task: Task<UIImage?, Never>
        if let running = inFlight[url] {
            task = running
        } else {
            task = Task.detached(priority: .userInitiated) { await Self.fetch(url) }
            inFlight[url] = task
        }
        lock.unlock()
        return await task.value
    }

    private static func fetch(_ url: URL) async -> UIImage? {
        defer {
            lock.lock()
            inFlight[url] = nil
            lock.unlock()
        }
        // URLSession.shared, as AsyncImage used: the system URL
        // cache, the same cookies and the same protocol cache
        // policy, so a server that lets its icons be cached
        // still serves them from disk.
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: url)) else {
            return nil
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            return nil
        }
        guard let icon = decoded(data) else { return nil }
        let pixels = icon.cgImage.map { $0.width * $0.height * 4 } ?? 0
        images.setObject(icon, forKey: url as NSURL, cost: pixels)
        return icon
    }

    /// The picture downsampled while it decodes, turned upright
    /// if the file says so. A format ImageIO will not thumbnail
    /// falls back to UIKit's own decoding rather than showing
    /// no icon where AsyncImage showed one.
    private static func decoded(_ data: Data) -> UIImage? {
        if let source = CGImageSourceCreateWithData(data as CFData, nil) {
            let options = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
            ] as CFDictionary
            if let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
                let icon = UIImage(cgImage: picture)
                return icon.preparingForDisplay() ?? icon
            }
        }
        guard let icon = UIImage(data: data) else { return nil }
        return icon.preparingForDisplay() ?? icon
    }
}

// MARK: - A card's colors, as they arrive

/// Hands a card its icon's palette: known colors on the first
/// frame, a new one faded in once when its icon lands, and nil
/// — the plain card — while the switch is off, while the icon
/// is still loading, or when it never does. The palette is
/// kept with the URL it belongs to, so a card whose icon
/// changes under it (a refresh) never wears the old icon's
/// color while the new one loads, and switching colors off and
/// back on costs nothing.
struct NCSourceIconColors<Content: View>: View {
    let iconURL: URL?
    let isEnabled: Bool
    @ViewBuilder let content: (NCSourceCardPalette?) -> Content

    private struct Loaded {
        let url: URL
        let palette: NCSourceCardPalette
    }

    private struct Ask: Hashable {
        let url: URL?
        let isEnabled: Bool
    }

    @State private var loaded: Loaded?

    init(
        iconURL: URL?,
        isEnabled: Bool,
        @ViewBuilder content: @escaping (NCSourceCardPalette?) -> Content
    ) {
        self.iconURL = iconURL
        self.isEnabled = isEnabled
        self.content = content
        _loaded = State(initialValue: isEnabled
            ? iconURL.flatMap { url in
                NCSourceCardPalette.cached(for: url).map { Loaded(url: url, palette: $0) }
            }
            : nil)
    }

    var body: some View {
        content(isEnabled && loaded?.url == iconURL ? loaded?.palette : nil)
            .task(id: Ask(url: iconURL, isEnabled: isEnabled)) {
                guard isEnabled, let iconURL, loaded?.url != iconURL else { return }
                guard let palette = await NCSourceCardPalette.palette(for: iconURL),
                      !Task.isCancelled else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    loaded = Loaded(url: iconURL, palette: palette)
                }
            }
    }
}
