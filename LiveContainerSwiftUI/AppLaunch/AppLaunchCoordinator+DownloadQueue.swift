//
//  AppLaunchCoordinator+DownloadQueue.swift
//  LiveContainerSwiftUI
//
//  Parallel source downloads with a serial install pump.
//
//  Each enqueued app gets its own DownloadHelper, so several IPAs download at
//  once and the Home Screen draws one pie per job. Downloading never flips the
//  global `isInstalling` flag: delete/remove dialogs, icon menus and prompt
//  presentation behave exactly as when no install is running. Once a download
//  finishes it becomes `.waiting`; a single pump then runs the proven
//  `installIpaFile` critical section one app at a time, setting the same global
//  install state the single-install flow used.
//

import Foundation
import Observation

/// One source app's download → wait → install lifecycle.
@MainActor
@Observable
final class NCDownloadJob: Identifiable {
    enum Phase: Equatable {
        case downloading
        /// IPA is on disk; waiting for the serial install turn.
        case waiting
        /// Unpacking/signing/replacing through `installIpaFile`.
        case installing
        case done
        case failed
        case cancelled
    }

    let id = UUID()
    let bundleID: String
    let name: String?
    let version: String?
    let remoteURL: URL
    let policy: AppInstallPolicy
    /// Whether an app with this bundle id already exists on the Home Screen:
    /// updates draw their pie over the existing icon, new apps take a slot.
    let isUpdate: Bool
    /// The source's own icon for the app, so a new app's Home Screen
    /// place shows what is coming under the pie instead of a blank tile.
    /// Nil (a source without one) keeps the plain tile.
    let iconURL: URL?

    let download = DownloadHelper()
    var phase: Phase = .downloading
    var errorMessage: String?
    /// When its download finished: the pump installs the earliest first, so a
    /// small IPA that lands quickly is not stuck behind a slow one.
    var readyAt: Date?
    /// Enqueue order, to keep still-downloading pies stable.
    let order: Int
    private static var nextOrder = 0

    /// Local IPA while downloading/waiting; removed when the job ends.
    var localIPA: URL?
    let folder: URL

