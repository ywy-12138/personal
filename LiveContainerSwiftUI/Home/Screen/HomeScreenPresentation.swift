//
//  HomeScreenPresentation.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Opens Settings or an app's settings over the Home Screen. On iOS 18 and
/// later the screen zooms out of its icon and covers the Home Screen, the way
/// an app opens, and swiping down closes it again. iOS 17 opens it as a sheet
/// on iPhone. On an iPad, iOS 17's sheet would be a narrow card too small for
/// Settings' sidebar, so there it covers the Home Screen too, without the zoom.
struct HomeScreenPresentation: ViewModifier {
    @Bindable var model: HomeScreenModel
    /// The namespace the icons are marked in as zoom sources.
    let zoomNamespace: Namespace.ID
    /// The guest app cover, when one is up (see LCZoomCoverState).
    @ObservedObject private var guestCover = LCZoomCoverState.shared

    /// The screen the SwiftUI cover owns: the presented screen,
    /// unless the card presenter owns it (below), in which case
    /// the cover stands aside and UIKit's presentation is the
    /// one on the glass. The state itself is never split --
    /// `model.presentedScreen` names the screen either way.
    private var coverScreen: Binding<HomePresentedScreen?> {
        Binding(
            get: {
                if let owned = HomeCardScreenPresenter.presentedScreenID,
                   owned == model.presentedScreen?.id {
                    return nil
                }
                return model.presentedScreen
            },
            set: { model.presentedScreen = $0 })
    }

    func body(content: Content) -> some View {
        Group {
        if #available(iOS 18.0, *) {
            // The zoom transition scales the Home Screen view it leaves
            // behind. The wallpaper, its Dark Mode dimming and an open
            // folder's blurred backdrop live below that view in the window
            // (HomeWallpaperLayer), so this zoom moves only the icons and the
            // dock, while the wallpaper follows with its own slight zoom.
            content.fullScreenCover(item: coverScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
                    .navigationTransition(.zoom(sourceID: screen.id, in: zoomNamespace))
                    // Clear behind the screen so a trailing-edge swipe that
                    // shrinks it toward its icon shows the Home Screen, not a
                    // black cover, as the leading-edge zoom dismissal does.
                    .presentationBackground(.clear)
            }
            // A guest app, through this very presentation: the same
            // namespace, the real icon as source, the snapshot-and-live-
            // window controller as content. Not a UIKit zoom from a
            // stand-in view — that left the real icon on the desktop.
            .fullScreenCover(item: $guestCover.cover, onDismiss: {
                // onDismiss carries no item; the state claims it for the
                // controller that actually left, oldest first — a late
                // report can never tear down the cover now up.
                LCZoomCoverState.shared.handleCoverOnDismiss()
            }) { cover in
                LCZoomCoverView(controller: cover.controller)
                    .ignoresSafeArea()
                    .navigationTransition(.zoom(sourceID: cover.sourceID, in: zoomNamespace))
                    .presentationBackground(.clear)
            }
            // A guest's zoom over the same one live blurred layer
            // a built-in screen gets (HomeScreenView): stood as
            // the cover opens, out as it leaves, kept where the
            // cards stand on it. Small and split windows raise no
            // cover and keep the plain desktop.
            .onChange(of: guestCover.cover?.id) { _, coverID in
                // Stood before the cover state moved
                // (LCZoomCoverState.present); re-placed only.
                if coverID != nil {
                    if HomeWallpaperLayer.zoomBlurEnabled {
                        HomeWallpaperLayer.shared.setDesktopBlur(true, duration: 0.38)
                    }
                } else if !HomeAppSwitcher.isShown {
                    HomeWallpaperLayer.shared.setDesktopBlur(false, duration: 0.35)
                }
            }
        } else if SharedModel.isPhone {
            content.sheet(item: coverScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
            }
        } else {
            content.fullScreenCover(item: coverScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
            }
        }
        }
        // The card-presented screen follows the same state the
        // cover does: the state leaving it (go home, the edge
        // pause's close under the cards, add-app) dismisses the
        // UIKit presentation, whose own dismissal then reports
        // the close once (`HomeCardScreenPresenter`). A state
        // naming the presenter's own screen is its opening, not
        // a close; a state naming any other screen leaves the
        // presenter nothing to stand for.
        .onChange(of: model.presentedScreen?.id) { _, screenID in
            if screenID != HomeCardScreenPresenter.presentedScreenID {
                HomeCardScreenPresenter.dismissIfStanding()
            }
        }
    }

    /// Whether a screen opened over the Home Screen covers it completely,
    /// which it does from iOS 18, and on iPad on iOS 17. The status bar then
    /// follows the screen while it's open.
    static var coversHomeScreen: Bool {
        if #available(iOS 18.0, *) {
            true
        } else {
            !SharedModel.isPhone
        }
    }
}

