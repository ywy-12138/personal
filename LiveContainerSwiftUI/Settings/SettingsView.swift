//
//  SettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Where Settings stands on a phone, held OUTSIDE the screen's
/// SwiftUI hierarchy — the one place the cover cannot take down.
///
/// This is the fix for the second level never surviving a close,
/// and the reason the kept hosting controller alone could not
/// give it (device, 2026-12-20, two rounds): every Settings page
/// was pushed with NavigationLink's destination form, so where
/// the screen stood existed only as internal state of the
/// hosting controller's SwiftUI graph. Closing the cover takes
/// that controller out of the window and out of its parent chain
/// (parked in no window on purpose, HomeBuiltInScreenKeepAlive),
/// and SwiftUI promises a graph in that state nothing — on device
/// it stands the navigation back at its root. Standing the old
/// UIKit controllers back with `setViewControllers` could not
/// answer it either: the UINavigationController is only SwiftUI's
/// mirror, its internal state still said root, and the next
/// SwiftUI update reconciled the mirror back to root. A stack
/// only survives if it is data SwiftUI is handed, not state
/// SwiftUI happens to be holding.
///
/// So the second level is data: the typed path below, written by
/// SwiftUI itself through the stack's binding whenever the person
/// pushes or backs out, read back whole whenever the hierarchy is
/// (re)built — same controller or a fresh graph, icon, dock,
/// folder or card, it makes no difference, the path is already
/// standing before the cover is seen, so level 1 never flashes on
/// the way. Only the card swiped away clears it
/// (`HomeBuiltInScreenKeepAlive.forget`).
///
/// Frozen from the instant the cover starts to leave until it has
/// fully arrived again: nobody can navigate a screen that is
/// going or still zooming in, so any path write in that window is
/// SwiftUI tearing its graph down or standing it back up, never
/// the hand — and a teardown that helpfully emptied the binding
/// must not be the thing that decides where Settings reopens.
/// The log names every write, accepted or refused.
///
/// What this does not claim: pages past the second level (an app's
/// settings under Apps, Tweaks' folders, the LiveContainer pages'
/// own links) still push with the destination form, because those
/// pages are reused whole and their links are theirs. They do not
/// appear in this path, so a screen left at level 3 reopens at
/// its level-2 page, not at level 1 and not at level 3. Typed
/// routes for those pages are the way further, page by page.
///
/// Memory only, no timer, no observer standing: a few enum values
/// for the run of the app, gone with it, like the cards.
@Observable
final class SettingsNavigationStore {
    static let shared = SettingsNavigationStore()

    /// The pages pushed over Settings' root, in order. At most
    /// one today — every row of the root list pushes exactly its
    /// page — but the stack's own shape, so nothing here changes
    /// if a typed route is ever added deeper.
    private(set) var path: [SettingsPage] = []
    /// Bumped when a write is queued or refused, and read in
    /// the stack's body: the path itself did not move, so
    /// observation alone would never stand the stack back up
    /// to be handed it -- and a NavigationLink SwiftUI had
    /// already begun pushing internally must be reconciled
    /// against the unchanged path in this same turn, or the
    /// queue is a queue in name only and the page goes in
    /// unanimated exactly as tapped.
    private(set) var revision = 0

    /// The cover is leaving, gone, or not yet fully arrived:
    /// path writes are SwiftUI's housekeeping, not the hand's.
    @ObservationIgnored private var isFrozen = false
    /// Frozen because the cover is ARRIVING (not leaving): a
    /// deeper path written now can only be the hand tapping a
    /// row before the zoom has settled -- housekeeping never
    /// deepens a stack -- so it is queued, not refused, and
    /// replayed the instant the cover settles (`unfreeze`).
    /// That fast tap was the first-page flash (device
    /// 2026-12-21: tapped at once it flashed in, waited a beat
    /// it slid): a push handed to a navigation controller
    /// inside its presentation transition is one UIKit does
    /// not animate. One optional, no timer, nothing standing.
    @ObservationIgnored private var isArriving = false
    @ObservationIgnored private var queuedPath: [SettingsPage]?
    /// When a push last really ran: the card picture asks it
    /// so a whole hierarchy draw can never land inside a slide,
    /// whatever a transition coordinator does or does not say
    /// about a SwiftUI push.
    @ObservationIgnored private var lastPushAt: Date?

