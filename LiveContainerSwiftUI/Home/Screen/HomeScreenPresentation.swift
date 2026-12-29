//
//  HomeScreenPresentation.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Built-in card open diagnostics, in one place on purpose:
/// every line this investigation adds goes through here
/// under the one [LCCard] prefix, and this one switch
/// silences the whole set -- the card tap, the opener, the
/// presenter, the session's appearance reports, the settle
/// polls, the waiter and the handoff alike, so one device
/// log read top to bottom names the exact door a tapped
/// card left by. Once the card open is proven on device,
/// flip `enabled` off here -- or delete this enum and its
/// call sites, which the prefix finds in one search.
/// Nothing else in the app may log through it.
enum LCCardLog {
    static let enabled = true

    static func log(_ message: String) {
        guard enabled else { return }
        LCNavLog("[LCCard] %@", message)
    }
}

/// The same log under its earlier name: the call sites that
/// already said `LC35CDebugLog` are this investigation's,
/// and the alias keeps them on the one switch and prefix
/// above instead of a second set beside it.
typealias LC35CDebugLog = LCCardLog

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
        // Read here, in the body's own evaluation, from the
        // model where the presenter's ownership is observable
        // (`cardPresenterOwnedScreenID`): ownership clearing
        // re-runs the body and re-reads this binding in the
        // same breath, so a screen the state names -- a fresh
        // icon ask made while the card hosting was dismissing
        // -- is presented by the cover as that hosting leaves,
        // instead of the cover standing aside for ownership
        // it never heard clear. The presenter's static alone
        // was read only inside the binding's get, which no
        // change ever re-asked.
        let owned = model.cardPresenterOwnedScreenID
        return Binding(
            get: {
                if let owned, owned == model.presentedScreen?.id {
                    return nil
                }
                return model.presentedScreen
            },
            set: { newValue in
                // The cover does not own a screen the card
                // presenter raised, so a write from this
                // binding while it owns one is not a close:
                // SwiftUI answering its own item reading nil
                // (the get above, standing aside) must never
                // write the state out from under the UIKit
                // presentation, whose dismissal is the one
                // report that closes it (`onDismissed`).
                // Writing nil here was a whole road back to
                // the desktop: state nil, the onChange below
                // dismissing the card screen in the same
                // breath it stood.
                if let owned,
                   owned == model.presentedScreen?.id,
                   newValue?.id != owned {
                    LC35CDebugLog.log("cover binding write ignored: presenter owns \(owned), write=\(newValue?.id ?? "nil")")
                    return
                }
                // Every accepted write too, not only the
                // refused one: a nil landing here after a card
                // tap is a whole road back to the desktop, and
                // the log must say it arrived and was taken.
                LCCardLog.log("cover binding write accepted: write=\(newValue?.id ?? "nil") state=\(model.presentedScreen?.id ?? "nil") presenterOwns=\(owned ?? "none")")
                model.presentedScreen = newValue
            })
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
            LC35CDebugLog.log("presentedScreen changed to \(screenID ?? "nil"), presenter owns \(HomeCardScreenPresenter.presentedScreenID ?? "none"), pending \(HomeCardScreenPresenter.pendingDescription)")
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
/// card itself, presents here. The presentation still carries
/// the system's zoom transition, sourced on a transparent
/// stand-in at the screen's icon (see `installZoomStandIn`):
/// without it UIKit installs no pinch-dismiss interaction on
/// this presentation at all, the edge driver's scan finds no
/// system dismissal to feed, and a screen opened from its card
/// simply has no edge swipe -- the entrance is the card's, but
/// the way home is the zoom's, exactly as from the icon.
@MainActor
enum HomeCardScreenPresenter {
    /// The screen this presenter owns, by id; nil where the
    /// cover owns the presented screen or none stands. Read by
    /// the cover modifier so the two never present one screen
    /// -- through the model's observable copy below, which
    /// every change here is written to in the same breath, so
    /// the cover re-reads its binding when ownership clears
    /// instead of standing aside for a hosting already gone.
    private(set) static var presentedScreenID: String? {
        didSet { ownershipModel?.cardPresenterOwnedScreenID = presentedScreenID }
    }
    /// The model the ownership above is published to. Weak:
    /// the desktop owns the model, the presenter only writes
    /// its one field. Named at every door that can move
    /// ownership -- the card ask, the presentation itself,
    /// the icon ask -- before ownership moves there.
    private static weak var ownershipModel: HomeScreenModel?
    private static weak var presented: HomeCardScreenHostingController?

    /// Names the model ownership is published to, and
    /// publishes what stands now, so a model named after
    /// ownership was taken still hears it clear.
    static func noteOwnershipModel(_ model: HomeScreenModel) {
        ownershipModel = model
        model.cardPresenterOwnedScreenID = presentedScreenID
    }
    /// A presentation chained behind a running transition or
    /// behind dismissing a doomed chain (below), by id and
    /// generation: the state leaving the screen cancels it
    /// (`dismissIfStanding`), so a completion landing after
    /// go-home can never resurrect a screen over the desktop
    /// -- and a newer ask supersedes an older chained one
    /// whole, never both presenting.
    private static var pendingID: String?
    private static var pendingGeneration = 0
    /// An icon ask for the very screen whose card hosting is
    /// dismissing (`HomeScreenModel.present`): the screen by
    /// id and the generation that ask advanced to. The
    /// dismissal landing consumes it -- the state still
    /// naming the screen is kept whole and the cover, its
    /// ownership now clear and observable, presents it --
    /// where the dismissal report used to nil that state and
    /// close the ask it had never heard of. The state
    /// leaving the screen cancels it (`dismissIfStanding`),
    /// as it cancels a chained ask.
    private static var pendingReopenID: String?
    private static var pendingReopenGeneration = 0
    /// The dismissing hosting the reopen was registered
    /// over, by identity: its dismissal -- current or
    /// stale -- is the one that consumes or releases it,
    /// never a newer hosting's dismissal landing later.
    private static weak var pendingReopenHosting: HomeCardScreenHostingController?

    /// Whether this presenter's hosting for `id` is on its
    /// way out: owned, and being dismissed. The icon door
    /// asks, so a tap in that window registers its reopen
    /// instead of being cleared by the dismissal landing.
    static func isDismissing(id: String) -> Bool {
        presentedScreenID == id && presented?.isBeingDismissed == true
    }

    /// Registers the icon door's reopen of `id` over its
    /// dismissing hosting, under the generation that ask
    /// just advanced to, for the dismissal to consume.
    static func registerPendingReopen(id: String) {
        let generation = HomeBuiltInCardSession.currentGeneration(id: id)
        // Already off the window: the dismissal has landed
        // in fact, whatever its report still owes, and
        // registering would wait on a `viewDidDisappear`
        // an ancestor teardown may never deliver -- the
        // icon tap stuck behind a hosting nobody stands.
        // Consume in this breath instead: ownership and
        // the icon clear observably, the stand-in leaves
        // after the render, and the state the caller is
        // about to name presents through the cover. A
        // dismissal report landing later is stale by
        // identity and answers nothing.
        if presentedScreenID == id, let presented,
           presented.viewIfLoaded?.window == nil {
            pendingReopenID = nil
            pendingReopenHosting = nil
            presentedScreenID = nil
            self.presented = nil
            LCZoomHiddenIconState.shared.clear(itemID: id)
            removeZoomStandInAfterNextRender(presented)
            LCCardLog.log("pending reopen consumed at register id=\(id) generation=\(generation): hosting already off window")
            return
        }
        pendingReopenID = id
        pendingReopenGeneration = generation
        pendingReopenHosting = presentedScreenID == id ? presented : nil
        LCCardLog.log("pending reopen registered id=\(id) generation=\(pendingReopenGeneration)")
        schedulePendingReopenTimeout(id: id, generation: generation,
                                     hosting: pendingReopenHosting,
                                     startedAt: Date(), stage: 0)
    }

