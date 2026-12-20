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
//  and cleared on the same doors, so the mirror restore below is
//  asked of neither screen.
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
/// "sources"), and the stack each was last left standing on.
/// Main thread whole, like the switcher and the covers that ask.
enum HomeBuiltInScreenKeepAlive {
    private static var controllers: [String: UIHostingController<HomeBuiltInScreenRoot>] = [:]
    /// The pages a screen was left on, root first, held whole so
    /// a hierarchy stood back at its root between covers can be
    /// given its pages again. Written as the screen starts to
    /// leave, dropped with its card.
    private static var leftStacks: [String: [UIViewController]] = [:]
    /// Where a screen stands between covers: a parent in no
    /// window, its view never loaded, so a parked hierarchy is
    /// neither drawn nor found by a walk of any window's tree.
    private static let parking = UIViewController()
    /// The door the next open is coming through, for the log:
    /// the card says so itself, everything else is the icon's
    /// own call (dock and folder included).
    private static var nextEntry = "icon"
    /// Screens whose graph was born in the cover now standing:
    /// made in `makeUIViewController`, first built in a window
    /// inside the zoom transition, and never yet through the
    /// park-and-reattach every later open goes through. That is
    /// the one structural difference left between a first open
    /// (first page flashes in, device 2026-12-21, freeze and
    /// priming already in) and a later one (slides): no
    /// animation suppression stands anywhere on this path (no
    /// `performWithoutAnimation`, no disabled `CATransaction`
    /// left open, no `disablesAnimations` but the unanimated
    /// close under the cards), the path is frozen until
    /// `viewDidAppear` so no tap lands inside the transition,
    /// and Settings pushes by `NavigationLink(value:)` where
    /// Sources writes its path by hand, so the write's form is
    /// not the common factor either. What is common is a
    /// navigation controller SwiftUI stood up during a
    /// presentation transition and has never taken down and
    /// stood back up. `noteArrival` gives it exactly that one
    /// cycle, once, under a snapshot.
    private static var bornThisCover: Set<String> = []
    /// When the cover last stood whole, and whether the first
    /// push after a screen's birth has been logged: the bounded
    /// diagnostic that convicts what is left if a first page
    /// still flashes (a transition coordinator standing 80ms
    /// after the path write is an animation running; none, with
    /// the check itself arriving late, is the destination's
    /// first build eating the animation whole).
    private static var arrivedAt: [String: Date] = [:]
    private static var firstPushLogged: Set<String> = []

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
            LCNavLog("[LCNav] keepalive reused id=%@ entry=%@ navDepth=%d leftDepth=%d parent=%@",
                     id, entry, navigationController(of: kept)?.viewControllers.count ?? -1,
                     leftStacks[id]?.count ?? 0,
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
        bornThisCover.insert(id)
        firstPushLogged.remove(id)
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
        leftStacks[id] = nil
        bornThisCover.remove(id)
        // Settings' place is data outside its hierarchy now
        // (SettingsNavigationStore), so the card going must clear
        // that too — before the guard, because the path can stand
        // even where no controller does.
        if id == "settings" { SettingsNavigationStore.shared.reset() }
        // Sources' place is data outside its hierarchy too now
        // (SourcesNavigationStore: the detail, segment, source and
        // search), and goes with its card the same way.
        if id == "sources" { SourcesNavigationStore.shared.reset() }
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
        if id == "settings" { SettingsNavigationStore.shared.freeze() }
        if id == "sources" { SourcesNavigationStore.shared.freeze() }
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
        restoreStack(id: id, at: "attach")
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
        // The stack as the screen started to leave is the truth
        // (`noteStack` at will-disappear); by dismantle a reset
        // may already have stood it at its root, so a shallower
        // reading here never overwrites a deeper one.
        if let nav = navigationController(of: kept),
           nav.viewControllers.count > (leftStacks[id]?.count ?? 0) {
            leftStacks[id] = nav.viewControllers
        }
        parking.addChild(kept)
        kept.view.removeFromSuperview()
        kept.didMove(toParent: parking)
        LCNavLog("[LCNav] keepalive parked id=%@ navDepth=%d leftDepth=%d",
                 id, navigationController(of: kept)?.viewControllers.count ?? -1,
                 leftStacks[id]?.count ?? 0)
    }