/// The environment a card-presented screen is raised with: the
/// same objects the app root injects, captured by the desktop
/// that registers the card opener, so the UIKit hosting
/// controller below stands the identical screen the cover
/// would -- kept hierarchy, navigation stack and all.
struct HomeCardScreenEnvironment {
    let model: HomeScreenModel
    let wallpaper: WallpaperStore
    let system: SystemAppearance
    let coordinator: AppLaunchCoordinator
    let router: HomeRouter
    let sceneDelegate: SceneDelegate
    let homeButtonEdge: HomeButtonEdge
}

/// A built-in screen raised from its switcher card, presented
/// by UIKit from the top of the main window's presentation
/// chain. This is the mechanism that can answer: `present`
/// has a completion, the chain can be read, a transition
/// already running can be chained on its coordinator, and a
/// presentation that somehow does not land reports the open
/// settled NO at that moment. The SwiftUI cover it replaces
/// for this one door could do none of that -- setting its
/// item while another presentation stood in the same hierarchy
/// was swallowed or queued whole, no appearance, no dismissal,
/// no callback, which is why the card opener used to pre-read
/// every presentation the desktop owned and refuse on a guess.
/// That precheck is gone: whatever stands (a sheet, an alert,
/// another screen) stays standing under this one and is there
/// again when it closes, as a card tap in iOS leaves the other
/// app's sheet where it was. The icon door keeps the cover and
/// its zoom whole; only the card door, whose entrance is the
/// card itself, presents here.
@MainActor
enum HomeCardScreenPresenter {
    /// The screen this presenter owns, by id; nil where the
    /// cover owns the presented screen or none stands. Read by
    /// the cover modifier so the two never present one screen.
    private(set) static var presentedScreenID: String?
    private static weak var presented: HomeCardScreenHostingController?

    /// Raises `screen` over whatever stands. True where the
    /// presentation was issued or chained behind a transition
    /// already running -- its outcome then arrives as the
    /// screen's appearance, or as a settled-NO report from
    /// here if it does not land. False only where there is no
    /// window to present from at all, in this breath.
    static func present(screen: HomePresentedScreen, item: HomeItem,
                        animated: Bool,
                        environment: HomeCardScreenEnvironment) -> Bool {
        if presentedScreenID == screen.id, let presented,
           presented.view.window != nil {
            LCNavLog("[LCNav] built-in card present id=%@: already standing, nothing raised",
                     screen.id)
            return true
        }
        guard let root = MainWindow.window?.rootViewController else {
            LCNavLog("[LCNav] built-in card present id=%@ refused: no main window root",
                     screen.id)
            return false
        }
        let top = topmost(from: root)
        if let coordinator = top.transitionCoordinator {
            // A presentation or dismissal is mid-flight at the
            // top of the chain. Presenting into it is the one
            // UIKit door that can still drop the ask, so the
            // ask waits on that transition's own completion --
            // a signal, not a clock and not a refusal -- and
            // re-reads the chain when it lands.
            LCNavLog("[LCNav] built-in card present id=%@: chained behind a running transition",
                     screen.id)
            coordinator.animate(alongsideTransition: nil) { _ in
                presentNow(screen: screen, item: item,
                           animated: animated, environment: environment)
            }
            return true
        }
        presentNow(screen: screen, item: item,
                   animated: animated, environment: environment)
        return true
    }

