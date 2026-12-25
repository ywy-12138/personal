//
//  HomeLayoutStorage.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Saves the Home Screen layout as JSON in the app group's defaults, along
/// with the page to come back to after an app. Without an app group they fall
/// back to the "Unknown" suite in zContainer's own preferences, and
/// LCSharedUtils copies the layout into the group once zContainer has one.
enum HomeLayoutStorage {
    /// The defaults key the layout is saved under.
    private static var layoutKey: String {
        forThisCopy("ZCHomeScreenLayout")
    }
    /// The layout one save back, kept so a save that went wrong can be undone
    /// and so a layout that can't be read has something to fall back to.
    private static var backupKey: String {
        forThisCopy("ZCHomeScreenLayoutBackup")
    }
    /// The page an app was opened from. zContainer quits on the way into the
    /// app, so its state can't be restored any other way.
    private static var returnPageKey: String {
        forThisCopy("ZCHomeScreenPage")
    }
    /// LiveContainer's custom app order, which the share extension still reads
    /// to list the apps.
    private static let customOrderKey = "LCCustomSortOrder"
    /// LiveContainer's sort setting, which tells the share extension to use
    /// the custom order.
    private static let sortTypeKey = "LCAppSortType"

    private static var defaults: UserDefaults {
        LCUtils.appGroupUserDefault
    }

    /// Whether this is a second zContainer, which shares the app group with
    /// the first but not the apps each keeps to itself, so it keeps its own
    /// layout, rather than one that leaves out the first one's apps.
    private static var isSecondCopy: Bool {
        DataManager.shared.model.multiLCStatus == 2
    }

    /// `key` for this copy of zContainer: as it is for the first, and with the
    /// copy's URL scheme after it for a second.
    private static func forThisCopy(_ key: String) -> String {
        isSecondCopy ? "\(key).\(LCUtils.appUrlScheme() ?? "second")" : key
    }

    /// The saved layout, or nil on the first launch or when it can't be read.
    static func load() -> HomeLayout? {
        // A second zContainer saved under the shared key before it had its
        // own, so it starts from that, folders and all, until it saves.
        let saved = defaults.data(forKey: layoutKey)
            ?? (isSecondCopy ? defaults.data(forKey: "ZCHomeScreenLayout") : nil)
        guard let data = saved else {
            return nil
        }
        if var layout = try? JSONDecoder().decode(HomeLayout.self, from: data) {
            return sanitizedForThisCopy(layout)
        }
        // The backup, when the saved layout can't be read.
        guard let backup = defaults.data(forKey: backupKey),
              var layout = try? JSONDecoder().decode(HomeLayout.self, from: backup) else {
            return nil
        }
        return sanitizedForThisCopy(layout)
    }

    /// LC2/LC3 are app containers and don't carry the Sources Home Screen
    /// icon: drop it from a layout inherited from the primary copy. The next
    /// save persists the filtered layout.
    private static func sanitizedForThisCopy(_ layout: HomeLayout) -> HomeLayout {
        guard isSecondCopy else { return layout }
        var layout = layout
        layout.dock.removeAll { $0 == .sources }
        for pageIndex in layout.pages.indices {
            layout.pages[pageIndex].removeAll { $0 == .sources }
        }
        layout.removeEmptyPages()
        return layout
    }

    /// Saves the layout. The apps' order is also written as LiveContainer's
    /// custom order, so the share extension lists them as the Home Screen does.
    static func save(_ layout: HomeLayout) {
        // Sorted keys, so the same layout encodes to the same bytes and
        // the comparison below can tell an unchanged save from a changed
        // one (the folders and widgets dictionaries otherwise encode in
        // no promised order). What is stored still decodes as before.
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(layout) else {
            return
        }
        // A layout with no icon is what a copy that can't see the apps' group
        // makes. Saving it over a layout that has icons would take those icons
        // and the folders they were in for good, so the one with icons is kept.
        let previous = defaults.data(forKey: layoutKey)
        if let previous, layout.appKeysInOrder.isEmpty,
           let saved = try? JSONDecoder().decode(HomeLayout.self, from: previous),
           !saved.appKeysInOrder.isEmpty {
            return
        }
        // Each key is written only when its value actually moves: saves
        // are asked for far oftener than the layout changes, and every
        // write to the group suite wakes its observers (the dock among
        // them) and is flushed to disk. Skipping an unchanged layout
        // also leaves the backup holding the layout before this one,
        // where rewriting it with the same bytes would have made the
        // backup a copy of the current layout and lost the older one.
        if data != previous {
            if let previous {
                // One save back, for a layout that went wrong.
                if defaults.data(forKey: backupKey) != previous {
                    defaults.set(previous, forKey: backupKey)
                }
            }
            defaults.set(data, forKey: layoutKey)
        }
        // The share extension lists the first zContainer's apps.
        guard !isSecondCopy else {
            return
        }
        let order = layout.appKeysInOrder
        if defaults.array(forKey: customOrderKey) as? [String] != order {
            defaults.set(order, forKey: customOrderKey)
        }
        if defaults.string(forKey: sortTypeKey) != "custom" {
            defaults.set("custom", forKey: sortTypeKey)
        }
    }

    /// The iPad dock's recent apps as last saved, or nil before any were.
    static func loadDockRecents() -> HomeDockRecents? {
        guard let data = defaults.data(forKey: dockRecentsKey) else {
            return nil
        }
        return try? JSONDecoder().decode(HomeDockRecents.self, from: data)
    }

    /// Saves the iPad dock's recent apps.
    static func saveDockRecents(_ recents: HomeDockRecents) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(recents) else {
            return
        }
        if defaults.data(forKey: dockRecentsKey) != data {
            defaults.set(data, forKey: dockRecentsKey)
        }
    }

    /// The defaults key the iPad dock's recent apps are saved under.
    private static var dockRecentsKey: String {
        forThisCopy("ZCDockRecents")
    }

    /// Saves the page an app is opened from, for when zContainer comes back.
    static func saveReturnPage(_ page: Int) {
        if defaults.object(forKey: returnPageKey) as? Int != page {
            defaults.set(page, forKey: returnPageKey)
        }
    }

    /// The page an app was opened from, once: it is forgotten after reading,
    /// so only the launch that comes back from an app opens on it. 0 when no
    /// app was opened.
    static func takeReturnPage() -> Int {
        let page = defaults.integer(forKey: returnPageKey)
        defaults.removeObject(forKey: returnPageKey)
        return max(page, 0)
    }

    /// The custom order LiveContainer's app list saved, which a first launch
    /// starts from. Empty when there is none.
    static func legacyCustomOrder() -> [String] {
        defaults.array(forKey: customOrderKey) as? [String] ?? []
    }
}