    /// The pending reopen's deadline. Registered over a
    /// dismissing hosting, it waited on that hosting's
    /// `onDismissed` with no bound: a dismissal whose
    /// report an ancestor teardown swallowed left the
    /// state naming a screen the cover stood aside for
    /// forever, and the tap opened nothing until a second
    /// one. At 0.5s the wait is answered by hand: a
    /// hosting already off the window is consumed exactly
    /// as the register-time door consumes it (ownership
    /// clears observably, the cover presents the state);
    /// a hosting still in its window is dismissed
    /// unanimated through its presenter, hurrying the
    /// landing its own report then consumes ordinarily.
    /// Only where even that report never lands, 0.35s on,
    /// is ownership cleared under a hosting still
    /// standing -- doomed by then, and the kept screen
    /// transfers out of it at the cover's attach. Every
    /// step re-reads identity, generation and the state
    /// naming the screen, so a consumed, cancelled or
    /// superseded reopen is never forced, and nothing
    /// presents twice: the cover presents the one state,
    /// once ownership clears, whichever door cleared it.
    private static func schedulePendingReopenTimeout(
        id: String, generation: Int,
        hosting: HomeCardScreenHostingController?,
        startedAt: Date, stage: Int
    ) {
        DispatchQueue.main.asyncAfter(
            deadline: .now() + (stage == 0 ? 0.5 : 0.35)) {
            // Identity, or the weak hosting already gone:
            // id and generation together name this one
            // registration, and a hosting released without
            // its report is the stuck case itself.
            guard pendingReopenID == id,
                  pendingReopenGeneration == generation,
                  pendingReopenHosting === hosting
                    || pendingReopenHosting == nil else { return }
            let waitedMs = Date().timeIntervalSince(startedAt) * 1000
            guard ownershipModel?.presentedScreen?.id == id,
                  HomeBuiltInCardSession.currentGeneration(id: id) == generation
            else {
                LCCardLog.log("pending reopen timeout id=\(id) waitedMs=\(Int(waitedMs)): state or generation moved, dropped")
                pendingReopenID = nil
                pendingReopenHosting = nil
                return
            }
            let inWindow = hosting?.viewIfLoaded?.window != nil
            if stage == 0, inWindow, let hosting {
                LCCardLog.log("pending reopen timeout id=\(id) waitedMs=\(Int(waitedMs)) stage=0: hosting still in window dismissing=\(hosting.isBeingDismissed), dismissing unanimated")
                if let presenter = hosting.presentingViewController {
                    presenter.dismiss(animated: false)
                } else {
                    hosting.dismiss(animated: false)
                }
                schedulePendingReopenTimeout(id: id, generation: generation,
                                             hosting: hosting,
                                             startedAt: startedAt, stage: 1)
                return
            }
            LCCardLog.log("pending reopen timeout id=\(id) waitedMs=\(Int(waitedMs)) stage=\(stage): forcing, hosting inWindow=\(inWindow)")
            pendingReopenID = nil
            pendingReopenHosting = nil
            if let hosting, presented === hosting {
                presentedScreenID = nil
                presented = nil
                LCZoomHiddenIconState.shared.clear(itemID: id)
                removeZoomStandInAfterNextRender(hosting)
            }
        }
    }

    /// When each built-in's present was asked, and by
    /// which branch, for the one tap-to-appear line: a
    /// laggy open read off the log names its door
    /// (standing, dismissing, normal, card) and its wait.
    private static var presentAskAt: [String: (branch: String, at: Date)] = [:]

    static func notePresentAsk(id: String, branch: String) {
        presentAskAt[id] = (branch, Date())
        LCNavLog("[LCNav] built-in present ask id=%@ branch=%@", id, branch)
    }

    static func notePresentAppeared(id: String) {
        guard let ask = presentAskAt.removeValue(forKey: id) else { return }
        let elapsed = Date().timeIntervalSince(ask.at)
        // An ask whose appearance never came (the screen
        // already stood through the cover) is not this
        // appearance's wait, however long ago it was made.
        guard elapsed < 30 else { return }
        LCNavLog("[LCNav] built-in present appeared id=%@ branch=%@ tapToAppearMs=%.0f",
                 id, ask.branch, elapsed * 1000)
    }

    /// Whether this hosting really stands on the glass: in a
    /// window, presented by somebody, not on its way out and
    /// not hidden. In-a-window alone was answered standing
    /// for a hosting already being dismissed (its ancestor
    /// cover's teardown, above all): the waiter dissolved
    /// the still, the switcher went, and the dismissal then
    /// landed on the desktop.
    private static func isHealthy(_ hosting: HomeCardScreenHostingController) -> Bool {
        hosting.viewIfLoaded?.window != nil
            && hosting.presentingViewController != nil
            && !hosting.isBeingDismissed
            && hosting.viewIfLoaded?.isHidden == false
            && (hosting.viewIfLoaded?.alpha ?? 0) > 0.01
    }

    /// A fresh presentation of `id` is chained behind a
    /// transition or a doomed chain's dismissal: a
    /// disappearance in that window is the old session
    /// leaving, never this open failing.
    static func isPending(id: String) -> Bool { pendingID == id }

    /// The chained ask, for the one log: which screen, at
    /// which pending generation, or none.
    static var pendingDescription: String {
        pendingID.map { "\($0) gen=\(pendingGeneration)" } ?? "none"
    }

    /// Whether this presenter's screen for `id` stands
    /// healthy on the glass now -- the fact a disappearance
    /// report from some other session must not overrule.
    static func isStanding(id: String) -> Bool {
        presentedScreenID == id && presented.map(isHealthy) == true
    }

    /// Whether this presenter owns `id`'s presentation or
    /// has it chained, by ownership alone, never by
    /// geometry: a hosting issued but not yet in its window,
    /// or hidden a beat by a quarantine, is still this
    /// presenter's screen arriving, and a previous
    /// session's disappearance landing in that beat must
    /// not answer its waiter NO. `isStanding`'s geometry
    /// read answered exactly that beat not-standing, the
    /// waiter failed, and the screen that then stood was
    /// dismissed by the failure's own state rollback -- or
    /// left standing over cards already restored, either
    /// way not the screen the tap asked for. A hosting
    /// already being dismissed is not owned here: its own
    /// dismissal report is the ending, and it must be
    /// allowed to say so.
    static func isOwnedOrPending(id: String) -> Bool {
        if pendingID == id { return true }
        guard presentedScreenID == id, let presented else { return false }
        return !presented.isBeingDismissed
    }

