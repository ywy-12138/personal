//
//  SettingsGraphicIcons.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The icons the Settings app draws beside its rows, which Ncontainer's rows
/// show where the Settings app has one for the same thing: IconServices'
/// graphic icons, such as com.apple.graphic-icon.gear for General, drawn by
/// the system, so they're the Settings app's own and Ncontainer carries none
/// of Apple's artwork. Each is drawn once for its size, off the main thread,
/// in its light version, which the Settings app shows in Dark Mode too; until
/// then, or where the system has none, SettingsIcon draws its own tile.
@MainActor
@Observable
final class SettingsGraphicIcons {
    static let shared = SettingsGraphicIcons()

    /// The icons drawn, by type and size.
    private var icons: [Key: UIImage] = [:]
    /// The icons being drawn, or that the system had none for.
    @ObservationIgnored private var requested: Set<Key> = []

    struct Key: Hashable, Sendable {
        let type: String
        let size: Double
    }

    /// The icon of `type`, `size` points square, or nil while it hasn't been
    /// drawn, or when the system has none.
    func image(_ key: Key) -> UIImage? {
        icons[key]
    }

    /// Draws Settings' row icons ahead of Settings being
    /// opened, at the sizes its rows and page headers ask for
    /// at the default text size, so the first opening shows
    /// the system's icons whole instead of each row flashing
    /// its symbol tile and swapping as its icon lands. Called
    /// once, after the desktop's first frames (AppRootView);
    /// each draw is the same off-main-thread one `load` makes,
    /// and a size asked for at a larger text size simply loads
    /// then, as before. The types are the pages' own
    /// (`SettingsPage.rowIcon`) and General's rows'.
    func prewarm() async {
        let pages: [SettingsPage] = [
            .general, .appearance, .wallpaper, .notifications, .apps, .advanced,
        ]
        var types = pages.compactMap { $0.rowIcon?.graphicIcon }
        types += [
            "com.apple.graphic-icon.about-current-device",
            "com.apple.graphic-icon.internal-drive",
            "com.apple.graphic-icon.file-sharing",
            SharedModel.isPhone
                ? "com.apple.graphic-icon.transfer-or-reset-iphone"
                : "com.apple.graphic-icon.transfer-or-reset-ipad",
        ]
        for type in types
        where type != SettingsIcon.bundledSourcesIcon
            && type != SettingsIcon.multitaskingIcon {
            await load(Key(type: type, size: SettingsDesign.iconSize))
        }
        // General's page header is the one large graphic icon,
        // at a size pinned to the default text size there.
        if let general = SettingsPage.general.rowIcon?.graphicIcon {
            await load(Key(type: general, size: SettingsDesign.pageHeaderIconSize))
        }
    }

    /// Draws the icon of `key`, unless it's been drawn or asked for already.
    func load(_ key: Key) async {
        guard !requested.contains(key) else {
            return
        }
        requested.insert(key)
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            UIImage.graphicIcon(ofType: key.type, size: key.size, dark: false)
        }.value
        if let image {
            icons[key] = image
        }
    }
}
