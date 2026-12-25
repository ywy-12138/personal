//
//  PendingInstallQueue.swift
//  LiveContainerSwiftUI
//

import Combine
import Foundation

/// The apps on their way in that mustn't be lost: install links that
/// arrive while another app installs, and IPAs sent while apps it took are
/// still coming in.
///
/// An install link starts downloading the moment it arrives: a one-time
/// local link only answers for about a minute. Apps then install one at a
/// time, as every install does, each through AppLaunchCoordinator.
///
/// The apps outlast the app closing: PendingInstallStore keeps their IPAs
/// and writes them down whenever one changes, and the next launch brings
/// back the ones still to install.
@MainActor
@Observable
final class PendingInstallQueue {
    /// The apps, in the order they arrived.
    private(set) var items: [PendingInstall] = []
    /// Whether installs wait. Downloads never wait.
    private(set) var holdsInstalls: Bool

    /// Whether a failure shows as an alert, as it does while no list shows
    /// it.
    @ObservationIgnored private var reportsFailures: Bool
    /// Whether one of the apps is installing.
    @ObservationIgnored private var isInstalling = false
    @ObservationIgnored private let coordinator: AppLaunchCoordinator

    /// Brings back the apps that were still on their way in when the app
    /// last closed. Downloads that hadn't finished start again; the rest
    /// install now, or once installs are let go.
    /// - Parameter holdsForOnboarding: Whether installs wait from the
    ///   start.
    init(coordinator: AppLaunchCoordinator, holdsForOnboarding: Bool) {
        self.coordinator = coordinator
        holdsInstalls = holdsForOnboarding
        reportsFailures = !holdsForOnboarding
        items = PendingInstallStore.restore()
        for item in items where item.state == .downloading {
            switch item.source {
            case .link(let url):
                Task {
                    await download(item, from: url)
                }
            case .openedFile, .pickedFile:
                break
            }
        }
        installNext()
    }

    /// Whether any app is still on its way in.
    var hasUnfinishedItems: Bool {
        items.contains { !$0.state.isFinished }
    }

    /// The names of the apps that were installed.
    var installedNames: [String] {
        items.filter { $0.state == .installed }.map(\.name)
    }

    /// How many apps were installed, which goes up by one with each.
    var installedCount: Int {
        items.count(where: { $0.state == .installed })
    }

    // MARK: Receiving

