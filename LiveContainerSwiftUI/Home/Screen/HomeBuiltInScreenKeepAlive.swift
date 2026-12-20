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
//  The stack itself cannot be lifted out and handed back as a
//  value. Settings pushes with NavigationLink's destination
//  form (the LiveContainer pages it reuses push theirs that way,
//  level 3 and beyond included) and Sources pushes its detail
//  from an isPresented destination over @State, so no
//  NavigationPath names where either screen stands. What can be
//  kept is the screen whole: each built-in lives in one hosting
//  controller of its own, held here between covers.
//
//  The first version of this handed that hosting controller to
//  SwiftUI as a UIViewControllerRepresentable and trusted a
//  strong dictionary to be the whole of keeping it. On device
//  (2026-12-20) the page still came back at level 1, from the
//  desktop and from the cards alike — and every door was
//  already the same door (icon, dock and folder through
//  `HomeScreenModel.open`, the card through that very call,
//  search holding no built-in at all; one cover, one id per
//  screen, `forget` reached only by a card swiped away, and
//  nothing in Settings, Sources or the zoom driver pops a
//  navigation controller). So the loss was in the borrowing
//  itself, and that borrowing had three ways to lose a screen
//  a dictionary cannot answer:
//
//  - SwiftUI dismantled the hosting controller with the cover:
//    unparented, its view taken out, a SwiftUI hierarchy left
//    standing on nothing. A covered or unselected controller
//    keeps its graph because it keeps its parent; a dismantled
//    one is promised nothing, and its navigation controller is
//    SwiftUI's to stand back at its root.
//  - A changed value replaced `rootView` whole — and the page
//    this was tested from is Appearance, where turning the
//    theme is the one change that did it, mid-cover or at the
//    next open.
//  - Nothing anywhere remembered the stack, so one reset by
//    either of the above was simply the answer.
//
//  So none of the three is left standing. SwiftUI is handed a
//  plain container, fresh per cover and worth nothing; the
//  hosting controller is its child while the cover stands and
//  is transferred, parent to parent, to a parking controller
//  that is in no window before the container is dismantled —
//  never dismantled itself, never parentless, and never in a
//  window's tree while away, so the edge driver's walk for a
//  pushed navigation (`hasPushedNavigation`, every window)
//  cannot find a parked screen and yield a desktop or guest
//  left edge to it. The root view is said once and never
//  replaced: the appearance is read from the observable that
//  owns it, in the body, so a theme turned inside Settings
//  redraws the hierarchy instead of re-rooting it, and the
//  rest of what the root carries cannot change on a phone
//  (the bottom edge, no presented size, the app's one each of
//  its objects). And the stack is remembered in UIKit's own
//  terms: the navigation controller's controllers, taken as
//  the screen starts to leave — while they are still certainly
//  the pages the hand left — and stood back, unanimated and
//  before the cover is seen, if the hierarchy is found
//  shallower at the next open. An intact hierarchy is never
//  touched, which is the ordinary case this is built for; the
//  restore is the floor under it, not the mechanism, and the
//  log says which of the two answered.
//
//  That floor was then proved no floor at all (device, same
//  day, Settings still reopening at level 1): the navigation
//  controller is only SwiftUI's mirror of a state that lives in
//  its graph, the graph taken out of the window stands that
//  state at its root, and `setViewControllers` over the mirror
//  is reconciled back to root at the next SwiftUI update. The
//  kept controller still earns its place — scroll, search text
//  and the rest of a screen already opened, where the graph does
//  survive — but where Settings stands is no longer asked of
//  it: the second level is a typed path held outside the
//  hierarchy whole (`SettingsNavigationStore`, frozen from the
//  cover starting to leave to its next full arrival, cleared
//  only with the card), handed to the stack before its first
//  frame whichever door opened it. Sources stands the same way
//  now (`SourcesNavigationStore`: its detail as a typed route,
//  with the segment, chosen source and search under it), frozen
//  and cleared on the same doors; the mirror restore is gone
//  whole (see `noteOpening`).
//
//  Memory only, like the cards: a relaunch has no card and no
//  place to return to. Parked, the hierarchy is in no window,
//  draws nothing and its tasks and subscriptions follow its
//  disappearance, so what it costs is the resident views of a
//  screen already opened once — no timer, no polling, nothing
//  standing. An iPad keeps the plain screen in the cover: it
//  has no card, so it would have no way to say the place is
//  done. Sources' store stands outside the cover there too, so
//  an iPad reopens on the detail it left as a phone does; with
//  no card to swipe, backing out by hand is what ends the place.
//

