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

import ActivityKit
import Combine
import Foundation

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

        let attributes = NCDownloadActivityAttributes(
            appName: job.name ?? job.bundleID,
            bundleID: job.bundleID,
            version: job.version,
            iconFileName: job.iconURL == nil ? nil : Self.iconFileName(for: job.bundleID)
        )
        let state = contentState(for: job)
        do {
            let activity = try Activity.request(
                attributes: attributes,
                content: ActivityContent(state: state, staleDate: Self.staleDate(), relevanceScore: 100),
                pushType: nil
            )
            var entry = Entry(activity: activity, lastSent: state, lastSentAt: Date())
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
            LCDLiveLog.log("started bundle=\(job.bundleID) icon=\(job.iconURL == nil ? "none" : "fetching")")
            if let iconURL = job.iconURL {
                fetchIcon(iconURL, bundleID: job.bundleID, jobID: job.id)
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
                    job.download.downloadProgress = progress
                    job.download.downloadedSize = downloaded
                    job.download.totalSize = total
                    job.download.isPaused = paused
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
    /// A failed fetch leaves the phase symbol standing in.
    private func fetchIcon(_ iconURL: URL, bundleID: String, jobID: UUID) {
        Task { @MainActor [weak self] in
            do {
                let (data, _) = try await URLSession.shared.data(from: iconURL)
                guard let container = FileManager.default.containerURL(
                    forSecurityApplicationGroupIdentifier: "group.com.kdt.ncontainer.shared")
                else {
                    LCDLiveLog.log("icon fetch bundle=\(bundleID): no app group container")
                    return
                }
                let folder = container.appending(path: "DownloadIcons", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try data.write(to: folder.appending(path: Self.iconFileName(for: bundleID)))
                guard let self, var entry = self.entries[jobID] else { return }
                entry.iconReady = true
                self.entries[jobID] = entry
                var state = entry.lastSent
                state.iconReady = true
                entry.lastSent = state
                self.entries[jobID] = entry
                let activity = entry.activity
                await activity.update(ActivityContent(
                    state: state, staleDate: Self.staleDate(), relevanceScore: 100))
                LCDLiveLog.log("icon ready bundle=\(bundleID) bytes=\(data.count)")
            } catch {
                LCDLiveLog.log("icon fetch failed bundle=\(bundleID): \(error.localizedDescription)")
            }
        }
    }

    private static func iconFileName(for bundleID: String) -> String {
        bundleID.replacingOccurrences(of: "/", with: "_") + ".png"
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
        Task {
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

    private func contentState(for job: NCDownloadJob) -> NCDownloadActivityAttributes.ContentState {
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
            iconReady: entries[job.id]?.iconReady ?? false
        )
    }

    /// How long an update stays believable without another behind it.
    private static func staleDate() -> Date {
        Date().addingTimeInterval(10 * 60)
    }
}
