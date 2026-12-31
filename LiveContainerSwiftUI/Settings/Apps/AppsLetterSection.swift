//
//  AppsLetterSection.swift
//  LiveContainerSwiftUI
//

import Foundation

/// The apps whose names start with one letter, as Settings > Apps lists them
/// under that letter, like the Settings app does. Names that don't start
/// with a letter from A to Z, after accents are set aside, go under "#",
/// last.
struct AppsLetterSection: Identifiable {
    /// The letter, or "#".
    let title: String
    /// The apps, by name.
    let apps: [LCAppModel]

    var id: String {
        title
    }

    /// The title of the section for names that don't start with a letter.
    static let otherTitle = "#"

    /// The apps in sections by first letter, A to Z then "#", each sorted by
    /// name the way Finder sorts. With a query, only the apps whose names
    /// contain it.
    static func sections(of apps: [LCAppModel], matching query: String) -> [AppsLetterSection] {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = query.isEmpty ? apps : apps.filter { $0.displayName.localizedStandardContains(query) }
        // Each name's Latin key and section title are worked out
        // once, here: the sort used to transliterate both names
        // again in every comparison (an ICU transform per side,
        // O(n log n) of them, on every render of the page and
        // every keystroke in its search), and the grouping then
        // transliterated each name a further time for its title.
        let keyed = shown.map { app -> (app: LCAppModel, name: String, key: String) in
            let name = app.displayName
            return (app, name, latinKey(for: name))
        }
        let sorted = keyed.sorted { first, second in
            let order = first.key.localizedStandardCompare(second.key)
            if order != .orderedSame {
                return order == .orderedAscending
            }
            return first.name.localizedStandardCompare(second.name) == .orderedAscending
        }

        var grouped: [String: [LCAppModel]] = [:]
        for entry in sorted {
            grouped[title(forLatinKey: entry.key), default: []].append(entry.app)
        }
        return grouped.keys
            .sorted { first, second in
                if (first == otherTitle) != (second == otherTitle) {
                    return second == otherTitle
                }
                return first < second
            }
            .map { AppsLetterSection(title: $0, apps: grouped[$0] ?? []) }
    }

    /// The section a name goes in: its first letter without accents, in
    /// capitals, or "#".
    /// The name in Latin letters with accents and tone marks folded away, so
    /// a Chinese name starts with its pinyin initial ("微信" -> "weixin" -> W)
    /// just as an accented European name starts with its plain letter.
    private static func latinKey(for name: String) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        return latin
            .folding(options: [.diacriticInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    private static func title(forLatinKey key: String) -> String {
        guard let first = key.first else {
            return otherTitle
        }
        let capitals = String(first).uppercased()
        guard let scalar = capitals.unicodeScalars.first, ("A"..."Z").contains(scalar) else {
            return otherTitle
        }
        return String(scalar)
    }
}
