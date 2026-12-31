//
//  NCDownloadLiveActivityCenter.swift
//  LiveContainerSwiftUI
//
//  The Live Activity side of a source download: one activity per
//  NCDownloadJob, started when the job is enqueued, fed by the job's own
//  DownloadHelper, and ended when the job does. The queue
//  (AppLaunchCoordinator+DownloadQueue) owns the jobs and their phases;
//  this only mirrors them onto the Lock Screen and the Dynamic Island,
//  so a download keeps showing its progress while Ncontainer is in the
//  background or the phone is locked.
//
//  Updates are local (no push): they arrive while the app runs. The
//  background URLSession keeps downloading if the app is suspended, but
//  no progress reaches the activity until the app runs again, which is
//  what the stale date says -- iOS dims an activity whose state is stale
//  instead of presenting an old percentage as current.
//
//  Closing Ncontainer stops the download with it -- the jobs live only
//  in this process's memory and nothing restores them -- but the
//  activity is the system's and outlives the process, frozen at its
//  last percentage. A force-quit runs no code here to end it, so the
//  cleanup stands at the two moments code does run: the next launch
//  ends every activity this process does not own
//  (`endOrphanedActivities`, from AppDelegate), and a termination the
//  process is told about ends them all (`endAllActivities`). Between
//  the close and the next launch the stale date is all that speaks:
//  the island dims rather than presenting the frozen percentage as
//  current, until the launch sweep removes it outright.
//

import ActivityKit
import Combine
import Foundation
import UIKit

/// One switch for every Live Activity diagnostic line, under the
/// [LCDLive] prefix in LCNav.log: why an activity did not start
/// (switch off, request refused, icon fetch failed) is otherwise
/// invisible, and the download itself never reports it. Flip
/// `enabled` off -- or delete this enum and its call sites -- once
/// the island is proven on device.
enum LCDLiveLog {
    static let enabled = true
    static func log(_ message: String) {
        guard enabled else { return }
        LCNavLog("[LCDLive] %@", message)
    }
}

@MainActor
final class NCDownloadLiveActivityCenter {
    static let shared = NCDownloadLiveActivityCenter()

    /// One job's activity and the last state sent to it, for throttling.
    private struct Entry {
        var activity: Activity<NCDownloadActivityAttributes>
        var lastSent: NCDownloadActivityAttributes.ContentState
        var lastSentAt: Date
        var cancellables: Set<AnyCancellable> = []
        var iconReady = false
    }

    private var entries: [UUID: Entry] = [:]

    private init() {}

