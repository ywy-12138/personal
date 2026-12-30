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
    /// Screen and the dock at once and the feature itself stops, the
    /// way official LiveContainer's source manager -- a separate
    /// add-on -- simply is not loaded while it is off: no source is
    /// fetched or refreshed, no update is checked for, no source
    /// download starts and no source-update notification is posted,
    /// until it is turned back on. This is the whole catalogue's
    /// switch, apart from each source's own switch in Manage Sources
    /// (the Sources page's +), which only takes that source out of
    /// the catalogue. The Home Screen reads the same key through
    /// `@AppStorage`, so flipping it refreshes the desktop in the
    /// same breath; the standard defaults are where `@AppStorage`
    /// and the add-ons master switch already live. This store, the
    /// update monitor, the download queue and the notification
    /// manager each follow the same key at their own boundary, so
    /// no caller has to remember to ask.
    static let builtInSettingKey = "NCSourcesAddOnEnabled"

    /// The defaults key of the add-ons master switch, Settings >
    /// Add-Ons' first row and the Settings.bundle switch, which
    /// LCBootstrap reads at launch for the external add-ons. The
    /// built-in App Sources add-on stands under it like every
    /// other add-on: master off, App Sources is off with them,
    /// whatever its own switch says, and comes back exactly as
    /// its own switch left it when the master returns.
    nonisolated static let masterSettingKey = "LCAddOnsEnabled"

    /// Whether add-ons are enabled at all, the master switch.
    nonisolated static var isMasterEnabled: Bool {
        UserDefaults.standard.object(forKey: masterSettingKey) as? Bool ?? true
    }

    /// Whether the built-in App Sources add-on is on: its own
    /// switch and the add-ons master switch over it, so flipping
    /// either one off stops the whole feature the same way, in
    /// the same breath, and every boundary that already asked
    /// here -- the store, the update monitor, the download
    /// queue, the notification manager, the root view -- follows
    /// both switches by asking the one question.
    static var isBuiltInEnabled: Bool {
        isMasterEnabled
            && (UserDefaults.standard.object(forKey: builtInSettingKey) as? Bool ?? true)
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

    // Nonisolated: pure key strings, read by the cached-catalogue
    // decode that runs off the main actor (`loadStored`).
    nonisolated private static let addressesKey = "NCSourceAddresses"
    /// Addresses switched off in Manage Sources.
    nonisolated private static let disabledKey = "NCSourceDisabledAddresses"
    nonisolated private static func cacheKey(_ address: String) -> String { "NCSourceCache-\(address)" }

    private var defaults: UserDefaults { LCUtils.appGroupUserDefault }

    /// How long a fetched copy stands before a launch or a return to the
    /// foreground fetches it again. Sources change a few times a day at
    /// most, so six hours keeps the badge honest for the price of a
    /// handful of small JSON fetches — no timer, no background work, and
    /// nothing at all while every copy is fresh.
    nonisolated private static let staleAfter: TimeInterval = 6 * 60 * 60
    /// A failed automatic fetch (a dead address, no network) is not
    /// retried on every return to the foreground — Face ID and the app
    /// switcher raise that too — only after this long. In memory only:
    /// a fresh launch tries once again, and the manual refresh never
    /// waits for it.
    nonisolated private static let autoRetryAfter: TimeInterval = 30 * 60
    private var autoAttemptedAt: [String: Date] = [:]
    /// Bumped whenever the catalogue is loaded or stood down, so a
    /// background decode of the cached copies that lands after a
    /// switch-off (or a newer load) is dropped whole.
    private var loadGeneration = 0
    private var isAutoRefreshing = false
    private var foregroundObserver: NSObjectProtocol?
    private var defaultsObserver: NSObjectProtocol?
    /// The built-in switch as this store last acted on it, so a
    /// defaults change that is not the switch flipping -- the
    /// notification is for every change -- does nothing.
    private var builtInEnabled = NCSourceStore.isBuiltInEnabled

    init() {
        // The switch itself is followed even while off, so turning
        // it back on revives the feature in the same run, with no
        // restart: that one observer is the whole of what stands
        // while the add-on is off, as the add-on manager stands
        // over a disabled add-on in official LiveContainer.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: UserDefaults.standard, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.builtInSwitchChanged() }
        }
        if builtInEnabled {
            activate()
        }
        // Off, the catalogue is not even decoded: entries stay
        // empty, nothing is fetched and no foreground check is
        // registered, until the switch comes back on.
    }

    /// The switch flipped, one way or the other.
    private func builtInSwitchChanged() {
        let enabled = Self.isBuiltInEnabled
        guard enabled != builtInEnabled else { return }
        builtInEnabled = enabled
        if enabled {
            activate()
            // The monitor, where it already stands, checks again
            // against the catalogue just loaded; where it was
            // never created, the returning icon and the root view
            // create it as they always have.
            NCSourceUpdateMonitor.sharedIfCreated?.resume()
        } else {
            deactivate()
        }
    }

    /// Loads the catalogue and starts the staleness checks: at
    /// launch where the store is first touched (the root view
    /// recomputes the update badge from it), and again whenever
    /// the built-in switch comes back on.
    private func activate() {
        loadStored()
        // The launch check, and the same check on every return to
        // the foreground. Both only look at dates already in
        // memory when nothing is stale.
        if foregroundObserver == nil {
            foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didBecomeActiveNotification,
                object: nil, queue: .main
            ) { [weak self] _ in
                Task { @MainActor in await self?.refreshIfStale() }
            }
        }
        Task { await refreshIfStale() }
    }

    /// Stops the feature where it stands: no foreground check, no
    /// catalogue held, and the update monitor stood down with its
    /// badge cleared, so nothing source-shaped runs or shows
    /// while the add-on is off. What is stored -- the addresses,
    /// each source's own switch and the cached copies -- is left
    /// exactly as it was, so turning it back on restores the
    /// catalogue as it stood. A fetch already out when the switch
    /// flips lands nowhere: ``fetch(_:timeout:)`` asks again
    /// before taking a copy, as it does for a source switched off
    /// in Manage Sources.
    private func deactivate() {
        loadGeneration += 1
        if let foregroundObserver {
            NotificationCenter.default.removeObserver(foregroundObserver)
            self.foregroundObserver = nil
        }
        entries = []
        autoAttemptedAt = [:]
        revision += 1
        NCSourceUpdateMonitor.sharedIfCreated?.suspend()
    }

    // MARK: Stored

    /// Reads the addresses kept, and the copy of each source held
    /// behind them. The addresses, switches and fetch dates are
    /// read here -- small, and the staleness check that follows
    /// needs the dates -- but each cached catalogue's JSON is read
    /// and decoded off the main actor: every source's whole
    /// catalogue decoded synchronously was a hitch wherever the
    /// store was first touched, the desktop's first frames
    /// included before the root view's deferral, and a visible
    /// stall a moment after them once it was deferred. Entries
    /// stand with no copy for the decode's moment (the page reads
    /// a source by its address until its copy lands, then the
    /// revision bump re-sorts it), and a copy a fetch landed
    /// meanwhile is never overwritten by the older cached one.
    private func loadStored() {
        let addresses = defaults.stringArray(forKey: Self.addressesKey) ?? []
        let disabled = Set(defaults.stringArray(forKey: Self.disabledKey) ?? [])
        entries = addresses.map { address in
            var entry = Entry(address: address)
            entry.isEnabled = !disabled.contains(address)
            entry.fetchedAt = defaults.object(forKey: Self.cacheKey(address) + "-at") as? Date
            return entry
        }
        guard !addresses.isEmpty else { return }
        loadGeneration += 1
        let generation = loadGeneration
        let storeDefaults = self.defaults
        // Cache keys computed here, on the main actor: the
        // detached decode below touches no `Self` at all.
        let cacheKeys = addresses.map { Self.cacheKey($0) }
        Task.detached(priority: .userInitiated) {
            var decoded: [String: AltStoreSource] = [:]
            for (address, cacheKey) in zip(addresses, cacheKeys) {
                if let data = storeDefaults.data(forKey: cacheKey),
                   let url = URL(string: address),
                   let source = try? AltStoreSourceLoader.decode(from: data, baseURL: url) {
                    decoded[address] = source
                }
            }
            await MainActor.run { [weak self] in
                guard let self, generation == self.loadGeneration,
                      Self.isBuiltInEnabled else { return }
                var landed = false
                for address in addresses {
                    guard let index = self.entries.firstIndex(where: { $0.address == address }),
                          self.entries[index].source == nil else { continue }
                    if let source = decoded[address] {
                        self.entries[index].source = source
                        landed = true
                    } else if self.entries[index].fetchedAt != nil {
                        // No copy decoded (none kept, or one that
                        // would not read): its fetch date does not
                        // stand over an empty entry, or the
                        // staleness check would leave the source
                        // empty until the date aged out. Cleared,
                        // it is stale and fetched below, as it was
                        // when the decode ran inline.
                        self.entries[index].fetchedAt = nil
                        landed = true
                    }
                }
                guard landed else { return }
                self.revision += 1
                Task { await self.refreshIfStale() }
                // The badge's first check may have run over the
                // still-empty catalogue; where the monitor already
                // stands it checks again over the copies just
                // landed. It is not created here.
                NCSourceUpdateMonitor.sharedIfCreated?.refresh()
            }
        }
    }

    private func storeAddresses() {
        defaults.set(entries.map(\.address), forKey: Self.addressesKey)
    }

    // MARK: Editing

    /// Adds a source by address and fetches it. Throws what went wrong so the
    /// add sheet can say so and stay open.
    func add(address rawAddress: String) async throws {
        // Off, the feature does not run, and the page that asks
        // this is gone with its icon; a call that still arrives
        // adds nothing.
        guard Self.isBuiltInEnabled else { return }
        // The switch may have come back on in this same breath --
        // a source link confirming over a switched-off App Sources
        // flips it and adds at once -- before the defaults observer
        // has run and loaded the catalogue. Adding onto the empty
        // entries deactivate() left would store the one new address
        // over every address kept, so the catalogue loads first,
        // here, where the need is known.
        if !builtInEnabled {
            builtInEnabled = true
            activate()
        }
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
            // Switched off while the fetch was out: the copy is
            // not taken, as in ``fetch(_:timeout:)``. The address
            // itself stands stored, so switching back on fetches
            // it with the rest of the stale catalogue.
            guard Self.isBuiltInEnabled else {
                update(normalized) { $0.isLoading = false }
                return
            }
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
        guard Self.isBuiltInEnabled else { return }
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
        guard Self.isBuiltInEnabled else { return }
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
        guard Self.isBuiltInEnabled else { return }
        await fetch(entries.filter(\.isEnabled).map(\.address), timeout: 30)
    }

    /// The automatic half: fetches only the enabled sources whose copy
    /// is past ``staleAfter`` (or was never fetched), at launch and on
    /// returning to the foreground. Nothing is scheduled and nothing
    /// runs in the background; a check that finds every copy fresh
    /// touches neither the network nor the disk.
    func refreshIfStale() async {
        guard Self.isBuiltInEnabled, !isAutoRefreshing else { return }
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
        guard Self.isBuiltInEnabled else { return }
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
                // The whole add-on switched off while its fetch
                // was out: the copy that lands is not taken and
                // nothing is announced, exactly as for one source
                // switched off below. Switching back on reloads
                // the catalogue and fetches what is stale then.
                guard Self.isBuiltInEnabled else {
                    update(address) { $0.isLoading = false }
                    continue
                }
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
        guard Self.isBuiltInEnabled else { return }
        revision += 1
        NCSourceUpdateMonitor.shared.refresh()
    }

    /// Every app of every source, the catalogue the page lists.
    /// Empty while the built-in add-on is off, when no catalogue
    /// is held at all.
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
