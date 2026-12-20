//
//  HomeBuiltInScreenKeepAlive.swift
//  LiveContainerSwiftUI
//
//  Settings and Sources stay where they were left. Their cover
//  used to be the whole of their life: the navigation stack was
//  @State inside the cover's content, so an edge swipe home, or
//  a pause into the cards, destroyed it, and the next open stood
//  at level 1 whatever page the hand had left. The rule now is
//  the phone's own: left is left, at any level, and only swiping
//  the card away in the switcher starts the screen over.
//
//  The stack itself cannot be lifted out and handed back.
//  Settings pushes with NavigationLink's destination form (the
//  LiveContainer pages it reuses push theirs that way, level 3
//  and beyond included) and Sources pushes its detail from an
//  isPresented destination over @State, so no NavigationPath
//  names where either screen stands. What can be kept is the
//  screen whole: each built-in lives in one hosting controller
//  of its own, held here between covers, and the cover borrows
//  it for as long as it stands. The navigation controller, the
//  pages pushed on it, the segment, the search text and the
//  scroll are all still in there because nothing was ever taken
//  down; reopening is the same hierarchy back in a window, and
//  its pages' onAppear runs again as it lands, so a page that
//  refreshes on appear still does.
//
//  Memory only, like the cards: a relaunch has no card and no
//  place to return to. Off the glass the hierarchy draws
//  nothing and its tasks and subscriptions follow its
//  disappearance, so what it costs is the resident views of a
//  screen already opened once — no timer, no polling. An iPad
//  keeps the plain screen in the cover: it has no card, so it
//  would have no way to say the place is done.
//

import SwiftUI
import UIKit

/// The one hosting controller each built-in screen lives in,
/// by the id its switcher card is noted under ("settings",
/// "sources"). Main thread whole, like the switcher and the
/// covers that ask.
enum HomeBuiltInScreenKeepAlive {
    private static var controllers: [String: UIHostingController<HomeBuiltInScreenRoot>] = [:]

    /// The screen's controller, made the first time and the same
    /// one every open after, its root handed the environment as
    /// it stands now. Replacing a hosting controller's root view
    /// with the same type keeps the state under it whole, which
    /// is what lets a theme or an edge changed since the last
    /// open reach a hierarchy that was never rebuilt.
    static func controller(id: String,
                           root: HomeBuiltInScreenRoot) -> UIHostingController<HomeBuiltInScreenRoot> {
        if let kept = controllers[id] {
            // A cover still springing out when the next open lands
            // would leave this parented to the old one, and UIKit
            // will not hand a child to two parents. Taken back
            // first: the leaving cover keeps its opaque ground,
            // and the screen itself goes where the hand asked.
            if kept.parent != nil {
                LCNavLog("[LCNav] built-in keep-alive id=%@: still parented at reopen, taken back", id)
                kept.willMove(toParent: nil)
                kept.view.removeFromSuperview()
                kept.removeFromParent()
            }
            if kept.rootView.refreshKey != root.refreshKey {
                kept.rootView = root
            }
            LCNavLog("[LCNav] built-in keep-alive id=%@: reopening the kept screen", id)
            return kept
        }
        let made = UIHostingController(rootView: root)
        // The cover says how big the screen is, never the screen:
        // no preferred size of its own to argue with the frame
        // the representable is given, and no ground of its own
        // over the cover's opaque one.
        made.sizingOptions = []
        made.view.backgroundColor = .clear
        controllers[id] = made
        LCNavLog("[LCNav] built-in keep-alive id=%@: made fresh", id)
        return made
    }

    /// The screen started over: its card swiped away in the
    /// switcher (`HomeAppSwitcher.forgetBuiltIn`, the one door
    /// a swipe up takes), so the next open makes it fresh at
    /// level 1. Dropping the controller is the whole of it —
    /// the hierarchy, the stack and every @State in it go with
    /// it. A screen standing on the glass is never forgotten
    /// here: its card cannot be swiped while it is up.
    static func forget(id: String) {
        guard controllers.removeValue(forKey: id) != nil else { return }
        LCNavLog("[LCNav] built-in keep-alive id=%@: card swiped away, screen dropped whole", id)
    }
}

