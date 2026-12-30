//
//  NCSourceUpdateMonitor.swift
//  LiveContainerSwiftUI
//
//  Matches the apps in every added source against the installed copies and
//  reports the ones whose source version is newer. The Home Screen Sources
//  icon shows this count as its badge, and the Sources page lists the same
//  items with a one-tap Update.
//

import Combine
import Foundation
import Observation
import SwiftUI

/// One installed app a source has a newer version of.
struct NCSourceUpdate: Identifiable, Hashable {
    /// The app's bundle identifier; one update per bundle id across sources.
    let id: String
    let app: AltStoreSourceApp
    /// Address of the source that offers the latest version.
    let sourceAddress: String
    let installedVersion: String
    let latestVersion: String
    /// The builds either side, when they name one: the whole story of a
    /// same-version update, which "1.2 → 1.2" alone would hide.
    var installedBuild: String?
    var latestBuild: String?

    /// The installed side as the update card says it, with its build
    /// only when the version alone would read as no change.
    var installedLabel: String { label(installedVersion, installedBuild) }
    var latestLabel: String { label(latestVersion, latestBuild) }

    private func label(_ version: String, _ build: String?) -> String {
        guard lcCompareVersions(installedVersion, latestVersion) == .orderedSame,
              let build, !build.isEmpty else { return version }
        return "\(version) (\(build))"
    }

    var downloadURL: URL? {
        (app.latestVersion ?? app.versions.first)?.downloadURL
    }
}

@MainActor
@Observable
final class NCSourceUpdateMonitor {
    private static var createdShared: NCSourceUpdateMonitor?

    static var shared: NCSourceUpdateMonitor {
        if let createdShared {
            return createdShared
        }
        let monitor = NCSourceUpdateMonitor()
        createdShared = monitor
        return monitor
    }

    /// The monitor where it already stands, without creating it:
    /// standing the feature down, or reading its badge, must not
    /// bring the update check into being while the built-in App
    /// Sources add-on is off.
    static var sharedIfCreated: NCSourceUpdateMonitor? {
        createdShared
    }

    /// Updatable apps, in source order. Recomputed by ``refresh()``.
    private(set) var updates: [NCSourceUpdate] = []

    /// The number shown on the Sources icon: every available update. The
    /// badge stays until the app is actually updated (or its source version
    /// stops being newer); merely opening the Sources page must not clear it.
    var badgeCount: Int {
        updates.count
    }

    private var cancellables = Set<AnyCancellable>()

    /// A fingerprint of everything ``refresh()`` reads: the installed
    /// apps' bundle ids and versions, and, for every enabled source, its
    /// address and the full contents of each of its apps that is
    /// installed (the only ones that can reach the result). Refresh is
    /// asked for on every Home Screen appearance, every app-list change
    /// and every source load, and most of those asks change nothing it
    /// reads; when the fingerprint stands, the match already computed
    /// is the answer and the rescan is skipped. Not observed: writing it
    /// must not itself redraw anything.
    @ObservationIgnored private var lastFingerprint: Int?

    private init() {
        // Off, nothing is followed and nothing is checked, as
        // official's source manager is not loaded at all while
        // its add-on is off. The store revives this monitor when
        // the switch comes back on.
        if NCSourceStore.isBuiltInEnabled {
            subscribe()
        }
    }

    private func subscribe() {
        guard cancellables.isEmpty else { return }
        // The installed list loads asynchronously after launch and changes on
        // every replace/removal; recompute whenever it does, so the badge is
        // right without waiting for a Sources-page visit.
        DataManager.shared.model.$apps
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
            .store(in: &cancellables)
    }

    /// Stands the update check down with the built-in add-on:
    /// the installed list is no longer followed, the updates
    /// held -- and with them the icon's badge -- are cleared,
    /// and the fingerprint goes, so switching back on checks
    /// afresh rather than trusting a match made before. Nothing
    /// is announced from here, and nothing was marked seen, so
    /// an update still waiting when it comes back on is
    /// announced then, as it would have been.
    func suspend() {
        cancellables.removeAll()
        lastFingerprint = nil
        if !updates.isEmpty {
            updates = []
        }
        // The container icon's badge is this count; cleared with it.
        LCNotificationManager.shared.syncBadgeCount()
    }

    /// The built-in add-on came back on: follow the installed
    /// list again and check against the catalogue the store
    /// just reloaded.
    func resume() {
        guard NCSourceStore.isBuiltInEnabled else { return }
        subscribe()
        refresh()
    }