    /// The presented chain above the root, one line: every
    /// link's type, whether it is being dismissed, hidden
    /// or out of its window, and which built-in screen it
    /// is known to stand for, by registry or by the kept
    /// screen standing in it. Logged at every card ask, so
    /// a presentation that later leaves with an ancestor
    /// names that ancestor in the log instead of leaving
    /// the dismissal to be guessed at.
    static func chainDescription(from root: UIViewController) -> String {
        var links: [String] = []
        var current: UIViewController? = root
        while let controller = current {
            let view = controller.viewIfLoaded
            let known = (controller as? HomeCardScreenHostingController)?.builtInScreenID
                ?? HomeBuiltInCardSession.screenID(forCoverController: controller)
                ?? HomeBuiltInScreenKeepAlive.builtInID(standingIn: controller)
            links.append("\(type(of: controller))[id=\(known ?? "-") dismissing=\(controller.isBeingDismissed) hidden=\(view?.isHidden == true) inWindow=\(view?.window != nil)]")
            current = controller.presentedViewController
        }
        return links.joined(separator: " -> ")
    }

    /// Raises `screen` over whatever stands. True where the
    /// presentation was issued or chained behind a transition
    /// already running -- its outcome then arrives as the
    /// screen's appearance, or as a settled-NO report from
    /// here if it does not land. False only where there is no
    /// window to present from at all, in this breath.
    static func present(screen: HomePresentedScreen, item: HomeItem,
                        animated: Bool,
                        environment: HomeCardScreenEnvironment) -> Bool {
        noteOwnershipModel(environment.model)
        if presentedScreenID == screen.id, let presented,
           isHealthy(presented) {
            LCNavLog("[LCNav] built-in card present id=%@: already standing, nothing raised",
                     screen.id)
            LC35CDebugLog.log("present id=\(screen.id): already standing, state=\(environment.model.presentedScreen?.id ?? "nil")")
            // This tap is a fresh presentation ask for the
            // screen standing: advance its generation token
            // before the state is re-asserted below, so a
            // settle poll armed by the presentation before
            // this one can never close the screen this tap
            // just kept (see `HomeBuiltInCardSession`).
            HomeBuiltInCardSession.advancePresentationGeneration(
                id: screen.id, reason: "card present, already standing")
            // The standing hosting is this ask's presentation
            // still, so its dismissal must read as the current
            // generation's, not a previous one's: re-stamp it
            // with the generation just advanced, or that
            // dismissal would keep a state nothing stands for.
            presented.presentationGeneration =
                HomeBuiltInCardSession.currentGeneration(id: screen.id)
            // Standing already, its icon is this screen's to
            // keep hidden however it was raised.
            LCZoomHiddenIconState.shared.hide(itemID: screen.id)
            // Standing on the glass is the open; the state
            // must say so too, or the cover modifier's next
            // change reads a screen nobody owns and dismisses
            // the one standing. Re-asserted here, at the door
            // that found it standing, never guessed elsewhere.
            if environment.model.presentedScreen?.id != screen.id {
                environment.model.presentFromCard(screen, item: item)
            }
            // Proven standing by its window: answer a waiter
            // registered for this tap, whose registration the
            // stale-entry clear at the tap may have left
            // waiting on an appearance that already happened.
            HomeAppSwitcher.noteBuiltInOnScreen(id: screen.id, source: "present already standing")
            return true
        }
        guard let root = MainWindow.window?.rootViewController else {
            LCNavLog("[LCNav] built-in card present id=%@ refused: no main window root",
                     screen.id)
            LC35CDebugLog.log("present id=\(screen.id) REFUSED: no main window root, window=\(MainWindow.window == nil ? "nil" : "standing")")
            return false
        }
        // Never from the switcher itself. Its window is torn
        // down whole at the handoff's dissolve
        // (`rootViewController = nil`, hidden), so a screen
        // presented from its controller is dismissed by that
        // teardown however healthy it stood a beat before --
        // the card tap that showed Settings and landed on the
        // desktop. `MainWindow` no longer hands the switcher
        // out; this door still refuses it by name, so no
        // fallback window reading can ever present into a
        // window whose whole job is to go away. Refused here,
        // before the generation advances: no presentation was
        // asked into being, and the cards stay standing.
        guard !(root is HomeAppSwitcherViewController) else {
            LCNavLog("[LCNav] built-in card present id=%@ refused: main window root is the switcher",
                     screen.id)
            LC35CDebugLog.log("present id=\(screen.id) REFUSED: root is HomeAppSwitcherViewController, windowLevel=\(MainWindow.window?.windowLevel.rawValue ?? -1)")
            return false
        }
        // A fresh presentation is being asked for, chained or
        // issued in this breath: advance the generation token
        // now, at the ask, not only where it lands. A settle
        // poll armed by the previous presentation of this
        // screen landing in the chained window would otherwise
        // nil the state, and the cover modifier's change would
        // cancel this very ask (`dismissIfStanding`) before
        // `presentNow` ever advanced anything. Refused above
        // (no root) advances nothing: no presentation was
        // asked into being, and the old poll still owns its
        // cover's teardown whole.
        HomeBuiltInCardSession.advancePresentationGeneration(
            id: screen.id, reason: "card present asked")
        let top = presentingController(from: root)
        LC35CDebugLog.log("present id=\(screen.id) animated=\(animated) root=\(type(of: root)) top=\(type(of: top)) topInWindow=\(top.viewIfLoaded?.window != nil) topBeingDismissed=\(top.isBeingDismissed) topBeingPresented=\(top.isBeingPresented) coordinator=\(top.transitionCoordinator != nil) state=\(environment.model.presentedScreen?.id ?? "nil") presenterOwns=\(presentedScreenID ?? "none") generation=\(HomeBuiltInCardSession.currentGeneration(id: screen.id)) chain=\(chainDescription(from: root))")
        if let coordinator = top.transitionCoordinator {
            // A presentation or dismissal is mid-flight at the
            // top of the chain. Presenting into it is the one
            // UIKit door that can still drop the ask, so the
            // ask waits on that transition's own completion --
            // a signal, not a clock and not a refusal -- and
            // re-reads the chain when it lands.
            LCNavLog("[LCNav] built-in card present id=%@: chained behind a running transition",
                     screen.id)
            LC35CDebugLog.log("present id=\(screen.id): chained behind transition on \(type(of: top))")
            chainPresent(screen: screen, item: item, animated: animated,
                         environment: environment,
                         reason: "chained behind transition") { land in
                coordinator.animate(alongsideTransition: nil) { _ in land() }
            }
            return true
        }
        presentNow(screen: screen, item: item,
                   animated: animated, environment: environment)
        return true
    }