    /// Takes the IPA an install link points at: a web address, which starts
    /// downloading now, or a file opened with the app. Returns false for
    /// any other kind of link, which AppLaunchCoordinator handles as usual.
    func receive(address: String) -> Bool {
        guard let url = URL(string: address) else {
            return false
        }
        if url.isFileURL {
            add(PendingInstall(source: .openedFile(url), bookmark: Self.bookmark(forOpenedFile: url)))
            return true
        }
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? "") else {
            return false
        }
        let item = PendingInstall(source: .link(url))
        add(item)
        Task {
            await download(item, from: url)
        }
        return true
    }

    /// Takes an IPA picked in Files, which Files copied for zContainer.
    func add(pickedFile url: URL) {
        let id = UUID()
        // Files copies into the temporary folder, which iOS may empty while
        // zContainer is closed, so the copy moves in beside the downloads.
        let file = (try? PendingInstallStore.moveIn(url, for: id)) ?? url
        add(PendingInstall(id: id, source: .pickedFile(file)))
    }

    private func add(_ item: PendingInstall) {
        // While failures are reported as alerts, no list shows the apps
        // that are done coming in, so they're let go.
        if reportsFailures {
            items.removeAll { $0.state.isFinished }
        }
        items.append(item)
        saveItems()
        installNext()
    }

    /// A bookmark that finds an opened IPA again if zContainer closes before
    /// it's installed, and that installing it reads it through. One shared
    /// to zContainer may be reachable only through the share extension's
    /// bookmark, when it names this file, which the item keeps its own copy
    /// of, since the next file shared replaces it.
    private static func bookmark(forOpenedFile url: URL) -> Data? {
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if isAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        if FileManager.default.isReadableFile(atPath: url.path), let bookmark = LCUtils.bookmark(for: url) {
            return bookmark
        }
        return InstallLinkPolicy.sharedFileBookmark(for: url)?.bookmark
    }

    /// Where an opened IPA can be read: where it is, when zContainer can
    /// read it there, as it can a file in the Inbox, or else where its own
    /// security-scoped bookmark finds it, rather than the share extension's,
    /// which names only the file shared last.
    private static func reachableFile(_ file: URL, bookmark: Data?) -> URL {
        guard !FileManager.default.isReadableFile(atPath: file.path), let bookmark else {
            return file
        }
        return (try? LCUtils.resolveSecurityScopedBookmark(bookmark)) ?? file
    }

    // MARK: Holding

    /// Makes installs wait, and keeps failures for the list. Apps that
    /// finished coming in aren't listed again.
    func holdForOnboarding() {
        holdsInstalls = true
        reportsFailures = false
        items.removeAll { $0.state.isFinished }
    }

    /// Lets the apps install.
    func startInstalling() {
        holdsInstalls = false
        installNext()
    }

    /// Lets the apps still coming in carry on, with failures shown as
    /// alerts from now on.
    func onboardingDidClose() {
        reportsFailures = true
        startInstalling()
    }

    // MARK: Downloading

    /// Downloads a link's IPA into the app's own folder, the way installing
    /// from a link always does, with the progress on the app's row.
    private func download(_ item: PendingInstall, from url: URL) async {
        let downloader = DownloadHelper()
        // DownloadHelper reports its progress on the main queue.
        let progress = downloader.$downloadProgress.sink { [weak item] fraction in
            MainActor.assumeIsolated {
                item?.downloadProgressed(Double(fraction))
            }
        }
        defer { progress.cancel() }

        do {
            let folder = try PendingInstallStore.makeFolder(for: item.id)
            let destination = folder.appending(path: PendingInstallSource.downloadName(for: url), directoryHint: .notDirectory)
            try await downloader.download(url: url, to: destination)
            item.downloaded(to: destination)
            saveItems()
        } catch {
            PendingInstallStore.removeFolder(for: item.id)
            fail(item, because: "zc.install.downloadFailed %@".localizeWithFormat(error.localizedDescription))
        }
        installNext()
    }

    // MARK: Installing

    /// Installs the first app that's ready, unless installs wait or one is
    /// installing, then the next, until none is ready.
    private func installNext() {
        guard !holdsInstalls, !isInstalling,
              let item = items.first(where: { $0.state == .waiting }) else {
            return
        }
        isInstalling = true
        Task {
            await install(item)
            isInstalling = false
            installNext()
        }
    }

    /// Installs an app once AppLaunchCoordinator is free, as it may not
    /// be, since it installs one app at a time.
    private func install(_ item: PendingInstall) async {
        guard let storedFile = item.file else {
            item.finishInstalling(adding: nil)
            saveItems()
            return
        }
        await coordinator.waitForInstallTurn()
        // Installs may have been held again while this app waited for its
        // turn.
        guard !holdsInstalls, isQueued(item) else {
            return
        }
        item.startInstalling()
        saveItems()

        // An opened IPA may lie outside zContainer, as one shared to it does,
        // and only opens with access granted. It's found through its own
        // bookmark, since the share extension's names only the file shared last.
        let file = item.source.isOwnCopy ? storedFile : Self.reachableFile(storedFile, bookmark: item.bookmark)
        let isAccessing = !item.source.isOwnCopy && file.startAccessingSecurityScopedResource()
        do {
            let outcome = try await coordinator.installReceivedIPA(
                at: file,
                isOwnCopy: item.source.isOwnCopy,
                policy: .ask
            )
            item.finishInstalling(adding: outcome.app)
            saveItems()
        } catch {
            fail(item, because: error.localizedDescription)
        }
        if isAccessing {
            file.stopAccessingSecurityScopedResource()
        }
        // Only once the app no longer counts as on its way in, so the next
        // launch can't find it written down without its IPA.
        removeCopy(of: item, at: file)
    }

    /// Deletes the app's own copy of an IPA once it's done with: a
    /// download's whole folder, or the copy Files made.
    private func removeCopy(of item: PendingInstall, at file: URL) {
        switch item.source {
        case .link, .pickedFile:
            try? FileManager.default.removeItem(at: file)
            PendingInstallStore.removeFolder(for: item.id)
        case .openedFile:
            break
        }
    }

    /// Marks an app as failed, and says so in an alert when no list shows it.
    private func fail(_ item: PendingInstall, because reason: String) {
        item.fail(reason)
        saveItems()
        if reportsFailures {
            coordinator.errorMessage = "zc.install.failedAlert %@ %@".localizeWithFormat(item.name, reason)
        }
    }

    /// Whether an app is still in the queue, rather than let go of.
    private func isQueued(_ item: PendingInstall) -> Bool {
        items.contains { $0.id == item.id }
    }

    /// Writes down the apps still on their way in.
    private func saveItems() {
        PendingInstallStore.save(items)
    }
}
