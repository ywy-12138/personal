//
//  HomeRouter.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Routes the URLs the app is opened with, and runs the checks the main
/// window makes when it opens, whatever screens that window shows. App
/// links go straight to the AppLaunchCoordinator, except install links
/// that arrive while apps the queue received are still coming in, or while
/// another app installs, which wait in the queue. What the checks find
/// waits here, for the root view to show with `homeRouting(_:onRoute:)`,
/// as do the questions a certificate sent to the app asks.
@MainActor
@Observable
final class HomeRouter {
    /// Carries out the app links.
    @ObservationIgnored let coordinator: AppLaunchCoordinator
    /// The app state the launch checks read, the coordinator's own.
    @ObservationIgnored let sharedModel: SharedModel
    /// Holds install links while apps it received are still coming in, or
    /// while another app installs, so none is lost, even when the app
    /// closes before they're installed.
    @ObservationIgnored let pendingInstalls: PendingInstallQueue

    /// A .p12 file the app was asked to open, while its password is
    /// asked for.
    var lockedCertificate: LockedCertificate?
    /// A certificate sent to the app, while the person is asked whether
    /// to use it.
    var certificateOffer: CertificateOffer?
    /// The team of the certificate just stored from a link or a file,
    /// while the app says it's ready.
    var storedCertificateTeam: String?
    /// A source a `livecontainer://source` link asked to add, while
    /// the person is asked whether to add it.
    var sourceOffer: SourceOffer?

    /// A problem a launch check found, or a certificate ran into, as the
    /// person reads it.
    var launchProblem: String?
    /// Why the last app launch failed, in full: the error it left, or a crash
    /// while signing.
    var crashReport = ""
    /// Whether `crashReport` is on screen.
    var isShowingCrashReport = false

    init(coordinator: AppLaunchCoordinator) {
        self.coordinator = coordinator
        self.sharedModel = coordinator.sharedModel
        self.pendingInstalls = PendingInstallQueue(coordinator: coordinator)
        coordinator.onAppsChanged = {
            // Only where the monitor already stands: an install
            // finishing inside the launch deferral must not create
            // it (and decode every cached source catalogue) ahead
            // of the root view's 600ms; that deferred first check
            // reads the installed list as it then stands.
            NCSourceUpdateMonitor.sharedIfCreated?.refresh()
        }
    }

    /// Sends a URL the app was opened with where it goes, and returns that
    /// route, or nil when the app doesn't handle the URL.
    @discardableResult
    func dispatchURL(_ url: URL) -> HomeRoute? {
        guard let route = HomeRoute(url: url) else {
            // Not a route Ncontainer handles: a UI add-on may have
            // registered a handler for this URL's host, as official
            // LiveContainer's dispatch falls through to them.
            LCUITweakHelper.handle(url)
            return nil
        }
        switch route {
        case .home:
            break
        case .app(let link):
            send(link)
        case .certificate(let link):
            Task { await review(link) }
        case .certificateFile(let url):
            openCertificateFile(url)
        case .source(let address):
            offerSource(address)
        }
        return route
    }

    /// Hands an app link to the coordinator. An install link that arrives
    /// while apps the queue received are still coming in, or while another
    /// app installs, waits in the queue instead, downloading at once, since
    /// a one-time local link only answers for about a minute.
    private func send(_ link: AppLink) {
        if case .install(let address) = link,
           pendingInstalls.hasUnfinishedItems || coordinator.isInstalling,
           pendingInstalls.receive(address: address) {
            return
        }
        coordinator.handle(link)
    }

    /// Runs when the main window opens: closes it when the main window is
    /// already open in another one, runs the launch checks, opens the
    /// web page an app asked to show on its next launch, and carries out a
    /// launch link a guest app left for this launch.
    ///
    /// On iPad, a window that closes again, or the main window running this a
    /// second time, skips the checks, so what they found doesn't show twice.
    /// An iPhone runs them every time, as it always has.
    func start(in scene: UIWindowScene?) async {
        guard acceptMainWindow(scene) || SharedModel.isPhone else {
            return
        }
        checkLastLaunchError()
        checkTeamId()
        checkAndSaveBundleId()
        checkGetTaskAllow()
        checkPrivateContainerBookmark()
        openWebPageForThisLaunch()
        openLaunchLinkForThisLaunch()
    }

    /// Notes that a window closed. When it was the main window, the next one
    /// to open becomes the main window.
    func sceneDidDisconnect(_ scene: UIScene) {
        guard let mainScene = MainWindow.scene, mainScene === scene else {
            return
        }
        MainWindow.scene = nil
        sharedModel.mainWindowOpened = false
    }

    /// Records this window as the main window and returns true. When the
    /// main window is already open, it asks iOS to close this one instead and
    /// returns false.
    ///
    /// On iPad it also returns false for the main window itself, so running
    /// again there leaves it open. An iPhone keeps the old path, where a
    /// second run asks to close its only window, as it always has.
    private func acceptMainWindow(_ scene: UIWindowScene?) -> Bool {
        defer {
            sharedModel.mainWindowOpened = true
            NotificationCenter.default.post(name: NSNotification.MainWindowOpened, object: nil)
        }
        if !SharedModel.isPhone, let scene, let mainScene = MainWindow.scene, mainScene === scene {
            return false
        }
        if let session = scene?.session, sharedModel.mainWindowOpened {
            UIApplication.shared.requestSceneSessionDestruction(session, options: nil) { error in
                print(error)
            }
            return false
        }
        MainWindow.scene = scene
        return true
    }

    /// Opens the page an app asked Ncontainer to show, through
    /// `LCSharedUtils.setWebPageUrlForNextLaunch`, in the built-in browser.
    private func openWebPageForThisLaunch() {
        guard let webPage = UserDefaults.standard.string(forKey: "webPageToOpen") else {
            return
        }
        UserDefaults.standard.removeObject(forKey: "webPageToOpen")
        Task { await coordinator.openWebView(urlString: webPage) }
    }

    /// Carries out the launch link a guest app left for this launch, through
    /// `LCSharedUtils.launchToGuestAppWithURL`: a link that opens its app
    /// with JIT (`jit=true`, or an app that always opens with JIT) can't be
    /// carried out from inside another guest app, where restarting straight
    /// into it would skip asking the JIT tool set in Settings, so that
    /// process restarted into these screens and left the link here. It goes
    /// through the coordinator as any launch link does, JIT included.
    private func openLaunchLinkForThisLaunch() {
        guard let linkString = UserDefaults.standard.string(forKey: "launchLinkForNextLaunch") else {
            return
        }
        UserDefaults.standard.removeObject(forKey: "launchLinkForNextLaunch")
        guard let url = URL(string: linkString), let link = AppLink(url: url),
              case .launch = link else {
            return
        }
        send(link)
    }
}
