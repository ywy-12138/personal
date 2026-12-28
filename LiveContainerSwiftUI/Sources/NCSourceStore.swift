//
//  NCSourceStore.swift
//  LiveContainerSwiftUI
//

import Foundation
import Observation
import SwiftUI
import UIKit

/// The sources the person added, kept in the app group so that the page and
/// the Home Screen icon open the same catalogue. Only what a source needs to
/// be shown is stored: the address, the last decoded copy and, when fetching
/// it failed, why. The LiveContainer side's download store and its install
/// state machine are not part of this — installing from a source hands the
/// package address to AppLaunchCoordinator, the same path a typed link takes.
@MainActor
@Observable
final class NCSourceStore {
    /// The single catalogue the Sources page and the Home Screen badge read,
    /// so adding/refreshing in one place updates the other.
    static let shared = NCSourceStore()

    /// The defaults key of the built-in add-on switch for App Sources
    /// itself, as Settings > Add-Ons > Built-In Add-Ons flips it: on
    /// until it's turned off, when the Sources icon leaves the Home
    /// Screen and the dock at once. This is the whole catalogue's
    /// switch, apart from each source's own switch in Manage Sources
    /// (the Sources page's +), which only takes that source out of
    /// the catalogue. The Home Screen reads the same key through
    /// `@AppStorage`, so flipping it refreshes the desktop in the
    /// same breath; the standard defaults are where `@AppStorage`
    /// and the add-ons master switch already live.
    static let builtInSettingKey = "NCSourcesAddOnEnabled"

    /// Whether the built-in App Sources add-on is on.
    static var isBuiltInEnabled: Bool {
        UserDefaults.standard.object(forKey: builtInSettingKey) as? Bool ?? true
    }

    /// One source, by the address it was added with.
    struct Entry: Identifiable {
        let address: String
        var source: AltStoreSource?
        var error: String?
        var isLoading = false
        /// Whether the source participates in the catalogue and updates.
        /// Disabled sources stay in Manage but are skipped elsewhere.
        var isEnabled = true
        /// When the copy held was fetched, for the page's "updated" line.
        var fetchedAt: Date?

        var id: String { address }

        var url: URL? { URL(string: address) }
        var name: String { source?.name ?? address }
    }

    private(set) var entries: [Entry] = []
    /// Bumped whenever a source finishes loading, so a page can re-sort.
    private(set) var revision = 0

    private static let addressesKey = "NCSourceAddresses"
    /// Addresses switched off in Manage Sources.
    private static let disabledKey = "NCSourceDisabledAddresses"
    private static func cacheKey(_ address: String) -> String { "NCSourceCache-\(address)" }

    private var defaults: UserDefaults { LCUtils.appGroupUserDefault }

    /// How long a fetched copy stands before a launch or a return to the
    /// foreground fetches it again. Sources change a few times a day at
    /// most, so six hours keeps the badge honest for the price of a
    /// handful of small JSON fetches — no timer, no background work, and
    /// nothing at all while every copy is fresh.
    private static let staleAfter: TimeInterval = 6 * 60 * 60
    /// A failed automatic fetch (a dead address, no network) is not
    /// retried on every return to the foreground — Face ID and the app
    /// switcher raise that too — only after this long. In memory only:
    /// a fresh launch tries once again, and the manual refresh never
    /// waits for it.
    private static let autoRetryAfter: TimeInterval = 30 * 60
    private var autoAttemptedAt: [String: Date] = [:]
    private var isAutoRefreshing = false
    private var foregroundObserver: NSObjectProtocol?

