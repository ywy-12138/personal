//
//  AltStoreSource.swift
//  LiveContainerSwiftUI
//
//  Split out of LCAltStoreSourcesView.swift (2026-11-26 refactor,
//  stage 1: pure move, no code changes).
//

import CryptoKit
import Foundation
import SwiftUI

struct AltStoreSourceAppVersion: Identifiable, Hashable {
    let id = UUID()
    let version: String
    let buildVersion: String?
    let releaseDate: Date?
    let localizedDescription: String?
    let downloadURL: URL
    let size: Int64?
}

/// One release channel from the source file
/// (`releaseChannels`, e.g. nightly / stable) — the
/// detail page's version history follows the channel
/// the beta-updates switch selects (Ann 2026-12-12:
/// beta off shows the stable releases, including a
/// just-promoted one the flat `versions` list lacks).
struct AltStoreSourceReleaseChannel: Identifiable, Hashable {
    var id: String { track }
    let track: String
    let releases: [AltStoreSourceAppVersion]
}

struct AltStoreSourceApp: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let bundleIdentifier: String
    let developerName: String?
    let subtitle: String?
    let description: String?
    let iconURL: URL?
    let tintColor: Color?
    let screenshots: [URL]
    let versions: [AltStoreSourceAppVersion]
    var releaseChannels: [AltStoreSourceReleaseChannel] = []
    let latestVersion: AltStoreSourceAppVersion?
    let isBeta: Bool
}

struct AltStoreSource: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let identifier: String?
    let subtitle: String?
    let description: String?
    let iconURL: URL?
    let headerURL: URL?
    let tintColor: Color?
    let website: URL?
    let apps: [AltStoreSourceApp]
    /// This source's badge color (hex), assigned by the
    /// view model when the source is decoded — a random
    /// palette color no other current source uses,
    /// persisted per source URL so it stays fixed across
    /// launches (Ann 2026-11-26). Stamped after decoding,
    /// never part of the source file.
    var badgeColorHex: String?

    var badgeColor: Color? {
        badgeColorHex.flatMap { lcColor(fromHex: $0) }
    }
}

/// HSL → RGB (hue in degrees, saturation / lightness
/// 0…1), channels truncated like Ann's source
/// generator does.
func lcHSLToRGB(hue: Double, saturation: Double, lightness: Double) -> (r: Double, g: Double, b: Double) {
    let c = (1 - abs(2 * lightness - 1)) * saturation
    let x = c * (1 - abs((hue / 60).truncatingRemainder(dividingBy: 2) - 1))
    let m = lightness - c / 2
    let sector = (Int(hue) / 60) % 6
    let base: (Double, Double, Double)
    switch sector {
    case 0: base = (c, x, 0)
    case 1: base = (x, c, 0)
    case 2: base = (0, c, x)
    case 3: base = (0, x, c)
    case 4: base = (x, 0, c)
    default: base = (c, 0, x)
    }
    return (base.0 + m, base.1 + m, base.2 + m)
}

func lcColor(fromHex hex: String) -> Color? {
    var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
    cleaned = cleaned.replacingOccurrences(of: "#", with: "")
    guard cleaned.count == 6, let value = UInt64(cleaned, radix: 16) else { return nil }
    return Color(
        red: Double((value & 0xFF0000) >> 16) / 255,
        green: Double((value & 0x00FF00) >> 8) / 255,
        blue: Double(value & 0x0000FF) / 255
    )
}

extension AltStoreSourceApp {
    /// The card color is decided here, not by the source
    /// file (Ann 2026-11-26): MD5 of the bundle id, with
    /// the exact recipe her own AltSource collection
    /// uses — hue from the digest's first 8 hex digits,
    /// saturation 58–69%, lightness 44–52% (HSL). The
    /// same app gets the same color in every source and
    /// on every launch, with no storage; the narrow S/L
    /// bands keep all cards in one visual family.
    var lcCardColor: Color {
        // Module-qualified: inside this property the name
        // lcCardColor resolves to the property itself.
        LiveContainerSwiftUI.lcCardColor(forKey: bundleIdentifier)
    }
}

/// The shared card-color recipe (see above), keyed by
/// any stable string — the downloads library colors its
/// cards with it too, keyed by bundle id.
func lcCardColor(forKey key: String) -> Color {
    let digest = Insecure.MD5.hash(data: Data(key.utf8))
    let hex = digest.map { String(format: "%02x", $0) }.joined()
    let hue = Double(Int(hex.prefix(8), radix: 16)! % 360)
    let saturation = Double(58 + (Int(hex.dropFirst(8).prefix(2), radix: 16)! % 12)) / 100
    let lightness = Double(44 + (Int(hex.dropFirst(10).prefix(2), radix: 16)! % 9)) / 100
    let rgb = lcHSLToRGB(hue: hue, saturation: saturation, lightness: lightness)
    return Color(red: rgb.r, green: rgb.g, blue: rgb.b)
}