    /// The cover stood whole (`viewDidAppear`), said for the log
    /// before the hand is given the path back: a first push that
    /// still flashed after this line, with the stack in the
    /// window at the glass's size, would be the stack's own
    /// making and not the transition's, and the next round
    /// should not have to guess which.
    /// Returns true when the first-arrival cycle below has taken
    /// the unfreeze over, so the container does not hand the path
    /// to the hand mid-cycle.
    @discardableResult
    static func noteArrival(id: String, in container: UIViewController) -> Bool {
        guard let kept = controllers[id] else { return false }
        arrivedAt[id] = Date()
        let nav = navigationController(of: kept)
        LCNavLog("[LCNav] keepalive arrived id=%@ born=%@ navDepth=%d navInWindow=%@ coordinator=%@ animations=%@ size=%.0fx%.0f",
                 id, bornThisCover.contains(id) ? "yes" : "no",
                 nav?.viewControllers.count ?? -1,
                 nav?.viewIfLoaded?.window != nil ? "yes" : "NO",
                 container.transitionCoordinator != nil ? "standing" : "none",
                 UIView.areAnimationsEnabled ? "on" : "OFF",
                 kept.view.frame.width, kept.view.frame.height)
        // The one cycle a later open has always had and a first
        // open never has (see `bornThisCover`): parked out of the
        // window for a single runloop turn, then attached again
        // exactly as the next cover would attach it, so the
        // navigation controller SwiftUI stood up inside the zoom
        // is taken down and stood back up at rest before the hand
        // can push over it. Under a snapshot of itself, interaction
        // off for that one turn, path still frozen throughout, so
        // nothing is seen, no tap is refused, and the place (root,
        // the only place a newborn screen can stand) cannot move.
        // Once per screen per run, one snapshot dropped in the
        // same turn it was taken, no timer standing.
        guard bornThisCover.contains(id),
              (nav?.viewControllers.count ?? 0) <= 1,
              container.viewIfLoaded?.window != nil,
              let still = kept.view.snapshotView(afterScreenUpdates: false)
        else { return false }
        bornThisCover.remove(id)
        still.frame = container.view.bounds
        still.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.view.addSubview(still)
        container.view.isUserInteractionEnabled = false
        park(id: id, from: container)
        DispatchQueue.main.async {
            defer {
                still.removeFromSuperview()
                container.view.isUserInteractionEnabled = true
            }
            // Gone inside the one turn: the screen stays parked,
            // which is where a closed cover leaves it anyway, and
            // the path stays frozen for the next arrival.
            guard container.viewIfLoaded?.window != nil else {
                LCNavLog("[LCNav] keepalive first-arrival cycle dropped id=%@: cover already gone", id)
                return
            }
            attach(id: id, to: container)
            container.view.layoutIfNeeded()
            arrivedAt[id] = Date()
            let nav = controllers[id].flatMap { navigationController(of: $0) }
            LCNavLog("[LCNav] keepalive first-arrival cycle done id=%@ navDepth=%d navInWindow=%@ animations=%@",
                     id, nav?.viewControllers.count ?? -1,
                     nav?.viewIfLoaded?.window != nil ? "yes" : "NO",
                     UIView.areAnimationsEnabled ? "on" : "OFF")
            if id == "settings" { SettingsNavigationStore.shared.unfreeze() }
            if id == "sources" { SourcesNavigationStore.shared.unfreeze() }
        }
        return true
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

    // MARK: The stack, in UIKit's own terms

    /// The pages the hand is leaving, taken as the screen starts
    /// to go — an interactive dismissal's first frame, the
    /// unanimated close under the cards, a sheet over it — while
    /// the navigation controller still certainly stands where it
    /// was left. Always the whole answer, root included: a
    /// screen the person themselves backed out to level 1 is
    /// left at level 1, and no older stack may stand it back up.
    static func noteStack(id: String) {
        guard let kept = controllers[id],
              let nav = navigationController(of: kept) else {
            LCNavLog("[LCNav] keepalive noteStack id=%@: NO navigation controller found", id)
            return
        }
        leftStacks[id] = nav.viewControllers
        LCNavLog("[LCNav] keepalive left id=%@ depth=%d pages=%@",
                 id, nav.viewControllers.count, describe(nav.viewControllers))
    }

    /// The left pages stood back if the hierarchy is found
    /// shallower than it was left — the floor under a hierarchy
    /// SwiftUI stood at its root between covers. The current
    /// root is kept and only the pages over it are given back,
    /// unanimated; an intact stack, or one deeper than left, is
    /// not touched at all. Asked at attach, as the cover appears
    /// and once it has, because a reset can land at any of those
    /// and the log should say which.
    static func restoreStack(id: String, at moment: String) {
        // Never Settings or Sources: either second level is the
        // typed path SwiftUI is handed (SettingsNavigationStore,
        // SourcesNavigationStore), already standing before this
        // cover is seen. The UIKit restore below is what two device
        // rounds proved cannot stick — the navigation controller is
        // SwiftUI's mirror, and an internal state that says root
        // reconciles a hand-set stack back to root at the next
        // update — so over a path-bound stack it could only fight
        // the truth. It stands for a built-in screen that has no
        // store yet, and there is none today.
        if id == "settings" || id == "sources" {
            if moment == "attach" {
                LCNavLog("[LCNav] keepalive %@ opening on path=%@ navDepth=%d", id,
                         id == "settings" ? SettingsNavigationStore.shared.describedPath
                                          : SourcesNavigationStore.shared.describedPlace,
                         controllers[id].flatMap { navigationController(of: $0) }?.viewControllers.count ?? -1)
            }
            return
        }
        guard let kept = controllers[id],
              let left = leftStacks[id], left.count > 1,
              let nav = navigationController(of: kept),
              let root = nav.viewControllers.first else { return }
        guard nav.viewControllers.count < left.count else {
            if moment == "attach" {
                LCNavLog("[LCNav] keepalive intact id=%@ depth=%d pages=%@",
                         id, nav.viewControllers.count, describe(nav.viewControllers))
            }
            return
        }
        LCNavLog("[LCNav] keepalive RESET id=%@ at=%@ foundDepth=%d leftDepth=%d pages=%@; standing the left pages back",
                 id, moment, nav.viewControllers.count, left.count, describe(left))
        nav.setViewControllers([root] + left.dropFirst(), animated: false)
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

    private static func describe(_ pages: [UIViewController]) -> String {
        pages.map { $0.navigationItem.title ?? $0.title ?? String(describing: type(of: $0)) }
            .joined(separator: " > ")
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
        HomeBuiltInScreenKeepAlive.restoreStack(id: id, at: "willAppear")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // A reset landing with the appearance itself, answered
        // once where it stands rather than watched for.
        HomeBuiltInScreenKeepAlive.restoreStack(id: id, at: "didAppear")
        // Laid out whole at the size it landed at, before the
        // hand can push anything: the stack a first page slides
        // over is never one still settling out of the zoom.
        view.layoutIfNeeded()
        let cycleTookUnfreeze = HomeBuiltInScreenKeepAlive.noteArrival(id: id, in: self)
        // Fully arrived: Settings' path is the hand's again. Here
        // and not at will-appear, so a graph stood back up during
        // the zoom cannot empty the binding on its way in. A
        // cancelled dismissal lands here too, so a swipe taken
        // back never leaves the path frozen.
        if !cycleTookUnfreeze {
            if id == "settings" { SettingsNavigationStore.shared.unfreeze() }
            if id == "sources" { SourcesNavigationStore.shared.unfreeze() }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        // Before anything else answers the leaving: Settings'
        // path frozen where the hand left it — every write from
        // here to the next full arrival is SwiftUI tearing its
        // graph down or standing it up, never navigation — and
        // the pages as they stand, this instant.
        if id == "settings" { SettingsNavigationStore.shared.freeze() }
        if id == "sources" { SourcesNavigationStore.shared.freeze() }
        HomeBuiltInScreenKeepAlive.noteStack(id: id)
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
