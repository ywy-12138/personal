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

@MainActor
final class NCDownloadLiveActivityCenter {
    static let shared = NCDownloadLiveActivityCenter()

    /// One job's activity and the last state sent to it, for throttling.
    private struct Entry {
        var activity: Activity<NCDownloadActivityAttributes>
        var lastSent: NCDownloadActivityAttributes.ContentState
        var lastSentAt: Date
        var cancellables: Set<AnyCancellable> = []
    }

    private var entries: [UUID: Entry] = [:]

    private init() {}

    /// Starts the activity for a job that is about to download, and follows
    /// its DownloadHelper from here. Does nothing when Live Activities are
    /// off for Ncontainer in Settings, or the system refuses (the download
    /// itself is never held up by its activity).
    func start(for job: NCDownloadJob) {
        guard entries[job.id] == nil,
              ActivityAuthorizationInfo().areActivitiesEnabled else {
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
            version: job.version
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
        } catch {
            // No activity (disabled, over the system's limit, ...): the
            // Home Screen pie and the source button still carry progress.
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
            isPaused: job.download.isPaused
        )
    }

    /// How long an update stays believable without another behind it.
    private static func staleDate() -> Date {
        Date().addingTimeInterval(10 * 60)
    }
}