    init() {
        loadStored()
        // The store is first touched at launch (the root view recomputes
        // the update badge from it), so this is the launch check; the
        // observer is the same check on every return to the foreground.
        // Both only look at dates already in memory when nothing is stale.
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.refreshIfStale() }
        }
        Task { await refreshIfStale() }
    }

    // MARK: Stored

    /// Reads the addresses kept and the copy of each source held, so the page
    /// shows the catalogue at once and refreshes in the background.
    private func loadStored() {
        let addresses = defaults.stringArray(forKey: Self.addressesKey) ?? []
        let disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        entries = addresses.map { address in
            var entry = Entry(address: address)
            entry.isEnabled = !disabled.contains(address)
            if let data = defaults.data(forKey: Self.cacheKey(address)),
               let url = URL(string: address),
               let source = try? AltStoreSourceLoader.decode(from: data, baseURL: url) {
                entry.source = source
                entry.fetchedAt = defaults.object(forKey: Self.cacheKey(address) + "-at") as? Date
            }
            return entry
        }
    }

    private func storeAddresses() {
        defaults.set(entries.map(\.address), forKey: Self.addressesKey)
    }

    // MARK: Editing

    /// Adds a source by address and fetches it. Throws what went wrong so the
    /// add sheet can say so and stay open.
    func add(address rawAddress: String) async throws {
        let trimmed = rawAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        // A source address typed without a scheme is taken as https, the way
        // a browser would.
        let normalized = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: normalized), url.host != nil else {
            throw NSError(domain: "NCSource", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "lc.sources.error.invalidAddress".loc])
        }
        guard !entries.contains(where: { $0.address == normalized }) else {
            throw NSError(domain: "NCSource", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "lc.sources.error.alreadyAdded".loc])
        }

        let entry = Entry(address: normalized, isLoading: true)
        entries.append(entry)
        storeAddresses()

        do {
            let (source, data) = try await AltStoreSourceLoader.load(from: url)
            update(normalized) { entry in
                entry.source = source
                entry.error = nil
                entry.isLoading = false
                entry.fetchedAt = Date()
            }
            defaults.set(data, forKey: Self.cacheKey(normalized))
            defaults.set(Date(), forKey: Self.cacheKey(normalized) + "-at")
            revision += 1
            NCSourceUpdateMonitor.shared.refresh()
        } catch {
            update(normalized) { entry in
                entry.error = error.localizedDescription
                entry.isLoading = false
            }
            // The address stays, so the person can retry or remove it; a
            // source that never loaded is just an error row.
            revision += 1
            throw error
        }
    }

    func setEnabled(_ enabled: Bool, for address: String) {
        update(address) { $0.isEnabled = enabled }
        var disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        if enabled { disabled.remove(address) } else { disabled.insert(address) }
        defaults.set(Array(disabled), forKey: Self.disabledKey)
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
        // A source switched back on with an old copy catches up now,
        // rather than at the next return to the foreground.
        if enabled { Task { await refreshIfStale() } }
    }

    func remove(_ entry: Entry) {
        entries.removeAll { $0.address == entry.address }
        var disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        disabled.remove(entry.address)
        defaults.set(Array(disabled), forKey: Self.disabledKey)
        defaults.removeObject(forKey: Self.cacheKey(entry.address))
        defaults.removeObject(forKey: Self.cacheKey(entry.address) + "-at")
        storeAddresses()
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
    }

    /// Fetches every enabled source again, however fresh its copy is:
    /// the page's refresh button. Failures leave the copy held in place
    /// and only set the error, so the catalogue stays readable when a
    /// source is down.
    func refreshAll() async {
        await fetch(entries.filter(\.isEnabled).map(\.address), timeout: 30)
    }

    /// The automatic half: fetches only the enabled sources whose copy
    /// is past ``staleAfter`` (or was never fetched), at launch and on
    /// returning to the foreground. Nothing is scheduled and nothing
    /// runs in the background; a check that finds every copy fresh
    /// touches neither the network nor the disk.
    func refreshIfStale() async {
        guard !isAutoRefreshing else { return }
        let now = Date()
        let stale = entries.filter { entry in
            guard entry.isEnabled, !entry.isLoading, entry.url != nil else { return false }
            // A copy stamped in the future (the clock moved) is stale too,
            // not fresh until the clock catches up with it.
            if let fetchedAt = entry.fetchedAt {
                let age = now.timeIntervalSince(fetchedAt)
                guard age < 0 || age >= Self.staleAfter else { return false }
            }
            if let attemptedAt = autoAttemptedAt[entry.address],
               now.timeIntervalSince(attemptedAt) < Self.autoRetryAfter {
                return false
            }
            return true
        }.map(\.address)
        guard !stale.isEmpty else { return }
        isAutoRefreshing = true
        defer { isAutoRefreshing = false }
        for address in stale { autoAttemptedAt[address] = now }
        await fetch(stale, timeout: 20)
    }

    /// Fetches the sources at `addresses` side by side, each bounded by
    /// `timeout`, and lands each one as it arrives: one slow or dead
    /// address neither delays the others (the old one-after-another
    /// refresh could sit on it for a minute) nor keeps the radio up
    /// past the slowest source. Decoding happens in the fetch tasks,
    /// off the main actor; only the finished copy is stored here.
    private func fetch(_ addresses: [String], timeout: TimeInterval) async {
        // Asked again here, not only by the callers: a source
        // switched off since its address was gathered is not
        // fetched at all.
        let targets: [(address: String, url: URL)] = addresses.compactMap { address in
            guard entries.contains(where: { $0.address == address && $0.isEnabled }) else {
                return nil
            }
            return URL(string: address).map { (address, $0) }
        }
        guard !targets.isEmpty else { return }
        for target in targets { update(target.address) { $0.isLoading = true } }

        await withTaskGroup(of: (String, Result<(AltStoreSource, Data), Error>).self) { group in
            for target in targets {
                group.addTask {
                    do {
                        return (target.address,
                                .success(try await AltStoreSourceLoader.load(from: target.url,
                                                                             timeout: timeout)))
                    } catch {
                        return (target.address, .failure(error))
                    }
                }
            }
            for await (address, result) in group {
                // Removed while its fetch was out: its copy goes with it.
                guard entries.contains(where: { $0.address == address }) else { continue }
                // Switched off while its fetch was out: the copy
                // that lands is not taken — a disabled source is
                // neither shown nor refreshed — and its loading
                // flag does not stand.
                guard entries.contains(where: { $0.address == address && $0.isEnabled }) else {
                    update(address) { $0.isLoading = false }
                    continue
                }
                switch result {
                case .success(let (source, data)):
                    let fetchedAt = Date()
                    update(address) { entry in
                        entry.source = source
                        entry.error = nil
                        entry.isLoading = false
                        entry.fetchedAt = fetchedAt
                    }
                    defaults.set(data, forKey: Self.cacheKey(address))
                    defaults.set(fetchedAt, forKey: Self.cacheKey(address) + "-at")
                case .failure(let error):
                    update(address) { entry in
                        entry.error = error.localizedDescription
                        entry.isLoading = false
                    }
                }
            }
        }
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
    }

    /// Every app of every source, the catalogue the page lists.
    var allApps: [(source: Entry, app: AltStoreSourceApp)] {
        entries.filter(\.isEnabled).flatMap { entry in
            (entry.source?.apps ?? []).map { (entry, $0) }
        }
    }

    private func update(_ address: String, _ change: (inout Entry) -> Void) {
        guard let index = entries.firstIndex(where: { $0.address == address }) else { return }
        change(&entries[index])
    }
}