import SwiftUI
import UIKit

/// The one hosting controller each built-in screen lives in,
/// by the id its switcher card is noted under ("settings",
/// "sources"). Where each stands is its store's, not this file's.
/// Main thread whole, like the switcher and the covers that ask.
enum HomeBuiltInScreenKeepAlive {
    private static var controllers: [String: UIHostingController<HomeBuiltInScreenRoot>] = [:]
    /// Where a screen stands between covers: a parent in no
    /// window, its view never loaded, so a parked hierarchy is
    /// neither drawn nor found by a walk of any window's tree.
    private static let parking = UIViewController()
    /// The door the next open is coming through, for the log:
    /// the card says so itself, everything else is the icon's
    /// own call (dock and folder included).
    private static var nextEntry = "icon"
    /// When the cover last stood whole, and whether the first
    /// push after a screen's birth has been logged: the bounded
    /// diagnostic that convicts what is left if a first page
    /// still flashes (a transition coordinator standing 80ms
    /// after the path write is an animation running; none, with
    /// the check itself arriving late, is the destination's
    /// first build eating the animation whole).
    private static var arrivedAt: [String: Date] = [:]
    private static var firstPushLogged: Set<String> = []
    /// The first arrival after a screen's birth, and when its
    /// first push may really run. The settling the container
    /// reports (`viewDidAppear` and the coordinator finished)
    /// is NOT the stack being ready to animate a push, and the
    /// device proved it the one way that cannot be argued with
    /// (2026-12-21, run #79, the queue already standing): a
    /// Sources card writes the store's path directly, no
    /// NavigationLink in between, so a tap inside the frozen
    /// window cannot reach the stack at all -- yet the first
    /// detail still flashed in. Either the tap landed after
    /// the unfreeze, or the replay at the settling was itself
    /// still inside the bad window; both say the same thing,
    /// that the settling signal fires before a first push can
    /// animate (the zoom spring's tail and the graph's first
    /// whole draw outlive the coordinator), and waiting a beat
    /// by hand was what made it slide. So the wait is the
    /// screen's, not the hand's: on the first arrival after
    /// birth only, a deeper path queues until this instant --
    /// the later of a floor from the arrival's start and a
    /// beat past the settling -- and until the cover is
    /// verifiably at rest (no coordinator on any ancestor, no
    /// layer animation or transform left on the way up),
    /// capped so a wrapper that never reads as rest can never
    /// hold a push for good. Later opens, which slide as they
    /// stand, are never held at all. Dates only, checked when
    /// a push is asked for and once when a queued one comes
    /// due: no timer standing, no polling, nothing resident.
    private static var arrivalStartedAt: [String: Date] = [:]
    private static var firstArrivalPending: Set<String> = []
    private static var pushReadyAt: [String: Date] = [:]

    static func noteEntry(_ entry: String) {
        nextEntry = entry
    }

