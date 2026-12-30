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
//  is transferred, parent to parent, to the graph owner
//  (`HomeBuiltInSwiftUIGraphOwner`, below) that is in no
//  window before the container is dismantled —
//  never dismantled itself, never parentless, and never in a
//  window's tree while away, so the edge driver's walk for a
//  pushed navigation (`hasPushedNavigation`, every window)
//  cannot find a graph-owned screen and yield a desktop or guest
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
//  kept controller still earns its place — the rest of a screen
//  already opened, where the graph does survive — but neither
//  where Settings stands nor how far down it was left is asked
//  of it any more (the scroll is data here too, 2026-12-21,
//  see `keptScrollOffsets`). The second level is a typed path held outside the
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
//  place to return to. Graph-owned between covers, the
//  hierarchy is in no window, draws nothing and its tasks
//  and subscriptions follow its disappearance, so what it costs is the resident views of a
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
    /// The explicit owner of each screen's SwiftUI graph
    /// between covers (see the type below). Load-bearing,
    /// not storage: parentless, the hosting controller is
    /// dismantled with its cover, @State and all, and the
    /// next open pays a rebuilt graph's first-push flash.
    private static let swiftUIGraphOwner = HomeBuiltInSwiftUIGraphOwner()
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
    /// When this arrival started, for the push log. There is
    /// deliberately no timed first-push hold beside it any
    /// more: the floor that stood here (arrival +1.05s,
    /// settling +0.32s, then at-rest re-asked in 50ms beats)
    /// queued taps made over a cover already standing whole
    /// and replayed them a beat late (device log: QUEUED
    /// at=+1.19s frozen=no hold=0.13s), which is the dead
    /// beat the sideways slide lived in. What the device had
    /// actually proved (2026-12-21) is that the settling
    /// SIGNAL -- viewDidAppear plus coordinator finished --
    /// can fire before the cover is at rest, the zoom
    /// spring's tail outliving its coordinator. So readiness
    /// is answered where it is owned: the container's
    /// settling does not unfreeze (or replay a queued push)
    /// until `coverAtRest` reads true, bounded by a cap so a
    /// wrapper that never reads as rest can never hold a
    /// screen frozen for good. A tap after that pushes at
    /// once; a tap before it queues in the store and replays
    /// at the same instant the hand would have seen the
    /// cover land. No clock stands in for the cover's state.
    private static var arrivalStartedAt: [String: Date] = [:]
    /// How far down each page was left, by screen id then page
    /// key (see `scrollPages`): the distance from the page's
    /// top, `contentOffset.y + adjustedContentInset.top`, so a
    /// large title or a safe area that stands differently at
    /// the next open cannot shift the place. This is the one
    /// part of "left is left" the stores never carried (device,
    /// 2026-12-21: a second level scrolled down, home by the
    /// right edge, and the icon and the card alike reopened it
    /// at the top). The path survived because it is data handed
    /// back; the scroll was only ever the graph-owned
    /// graph's, and a graph owned in no window is rebuilt
    /// at its top exactly as it was rebuilt at its root. So the scroll is data
    /// too, taken as the cover starts to leave and stood back
    /// on the way in, cleared only with the card. A few numbers
    /// for the run of the app: no timer, no polling, no
    /// observer standing -- the restore rides the arrival's
    /// own events and ends with its settling.
    private static var keptScrollOffsets: [String: [String: CGFloat]] = [:]
    /// The page keys this arrival still owes a place, by screen
    /// id. Armed at the attach and at will-appear, answered on
    /// every layout pass until the settling, because nobody
    /// can say which pass SwiftUI rebuilds the page in, or
    /// whether it stands its own top back over an offset set
    /// before the graph was whole. A page the hand grabs
    /// mid-arrival is dropped from here at once: the hand owns
    /// a scroll it is holding, never this.
    private static var pendingScrollRestore: [String: Set<String>] = [:]
    /// When the owed places were armed, by screen id: the
    /// bound `applyScrollRestore` answers past the settling.
    /// Armed, not arrival-started -- the attach arms before
    /// will-appear says the arrival began, and the previous
    /// arrival's start would read as a bound already blown.
    private static var pendingScrollArmedAt: [String: Date] = [:]
    /// Whether this leaving's scroll was already taken at
    /// will-disappear, while the graph was certainly whole, so
    /// the graph-owner fallback can never overwrite it with a
    /// graph SwiftUI has already stood back at its top.
    private static var scrollCapturedThisLeaving: Set<String> = []
    /// Page keys whose restore has been logged this arrival,
    /// and a reentrancy floor: standing an offset can make a
    /// lazy list materialise and lay out again inside the very
    /// layout pass that asked.
    private static var scrollRestoreLogged: [String: Set<String>] = [:]
    private static var isApplyingScrollRestore = false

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
                     swiftUIGraphOwner.owns(kept) ? "graph-owner"
                         : kept.parent == nil ? "NONE" : "cover")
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
        arrivalStartedAt[id] = nil
        // The scroll goes with the card too, before the guard
        // for the stores' reason: a screen started over stands
        // at level 1 AND at its top, never level 1 half way down
        // a page from before the swipe.
        keptScrollOffsets[id] = nil
        pendingScrollRestore[id] = nil
        pendingScrollArmedAt[id] = nil
        scrollRestoreLogged[id] = nil
        scrollCapturedThisLeaving.remove(id)
        guard let kept = controllers.removeValue(forKey: id) else { return }
        kept.willMove(toParent: nil)
        kept.view.removeFromSuperview()
        kept.removeFromParent()
        LCNavLog("[LCNav] keepalive reset id=%@: card swiped away, screen and stack dropped whole", id)
    }

    /// Whether the kept screen for `id` stands in this
    /// container now: the leaving answers only from the
    /// container the screen is really in.
    static func isKept(id: String, in container: UIViewController) -> Bool {
        controllers[id]?.parent === container
    }

    // MARK: Borrowing and graph ownership

    /// The kept screen into this cover's container, transferred
    /// from wherever it stands — the graph owner, ordinarily, or a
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
        // The scroll owed, armed and first answered here, before
        // the cover is seen: one layout pass (the work the
        // presentation was about to do anyway) so a graph that
        // rebuilds off-window already stands where it was left
        // in the zoom's first frame, never at its top with a jump
        // after. A graph that only rebuilds in the window is
        // answered by the container's layout passes instead,
        // still inside the zoom, while the screen is icon-small
        // to half grown. Nothing owed, nothing paid.
        armScrollRestore(id: id)
        if pendingScrollRestore[id]?.isEmpty == false {
            kept.view.layoutIfNeeded()
            applyScrollRestore(id: id)
        }
        noteOpening(id: id)
    }

    /// The kept screen out of a cover being taken down, into
    /// the graph owner's ownership, before SwiftUI dismantles
    /// the container it stood in. Only from that container: a
    /// newer cover may already have taken the screen, and it
    /// goes where the hand asked.
    static func transferToGraphOwner(id: String, from container: UIViewController) {
        guard let kept = controllers[id], kept.parent === container else {
            LCNavLog("[LCNav] keepalive graph-owner transfer skipped id=%@: "
                     + "not this cover's screen any more", id)
            return
        }
        // A cover taken down without a will-disappear (the
        // switcher's pause dismantling it outright) still owes
        // its scroll, taken here while the screen is this
        // cover's. A leaving already captured is never re-taken:
        // by now SwiftUI may have stood the graph back at its top.
        if !scrollCapturedThisLeaving.contains(id) {
            captureScroll(id: id)
        }
        // The same leaving owes the store its freeze. The
        // container's will-disappear is the ordinary door, but a
        // dismantle that never sent one left the store live
        // while SwiftUI stood the graph-owned hierarchy back at
        // its root -- and that housekeeping write, unfrozen, was
        // accepted as the hand's, so the screen reopened at
        // level 1 with its place erased by the very teardown
        // meant to keep it. Frozen here, on every transfer, the
        // next attach freezes arriving and the settling
        // unfreezes, exactly as a will-disappear leaving does.
        // A screen a newer cover already took never reaches
        // here: the guard above is that screen's.
        if id == "settings" { SettingsNavigationStore.shared.freeze() }
        if id == "sources" { SourcesNavigationStore.shared.freeze() }
        pendingScrollRestore[id] = nil
        pendingScrollArmedAt[id] = nil
        swiftUIGraphOwner.takeOwnership(of: kept)
        LCNavLog("[LCNav] keepalive graph-owned id=%@ navDepth=%d",
                 id, navigationController(of: kept)?.viewControllers.count ?? -1)
    }

    /// The cover started arriving (`viewWillAppear`): the
    /// floor the first push's ready instant is measured from.
    static func noteArrivalStart(id: String) {
        arrivalStartedAt[id] = Date()
    }

    /// Seconds since this arrival started, for the push log:
    /// which side of the settling a fast tap really landed on.
    static func secondsSinceArrivalStart(id: String) -> TimeInterval {
        arrivalStartedAt[id].map { Date().timeIntervalSince($0) } ?? -1
    }

    /// No transition coordinator on the kept screen or any
    /// ancestor, and no layer animation, transform, or
    /// presentation-layer drift left on the views between it
    /// and the window: the zoom spring really finished, not
    /// merely reported finished. The presentation layer is
    /// asked as well as the animation keys, because a spring
    /// in its tail can have shed its key while the picture is
    /// still travelling the last points -- and a push slid
    /// over that tail is the sideways sway the hand saw. A
    /// screen in no window is not at rest either; the
    /// settling's cap bounds the wait either way.
    static func coverAtRest(id: String) -> Bool {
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
            if let shown = current.layer.presentation() {
                let model = current.layer
                if abs(shown.transform.m11 - model.transform.m11) > 0.001
                    || abs(shown.transform.m22 - model.transform.m22) > 0.001
                    || abs(shown.position.x - model.position.x) > 0.5
                    || abs(shown.position.y - model.position.y) > 0.5
                    || abs(shown.bounds.width - model.bounds.width) > 0.5
                    || abs(shown.bounds.height - model.bounds.height) > 0.5 {
                    return false
                }
            }
            view = current.superview
        }
        return true
    }

    static func noteArrival(id: String, in container: UIViewController) {
        // Log only (and the first-push log's floor): with the
        // diagnostic log off, no navigation walk and no
        // at-rest walk runs on an ordinary open.
        guard LCSharedUtils.diagnosticLogEnabled(),
              let kept = controllers[id] else { return }
        arrivedAt[id] = Date()
        let nav = navigationController(of: kept)
        LCNavLog("[LCNav] keepalive settled id=%@ at=+%.2fs navDepth=%d navInWindow=%@ coordinator=%@ atRest=%@ animations=%@ size=%.0fx%.0f",
                 id, secondsSinceArrivalStart(id: id),
                 nav?.viewControllers.count ?? -1,
                 nav?.viewIfLoaded?.window != nil ? "yes" : "NO",
                 container.transitionCoordinator != nil ? "standing" : "none",
                 coverAtRest(id: id) ? "yes" : "NO",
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
        guard LCSharedUtils.diagnosticLogEnabled(),
              !firstPushLogged.contains(id) else { return }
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

    // MARK: The scroll each page was left at

    /// The pages whose scroll is kept, as the store says the
    /// screen stands: the root and every typed page over it,
    /// each by its place in the navigation stack and a key
    /// naming the page itself -- the pages are taken by stack
    /// index, never "the top one", so a place is only ever
    /// stood back onto the very page it was taken from.
    /// Sources' list is keyed by the segment, source and search
    /// it was left under for the same reason; the search text is
    /// in the key and, as everywhere, never in the log (the
    /// label is what the log says).
    private static func scrollPages(id: String) -> [(index: Int, key: String, label: String)] {
        // An AddOn page keeps no scroll here: its controller
        // is kept whole, scroll and all, where the built-ins'
        // graphs are rebuilt at their tops and owe this. Its
        // place is its own to keep, as its stack is.
        guard id == "settings" || id == "sources" else {
            return []
        }
        if id == "settings" {
            var pages = [(index: 0, key: "root", label: "root")]
            for (offset, page) in SettingsNavigationStore.shared.path.enumerated() {
                pages.append((index: offset + 1,
                              key: "page:\(String(describing: page))",
                              label: String(describing: page)))
            }
            return pages
        }
        let store = SourcesNavigationStore.shared
        var pages = [(index: 0,
                      key: "list:\(store.segment):\(store.selectedSource ?? ""):\(store.query)",
                      label: "list segment=\(store.segment)")]
        for (offset, route) in store.path.enumerated() {
            pages.append((index: offset + 1,
                          key: route.isVersionPage
                              ? "version:\(route.bundleID):\(route.version ?? ""):\(route.buildVersion ?? "")"
                              : "detail:\(route.bundleID):\(route.sourceAddress ?? "")",
                          label: route.isVersionPage
                              ? "version \(route.bundleID)"
                              : "detail \(route.bundleID)"))
        }
        return pages
    }

    /// One page's main vertical scroll: the largest scroll view
    /// standing at least half the page each way. Every page here
    /// is one such thing whole -- a SwiftUI `List` is a
    /// collection view, a `ScrollView` a scroll view, which is
    /// the whole of why this is said in UIKit once instead of
    /// page by page in SwiftUI (and `scrollPosition`'s offset
    /// form is iOS 18 against this app's 17.5). Half the page
    /// each way is what leaves the rest out: the screenshots'
    /// and chips' horizontal strips are short, the Apps alphabet
    /// index is narrow, a text view is neither. Hidden subtrees
    /// are not walked; the page's own view is, whatever the
    /// navigation controller has made of a covered root.
    private static func mainScrollView(in page: UIView) -> UIScrollView? {
        var best: UIScrollView?
        func walk(_ view: UIView) {
            for subview in view.subviews where !subview.isHidden {
                if let scroll = subview as? UIScrollView,
                   !(scroll is UITextView),
                   scroll.isScrollEnabled,
                   scroll.bounds.width >= page.bounds.width / 2,
                   scroll.bounds.height >= page.bounds.height / 2 {
                    if scroll.bounds.width * scroll.bounds.height
                        > (best.map { $0.bounds.width * $0.bounds.height } ?? 0) {
                        best = scroll
                    }
                    // Never inside a page-sized scroll: what stands
                    // in its cells (a screenshots strip, a text
                    // field) is not the page's place, and not walking
                    // a list's cells is what keeps this cheap on
                    // every layout pass of an arrival.
                    continue
                }
                walk(subview)
            }
        }
        guard !page.bounds.isEmpty else { return nil }
        walk(page)
        return best
    }

    /// The screen's page controllers by stack index, where the
    /// stack really stands that deep and the page's view was
    /// ever loaded. A stack SwiftUI has not rebuilt yet simply
    /// has no second level to answer this pass; the next layout
    /// asks again.
    private static func scrollView(id: String, index: Int) -> UIScrollView? {
        guard let kept = controllers[id],
              let nav = navigationController(of: kept),
              nav.viewControllers.indices.contains(index),
              let page = nav.viewControllers[index].viewIfLoaded
        else { return nil }
        return mainScrollView(in: page)
    }

    /// The cover starting to leave (or being dismantled without
    /// one): each kept page's distance from its top, taken while
    /// the graph is whole. A page left at its top keeps nothing
    /// -- the top is what a rebuilt graph does unaided -- and a
    /// page whose scroll cannot be found keeps whatever it had,
    /// never a made-up top. Pages not in the stack are untouched:
    /// their places are only ever answered when the store says
    /// the screen stands on them again, and standing there means
    /// this leaving captured them fresh first.
    static func captureScroll(id: String) {
        scrollCapturedThisLeaving.insert(id)
        for page in scrollPages(id: id) {
            guard let scroll = scrollView(id: id, index: page.index) else {
                LCNavLog("[LCNav] keepalive scroll capture id=%@ page=%@ NO scroll view found",
                         id, page.label)
                continue
            }
            let distance = scroll.contentOffset.y + scroll.adjustedContentInset.top
            // A place still owed its restore is not the hand's
            // place: the graph rebuilt at its top, or content
            // too short to reach where it was left, and this
            // leaving came before the restore could stand it
            // back. Capturing that top whole would erase the
            // kept place with the very act meant to keep it --
            // the fast open-close, and the list that came back
            // shorter, both reopened at the top from here. The
            // kept value stands until a capture the hand
            // really scrolled to replaces it.
            if pendingScrollRestore[id]?.contains(page.key) == true,
               let kept = keptScrollOffsets[id]?[page.key],
               distance < kept - 0.5 {
                LCNavLog("[LCNav] keepalive scroll capture id=%@ page=%@ kept=%.0f over standing=%.0f: restore still owed",
                         id, page.label, kept, distance)
                continue
            }
            if distance > 0.5 {
                keptScrollOffsets[id, default: [:]][page.key] = distance
            } else {
                keptScrollOffsets[id]?[page.key] = nil
            }
            LCNavLog("[LCNav] keepalive scroll captured id=%@ page=%@ distance=%.0f content=%.0f",
                     id, page.label, distance, scroll.contentSize.height)
        }
    }

    /// This arrival owes the places of the pages the store says
    /// it stands on, where a place was kept. Said at the attach
    /// and again at will-appear (a dismissal taken back arrives
    /// without an attach; its offsets never moved, so the answer
    /// is a no-op). A fresh push after the settling is never
    /// owed anything: the pending set ends with the arrival, so
    /// a page opened by hand opens at its top as it should.
    static func armScrollRestore(id: String) {
        // Arriving is not leaving, whatever will-disappear a
        // taken-back dismissal or a sheet went through: the next
        // dismantle without one must be free to capture fresh.
        scrollCapturedThisLeaving.remove(id)
        let owed = Set(scrollPages(id: id).map { $0.key }
            .filter { keptScrollOffsets[id]?[$0] != nil })
        guard !owed.isEmpty else { return }
        if pendingScrollRestore[id]?.isEmpty != false {
            scrollRestoreLogged[id] = []
            pendingScrollArmedAt[id] = Date()
        }
        pendingScrollRestore[id] = owed
    }

    /// Stand every owed page back where it was left, clamped to
    /// what its content now allows. Called on the arrival's own
    /// events only -- the attach, each layout pass, did-appear,
    /// the settling -- and a no-op the moment nothing is owed or
    /// every page already stands right, so a layout pass in
    /// ordinary use pays one dictionary look. Re-answered rather
    /// than once-and-done because the passes disagree about what
    /// is true: off-window the insets are not the window's, a
    /// lazy list's content may not stand whole yet, and SwiftUI
    /// rebuilding the graph may stand its top back over an early
    /// answer. The distance kept is against the top inset, so
    /// each pass simply says the same place in that pass's terms,
    /// and the settling is the last word. Content that came back
    /// shorter (a source refreshed, apps gone) clamps to its new
    /// bottom rather than standing past it; content that changed
    /// shape at the same height keeps the distance, which may no
    /// longer be the same row -- the ceiling of an offset, said
    /// plainly, where a row anchor would need every page's ids.
    static func applyScrollRestore(id: String) {
        guard let owed = pendingScrollRestore[id], !owed.isEmpty,
              !isApplyingScrollRestore else { return }
        // Bounded past the settling: a page whose content had
        // not stood whole by then keeps its place owed into the
        // layout passes that follow (`finishScrollRestore`), but
        // an arrival minutes old owes nothing -- a place stood
        // back under a hand long settled is a jump, not a
        // restore. The hand grabbing the page drops it sooner,
        // below, on the pass it is grabbed.
        if let armedAt = pendingScrollArmedAt[id],
           Date().timeIntervalSince(armedAt) > 4 {
            pendingScrollRestore[id] = nil
            pendingScrollArmedAt[id] = nil
            LCNavLog("[LCNav] keepalive scroll restore id=%@: dropped, arrival past its bound", id)
            return
        }
        isApplyingScrollRestore = true
        defer { isApplyingScrollRestore = false }
        // A page the screen no longer stands on (the hand
        // backed out, a queued push landed) is owed nothing:
        // its key leaves with the place it named, never stood
        // onto whatever page now holds its stack index.
        let standingKeys = Set(scrollPages(id: id).map { $0.key })
        pendingScrollRestore[id] = owed.intersection(standingKeys)
        for page in scrollPages(id: id) where owed.contains(page.key) {
            guard let kept = keptScrollOffsets[id]?[page.key],
                  let scroll = scrollView(id: id, index: page.index),
                  scroll.bounds.height > 0
            else { continue }
            // A covered root the stack rebuilt but never laid out
            // (the list under a detail): asked once a pass, so its
            // place can be stood back before the hand backs out to
            // it, not only the page on the glass.
            if scroll.contentSize.height <= 0 { scroll.layoutIfNeeded() }
            guard scroll.contentSize.height > 0 else { continue }
            // The hand grabbed it mid-arrival: theirs, from here.
            if scroll.isTracking || scroll.isDragging {
                pendingScrollRestore[id]?.remove(page.key)
                LCNavLog("[LCNav] keepalive scroll restore id=%@ page=%@ dropped: the hand has it",
                         id, page.label)
                continue
            }
            let inset = scroll.adjustedContentInset
            let furthest = max(0, scroll.contentSize.height + inset.top + inset.bottom
                                  - scroll.bounds.height)
            let wanted = min(kept, furthest)
            let standing = scroll.contentOffset.y + inset.top
            guard abs(standing - wanted) > 0.5 else {
                // Standing where it was left, and the content
                // can really reach there: the debt is paid.
                // Standing at a clamp short of the kept place
                // is not -- the content may yet stand taller
                // (a list still loading its rows), and the
                // place stays owed until it can.
                if furthest >= kept - 0.5 {
                    pendingScrollRestore[id]?.remove(page.key)
                }
                continue
            }
            scroll.contentOffset = CGPoint(x: scroll.contentOffset.x,
                                           y: wanted - inset.top)
            // Paid in full where the content could reach the
            // kept place; a clamp short of it stays owed.
            if furthest >= kept - 0.5 {
                pendingScrollRestore[id]?.remove(page.key)
            }
            if scrollRestoreLogged[id]?.contains(page.key) != true {
                scrollRestoreLogged[id, default: []].insert(page.key)
                LCNavLog("[LCNav] keepalive scroll restored id=%@ page=%@ distance=%.0f kept=%.0f content=%.0f inWindow=%@",
                         id, page.label, wanted, kept, scroll.contentSize.height,
                         scroll.window != nil ? "yes" : "no")
            }
        }
    }

    /// The settling: the last answer before the store is
    /// unfrozen, so a push queued on the way in slides a fresh
    /// page in at its top and can never inherit a place -- the
    /// owed keys are the pages the screen stands on, and a
    /// queued push's page is never among them. A place paid
    /// here is done; a place the content could not yet reach
    /// (no scroll view found, a list still standing shorter
    /// than the place kept) stays owed into the layout passes
    /// after the settling, bounded in `applyScrollRestore` --
    /// clearing it here whole was a page reopening at its top
    /// whenever its rows arrived a beat after the cover did.
    /// The log says where each owed page really stands now,
    /// which is the line that convicts whatever is left if a
    /// page still comes back at its top.
    static func finishScrollRestore(id: String) {
        guard let owed = pendingScrollRestore[id], !owed.isEmpty else { return }
        applyScrollRestore(id: id)
        guard LCSharedUtils.diagnosticLogEnabled() else {
            if pendingScrollRestore[id]?.isEmpty == true {
                pendingScrollRestore[id] = nil
            }
            return
        }
        for page in scrollPages(id: id) where owed.contains(page.key) {
            let scroll = scrollView(id: id, index: page.index)
            LCNavLog("[LCNav] keepalive scroll settled id=%@ page=%@ kept=%.0f standing=%.0f content=%.0f stillOwed=%@",
                     id, page.label, keptScrollOffsets[id]?[page.key] ?? -1,
                     scroll.map { $0.contentOffset.y + $0.adjustedContentInset.top } ?? -1,
                     scroll?.contentSize.height ?? -1,
                     pendingScrollRestore[id]?.contains(page.key) == true ? "yes" : "no")
        }
        if pendingScrollRestore[id]?.isEmpty == true {
            pendingScrollRestore[id] = nil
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
                     : id == "sources" ? SourcesNavigationStore.shared.describedPlace
                     : "-",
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
    /// Which screen this root stands for: Settings, Sources,
    /// or an AddOn's whole page. An app's settings is never
    /// kept and never reaches here.
    let screen: HomePresentedScreen
    let model: HomeScreenModel
    let coordinator: AppLaunchCoordinator
    let router: HomeRouter
    let wallpaper: WallpaperStore
    let systemAppearance: SystemAppearance
    let sharedModel: SharedModel
    let sceneDelegate: SceneDelegate
    let homeButtonEdge: HomeButtonEdge
    let presentedScreenSize: CGSize?

    var body: some View {
        Group {
            switch screen {
            case .settings:
                SettingsView()
            case .sources:
                NCSourcesView()
            case .addOn(let id):
                HomeAddOnPageView(pageID: id)
            case .appSettings:
                EmptyView()
            }
        }
        .environment(model)
        .environment(coordinator)
        .environment(router)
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
    let screen: HomePresentedScreen

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(HomeRouter.self) private var router
    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var systemAppearance
    @EnvironmentObject private var sharedModel: SharedModel
    @EnvironmentObject private var sceneDelegate: SceneDelegate
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    @Environment(\.presentedScreenSize) private var presentedScreenSize

    var body: some View {
        HomeBuiltInKeptScreen(id: screen.id,
                              root: HomeBuiltInScreenRoot(
                                screen: screen,
                                model: model,
                                coordinator: coordinator,
                                router: router,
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
        // The pages' places, answered in the pass that just laid
        // them out -- before the frame is drawn, so a graph
        // rebuilt in the window is never seen at its top first.
        // A dictionary look when nothing is owed.
        HomeBuiltInScreenKeepAlive.applyScrollRestore(id: id)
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
        // Armed here too, not only at the attach: a dismissal
        // taken back arrives without one.
        HomeBuiltInScreenKeepAlive.armScrollRestore(id: id)
        registerTransitionIfNeeded()
        // The cover transition itself is noted by the probe every
        // built-in screen carries (HomeCoverTransitionProbe), the
        // one door for kept and plain screens alike.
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
        HomeBuiltInScreenKeepAlive.applyScrollRestore(id: id)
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
        // One runloop turn first, not a delay: the landing's own
        // SwiftUI update and layout flush, then the cover itself
        // is asked whether it is at rest.
        DispatchQueue.main.async { [weak self] in
            self?.finishSettling(generation: generation,
                                 waitStartedAt: Date())
        }
    }

    /// The settling's last word, and the one the timed
    /// first-push hold used to fake: `viewDidAppear` plus the
    /// coordinator finished is the transition REPORTED done,
    /// and the device proved the zoom spring's tail outlives
    /// that report -- a push replayed on the report alone
    /// slid over a cover still travelling sideways. So the
    /// path goes back, and a queued push replays, only when
    /// the cover verifiably stands still (`coverAtRest`: no
    /// coordinator, no layer animation, no presentation
    /// drift on the way to the window). Re-asked once a frame
    /// while it travels, capped at 0.25s past the report so a
    /// wrapper that never reads as rest can never hold the
    /// screen frozen -- the cap logs itself, it is not
    /// silent. The cap was 0.8s; a second-level tap inside
    /// that window queued behind a cover the hand already
    /// read as landed, and the queue was the lag. 0.25s
    /// still covers the spring's visible tail the at-rest
    /// read exists for, and past it a queued push replays
    /// over a cover travelling only in its last points --
    /// the conservative end of the trade, not unfreezing
    /// at viewDidAppear, which is the flash this whole
    /// wait was built against. A cover already still pays
    /// one check and nothing else.
    private func finishSettling(generation: Int, waitStartedAt: Date) {
        guard arrivalGeneration == generation,
              viewIfLoaded?.window != nil else { return }
        let waited = Date().timeIntervalSince(waitStartedAt)
        let atRest = HomeBuiltInScreenKeepAlive.coverAtRest(id: id)
        if !atRest, waited < 0.25 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60.0) { [weak self] in
                self?.finishSettling(generation: generation,
                                     waitStartedAt: waitStartedAt)
            }
            return
        }
        // The freeze's whole length, arrival to unfreeze,
        // one line per open: the number a laggy second
        // level is read against.
        LCNavLog("[LCNav] keepalive unfreeze id=%@ freezeMs=%.0f settleWaitMs=%.0f atRest=%@%@",
                 id,
                 HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: id) * 1000,
                 waited * 1000,
                 atRest ? "yes" : "NO",
                 waited >= 0.25 ? " CAP" : "")
        view.layoutIfNeeded()
        // The scroll's last answer, before the unfreeze below
        // can replay a queued push over it.
        HomeBuiltInScreenKeepAlive.finishScrollRestore(id: id)
        HomeBuiltInScreenKeepAlive.noteArrival(id: id, in: self)
        if id == "settings" { SettingsNavigationStore.shared.unfreeze() }
        if id == "sources" { SourcesNavigationStore.shared.unfreeze() }
        // The cover stands settled and opaque over the
        // desktop, as a maximized guest's does: the desktop
        // blur's effect sleeps instead of sampling a backdrop
        // nobody can see for the whole spell in Settings,
        // Sources or a plugin page. Every way back rebuilds
        // it in its first breath -- the edge swipe's warm,
        // the cards' pin/scrub, a code close's fade down --
        // the same doors the guest's sleep already answers.
        // A folder standing behind it is untouched: its own
        // material stays live inside the root, as the guest
        // path leaves it.
        HomeWallpaperLayer.sleepDesktopBlurForCover()
    }

    override func viewWillDisappear(_ animated: Bool) {
        // Only the container the kept screen still stands in
        // answers its leaving. A fast reopen attaches the
        // screen into a newer container while this one springs
        // out; this container's late will-disappear then froze
        // the store under a screen already settled open --
        // writes refused until the next leaving -- and
        // captured a scroll the restore had not stood back
        // yet. The newer container's own leaving answers in
        // its turn.
        if HomeBuiltInScreenKeepAlive.isKept(id: id, in: self) {
            // Before anything else answers the leaving: the path
            // frozen where the hand left it, any queued push dropped
            // with the leaving (the store's own terms), this arrival
            // voided so nothing queued on the runloop can settle a
            // screen on its way out.
            // The scroll first of all, while the graph is certainly
            // whole and standing where the hand left it.
            HomeBuiltInScreenKeepAlive.captureScroll(id: id)
            if id == "settings" { SettingsNavigationStore.shared.freeze() }
            if id == "sources" { SourcesNavigationStore.shared.freeze() }
        } else {
            LCNavLog("[LCNav] keepalive willDisappear id=%@: screen already taken by a newer cover, leaving not answered here", id)
        }
        arrivalGeneration += 1
        hasAppeared = false
        transitionPending = false
        hasSettled = false
        super.viewWillDisappear(animated)
    }
}

/// The owner of a kept screen's SwiftUI graph between
/// covers. The hosting controller is transferred, parent
/// to parent, into this owner in the cover's dismantle and
/// back into the next container on the way in -- never
/// dismantled, never parentless, root never re-said, so
/// the graph and its @State stand whole and no later open
/// rebuilds them. In no window, view never loaded: neither
/// drawn nor found by a walk of any window's tree. Deleting
/// this owner deletes the keeping itself.
private final class HomeBuiltInSwiftUIGraphOwner: UIViewController {
    /// Whether this owner is the screen's parent now.
    func owns(_ kept: UIViewController) -> Bool {
        kept.parent === self
    }

    /// The screen into this ownership, out of its cover's
    /// container: parented here first, its view then taken
    /// out of the container's, so at no instant is it
    /// parentless or standing in two hierarchies.
    func takeOwnership(of kept: UIViewController) {
        addChild(kept)
        kept.view.removeFromSuperview()
        kept.didMove(toParent: self)
    }
}

/// The borrowing itself. SwiftUI parents the container to the
/// cover and dismantles it as the cover goes; the kept screen
/// is transferred into it on the way in and out of it, into
/// the graph owner, in the dismantle — never dismantled,
/// never parentless, its root never said again. An update
/// does nothing at all: everything the screen follows, it
/// follows live from inside.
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
        HomeBuiltInScreenKeepAlive.transferToGraphOwner(id: container.id, from: container)
    }
}
