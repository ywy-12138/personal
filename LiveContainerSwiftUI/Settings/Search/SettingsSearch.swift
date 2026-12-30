//
//  SettingsSearch.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Something Settings' search finds: one of its pages, a setting on a page,
/// or an app, which opens the page it's on.
struct SettingsSearchItem: Identifiable {
    let id: String
    /// The name it's found by.
    let title: String
    /// The page it's on, shown under its name, as the Settings app's search
    /// shows where a setting is. Nil for a page itself.
    let location: String?
    /// The page it opens.
    let page: SettingsPage
}

/// What Settings' search finds for what's typed, as the Settings app's
/// search finds its pages, the settings on them and apps by name.
enum SettingsSearch {
    /// The items whose names hold what's typed, ignoring case and accents:
    /// pages first, then the settings on them, then apps, each in Settings'
    /// order.
    @MainActor
    static func results(for query: String, apps: [LCAppModel]) -> [SettingsSearchItem] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return []
        }
        return items(apps: apps).filter { $0.title.localizedStandardContains(query) }
    }

    /// Everything search can find.
    @MainActor
    private static func items(apps: [LCAppModel]) -> [SettingsSearchItem] {
        var pages: [SettingsPage] = [.certificate, .general, .appearance, .wallpaper, .notifications, .multitasking, .addOns, .apps, .advanced]
        // Tweaks and source management are primary-container
        // pages, in the root list's own order: Tweaks below
        // Add-Ons, source management below Apps. A secondary
        // container uses the first one's tweaks and has no
        // source row, so neither is searched there.
        if DataManager.shared.model.multiLCStatus != 2 {
            pages.insert(.tweaks, at: pages.firstIndex(of: .apps)!)
            pages.insert(.sourceManagement, at: pages.firstIndex(of: .advanced)!)
        }
        var items = pages.map { page in
            SettingsSearchItem(id: "page.\(page.title)", title: page.title, location: nil, page: page)
        }
        for page in pages {
            for key in settings(on: page) {
                items.append(SettingsSearchItem(id: "\(page.title).\(key)", title: key.loc, location: page.title, page: page))
            }
        }
        for app in apps {
            guard let key = app.homeKey else {
                continue
            }
            items.append(SettingsSearchItem(id: "app.\(key)", title: app.displayName, location: SettingsPage.apps.title, page: .app(key)))
        }
        return items
    }

    /// The names of the settings on a page, as the page shows them.
    private static func settings(on page: SettingsPage) -> [String] {
        switch page {
        case .certificate, .attention:
            [
                "nc.settings.certificate.certificate",
                "nc.settings.certificate.status",
                "nc.settings.certificate.expires",
                "lc.jitlessDiag.teamId",
                "nc.settings.setup",
            ]
        case .general:
            [
                "nc.settings.about",
                "nc.settings.storage",
                "lc.settings.dataManagement",
                "lc.common.reset",
            ]
        case .appearance:
            [
                "nc.settings.appearance.theme",
                "nc.settings.appearance.theme.light",
                "nc.settings.appearance.theme.dark",
                "nc.settings.appearance.homeButtonInApps",
            ] + (SharedModel.isPhone ? [] : ["nc.settings.appearance.dockRecents"])
        case .wallpaper:
            [
                "nc.settings.wallpaper.choose",
                "nc.settings.wallpaper.dim",
                "nc.settings.wallpaper.useDefault",
            ]
        case .notifications:
            [
                "nc.notifications.certificate.toggle",
                "nc.notifications.install.toggle",
                "nc.notifications.keepAlive.toggle",
                "nc.notifications.source.toggle",
            ]
        case .multitasking:
            [
                "lc.settings.multitaskMode",
                "lc.settings.autoLaunchInMultitaskMode",
                "lc.settings.launchMultitaskMaximized",
                "lc.settings.quickBar",
            ]
        case .apps:
            [
                "lc.appList.hiddenApps",
            ]
        case .advanced:
            [
                "nc.settings.advanced.jit",
                "nc.settings.advanced.emulator",
                "lc.settings.dontSign",
                "nc.settings.advanced.autoSignAddOns",
                "nc.settings.advanced.autoSignTweaks",
                "lc.settings.silentSwitchApp",
                "lc.settings.silentOpenWebPage",
                "lc.settings.FrameIcon",
                "lc.settings.jitlessDiagnose",
                "nc.settings.developer",
            ]
        case .addOns:
            [
                "nc.addOns.enable",
                "nc.addOns.import",
            ]
        case .tweaks:
            []
        case .sourceManagement:
            [
                "lc.settings.enableDownloadsPage",
                "lc.settings.savePackages",
            ]
        case .app:
            []
        case .about, .licenses, .license, .storageManagement,
             .dataManagement, .reset, .keepAlive, .keepAliveLog,
             .multiLC, .jit, .jitLessDiagnose, .entitlements,
             .developer, .tweakFolder, .addOnSettings:
            // Deeper pages are found through their parent page's
            // entries above, not indexed whole.
            []
        }
    }
}