    /// A chained ask, bounded: the transition/dismissal
    /// completion or a 1.2s recheck, whichever lands
    /// first, and only the first -- a completion UIKit
    /// never delivers (a cancelled transition, an
    /// ancestor teardown swallowing the dismissal) left
    /// the ask chained for good, the icon tap stuck
    /// behind it. Generation-bound whole: a newer ask
    /// or a state-leaving cancel supersedes this chain,
    /// and its late completion or timeout answers
    /// nothing. The landing re-reads the chain in
    /// `presentNow`, so a timeout landing over a chain
    /// still doomed dismisses it there, never presents
    /// over it blind.
    private static func chainPresent(screen: HomePresentedScreen, item: HomeItem,
                                     animated: Bool,
                                     environment: HomeCardScreenEnvironment,
                                     doomedRetries: Int = 0,
                                     reason: String,
                                     register: (@escaping () -> Void) -> Void) {
        pendingGeneration += 1
        let generation = pendingGeneration
        pendingID = screen.id
        LCCardLog.log("present id=\(screen.id) \(reason) gen=\(generation)")
        var settled = false
        let land = {
            guard !settled else { return }
            settled = true
            guard pendingID == screen.id,
                  pendingGeneration == generation else {
                LCCardLog.log("chained present id=\(screen.id) gen=\(generation) cancelled before landing")
                return
            }
            pendingID = nil
            presentNow(screen: screen, item: item,
                       animated: animated, environment: environment,
                       doomedRetries: doomedRetries)
        }
        register(land)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            guard !settled else { return }
            LCCardLog.log("chained present id=\(screen.id) gen=\(generation): no completion in 1.2s, re-reading chain")
            land()
        }
    }

    private static func presentNow(screen: HomePresentedScreen, item: HomeItem,
                                   animated: Bool,
                                   environment: HomeCardScreenEnvironment,
                                   doomedRetries: Int = 0) {
        noteOwnershipModel(environment.model)
        if presentedScreenID == screen.id, let presented,
           isHealthy(presented) {
            // As at the ask: the standing hosting carries the
            // generation this ask advanced to, so its own
            // dismissal reports as the current one's.
            presented.presentationGeneration =
                HomeBuiltInCardSession.currentGeneration(id: screen.id)
            LCZoomHiddenIconState.shared.hide(itemID: screen.id)
            LC35CDebugLog.log("presentNow id=\(screen.id): already standing, answering waiter")
            HomeAppSwitcher.noteBuiltInOnScreen(id: screen.id, source: "presentNow already standing")
            return
        }
        guard let root = MainWindow.window?.rootViewController else {
            fail(screen: screen, environment: environment,
                 reason: "no main window root at presentation")
            return
        }
        // As at the ask (`present`): a chained ask re-reads
        // the window here, and the switcher is never a
        // presenter -- its teardown would dismiss this
        // screen with it. Failing in so many words restores
        // the cards; presenting would show the screen and
        // then the desktop.
        guard !(root is HomeAppSwitcherViewController) else {
            fail(screen: screen, environment: environment,
                 reason: "main window root is the switcher at presentation")
            return
        }
        // Never present over a doomed ancestor. The chain's
        // top at a card tap can be a cover already on its way
        // out under the cards -- quarantined hidden, being
        // dismissed, or past the teardown polls' deadline
        // with its dismissal still to land -- and presenting
        // over it made this screen its presented child, so
        // that dismissal, landing a beat after the still
        // dissolved and the switcher went, took the screen
        // down with it whole: card tapped, screen shown,
        // desktop. Stepping over such a link in the read
        // (the old `presentingController`) did not help:
        // UIKit presents from the top of the chain whatever
        // controller is asked. So the doomed suffix of the
        // chain is dismissed first, from the highest healthy
        // ancestor, and this ask re-reads the chain in that
        // dismissal's completion -- the teardown that was
        // already owed, finished before the screen stands
        // on anything. A visible, stable sheet or alert is
        // healthy and keeps the old reading whole: presented
        // over, and there again when this screen closes.
        if let stable = doomedChainAncestor(from: root, model: environment.model,
                                            targetID: screen.id) {
            // Bounded: a chain that reads doomed again after
            // its dismissal completed is not a chain another
            // dismissal will clear, and spinning on it would
            // strand the waiter. Three is past any real
            // suffix; past it the open fails in so many
            // words and the cards stand back up.
            guard doomedRetries < 3 else {
                LCCardLog.log("present id=\(screen.id): doomed chain still standing after \(doomedRetries) dismissals; failing")
                fail(screen: screen, environment: environment,
                     reason: "doomed presentation chain would not clear")
                return
            }
            chainPresent(screen: screen, item: item, animated: animated,
                         environment: environment,
                         doomedRetries: doomedRetries + 1,
                         reason: "dismissing doomed chain above \(type(of: stable)) first") { land in
                stable.dismiss(animated: false) { land() }
            }
            return
        }
        // A fresh presentation is a fresh open: whatever a
        // previous session left in the on-screen set is not
        // this open's appearance, and a grown card's waiter
        // (registered before this door was asked) must be
        // answered by this hosting appearing, never by a
        // stale entry dissolving its still over the desktop.
        // The generation token advances in the same breath,
        // here at `beginBuiltInOpen` and before
        // `presentFromCard` below moves the state onto this
        // presentation: no poll armed by the previous one
        // can land between the two and close this screen,
        // both being one synchronous stretch on the main
        // thread, and the ask already advanced it for the
        // chained window before this door was reached.
        HomeBuiltInCardSession.advancePresentationGeneration(
            id: screen.id, reason: "beginBuiltInOpen/presentFromCard")
        HomeAppSwitcher.beginBuiltInOpen(id: screen.id)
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
        hosting.builtInScreenID = screen.id
        // The generation this presentation was born under,
        // carried by the hosting itself: its dismissal report
        // is answered against it, so a dismissal landing
        // after a newer ask advanced the generation can tell
        // it is the previous presentation leaving and must
        // not nil the state or report the new ask closed.
        hosting.presentationGeneration =
            HomeBuiltInCardSession.currentGeneration(id: screen.id)
        hosting.modalPresentationStyle =
            HomeScreenPresentation.coversHomeScreen ? .fullScreen : .pageSheet
        hosting.onAppeared = { hosting in
            // The presentation's own appearance is the open's
            // settled signal, said by the hosting UIKit
            // presented -- not only by the SwiftUI graph
            // inside it, whose onAppear a kept graph can
            // coalesce or a dismantled one never send. Either
            // report answers the waiter once; the set makes
            // the second a no-op.
            LC35CDebugLog.log("hosting didAppear id=\(screen.id) inWindow=\(hosting.viewIfLoaded?.window != nil) presenting=\(hosting.presentingViewController != nil)")
            HomeAppSwitcher.noteBuiltInOnScreen(id: screen.id, source: "hosting didAppear")
        }
        hosting.onDismissed = { [weak model] hosting in
            // The zoom stand-in leaves with its presentation,
            // stale hosting included: it stands in the
            // presenting hierarchy only to be this zoom's
            // source and landing, and left behind it would
            // sit over the desktop (or a sheet) for the next
            // presentation to trip over. Where this hosting
            // still owns the icon, the icon is cleared first
            // below and the stand-in goes after the next
            // render -- removed in this breath, the landing
            // slot stood empty for the publish-and-render
            // the clear still owed, the断层 itself.
            // The icon is given back below, past the identity
            // guard: a stale hosting of this same screen
            // finishing after a newer one stands must not
            // stand the icon back up under that screen.
            // Identity, not the id alone: a previous hosting
            // of this same screen finishing its dismissal
            // after a newer one stands must not clear the
            // presenter's ownership, nil the state, or close
            // the screen now on the glass -- that stale
            // report was a whole road back to the desktop.
            guard presented === hosting else {
                // Stale: its stand-in goes now whole -- the
                // icon is the newer hosting's to keep hidden,
                // and no clear here may stand it back up.
                hosting.zoomStandIn?.removeFromSuperview()
                hosting.zoomStandIn = nil
                // A reopen registered over THIS hosting is
                // released by its landing, stale or not:
                // left standing, a newer hosting's later
                // dismissal would consume it and keep a
                // state that ask no longer owns. A reopen
                // registered over another hosting is not
                // this report's to touch.
                if pendingReopenID == screen.id,
                   pendingReopenHosting === hosting {
                    LCCardLog.log("stale hosting dismissed id=\(screen.id): pending reopen released generation=\(pendingReopenGeneration)")
                    pendingReopenID = nil
                    pendingReopenHosting = nil
                }
                LC35CDebugLog.log("stale hosting dismissed id=\(screen.id) ignored: presenter owns \(presentedScreenID ?? "none")")
                return
            }
            // Ownership clears first, and observably: the
            // model's copy is what the cover modifier reads,
            // so clearing it here re-reads the cover in this
            // breath, whatever the generation says below.
            presentedScreenID = nil
            presented = nil
            // The dismissal has landed -- edge shrink home,
            // teardown under the cards, state close alike --
            // so the desktop icon this screen stood in for
            // stands back up where the picture reached. A
            // newer ask for this same screen re-hides it at
            // its own presentation, in its own breath.
            LCZoomHiddenIconState.shared.clear(itemID: screen.id)
            removeZoomStandInAfterNextRender(hosting)
            LCNavLog("[LCNav] built-in card screen dismissed id=%@", screen.id)
            // The generation this hosting was born under,
            // against the one standing now. A newer ask -- an
            // icon tap while this hosting was dismissing, a
            // card ask chained behind it -- advanced the
            // generation past this hosting, and this dismissal
            // is then the previous presentation leaving: it
            // must not nil the state that ask named, nor
            // report that ask closed. Only a dismissal of the
            // current generation closes the screen whole.
            // Answered by identity alone, as before, this
            // report cleared the fresh ask: card into
            // Settings, edge home, tap Settings -- a flash,
            // the desktop, and only the second tap opened it.
            let currentGeneration =
                HomeBuiltInCardSession.currentGeneration(id: screen.id)
            let superseded = hosting.presentationGeneration != currentGeneration
            LC35CDebugLog.log("hosting dismissed id=\(screen.id) hostingGeneration=\(hosting.presentationGeneration) generation=\(currentGeneration) superseded=\(superseded), state=\(model?.presentedScreen?.id ?? "nil") pending=\(pendingDescription) pendingReopen=\(pendingReopenID ?? "none")")
            // A fresh presentation of this same screen is
            // already chained behind this dismissal (the
            // doomed-chain door above): the state still
            // names the screen that ask will stand, so it
            // is not closed here -- nil-ing it would fire
            // the cover modifier's change, cancel the
            // pending ask, and leave the waiter with no
            // appearance ever coming. The close report
            // follows the generation: a chained ask that
            // advanced past this hosting owns the close
            // when its own presentation ends, and this
            // dismissal reports nothing; a pending ask of
            // this very generation ends here, and its close
            // is reported now, the state kept for the
            // presentation still to land.
            if pendingID == screen.id {
                if superseded {
                    LCCardLog.log("hosting dismissed id=\(screen.id) with fresh present pending; state kept, no close report")
                    return
                }
                LCCardLog.log("hosting dismissed id=\(screen.id) with present pending at its own generation; close reported, state kept")
                model?.presentedScreenDidClose()
                HomeAppSwitcher.noteBuiltInOffScreen(
                    id: screen.id, source: "hosting dismissed, pending same generation")
                return
            }
            // The icon door's reopen, registered over this
            // hosting while it dismissed, is consumed here:
            // the state still naming the screen is that
            // ask, kept whole, and the cover -- ownership
            // cleared above, observably -- presents it now.
            // A reopen a newer ask has already passed, or
            // one whose state has since left the screen, is
            // dropped and answered by the generation below.
            if pendingReopenID == screen.id {
                let reopenGeneration = pendingReopenGeneration
                pendingReopenID = nil
                pendingReopenHosting = nil
                if reopenGeneration == currentGeneration,
                   model?.presentedScreen?.id == screen.id {
                    LCCardLog.log("hosting dismissed id=\(screen.id): pending reopen consumed generation=\(reopenGeneration), state kept for the cover")
                    return
                }
                LCCardLog.log("hosting dismissed id=\(screen.id): pending reopen dropped reopenGeneration=\(reopenGeneration) generation=\(currentGeneration) state=\(model?.presentedScreen?.id ?? "nil")")
            }
            // Superseded, with the state still naming this
            // screen, is a newer ask standing in the state
            // and nowhere else yet -- the cover, re-read as
            // ownership cleared, is presenting it. Keep the
            // state, report no close. Superseded with the
            // state already gone is a close whose cleanup
            // is still owed, and falls through to it.
            if superseded, model?.presentedScreen?.id == screen.id {
                LCCardLog.log("hosting dismissed id=\(screen.id) superseded; state kept for the newer ask, no close report")
                return
            }
            if model?.presentedScreen?.id == screen.id {
                model?.presentedScreen = nil
            }
            model?.presentedScreenDidClose()
            // The hosting's own dismissal is a terminal
            // report in its own right: a grown card still
            // waiting on this open is told standing NO here,
            // by identity, where the SwiftUI session's
            // disappearance may rightly be suppressed as a
            // previous presentation's. Ownership is already
            // cleared above, so the switcher's guard lets
            // this one through.
            HomeAppSwitcher.noteBuiltInOffScreen(
                id: screen.id, source: "hosting dismissed")
        }
        // Ours before the state moves, so the cover modifier
        // reading the new state already knows to stand aside.
        presented = hosting
        presentedScreenID = screen.id
        model.presentFromCard(screen, item: item)
        // The real desktop icon hidden from this breath: the
        // zoom below is sourced on a stand-in carrying the
        // icon's artwork, so the system hides that and
        // nothing else, and the real icon must not sit on
        // the desktop through the entrance beside it. Given
        // back by this hosting's dismissal report, or by
        // `fail` where the presentation never lands.
        LCZoomHiddenIconState.shared.hide(itemID: screen.id)
        let top = presentingController(from: root)
        installZoomStandIn(hosting: hosting, screen: screen,
                           model: model, over: top)
        LCNavLog("[LCNav] built-in card present id=%@ animated=%@ over %@",
                 screen.id, animated ? "yes" : "no",
                 String(describing: type(of: top)))
        LC35CDebugLog.log("presentNow id=\(screen.id) animated=\(animated) over=\(type(of: top)) topInWindow=\(top.viewIfLoaded?.window != nil) topBeingDismissed=\(top.isBeingDismissed) state=\(model.presentedScreen?.id ?? "nil") generation=\(HomeBuiltInCardSession.currentGeneration(id: screen.id)) chain=\(chainDescription(from: root))")
        top.present(hosting, animated: animated) {
            LC35CDebugLog.log("present completion id=\(screen.id) inWindow=\(hosting.viewIfLoaded?.window != nil) presenting=\(hosting.presentingViewController != nil) current=\(presented === hosting) state=\(model.presentedScreen?.id ?? "nil")")
            if hosting.view.window != nil {
                LCNavLog("[LCNav] built-in card present id=%@: presentation completed",
                         screen.id)
            } else if presented === hosting {
                fail(screen: screen, hosting: hosting,
                     environment: environment,
                     reason: "presentation completed without a window")
            }
        }
    }

    /// The zoom transition for a card presentation, sourced
    /// on a stand-in at the screen's desktop icon, carrying
    /// that icon's artwork where its frame is sworn to. The real icon is SwiftUI's and cannot be handed
    /// to UIKit (the guest cover's old lesson), and the card
    /// itself stands in the switcher's window, which is torn
    /// down whole at the handoff -- a source there would die
    /// with it, taking the dismissal interaction with it.
    /// The stand-in stands in the presenting controller's
    /// view instead, interaction off, at the icon's
    /// frame where the desktop can swear to one and centred
    /// icon-sized where it cannot (another page: the
    /// cross-page close answers that landing itself, and the
    /// pause into the cards never reads this frame). What it
    /// buys is the transition itself, and the real icon's
    /// hiding is this presenter's own (`LCZoomHiddenIconState`,
    /// hid at the presentation, given back at its dismissal):
    /// UIKit installs its
    /// pinch/edge dismissal interaction only on a zoom
    /// presentation, and that interaction is the one the
    /// edge driver feeds -- a plain full-screen present, as
    /// this door used to issue, left a card-opened Settings
    /// with no system dismissal to drive and no edge swipe
    /// at all. The entrance is unchanged where it matters:
    /// a grown card still presents unanimated over its own
    /// growth, and only a card that did not grow zooms, out
    /// of the icon the still was picturing anyway.
    ///
    /// The provider is asked again on the way out, and the
    /// stand-in is re-placed there, at that ask: the landing
    /// frame is the icon's frame as the dismissal begins,
    /// not as the presentation did -- the desktop may have
    /// turned a page or taken the icon into a folder under
    /// the standing screen, and the last frame of the zoom
    /// must land where the icon stands then. A stand-in no
    /// longer in a hierarchy answers nil, and UIKit falls
    /// back to its default dismissal rather than zooming to
    /// a view that is not there.
    /// The stand-in out after one render commit, never in
    /// the breath that cleared the real icon and never a
    /// second turn later: the clear publishes, SwiftUI's
    /// update commits in the next main-queue turn, and
    /// the artwork tile leaves in that same turn -- one
    /// handoff frame, the slot never empty and never a
    /// double tile standing two turns (the desktop flash
    /// repeated opens showed). Captured by identity: a
    /// newer presentation's stand-in is another view and
    /// untouched.
    private static func removeZoomStandInAfterNextRender(
        _ hosting: HomeCardScreenHostingController
    ) {
        let standIn = hosting.zoomStandIn
        hosting.zoomStandIn = nil
        guard let standIn else { return }
        DispatchQueue.main.async {
            standIn.removeFromSuperview()
        }
    }

    private static func installZoomStandIn(
        hosting: HomeCardScreenHostingController,
        screen: HomePresentedScreen,
        model: HomeScreenModel,
        over top: UIViewController
    ) {
        guard #available(iOS 18.0, *),
              HomeScreenPresentation.coversHomeScreen else {
            // iOS 17's sheet (or iPad cover without the zoom)
            // keeps the presentation it has always had; there
            // is no zoom dismissal interaction to stand up.
            LCCardLog.log("zoom stand-in skipped id=\(screen.id): no zoom presentation on this system")
            return
        }
        // The stand-in IS the zoom source, so where the
        // desktop can swear to the icon's frame it carries
        // that icon's artwork: the dismissal lands on a
        // picture of the icon, and the real SwiftUI icon's
        // return (a publish and a render after
        // `viewDidDisappear`) hands over to an identical
        // tile instead of popping into an empty slot --
        // the断层 a transparent stand-in left on every
        // card-reopened Settings/Sources close. Where no
        // frame can be sworn to (another page, a folder),
        // it stays transparent at the centre fallback:
        // no icon may float mid-screen, and the
        // cross-page close answers that landing itself.
        // App settings has no bundled artwork door here,
        // so it keeps the transparent stand-in whole.
        let standIn = UIImageView()
        standIn.backgroundColor = .clear
        standIn.contentMode = .scaleAspectFill
        standIn.clipsToBounds = true
        standIn.layer.cornerCurve = .continuous
        standIn.isUserInteractionEnabled = false
        standIn.isAccessibilityElement = false
        top.view.addSubview(standIn)
        hosting.zoomStandIn = standIn
        let screenID = screen.id
        placeZoomStandIn(standIn, screen: screen, model: model)
        hosting.preferredTransition = .zoom { [weak standIn, weak model] _ in
            // Asked on the way in and again on the way out,
            // on the main thread by construction; the model
            // is main-actor whole, so the read is said so.
            MainActor.assumeIsolated { () -> UIView? in
                guard let standIn, standIn.superview != nil else {
                    LCCardLog.log("zoom stand-in asked id=\(screenID): gone, default dismissal")
                    return nil
                }
                placeZoomStandIn(standIn, screen: screen, model: model)
                LCCardLog.log("zoom stand-in asked id=\(screenID) frame=\(standIn.frame) iconFrame=\(model?.desktopIconFrame(screenID).map { "\($0)" } ?? "none") artwork=\(standIn.image != nil)")
                return standIn
            }
        }
        LCCardLog.log("zoom stand-in installed id=\(screenID) over=\(type(of: top)) frame=\(standIn.frame) iconFrame=\(model.desktopIconFrame(screenID).map { "\($0)" } ?? "none")")
    }

    /// The stand-in on the icon's frame, in its superview's
    /// coordinates: `desktopIconFrame` answers on the glass
    /// (window coordinates, the switcher's still reads it
    /// so), and the presenting view may not be the window's
    /// root -- a sheet standing under this screen carries
    /// the stand-in in its own coordinates. No sworn icon
    /// frame, no guess at a place: centred and icon-sized,
    /// where the cross-page close or the cards take the
    /// landing from there.
    private static func placeZoomStandIn(_ standIn: UIImageView,
                                         screen: HomePresentedScreen,
                                         model: HomeScreenModel?) {
        guard let superview = standIn.superview else { return }
        let window = standIn.window ?? MainWindow.window
        let iconFrame = model?.desktopIconFrame(screen.id)
        let glass = iconFrame ?? window.map {
            CGRect(x: $0.bounds.midX - 32, y: $0.bounds.midY - 32,
                   width: 64, height: 64)
        }
        guard let glass else { return }
        standIn.frame = window.map { superview.convert(glass, from: $0) } ?? glass
        // Artwork only on a sworn frame the desktop
        // actually exposes: stand-in standing in the
        // root's own view, where the icon it pictures
        // stands. Over a sheet, an alert or another
        // cover the icon is not on the glass at that
        // frame, and an artwork tile there would float
        // over whatever does stand -- transparent whole,
        // the zoom landing on the hierarchy it returns
        // to. Refreshed at every ask, in the icon's own
        // appearance (`LCAppearance.isDarkIcon`, the
        // desktop's answer, not this view's trait), so
        // an appearance change under the standing screen
        // lands on the tile the dismissal returns to.
        // The radius is the desktop icon's own.
        let iconExposed = superview === window?.rootViewController?.view
        if iconFrame != nil, iconExposed {
            let isDark = LCAppearance.isDarkIcon
            switch screen {
            case .settings:
                standIn.image = HomeSettingsArtwork.image(isDark: isDark)
            case .sources:
                standIn.image = HomeSourcesArtwork.image(isDark: isDark)
            case .appSettings:
                standIn.image = nil
            }
            standIn.layer.cornerRadius =
                glass.width * CGFloat(HomeDesign.iconCornerFraction)
        } else {
            standIn.image = nil
            standIn.layer.cornerRadius = 0
        }
    }

    /// The presentation did not land: the state rolled back
    /// and the open reported settled NO in the same breath, so
    /// a grown card's handoff puts its cards back on a signal,
    /// never on a deadline guessing at a swallowed cover.
    private static func fail(screen: HomePresentedScreen,
                             hosting: HomeCardScreenHostingController? = nil,
                             environment: HomeCardScreenEnvironment,
                             reason: String) {
        noteOwnershipModel(environment.model)
        LCNavLog("[LCNav] built-in card present id=%@ failed: %@",
                 screen.id, reason)
        LC35CDebugLog.log("present FAILED id=\(screen.id) reason=\(reason) current=\(hosting == nil || presented === hosting) state=\(environment.model.presentedScreen?.id ?? "nil")")
        // Only the hosting that failed may clear ownership:
        // a stale failure beside a newer standing screen
        // answers nothing -- and a failure with no hosting
        // of its own (no root at the ask) beside a screen
        // really standing answers nothing either: clearing
        // ownership and state there orphaned the standing
        // hosting and left the desktop under it.
        if hosting == nil, let presented, presentedScreenID == screen.id,
           isHealthy(presented) {
            LCCardLog.log("present FAILED id=\(screen.id) ignored: healthy hosting already standing")
            HomeAppSwitcher.noteBuiltInOnScreen(id: screen.id, source: "fail ignored, standing")
            return
        }
        if hosting == nil || presented === hosting {
            if presentedScreenID == screen.id {
                presentedScreenID = nil
                presented = nil
            }
            // No screen stands in for the icon any more:
            // cleared first, stand-in out after the next
            // render, as at a dismissal that landed.
            LCZoomHiddenIconState.shared.clear(itemID: screen.id)
            if let hosting { removeZoomStandInAfterNextRender(hosting) }
        } else {
            return
        }
        let model = environment.model
        if model.presentedScreen?.id == screen.id {
            model.presentedScreen = nil
            model.presentedScreenDidClose()
        }
        HomeAppSwitcher.noteBuiltInOffScreen(id: screen.id, source: "present failed")
    }

    /// The state left the card screen (go home, edge-pause
    /// close, add-app): take the UIKit presentation down,
    /// unanimated -- the card was its entrance, there is no
    /// icon zoom to play backwards, and the edge close has
    /// already shrunk it under the hand. The dismissal itself
    /// reports the close (`onDismissed`), once.
    static func dismissIfStanding() {
        dismissIfStanding(supersededByGeneration: nil, id: nil)
    }

    /// The settle poll's stale landing (`closeCover`): its
    /// generation no longer stands, so it may not nil the
    /// state -- a newer ask owns that -- but the hosting it
    /// was armed over may still stand, the state having
    /// moved from the screen to the same screen with no
    /// change for the cover modifier to answer, and only
    /// taking that hosting down lets the cover present the
    /// newer ask. So the dismissal still happens, of that
    /// hosting alone: one born under a generation the poll's
    /// has passed or met, never a fresh hosting a newer ask
    /// already stood, and no chained ask or pending reopen
    /// of a newer generation is cancelled under it.
    static func dismissIfStanding(supersededByGeneration generation: Int?,
                                  id: String?) {
        if let generation, let id {
            guard presentedScreenID == id, let presented,
                  presented.presentationGeneration <= generation else {
                LCCardLog.log("dismissIfStanding stale poll id=\(id) generation=\(generation): no superseded hosting stands, owns=\(presentedScreenID ?? "none")")
                return
            }
            LCCardLog.log("dismissIfStanding stale poll id=\(id) generation=\(generation): dismissing superseded hosting generation=\(presented.presentationGeneration), state kept")
            if let presenter = presented.presentingViewController {
                presenter.dismiss(animated: false)
            } else {
                presented.dismiss(animated: false)
            }
            return
        }
        // A chained ask is cancelled with the standing one:
        // the state left this screen, so nothing may land
        // for it afterwards. A pending reopen with it, for
        // the same reason.
        if pendingID != nil {
            LCCardLog.log("dismissIfStanding: cancelling pending present id=\(pendingID ?? "none")")
            pendingID = nil
            pendingGeneration += 1
        }
        if pendingReopenID != nil {
            LCCardLog.log("dismissIfStanding: cancelling pending reopen id=\(pendingReopenID ?? "none")")
            pendingReopenID = nil
            pendingReopenHosting = nil
        }
        guard let presented else {
            // Ownership without a hosting is a stale claim:
            // left standing, the cover modifier stands aside
            // for a screen that is not there and even the
            // icon door opens nothing. Cleared here, where
            // the state leaving the screen is answered.
            if presentedScreenID != nil {
                LC35CDebugLog.log("dismissIfStanding: clearing stale ownership id=\(presentedScreenID ?? "none"), no hosting")
                presentedScreenID = nil
            }
            return
        }
        LC35CDebugLog.log("dismissIfStanding id=\(presentedScreenID ?? "none") inWindow=\(presented.viewIfLoaded?.window != nil)")
        // Dismissed through its presenter, never on itself:
        // `dismiss` on a controller presenting a sheet of
        // its own (a page's sheet inside Settings) dismisses
        // that sheet alone and leaves this screen standing
        // under the cards with the state already gone --
        // the next card tap then found it standing by
        // accident, and a guest opened over it handed the
        // desktop back to Settings on its way home. Through
        // the presenter, the whole presentation goes, inner
        // sheet and all, and `onDismissed` reports it once.
        if let presenter = presented.presentingViewController {
            presenter.dismiss(animated: false)
        } else {
            presented.dismiss(animated: false)
        }
    }

    /// The healthy ancestor under the first doomed link of the presented
    /// chain above it, or nil where the whole chain is
    /// healthy (or nothing is presented). Doomed is a link
    /// being dismissed, hidden, faded out, or in no window:
    /// a cover quarantined under the cards, or one whose
    /// dismissal the teardown deadline stopped waiting for.
    /// Doomed is also, by source, a link that is a built-in
    /// screen's own cover or card hosting whose screen id
    /// no longer agrees with the state and ownership that
    /// should be standing it — the geometry above can read
    /// perfectly healthy (in its window, visible, opaque)
    /// on a presentation already superseded: a previous
    /// hosting this presenter no longer owns, a cover for a
    /// screen the state has left, a cover for the very
    /// screen this ask is raising from its card (the
    /// presenter is about to own it, and presenting over
    /// its cover would stack two of the one screen, the
    /// old one waiting underneath to be revealed). A cover
    /// for another screen the state still names is not
    /// doomed by source: presented over whole, and there
    /// again when this screen closes, as a sheet is. A
    /// link nobody here can name — a sheet, an alert, a
    /// guest's cover — is judged by geometry alone, exactly
    /// as before. The root itself is never doomed here --
    /// it is the desktop, and dismissing from it is exactly
    /// the ask.
    private static func doomedChainAncestor(from root: UIViewController,
                                            model: HomeScreenModel,
                                            targetID: String) -> UIViewController? {
        var chain: [UIViewController] = [root]
        while let next = chain.last?.presentedViewController {
            chain.append(next)
        }
        for (index, controller) in chain.enumerated() where index > 0 {
            let view = controller.viewIfLoaded
            let geometryDoomed = controller.isBeingDismissed
                || view?.window == nil
                || view?.isHidden == true
                || (view?.alpha ?? 0) <= 0.01
            let sourceDoomed = sourceDoomedLink(controller, model: model,
                                                targetID: targetID)
            if geometryDoomed || sourceDoomed {
                LCCardLog.log("doomed chain link \(type(of: controller)) source=\(sourceDoomed) dismissing=\(controller.isBeingDismissed) hidden=\(view?.isHidden == true) alpha=\(view?.alpha ?? -1) inWindow=\(view?.window != nil) state=\(model.presentedScreen?.id ?? "nil") presenterOwns=\(presentedScreenID ?? "none") target=\(targetID)")
                return chain[index - 1]
            }
        }
        return nil
    }

    /// The source signal alone, for one chain link: is this
    /// a built-in screen's cover or card hosting, and does
    /// its screen id disagree with `model.presentedScreen`
    /// or with this presenter's ownership of it? Hosting
    /// first — a card-presented screen's zoom host notes
    /// its hosting as the session's controller too, and the
    /// hosting reading is the ownership one.
    private static func sourceDoomedLink(_ controller: UIViewController,
                                         model: HomeScreenModel,
                                         targetID: String) -> Bool {
        if let hosting = controller as? HomeCardScreenHostingController {
            // A hosting this presenter does not own — a
            // previous presentation's, superseded or already
            // reported dismissed — or one whose screen the
            // state has left, is going whatever its geometry
            // says. The hosting owned and named by the state
            // is the standing screen; `presentNow`'s
            // already-standing read answers it before here.
            return presented !== hosting
                || presentedScreenID != hosting.builtInScreenID
                || model.presentedScreen?.id != hosting.builtInScreenID
        }
        // The registry first, then the kept screen itself:
        // the registry names the controller the zoom host
        // happened to enclose, which SwiftUI can stand a
        // level below the chain link UIKit presents, and a
        // link the registry cannot name was judged by
        // geometry alone -- healthy, presented over, and
        // its owed dismissal then took this screen down
        // with it whole. The kept screen standing in the
        // link is that link's identity said live, whichever
        // level the host enclosed.
        guard let coverID = HomeBuiltInCardSession.screenID(
                forCoverController: controller)
                ?? HomeBuiltInScreenKeepAlive.builtInID(
                    standingIn: controller) else { return false }
        // A cover for a screen the state has left is a
        // dismissal still to land. A cover for the screen
        // the presenter owns, has chained, or is in this
        // breath raising from its card is the duplicate the
        // card presentation supersedes. A cover for another
        // screen the state still names stands.
        return model.presentedScreen?.id != coverID
            || presentedScreenID == coverID
            || pendingID == coverID
            || targetID == coverID
    }

    /// Who may present: the top of the chain that will still
    /// be standing when the presentation lands. A controller
    /// being dismissed, or whose view is in no window (a
    /// cover already torn down under the cards, a sheet
    /// SwiftUI has let go), cannot present -- UIKit drops
    /// the ask with only a console warning, and the card's
    /// screen simply never stands. Such a link is stepped
    /// over to the controller that presented it, which is
    /// the one that remains; a chain top in its window and
    /// not leaving is presented over whole, sheet, alert or
    /// screen alike, exactly as before.
    private static func presentingController(from root: UIViewController) -> UIViewController {
        var chain: [UIViewController] = [root]
        while let next = chain.last?.presentedViewController {
            chain.append(next)
        }
        // A dismissal still in flight is not stepped over:
        // its coordinator is the signal `present` chains
        // behind, and presenting from underneath it mid-
        // transition is the other ask UIKit drops. Once it
        // lands, `presentNow` re-reads the chain and the
        // leaving link is simply gone.
        if let top = chain.last, top.isBeingDismissed,
           top.transitionCoordinator != nil {
            return top
        }
        for controller in chain.reversed() {
            if !controller.isBeingDismissed,
               controller.viewIfLoaded?.window != nil {
                if controller !== chain.last, let leaving = chain.last {
                    LC35CDebugLog.log("presenter stepped over leaving chain top \(type(of: leaving)) to \(type(of: controller))")
                }
                return controller
            }
        }
        // Nothing in the chain stands in a window yet (the
        // root itself mid-move): the root is still the one
        // door UIKit answers from, and the completion's
        // window check reports the outcome either way.
        LC35CDebugLog.log("presenter: no chain link in a window, root \(type(of: root)) answers")
        return root
    }
}

