//
//  SettingsPage+Row.swift
//  LiveContainerSwiftUI
//

import SwiftUI

extension SettingsPage {
    /// The page's name, on its row and in search.
    var title: String {
        switch self {
        case .certificate, .attention:
            "nc.settings.title".loc
        case .general:
            "nc.settings.general".loc
        case .appearance:
            "nc.settings.appearance".loc
        case .wallpaper:
            "nc.settings.wallpaper".loc
        case .notifications:
            "nc.notifications.title".loc
        case .multitasking:
            "lc.appBanner.multitask".loc
        case .apps, .app:
            "lc.tabView.apps".loc
        case .advanced:
            "nc.settings.advanced".loc
        case .addOns:
            "nc.addOns.title".loc
        case .tweaks:
            "lc.tabView.tweaks".loc
        case .sourceManagement:
            "lc.settings.sourceManagement".loc
        // The third level and deeper: no list row of their own,
        // named for search and wherever a title is asked whole.
        case .about:
            "nc.settings.about".loc
        case .licenses, .license:
            "nc.settings.general".loc
        case .storageManagement:
            "nc.settings.storage".loc
        case .dataManagement:
            "lc.settings.dataManagement".loc
        case .reset:
            "lc.common.reset".loc
        case .keepAlive, .keepAliveLog, .multiLC, .entitlements:
            "nc.settings.advanced".loc
        case .jit:
            "nc.settings.advanced.jit".loc
        case .jitLessDiagnose:
            "nc.settings.advanced".loc
        case .developer:
            "nc.settings.developer".loc
        case .tweakFolder:
            "lc.tabView.tweaks".loc
        case .addOnSettings:
            "nc.addOns.title".loc
        }
    }

    /// The icon on the page's row: the Settings app's own for the same kind
    /// of page, as an IconServices graphic icon, with the symbol and color to
    /// draw where the system has none. Nil for the certificate page and
    /// for an app, which
    /// show their own.
    var rowIcon: (systemImage: String, color: Color, graphicIcon: String?)? {
        switch self {
        case .certificate, .attention, .app:
            nil
        case .general:
            ("gear", .gray, "com.apple.graphic-icon.gear")
        case .appearance:
            // Display & Brightness's, where the Settings app has Light and Dark.
            ("sun.max.fill", .blue, "com.apple.graphic-icon.display")
        case .wallpaper:
            ("camera.macro", .cyan, "com.apple.graphic-icon.wallpaper")
        case .notifications:
            // The Settings app's Notifications row: a white bell
            // on red, asked of IconServices as its graphic icon
            // and drawn as that tile where the system has none.
            ("bell.fill", .red, "com.apple.graphic-icon.notifications")
        case .multitasking:
            // The iPad Settings app's Multitasking & Gestures row,
            // drawn by SettingsIcon itself: the iPad-only graphic
            // icon cannot be had on iPhone, and asking for it left
            // the row blank (see there). The symbol and color are
            // only what the tuple carries for every page.
            ("rectangle.on.rectangle", .blue, SettingsIcon.multitaskingIcon)
        case .apps:
            // The Settings app's Apps row: a grid of colored squares, which
            // IconServices names after the Home Screen.
            ("square.grid.3x3.fill", .indigo, "com.apple.graphic-icon.home-screen")
        case .advanced:
            // Developer's, where the Settings app keeps its own advanced settings.
            ("hammer.fill", .gray, "com.apple.graphic-icon.developer-tools")
        case .addOns:
            // No Settings-app graphic icon is asked for: a guessed
            // type can answer with a blank image and leave the row
            // iconless (see SettingsIcon), so the puzzle piece is
            // drawn on its tile.
            ("puzzlepiece.extension.fill", .blue, nil)
        case .tweaks:
            // A module is a box a guest app loads: an orange cube
            // on its tile, no graphic icon asked for, as Add-Ons
            // above draws its own.
            ("cube.box.fill", .orange, nil)
        case .sourceManagement:
            ("sparkles", .blue, SettingsIcon.bundledSourcesIcon)
        case .about, .licenses, .license, .storageManagement,
             .dataManagement, .reset, .keepAlive, .keepAliveLog,
             .multiLC, .jit, .jitLessDiagnose, .entitlements,
             .developer, .tweakFolder, .addOnSettings:
            // No list row of their own; the row that opens them
            // carries its own icon where it stands.
            nil
        }
    }
}

extension SettingsRow where Value == EmptyView {
    /// The row of one of Settings' pages, with its name and icon.
    init(page: SettingsPage) {
        let icon = page.rowIcon
        self.init(title: page.title, systemImage: icon?.systemImage ?? "gear", color: icon?.color ?? .gray, graphicIcon: icon?.graphicIcon)
    }
}