    /// The screen's controller, made the first time and the same
    /// one every open after. Its root is never said again (see
    /// the file's head): `root` is used only to make it.
    static func controller(id: String,
                           root: HomeBuiltInScreenRoot) -> UIHostingController<HomeBuiltInScreenRoot> {
        let entry = nextEntry
        nextEntry = "icon"
        if let kept = controllers[id] {
            LCNavLog("[LCNav] keepalive reused id=%@ entry=%@ navDepth=%d parent=%@",
                     id, entry, navigationController(of: kept)?.viewControllers.count ?? -1,
                     kept.parent === parking ? "parking" : kept.parent == nil ? "NONE" : "cover")
            return kept
        }
        let made = UIHostingController(rootView: root)
        // The cover says how big the screen is, never the screen:
        // no preferred size of its own to argue with the frame
        // the container is given, and no ground of its own over
        // the cover's opaque one.
        made.sizingOptions = []
        made.view.backgroundColor = .clear
        // Stood at the glass's size and laid out whole, here,
        // before the cover's zoom is even asked for. Left to
        // itself, a fresh screen's graph — its navigation stack
        // and the controller under it included — was first built
        // inside the presentation transition, at whatever size
        // the container happened to be handed on the way, and the
        // first page pushed after that open flashed in instead
        // of sliding from the right (device, 2026-12-21, Settings
        // and Sources alike; every later open, the graph already
        // standing, slid as it should). One layout pass on the
        // one open that makes the screen, the work that open was
        // going to do inside the zoom anyway; nothing kept, no
        // timer, and a reused screen never pays it again.
        made.view.frame = MainWindow.window?.bounds ?? UIScreen.main.bounds
        made.view.layoutIfNeeded()
        controllers[id] = made
        firstPushLogged.remove(id)
        firstArrivalPending.insert(id)
        pushReadyAt[id] = nil
        LCNavLog("[LCNav] keepalive created id=%@ entry=%@ primed=%.0fx%.0f navDepth=%d",
                 id, entry, made.view.frame.width, made.view.frame.height,
                 navigationController(of: made)?.viewControllers.count ?? -1)
        return made
    }

    /// The screen started over: its card swiped away in the
    /// switcher (`HomeAppSwitcher.forgetBuiltIn`, the one door
    /// a swipe up takes), so the next open makes it fresh at
    /// level 1. The controller and the stack it was left on go
    /// together — either one kept would stand the old page back
    /// up. A screen standing on the glass is never forgotten
    /// here: its card cannot be swiped while it is up.
    static func forget(id: String) {
        // Settings' place is data outside its hierarchy now
        // (SettingsNavigationStore), so the card going must clear
        // that too — before the guard, because the path can stand
        // even where no controller does.
        if id == "settings" { SettingsNavigationStore.shared.reset() }
        // Sources' place is data outside its hierarchy too now
        // (SourcesNavigationStore: the detail, segment, source and
        // search), and goes with its card the same way.
        if id == "sources" { SourcesNavigationStore.shared.reset() }
        firstArrivalPending.remove(id)
        pushReadyAt[id] = nil
        arrivalStartedAt[id] = nil
        guard let kept = controllers.removeValue(forKey: id) else { return }
        kept.willMove(toParent: nil)
        kept.view.removeFromSuperview()
        kept.removeFromParent()
        LCNavLog("[LCNav] keepalive reset id=%@: card swiped away, screen and stack dropped whole", id)
    }

    // MARK: Borrowing and parking

    /// The kept screen into this cover's container, transferred
    /// from wherever it stands — the parking, ordinarily, or a
    /// cover still springing out when the next open lands, whose
    /// opaque ground is what the leaving cover keeps. The stack
    /// is answered in the same breath, before the cover is seen,
    /// so a screen found at its root never shows level 1 on its
    /// way to the page it was left on.
    static func attach(id: String, to container: UIViewController) {
        guard let kept = controllers[id], kept.parent !== container else { return }
        // Not arrived is frozen, on the first open exactly as on
        // every later one. A store starts live and a card swiped
        // away resets it live, so the first open alone used to
        // take navigation while the zoom was still landing — and
        // a push handed to a navigation controller inside its
        // presentation transition is the one UIKit does not
        // animate: the page flashed in, where a later open, frozen
        // from the last leaving until `viewDidAppear`, could only
        // be pushed once the cover stood whole and slid. That
        // asymmetry was the whole of the difference the hand could
        // reach; now there is none. Here and not in the stores,
        // because an iPad's Sources stands in no container and
        // would never be unfrozen.
        if id == "settings" { SettingsNavigationStore.shared.freeze(arriving: true) }
        if id == "sources" { SourcesNavigationStore.shared.freeze(arriving: true) }
        container.addChild(kept)
        kept.view.isHidden = false
        kept.view.alpha = 1
        kept.view.transform = .identity
        // A container SwiftUI has not sized yet must not stand
        // the primed screen back at nothing; its layout says the
        // real size the moment it has one.
        if !container.view.bounds.isEmpty {
            kept.view.frame = container.view.bounds
        }
        kept.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.view.addSubview(kept.view)
        kept.didMove(toParent: container)
        noteOpening(id: id)
    }