    /// Starts the activity for a job that is about to download, and follows
    /// its DownloadHelper from here. Does nothing when Live Activities are
    /// off for Ncontainer in Settings, or the system refuses (the download
    /// itself is never held up by its activity).
    func start(for job: NCDownloadJob) {
        guard entries[job.id] == nil else {
            LCDLiveLog.log("start skipped bundle=\(job.bundleID): activity already running")
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            LCDLiveLog.log("start refused bundle=\(job.bundleID): Live Activities off for Ncontainer in Settings")
            return
        }
        // An earlier run of this app may have left an activity for the same
        // bundle behind (killed mid-download); it describes a download that
        // no longer exists, so it ends before its replacement starts.
        for activity in Activity<NCDownloadActivityAttributes>.activities
        where activity.attributes.bundleID == job.bundleID {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }

        // The shared container the icon will live in, resolved
        // before anything is written or requested: the group name
        // in the entitlements is not the group name on device
        // (the installer appends the signing team), so the bare
        // constant this used to write to resolved to no container
        // and every icon silently fell back to the initial. The
        // resolved group is named in the attributes, which is the
        // only way the widget -- which cannot ask for the team --
        // opens the same container.
        let iconStore = job.iconURL == nil ? nil : Self.resolveIconStore()
        if job.iconURL != nil, iconStore == nil {
            LCDLiveLog.log("icon store bundle=\(job.bundleID): no entitled app group container")
        }
        // The Sources list has almost always decoded this app's icon
        // already (the row the person tapped drew it). Writing that
        // decoded image before the request means the island's first
        // frame already carries the app's own icon, instead of a
        // placeholder waiting on a second fetch and a state flip.
        let iconReady = iconStore.flatMap { store in
            job.iconURL.flatMap { NCSourceIconLoader.cachedImage(for: $0) }
                .map { Self.writeIcon($0, bundleID: job.bundleID, to: store) }
        } ?? false
        // The bundle id is the job's identity, never its display
        // name: a caller that has no name gets a generic label, not
        // "com.example.app" across the island.
        let displayName = job.name?.trimmingCharacters(in: .whitespacesAndNewlines)
        let attributes = NCDownloadActivityAttributes(
            appName: (displayName?.isEmpty == false) ? displayName! : "应用下载",
            bundleID: job.bundleID,
            version: job.version,
            iconFileName: iconStore == nil ? nil : NCDownloadIconStore.fileName(for: job.bundleID),
            iconGroupID: iconStore?.groupID
        )
        let state = contentState(for: job, iconReady: iconReady)
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Self.staleDate(), relevanceScore: 100),
                pushType: nil
            )
            var entry = Entry(activity: activity, lastSent: state, lastSentAt: Date())
            entry.iconReady = iconReady
            // DownloadHelper reports on the main queue; every change is a
            // candidate update, throttled in `send`.
            job.download.$downloadProgress
                .combineLatest(job.download.$isPaused)
                .sink { [weak self, weak job] _, _ in
                    // DownloadHelper reports on the main queue.
                    MainActor.assumeIsolated {
                        guard let self, let job else { return }
                        self.send(for: job)
                    }
                }
                .store(in: &entry.cancellables)
            entries[job.id] = entry
            LCDLiveLog.log("started bundle=\(job.bundleID) icon=\(job.iconURL == nil ? "none" : iconReady ? "cached" : "fetching") group=\(iconStore?.groupID ?? "none")")
            if let iconURL = job.iconURL, let iconStore, !iconReady {
                fetchIcon(iconURL, bundleID: job.bundleID, jobID: job.id, to: iconStore)
            }
        } catch {
            // No activity (disabled, over the system's limit, ...): the
            // Home Screen pie and the source button still carry progress.
            LCDLiveLog.log("start failed bundle=\(job.bundleID): \(error.localizedDescription)")
        }
    }

    /// The legacy (plist/itms manifest) install path has no queue job:
    /// it downloads through the coordinator's own DownloadHelper and
    /// installs in one await. It still gets an island -- a synthetic
    /// job stands in for the queue's, fed by that helper, and the
    /// caller ends it with the install's outcome. Returns the job id
    /// to end, or nil when the activity did not start.
    func startLegacy(bundleID: String, name: String?, version: String?,
                     iconURL: URL?, helper: DownloadHelper) -> UUID? {
        let job = NCDownloadJob(
            bundleID: bundleID, name: name, version: version,
            remoteURL: iconURL ?? URL(string: "about:blank")!,
            policy: .ask, isUpdate: false, iconURL: iconURL
        )
        // The synthetic job's own helper never downloads; mirror the
        // coordinator's helper into it so `contentState` and the
        // progress sink read the real numbers.
        helper.$downloadProgress
            .combineLatest(helper.$downloadedSize, helper.$totalSize, helper.$isPaused)
            .sink { [weak job] progress, downloaded, total, paused in
                MainActor.assumeIsolated {
                    guard let job else { return }
                    // Only where changed: combineLatest fires
                    // when any one value moves, and writing the
                    // other three back published them again to
                    // the activity's own sink each time.
                    if job.download.downloadProgress != progress {
                        job.download.downloadProgress = progress
                    }
                    if job.download.downloadedSize != downloaded {
                        job.download.downloadedSize = downloaded
                    }
                    if job.download.totalSize != total {
                        job.download.totalSize = total
                    }
                    if job.download.isPaused != paused {
                        job.download.isPaused = paused
                    }
                }
            }
            .store(in: &legacyCancellables)
        start(for: job)
        guard entries[job.id] != nil else { return nil }
        legacyJobs[job.id] = job
        LCDLiveLog.log("legacy start bundle=\(bundleID)")
        return job.id
    }

    /// Ends a legacy activity as installed or failed, from the
    /// install call's outcome.
    func endLegacy(_ jobID: UUID?, installed: Bool) {
        guard let jobID, let job = legacyJobs.removeValue(forKey: jobID) else { return }
        job.phase = installed ? .done : .failed
        end(for: job)
        if legacyJobs.isEmpty { legacyCancellables.removeAll() }
        LCDLiveLog.log("legacy end bundle=\(job.bundleID) installed=\(installed)")
    }

    private var legacyJobs: [UUID: NCDownloadJob] = [:]
    private var legacyCancellables: Set<AnyCancellable> = []

    /// Fetches the source's icon into the shared container the widget
    /// reads, then flips `iconReady` so the island redraws with it.
    /// Goes through `NCSourceIconLoader` -- the loader the Sources
    /// rows draw with -- so the fetch is status-checked and the
    /// picture decoded before anything is written; only a fetch
    /// that keeps failing leaves the initial standing in.
    private func fetchIcon(_ iconURL: URL, bundleID: String, jobID: UUID,
                           to store: IconStore) {
        Task { @MainActor [weak self] in
            // A single failed fetch used to leave the initial
            // standing for the whole download: the row had drawn
            // the icon from the same loader, so one transient
            // failure (the network busy with the IPA itself) was
            // enough. The loader keeps no negative cache, so
            // asking again is a real second attempt; a few tries
            // spread over the download's first seconds, then the
            // initial stands as the honest fallback.
            for attempt in 1...3 {
                if attempt > 1 {
                    try? await Task.sleep(for: .seconds(attempt == 2 ? 2 : 5))
                }
                guard let self, self.entries[jobID] != nil else { return }
                guard let image = await NCSourceIconLoader.image(for: iconURL) else {
                    LCDLiveLog.log("icon fetch failed bundle=\(bundleID) attempt=\(attempt): loader returned no image")
                    continue
                }
                guard Self.writeIcon(image, bundleID: bundleID, to: store) else { return }
                guard var entry = self.entries[jobID] else { return }
                entry.iconReady = true
                var state = entry.lastSent
                state.iconReady = true
                entry.lastSent = state
                entry.lastSentAt = Date()
                self.entries[jobID] = entry
                let activity = entry.activity
                await activity.update(ActivityContent(
                    state: state, staleDate: Self.staleDate(), relevanceScore: 100))
                LCDLiveLog.log("icon ready bundle=\(bundleID)")
                return
            }
        }
    }

    /// The shared container an icon is written to, with the group
    /// name that opened it -- the name travels in the attributes
    /// so the widget opens the same container.
    private struct IconStore {
        let groupID: String
        let container: URL
    }

    /// The first app group this process is actually entitled to
    /// that can hold the icon, in the order the signature spells
    /// them: Ncontainer's own group with the signing team the
    /// installer appended, the bare group (a build signed as-is,
    /// e.g. from Xcode), then the group `LCSharedUtils` settled
    /// on for everything else shared with the extensions (the
    /// store group, when that is the one the installer granted).
    /// A candidate the signature does not carry resolves to no
    /// container, which is the probe -- the same test
    /// `LCSharedUtils.appGroupID` makes for the store groups.
    private static func resolveIconStore() -> IconStore? {
        var candidates: [String] = []
        if let team = LCSharedUtils.teamIdentifier(), !team.isEmpty {
            candidates.append("\(NCDownloadIconStore.baseGroupID).\(team)")
        }
        candidates.append(NCDownloadIconStore.baseGroupID)
        if let shared = LCSharedUtils.appGroupID(),
           shared != "Unknown", !candidates.contains(shared) {
            candidates.append(shared)
        }
        for groupID in candidates {
            if let container = FileManager.default
                .containerURL(forSecurityApplicationGroupIdentifier: groupID) {
                return IconStore(groupID: groupID, container: container)
            }
        }
        return nil
    }

    /// Writes the app's icon as a real PNG in the resolved app
    /// group's `DownloadIcons` folder, where the widget reads it.
    /// No file protection: it is the source's public icon, and
    /// the Lock Screen widget must be able to read it before
    /// first unlock.
    private static func writeIcon(_ image: UIImage, bundleID: String,
                                  to store: IconStore) -> Bool {
        guard let data = image.pngData() else {
            LCDLiveLog.log("icon write bundle=\(bundleID): no PNG data")
            return false
        }
        do {
            let folder = store.container.appending(
                path: NCDownloadIconStore.folderName, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(
                to: folder.appending(path: NCDownloadIconStore.fileName(for: bundleID)),
                options: [.atomic, .noFileProtection])
            return true
        } catch {
            LCDLiveLog.log("icon write failed bundle=\(bundleID): \(error.localizedDescription)")
            return false
        }
    }

    /// Sends the job's current phase and progress, unless the last update
    /// said nearly the same thing a moment ago. Download callbacks arrive
    /// far faster than the system will redraw an activity, and burning the
    /// update budget on 0.1% steps would starve the updates that matter.
    func send(for job: NCDownloadJob) {
        guard var entry = entries[job.id] else { return }
        let state = contentState(for: job)
        let now = Date()
        let phaseChanged = state.phase != entry.lastSent.phase
            || state.isPaused != entry.lastSent.isPaused
            || state.iconReady != entry.lastSent.iconReady
        let moved = abs(state.progress - entry.lastSent.progress) >= 0.01
        let waited = now.timeIntervalSince(entry.lastSentAt) >= 2
        guard phaseChanged || moved || waited else { return }
        entry.lastSent = state
        entry.lastSentAt = now
        entries[job.id] = entry
        let activity = entry.activity
        let jobID = job.id
        Task {
            // Updates land in no promised order: one built before
            // the icon fetch finished must not land after the
            // fetch's own update and put the initial back. The
            // icon, once ready, stays ready, so the state is
            // re-checked against the entry as it stands now.
            var state = state
            if entries[jobID]?.iconReady == true {
                state.iconReady = true
            }
            await activity.update(ActivityContent(
                state: state,
                staleDate: Self.staleDate(),
                relevanceScore: state.phase == .downloading ? 100 : 50
            ))
        }
    }

    /// Ends the job's activity with its final state. A finished install
    /// lingers a few seconds so the Lock Screen says it landed; a failure
    /// lingers a little longer; a cancellation the person asked for goes
    /// at once.
    /// - Parameter phase: the final phase to show, when it is not the job's
    ///   own -- a declined replace prompt ends the job as `.done` in the
    ///   queue (its slot is released) but nothing was installed.
    func end(for job: NCDownloadJob,
             as phase: NCDownloadActivityAttributes.ContentState.Phase? = nil) {
        guard let entry = entries.removeValue(forKey: job.id) else { return }
        var state = contentState(for: job)
        if let phase {
            state.phase = phase
        }
        let dismissal: ActivityUIDismissalPolicy = switch state.phase {
        case .done: .after(Date().addingTimeInterval(4))
        case .failed: .after(Date().addingTimeInterval(8))
        default: .immediate
        }
        let activity = entry.activity
        Task {
            await activity.end(
                ActivityContent(state: state, staleDate: nil),
                dismissalPolicy: dismissal
            )
        }
    }

    /// Ends every download activity this process does not own, at
    /// once, with its icon file. Called once at launch, when
    /// `entries` is empty and every activity the system still
    /// holds is a leftover: the download it described stopped
    /// when the previous process closed, and no job here will
    /// ever feed or end it, so without this it sat on the island
    /// at its last percentage until the system reaped it hours
    /// later -- the same-bundle sweep in `start` only ever
    /// reached it if that one app was downloaded again. An
    /// activity this process does own is never touched, so the
    /// sweep is also safe to call again later.
    func endOrphanedActivities() {
        let owned = Set(entries.values.map { $0.activity.id })
        let orphans = Activity<NCDownloadActivityAttributes>.activities
            .filter { !owned.contains($0.id) }
        guard !orphans.isEmpty else { return }
        for activity in orphans {
            LCDLiveLog.log("orphan end bundle=\(activity.attributes.bundleID): download stopped with the previous process")
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
                self.removeIcon(for: activity.attributes)
            }
        }
    }

    /// Ends every download activity now, owned or not, as this
    /// process terminates: the jobs stop with it, so no activity
    /// may keep presenting their progress as current. A
    /// force-quit from the app switcher never reaches this --
    /// the launch sweep above is that case's cleanup -- but a
    /// termination the process is told about leaves nothing
    /// behind for the island to freeze on.
    func endAllActivities() {
        entries.removeAll()
        legacyJobs.removeAll()
        legacyCancellables.removeAll()
        for activity in Activity<NCDownloadActivityAttributes>.activities {
            LCDLiveLog.log("terminate end bundle=\(activity.attributes.bundleID)")
            Task {
                await activity.end(nil, dismissalPolicy: .immediate)
                self.removeIcon(for: activity.attributes)
            }
        }
    }

    /// Removes an ended activity's icon from the shared
    /// container, so a cleaned-up download leaves no file
    /// behind either. Only ever called once the activity is
    /// dismissed for good: a finished install's card lingers a
    /// few seconds on its icon (`end`), and that icon stays.
    /// A new download of the same app may already have written
    /// its icon to the same file while the old activity was
    /// ending; that file is the live activity's now and stays.
    private func removeIcon(for attributes: NCDownloadActivityAttributes) {
        guard !entries.values.contains(where: {
                  $0.activity.attributes.bundleID == attributes.bundleID
              }),
              let fileName = attributes.iconFileName,
              let groupID = attributes.iconGroupID,
              let url = NCDownloadIconStore.iconURL(groupID: groupID, fileName: fileName)
        else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private func contentState(for job: NCDownloadJob,
                              iconReady: Bool? = nil) -> NCDownloadActivityAttributes.ContentState {
        let phase: NCDownloadActivityAttributes.ContentState.Phase = switch job.phase {
        case .downloading: .downloading
        case .waiting: .waiting
        case .installing: .installing
        case .done: .done
        case .failed: .failed
        case .cancelled: .cancelled
        }
        let progress: Double = switch job.phase {
        case .downloading: Double(job.download.downloadProgress)
        case .waiting, .installing, .done: 1
        case .failed, .cancelled: Double(job.download.downloadProgress)
        }
        return .init(
            phase: phase,
            progress: min(max(progress, 0), 1),
            downloadedBytes: job.download.downloadedSize,
            totalBytes: job.download.totalSize,
            isPaused: job.download.isPaused,
            iconReady: iconReady ?? entries[job.id]?.iconReady ?? false
        )
    }

    /// How long an update stays believable without another behind it.
    private static func staleDate() -> Date {
        Date().addingTimeInterval(10 * 60)
    }
}
