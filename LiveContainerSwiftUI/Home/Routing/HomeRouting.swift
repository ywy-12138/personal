//
//  HomeRouting.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Connects the main window's root view to the HomeRouter: runs the launch
/// checks when the window opens, routes the URLs the app is opened with,
/// notices when the window closes, and shows what the router and the
/// AppLaunchCoordinator ask for, including a certificate sent to the app.
/// `onRoute` hears each route after the router sent it on, so the root
/// view can bring up the screen it concerns.
struct HomeRouting: ViewModifier {
    let router: HomeRouter
    let onRoute: @MainActor (HomeRoute) -> Void

    @EnvironmentObject private var sceneDelegate: SceneDelegate

    func body(content: Content) -> some View {
        @Bindable var router = router

        content
            .appLaunchPresentations(router.coordinator)
            .alert(
                "lc.common.error".loc,
                isPresented: Binding<Bool>.isPresented(for: $router.launchProblem),
                presenting: router.launchProblem
            ) { problem in
                Button("lc.common.ok".loc) { }
                Button("lc.common.copy".loc) {
                    UIPasteboard.general.string = problem
                }
            } message: { problem in
                Text(problem)
            }
            .certificateImportPresentation(router)
            .alert(
                "lc.sources.addSource".loc,
                isPresented: Binding<Bool>.isPresented(for: $router.sourceOffer),
                presenting: router.sourceOffer
            ) { offer in
                if offer.masterIsOff {
                    Button("lc.common.ok".loc) { router.decline(offer) }
                } else {
                    Button(offer.needsEnabling ? "nc.sources.link.enableAndAdd".loc : "lc.sources.addSource".loc) {
                        confirm(offer)
                    }
                    Button("lc.common.cancel".loc, role: .cancel) { router.decline(offer) }
                }
            } message: { offer in
                Text(sourceMessage(for: offer))
            }
            .sheet(isPresented: $router.isShowingCrashReport) {
                LaunchErrorReportView(report: router.crashReport)
            }
            .task {
                await router.start(in: sceneDelegate.window?.windowScene)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIScene.didDisconnectNotification)) { notification in
                if let scene = notification.object as? UIScene {
                    router.sceneDidDisconnect(scene)
                }
            }
            .onOpenURL { url in
                if let route = router.dispatchURL(url) {
                    onRoute(route)
                }
            }
    }

    /// What the source question says: the address the link named,
    /// and, where App Sources stands switched off, that adding
    /// turns it back on -- or, under the master switch, that the
    /// link cannot add while add-ons are off.
    private func sourceMessage(for offer: SourceOffer) -> String {
        if offer.masterIsOff {
            return "nc.sources.link.masterOff %@".localizeWithFormat(offer.address)
        }
        if offer.needsEnabling {
            return "nc.sources.link.enableMessage %@".localizeWithFormat(offer.address)
        }
        return "nc.sources.link.message %@".localizeWithFormat(offer.address)
    }

    /// Adds the offered source, then brings App Sources up over
    /// the Home Screen with the route naming no address, so the
    /// new source stands in the catalogue it was added to --
    /// turned back on first, where confirming did that.
    private func confirm(_ offer: SourceOffer) {
        Task {
            // Only on success: a failure's problem stands over
            // the Home Screen, where a cover opened ahead of it
            // would stand over the problem instead.
            if await router.confirm(offer) {
                onRoute(.source(nil))
            }
        }
    }

}

extension View {
    /// Makes this view the main window's root for the router. Apply it once.
    func homeRouting(_ router: HomeRouter, onRoute: @escaping @MainActor (HomeRoute) -> Void = { _ in }) -> some View {
        modifier(HomeRouting(router: router, onRoute: onRoute))
    }
}