/// The card screen's hosting controller, saying once when it
/// has actually been dismissed -- by the state, by a SwiftUI
/// `dismiss()` inside the screen, or by UIKit itself -- so the
/// model state and the close report follow the presentation
/// that really stood, not the one that was asked for. A sheet
/// presented over it is not a dismissal and says nothing.
private final class HomeCardScreenHostingController: UIHostingController<AnyView> {
    /// Which built-in screen this hosting stands, named at
    /// creation: the doomed-chain read's source signal asks
    /// a chain link who it is, and a hosting that cannot say
    /// would be judged by geometry alone.
    var builtInScreenID: String?
    /// The presentation generation this hosting was born
    /// under, named at creation and re-stamped where a
    /// newer ask finds it already standing: its dismissal
    /// report is answered against it, so a dismissal
    /// landing after a newer ask is told apart from the
    /// current presentation's own close.
    var presentationGeneration = 0
    /// The zoom transition's source stand-in, standing in
    /// the presenting hierarchy for this presentation's
    /// whole life (see `installZoomStandIn`): held here so
    /// it cannot die under a standing screen, and taken out
    /// by the dismissal report or the failure, whichever
    /// ends the presentation.
    var zoomStandIn: UIView?
    var onDismissed: ((HomeCardScreenHostingController) -> Void)?
    /// The presentation stood on the glass (`viewDidAppear`),
    /// the open's settled signal at its source. Handed the
    /// hosting itself, so no closure captures it weakly or
    /// strongly and identity is the argument, not a guess.
    var onAppeared: ((HomeCardScreenHostingController) -> Void)?

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        onAppeared?(self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil {
            let report = onDismissed
            onDismissed = nil
            onAppeared = nil
            report?(self)
        }
    }
}