    private static func presentNow(screen: HomePresentedScreen, item: HomeItem,
                                   animated: Bool,
                                   environment: HomeCardScreenEnvironment) {
        if presentedScreenID == screen.id, let presented,
           presented.view.window != nil {
            return
        }
        guard let root = MainWindow.window?.rootViewController else {
            fail(screen: screen, environment: environment,
                 reason: "no main window root at presentation")
            return
        }
        let model = environment.model
        let hosting = HomeCardScreenHostingController(rootView: AnyView(
            HomePresentedScreenView(screen: screen)
                .environment(model)
                .environment(environment.wallpaper)
                .environment(environment.system)
                .environment(environment.coordinator)
                .environment(environment.router)
                .environmentObject(DataManager.shared.model)
                .environmentObject(environment.sceneDelegate)
                .environment(\.homeButtonEdge, environment.homeButtonEdge)
                .tint(AppAccent.color)))
        hosting.modalPresentationStyle =
            HomeScreenPresentation.coversHomeScreen ? .fullScreen : .pageSheet
        hosting.onDismissed = { [weak model] in
            guard presentedScreenID == screen.id else { return }
            presentedScreenID = nil
            presented = nil
            LCNavLog("[LCNav] built-in card screen dismissed id=%@", screen.id)
            if model?.presentedScreen?.id == screen.id {
                model?.presentedScreen = nil
            }
            model?.presentedScreenDidClose()
        }
        // Ours before the state moves, so the cover modifier
        // reading the new state already knows to stand aside.
        presented = hosting
        presentedScreenID = screen.id
        model.presentFromCard(screen, item: item)
        let top = topmost(from: root)
        LCNavLog("[LCNav] built-in card present id=%@ animated=%@ over %@",
                 screen.id, animated ? "yes" : "no",
                 String(describing: type(of: top)))
        top.present(hosting, animated: animated) {
            if hosting.view.window != nil {
                LCNavLog("[LCNav] built-in card present id=%@: presentation completed",
                         screen.id)
            } else {
                fail(screen: screen, environment: environment,
                     reason: "presentation completed without a window")
            }
        }
    }

    /// The presentation did not land: the state rolled back
    /// and the open reported settled NO in the same breath, so
    /// a grown card's handoff puts its cards back on a signal,
    /// never on a deadline guessing at a swallowed cover.
    private static func fail(screen: HomePresentedScreen,
                             environment: HomeCardScreenEnvironment,
                             reason: String) {
        LCNavLog("[LCNav] built-in card present id=%@ failed: %@",
                 screen.id, reason)
        if presentedScreenID == screen.id {
            presentedScreenID = nil
            presented = nil
        }
        let model = environment.model
        if model.presentedScreen?.id == screen.id {
            model.presentedScreen = nil
            model.presentedScreenDidClose()
        }
        HomeAppSwitcher.noteBuiltInOffScreen(id: screen.id)
    }

    /// The state left the card screen (go home, edge-pause
    /// close, add-app): take the UIKit presentation down,
    /// unanimated -- the card was its entrance, there is no
    /// icon zoom to play backwards, and the edge close has
    /// already shrunk it under the hand. The dismissal itself
    /// reports the close (`onDismissed`), once.
    static func dismissIfStanding() {
        guard let presented else { return }
        presented.dismiss(animated: false)
    }

    private static func topmost(from root: UIViewController) -> UIViewController {
        var top = root
        while let next = top.presentedViewController {
            top = next
        }
        return top
    }
}

/// The card screen's hosting controller, saying once when it
/// has actually been dismissed -- by the state, by a SwiftUI
/// `dismiss()` inside the screen, or by UIKit itself -- so the
/// model state and the close report follow the presentation
/// that really stood, not the one that was asked for. A sheet
/// presented over it is not a dismissal and says nothing.
private final class HomeCardScreenHostingController: UIHostingController<AnyView> {
    var onDismissed: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            let report = onDismissed
            onDismissed = nil
            report?()
        }
    }
}