    /// The kept screen out of a cover being taken down, into the
    /// parking, before SwiftUI dismantles the container it stood
    /// in. Only from that container: a newer cover may already
    /// have taken the screen, and it goes where the hand asked.
    static func park(id: String, from container: UIViewController) {
        guard let kept = controllers[id], kept.parent === container else {
            LCNavLog("[LCNav] keepalive park skipped id=%@: not this cover's screen any more", id)
            return
        }
        parking.addChild(kept)
        kept.view.removeFromSuperview()
        kept.didMove(toParent: parking)
        LCNavLog("[LCNav] keepalive parked id=%@ navDepth=%d",
                 id, navigationController(of: kept)?.viewControllers.count ?? -1)
    }

    /// The cover settled (the container's answer, below), said
    /// for the log before the hand is given the path back: a
    /// first push that still flashed after this line, with the
    /// stack in the window at the glass's size and no coordinator
    /// standing, would be the destination's own first build and
    /// not the transition's, and `noteFirstPush` says which.
    ///
    /// The park-and-reattach cycle 1246239 ran here is gone
    /// whole: on device it fixed nothing (the flash stayed, and
    /// waiting a beat was what made it slide), and it tore the
    /// graph down and stood it back up at exactly the moment a
    /// fast hand taps -- a navigation controller rebuilt under
    /// the finger, a snapshot taken and a second layout paid,
    /// for no answer. What the fast tap needed was not a new
    /// stack but the old one at rest: the push queues in the
    /// store until this settling and slides then.
    /// The cover started arriving (`viewWillAppear`): the
    /// floor the first push's ready instant is measured from.
    static func noteArrivalStart(id: String) {
        arrivalStartedAt[id] = Date()
    }

    /// How long a deeper path must still queue before the stack
    /// can animate it: nothing, on every arrival but the first
    /// after birth and once that one's instant has passed with
    /// the cover at rest (see `pushReadyAt`). Asked only when a
    /// push is written or a queued one comes due.
    static func pushHoldRemaining(id: String) -> TimeInterval {
        guard let ready = pushReadyAt[id] else { return 0 }
        let now = Date()
        if now < ready { return ready.timeIntervalSince(now) }
        // Past the instant, the cover itself must also read as
        // at rest -- but only for a bounded beat: a wrapper
        // that keeps a transform or an animation of its own
        // must never be able to hold a push for good.
        if now < ready.addingTimeInterval(0.8), !coverAtRest(id: id) {
            return 0.05
        }
        pushReadyAt[id] = nil
        return 0
    }

    /// Seconds since this arrival started, for the push log:
    /// which side of the settling a fast tap really landed on.
    static func secondsSinceArrivalStart(id: String) -> TimeInterval {
        arrivalStartedAt[id].map { Date().timeIntervalSince($0) } ?? -1
    }

    /// No transition coordinator on the kept screen or any
    /// ancestor, and no layer animation or transform left on
    /// the views between it and the window: the zoom spring
    /// really finished, not merely reported finished. A screen
    /// in no window is not at rest either -- its push waits for
    /// the cap above rather than sliding over nothing.
    private static func coverAtRest(id: String) -> Bool {
        guard let kept = controllers[id],
              kept.viewIfLoaded?.window != nil else { return false }
        var controller: UIViewController? = kept
        while let current = controller {
            if current.transitionCoordinator != nil { return false }
            controller = current.parent
        }
        var view: UIView? = kept.viewIfLoaded
        while let current = view, !(current is UIWindow) {
            if !current.transform.isIdentity { return false }
            if let keys = current.layer.animationKeys(), !keys.isEmpty {
                return false
            }
            view = current.superview
        }
        return true
    }