/// One run of digits or letters in a version string; every separator
/// (".", "-", "_", spaces) only divides runs, so "1.2-beta.2",
/// "1.2beta2" and "1.2 Beta 2" all read the same.
private enum LCVersionToken {
    case number(Int)
    case word(String)
}

/// Splits a version into its numeric core and what follows the first
/// word: "1.2.3" is all core, "1.2-beta2" is core 1.2 with the suffix
/// beta, 2. A leading "v" and "+…" build metadata (semver's, which
/// carries no ordering) are dropped.
private func lcVersionParts(_ raw: String) -> (core: [Int], suffix: [LCVersionToken]) {
    var text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    if text.hasPrefix("v"), text.dropFirst().first?.isNumber == true {
        text.removeFirst()
    }
    if let plus = text.firstIndex(of: "+") {
        text = String(text[..<plus])
    }

    var tokens: [LCVersionToken] = []
    var run = ""
    var runIsNumber: Bool?
    func flush() {
        guard let isNumber = runIsNumber, !run.isEmpty else { return }
        tokens.append(isNumber ? .number(Int(run) ?? Int.max) : .word(run))
        run = ""
        runIsNumber = nil
    }
    for character in text {
        let isNumber = character.isASCII && character.isNumber
        guard isNumber || character.isLetter else {
            flush()
            continue
        }
        if runIsNumber != isNumber { flush() }
        runIsNumber = isNumber
        run.append(character)
    }
    flush()

    var core: [Int] = []
    var index = 0
    while index < tokens.count, case .number(let value) = tokens[index] {
        core.append(value)
        index += 1
    }
    return (core, Array(tokens[index...]))
}

/// Where a prerelease word stands: nightlies first, then alpha, beta,
/// preview, release candidates, and a word nobody listed last (so
/// "1.2c" still follows "1.2b").
private func lcPrereleaseRank(_ word: String) -> Int {
    switch word {
    case "dev", "nightly", "snapshot", "canary", "experimental", "test", "debug": return 0
    case "alpha", "a": return 1
    case "beta", "b": return 2
    case "pre", "preview", "prerelease": return 3
    case "rc", "cr": return 4
    default: return 5
    }
}

/// Version ordering the way sources actually spell versions, where the
/// old digits-only comparison read every non-numeric segment as 0
/// ("1.2-beta" came out as 1.0, so a beta update was never offered):
/// the numeric core first, segment by segment (1.10 > 1.9, trailing
/// zeros equal), then semver's prerelease rule — a suffix stands below
/// the plain release (1.2-beta < 1.2, which also keeps a source's
/// "1.2-beta" from forever "updating" an installed 1.2), suffixes
/// compare run by run (beta2 < beta10 < rc1, numbers below words),
/// and a suffix that only runs longer is the later one.
func lcCompareVersions(_ a: String, _ b: String) -> ComparisonResult {
    let left = lcVersionParts(a)
    let right = lcVersionParts(b)
    for i in 0..<max(left.core.count, right.core.count) {
        let l = i < left.core.count ? left.core[i] : 0
        let r = i < right.core.count ? right.core[i] : 0
        if l != r { return l < r ? .orderedAscending : .orderedDescending }
    }
    if left.suffix.isEmpty || right.suffix.isEmpty {
        if left.suffix.isEmpty == right.suffix.isEmpty { return .orderedSame }
        return left.suffix.isEmpty ? .orderedDescending : .orderedAscending
    }
    for i in 0..<min(left.suffix.count, right.suffix.count) {
        switch (left.suffix[i], right.suffix[i]) {
        case (.number(let l), .number(let r)):
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        case (.word(let l), .word(let r)):
            let lr = lcPrereleaseRank(l)
            let rr = lcPrereleaseRank(r)
            if lr != rr { return lr < rr ? .orderedAscending : .orderedDescending }
            if l != r { return l < r ? .orderedAscending : .orderedDescending }
        case (.number, .word):
            return .orderedAscending
        case (.word, .number):
            return .orderedDescending
        }
    }
    if left.suffix.count == right.suffix.count { return .orderedSame }
    return left.suffix.count < right.suffix.count ? .orderedAscending : .orderedDescending
}

func lcIsVersion(_ a: String, newerThan b: String) -> Bool {
    lcCompareVersions(a, b) == .orderedDescending
}

/// A build string worth comparing: present and not blank.
private func lcUsableBuild(_ build: String?) -> String? {
    let trimmed = build?.trimmingCharacters(in: .whitespacesAndNewlines)
    return (trimmed?.isEmpty ?? true) ? nil : trimmed
}