    init(bundleID: String, name: String?, version: String?, remoteURL: URL,
         policy: AppInstallPolicy, isUpdate: Bool, iconURL: URL? = nil) {
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.remoteURL = remoteURL
        self.policy = policy
        self.isUpdate = isUpdate
        self.iconURL = iconURL
        self.order = Self.nextOrder
        Self.nextOrder += 1
        self.folder = FileManager.default.temporaryDirectory
            .appending(path: "Downloads/NCQueue-\(UUID().uuidString)", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    /// Still represented by a Home Screen pie / source button.
    var isActive: Bool {
        switch phase {
        case .downloading, .waiting, .installing: true
        case .done, .failed, .cancelled: false
        }
    }

    func cleanupFiles() {
        let folder = self.folder
        Task.detached(priority: .utility) {
            try? FileManager().removeItem(at: folder)
        }
    }
}

extension AppLaunchCoordinator {
    /// The active job for a bundle id, from any phase.
    func downloadJob(for bundleID: String) -> NCDownloadJob? {
        downloadJobs.first { $0.bundleID == bundleID && $0.isActive }
    }

    /// Jobs that take a Home Screen slot, in a stable enqueue order: each one
    /// keeps the place it was given while downloading, and its icon lands in
    /// that same place when it installs. Which one installs first is decided
    /// separately, by which download finished first.
    func queuedSlotJobs() -> [NCDownloadJob] {
        downloadJobs
            .filter { !$0.isUpdate && $0.isActive }
            .sorted { $0.order < $1.order }
    }

    /// Enqueues a source download. Several may run concurrently; installs are
    /// drained serially. Non-IPA manifests / plist links fall back to the
    /// original single-install entry point.
    @discardableResult
    func enqueueSourceInstall(
        bundleID: String,
        name: String?,
        version: String?,
        address: String,
        iconURL: URL? = nil,
        policy requestedPolicy: AppInstallPolicy? = nil
    ) async -> Bool {
        // The built-in App Sources add-on off means the feature
        // does not run: no source download starts, by the queue
        // or by the legacy path below, whoever asked. Installs
        // that are not a source's -- a typed link, a picked IPA
        // -- are not this entry point and are untouched.
        guard NCSourceStore.isBuiltInEnabled else { return false }
        // A plist/itms manifest is resolved by the legacy installer rather
        // than downloading its outer URL -- but it is still a source
        // download, so it gets the same Live Activity: a synthetic job
        // fed by the coordinator's helper, ended with the outcome. The
        // legacy installer reports failure only through `errorMessage`,
        // so a changed message is the failure signal.
        let lower = address.lowercased()
        guard let url = URL(string: address),
              (url.scheme == "http" || url.scheme == "https"),
              !lower.hasSuffix(".plist") else {
            let legacyID = NCDownloadLiveActivityCenter.shared.startLegacy(
                bundleID: bundleID, name: name, version: version,
                iconURL: iconURL, helper: downloadHelper)
            let errorBefore = errorMessage
            await install(fromAddress: address, showsDownloadCard: false,
                          policy: requestedPolicy ?? .ask)
            NCDownloadLiveActivityCenter.shared.endLegacy(
                legacyID, installed: errorMessage == errorBefore)
            return true
        }

        // One active job per bundle id; repeated taps don't stack downloads.
        if downloadJob(for: bundleID) != nil { return false }

        let installed = DataManager.shared.model.apps
            .contains { $0.bundleIdentifier == bundleID }
        let policy = requestedPolicy
            ?? (installed ? .sourceUpdate(bundleIdentifier: bundleID) : .ask)

        let job = NCDownloadJob(
            bundleID: bundleID,
            name: name,
            version: version,
            remoteURL: url,
            policy: policy,
            isUpdate: installed,
            iconURL: iconURL
        )
        downloadJobs.append(job)
        // The Lock Screen / Dynamic Island activity for this download; it
        // follows the job from here and ends with it (finishCancelled,
        // failJob and the pump's endings below).
        NCDownloadLiveActivityCenter.shared.start(for: job)
        startDownload(job)
        return true
    }

    private func startDownload(_ job: NCDownloadJob) {
        let fileName: String
        let last = job.remoteURL.lastPathComponent
        if last.lowercased().hasSuffix(".ipa") {
            fileName = last
        } else {
            fileName = "\(job.bundleID).ipa"
        }
        let target = job.folder.appending(path: fileName)
        job.localIPA = target

        Task { @MainActor in
            do {
                try await job.download.download(
                    url: job.remoteURL, to: target, showsCard: false
                )
                if job.download.cancelled || job.phase == .cancelled {
                    finishCancelled(job)
                    return
                }
                job.localIPA = target

                guard job.phase != .cancelled else { finishCancelled(job); return }
                job.readyAt = Date()
                job.phase = .waiting
                NCDownloadLiveActivityCenter.shared.send(for: job)
                pumpInstalls()
            } catch is CancellationError {
                finishCancelled(job)
            } catch {
                if job.download.cancelled {
                    finishCancelled(job)
                } else {
                    failJob(job, error)
                }
            }
        }
    }

    /// Cancels a downloading or queued (not yet signing) job.
    func cancelJob(_ bundleID: String) {
        guard let job = downloadJob(for: bundleID) else { return }
        switch job.phase {
        case .downloading:
            job.phase = .cancelled
            job.download.cancel()
            finishCancelled(job)
        case .waiting:
            job.phase = .cancelled
            finishCancelled(job)
        default:
            // Signing/replacement already underway runs to its end, matching
            // the previous single-install behaviour.
            break
        }
    }

    /// Cancels every source download still downloading or
    /// waiting for its install turn, as the built-in App
    /// Sources add-on switching off asks: the feature stops
    /// where it stands. One already signing runs to its end,
    /// as ``cancelJob(_:)`` has it -- unpacking and replacing
    /// are not the download, and stopping there would leave
    /// the app half-replaced.
    func cancelSourceDownloads() {
        for bundleID in downloadJobs.filter(\.isActive).map(\.bundleID) {
            cancelJob(bundleID)
        }
    }

    /// Drops queued source downloads/waits for an app that was just installed
    /// from an IPA (or another path). Without this the Home pie was replaced
    /// by the real icon while the Sources card kept showing its old download
    /// ring because the active job still matched the bundle id.
    func cancelJobsReplacedByInstall(bundleID: String, excluding reservedJobID: UUID?) {
        let matches = downloadJobs.filter {
            $0.id != reservedJobID && $0.isActive && $0.bundleID == bundleID
        }
        for job in matches {
            switch job.phase {
            case .downloading:
                job.phase = .cancelled
                job.download.cancel()
                job.cleanupFiles()
            case .waiting:
                job.phase = .cancelled
                job.cleanupFiles()
            default:
                continue
            }
            NCDownloadLiveActivityCenter.shared.end(for: job)
            downloadJobs.removeAll { $0.id == job.id }
        }
    }

    private func finishCancelled(_ job: NCDownloadJob) {
        job.phase = .cancelled
        NCDownloadLiveActivityCenter.shared.end(for: job)
        job.cleanupFiles()
        removeJobAfterDelay(job)
    }

    private func failJob(_ job: NCDownloadJob, _ error: Error) {
        job.phase = .failed
        NCDownloadLiveActivityCenter.shared.end(for: job)
        job.errorMessage = error.localizedDescription
        job.cleanupFiles()
        // Surface through the same message presenter the single-install flow used.
        errorMessage = error.localizedDescription
        removeJobAfterDelay(job, seconds: 3)
    }

    private func removeJobAfterDelay(_ job: NCDownloadJob, seconds: Double = 0.4) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            downloadJobs.removeAll { $0.id == job.id }
        }
    }

    // MARK: - Serial install pump

