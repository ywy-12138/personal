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
    static let shared = NCSourceUpdateMonitor()

    /// Updatable apps, in source order. Recomputed by ``refresh()``.
    private(set) var updates: [NCSourceUpdate] = []

    /// The number shown on the Sources icon: every available update. The
    /// badge stays until the app is actually updated (or its source version
    /// stops being newer); merely opening the Sources page must not clear it.
    var badgeCount: Int {
        updates.count
    }

    private var cancellables = Set<AnyCancellable>()

    private init() {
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

    /// Recomputes the match between the shared source catalogue and the
    /// installed apps. Called when sources finish loading, when the Home
    /// Screen appears and after an install/replace changes the app list.
    func refresh() {
        let installed = DataManager.shared.model.apps
        var byBundleID: [String: LCAppModel] = [:]
        for model in installed where byBundleID[model.bundleIdentifier] == nil {
            byBundleID[model.bundleIdentifier] = model
        }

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

        updates = result
    }

}