    /// Where Settings logically stands, queued push included:
    /// the edge driver asks THIS, not the UIKit mirror's depth.
    /// Between a row tap inside the arrival and SwiftUI
    /// standing the page up, the mirror still reads root
    /// (device log: first push +131ms navDepth=1), and a left
    /// edge read off the mirror alone was claimed as a
    /// home/multitask shrink over the very push the hand had
    /// asked for -- the whole cover sliding sideways. The
    /// store is the source of truth for where the screen
    /// stands (see the file's head); the mirror only follows.
    var hasLogicalPush: Bool { !path.isEmpty || queuedPath != nil }

    /// A push queued or just run: heavy arrival work (the card
    /// picture) waits this out instead of sharing the slide's
    /// frames.
    var isPushBusy: Bool {
        queuedPath != nil
            || lastPushAt.map { Date().timeIntervalSince($0) < 0.7 } == true
    }

    var describedPath: String {
        path.isEmpty ? "root"
            : path.map { String(describing: $0) }.joined(separator: " > ")
    }

    /// The stack's binding, writing here. An unchanged path is
    /// nothing; a frozen one is refused and logged, because that
    /// log line is the proof of which side tried to empty it.
    func setPath(_ newPath: [SettingsPage]) {
        guard newPath != path else { return }
        // Deeper, and the cover has not settled: queued whole,
        // replayed by `unfreeze` the instant the cover is
        // verifiably at rest. Settled is settled -- there is
        // no timed hold past it. The fixed floor that used to
        // stand here (arrival +1.05s, settling +0.32s) queued
        // a tap the hand made over a cover already standing
        // whole (device log: QUEUED at=+1.19s frozen=no
        // hold=0.13s, replayed a beat later), and that dead
        // beat is where the sideways slide lived: the page
        // arrived late under a finger already moving on, and
        // the edge driver, reading a mirror still at root,
        // shrank the cover over it. Readiness is the cover's
        // actual rest, owned by the container's settling
        // (`HomeBuiltInScreenKeepAlive.coverAtRest`), never a
        // clock guessed here.
        if newPath.count > path.count, isFrozen && isArriving {
            queuedPath = newPath
            LCNavLog("[LCNav] settings push QUEUED at=+%.2fs frozen=yes: %@",
                     HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: "settings"),
                     newPath.map { String(describing: $0) }.joined(separator: " > "))
            revision += 1
            return
        }
        guard !isFrozen else {
            LCNavLog("[LCNav] settings path write REFUSED while frozen: wanted=%@ kept=%@",
                     newPath.isEmpty ? "root"
                        : newPath.map { String(describing: $0) }.joined(separator: " > "),
                     describedPath)
            revision += 1
            return
        }
        if newPath.count > path.count { lastPushAt = Date() }
        path = newPath
        LCNavLog("[LCNav] settings path = %@ at=+%.2fs", describedPath,
                 HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: "settings"))
        // Bounded diagnostic, once per screen birth: whether the
        // first page's slide is actually running 80ms after this
        // write (HomeBuiltInScreenKeepAlive.noteFirstPush).
        if !newPath.isEmpty { HomeBuiltInScreenKeepAlive.noteFirstPush(id: "settings") }
    }

    /// A page asked for from outside Settings -- the Settings
    /// icon's long-press menu naming one of its pages -- before
    /// the cover is presented. The cover stands frozen in its
    /// leaving state until the attach freezes it arriving, so a
    /// plain setPath here would be refused as housekeeping; the
    /// ask is queued on the same terms as a fast tap's push and
    /// replayed by `unfreeze` at the settling, and a leaving
    /// freeze drops it with any other queued push, so swiping
    /// home mid-arrival does not push it on the next open. Not
    /// frozen (the first open, or already standing open), it is
    /// an ordinary write.
    func openPage(_ page: SettingsPage) {
        guard isFrozen else {
            setPath([page])
            return
        }
        queuedPath = [page]
        revision += 1
        LCNavLog("[LCNav] settings page QUEUED from outside: %@",
                 String(describing: page))
    }

    /// The cover started to leave (`viewWillDisappear`, before
    /// anything else answers the leaving), or is arriving and
    /// has not settled yet (`arriving`, from the attach). A
    /// leaving freeze drops any queued push with it: a row
    /// tapped on the way in and then swiped home before the
    /// landing must not push itself on the next open.
    func freeze(arriving: Bool = false) {
        isFrozen = true
        isArriving = arriving
        if !arriving { queuedPath = nil }
        LCNavLog("[LCNav] settings path frozen at %@ arriving=%@",
                 describedPath, arriving ? "yes" : "no")
    }

    /// The cover has settled (the container's own answer:
    /// `viewDidAppear` AND the transition coordinator finished,
    /// one runloop turn on): the hand owns the path again, and
    /// a push queued on the way in is replayed now, over a
    /// navigation controller at rest, so it slides as any
    /// later push does. The click is never lost and never
    /// waited on past the landing itself.
    func unfreeze() {
        guard isFrozen else { return }
        isFrozen = false
        isArriving = false
        let queued = queuedPath
        queuedPath = nil
        LCNavLog("[LCNav] settings path live again at %@ queued=%@",
                 describedPath, queued != nil ? "yes" : "no")
        if let queued {
            LCNavLog("[LCNav] settings queued push REPLAYED at=+%.2fs",
                     HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: "settings"))
            setPath(queued)
        }
    }

    /// The card swiped away in the switcher, the one thing that
    /// starts Settings over: level 1 next open, frozen or not.
    func reset() {
        isFrozen = false
        isArriving = false
        queuedPath = nil
        path = []
        LCNavLog("[LCNav] settings path reset to root: card swiped away")
    }
}