/// Settings or Sources with everything the window's root would
/// have handed it. A hosting controller of its own inherits
/// traits — the colour scheme the cover resolved, the size
/// classes, the safe area — but no SwiftUI environment at all,
/// so the root's injections are said again here, the scene
/// delegate included: SwiftUI hands that one to the window's
/// tree itself, and an app's page inside Settings reads it.
struct HomeBuiltInScreenRoot: View {
    let isSettings: Bool
    let model: HomeScreenModel
    let coordinator: AppLaunchCoordinator
    let router: HomeRouter
    let onboarding: OnboardingModel
    let wallpaper: WallpaperStore
    let systemAppearance: SystemAppearance
    let sharedModel: SharedModel
    let sceneDelegate: SceneDelegate
    /// The values that can stand differently at the next open,
    /// where the objects above are the app's one each for its
    /// whole life.
    let homeButtonEdge: HomeButtonEdge
    let prefersDarkAppIcons: Bool
    let presentedScreenSize: CGSize?
    let isDark: Bool

    /// Whether a kept screen's root needs saying again: only a
    /// changed value does, so an ordinary reopen touches the
    /// hierarchy not at all.
    var refreshKey: String {
        let size = presentedScreenSize.map { "\($0.width)x\($0.height)" } ?? "none"
        return "\(homeButtonEdge)|\(prefersDarkAppIcons)|\(isDark)|\(size)"
    }

    var body: some View {
        Group {
            if isSettings {
                SettingsView()
            } else {
                NCSourcesView()
            }
        }
        .environment(model)
        .environment(coordinator)
        .environment(router)
        .environment(onboarding)
        .environment(wallpaper)
        .environment(systemAppearance)
        .environmentObject(sharedModel)
        .environmentObject(sceneDelegate)
        .environment(\.homeButtonEdge, homeButtonEdge)
        .environment(\.prefersDarkAppIcons, prefersDarkAppIcons)
        .environment(\.presentedScreenSize, presentedScreenSize)
        // The cover's own two, which stop at this hosting
        // controller's edge: the appearance the chosen theme
        // resolves to, and the brand tint for buttons and links.
        .preferredColorScheme(isDark ? .dark : .light)
        .tint(AppAccent.color)
    }
}

/// The kept screen in this cover, reading the environment where
/// the cover stands so the root above can say it again inside.
struct HomeBuiltInKeptScreenView: View {
    let isSettings: Bool

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(HomeRouter.self) private var router
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var systemAppearance
    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var sceneDelegate: SceneDelegate
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    @Environment(\.prefersDarkAppIcons) private var prefersDarkAppIcons
    @Environment(\.presentedScreenSize) private var presentedScreenSize

    var body: some View {
        HomeBuiltInKeptScreen(id: isSettings ? "settings" : "sources",
                              root: HomeBuiltInScreenRoot(
                                isSettings: isSettings,
                                model: model,
                                coordinator: coordinator,
                                router: router,
                                onboarding: onboarding,
                                wallpaper: wallpaper,
                                systemAppearance: systemAppearance,
                                sharedModel: sharedModel,
                                sceneDelegate: sceneDelegate,
                                homeButtonEdge: homeButtonEdge,
                                prefersDarkAppIcons: prefersDarkAppIcons,
                                presentedScreenSize: presentedScreenSize,
                                isDark: systemAppearance.isDark))
            // Whole, edge to edge, the way the navigation stack
            // stood in the cover itself: a representable is laid
            // out inside the safe area by default, which would
            // leave the bar under the status bar with no safe
            // area of its own to fold into. Full size, the
            // controller's view takes the cover's insets and the
            // stack answers them exactly as before.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
    }
}

/// The borrowing itself. SwiftUI parents the controller to the
/// cover and takes it back out as the cover goes; nothing here
/// dismantles it, because being taken down is the one thing
/// this controller must not be. An update only re-says the root
/// when a value in it really changed — a theme turned while the
/// screen stands — never on the cover's ordinary re-renders.
private struct HomeBuiltInKeptScreen: UIViewControllerRepresentable {
    let id: String
    let root: HomeBuiltInScreenRoot

    func makeUIViewController(context: Context) -> UIHostingController<HomeBuiltInScreenRoot> {
        HomeBuiltInScreenKeepAlive.controller(id: id, root: root)
    }

    func updateUIViewController(_ controller: UIHostingController<HomeBuiltInScreenRoot>,
                                context: Context) {
        if controller.rootView.refreshKey != root.refreshKey {
            controller.rootView = root
        }
    }
}