    /// Recomputes the match between the shared source catalogue and the
    /// installed apps. Called when sources finish loading, when the Home
    /// Screen appears and after an install/replace changes the app list.
    func refresh() {
        // Asked here, at the check itself, not only by callers:
        // off, no match is computed and no notification is
        // posted, whoever asked.
        guard NCSourceStore.isBuiltInEnabled else {
            suspend()
            return
        }
        let installed = DataManager.shared.model.apps
        var byBundleID: [String: LCAppModel] = [:]
        for model in installed where byBundleID[model.bundleIdentifier] == nil {
            byBundleID[model.bundleIdentifier] = model
        }

        let fingerprint = Self.fingerprint(installed: installed, byBundleID: byBundleID)
        guard fingerprint != lastFingerprint else {
            return
        }
        lastFingerprint = fingerprint

        // The highest copy of each installed app across every source,
        // not whichever source happened to come first: a stale mirror
        // listed above the real source used to hide the newer version
        // (or offer its older one). First-seen order is kept for the
        // list, and a tie keeps the earlier source, so the page does
        // not reshuffle between refreshes.
        var best: [String: (entry: NCSourceStore.Entry, app: AltStoreSourceApp,
                            version: AltStoreSourceAppVersion)] = [:]
        var order: [String] = []

        for entry in NCSourceStore.shared.entries where entry.isEnabled {
            guard let source = entry.source else { continue }
            for app in source.apps {
                let bundleID = app.bundleIdentifier
                guard byBundleID[bundleID] != nil,
                      let latest = app.latestVersion ?? app.versions.first else { continue }
                if let held = best[bundleID] {
                    let candidate = (version: latest.version, build: latest.buildVersion)
                    let current = (version: held.version.version, build: held.version.buildVersion)
                    guard lcCompareCandidates(candidate, current) == .orderedDescending else { continue }
                } else {
                    order.append(bundleID)
                }
                best[bundleID] = (entry, app, latest)
            }
        }

        var result: [NCSourceUpdate] = []
        for bundleID in order {
            guard let held = best[bundleID], let installedApp = byBundleID[bundleID] else { continue }
            let current = installedApp.version
            // An unreadable version ("?") is not a real installed version
            // to compare; don't claim an update over it.
            guard current.contains(where: \.isNumber) else { continue }
            guard lcIsNewer(version: held.version.version, build: held.version.buildVersion,
                            thanInstalled: current,
                            installedBuild: installedApp.buildVersion) else { continue }

            result.append(NCSourceUpdate(
                id: bundleID,
                app: held.app,
                sourceAddress: held.entry.address,
                installedVersion: current,
                latestVersion: held.version.version,
                installedBuild: installedApp.buildVersion,
                latestBuild: held.version.buildVersion
            ))
        }

        // Assigning an equal list still tells every observer the badge
        // changed; only a real change does. Equality here ignores the
        // identity UUIDs a re-decoded source carries, which say nothing
        // about what the list shows.
        if !Self.sameUpdates(updates, result) {
            updates = result
            LCNotificationManager.shared.notifySourceUpdates(result.map {
                (bundleID: $0.id, appName: $0.app.name, version: $0.latestVersion)
            })
        }
        // The container icon's badge is this count, written on
        // every recompute, not only on a change: a first check
        // finding nothing must still clear a badge the last run
        // left standing. A fingerprint-unchanged refresh returns
        // above, its count already written when it last moved.
        LCNotificationManager.shared.syncBadgeCount()
    }

    /// Everything ``refresh()`` reads, hashed: installed bundle ids with
    /// their versions and builds in list order, then each enabled
    /// source's address with the contents of its installed apps in
    /// source order. An uninstalled source app changing cannot change
    /// the result, so it is left out; installing it changes the
    /// installed side, which is in.
    private static func fingerprint(installed: [LCAppModel],
                                    byBundleID: [String: LCAppModel]) -> Int {
        var hasher = Hasher()
        hasher.combine(installed.count)
        for model in installed {
            hasher.combine(model.bundleIdentifier)
            hasher.combine(model.version)
            hasher.combine(model.buildVersion)
        }
        for entry in NCSourceStore.shared.entries {
            hasher.combine(entry.address)
            hasher.combine(entry.isEnabled)
            guard entry.isEnabled, let source = entry.source else {
                continue
            }
            for app in source.apps where byBundleID[app.bundleIdentifier] != nil {
                combine(app, into: &hasher)
            }
        }
        return hasher.finalize()
    }

    /// An app's contents as the result can show them, without the UUIDs
    /// each decode mints for the app and its versions.
    private static func combine(_ app: AltStoreSourceApp, into hasher: inout Hasher) {
        hasher.combine(app.name)
        hasher.combine(app.bundleIdentifier)
        hasher.combine(app.developerName)
        hasher.combine(app.subtitle)
        hasher.combine(app.description)
        hasher.combine(app.iconURL)
        hasher.combine(app.tintColor)
        hasher.combine(app.screenshots)
        hasher.combine(app.isBeta)
        for version in app.versions {
            combine(version, into: &hasher)
        }
        for channel in app.releaseChannels {
            hasher.combine(channel.track)
            for version in channel.releases {
                combine(version, into: &hasher)
            }
        }
        if let latest = app.latestVersion {
            hasher.combine(true)
            combine(latest, into: &hasher)
        } else {
            hasher.combine(false)
        }
    }

    private static func combine(_ version: AltStoreSourceAppVersion, into hasher: inout Hasher) {
        hasher.combine(version.version)
        hasher.combine(version.buildVersion)
        hasher.combine(version.releaseDate)
        hasher.combine(version.localizedDescription)
        hasher.combine(version.downloadURL)
        hasher.combine(version.size)
    }

    /// Whether two update lists show the same thing, identity UUIDs
    /// aside (see ``combine(_:into:)``).
    private static func sameUpdates(_ lhs: [NCSourceUpdate], _ rhs: [NCSourceUpdate]) -> Bool {
        guard lhs.count == rhs.count else {
            return false
        }
        for (a, b) in zip(lhs, rhs) {
            guard a.id == b.id,
                  a.sourceAddress == b.sourceAddress,
                  a.installedVersion == b.installedVersion,
                  a.latestVersion == b.latestVersion,
                  a.installedBuild == b.installedBuild,
                  a.latestBuild == b.latestBuild else {
                return false
            }
            var hasherA = Hasher()
            combine(a.app, into: &hasherA)
            var hasherB = Hasher()
            combine(b.app, into: &hasherB)
            guard hasherA.finalize() == hasherB.finalize() else {
                return false
            }
        }
        return true
    }

}