    static func noteArrival(id: String, in container: UIViewController) {
        guard let kept = controllers[id] else { return }
        arrivedAt[id] = Date()
        if firstArrivalPending.remove(id) != nil {
            // The wait the hand used to pay by eye, said once:
            // a floor from the arrival's start (a settling that
            // fired early cannot shorten it) and a beat past
            // the settling itself, whichever is later.
            let floor = (arrivalStartedAt[id] ?? Date()).addingTimeInterval(1.05)
            let ready = max(floor, Date().addingTimeInterval(0.32))
            pushReadyAt[id] = ready
            LCNavLog("[LCNav] keepalive first arrival id=%@ settledAt=+%.2fs pushReadyIn=%.2fs atRest=%@",
                     id, secondsSinceArrivalStart(id: id),
                     ready.timeIntervalSinceNow,
                     coverAtRest(id: id) ? "yes" : "NO")
        }
        let nav = navigationController(of: kept)
        LCNavLog("[LCNav] keepalive settled id=%@ navDepth=%d navInWindow=%@ coordinator=%@ animations=%@ size=%.0fx%.0f",
                 id,
                 nav?.viewControllers.count ?? -1,
                 nav?.viewIfLoaded?.window != nil ? "yes" : "NO",
                 container.transitionCoordinator != nil ? "standing" : "none",
                 UIView.areAnimationsEnabled ? "on" : "OFF",
                 kept.view.frame.width, kept.view.frame.height)
    }

    /// The first page pushed after a screen's birth, logged once
    /// with one bounded check 80ms later (see `arrivedAt`): a
    /// coordinator standing then is the slide running; none is a
    /// push UIKit never animated, and the check's own lateness
    /// says whether the main thread was busy building the page
    /// through the animation instead.
    static func noteFirstPush(id: String) {
        guard !firstPushLogged.contains(id) else { return }
        firstPushLogged.insert(id)
        let written = Date()
        let sinceArrival = arrivedAt[id].map { written.timeIntervalSince($0) } ?? -1
        let nav = controllers[id].flatMap { navigationController(of: $0) }
        LCNavLog("[LCNav] keepalive first push id=%@ sinceArrival=%.2fs navDepth=%d navInWindow=%@ animations=%@",
                 id, sinceArrival, nav?.viewControllers.count ?? -1,
                 nav?.viewIfLoaded?.window != nil ? "yes" : "NO",
                 UIView.areAnimationsEnabled ? "on" : "OFF")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            let nav = controllers[id].flatMap { navigationController(of: $0) }
            LCNavLog("[LCNav] keepalive first push +%.0fms id=%@ navDepth=%d coordinator=%@",
                     Date().timeIntervalSince(written) * 1000, id,
                     nav?.viewControllers.count ?? -1,
                     nav?.transitionCoordinator != nil ? "RUNNING" : "none")
        }
    }

    /// Where the screen is opening, for the log: the typed path
    /// its store hands SwiftUI, already standing before the
    /// cover is seen. The UIKit mirror restore that stood here
    /// is gone whole -- two device rounds proved it cannot
    /// stick (an internal state that says root reconciles a
    /// hand-set stack back at the next update), both screens
    /// have stores, and the only ids that ever reach this file
    /// are those two, so it was unreachable code holding whole
    /// page controllers in memory between covers for nothing.
    private static func noteOpening(id: String) {
        LCNavLog("[LCNav] keepalive %@ opening on path=%@ navDepth=%d", id,
                 id == "settings" ? SettingsNavigationStore.shared.describedPath
                                  : SourcesNavigationStore.shared.describedPlace,
                 controllers[id].flatMap { navigationController(of: $0) }?.viewControllers.count ?? -1)
    }

    /// The screen's own navigation controller: the first in its
    /// hosting controller's tree, which on a phone is the one
    /// stack Settings or Sources stands in. A sheet either
    /// presents is presented, never a child, so it cannot be
    /// found here by mistake.
    private static func navigationController(of controller: UIViewController) -> UINavigationController? {
        if let nav = controller as? UINavigationController { return nav }
        for child in controller.children {
            if let nav = navigationController(of: child) { return nav }
        }
        return nil
    }

}