/// Whether a source's copy is newer than the installed one. The version
/// decides, except when it stands still: a source that re-ships 1.2 as
/// a higher build is an update too, which the version alone never
/// showed. The build only speaks when BOTH sides carry one — a source
/// build against no installed build proves nothing, and claiming it
/// would offer the same update forever.
func lcIsNewer(version: String, build: String?,
               thanInstalled installedVersion: String, installedBuild: String?) -> Bool {
    switch lcCompareVersions(version, installedVersion) {
    case .orderedDescending: return true
    case .orderedAscending: return false
    case .orderedSame:
        guard let build = lcUsableBuild(build),
              let installedBuild = lcUsableBuild(installedBuild) else { return false }
        return lcCompareVersions(build, installedBuild) == .orderedDescending
    }
}

/// Which of two sources' copies of one app is the later, for picking
/// the highest across sources instead of whichever source came first.
/// Version, then build; at the same version a copy that names its build
/// beats one that doesn't, since only it can be the re-shipped one.
func lcCompareCandidates(_ a: (version: String, build: String?),
                         _ b: (version: String, build: String?)) -> ComparisonResult {
    let byVersion = lcCompareVersions(a.version, b.version)
    guard byVersion == .orderedSame else { return byVersion }
    switch (lcUsableBuild(a.build), lcUsableBuild(b.build)) {
    case (let l?, let r?): return lcCompareVersions(l, r)
    case (_?, nil): return .orderedDescending
    case (nil, _?): return .orderedAscending
    case (nil, nil): return .orderedSame
    }
}

/// "Ignore this version" storage: per bundle id, the source version the
/// user chose to stop being reminded about. Ignoring only silences the
/// reminder (the sources-page row and the badge count); the app stays in
/// the Updates tab and in "Update All". A newer source version no longer
/// matches the stored one and reminds again.
enum LCSourceUpdateIgnore {
    private static func key(for bundleIdentifier: String) -> String {
        "LCIgnoredSourceUpdate-\(bundleIdentifier)"
    }

    static func ignoredVersion(for bundleIdentifier: String) -> String? {
        UserDefaults.standard.string(forKey: key(for: bundleIdentifier))
    }

    static func setIgnoredVersion(_ version: String?, for bundleIdentifier: String) {
        if let version {
            UserDefaults.standard.set(version, forKey: key(for: bundleIdentifier))
        } else {
            UserDefaults.standard.removeObject(forKey: key(for: bundleIdentifier))
        }
    }

    static func isIgnored(app: AltStoreSourceApp) -> Bool {
        guard let latest = app.latestVersion else { return false }
        return ignoredVersion(for: app.bundleIdentifier) == latest.version
    }
}

/// Per-source app ordering, chosen from the sort menu in
/// the source's section header (Ann 2026-11-26). Stored
/// per source URL, mirroring LCSourceUpdateIgnore above;
/// unstored means the source's own order. "Recently
/// updated" keys on each app's latest version date —
/// every app in a well-formed source carries one.
enum LCSourceAppSort: String, CaseIterable {
    case sourceOrder
    case recentlyUpdated

    var title: String {
        switch self {
        case .sourceOrder: return "lc.sources.sort.sourceOrder".loc
        case .recentlyUpdated: return "lc.sources.sort.recent".loc
        }
    }

    /// Menu icon, mirroring the App page's sort menu
    /// (its default is "ellipsis", its recency sort
    /// is "clock").
    var systemImage: String {
        switch self {
        case .sourceOrder: return "ellipsis"
        case .recentlyUpdated: return "clock"
        }
    }

    private static func key(for sourceURL: URL) -> String {
        "LCSourceAppSort-\(sourceURL.absoluteString)"
    }

    static func storedMode(for sourceURL: URL) -> LCSourceAppSort {
        guard let raw = UserDefaults.standard.string(forKey: key(for: sourceURL)) else {
            return .sourceOrder
        }
        return LCSourceAppSort(rawValue: raw) ?? .sourceOrder
    }

    static func storeMode(_ mode: LCSourceAppSort, for sourceURL: URL) {
        UserDefaults.standard.set(mode.rawValue, forKey: key(for: sourceURL))
    }
}

/// What the single action button on a source app row offers.
enum LCSourceAppButtonState {
    case get
    case open
    case update
    /// The updates segment's form for an ignored update
    /// (Ann 2026-11-27): the button says Ignored, and
    /// tapping it lifts the ignore instead of updating —
    /// it turns back into Update.
    case ignored

    var title: String {
        switch self {
        case .get: return "lc.sources.action.get".loc
        case .open: return "lc.sources.action.open".loc
        case .update: return "lc.sources.action.update".loc
        case .ignored: return "lc.sources.action.ignored".loc
        }
    }
}