    /// Waits until something the pump decides on changes: a job added
    /// or removed, or any job's phase. Observation reports the change
    /// as it is made, on the main actor where every phase is set, so
    /// by the time the pump looks again the new state stands whole.
    /// A slow timeout rides along as a backstop: should a wakeup ever
    /// be missed, the pump still re-checks within seconds instead of
    /// stalling a finished download for good -- the old 250ms poll's
    /// guarantee, at a twentieth of its wakeups in the worst case and
    /// none at all while nothing changes.
    private func waitForDownloadChange() async {
        final class ResumeOnce: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<Void, Never>?

            func store(_ continuation: CheckedContinuation<Void, Never>) {
                lock.lock()
                self.continuation = continuation
                lock.unlock()
            }

            func resume() {
                lock.lock()
                let continuation = self.continuation
                self.continuation = nil
                lock.unlock()
                continuation?.resume()
            }
        }
        let gate = ResumeOnce()
        let timeout = Task {
            try? await Task.sleep(for: .seconds(5))
            gate.resume()
        }
        await withCheckedContinuation { continuation in
            gate.store(continuation)
            withObservationTracking {
                _ = downloadJobs.count
                for job in downloadJobs {
                    _ = job.phase
                }
            } onChange: {
                gate.resume()
            }
        }
        timeout.cancel()
    }

    private func pumpInstalls() {
        guard installPumpTask == nil else { return }
        installPumpTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.installPumpTask = nil }

            // Install in download-completion order: whichever IPA finishes
            // first signs first, regardless of when it was enqueued. Only one
            // job signs at a time.
            while true {
                let active = self.downloadJobs.filter { $0.isActive }
                guard !active.isEmpty else { break }

                // Earliest finished download wins the next turn.
                let waiting = active.filter { $0.phase == .waiting }
                guard let job = waiting.min(by: {
                    ($0.readyAt ?? .distantFuture) < ($1.readyAt ?? .distantFuture)
                }) else {
                    // Everything left is still downloading (or already
                    // signing): wait until a job's phase moves or the
                    // queue itself changes, rather than waking four
                    // times a second to ask.
                    await self.waitForDownloadChange()
                    continue
                }

                // Share the single install critical section with file imports
                // and other entry points.
                await self.waitForInstallTurn()
                // Switched off while this download waited its
                // turn, and the cancellation somehow not landed:
                // it does not install from a feature that is off.
                if !NCSourceStore.isBuiltInEnabled, job.phase == .waiting {
                    job.phase = .cancelled
                }
                if job.phase == .cancelled {
                    NCDownloadLiveActivityCenter.shared.end(for: job)
                    job.cleanupFiles()
                    self.downloadJobs.removeAll { $0.id == job.id }
                    continue
                }
                guard let ipa = job.localIPA else {
                    failJob(job, "lc.appList.urlFileIsNotIpaError".loc)
                    continue
                }

                job.phase = .installing
                NCDownloadLiveActivityCenter.shared.send(for: job)
                self.isInstalling = true
                self.activeSourceBundleID = job.bundleID
                self.installProgress = 0

                do {
                    let outcome = try await self.installIpaFile(ipa, policy: job.policy, reservingJobID: job.id, reservationOrder: job.order)
                    switch outcome {
                    case .cancelled:
                        // The person declined a replace/update prompt (or failed
                        // Face ID): no icon is coming, so do not hold its slot.
                        // The activity ends as cancelled even though the job
                        // itself finishes as .done below: nothing installed.
                        NCDownloadLiveActivityCenter.shared.end(for: job, as: .cancelled)
                        break
                    case .added(let app), .replaced(let app):
                        // Keep the reservation alive past this job's removal,
                        // until the Home Screen replaces the blank with the
                        // installed icon. Remember the exact home key now: the
                        // source bundle id can differ from the built app's.
                        let bundleID = app.bundleIdentifier ?? job.bundleID
                        self.pendingLanding[job.id] = Landing(
                            bundleID: bundleID,
                            homeKey: app.homeKey,
                            order: job.order
                        )
                        let landingID = job.id
                        Task { [weak self] in
                            try? await Task.sleep(for: .seconds(20))
                            self?.pendingLanding[landingID] = nil
                        }
                        if NCDownloadedPackages.savesPackages {
                            NCDownloadedPackages.save(
                                copyOf: ipa,
                                sourceURL: job.remoteURL,
                                appName: app.displayName ?? job.name,
                                bundleID: bundleID,
                                version: app.version ?? job.version
                            )
                        }
                    }
                    job.phase = .done
                    NCDownloadLiveActivityCenter.shared.end(for: job)
                    job.cleanupFiles()
                    self.removeJobAfterDelay(job, seconds: 1.2)
                } catch is CancellationError {
                    job.phase = .cancelled
                    NCDownloadLiveActivityCenter.shared.end(for: job)
                    job.cleanupFiles()
                    self.removeJobAfterDelay(job)
                } catch {
                    self.failJob(job, error)
                }

                self.isInstalling = false
                if self.activeSourceBundleID == job.bundleID {
                    self.activeSourceBundleID = nil
                }
                self.installProgress = 0
            }
        }
    }
}