/// Settings or Sources with everything the window's root would
/// have handed it. A hosting controller of its own inherits
/// traits — the colour scheme the cover resolved, the size
/// classes, the safe area — but no SwiftUI environment at all,
/// so the root's injections are said again here, the scene
/// delegate included: SwiftUI hands that one to the window's
/// tree itself, and an app's page inside Settings reads it.
///
/// Said once, for the screen's whole life, so nothing in here
/// may be a snapshot of a value that changes: the appearance is
/// read from its observable in the body — the dark icons with
/// it, which the root gives as that very answer — and the edge
/// and the presented size cannot change on a phone, the only
/// place a screen is kept.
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
    let homeButtonEdge: HomeButtonEdge
    let presentedScreenSize: CGSize?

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
        .environment(\.prefersDarkAppIcons, systemAppearance.isDark)
        .environment(\.presentedScreenSize, presentedScreenSize)
        // The cover's own two, which stop at this hosting
        // controller's edge: the appearance the chosen theme
        // resolves to, read live so turning it in Appearance
        // redraws this hierarchy where it stands, and the brand
        // tint for buttons and links.
        .preferredColorScheme(systemAppearance.isDark ? .dark : .light)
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
                                presentedScreenSize: presentedScreenSize))
            // Whole, edge to edge, the way the navigation stack
            // stood in the cover itself: a representable is laid
            // out inside the safe area by default, which would
            // leave the bar under the status bar with no safe
            // area of its own to fold into. Full size, the
            // container's view takes the cover's insets and the
            // stack answers them exactly as before.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
    }
}

/// One cover's container for a kept screen: plain, fresh every
/// open, and the only thing SwiftUI is ever handed — so the
/// dismantle that takes the cover down takes this, never the
/// screen. It says when the screen starts to leave and when it
/// stands again, which are the moments the stack is taken and
/// answered; it holds nothing else and does no other work.
private final class HomeBuiltInContainerViewController: UIViewController {
    let id: String
    /// This arrival's settling, in its two halves. Neither alone
    /// is the cover at rest: `viewDidAppear` can land while the
    /// system's zoom coordinator still stands (and a push inside
    /// that coordinator is the unanimated one the hand saw), and
    /// the coordinator can finish a beat before the appearance
    /// is reported. The path is handed back -- and a push queued
    /// in the store replayed -- only when both have answered,
    /// one runloop turn on, so SwiftUI's own update for the
    /// landing has flushed and the stack the page slides over is
    /// finished, not finishing. Event-driven whole: no timer, no
    /// polling, and an unanimated open (the card) has no
    /// coordinator and settles at its appearance. The wait a fast
    /// tap ever pays is the rest of the zoom it tapped inside,
    /// never anything added past it.
    private var hasAppeared = false
    private var transitionPending = false
    private var hasSettled = false
    /// Bumped as the cover starts to leave, so a settling already
    /// queued on the runloop can never unfreeze a screen on its
    /// way out (or replay its push over the desktop).
    private var arrivalGeneration = 0