/// Settings, opened from the Settings icon on the Home Screen and laid
/// out like the Settings app: a large "Settings" title over a grouped
/// list, with the brand card at the top. On iPad
/// the list is a sidebar with the page picked in it beside it, as in the
/// iPad's Settings app (SettingsSplitView).
///
/// On a phone the root's pages are pushed by value onto
/// `SettingsNavigationStore`'s path, held outside this hierarchy so the
/// page left is the page reopened (see the store). The pages themselves
/// still push theirs with NavigationLink's destination form — the
/// LiveContainer pages reused here do — which SwiftUI carries over a
/// path-bound stack without entering the path.
struct SettingsView: View {
    /// The certificate state the pages share.
    @State private var certificate = CertificateState()

    var body: some View {
        Group {
            // SharedModel.isPhone never changes while Ncontainer runs, so
            // Settings never switches between the two layouts.
            if SharedModel.isPhone {
                phoneStack
            } else {
                SettingsSplitView()
            }
        }
        .environment(certificate)
        // Native green switches across every Settings page (pushed views
        // inherit it), scoped here so Home context menus are unaffected.
        .nativeGreenSwitches()
    }

    /// Settings on a phone, standing wherever the store's path
    /// says — read here in the body, so observation stands this
    /// stack back up the moment the path is written, and a graph
    /// rebuilt after a close is handed the page it was left on
    /// before its first frame.
    private var phoneStack: some View {
        let navigation = SettingsNavigationStore.shared
        _ = navigation.path
        _ = navigation.revision
        return NavigationStack(path: Binding(
            get: { navigation.path },
            set: { navigation.setPath($0) }
        )) {
            SettingsRootList()
                .navigationTitle("lc.tabView.settings".loc)
                .navigationDestination(for: SettingsPage.self) { page in
                    SettingsPageView(page: page)
                }
        }
    }
}