    init(id: String) {
        self.id = id
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Whole, whatever the cover has made of this container:
        // said in layout as well as by autoresizing, so a screen
        // attached while the container still stood at nothing
        // can never be left at a stale size. Nothing is not a
        // size: a container not yet sized leaves the primed
        // screen standing until it has one.
        guard !view.bounds.isEmpty else { return }
        for child in children where child.view.frame != view.bounds {
            child.view.frame = view.bounds
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        HomeBuiltInScreenKeepAlive.noteArrivalStart(id: id)
        // Arriving, whichever door: the first open was frozen
        // arriving at the attach, and a dismissal taken back was
        // frozen leaving -- a row tapped during the spring-back
        // deserves the same queue as one tapped during the zoom.
        if id == "settings" { SettingsNavigationStore.shared.freeze(arriving: true) }
        if id == "sources" { SourcesNavigationStore.shared.freeze(arriving: true) }
        registerTransitionIfNeeded()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        hasAppeared = true
        // A coordinator that only stood up after will-appear is
        // still the transition's own answer; none standing now
        // is a transition already over, whatever a completion
        // still in flight may say after.
        registerTransitionIfNeeded()
        LCNavLog("[LCNav] keepalive didAppear id=%@ coordinator=%@ pending=%@ animated=%@",
                 id, coverCoordinator != nil ? "standing" : "none",
                 transitionPending ? "yes" : "no", animated ? "yes" : "no")
        if coverCoordinator == nil { transitionPending = false }
        settleIfReady()
    }

    /// The cover's transition coordinator: this container is the
    /// SwiftUI cover's child, so the presentation and its
    /// coordinator live on an ancestor, not here (the guest
    /// cover's own walk).
    private var coverCoordinator: UIViewControllerTransitionCoordinator? {
        var current: UIViewController? = self
        while let controller = current {
            if let coordinator = controller.transitionCoordinator { return coordinator }
            current = controller.parent
        }
        return nil
    }

    private func registerTransitionIfNeeded() {
        guard !transitionPending, !hasSettled, let coordinator = coverCoordinator
        else { return }
        // Only a coordinator that took the completion is waited
        // on. Cancelled counts as finished: a dismissal taken
        // back leaves this screen standing, and its settling is
        // this same one.
        transitionPending = coordinator.animate(alongsideTransition: nil) { [weak self] context in
            guard let self else { return }
            self.transitionPending = false
            LCNavLog("[LCNav] keepalive transition finished id=%@ cancelled=%@ appeared=%@",
                     self.id, context.isCancelled ? "yes" : "no",
                     self.hasAppeared ? "yes" : "no")
            self.settleIfReady()
        }
    }

    private func settleIfReady() {
        guard hasAppeared, !transitionPending, !hasSettled,
              viewIfLoaded?.window != nil else { return }
        hasSettled = true
        let generation = arrivalGeneration
        // One runloop turn, not a delay: the landing's own SwiftUI
        // update and layout flush first, then the path goes back
        // and a queued push slides over the finished stack.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.arrivalGeneration == generation,
                  self.viewIfLoaded?.window != nil else { return }
            self.view.layoutIfNeeded()
            HomeBuiltInScreenKeepAlive.noteArrival(id: self.id, in: self)
            if self.id == "settings" { SettingsNavigationStore.shared.unfreeze() }
            if self.id == "sources" { SourcesNavigationStore.shared.unfreeze() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        // Before anything else answers the leaving: the path
        // frozen where the hand left it, any queued push dropped
        // with the leaving (the store's own terms), this arrival
        // voided so nothing queued on the runloop can settle a
        // screen on its way out.
        arrivalGeneration += 1
        hasAppeared = false
        transitionPending = false
        hasSettled = false
        if id == "settings" { SettingsNavigationStore.shared.freeze() }
        if id == "sources" { SourcesNavigationStore.shared.freeze() }
        super.viewWillDisappear(animated)
    }
}

/// The borrowing itself. SwiftUI parents the container to the
/// cover and dismantles it as the cover goes; the kept screen
/// is transferred into it on the way in and out of it, into the
/// parking, in the dismantle — never dismantled, never
/// parentless, its root never said again. An update does
/// nothing at all: everything the screen follows, it follows
/// live from inside.
private struct HomeBuiltInKeptScreen: UIViewControllerRepresentable {
    let id: String
    let root: HomeBuiltInScreenRoot

    func makeUIViewController(context: Context) -> HomeBuiltInContainerViewController {
        _ = HomeBuiltInScreenKeepAlive.controller(id: id, root: root)
        let container = HomeBuiltInContainerViewController(id: id)
        HomeBuiltInScreenKeepAlive.attach(id: id, to: container)
        return container
    }

    func updateUIViewController(_ container: HomeBuiltInContainerViewController,
                                context: Context) {}

    static func dismantleUIViewController(_ container: HomeBuiltInContainerViewController,
                                          coordinator: Void) {
        HomeBuiltInScreenKeepAlive.park(id: container.id, from: container)
    }
}
