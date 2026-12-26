//
//  HomeAppSwitcher.swift
//  LiveContainerSwiftUI
//
//  The app switcher, iOS's, reached by one gesture: swipe in
//  from an edge and pause well in instead of letting go — inside
//  a full-screen app from the left (the driver's dwell, in
//  HomeNativeZoomMirror; at level 2+ the left edge stays the
//  guest's own back, so there is no door there, and in an app the
//  right edge only ever goes home) or on the desktop itself from
//  EITHER edge (`HomeAppSwitcherDesktopEdge` below, a 0.25-second
//  pause). Every running
//  window stands as a card in iOS's overlapping stack — newest in
//  front, the rest peeking out behind it to the left — over the
//  screen blurred dark. Drag sideways through them, swipe a card
//  up to close its app, tap one to go to it, tap the ground to go
//  back home. Settings/Sources stand as built-in cards once
//  noted (`noteBuiltIn`), and iPad
//  is untouched (the desktop door is phone-only; the in-app one
//  is whatever the strips already claimed).
//
//  The stack's mathematics are crafterm/swiftui-app-switcher's
//  (MIT), re-fitted to a 402-point phone: an exponential curve
//  per card, 50 points of drag per card cycled, older cards a
//  touch smaller behind. Around it, what that demo does not have:
//  rubber-banded ends, a spring snap on release, and only the
//  centred card's title showing. Cards are 0.70 of the screen's
//  width at the screen's own shape — iOS's size, after a first
//  version at 0.78 side by side read too big on device.
//
//  Pure UIKit in a window of its own, one level over the desktop and never
//  made key: the windows themselves live in the host over the SwiftUI
//  desktop, their guest scenes take touches straight to another process, and
//  a SwiftUI cover would have to fight the one guest cover the zoom owns.
//  A plain window above everything is simply where the finger lands, and
//  taking it down leaves the desktop, the host and every window exactly as
//  they stood — which is also why a tapped card's window is only brought
//  forward once this window is gone whole, through the same
//  `bringMultitaskViewToFront` a dock icon tap takes, zoom, flyer, genie
//  and picture in picture included, rather than a second way back on stage
//  that could drift from it.
//
//  What a card shows is a still picture, never the live guest: a remote
//  scene cannot be scaled into a card without resizing the app itself, and
//  iOS's own switcher shows snapshots for the same reason. On stage the
//  picture is captured fresh; out of sight it is the window's one cached
//  picture, lent (DecoratedAppSceneViewController lc_switcherSnapshotView)
//  and given back untouched, or the app's icon when the window was never
//  pictured.
//
//  The entrance, said plainly: from inside an app the front card
//  shrinks from the geometry the cover reported at the pause
//  (its model transform converted to the window — if the system
//  was holding that swipe in the presentation layer alone, that
//  reads as the full screen, and the card shrinks from full
//  screen instead; either way there can be a one-frame jump
//  between the picture under the finger and the card, because
//  the system, not this, owns the picture's real geometry),
//  the cards behind slide in from the left, and the blur fades
//  in over the frozen screen. No card ever fades in from
//  nothing: the first frame is stood whole while the window is
//  still hidden — frozen screen, front card over the paused
//  picture, the rest wholly off the left edge — shown, and only
//  then moved, so there is no frame to flash. From the desktop
//  there is no current full screen, so every card, the front one
//  first, travels in from off the left edge rather than popping
//  into being over the icons. The finger
//  that paused must lift before the cards are its to move, every
//  card is the screen's shape whatever shape its window is, so a
//  small or split window's picture stands whole inside its card
//  rather than filling it, the order is when each app was last
//  opened (`lastOpened`), newest in front — and where the stack
//  comes to rest is the door's: from inside an app one card on,
//  that app's card carried to the right by the entrance itself
//  and the app before it centred, since a hand that paused in
//  an app is likeliest leaving it; from the desktop the newest
//  card centred and on top. There is no long-press menu and no
//  swipe down to dismiss. A card tapped does not grow back into its window
//  from the card; the ordinary entrance plays, as before.

import SwiftUI
import UIKit

/// The switcher's window, plain but for one moment: a grown
/// card's real app proven live underneath its still. From that
/// frame the still is a picture only -- grace and dissolve are
/// there so a guest's black decoder frame is never shown, not
/// so the hand waits them out -- so hit testing answers nil
/// and every touch lands on the live app in the window below,
/// scroll, tap and edge strip alike, while the still stands
/// and dissolves over it exactly as it did. The one touch that
/// arrives first is also said (`onLiveAppTouch`), so the still
/// can start dissolving at once instead of being scrolled
/// under, frozen, for the rest of its grace. Nil from a
/// window's hit test is UIKit's own door to the window below;
/// interaction off would pass the touch just as well but say
/// nothing, and a recognizer here would never see a guest's
/// touch at all (its scene takes them in another process).
/// Nothing resident: two fields, set for the length of one
/// handoff and cleared as the window goes down.
final class HomeAppSwitcherWindow: UIWindow {
    /// The live app stands under the still: touches are its.
    var passesTouchesToLiveApp = false
    /// Said once per touch down while passing through, for
    /// the handoff to dissolve its still early. Never run
    /// inside the hit test itself -- the handoff defers it a
    /// runloop, so no hierarchy moves under UIKit mid-routing.
    var onLiveAppTouch: (() -> Void)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard passesTouchesToLiveApp else { return super.hitTest(point, with: event) }
        if event?.type == .touches { onLiveAppTouch?() }
        return nil
    }
}

/// Puts the app switcher up and takes it down. One at a time, and
/// nothing at all while no card — guest or built-in — can stand.
enum HomeAppSwitcher {
    private static var window: HomeAppSwitcherWindow?
    private static var controller: HomeAppSwitcherViewController?
    /// The switcher's window, stood clear and touchless on the
    /// glass at the pause haptic, before any card exists (see
    /// `prewarmWindow`). Nil at every other time.
    private static var prewarmedWindow: HomeAppSwitcherWindow?

    static var isShown: Bool { window != nil }

    /// The status bar, iOS's way: faded away from the pause
    /// haptic -- the same breath the blur rises in, the finger
    /// still down -- gone for the whole of the cards, and faded
    /// back on the clock of whichever exit takes them (the unified
    /// exit's 0.46, a card growing's 0.46, a peek retreating's
    /// 0.24). Not this window's view controller saying so: the
    /// window is never key, so `prefersStatusBarHidden` here would
    /// be said to nobody -- appearance belongs to the key window's
    /// hierarchy, the desktop or the cover over it, and a desktop
    /// modifier alone would leave a guest's and Settings' bars
    /// standing. It is the scene-wide override the per-app status
    /// bar fix already uses, claimed separately so neither can
    /// unhide the other's bar (`LCStatusBarManager`). One setter
    /// per change of mind, on animations already running: no
    /// timer, no link, nothing per frame, and asking twice for
    /// what already stands restarts no fade.
    static func setStatusBarHidden(_ hidden: Bool, duration: TimeInterval) {
        LCStatusBarManager.lc_setSwitcherStatusBarHidden(hidden, fadeDuration: duration)
    }

    /// Whether a card could stand at all, a running guest window
    /// or a noted built-in. The desktop edge asks it only once a
    /// pause has actually happened, never to claim a touch: an
    /// empty desktop answers the pause with two light taps of the
    /// Taptic Engine and stays the desktop.
    static var hasRunningCards: Bool { cardCounts().cards > 0 }

    // MARK: Built-in cards (Settings, Sources)

    /// Built-ins noted this run, oldest first, memory only: a
    /// built-in has no window to find again after a relaunch, so
    /// persisting its card would promise a place that is gone.
    private static var builtIns: [HomeAppSwitcherBuiltIn] = []

    /// When each card's app was last opened this run, guests by
    /// container and built-ins by id, memory only -- a window
    /// has no card after a relaunch either, so there is nothing
    /// to persist for. One date per card, written at the doors
    /// an app is actually opened through and read only when the
    /// cards are stood: no timer, no observer, nothing per
    /// frame. A guest never stamped (a window standing before
    /// any door here saw it) falls back to its `lastLaunched`,
    /// which is its launch and no more.
    private static var lastOpened: [String: Date] = [:]

    private static func guestKey(_ uuid: String) -> String { "guest:" + uuid }
    private static func builtInKey(_ id: String) -> String { "builtIn:" + id }

    /// A guest opened: a window newly standing, or an existing
    /// one brought forward, whichever surface asked -- icon,
    /// dock, card, banner (`bringMultitaskViewToFront` and
    /// `addRunningAppWithInfo`, the two funnels). Said from
    /// whichever thread the window arrived on, kept on the main
    /// one with every other door here.
    static func noteGuestOpened(uuid: String) {
        if Thread.isMainThread {
            lastOpened[guestKey(uuid)] = Date()
        } else {
            DispatchQueue.main.async { lastOpened[guestKey(uuid)] = Date() }
        }
    }

    /// A card tapped here, opened by that tap whatever door it
    /// then goes through -- a built-in's own note lands only
    /// once its screen has settled, and the order should not
    /// wait on that to be true.
    fileprivate static func noteCardOpened(guestUUID: String?, builtInID: String?) {
        if let guestUUID { lastOpened[guestKey(guestUUID)] = Date() }
        if let builtInID { lastOpened[builtInKey(builtInID)] = Date() }
    }

    /// Opens a built-in by the id it was noted under. Set by
    /// whoever owns Settings/Sources; a built-in card tapped
    /// takes this switcher down whole first and only then calls
    /// it, so the screen it raises finds the desktop as its own
    /// entrance expects it. Nil leaves a tapped card simply
    /// dismissed to the desktop.
    /// Second argument: the screen is being raised under a card
    /// already grown to the full screen, so it must arrive
    /// unanimated — the card was the entrance. False is the
    /// ordinary icon zoom, for a card with no picture to grow.
    static var builtInOpener: ((String, Bool) -> Void)?

    /// An icon's real frame on the glass by its desktop item
    /// id -- the page showing or the dock only, nil across
    /// pages or in a folder. Set by the desktop, which owns
    /// the layout; the still's faded-back icon stands only
    /// where this swears the icon is.
    static var desktopIconFrame: ((String) -> CGRect?)?

    /// Built-ins actually on the glass right now, said by their
    /// screens appearing and disappearing. A card grown to the
    /// full screen keeps its still until its screen is in here:
    /// a fixed 0.38-second wait used to take the still away
    /// whether SwiftUI had presented anything or not, and a
    /// presentation dropped or delayed (a cover still settling
    /// under the cards above all) left the desktop.
    static var builtInOnScreen: Set<String> = []

    /// Records a built-in as the most recent built-in card —
    /// called when Settings/Sources is left, with a picture of it
    /// as it stood where one can be had. Noting an id again moves
    /// it to the front of the built-ins and takes the new title;
    /// a nil icon or picture keeps the one already noted rather
    /// than blanking a card that had one. Main thread, like every
    /// other door here.
    static func noteBuiltIn(id: String, title: String, icon: UIImage?, picture: UIImage?) {
        let previous = builtIns.first(where: { $0.id == id })
        builtIns.removeAll(where: { $0.id == id })
        builtIns.append(HomeAppSwitcherBuiltIn(id: id, title: title,
                                               icon: icon ?? previous?.icon,
                                               picture: picture ?? previous?.picture))
        // Noted as its screen settles open, and again at an edge
        // pause inside it: either way it is the app in hand, so
        // it is the newest card until another app is opened.
        lastOpened[builtInKey(id)] = Date()
        LCNavLog("[LCNav] switcher built-in noted: %@ picture=%@ builtIns=%d",
                 id, (picture ?? previous?.picture) != nil ? "yes" : "no", builtIns.count)
    }

    /// Drops a built-in's card — its swipe up here, or its owner
    /// saying the place is gone. An id never noted is nothing.
    static func forgetBuiltIn(id: String) {
        builtIns.removeAll(where: { $0.id == id })
        lastOpened[builtInKey(id)] = nil
        // The kept screen goes with the card: swiping it away is
        // the one thing that starts Settings or Sources over at
        // level 1 (HomeBuiltInScreenKeepAlive).
        HomeBuiltInScreenKeepAlive.forget(id: id)
    }

    /// The pause read, said by the hand as lightly as the Taptic
    /// Engine can say it: a light impact at well under half
    /// strength, never the full tap a button gives. At the pause
    /// itself, while nothing on the glass has moved; the cards
    /// rising on the release add no second tap.
    static func pauseArmedHaptic() {
        prewarmWindow()
        // The bar goes with the blur this haptic raises (0.50 from
        // the desktop, 0.55 in an app), a touch ahead of it, as
        // iOS lets it dissolve while the hand is still deciding.
        // A pause taken back gives it back at the same doors the
        // blur and the prewarmed window go at.
        setStatusBarHidden(true, duration: 0.42)
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred(intensity: 0.4)
    }

    /// A pause on a desktop with no card to stand: two of those
    /// same light taps, a beat apart — heard in the hand as "there
    /// is nothing behind this", and the desktop stays.
    static func nothingBehindHaptic() {
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred(intensity: 0.4)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
            generator.impactOccurred(intensity: 0.4)
        }
    }

    /// Nothing behind the desktop: the same folder-light blur
    /// flashed once with the two taps, as iOS answers, and gone.
    /// Its own window, never interactive, the desktop unmoved
    /// under it and no card anywhere; 0.14s in, 0.18s out.
    static func flashBlur() {
        // The one shared live layer (HomeWallpaperLayer), flashed:
        // same instance, material and dim the cards would have
        // stood on, no window of its own.
        HomeWallpaperLayer.flashDesktopBlur()
    }

    /// A card for every running window and every built-in, in
    /// the order their apps were last opened (`lastOpened`),
    /// oldest first and the newest last -- the controller reads
    /// it the other way, newest in front. Guests and built-ins
    /// in the one order, so an app opened after Settings stands
    /// in front of Settings' card, where launch order with the
    /// built-ins after it left Settings on top whatever had been
    /// opened since. Said plainly, "opened" is the word: a small
    /// window touched where it stands on the desktop is not
    /// opened again (its scene takes that touch to another
    /// process), so it keeps the place its opening gave it. The
    /// sort is stable, so cards no date can separate keep the
    /// order they were gathered in. The registry is the multitask
    /// dock's own list, the one every icon tap finds its window
    /// through, so the switcher can neither show a window the dock
    /// has lost nor miss one it holds.
    ///
    /// The card count with its reasons, for the desktop door's
    /// log: how many cards can stand, and of the registry's
    /// windows how many were filtered for answering to no
    /// decorated window or for being dead, beside the built-ins
    /// noted. Counted by the same gather that builds the cards
    /// (`gatherEntries`), so the judgement and the display can
    /// never read two different lists, and a pause answered
    /// with two taps can say whether nothing was running or
    /// something running was filtered -- the began/hold pair of
    /// lines saying whether the answer changed under one hand.
    struct CardCounts {
        var cards = 0
        var registry = 0
        var decoratedNil = 0
        var dead = 0
        var builtIns = 0
        var duplicates = 0
        /// Decorated windows found only by the fallback search
        /// (the registry view was not itself the decorated
        /// view), and dead-but-registered windows let stand
        /// because nothing else could.
        var fallback = 0
        var relaxed = 0
        /// Registry windows visibly on the stage that still got
        /// no card (no decorated window found anywhere): the
        /// desktop plainly has something behind it, so the
        /// pause must not answer "nothing" -- the door arms
        /// and asks again at the release instead.
        var onStageUncardable = 0
    }

    static func cardCounts() -> CardCounts { gatherEntries().counts }

    /// The decorated window owning a registry view that does
    /// not answer to one itself: up the responder chain (a
    /// child view of the decorated view finds its controller
    /// there), then the ancestors, then the subviews, bounded.
    /// The direct answer is always tried first and this only
    /// runs where it was nil, so a window that stood a card
    /// before stands the same card; a window whose registry
    /// view is a wrapper or a child -- filtered whole before,
    /// however plainly it stood on the desktop -- stands one
    /// now. Nothing is kept: the search reads the hierarchy
    /// as it stands at the pause and holds no reference past it.
    private static func fallbackDecorated(for view: UIView?)
        -> DecoratedAppSceneViewController? {
        guard let view else { return nil }
        var responder: UIResponder? = view.next
        while let current = responder {
            if let decorated = current as? DecoratedAppSceneViewController {
                return decorated
            }
            responder = current.next
        }
        var ancestor = view.superview
        while let current = ancestor {
            if let decorated = current.lc_decoratedWindow { return decorated }
            ancestor = current.superview
        }
        var visited = 0
        func search(_ root: UIView) -> DecoratedAppSceneViewController? {
            for subview in root.subviews {
                visited += 1
                if visited > 200 { return nil }
                if let decorated = subview.lc_decoratedWindow { return decorated }
                if let decorated = search(subview) { return decorated }
            }
            return nil
        }
        return search(view)
    }

    /// Every card that can stand, guests and built-ins in the
    /// one list, with the count of what was filtered and why.
    /// Guests strict first -- a decorated window found, the
    /// fallback search where the registry view does not answer
    /// to one, and not dead. One relaxation, only where
    /// otherwise no card at all could stand: a dead-flagged
    /// window the registry still holds stands its card rather
    /// than the pause answering "nothing behind this" over a
    /// window whose icon still dots the desktop. Since the
    /// background hold hooks came out (#104, the 27.3.1 crash
    /// fix), a backgrounded guest is the system's to kill, and
    /// its window stays registered with `lc_isDead` true --
    /// the strict filter then emptied the whole stack and the
    /// pause double-tapped over apps that were plainly there.
    /// Tapping such a card takes the ordinary open path, which
    /// already refuses a corpse, clears it and launches fresh;
    /// swiping it away closes it for good. Where any strict
    /// card stands, dead windows stay filtered as before.
    private static func gatherEntries()
        -> (entries: [HomeAppSwitcherViewController.Entry], counts: CardCounts) {
        var counts = CardCounts()
        var seen = Set<String>()
        var dated: [(entry: HomeAppSwitcherViewController.Entry, opened: Date)] = []
        var relaxed: [(entry: HomeAppSwitcherViewController.Entry, opened: Date)] = []
        for app in MultitaskDockManager.shared.apps {
            counts.registry += 1
            guard seen.insert(app.appUUID).inserted else {
                counts.duplicates += 1
                continue
            }
            let onStage = app.view.map {
                $0.window != nil && !$0.isHidden && $0.alpha > 0.01
            } ?? false
            var decorated = app.view?.lc_decoratedWindow
            if decorated == nil, let found = fallbackDecorated(for: app.view) {
                decorated = found
                counts.fallback += 1
            }
            guard let decorated else {
                counts.decoratedNil += 1
                if onStage { counts.onStageUncardable += 1 }
                continue
            }
            let opened = lastOpened[guestKey(app.appUUID)]
                ?? app.appInfo?.lastLaunched ?? .distantPast
            let entry = HomeAppSwitcherViewController.Entry(
                kind: .guest(app: app, decorated: decorated))
            if decorated.lc_isDead {
                counts.dead += 1
                relaxed.append((entry, opened))
                continue
            }
            dated.append((entry, opened))
        }
        for builtIn in builtIns {
            dated.append((.init(kind: .builtIn(builtIn)),
                          lastOpened[builtInKey(builtIn.id)] ?? .distantPast))
        }
        counts.builtIns = builtIns.count
        if dated.isEmpty, !relaxed.isEmpty {
            counts.relaxed = relaxed.count
            dated = relaxed
            LCNavLog("[LCNav] switcher gather: no strict card, %d dead-but-registered card(s) stand instead",
                     relaxed.count)
        }
        counts.cards = dated.count
        return (dated.sorted { $0.opened < $1.opened }.map { $0.entry }, counts)
    }

    private static func runningEntries() -> [HomeAppSwitcherViewController.Entry] {
        gatherEntries().entries
    }

    /// The cards from the desktop, nobody named in front: the
    /// app last opened stands in front of the stack and centred,
    /// the rest behind it to the left in the order they were
    /// opened -- from the desktop no app is being left, so
    /// nothing is carried to the right. A small or split window
    /// showing on the desktop keeps the place its opening gave
    /// it, no more: what shows is not what was opened last. No
    /// frozen backdrop and no shield — nothing is
    /// being torn down under the cards, and the blur takes the
    /// desktop itself. False with nothing put up when the cards
    /// are already up or nothing is running.
    @discardableResult
    static func show() -> Bool { showDesktop(peek: false) }

    /// The desktop drag's peek: the same cards, stood off the
    /// left edge in a window that takes no touches, to be drawn
    /// a little way in under the finger (`updatePeek`) and only
    /// committed — blur, centre, touches — if the hand pauses
    /// and lets go armed. The desktop itself never moves.
    @discardableResult
    static func showPeek() -> Bool {
        !UIAccessibility.isReduceMotionEnabled && showDesktop(peek: true)
    }

    static func updatePeek(travel: CGFloat) { controller?.updatePeek(travel: travel) }

    /// `velocity` is the releasing hand's inward speed, points
    /// a second, carried into the entrance spring and the card
    /// it settles on (see the controller's peek entrance).
    @discardableResult
    static func commitPeek(velocity: CGFloat = 0) -> Bool {
        guard let window, let controller, controller.isPeeking else { return false }
        controller.isPeeking = false
        window.isUserInteractionEnabled = true
        controller.beginEntrance(peekVelocity: velocity)
        return true
    }

    static func cancelPeek() {
        // Back on the retreat's own clock, with the blur.
        setStatusBarHidden(false, duration: 0.24)
        HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
        guard let controller, controller.isPeeking else { return }
        controller.retreatPeek { HomeAppSwitcher.dismiss(animated: false) }
    }

    private static func showDesktop(peek: Bool) -> Bool {
        guard window == nil else { return false }
        let entries = runningEntries()
        guard !entries.isEmpty else { return false }
        // Already last-opened last (`runningEntries`), and the
        // stack comes to rest at its first card: the newest
        // centred and on top, the peek's cards no less than the
        // committed ones.
        let shown = present(entries: entries, frozenBackdrop: nil,
                            coverStanding: false, sourceRect: nil, peek: peek)
        if !peek {
            LCNavLog("[LCNav] switcher desktop show: cards=%d centred=newest shown=%@",
                     entries.count, shown ? "yes" : "no")
        }
        return shown
    }

    /// The cards from inside `front`, whose edge swipe paused. That
    /// window is named, never looked for: it is the zoom cover's
    /// child, in no host, its scene hidden under the picture being
    /// swiped, so the stage cannot see it in front and its scene
    /// cannot be pictured — `picture`, a copy of the cover's own, is
    /// its card's. It stands last -- the newest, and stamped so
    /// -- but the stack comes to rest one card on from it: the
    /// entrance carries its card to the right, to the very place
    /// a drag of one card leaves it, and centres the app opened
    /// before it, since a hand that paused in an app is likeliest
    /// on its way to another. The one card there is, is centred:
    /// there is no other app to centre. `frozenBackdrop` is the screen as the pause
    /// found it, static under the blur: the cancelled dismissal
    /// springs back and the cover is torn down under these cards,
    /// and a live blur would show both moving. The hand is NOT
    /// shielded while that cover stands (2026-12-21: the shield
    /// stood for the whole spring-back settle poll, up to its
    /// 0.9s deadline, and cards already on the glass answered
    /// nothing — "要等一会儿滑动或者点击才有反应"). Gestures are
    /// live from the entrance's first frame; only what touches
    /// the stage — opening the real app, closing a killed one,
    /// leaving for the desktop — queues behind
    /// `enableInteraction`, which that teardown's completion
    /// calls, since a window brought forward over a cover still
    /// standing lands in a presentation half gone.
    ///
    /// False, with nothing put up, when the cards are already up,
    /// when `front` has no card to stand in (dead, or lost by the
    /// dock), or when there is no scene to put a window in: the
    /// driver then unlocks and the swipe goes on as a swipe.
    static func show(front: DecoratedAppSceneViewController, picture: UIView?,
                     frozenBackdrop: UIView?, sourceRect: CGRect? = nil) -> Bool {
        guard window == nil else {
            LCNavLog("[LCNav] switcher refused: already up")
            return false
        }
        guard let entries = frontEntries(front: front, picture: picture) else {
            return false
        }
        let shown = present(entries: entries, frozenBackdrop: frozenBackdrop,
                            coverStanding: true, sourceRect: sourceRect,
                            centredIndex: 1)
        LCNavLog("[LCNav] switcher hold show: cards=%d centred=%d shown=%@ coverStanding=yes",
                 entries.count, min(1, entries.count - 1), shown ? "yes" : "no")
        return shown
    }

    /// The guest pause's peek, stood at the haptic and carried
    /// by the same drag (`updatePeek`), committed only at an
    /// armed release (`commitPeek(velocity:)`): the very stack
    /// `show(front:)` would raise at that release -- `front`
    /// named and newest, its card carrying `picture`, the
    /// cover still standing under it so stage work queues
    /// behind the teardown, and the stack coming to rest one
    /// card on (`centredIndex` 1, the app opened before it
    /// centred) -- stood early and uncommitted instead: no
    /// touches, no entrance, the held picture still the
    /// finger's. Standing it through the desktop's door, as
    /// before, got every one of those wrong: nobody named in
    /// front, the front card pictured from a scene hidden
    /// under the cover, no cover standing so a tap could
    /// touch the stage mid-teardown, and the newest card
    /// centred where the previous app belongs. `sourceRect`
    /// is where the hand held the picture as the pause armed:
    /// the front card's entrance start, for a commit that
    /// lands before any scrub frame stood the peek strip.
    /// False, nothing put up, on Reduce Motion (the release
    /// then raises the stack plain, as the desktop's does),
    /// when the cards are already up, or when `front` has no
    /// card -- the release asks `show(front:)` again either
    /// way, so a refusal here costs the hand nothing.
    @discardableResult
    static func showGuestPeek(front: DecoratedAppSceneViewController,
                              picture: UIView?,
                              sourceRect: CGRect?) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled, window == nil else {
            return false
        }
        guard let entries = frontEntries(front: front, picture: picture) else {
            return false
        }
        let shown = present(entries: entries, frozenBackdrop: nil,
                            coverStanding: true, sourceRect: sourceRect,
                            peek: true, centredIndex: 1)
        LCNavLog("[LCNav] switcher guest peek stands: cards=%d centred=%d shown=%@ coverStanding=yes",
                 entries.count, min(1, entries.count - 1), shown ? "yes" : "no")
        return shown
    }

    /// The entries for a stack raised from inside `front`:
    /// that window named, never looked for, moved last (the
    /// newest, and stamped so) with `picture` injected as its
    /// card's, the rest in the order they were opened. Nil
    /// when `front` has no card to stand in (dead, or lost by
    /// the dock). One builder for the release's show and the
    /// pause's peek, so the two can never stand different
    /// stacks for the same hand.
    private static func frontEntries(front: DecoratedAppSceneViewController,
                                     picture: UIView?)
        -> [HomeAppSwitcherViewController.Entry]? {
        var entries = runningEntries()
        guard let index = entries.firstIndex(where: { $0.decorated === front }) else {
            LCNavLog("[LCNav] switcher refused: front window has no card (%d running)", entries.count)
            return nil
        }
        var entry = entries.remove(at: index)
        entry.injectedPicture = picture
        entries.append(entry)
        // The app in hand is the newest, whatever door opened
        // it and whether that door stamped it: the desktop's
        // cards then stand it in front, as these do.
        noteCardOpened(guestUUID: entry.guestUUID, builtInID: nil)
        return entries
    }

    /// The cards from inside a built-in (Settings/Sources), the
    /// guest door's twin: that built-in named in front, the frozen
    /// screen under the blur, the hand live at once and only
    /// stage work queued behind `enableInteraction` (the guest
    /// door's rule), and the front card starting exactly
    /// where the hand held the shrunken screen (`sourceRect`) so
    /// it travels continuously into its place instead of taking
    /// the desktop's in-from-the-left entrance over a screen the
    /// hand was already holding. Its place is the guest's too:
    /// one card on, this screen's card carried to the right and
    /// the app opened before it centred, or itself centred where
    /// it is the one card. False, nothing put up, when the
    /// cards are already up or the id has no card.
    static func show(frontBuiltInID id: String, frozenBackdrop: UIView?,
                     sourceRect: CGRect?) -> Bool {
        guard window == nil else { return false }
        var entries = runningEntries()
        guard let index = entries.firstIndex(where: { $0.builtInID == id }) else {
            LCNavLog("[LCNav] switcher refused: built-in %@ has no card (%d running)", id, entries.count)
            return false
        }
        let entry = entries.remove(at: index)
        entries.append(entry)
        noteCardOpened(guestUUID: nil, builtInID: id)
        let shown = present(entries: entries, frozenBackdrop: frozenBackdrop,
                            coverStanding: true, sourceRect: sourceRect,
                            centredIndex: 1)
        LCNavLog("[LCNav] switcher built-in hold show: cards=%d centred=%d shown=%@ coverStanding=yes",
                 entries.count, min(1, entries.count - 1), shown ? "yes" : "no")
        return shown
    }

    /// Where a view really stands in its window this instant, read
    /// off the presentation layers — the transition container the
    /// system scales included — for a card to start from the
    /// shrunken picture the hand is holding. Full 3D, on purpose:
    /// the system's zoom may carry perspective (a non-affine
    /// transform) or a parent's `sublayerTransform`, and refusing
    /// either used to fall back to the model, which reads as the
    /// full screen — the card then popped to full size before
    /// shrinking, the sudden jump reported on device. Corners
    /// through every layer on the way up (anchor, transform, the
    /// parent's sublayer transform about its anchor, position),
    /// perspective divided out, and the bounding box of what
    /// shows. Nil only for a view in no window or a degenerate
    /// projection.
    static func presentationRect(of view: UIView, in window: UIWindow) -> CGRect? {
        func apply(_ m: CATransform3D, to point: CGPoint) -> CGPoint? {
            // Row-vector convention, as Core Animation defines it:
            // [x y 0 1] * m, then the perspective divide.
            let x = point.x * m.m11 + point.y * m.m21 + m.m41
            let y = point.x * m.m12 + point.y * m.m22 + m.m42
            let w = point.x * m.m14 + point.y * m.m24 + m.m44
            guard w.isFinite, abs(w) > 0.0001 else { return nil }
            return CGPoint(x: x / w, y: y / w)
        }
        let start = (view.layer.presentation() ?? view.layer).bounds
        var corners = [
            CGPoint(x: start.minX, y: start.minY),
            CGPoint(x: start.maxX, y: start.minY),
            CGPoint(x: start.minX, y: start.maxY),
            CGPoint(x: start.maxX, y: start.maxY),
        ]
        var current: UIView? = view
        while let standing = current, standing !== window {
            guard let superview = standing.superview else { return nil }
            let layer = standing.layer.presentation() ?? standing.layer
            let parent = superview.layer.presentation() ?? superview.layer
            let anchor = CGPoint(
                x: layer.bounds.origin.x + layer.anchorPoint.x * layer.bounds.width,
                y: layer.bounds.origin.y + layer.anchorPoint.y * layer.bounds.height)
            // The parent's sublayer transform acts about the
            // parent's anchor point, in the parent's coordinates.
            let parentAnchor = CGPoint(
                x: parent.bounds.origin.x + parent.anchorPoint.x * parent.bounds.width,
                y: parent.bounds.origin.y + parent.anchorPoint.y * parent.bounds.height)
            var moved: [CGPoint] = []
            for point in corners {
                guard let local = apply(layer.transform,
                                        to: CGPoint(x: point.x - anchor.x,
                                                    y: point.y - anchor.y))
                else { return nil }
                var inParent = CGPoint(x: layer.position.x + local.x,
                                       y: layer.position.y + local.y)
                if !CATransform3DIsIdentity(parent.sublayerTransform) {
                    guard let turned = apply(parent.sublayerTransform,
                                             to: CGPoint(x: inParent.x - parentAnchor.x,
                                                         y: inParent.y - parentAnchor.y))
                    else { return nil }
                    inParent = CGPoint(x: parentAnchor.x + turned.x,
                                       y: parentAnchor.y + turned.y)
                }
                moved.append(inParent)
            }
            corners = moved
            current = superview
        }
        guard current === window, let first = corners.first,
              corners.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        var rect = CGRect(origin: first, size: .zero)
        for corner in corners.dropFirst() {
            rect = rect.union(CGRect(origin: corner, size: .zero))
        }
        return rect
    }

    /// A cover under the cards is about to be taken down
    /// unanimated. Called in the same breath, before the
    /// teardown itself, so the one frame that gives the
    /// system's dimming back is met already softened (see
    /// `softenCoverTeardown`). No cards standing -- a cross-page
    /// close takes the same teardown -- makes this nothing.
    static func coverTeardownStarting() {
        controller?.noteCoverTeardownStarting()
    }

    /// The cards are up over a cover mid-dismissal: everything
    /// the system put in the transition container besides the
    /// desktop and our blur -- the cover, its zoom clone or
    /// snapshot, the dimming view -- is hidden in this same
    /// transaction and kept hidden until the teardown is done
    /// (see the controller's quarantine). Hiding the cover's
    /// own view alone left the system's copy springing back
    /// under the pinned blur: the pale ring spreading round
    /// the front card, a second copy of the app, frame-proven
    /// 2026-12-20 (a light shell round the card from the
    /// release until the teardown frame, when it and the
    /// dimming left together and the ground jumped).
    static func quarantineCover(_ coverView: UIView?) {
        guard let coverView else { return }
        if let controller {
            controller.quarantine(coverView)
        } else {
            coverView.isHidden = true
        }
    }

    /// The cover under the cards is gone and the stage is as a tap
    /// expects it: whatever the hand already asked of the stage
    /// while it stood runs now, in the order it was asked. A
    /// switcher already down makes this nothing.
    static func enableInteraction() {
        // The cover gone and the root given back wherever the
        // system put it: the same blur layer back over it.
        controller?.endQuarantine()
        HomeWallpaperLayer.reassertDesktopBlur()
        // The blur just came to the front of the window, and the
        // teardown may have given the root back ABOVE the still
        // (order: still, root, blur) -- the visible desktop was
        // then the live root, a view UIKit owns and re-frames,
        // not the still the exit was walking. That is one whole
        // way the one-progress exit (5876346) could be running
        // correctly and still show the background enlarging at
        // once. The still goes back directly under the blur in
        // this same breath, above the root, every time.
        controller?.restandStillUnderBlur()
        controller?.noteStageReady()
    }

    /// The window landed early, empty. Frame-measured
    /// 2026-12-20 (#68 recording, Sources): the hand held the
    /// shrunken screen, and exactly one recorded frame showed
    /// NO card and NO dimming share at all -- dark pixels
    /// 50.0% to 2.2% and back to 48.1%, dock mean 64.1 to
    /// 90.1 to 62.7 -- while the main window's half (cover
    /// hidden, still stood) composited on time. That is not
    /// the dock's glass: a brand-new UIWindow's first frame
    /// is not promised the vsync its transaction is flushed
    /// for, and the cards and the dimming share both live in
    /// it. Run #69 answered by holding the cover and the
    /// entrance two frames, and the cards jittered on device;
    /// that wait is gone whole and nothing here delays the
    /// release by a frame. Instead the pause haptic -- the
    /// finger still down, at least a hand's beat before any
    /// release -- stands the very window the cards will use,
    /// clear, touchless, never key, so its surface has long
    /// composited when the release fills it in the same
    /// transaction the cover hides in. A pause taken back or
    /// refused takes it down (`cancelPrewarmedWindow`, the
    /// driver's own disarm doors); the desktop peek already
    /// has its window up, so this is nothing there. Cost: one
    /// clear window for the length of a held pause, no
    /// content, no link, nothing resident past it.
    private static func prewarmWindow() {
        guard window == nil, prewarmedWindow == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }
        let made = HomeAppSwitcherWindow(windowScene: scene)
        made.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        made.backgroundColor = .clear
        made.frame = scene.coordinateSpace.bounds
        let empty = UIViewController()
        empty.view.backgroundColor = .clear
        made.rootViewController = empty
        made.isUserInteractionEnabled = false
        made.isHidden = false
        prewarmedWindow = made
    }

    /// A pause taken back or refused: the empty window goes
    /// with it, so no clear window outlives the hand that
    /// asked for it. Nothing where none stands, and never
    /// the switcher's own window once cards are in it.
    static func cancelPrewarmedWindow() {
        prewarmedWindow?.isHidden = true
        prewarmedWindow?.rootViewController = nil
        prewarmedWindow = nil
        // The pause this window was warmed for is taken back or
        // refused, and no cards stand: the bar its haptic faded
        // comes back on the blur's 0.24. Cards standing keep it
        // gone -- this is also asked where a peek's window is the
        // switcher's own, and that door answers for itself.
        if window == nil { setStatusBarHidden(false, duration: 0.24) }
    }

    /// `centredIndex` is where the stack comes to rest, counted
    /// from the newest card: the desktop's 0, an app's 1. The
    /// controller clamps it to the cards there are.
    private static func present(entries: [HomeAppSwitcherViewController.Entry],
                                frozenBackdrop: UIView?, coverStanding: Bool,
                                sourceRect: CGRect?, peek: Bool = false,
                                centredIndex: Int = 0) -> Bool {
        guard window == nil, !entries.isEmpty,
              let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return false }

        let controller = HomeAppSwitcherViewController(entries: entries,
                                                       frozenBackdrop: frozenBackdrop,
                                                       coverStanding: coverStanding,
                                                       sourceRect: sourceRect,
                                                       centredIndex: centredIndex)
        // The pause's already-landed window where one stands
        // in this scene (see `prewarmWindow`), a fresh one
        // only for a door that never paused.
        let window: HomeAppSwitcherWindow
        if let prewarmed = prewarmedWindow, prewarmed.windowScene === scene {
            window = prewarmed
        } else {
            cancelPrewarmedWindow()
            window = HomeAppSwitcherWindow(windowScene: scene)
        }
        // Cards, not a handoff: whatever this window was warmed
        // for, its touches are the stack's until a grown card's
        // live app is proven under its still.
        window.passesTouchesToLiveApp = false
        window.onLiveAppTouch = nil
        prewarmedWindow = nil
        // One level over the desktop, the window host and the quick bar,
        // and under nothing the person is meant to reach; never key, so
        // the desktop keeps the keyboard, the status bar and its own
        // first responder, and this window only ever takes the touches
        // that land on it.
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.backgroundColor = .clear
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = controller
        self.controller = controller
        self.window = window
        // Gone for the cards, whichever door raised them: a pause
        // already faded it at its haptic and this asks for what
        // stands, so no fade restarts; a door that never paused
        // fades it on the entrance's clock. After the prewarmed
        // window is taken or refused above, whose refusal gives
        // the bar back where no cards stand.
        setStatusBarHidden(true, duration: 0.42)
        // Laid out whole and stood at the entrance's first frame
        // while the window is still hidden — frozen picture exactly
        // over the screen it froze, front card exactly over the
        // picture the finger paused on, the rest off the left edge —
        // and only then shown. Nothing visible ever stands anywhere
        // but that first frame, so there is no frame to flash: not
        // cards at their settled places, not a card at no size, not
        // a backdrop a layout pass behind.
        controller.isPeeking = peek
        window.isUserInteractionEnabled = !peek
        controller.view.frame = window.bounds
        controller.prepareEntrance()
        window.isHidden = false
        controller.view.layoutIfNeeded()
        // The first frame committed to the glass, then the
        // motion in this same turn: the flush is what stands
        // the frozen first frame, so the spring mounted
        // after it still starts from exactly that frame --
        // and starts at the next vsync, not a runloop (plus
        // whatever synchronous work queued behind the
        // release) later. That deferred start was the beat
        // of stillness after the finger let go before the
        // cards moved.
        if !peek {
            CATransaction.flush()
            controller.beginEntrance()
        }
        // No haptic here: the pause already tapped once, in the hand.
        return true
    }

    /// Takes the switcher down whole — every lent picture given back, every
    /// card already swiped away closed for good — and only then runs what
    /// follows, so a window being brought forward finds the stage exactly
    /// as its own entrance expects it, its genie picture included.
    /// `liveAppAlreadyInHand`: a grown card's still dissolved
    /// over an app the hand could already touch (the handoff).
    /// Its bar came back while the card grew and its blur went
    /// as the dissolve began, so neither is answered again
    /// here -- by the teardown the hand may be edge-swiping
    /// that very app, and a second answer would take down the
    /// blur its driver just raised, or give back a bar its
    /// pause just hid.
    static func dismiss(animated: Bool, liveAppAlreadyInHand: Bool = false,
                        then: (() -> Void)? = nil) {
        guard let window = self.window, let controller = self.controller else {
            then?()
            return
        }
        self.window = nil
        self.controller = nil
        // Nothing lands on it while it fades: a card tapped mid-fade
        // would bring its window forward with the pictures still lent,
        // and the teardown a beat later would put the card's geometry
        // back on a genie already in flight.
        window.isUserInteractionEnabled = false
        window.onLiveAppTouch = nil
        // The bar back on this exit's own clock, in the breath the
        // exit starts in: the unified exit's 0.46 for the ground
        // tapped and the last card swiped away, Reduce Motion's
        // 0.18, and a plain 0.25 where the window simply goes (a
        // small or split card's own restore, a card with no picture
        // to grow). A card that grew already brought it back while
        // growing, and a retreated peek while retreating; asking
        // again for what stands is nothing. Never at the teardown:
        // the bar arriving whole after the cards have left is the
        // pop this exists to not make.
        if !liveAppAlreadyInHand {
            setStatusBarHidden(false, duration: animated
                               ? (UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.46) : 0.25)
        }
        let teardown = {
            controller.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            then?()
        }
        if !animated, !liveAppAlreadyInHand {
            // A card's app already whole on the glass, or a peek
            // retreated: the pinned layer goes in the same breath,
            // never left blurring the app it stood under.
            HomeWallpaperLayer.setDesktopBlur(false, duration: 0)
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            // The desktop the system had shrunk under the app,
            // held shrunk under the cards (see the controller),
            // comes back on its own spring while the stack
            // leaves and the blur clears -- the return an edge
            // swipe home shows, never the one-frame snap the
            // teardown used to make under the cards.
            // ONE progress for all three, run #62 frames: three
            // clocks read as the shrunk desktop enlarging at once
            // and the exit only after -- the desktop's spring was
            // 45% home at 0.115s and 82% at 0.23s, the blur eased
            // in-out over 0.38s, the cards eased IN over 0.38s
            // (barely moved while the desktop was nearly home).
            // Now a single bounded display link walks cards,
            // blur fraction and desktop on the same eased
            // progress over the same 0.46s; teardown only at the
            // end, at identity, blur already nothing.
            controller.beginUnifiedExit(duration: 0.46) { teardown() }
        } else if animated {
            controller.releaseDesktopShrink(duration: 0.18)
            HomeWallpaperLayer.setDesktopBlur(false, duration: 0.18)
            UIView.animate(withDuration: 0.18, animations: { controller.view.alpha = 0 }) { _ in
                teardown()
            }
        } else {
            teardown()
        }
    }
}

/// One noted built-in: Settings or Sources as a card can know it
/// — an id its opener answers to, a name, an icon, and a picture
/// of it as it was left where one was handed over.
private struct HomeAppSwitcherBuiltIn {
    let id: String
    let title: String
    let icon: UIImage?
    let picture: UIImage?
}

/// The switcher itself: the screen blurred dark, and the cards in
/// iOS's overlapping stack, moved by one hand-drawn pan — no scroll
/// view, because no scroll offset lays cards over each other on an
/// exponential curve, and the curve is the whole look.
private final class HomeAppSwitcherViewController: UIViewController, UIGestureRecognizerDelegate {
    struct Entry {
        /// A running guest window, or a built-in with no window at
        /// all. One entry either way, so the stack, the drag and
        /// the swipe up never ask which they hold; only opening and
        /// closing a card do.
        enum Kind {
            case guest(app: DockAppModel, decorated: DecoratedAppSceneViewController)
            case builtIn(HomeAppSwitcherBuiltIn)
        }

        let kind: Kind
        /// The front window's picture, handed in by the cover that
        /// was swiped: its scene is hidden and its cached picture is
        /// in the cover's hierarchy, so `lc_switcherSnapshotView`
        /// can lend neither. The card's own, never lent — dropped
        /// with the card, no geometry to give back. Guests only; a
        /// built-in carries its picture in its record.
        var injectedPicture: UIView? = nil

        var decorated: DecoratedAppSceneViewController? {
            if case .guest(_, let decorated) = kind { return decorated }
            return nil
        }

        var builtInID: String? {
            if case .builtIn(let builtIn) = kind { return builtIn.id }
            return nil
        }

        var guestUUID: String? {
            if case .guest(let app, _) = kind { return app.appUUID }
            return nil
        }
    }

    /// Where the cards stand on this screen: one shape for all of
    /// them, the screen's own at 0.70 of its width (iOS's card;
    /// 0.78 read too big on device), shortened whole rather than
    /// squashed when the height will not hold it (a phone on its
    /// side). Every card's frame is this one, centred; the stack
    /// is transforms alone.
    private struct Metrics {
        var pictureSize: CGSize
        var cardHeight: CGFloat
        var top: CGFloat
    }

    /// Points of drag per card cycled. crafterm's own step was
    /// 50, and on device a card swiped right left the finger
    /// behind whole — the exponential's slope where a card
    /// leaves is over twice the finger at the centre and ten
    /// times it a card later. 160, with the curve kept only
    /// behind the centre (see `stackOffset`), puts the leaving
    /// card under the finger at the centre and lets it gather
    /// only gently after; a slow hand advances a card in half
    /// of it, a flick in the snap's velocity as before.
    private static let dragPerCard: CGFloat = 160

    /// Newest first: index 0 is the front card, on top of the
    /// stack, and dragging right sends it away to the right and
    /// walks the older cards in behind it, as iOS's stack moves.
    private var cards: [HomeAppSwitcherCard]
    /// Cards swiped away and still flying: out of the stack already,
    /// their apps closed when they land, or at once if the switcher
    /// goes first.
    private var departing: [HomeAppSwitcherCard] = []
    private let stackView = UIView()
    private let stackPan = UIPanGestureRecognizer()
    private let groundTap = UITapGestureRecognizer()
    /// The screen as the pause found it, static under the blur, or
    /// nil from the desktop. Opaque and whole from the first frame:
    /// what moves under the cards — a spring-back, a teardown — is
    /// covered by it, not faded over.
    private let frozenBackdrop: UIView?
    /// Where the front app's picture stood at the pause, in window
    /// coordinates, as its cover reported it — or nil from the
    /// desktop, where no app stands full screen. The front card's
    /// entrance shrinks from here; see the file's head for the
    /// one-frame jump this cannot promise away.
    private let sourceRect: CGRect?
    // No blur or dim of this window's own: the ground is the one
    // live layer in the main window (HomeWallpaperLayer), raised
    // at the pause haptic and pinned there for the cards — the
    // same instance, material and dim the whole way, so nothing
    // here can swap it, stack on it or change its tone. This
    // window stays clear over it, as run #47's did.
    /// Every touch, swallowed, only once the hand has committed
    /// — a card growing into its app, or the ground tapped for
    /// home — so no second answer lands on a switcher already
    /// leaving. Never for a cover merely standing under the
    /// cards: that was the dead beat after every entrance from
    /// an app, the spring-back's whole settle poll (asked every
    /// 80ms, deadline 0.9s, plus the teardown) with the cards
    /// settled on the glass and answering nothing. A shield
    /// rather than interaction switched off: a disabled window
    /// hands its touches to whatever stands under it.
    private let touchShield = UIView()
    /// A hidden cover is still springing back / being torn down
    /// under the cards. The cards themselves — the stack pan, a
    /// card under the finger, its flight up, a tapped card's
    /// growth — never wait on it; only work that touches the
    /// stage does (`whenStageReady`), because the front window
    /// is still the cover's child and a fresh presentation over
    /// it is dropped or lands half gone.
    private var coverStillStanding: Bool
    /// Stage work the hand asked for while the cover stood, in
    /// the order asked — a killed card's close before the open
    /// tapped after it. Bounded by the teardown polls' own
    /// deadlines, drained whole by `noteStageReady`; no timer,
    /// no link, nothing resident past the cards.
    private var stageWaiters: [() -> Void] = []
    /// The ground tapped, or an open with no growth to show:
    /// committed, possibly queued, and no further hand answers.
    private var handCommitted = false
    /// When these cards were raised, for the log line that says
    /// how long the stage actually took.
    private let raisedAt = Date()
    private var metrics: Metrics?
    private var laidOutSize: CGSize = .zero
    /// The stack's one number: 0 with the newest card centred,
    /// a step per older card walked in, rubber-banded past either end
    /// while the finger holds it there and never outside
    /// its ends once it lets go.
    private var drag: CGFloat = 0
    private var dragAtPanStart: CGFloat = 0
    /// Where this stack comes to rest, counted from the
    /// newest card: the desktop's 0, an app's 1. The peek's
    /// scrub is movement relative to it (see `updatePeek`
    /// and the peek commit in `beginEntrance`), so a guest
    /// peek scrubbed nowhere still settles one card on.
    private let restIndex: Int
    /// A card is growing into its app: no second tap, drag or
    /// ground tap may answer meanwhile.
    private var isOpeningCard = false
    /// The opening card's growth, beside the live app it no
    /// longer waits for (see `grow`): landed, fast-forwarded
    /// by the hand's first touch on that app, and the one
    /// thing waiting on the landing (an untouched dissolve
    /// whose grace ran out first). Reset at every tap.
    private var openingGrowthDone = false
    private var openingFastForwarded = false
    private var openingGrowthDoneWork: (() -> Void)?
    /// Stood off the left edge under a desktop drag, not yet the
    /// switcher: no blur, no touches, the desktop unmoved.
    var isPeeking = false
    /// The brief, light share of the system's dimming this
    /// window holds over the blur (never over the cards) while
    /// a cover is torn down under them, or nil. See
    /// `softenCoverTeardown`.
    private var teardownSoftener: UIView?

    // MARK: Cover quarantine (one copy of the app on the glass)

    /// Views the quarantine hid, with the hidden state they had,
    /// so nothing of ours stays hidden past it. Weak: the
    /// system's own views are gone with the teardown.
    private var quarantined: [(view: WeakView, wasHidden: Bool, isCoverBranch: Bool)] = []
    private final class WeakView { weak var view: UIView?; init(_ v: UIView) { view = v } }
    private weak var quarantineContainer: UIView?
    private weak var quarantineCover: UIView?
    private var quarantineLink: CADisplayLink?
    /// The dimming was taken away with the quarantine and its
    /// share is already being travelled (below), so the
    /// teardown must not soften a step that no longer exists.
    private var dimmingAlreadyTravelled = false
    /// The quarantine looked for the system's dimming and
    /// what it found is the whole truth there is: found, its
    /// measured share travels; not found, no guessed black
    /// is stood at the teardown either (see
    /// `softenCoverTeardown`).
    private var dimmingSearched = false
    /// The dimming view itself where it stood somewhere the
    /// quarantine's container pass does not hide (inside the
    /// presenting wrapper, above all), hidden by name and
    /// given back only when the switcher goes -- never by
    /// the siblings' restore, which would stand it back over
    /// the cards mid-entrance.
    private var hiddenDimming: (view: WeakView, wasHidden: Bool)?

    // MARK: The shrunk desktop, held

    /// Frame-measured on device (2026-12-20, every entry in
    /// the recording): the dock's blurred icons stood some
    /// 16 of 720 pixels nearer the middle while the cover
    /// stood -- the system zoom's own shrink of the
    /// presenting desktop, a scale of about 0.95 about the
    /// centre -- and snapped back to full size in the single
    /// frame the unanimated teardown gave the root back, at
    /// rest under settled cards. That snap is the background
    /// flash: not brightness (the ground's tone already
    /// travelled), geometry. The desktop should simply stay
    /// as the app left it until the person goes back to it.
    ///
    /// So the shrink is taken over, once, in the frame the
    /// system lets it go: one transform on the root view
    /// (icons, dock and search capsule together, as the
    /// system had them; the wallpaper and the one blur layer
    /// stand outside the root and are not touched), no
    /// screenshot, no second blur, no standing work at all --
    /// the quarantine's own short-lived link, already running
    /// until the teardown, is what notices the cover gone
    /// before that frame renders. It leaves on a spring when
    /// the ground is tapped or the last card goes, and in the
    /// same unanimated transaction as the cards when an app
    /// takes the glass (the desktop is under it either way).
    /// The desktop's own door never quarantines a cover, so a
    /// desktop that was never shrunk is never shrunk here.
    /// Touches need nothing: the cards' window takes them
    /// while it stands, and UIKit hit-tests a transformed
    /// root through its transform on the way back.
    private weak var desktopRoot: UIView?
    private weak var desktopWindow: UIWindow?
    /// Where the root really stood under the system, last
    /// sane reading before the teardown, where its
    /// presentation layers will swear to one. They may not --
    /// the zoom's transform has answered full-screen here
    /// before -- and then the measured 0.95 about the centre
    /// stands in, said plainly as a measurement of this
    /// system, not a promise about every one.
    private var desktopShrunkRect: CGRect?
    private var desktopShrinkHeld = false
    private var desktopShrinkReleasing = false
    private var coverTeardownStarted = false
    /// The transform armed BEFORE the cover teardown (below),
    /// kept so the short-lived link can put it straight back
    /// if UIKit resets the root while giving it back.
    private var desktopShrinkTransform: CGAffineTransform?
    private var shrinkGuardFrames = 0
    private var quarantineEnded = false
    private var shrinkReassertLogged = false
    private var shrinkRefusalLogged = false
    private var shrinkGuardTicks = 0
    /// A still of the desktop root under the one live blur,
    /// stood the breath before the cover teardown. Frame-
    /// proven 2026-12-20, both entries, at rest under settled
    /// cards: the blurred dock jumped some 22 of 720 pixels
    /// out to full size for exactly one recorded frame, then
    /// 15 back -- UIKit resets the root's transform while
    /// giving it back, that frame commits before any display
    /// link can answer, and the link then reasserts a shrink
    /// that was not quite the system's either. No transform
    /// on a view UIKit owns can promise that frame away, so
    /// the desktop the blur samples through the teardown is
    /// this still, at the scale the system had it, and the
    /// root changes geometry unseen under it. Content under
    /// the live effect, never a blurred picture and never a
    /// second effect; one server snapshot for the cards'
    /// life, no per-frame work, gone on every exit.
    private var desktopStill: UIView?
    /// The root's still inside that opaque composite, the
    /// one part that carries the shrink and springs home on
    /// the ground tap; the wallpaper in it never moves.
    private var desktopStillRoot: UIView?
    /// The wallpaper inside that composite, at whatever
    /// transform the live layer stood at when the still was
    /// made -- a built-in cover's screen zoom above all.
    /// The exit walks it home with everything else.
    private var desktopStillWallpaper: UIView?
    /// The system shrink baked into a cover-sourced still's
    /// content, frame-measured (see `beginUnifiedExit`) --
    /// and measured again per door, because the doors
    /// disagree. A guest's still, 2026-12-20 recording with
    /// the faded-back icon in it: the exit stood still for
    /// its last frames and the swap to the live desktop
    /// moved the baked neighbours alone, the top row some
    /// 3 recorded pixels low and the dock some 4 high --
    /// landed about 1.2% small at 0.925, so a guest cover
    /// bakes about 0.914. A built-in's (Settings/Sources)
    /// landed within a pixel at 0.925 in the run #66 frames,
    /// so that door keeps its own number untouched. Which
    /// one a still was stood under is stored with the still
    /// (`desktopStillBakedShrink`): the exit enlarges the
    /// wrapper by that number's inverse and the faded-back
    /// icon stands inside the wrapper at that same shrink,
    /// so the two readers can never disagree about where an
    /// icon is, even if the front card is swiped away
    /// before the ground is tapped.
    private static let bakedGuestDesktopShrink: CGFloat = 0.914
    private static let bakedBuiltInDesktopShrink: CGFloat = 0.925
    private var desktopStillBakedShrink: CGFloat?
    /// The exact geometry the still was stood at -- the
    /// desktop as the hand left it at the release. The live
    /// root is armed to THIS transform at the teardown, never
    /// to a second reading of its own: two readings of a
    /// system shrink disagreed by a few points on device
    /// (2026-12-20: the blurred dock at y640 of 720 under
    /// the cover, y644 after), and any frame the still failed
    /// to cover showed the difference.
    private var desktopStillTransform: CGAffineTransform?
    private var desktopStillReassertLogged = false
    /// The system dimming's own alpha, read off its view the
    /// breath before the quarantine hides it, or nil.
    private var capturedDimmingAlpha: CGFloat?

    private func noteDesktopShrink() {
        guard let root = desktopRoot, let window = desktopWindow,
              root.window === window, window.bounds.width > 8,
              let rect = HomeAppSwitcher.presentationRect(of: root, in: window)
        else { return }
        let scale = rect.width / window.bounds.width
        guard scale >= 0.88, scale <= 1.001,
              abs(rect.midX - window.bounds.midX) <= 40,
              abs(rect.midY - window.bounds.midY) <= 40 else { return }
        desktopShrunkRect = rect
    }

    /// Armed BEFORE the teardown, in the caller's breath --
    /// the abe78f2 lesson, read off the code: that version
    /// waited for the cover to leave the window, then tried
    /// to shrink the root from a display link. But the
    /// unanimated dismissal reports completion one runloop
    /// later (`dismissZoom`), `enableInteraction` ->
    /// `endQuarantine` invalidated the link whether or not
    /// the cover had actually left, and the hold's own guard
    /// (`quarantineCover?.window == nil`, root in window)
    /// refused in exactly that race -- so on device it
    /// commonly never ran at all, and when the link did see
    /// the cover gone the full-size frame had already been
    /// committed. A repair after the flash cannot unflash it.
    ///
    /// So the shrink stands first and the teardown happens
    /// under it. The settle poll has already proven the
    /// cancelled dismissal landed (no coordinator), so the
    /// system's shrink, wherever it lives, is a model
    /// transform by now: walk the root and its ancestors,
    /// take a sane 0.85..<0.995 scale over as ours, and
    /// neutralise a wrapper's copy in the same breath so
    /// nothing is shrunk twice. No model copy found (the
    /// presenter detached by the full-screen cover, or the
    /// zoom keeping it private) falls back to the last
    /// presentation reading, then the measured 0.95 -- still
    /// armed before the root is given back, so it re-enters
    /// the window already shrunk. The link then only guards:
    /// if UIKit resets the root's transform during the
    /// teardown, the armed one goes straight back, for a
    /// few frames past the cover leaving, then the link dies.
    private func armDesktopShrink() {
        guard coverTeardownStarted, !desktopShrinkHeld, !desktopShrinkReleasing,
              let root = desktopRoot, let window = desktopWindow,
              window.bounds.width > 8 else {
            if !shrinkRefusalLogged { shrinkRefusalLogged = true
            LCNavLog("[LCNav] shrink-arm refused: teardown=%@ held=%@ root=%@ window=%@",
                     coverTeardownStarted ? "yes" : "no",
                     desktopShrinkHeld ? "yes" : "no",
                     desktopRoot != nil ? "yes" : "MISSING",
                     desktopWindow != nil ? "yes" : "MISSING") }
            return
        }
        // What stood on the glass first: the presentation
        // reading. A wrapper's model and the old 0.95 both
        // read larger than the system had it (2026-12-20
        // frames: the dock at 0.92-0.93 under the cover,
        // 0.95 after the reassert -- a permanent step even
        // where the one-frame jump is hidden).
        var scale: CGFloat?
        var source = "measured"
        if let rect = desktopShrunkRect {
            scale = min(max(rect.width / window.bounds.width, 0.88), 1.0)
            source = "presentation"
        }
        var cursor: UIView? = root
        while let view = cursor, !(view is UIWindow) {
            let a = view.transform.a, d = view.transform.d
            if a >= 0.85, a < 0.995, abs(a - d) < 0.02 {
                if scale == nil {
                    scale = a
                    source = view === root ? "root-model" : "wrapper-model"
                }
                if view !== root { view.transform = .identity }
                break
            }
            cursor = view.superview
        }
        let held = scale ?? 1.0
        // The still the release stood is what the eye has had
        // since the hand let go; the root takes its geometry
        // whole, translation included, so the two can never
        // disagree by the few points a fresh reading cost.
        let transform = desktopStillTransform
            ?? CGAffineTransform(scaleX: held, y: held)
        if desktopStillTransform != nil { source = "still" }
        desktopShrinkTransform = transform
        root.transform = transform
        desktopShrinkHeld = true
        shrinkGuardFrames = 0
        LCNavLog("[LCNav] shrink-arm: scale=%.3f source=%@ rootInWindow=%@ coverInWindow=%@",
                 transform.a, source,
                 root.window != nil ? "yes" : "no",
                 quarantineCover?.window != nil ? "yes" : "no")
    }

    /// The armed shrink, put back if the teardown reset it;
    /// arms it first where a path reached here unarmed (a
    /// failed card open restoring the cards, say).
    private func holdDesktopShrink() {
        if !desktopShrinkHeld { armDesktopShrink(); return }
        guard let root = desktopRoot, let transform = desktopShrinkTransform,
              abs(root.transform.a - transform.a) > 0.001 else { return }
        root.transform = transform
        if !shrinkReassertLogged {
            shrinkReassertLogged = true
            LCNavLog("[LCNav] shrink-arm: root was reset by the teardown, armed transform reasserted")
        }
    }

    /// Back to full size. With a duration it springs there
    /// while the cards leave (damping under 1 a touch, as the
    /// system's own return settles; the model is identity
    /// from the first frame, so nothing can be left shrunk by
    /// a teardown landing mid-spring). Without one it is
    /// identity in the caller's transaction.
    func releaseDesktopShrink(duration: TimeInterval?) {
        // Keyed off what is ON the glass, not the held flag:
        // run #61 frames show the shrunk icons perfectly
        // still for the whole 0.38s exit (dock y634 every
        // frame) then full size in the teardown frame
        // (y660) -- the 0.46s UIView spring either never
        // ran (flag/race) or was swallowed, and teardown
        // dropping the still was the pop. Now: if a still
        // or an armed shrink stands, a bounded display
        // link walks BOTH still-root and live root home
        // itself (no animation system to swallow it), and
        // the still is removed only by that link, at
        // identity, past the cards' teardown.
        let still = desktopStill
        let stillRoot = desktopStillRoot
        let start = stillRoot?.transform ?? desktopStillTransform
            ?? desktopShrinkTransform ?? desktopRoot?.transform ?? .identity
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        guard let duration, duration > 0, still != nil || desktopRoot != nil,
              abs(start.a - 1) > 0.001 || abs(start.tx) > 0.5 || abs(start.ty) > 0.5 else {
            still?.removeFromSuperview()
            desktopStill = nil; desktopStillRoot = nil; desktopStillWallpaper = nil; desktopStillTransform = nil; desktopStillBakedShrink = nil
            desktopRoot?.transform = .identity
            return
        }
        desktopShrinkReleasing = true
        desktopStill = nil; desktopStillRoot = nil; desktopStillWallpaper = nil; desktopStillTransform = nil; desktopStillBakedShrink = nil
        desktopRoot?.transform = start
        LCNavLog("[LCNav] desktop-return: link from scale=%.3f over %.2fs still=%@",
                 start.a, duration, still != nil ? "yes" : "no")
        HomeDesktopReturn.run(root: desktopRoot, still: still,
                              stillRoot: stillRoot, from: start,
                              duration: duration) { [weak self] in
            self?.desktopShrinkReleasing = false
        }
    }

    /// The teardown is starting, in the caller's breath: the
    /// shrink's last reading taken while the system still has
    /// it, the dimming softened as before, and the link told
    /// to take the shrink over the frame the cover leaves.
    /// The opaque still directly under the one blur, above the
    /// live root, visible -- wherever the teardown left things.
    func restandStillUnderBlur() {
        guard let still = desktopStill, let window = desktopWindow else { return }
        still.isHidden = false
        if HomeWallpaperLayer.reassertStillUnderDesktopBlur(still, in: window) {
            LCNavLog("[LCNav] desktop-still: restood under the blur, above the root")
        }
    }

    func noteCoverTeardownStarting() {
        noteDesktopShrink()
        coverTeardownStarted = true
        // Before the caller tears anything down: the desktop
        // is already shrunk by us when the system lets go,
        // and its still stands under the blur so the frame
        // UIKit resets the root in is never the frame shown.
        armDesktopShrink()
        standDesktopStill()
        softenCoverTeardown()
    }

    /// The root as the render server has it (materials and
    /// glass included, which a drawn copy would lose), at
    /// the armed shrink, directly under the pinned live
    /// blur. Only where the blur really stands in the main
    /// window -- the cards' entrance pinned it there -- so
    /// the still can never land over a cover or the cards,
    /// which are a window above either way.
    /// `sourceIconHidden` false is the desktop's own door at a
    /// card's tap: no zoom hid any icon there, so no copy is
    /// faded over one already in the picture.
    private func standDesktopStill(sourceIconHidden: Bool = true) {
        guard desktopStill == nil,
              let root = desktopRoot, let window = desktopWindow,
              root.bounds.width > 8, window.bounds.width > 8 else {
            if desktopStill == nil {
                LCNavLog("[LCNav] desktop-still refused: root=%@ window=%@",
                         desktopRoot != nil ? "yes" : "MISSING",
                         desktopWindow != nil ? "yes" : "MISSING")
            }
            return
        }
        // The geometry the hand was looking at, read now --
        // at the release the root is certainly rendered and
        // certainly where the system shrink has it, which
        // was true of neither by the teardown (a settled
        // full-screen cover can hold the presenter off the
        // glass whole, and a snapshot of an unrendered view
        // has no visible content). The armed transform where
        // a teardown path got here first, else the last sane
        // presentation reading whole (scale AND centre, so
        // an off-centre shrink is not re-centred under the
        // eye), else the measured 0.93 about the centre.
        let transform: CGAffineTransform
        var source = "measured"
        if let armed = desktopShrinkTransform ?? desktopStillTransform {
            transform = armed
            source = "armed"
        } else if let rect = desktopShrunkRect {
            let scale = min(max(rect.width / window.bounds.width, 0.88), 1.0)
            transform = CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: min(max(rect.midX - window.bounds.midX, -40), 40),
                ty: min(max(rect.midY - window.bounds.midY, -40), 40))
            source = "presentation"
        } else {
            // No exact reading: full size, never an invented
            // shrink. Run #61 frames: the still stood ~0.915
            // (dock centre y634/720 vs 660 full) and the eye
            // saw the blurred desktop shrink another ring the
            // frame the hand let go -- a guessed 0.93/clamp
            // below where the live desktop stood. Identity can
            // at worst match a desktop the swipe had already
            // brought nearly home; it cannot shrink it.
            transform = .identity
            source = "identity-no-reading"
        }
        guard let made = HomeWallpaperLayer.makeDesktopStill(
                  root: root, rootTransform: transform, in: window)
        else {
            LCNavLog("[LCNav] desktop-still refused: no snapshot of the root")
            return
        }
        // Opaque whole (wallpaper and shrunk root on black,
        // see the layer): run #59's still was the clear-backed
        // root alone, and the teardown's full-size frame
        // showed straight through its clear parts -- a shield
        // with the flash still in it.
        guard HomeWallpaperLayer.standStillUnderDesktopBlur(made.still, in: window) else {
            LCNavLog("[LCNav] desktop-still refused: blur not in the main window")
            return
        }
        desktopStill = made.still
        desktopStillRoot = made.root
        desktopStillWallpaper = made.wallpaper
        desktopStillTransform = transform
        // The front card names the door this still came
        // through, now, while it is certainly the front one.
        desktopStillBakedShrink = cards.first?.builtInID != nil
            ? Self.bakedBuiltInDesktopShrink : Self.bakedGuestDesktopShrink
        if sourceIconHidden { fadeSourceIconIntoStill(wrapper: made.root, in: window) }
        LCNavLog("[LCNav] desktop-still: opaque, stood under the live blur at scale=%.3f baked=%.3f source=%@ teardown=%@",
                 transform.a, desktopStillBakedShrink ?? Self.bakedGuestDesktopShrink,
                 source, coverTeardownStarted ? "yes" : "release")
    }

    /// The front app's icon, faded back into its place in
    /// the still, under the one live blur -- iOS 27's own
    /// answer, asked for on device, and the ground tap's
    /// last frame says why. The system zoom hides the source
    /// icon while its cover stands, so the still holds an
    /// empty slot; run #66 frames, Settings out of the
    /// cards: the desktop travelled home whole and landed
    /// within a pixel, and the gear was simply not there one
    /// recorded frame and whole the next, the teardown swap
    /// itself. No exit timing can soften an icon that only
    /// exists on one side of the swap; it has to be in the
    /// still before the exit starts.
    ///
    /// So, the breath the still stands -- the hand has let
    /// go, the card is travelling, the blur is up -- the
    /// card's own icon image fades in over the empty slot,
    /// INSIDE the still's wrapper and at the baked shrink
    /// about the window's centre: it stands where the baked
    /// icons round it stand, blurred by the same one layer,
    /// and the exit's wrapper walk then carries it home to
    /// exactly the live icon's rect with no clock of its
    /// own, gone with the still in the swap it no longer
    /// shows in. Only where the desktop swears to the place
    /// (the page showing or the dock): across pages, in a
    /// folder, or with no icon image to hand, nothing is
    /// stood and the slot stays empty as before. The cover
    /// door only, by construction -- the desktop's own door
    /// stands no still, and its icons were never hidden.
    /// Said plainly: a badge the zoom also hid (Sources'
    /// count) is not drawn here and may still arrive with
    /// the live desktop, small; the icon was the flash.
    /// Cost: one image view of an image the card already
    /// holds, one 0.35s alpha fade the render server runs,
    /// no snapshot, no second blur, nothing resident past
    /// the still.
    private func fadeSourceIconIntoStill(wrapper: UIView, in window: UIWindow) {
        guard let card = cards.first, let image = card.headerIcon else {
            LCNavLog("[LCNav] still-icon: no front card icon, slot left empty")
            return
        }
        // Who the front card is, as a desktop item id: a
        // built-in's id already is one; a guest is the icon
        // its standing cover zoomed out of, checked against
        // the window's own folder where that is known, else
        // the app's home key in so many words.
        let id: String?
        if let builtInID = card.builtInID {
            id = builtInID
        } else if let app = card.app {
            let relative = app.appInfo?.relativeBundlePath
            if let source = LCZoomCoverState.shared.cover?.sourceID,
               relative.map({ source.hasSuffix(":" + $0) }) ?? true {
                id = source
            } else if let bundle = app.appInfo?.bundleIdentifier(), let relative {
                id = "app:\(bundle):\(relative)"
            } else {
                id = nil
            }
        } else {
            id = nil
        }
        guard let id, let frame = HomeAppSwitcher.desktopIconFrame?(id),
              frame.width > 8, frame.height > 8,
              window.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
            LCNavLog("[LCNav] still-icon: no sworn place for %@, slot left empty",
                     id ?? "unknown")
            return
        }
        let shrink = desktopStillBakedShrink
            ?? (card.builtInID != nil ? Self.bakedBuiltInDesktopShrink
                                      : Self.bakedGuestDesktopShrink)
        let centre = CGPoint(
            x: window.bounds.midX + (frame.midX - window.bounds.midX) * shrink,
            y: window.bounds.midY + (frame.midY - window.bounds.midY) * shrink)
        let icon = UIImageView(image: image)
        icon.frame = CGRect(x: centre.x - frame.width * shrink / 2,
                            y: centre.y - frame.height * shrink / 2,
                            width: frame.width * shrink,
                            height: frame.height * shrink)
        icon.contentMode = .scaleAspectFill
        // The desktop's own corner, at the size it stands:
        // the exit scales the wrapper, corner and all, to
        // the live icon's exact shape.
        icon.layer.cornerRadius = frame.width * shrink * CGFloat(HomeDesign.iconCornerFraction)
        icon.layer.cornerCurve = .continuous
        icon.clipsToBounds = true
        icon.isUserInteractionEnabled = false
        icon.alpha = 0
        wrapper.addSubview(icon)
        LCNavLog("[LCNav] still-icon: %@ fading in at %.0f,%.0f %.0fx%.0f (live %.0f,%.0f %.0fx%.0f) under the blur",
                 id, icon.frame.origin.x, icon.frame.origin.y,
                 icon.frame.width, icon.frame.height,
                 frame.origin.x, frame.origin.y, frame.width, frame.height)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.35,
                       delay: 0, options: [.curveEaseOut]) {
            icon.alpha = 1
        }
    }

    /// Hides, in the caller's transaction, every subview of the
    /// lowest container the cover and the desktop share except
    /// the desktop's own branch, the wallpaper and the one blur
    /// layer -- the cover, any zoom clone/snapshot the system
    /// is animating instead of it, and its dimming view, known
    /// or not -- and re-hides on every display frame until
    /// `endQuarantine`, so a copy the cancelled dismissal adds
    /// or unhides mid-spring never reaches the glass (the link
    /// runs before the frame renders). Exactly one copy of the
    /// app is then visible: the front card, stood at the
    /// driver's held geometry before this is called.
    ///
    /// The ground, same breath: taking the dimming away here
    /// instead of at the teardown would move the measured step
    /// (ground some 0.79-0.87 of its settled brightness while
    /// the cover stood, 2026-12-20 frames) to the release
    /// frame whole. Its share -- 0.17 black, under the stack,
    /// never over a card -- is stood in the very transaction
    /// that hides the dimming, so the release frame keeps the
    /// brightness the hand was looking at, and travelled to
    /// nothing over the entrance's own 0.46s, while the cards
    /// are moving: no standing dim, no pause dark, nothing
    /// left to jump when the teardown lands at rest. Said
    /// plainly: 0.17 is the measured middle of a dimming that
    /// is not uniform over the screen, so a few percent may
    /// still travel visibly on some wallpapers; it cannot step
    /// in one frame any more. Only where a sibling besides the
    /// cover branch was actually hidden -- with no dimming view
    /// found, the old teardown softener stays the fallback.
    /// The system's dimming, measured off its own view
    /// instead of guessed: a dark, near-black sibling of
    /// the desktop and the cover (or one level inside it),
    /// its presentation opacity -- an interactive transition
    /// holds the current share there, the model may already
    /// read the end -- times its colour's alpha. The fixed
    /// 0.17 this replaces was the middle of a share that
    /// moves with how far the hand shrank the screen:
    /// 2026-12-20 frames, the ground jumped some 17 percent
    /// lighter in the one release frame from Settings
    /// (dimming near 0.29, share 0.17) and barely moved
    /// from the guest (near 0.15). Nil where no such view
    /// stands, and the old middle then stands in, logged.
    private static func dimming(in container: UIView, root: UIView,
                                cover: UIView) -> (view: UIView, alpha: CGFloat)? {
        let exempt = HomeWallpaperLayer.quarantineExemptViews
        var best: (view: UIView, alpha: CGFloat)?
        var seen = Set<ObjectIdentifier>()
        func read(_ view: UIView) {
            guard seen.insert(ObjectIdentifier(view)).inserted,
                  !view.isHidden, let colour = view.backgroundColor else { return }
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha),
                  red < 0.15, green < 0.15, blue < 0.15, alpha > 0.02,
                  view.bounds.width > container.bounds.width * 0.8,
                  view.bounds.height > container.bounds.height * 0.8 else { return }
            let opacity = CGFloat(view.layer.presentation()?.opacity ?? Float(view.alpha))
            let effective = alpha * opacity
            if effective > 0.02, effective < 0.6, effective > (best?.alpha ?? 0) {
                best = (view, effective)
            }
        }
        // Every host on the root's way up to the container,
        // not the container alone: a dimming stood inside the
        // presenting wrapper was invisible to run #59's
        // search AND to its quarantine pass, so a guessed
        // 0.17 share was stood over a dimming still standing
        // (darker in the release frame), travelled away, and
        // the real dimming then left unsoftened at the
        // teardown -- two steps where the hand asked for
        // none. The desktop's own content is never searched:
        // a dark full-size view in there is the person's.
        var hosts: [UIView] = []
        var cursor: UIView? = root.superview
        while let host = cursor {
            hosts.append(host)
            if host === container { break }
            cursor = host.superview
        }
        if !hosts.contains(where: { $0 === container }) { hosts.append(container) }
        for host in hosts {
            for sub in host.subviews {
                if sub === root || root.isDescendant(of: sub) { continue }
                if sub === cover { continue }
                if cover.isDescendant(of: sub) {
                    // A dimming can stand in the cover's own wrapper,
                    // beside it: skipping the wrapper whole (run #62)
                    // searched everywhere but where it stood, so no
                    // share ever stood and the ground jumped lighter
                    // in the release frame. Its children, never the
                    // cover branch itself.
                    for child in sub.subviews
                    where child !== cover && !cover.isDescendant(of: child) {
                        read(child)
                        for grandchild in child.subviews { read(grandchild) }
                    }
                    continue
                }
                if exempt.contains(where: { $0 === sub || $0.isDescendant(of: sub) }) { continue }
                read(sub)
                for child in sub.subviews { read(child) }
            }
        }
        return best
    }

    func quarantine(_ coverView: UIView) {
        coverView.isHidden = true
        guard isViewLoaded, let window = coverView.window,
              let root = window.rootViewController?.view else { return }
        func ancestors(of v: UIView) -> [UIView] {
            var out: [UIView] = []; var cur: UIView? = v
            while let c = cur { out.append(c); cur = c.superview }
            return out
        }
        // The shrink's references FIRST, unconditionally: a
        // full-screen cover can take the presenter out of the
        // window, leaving no shared container -- and the old
        // early return then left no root, no cover and no link
        // for the shrink to ever be armed from.
        quarantineCover = coverView
        desktopRoot = root
        desktopWindow = window
        noteDesktopShrink()
        // The ground frozen HERE, in the release's own
        // transaction, not at the teardown half a second
        // later. Frame-measured 2026-12-20 (run #60): the
        // hand held a steady shrunk desktop, the cards
        // travelled over it steady, and some 0.54s after the
        // release the blurred dock jumped 24 of 720 pixels
        // out to full size for exactly one recorded frame,
        // then 20 back -- the teardown frame, still blurred,
        // wallpaper unmoved, only the root's geometry reset
        // by UIKit and reasserted a frame later. The still
        // stood at the teardown did not cover it, and read
        // off the code it could not be trusted to: it was
        // not exempt from the quarantine pass below, whose
        // link hides every non-exempt sibling in the shared
        // container on every display frame until the
        // teardown ends -- where that container is the
        // window, the link hid the shield itself the frame
        // after it stood -- and by then a settled full-screen
        // cover may hold the presenter off the glass, whose
        // snapshot has no visible content at all. At the
        // release the root is rendered, at the geometry the
        // hand left, and the cards are already up over it:
        // the one blur pinned first (the entrance's own pin,
        // a runloop early; already wanted from the pause, so
        // placement only, its fraction untouched), the opaque
        // still directly under it, exempt below and reasserted
        // by the same bounded link. The cancelled dismissal's
        // spring-back, the teardown's reset and the root's
        // return all happen unseen under one unmoving
        // picture, and the root is armed to that picture's
        // exact transform, so nothing the eye can reach ever
        // changes geometry until the ground tap springs it
        // home. One server snapshot, as before, just earlier.
        HomeWallpaperLayer.pinDesktopBlurForSwitcher(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.42)
        standDesktopStill()
        let rootChain = ancestors(of: root)
        guard let container = ancestors(of: coverView).first(where: { c in
            rootChain.contains(where: { $0 === c })
        }) else {
            LCNavLog("[LCNav] switcher quarantine: no shared container (rootInWindow=%@); shrink guard link only",
                     root.window != nil ? "yes" : "no")
            // The still already stands undimmed here too: the
            // dimming's share travels the same way, or this door
            // keeps the one-frame step the other lost.
            standDimmingShare(captured: nil, hidSibling: false)
            startQuarantineLink()
            return
        }
        quarantineContainer = container
        dimmingSearched = true
        let foundDimming = Self.dimming(in: container, root: root, cover: coverView)
        capturedDimmingAlpha = foundDimming?.alpha
        let hidSibling = applyQuarantine()
        // The dimming by name, where the container pass could
        // not reach it: hidden in this same transaction as
        // its share below, so the ground neither doubles it
        // nor loses it for a frame.
        if let foundDimming, !foundDimming.view.isHidden {
            hiddenDimming = (WeakView(foundDimming.view), foundDimming.view.isHidden)
            foundDimming.view.isHidden = true
        }
        LCNavLog("[LCNav] switcher quarantine: container=%@ hid=%d sibling=%@ views=%@",
                 NSStringFromClass(type(of: container)), quarantined.count,
                 hidSibling ? "yes" : "no",
                 quarantined.compactMap { $0.view.view.map { NSStringFromClass(type(of: $0)) } }
                     .joined(separator: ","))
        // The share ONLY where a dimming was actually found
        // and taken away, at its measured alpha. Run #59
        // stood it wherever any sibling was hidden -- a zoom
        // clone was enough -- at a guessed 0.17 where nothing
        // was measured: black dropped on in one frame over a
        // ground that may have lost no dimming at all, which
        // is a flash of our own making. Eased both ways over
        // the entrance's own travel, not eased out: ease-out
        // gave most of the brightness back in the first
        // stretch, while the cards had barely moved.
        standDimmingShare(captured: capturedDimmingAlpha, hidSibling: hidSibling)
        startQuarantineLink()
    }

    /// The system's dimming, let go gradually. Run #62 frames,
    /// native rate: ground 96.1 the frame the hand held, 117.4
    /// the next recorded frame, flat after -- no share stood at
    /// all, because the search found no dimming view (it may
    /// stand in the cover's wrapper, or not be a plain black
    /// view at all) and the old code then refused any share.
    /// But the opaque still under the blur is proof enough: it
    /// is the UNDIMMED desktop (wallpaper plus root), so
    /// whatever the system dimmed is gone the frame it stands.
    /// Measured view where one is found, else the frame-measured
    /// share of that step (96.1/118.1 = 0.186 black; 0.18, never
    /// darker than the hand was looking at), only over a still
    /// -- the desktop's own door stands neither still nor share.
    /// 0.70s ease-in-out from the release frame itself: the
    /// ground lightens continuously to its settled tone while
    /// the cards travel, no one-frame step, no added dark first.
    private func standDimmingShare(captured: CGFloat?, hidSibling: Bool) {
        guard teardownSoftener == nil else { return }
        guard let alpha = captured ?? (desktopStill != nil ? CGFloat(0.18) : nil) else {
            LCNavLog("[LCNav] switcher dimming: captured=none still=no hidSibling=%@; no share",
                     hidSibling ? "yes" : "no")
            return
        }
        dimmingAlreadyTravelled = true
        let share = UIView(frame: view.bounds)
        share.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        share.backgroundColor = .black
        share.alpha = min(max(alpha, 0.03), 0.45)
        share.isUserInteractionEnabled = false
        view.insertSubview(share, belowSubview: stackView)
        teardownSoftener = share
        LCNavLog("[LCNav] switcher dimming: share=%.3f source=%@ still=%@ hidSibling=%@ fade=0.70 easeInOut",
                 share.alpha, captured != nil ? "measured-view" : "frame-measured",
                 desktopStill != nil ? "yes" : "no", hidSibling ? "yes" : "no")
        UIView.animate(withDuration: 0.70, delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction]) {
            share.alpha = 0
        } completion: { [weak self] _ in
            share.removeFromSuperview()
            if self?.teardownSoftener === share { self?.teardownSoftener = nil }
        }
    }

    private func startQuarantineLink() {
        guard quarantineLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(quarantineTick))
        link.add(to: .main, forMode: .common)
        quarantineLink = link
    }

    @objc private func quarantineTick() {
        if !quarantineEnded { _ = applyQuarantine() }
        // The shield still standing, visible, directly under
        // the one blur -- checked only while this bounded
        // link already runs, moved only where something
        // (UIKit giving the root back over it, say) actually
        // displaced it. No new link, no per-frame work past
        // the teardown.
        if let still = desktopStill, let window = desktopWindow,
           HomeWallpaperLayer.reassertStillUnderDesktopBlur(still, in: window)
            || still.isHidden {
            still.isHidden = false
            if !desktopStillReassertLogged {
                desktopStillReassertLogged = true
                LCNavLog("[LCNav] desktop-still: displaced or hidden, put back under the live blur")
            }
        }
        guard coverTeardownStarted else { noteDesktopShrink(); return }
        // Guard only, never the repair: the shrink was armed
        // before the teardown; this puts it back in the same
        // frame if UIKit reset the root, and dies a few
        // frames after the cover is really gone -- bounded,
        // never resident.
        // Never fight a release or a card opening, and never
        // outlive ~3s even if a cover refuses to leave. A card
        // tapped while the cover still stands is not that fight,
        // though (2026-12-21, gestures live from the entrance):
        // its growth is pictures in this window alone, the real
        // open queued behind the teardown, and killing the link
        // for it would stop the quarantine pass mid-teardown —
        // the cover or the system's copy free to show under a
        // card not yet full screen. The link yields to an opening
        // only once the stage is the opening's.
        shrinkGuardTicks += 1
        if desktopShrinkReleasing || (isOpeningCard && !coverStillStanding)
            || shrinkGuardTicks > 180 {
            quarantineLink?.invalidate(); quarantineLink = nil; return
        }
        holdDesktopShrink()
        if quarantineCover?.window == nil {
            shrinkGuardFrames += 1
            if quarantineEnded { restoreQuarantineSiblings() }
            if shrinkGuardFrames >= 4 {
                quarantineLink?.invalidate()
                quarantineLink = nil
                LCNavLog("[LCNav] shrink-arm: cover gone, guard link stopped, held=%@",
                         desktopShrinkHeld ? "yes" : "no")
            }
        }
    }

    private func restoreQuarantineSiblings() {
        guard let container = quarantineContainer, container is UIWindow else { return }
        for entry in quarantined where !entry.isCoverBranch {
            entry.view.view?.isHidden = entry.wasHidden
        }
        quarantined.removeAll { !$0.isCoverBranch }
    }

    /// One pass: hide every non-exempt subview of the container
    /// not already recorded. True where a sibling besides the
    /// cover's own branch was hidden this pass or an earlier one.
    @discardableResult
    private func applyQuarantine() -> Bool {
        guard let container = quarantineContainer, let cover = quarantineCover,
              let window = container as? UIWindow ?? container.window,
              let root = window.rootViewController?.view else {
            return quarantined.contains { !$0.isCoverBranch }
        }
        let exempt = HomeWallpaperLayer.quarantineExemptViews
        for sub in container.subviews {
            if sub === root || root.isDescendant(of: sub) { continue }
            // Our own shield, never the system's copy: hiding
            // it here was the one-frame full-size desktop.
            if sub === desktopStill { continue }
            if exempt.contains(where: { $0 === sub || $0.isDescendant(of: sub) }) { continue }
            if !quarantined.contains(where: { $0.view.view === sub }) {
                quarantined.append((WeakView(sub), sub.isHidden,
                                    sub === cover || cover.isDescendant(of: sub)))
            }
            sub.isHidden = true
        }
        cover.isHidden = true
        return quarantined.contains { !$0.isCoverBranch }
    }

    /// The teardown is done: the link stops first -- a card
    /// tapped next presents a fresh cover in that window, and
    /// nothing here may hide it -- and every view of ours that
    /// is still standing gets its own hidden state back. The
    /// system's transition views are gone with their container
    /// by now; a cover branch or a container sibling somehow
    /// still in place stays hidden rather than reappearing over
    /// the cards, and is given back only when the switcher
    /// itself is torn down (`tearDown`).
    func endQuarantine() {
        quarantineEnded = true
        guard coverTeardownStarted else {
            quarantineLink?.invalidate(); quarantineLink = nil
            restoreQuarantineSiblings(); return
        }
        holdDesktopShrink()
        // The abe78f2 race, closed: completion can report
        // while SwiftUI still has the cover in the window.
        // The link is NOT killed here then -- it stops itself
        // a few frames after the cover really leaves, and
        // restores the siblings only then. Nothing here hides
        // anything any more (`quarantineEnded`), so a fresh
        // cover a tapped card presents is never touched.
        if quarantineCover?.window == nil {
            restoreQuarantineSiblings()
            if quarantineLink == nil { return }
        } else {
            LCNavLog("[LCNav] shrink-arm: teardown reported with cover still in window; guard link kept")
            startQuarantineLink()
        }
    }

    /// Every quarantined view still alive back as it stood --
    /// the switcher is going, so a cover that somehow survived
    /// its teardown is the stage's again, never left hidden.
    private func restoreQuarantine() {
        quarantineLink?.invalidate()
        quarantineLink = nil
        for entry in quarantined { entry.view.view?.isHidden = entry.wasHidden }
        quarantined = []
        if let hiddenDimming { hiddenDimming.view.view?.isHidden = hiddenDimming.wasHidden }
        hiddenDimming = nil
        quarantineContainer = nil
        quarantineCover = nil
    }

    /// The deep-then-light step, lessened and nothing more.
    /// Frame-measured on device (2026-12-20): the ground held
    /// steady through the cards' travel and settling, then
    /// jumped a sixth to a third lighter in the single frame
    /// the unanimated teardown gave the system's dimming of
    /// the presenting desktop back -- some 0.3s after the
    /// cards had landed, at rest, which is why it read as a
    /// flash. A black share cannot subtract that dimming
    /// while the cover stands, and holding the whole of it
    /// afterwards and letting it go slowly was tried and read
    /// as a darkened ground. So only about half of it is held
    /// -- 0.08, stood in the teardown's own breath, before
    /// it, so no frame shows the whole step -- and it is gone
    /// in 0.32s: half the step at once, the rest travelled
    /// quickly, the ground never darker than the system had
    /// it a frame earlier but for the instant the two overlap
    /// if a teardown takes a turn (a built-in's SwiftUI close
    /// may). Only an entrance over a standing cover ever had one over
    /// the desktop; the desktop's own door darkens nothing,
    /// and a peek, a refusal or a swipe home never reaches
    /// here. Under the stack, so no card is dimmed.
    func softenCoverTeardown() {
        // Where the quarantine searched, its answer stands:
        // a dimming found is already travelling above, and
        // none found means this guessed black -- dropped on
        // whole, flushed to the glass before a teardown
        // SwiftUI may land a runloop or more later -- was
        // itself a dark frame with nothing to soften. Only a
        // door that never quarantined keeps the old share,
        // and even there nothing is flushed ahead of the
        // teardown it belongs to.
        guard coverStillStanding, teardownSoftener == nil, !dimmingAlreadyTravelled,
              !dimmingSearched, isViewLoaded else { return }
        let softener = UIView(frame: view.bounds)
        softener.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        softener.backgroundColor = .black
        softener.alpha = 0.16
        softener.isUserInteractionEnabled = false
        view.insertSubview(softener, belowSubview: stackView)
        teardownSoftener = softener
        // Same transaction as the teardown the caller runs
        // next, never flushed ahead of it: a share committed
        // first is a dark frame standing alone.
        UIView.animate(withDuration: 0.32, delay: 0.05,
                       options: [.curveEaseOut, .allowUserInteraction]) {
            softener.alpha = 0
        } completion: { [weak self] _ in
            softener.removeFromSuperview()
            if self?.teardownSoftener === softener { self?.teardownSoftener = nil }
        }
    }

    /// The stack drawn in under the finger, scrubbed as a
    /// stack: the whole group stands shifted off the left edge
    /// by `peekShift`, so the front card shows 40 points plus
    /// three quarters of the travel past the first few points,
    /// never more than 92 of that share, and movement since
    /// the peek stood maps one-to-one onto the stack's own
    /// `drag` -- slide further in and the front card leaves to
    /// the right while the next walks in behind it, slide back
    /// and the same line runs in reverse, both through the one
    /// `layoutStack` every other stack motion uses. The shift
    /// is read inside `applyStack`, so a card's transform is
    /// still written in the one place (`applyCardTransform`),
    /// its shadow constant and the ground the one live blur.
    /// Let go armed and `beginEntrance` carries it from exactly
    /// here, release velocity and all, to the card the scrub
    /// was headed for; let go any other way and it retreats.
    private var peekShift: CGFloat = 0
    /// The peek's card scale, small at first touch and
    /// growing to the stack's own as the hand travels in:
    /// iOS's cards assemble under the finger, they do not
    /// arrive whole at the haptic. Folded into applyStack
    /// beside peekShift, one transform writer still.
    private var peekScale: CGFloat = 1
    /// The travel where this peek first stood: scrub is the
    /// movement since, so a hand that dragged far in before
    /// pausing still finds the newest card in front, and only
    /// what it does after the pause walks the stack.
    private var peekAnchorTravel: CGFloat?

    func updatePeek(travel: CGFloat) {
        guard isPeeking, !entranceBegun,
              let front = cards.first, front.bounds.width > 0 else { return }
        if peekAnchorTravel == nil {
            // No animator on a transform the finger is about
            // to write directly, and none wrapped round the
            // first write either (that left a CA animation
            // running under the finger -- the cards shrank,
            // then grew back).
            for card in cards { card.layer.removeAllAnimations() }
            peekAnchorTravel = travel
            LCNavLog("[LCNav] switcher peek scrub stands, cards=%d travel=%.0f",
                     cards.count, travel)
        }
        guard let peekAnchorTravel else { return }
        // Continuous from the finger's first points, not a
        // reveal that stands whole at the haptic: travel
        // maps to how far the stack has slid in from the
        // left, how large the cards stand, and how soft
        // the ground is, all on the one progress. At the
        // lock travel the cards stand at stack size with
        // their leading share on the glass; past it the
        // scrub walks the stack itself (drag below).
        let progress = min(max((travel - 4) / 150, 0), 1)
        let eased = progress * progress * (3 - 2 * progress)
        peekScale = 0.68 + 0.32 * eased
        let reveal = eased * front.bounds.width * 0.62
        peekShift = reveal - (front.center.x + front.bounds.width / 2) * peekScale
        drag = rubberBanded(max(travel - peekAnchorTravel, 0) * 0.35)
        HomeWallpaperLayer.scrubDesktopBlur(progress: eased)
        layoutStack()
    }

    func retreatPeek(then: @escaping () -> Void) {
        isPeeking = false
        HomeWallpaperLayer.scrubDesktopBlur(progress: 0)
        // The entrance owns the transforms once it has begun;
        // a late retreat must not write over it.
        guard !entranceBegun, peekAnchorTravel != nil,
              let front = cards.first, front.bounds.width > 0 else {
            peekAnchorTravel = nil
            peekShift = 0
            peekScale = 1
            then()
            return
        }
        peekAnchorTravel = nil
        // Wholly past the left edge, shadow and all, the stack
        // reset to its newest card as it goes: the same
        // `layoutStack`, animated, no second writer.
        let offShift = -40 - (front.center.x + front.bounds.width / 2)
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState]) {
            self.peekShift = offShift
            self.peekScale = 0.68
            self.drag = 0
            self.layoutStack()
        } completion: { _ in
            self.peekShift = 0
            self.peekScale = 1
            then()
        }
    }

    init(entries: [Entry], frozenBackdrop: UIView?, coverStanding: Bool,
         sourceRect: CGRect?, centredIndex: Int = 0) {
        // Entries arrive last-opened last; the stack reads the
        // other way, newest in front.
        let ordered: [Entry] = Array(entries.reversed())
        cards = ordered.map { entry in HomeAppSwitcherCard(entry) }
        self.frozenBackdrop = frozenBackdrop
        coverStillStanding = coverStanding
        self.sourceRect = sourceRect
        // Where the stack comes to rest, in the stack's own one
        // number and on a card exactly -- never between two, so
        // the name, the snap and the swipe up all read the state
        // a drag of that many cards would have left, because it
        // is that state. Set before the entrance's first frame
        // is stood, so the entrance simply travels to it: from
        // inside an app the front card shrinks from the picture
        // the hand held straight to its place at the right in
        // the one spring it always took, the card before it in
        // from the left to the centre, no second motion laid
        // over the first and nothing standing centred only to
        // be moved again. Clamped to the cards there are: the
        // one card is centred whichever door raised it.
        restIndex = min(max(centredIndex, 0), max(cards.count - 1, 0))
        drag = CGFloat(restIndex) * Self.dragPerCard
        super.init(nibName: nil, bundle: nil)
    }

    /// The shield stands exactly while the hand is committed,
    /// never while a cover merely stands.
    private func updateTouchShield() {
        if isViewLoaded { touchShield.isHidden = !(isOpeningCard || handCommitted) }
    }

    /// Work that touches the stage, now where no cover stands,
    /// else queued behind its teardown — the gesture that asked
    /// for it has already been answered on the glass either way.
    private func whenStageReady(_ label: String, _ work: @escaping () -> Void) {
        guard coverStillStanding else { work(); return }
        stageWaiters.append(work)
        LCNavLog("[LCNav] switcher stage-wait: %@ queued behind cover teardown (%.2fs in, %d waiting)",
                 label, Date().timeIntervalSince(raisedAt), stageWaiters.count)
    }

    /// A committed hand with no growth to show — the ground
    /// tapped, a small window's restore: shielded from here so
    /// nothing answers twice, its stage work now or queued.
    /// Said plainly: queued, the cards stand still for the
    /// teardown's remainder rather than leaving over a cover
    /// still springing back (the unified exit walks a desktop
    /// shrink and still that only exist once it is gone, and
    /// starting it early is the entrance flash returning) —
    /// but the tap is honoured without being asked for again,
    /// where the shield used to swallow it whole.
    private func commitToStage(_ label: String, _ work: @escaping () -> Void) {
        handCommitted = true
        updateTouchShield()
        whenStageReady(label, work)
    }

    /// The cover is gone (`HomeAppSwitcher.enableInteraction`):
    /// the queued stage work runs in the order the hand asked
    /// for it. The gestures were never waiting — this only
    /// releases what they committed.
    func noteStageReady() {
        let wasStanding = coverStillStanding
        coverStillStanding = false
        let waiting = stageWaiters
        stageWaiters = []
        LCNavLog("[LCNav] switcher stage ready: cover was %@, %.2fs after cards raised, %d queued action(s) running",
                 wasStanding ? "standing" : "never standing",
                 Date().timeIntervalSince(raisedAt), waiting.count)
        for work in waiting { work() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The screen frozen as the pause found it, first and whole,
        // where there is one. The blurred ground is not here at
        // all: it is the one live layer in the main window under
        // this clear one, already standing from the haptic.
        if let frozenBackdrop {
            frozenBackdrop.frame = view.bounds
            frozenBackdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            frozenBackdrop.isUserInteractionEnabled = false
            view.addSubview(frozenBackdrop)
        }
        stackView.frame = view.bounds
        stackView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stackView)

        // A tap on the ground goes home. On the stack view, which is
        // the whole ground, and only for touches that land on it
        // itself: a card's own tap is the card's.
        groundTap.addTarget(self, action: #selector(groundTapped))
        groundTap.delegate = self
        stackView.addGestureRecognizer(groundTap)

        // Sideways is the stack's, wherever the finger lands, ground
        // or card; mostly vertical on a card is that card's swipe
        // up. Each pan's own should-begin gate says which, so
        // whichever UIKit asks first, the wrong one fails and the
        // right one begins.
        stackPan.addTarget(self, action: #selector(stackPanned(_:)))
        stackPan.delegate = self
        stackPan.maximumNumberOfTouches = 1
        stackView.addGestureRecognizer(stackPan)

        // Oldest in first, so the newest stands on top of the stack
        // and each card covers the one behind it but for its
        // peeking strip, as iOS stacks them.
        let backToFront: [HomeAppSwitcherCard] = Array(cards.reversed())
        for card in backToFront {
            card.onTap = { [weak self] card in self?.open(card) }
            card.onSwipeAway = { [weak self] card in self?.swipeAway(card) }
            stackView.addSubview(card)
        }
        touchShield.frame = view.bounds
        touchShield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        touchShield.backgroundColor = .clear
        touchShield.isHidden = true
        view.addSubview(touchShield)
        // Whole at once, never faded up: from an edge pause the
        // frozen picture has to cover the spring-back from the
        // first frame, and a view fading in would show it through
        // the whole fade. The blur, the dim and the cards are the
        // entrance.
        view.alpha = 1
    }

    // MARK: The stack's mathematics (crafterm/swiftui-app-switcher, MIT)

    /// The exponential the stack stands on: a card far behind
    /// barely moves, the one leaving accelerates away.
    private static func curveX(_ t: CGFloat) -> CGFloat {
        CGFloat(pow(1.8, Double(t) / 20))
    }

    /// Card `index`'s offset from centre at this drag, in card
    /// units first: 0 centred, negative behind, positive
    /// leaving to the right. Behind the centre it is the demo's
    /// exponential whole, refitted to a 402-point phone and read
    /// in its own 50-point step whatever the finger's step is —
    /// at rest the centred card exactly on the screen's centre
    /// (its frame is already centred; this offset is 0 there),
    /// the one behind peeking out some 60 points to its left,
    /// the rest crowded to a rim. The demo's own constant put
    /// the centred card 10.1 points right of centre — a single
    /// card no less — so the curve is read from its value at
    /// the centre instead: every card, at every drag, stands
    /// that same 10.1 points left of where it stood, the
    /// stack's shape, spacing and finger travel untouched,
    /// only its middle now the screen's. Leaving, the
    /// exponential is what threw the card off the finger, so
    /// there the card travels with the finger one to one at
    /// the centre plus a gentle square that lands it, one
    /// card on, 275 points right of the centred card, reached
    /// at under two and a half times the finger at the very
    /// end instead of ten. Coming back from the right rides
    /// the same line in reverse, so it settles onto the
    /// finger instead of arriving ahead of it.
    private static func stackOffset(index: Int, drag: CGFloat) -> CGFloat {
        let place = drag / dragPerCard - CGFloat(index)
        if place <= 0 {
            return curveX(150 + place * 50) - curveX(150)
        }
        return dragPerCard * place + 115 * place * place
    }

    /// In front at full size, a touch smaller the further behind,
    /// never below 0.94.
    private static func stackScale(offset: CGFloat) -> CGFloat {
        offset > 0 ? 1 : max(0.94, 1 - abs(offset) / 2000)
    }

    private var maxDrag: CGFloat {
        CGFloat(max(cards.count - 1, 0)) * Self.dragPerCard
    }

    /// Past either end the stack gives, against a band: the excess
    /// through x / (1 + x / 120), so it always moves a little and
    /// never far, and the snap on release has somewhere to spring
    /// back from.
    private func rubberBanded(_ raw: CGFloat) -> CGFloat {
        if raw < 0 {
            let excess = -raw
            return -excess / (1 + excess / 120)
        }
        if raw > maxDrag {
            let excess = raw - maxDrag
            return maxDrag + excess / (1 + excess / 120)
        }
        return raw
    }

    /// One card where the stack puts it. The offset is clamped for
    /// display alone — the curve sends a card two cycles gone
    /// thousands of points right, and a shadowed card that far out
    /// is work nobody sees; a screen and a card past the edge is
    /// already nowhere. Only the centred card's title shows,
    /// cross-fading through nothing halfway between two cards, as
    /// iOS keeps one name over the stack.
    private func applyStack(to card: HomeAppSwitcherCard, index: Int) {
        let offset = Self.stackOffset(index: index, drag: drag)
        let limit = view.bounds.width + (metrics?.pictureSize.width ?? 0)
        // The peek's whole-group shift, zero at every other
        // time: folded in here so `applyCardTransform` stays
        // the one writer of a card's transform.
        card.stackOffsetX = min(max(offset + peekShift, -limit), limit)
        card.stackScale = Self.stackScale(offset: offset) * peekScale
        card.applyCardTransform()
        let fromCentre = abs(drag - CGFloat(index) * Self.dragPerCard)
        // The name cross-fades as it always has; the icon never
        // goes. A card at or right of the centre keeps its icon
        // whole, one behind fades the further left it stands —
        // seven tenths a card back, four two back — and never
        // under 0.35, so the stack's rim still says whose it is.
        let behind = max(0, CGFloat(index) - drag / Self.dragPerCard)
        card.setHeaderAlpha(max(0, 1 - fromCentre / (Self.dragPerCard / 2)),
                            icon: max(0.35, 1 - 0.30 * behind))
        // The card itself softens leftwards too, well less than
        // its icon: 0.88 a card back, 0.76 two, never under 0.72
        // against the icon's 0.35. Picture and shadow only, so
        // the icon and name keep exactly the alphas above.
        card.setBodyAlpha(max(0.72, 1 - 0.12 * behind))
    }

    private func layoutStack() {
        for (index, card) in cards.enumerated() {
            applyStack(to: card, index: index)
        }
    }

    // MARK: Entrance and exit

    /// Stood at the entrance's first frame, and the entrance
    /// moving: a layout landing between the two (the window sized
    /// as it is shown) must stand the cards back at that first
    /// frame, never at their settled places for one visible beat.
    private var entrancePrepared = false
    private var entranceBegun = false
    /// Card motion is direct transform + UIView.animate
    /// (the 97b54e0 way); stacked property animators on one
    /// transform shrank then regrew the cards.

    /// Stop every card animator at its current presentation and
    /// hand back how far the front card stands from its model
    /// target, in points, so a pan taking over can offset its
    /// drag by exactly that and nothing jumps.
    @discardableResult
    private func interruptCardAnimators() -> CGFloat {
        let presentationTx = cards.first?.layer.presentation()?.transform.m41
        let modelTx = cards.first?.transform.tx ?? 0
        for card in cards {
            if let presentation = card.layer.presentation() {
                card.transform = CATransform3DGetAffineTransform(presentation.transform)
            }
            card.layer.removeAllAnimations()
        }
        return (presentationTx ?? modelTx) - modelTx
    }


    /// The entrance's first frame, stood while the window is
    /// still hidden (`HomeAppSwitcher.present`). No card fades in
    /// from nothing — a fade over a frozen screen is the flash
    /// this entrance is built to not have. From inside an app the
    /// front card stands whole and opaque exactly over the picture
    /// the finger paused on, its title the only thing
    /// withheld (a title at that scale would stand huge; its
    /// shadow stands constant, continuing the system's own
    /// halo round the held screen), and the
    /// frozen picture under it is that same screen, unmoved and
    /// unblurred: the first frame on the glass is the screen as
    /// the pause left it. Every other card, and every card from
    /// the desktop — where no app stands full screen to shrink
    /// from, so nothing may pop into being over the icons either —
    /// stands wholly off the left edge, further out the further
    /// back, to travel in as iOS's stack assembles. Every card's
    /// frame is already the settled one; only transforms travel.
    func prepareEntrance() {
        view.layoutIfNeeded()
        frozenBackdrop?.frame = view.bounds
        entrancePrepared = true
        standAtEntranceStart()
    }

    private func standAtEntranceStart() {
        if UIAccessibility.isReduceMotionEnabled {
            layoutStack()
            return
        }
        for (index, card) in cards.enumerated() {
            // Settled first, so the entrance starts from known
            // numbers and its animation can simply put the card
            // back where the stack has it.
            applyStack(to: card, index: index)
            card.alpha = 1
            if index == 0, let sourceRect, sourceRect.width > 8, card.bounds.width > 8 {
                // The picture, not the card, is what stood on the
                // screen: scale so the picture is the source's
                // width, then translate so the picture's centre is
                // the source's centre.
                let scale = sourceRect.width / card.bounds.width
                let pictureCentreFromCardCentre =
                    HomeAppSwitcherCard.headerHeight + HomeAppSwitcherCard.headerGap
                    + (card.bounds.height - HomeAppSwitcherCard.headerHeight
                       - HomeAppSwitcherCard.headerGap) / 2
                    - card.bounds.height / 2
                card.transform = CGAffineTransform(scaleX: scale, y: scale)
                    .concatenating(CGAffineTransform(
                        translationX: sourceRect.midX - card.center.x,
                        y: sourceRect.midY - card.center.y
                            - scale * pictureCentreFromCardCentre))
                card.setHeaderAlpha(0, icon: 0)
            } else {
                card.transform = CGAffineTransform(scaleX: card.stackScale, y: card.stackScale)
                    .concatenating(CGAffineTransform(
                        translationX: offLeftOffset(for: card, index: index), y: 0))
            }
        }
    }

    /// A translation that puts the card wholly past the left edge,
    /// shadow and all, further out the further back it stands, so
    /// the stack arrives in order rather than as one slab. Read
    /// off the centre and the bounds the layout just set, never a
    /// fraction of the screen guessed against them: a card a
    /// sliver on the glass at the first frame is a sliver that
    /// was not on the frozen screen.
    private func offLeftOffset(for card: HomeAppSwitcherCard, index: Int) -> CGFloat {
        let half = card.bounds.width / 2 * max(card.stackScale, 0.5)
        return -(card.center.x + half + 40) - CGFloat(min(index, 6)) * 36
    }

    /// The motion, one runloop after the first frame was shown:
    /// the front card shrinks continuously from the paused picture
    /// (or travels in from the left, from the desktop) into its
    /// place, the cards behind come in from the left a beat apart,
    /// and the ground blurs and darkens under all of it on the
    /// same clock — the blur's effect animated, never the effect
    /// view's alpha, over a frozen picture that never moved, so
    /// the ground is the screen going soft as the cards leave it,
    /// not a second picture faded over the first.
    func beginEntrance(peekVelocity: CGFloat = 0) {
        guard entrancePrepared, !entranceBegun else { return }
        entranceBegun = true
        LCNavLog("[LCNav] switcher gestures live: entrance begun, cover %@, stack/swipe/tap answer now",
                 coverStillStanding ? "still standing (stage work queues)" : "none")
        // The ground, taken over without a seam: the very layer
        // the pause haptic raised, pinned to the front of the
        // main window so the cover's teardown under the cards
        // cannot carry it off — same instance, material, dim and
        // fade, nothing swapped or stacked, so no deep-then-light
        // of ours. Only a door that never paused fades it in
        // here, on the entrance's clock. What remains the
        // system's: it dims the presenting desktop under a
        // cancelled dismissal and gives it back at the teardown,
        // and a live blur samples that share too.
        HomeWallpaperLayer.pinDesktopBlurForSwitcher(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.42)
        if UIAccessibility.isReduceMotionEnabled { return }
        if peekAnchorTravel != nil {
            // Commit from where the finger left the cards: the
            // group shift goes, the scrub settles on the card
            // it and the release velocity were headed for --
            // the stack pan's own snap arithmetic, read
            // relative to where this stack comes to rest: the
            // desktop's scrub settles round its newest card, a
            // guest's round the card one on from the app in
            // hand, so a paused lift with no scrub and no
            // velocity still centres the previous app and
            // carries the front card right, exactly where
            // `show(front:)` would have put it. One spring
            // carries shift and drag both, starting at the
            // hand's speed, so a flick in lands as a flick.
            peekAnchorTravel = nil
            let raw = (drag + peekVelocity * 0.12) / Self.dragPerCard
            let index = min(max(restIndex + Int(raw.rounded()), 0),
                            max(cards.count - 1, 0))
            drag = CGFloat(index) * Self.dragPerCard
            LCNavLog("[LCNav] switcher peek commit: centred=%d velocity=%.0f",
                     index, peekVelocity)
            UIView.animate(withDuration: 0.52, delay: 0,
                           usingSpringWithDamping: 1.0,
                           initialSpringVelocity: min(max(peekVelocity / 300, -3), 3),
                           options: [.curveEaseOut, .beginFromCurrentState,
                                     .allowUserInteraction]) {
                self.peekShift = 0
                self.peekScale = 1
                self.layoutStack()
            }
            return
        }
        for (index, card) in cards.enumerated() {
            // Damping 1.0, one segment: from where the hand held
            // it straight to its card, monotone, no overshoot to
            // settle back from. 0.90 overshot a little on its
            // own, on top of the spring-back the freeze now hides.
            // Every card's shadow stands constant from its first
            // frame (see the card itself) and travels with the
            // card's own transform: nothing here animates a
            // shadow's opacity or radius, so no ring can spread
            // -- a gaussian shadow's visible edge walks outward
            // only while its opacity rises, which is what fading
            // one in, in this spring or after landing, did on
            // device. Deleting the shadow whole was not asked
            // for and left its own ring: frame-measured, the
            // held screen carries the system's soft dark halo,
            // and a shadowless card taking over in one frame
            // took that whole halo away at once. Constant from
            // the takeover frame, the card's shadow simply
            // continues it.
            // No delay on the front two cards -- the one the
            // finger held and the centred one it settles
            // beside: a beat of stillness there is the whole
            // entrance reading late. The stagger is only for
            // the stack assembling behind them.
            UIView.animate(withDuration: index == 0 ? 0.52 : 0.50,
                           delay: Double(min(max(index - 1, 0), 6)) * 0.03,
                           usingSpringWithDamping: 1.0,
                           initialSpringVelocity: 0,
                           options: [.curveEaseOut, .beginFromCurrentState,
                                     .allowUserInteraction]) { [weak self] in
                self?.applyStack(to: card, index: index)
            }
        }
    }

    /// The whole stack a touch small, around the screen's middle,
    /// on the way out only. The stack view rather than each card,
    /// so the stack keeps its shape and no card's own transform is
    /// touched; the dismissal begins from the current state, so a
    /// ground tapped with the entrance still running is carried
    /// from where the cards are, never snapped to identity to
    /// leave from there.
    /// The ground tapped: the stack whole off the left edge —
    /// a screen and a margin, so a stack dragged right leaves
    /// wholly too — with the blur's effect and the dim taken
    /// down in the same animation, the desktop coming back
    /// sharp as the cards go. The stack view alone moves, so
    /// every card keeps its place in the stack on the way out.
    private func leaveLeftTargetX() -> CGFloat {
        // A fixed screen-and-a-margin was the four-card flash:
        // dragged to the oldest card, the cards gone to the right
        // stand clamped in one pile a screen out, and sliding
        // the stack left by a fixed amount carried that pile
        // back onto the glass — then the teardown cut a card
        // still half on it. Cards already wholly past the right
        // edge stay gone, and the travel is read off the
        // rightmost card actually showing, shadow and all, so
        // everything seen leaves whole and nothing unseen
        // returns.
        var rightmost = view.bounds.width
        for card in cards {
            let half = card.bounds.width / 2 * card.stackScale
            let left = card.center.x + card.stackOffsetX - half
            if left >= view.bounds.width {
                card.isHidden = true
            } else {
                rightmost = max(rightmost, card.center.x + card.stackOffsetX + half)
            }
        }
        return -(rightmost + 56)
    }

    // MARK: The ground tap, one progress

    private var exitLink: CADisplayLink?
    private var exitBegan: CFTimeInterval = 0
    private var exitDuration: TimeInterval = 0.46
    private var exitStackFrom: CGAffineTransform = .identity
    private var exitStackToX: CGFloat = 0
    private var exitStill: UIView?
    /// Whether this exit's still may crossfade into the live
    /// desktop over its last stretch: only where both the
    /// still and the live root really stood in the window and
    /// are being walked home together (see
    /// `applyExitProgress`). The desktop's own door stands no
    /// still, so it never fades anything.
    private var exitStillCrossfades = false
    /// The live root is walking the still content's own rect,
    /// so the crossfade may run mid-exit; else #68's late fade.
    private var exitStillAligned = false
    /// One desktop layer the exit walks home, from the rect it
    /// measurably stood at on the glass when the ground was
    /// tapped -- never from a record of where it was supposed
    /// to stand. Its own bounds are kept whole and reasserted
    /// every tick, so a window layout pass re-framing the root
    /// view under a transform (frame set to the window's
    /// bounds, bounds inflated to match, the shrink visually
    /// gone in one frame) cannot reach the glass either.
    private struct ExitLayer {
        weak var view: UIView?
        let name: String
        let bounds: CGRect
        let fromRect: CGRect
        let toRect: CGRect
    }
    private var exitLayers: [ExitLayer] = []
    private var exitBlurFrom: CGFloat = 0
    private var exitFrozenFrom: CGFloat = 0
    private var exitShareFrom: CGFloat = 0
    private var exitDone: (() -> Void)?

    /// Cards left, blur out, desktop home: the same eased
    /// progress in the same tick, so none can run ahead of the
    /// others (see dismiss). Bounded by its own duration; the
    /// still is held here and removed only at identity, the
    /// blur cleared in that same final transaction, teardown
    /// after. A desktop never shrunk interpolates identity to
    /// identity -- the desktop door neither shrinks nor darkens.
    func beginUnifiedExit(duration: TimeInterval, completion: @escaping () -> Void) {
        exitLink?.invalidate()
        // No guard link may answer this exit: it could hide the
        // still (no longer `desktopStill` below), reassert a
        // shrink, or restand anything mid-travel.
        quarantineLink?.invalidate(); quarantineLink = nil
        exitDuration = duration
        exitStackFrom = stackView.transform
        exitStackToX = leaveLeftTargetX()
        // Frame-proven on device under ff13322 (2026-12-20
        // recording, measured): the cards had moved one pixel
        // and the blurred dock was already at its full-size
        // place (icon centre y639 of 720 at rest, y663 the
        // first exit frame, flat after), the blur still whole.
        // The link was running -- the cards ride the same tick
        // -- so the jump was in this breath itself, and every
        // candidate was a way the exit could disagree with the
        // glass: a recorded transform written over the wrapper
        // that stood there, a still restood above the root (or
        // made fresh) swapping the visible desktop for another
        // geometry, an insert into the main window provoking
        // the layout pass that re-frames the root view under
        // its transform and unshrinks it visually. Three
        // versions guessed which; this one makes all three
        // impossible instead of picking. Nothing is inserted,
        // moved, made or swapped here, and no record is read:
        // every desktop layer actually standing in the main
        // window -- the still's wrapper and the live root,
        // whichever of them the eye has, in whichever order
        // the teardown left them -- is measured where it
        // stands (presentation layers, bounds inflation and
        // all) and walked from exactly that rect to the
        // window's, its own bounds reasserted each tick after
        // any layout the tap provoked has run. A layer already
        // full size interpolates full to full; the shrunk one
        // the eye is looking at can only arrive gradually,
        // on the cards' and the blur's own progress. The log
        // names each layer's measured rect, so one device log
        // says outright which layer had been lying.
        // Log-convicted 2026-12-20, under the measured-layers
        // exit above: desktop-still scale=1.000, and at the tap
        // still and root both 402x874 at scale 1.0 -- yet the
        // icons under the cards stood shrunk and jumped big in
        // the teardown frame. The shrink is in the still's
        // CONTENT: snapshotView of a root the system zoom was
        // holding shrunk baked that shrink into the picture,
        // so no view geometry ever showed it and 1-to-1 was an
        // exit that never moved. Frame-measured: dock centre
        // y639 of 720 under the cards against y663 full size,
        // centre 360 -- (639-360)/(663-360) = 0.921, other
        // frames to 0.93; 0.925 stands for it, said plainly as
        // a measurement of this system. So a cover-sourced
        // still's wrapper (the icons alone; the wallpaper in
        // the composite never moves) walks to the window
        // enlarged by 1/0.925 about its centre, on this same
        // progress: at the last frame the baked icons stand
        // exactly where the live desktop's do, and removing
        // the still changes nothing. The desktop's own door
        // stands no still and is never enlarged; the live root
        // still walks to the window plain.
        // The number this still was stood under (guest 0.914,
        // built-in 0.925; see the constants), never re-read
        // off a stack the hand may have changed since.
        let bakedShrink = desktopStillBakedShrink
            ?? (cards.first?.builtInID != nil ? Self.bakedBuiltInDesktopShrink
                                              : Self.bakedGuestDesktopShrink)
        let coverStill = desktopStill != nil
            && (coverTeardownStarted || quarantineCover != nil || sourceRect != nil)
        exitLayers = []
        exitStillAligned = false
        var layerLog: [String] = []
        if let window = desktopWindow {
            func measure(_ view: UIView?, _ name: String, to toRect: CGRect,
                         fromOverride: CGRect? = nil) {
                guard let view, view.window === window, !view.isHidden,
                      view.bounds.width > 8, view.bounds.height > 8,
                      let rect = HomeAppSwitcher.presentationRect(of: view, in: window)
                else {
                    layerLog.append("\(name)=absent")
                    return
                }
                let scale = rect.width / window.bounds.width
                guard scale >= 0.70, scale <= 1.05, rect.height > 8 else {
                    layerLog.append(String(format: "%@=refused %.3f", name, scale))
                    return
                }
                exitLayers.append(ExitLayer(view: view, name: name,
                                            bounds: view.bounds,
                                            fromRect: fromOverride ?? rect,
                                            toRect: toRect))
                layerLog.append(String(
                    format: "%@ rect=%.0f,%.0f %.0fx%.0f scale=%.3f bounds=%.0fx%.0f tf=%.3f to=%.0f,%.0f %.0fx%.0f",
                    name, rect.origin.x, rect.origin.y, rect.width, rect.height,
                    scale, view.bounds.width, view.bounds.height, view.transform.a,
                    toRect.origin.x, toRect.origin.y, toRect.width, toRect.height))
            }
            // The still only where it really stands visible in
            // the window; a hidden or displaced one is nobody's
            // desktop and is left exactly where it is until the
            // final transaction takes it away.
            let stillTo: CGRect
            if coverStill {
                let width = window.bounds.width / bakedShrink
                let height = window.bounds.height / bakedShrink
                stillTo = CGRect(x: window.bounds.midX - width / 2,
                                 y: window.bounds.midY - height / 2,
                                 width: width, height: height)
            } else {
                stillTo = window.bounds
            }
            measure(desktopStill?.isHidden == false ? desktopStillRoot : nil,
                    "still", to: stillTo)
            // The still's wallpaper home on this same progress.
            // Run #66 frames, Settings: icons landed within a
            // pixel and the ground still flashed, because the
            // still's wallpaper stood at the built-in cover's
            // screen zoom -- measured exactly 1.04 of the live
            // wallpaper the frame before the swap (the live
            // layer had come back to 1.0 under the cards at
            // the teardown), a four-percent shrink of the
            // whole picture in the one teardown frame. A guest
            // cover never zooms the wallpaper, so its copy
            // measures the window and walks window to window;
            // the desktop door stands no still at all.
            measure(desktopStill?.isHidden == false ? desktopStillWallpaper : nil,
                    "wallpaper", to: window.bounds)
            // The live root walked from where the still's
            // CONTENT stands, not where the root itself was
            // measured. Under the cards the root stands full
            // size (log-proven #66: root scale 1.0) while the
            // still's baked icons stand shrunk, so the old
            // exit could only crossfade in its last 0.14s,
            // when the two docks finally met -- stacking the
            // whole snapshot-glass-to-live-glass change onto
            // the same frames as the blur's last sharpening
            // (#68 frames: dock gradient 1.86 to 5.87 over
            // the final five recorded frames, cards already
            // gone -- the dock flash, no frame stepping and
            // no geometry left wrong). The root is under an
            // opaque still here, so standing it at the baked
            // rect in this breath shows nothing; both then
            // travel the same linear rect on the same
            // progress, icons and dock aligned the whole way,
            // and the still can become the live desktop in
            // the middle of the exit, under blur still whole
            // enough to hide the material, leaving the last
            // stretch nothing but live glass sharpening.
            var rootFrom: CGRect?
            if coverStill, let still = exitLayers.first(where: { $0.name == "still" }) {
                let r = still.fromRect
                let w = r.width * bakedShrink, h = r.height * bakedShrink
                rootFrom = CGRect(x: r.midX - w / 2, y: r.midY - h / 2,
                                  width: w, height: h)
            }
            exitStillAligned = rootFrom != nil
            measure(desktopRoot, "root", to: window.bounds, fromOverride: rootFrom)
        }
        exitStill = desktopStill
        exitStill?.alpha = 1
        exitStillCrossfades = exitStill != nil
            && exitLayers.contains(where: { $0.name == "still" })
            && exitLayers.contains(where: { $0.name == "root" })
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        desktopShrinkReleasing = true
        desktopStill = nil; desktopStillRoot = nil; desktopStillWallpaper = nil; desktopStillTransform = nil; desktopStillBakedShrink = nil
        exitBlurFrom = HomeWallpaperLayer.takeDesktopBlurForExit()
        exitFrozenFrom = frozenBackdrop?.alpha ?? 0
        exitShareFrom = 0
        // A dimming share still travelling (ground tapped inside
        // its 0.70s) joins this progress too, from the alpha on
        // the glass -- never cut off at the teardown as a step.
        if let share = teardownSoftener {
            exitShareFrom = CGFloat(share.layer.presentation()?.opacity ?? Float(share.alpha))
            share.layer.removeAllAnimations()
            share.alpha = exitShareFrom
        }
        exitDone = completion
        exitBegan = CACurrentMediaTime()
        LCNavLog("[LCNav] switcher exit: measured layers %.2fs blur=%.3f cardsTo=%.0f crossfade=%@ baked=%@ %@",
                 duration, exitBlurFrom, exitStackToX,
                 exitStillCrossfades ? "still-to-live" : "none",
                 coverStill && exitLayers.contains(where: { $0.name == "still" })
                     ? String(format: "%.3f", bakedShrink) : "none",
                 layerLog.joined(separator: " | "))
        // Progress nought on the glass first, in this breath:
        // the frame the tap commits is the frame the hand was
        // looking at, whatever the link's first tick timing.
        applyExitProgress(0, raw: 0)
        let link = CADisplayLink(target: self, selector: #selector(unifiedExitTick))
        link.add(to: .main, forMode: .common)
        exitLink = link
    }

    /// One eased progress, every part in the same call: cards
    /// left, the still's desktop home, the blur's fraction,
    /// any share. None can be a frame ahead of another.
    private func applyExitProgress(_ p: CGFloat, raw: CGFloat) {
        func mix(_ f: CGAffineTransform, _ t: CGAffineTransform) -> CGAffineTransform {
            CGAffineTransform(a: f.a + (t.a - f.a) * p, b: f.b + (t.b - f.b) * p,
                              c: f.c + (t.c - f.c) * p, d: f.d + (t.d - f.d) * p,
                              tx: f.tx + (t.tx - f.tx) * p, ty: f.ty + (t.ty - f.ty) * p)
        }
        stackView.transform = mix(exitStackFrom,
                                  CGAffineTransform(translationX: exitStackToX, y: 0))
        // Any layout the tap (or the last tick) provoked runs
        // first, so the geometry written next is the last
        // word this frame: a window re-framing its root view
        // under a transform is answered in the same breath,
        // before anything renders.
        desktopWindow?.layoutIfNeeded()
        if let window = desktopWindow {
            for layer in exitLayers {
                guard let view = layer.view, view.window === window else { continue }
                let from = layer.fromRect
                let to = layer.toRect
                let rect = CGRect(
                    x: from.origin.x + (to.origin.x - from.origin.x) * p,
                    y: from.origin.y + (to.origin.y - from.origin.y) * p,
                    width: from.width + (to.width - from.width) * p,
                    height: from.height + (to.height - from.height) * p)
                // Bounds whole, centre and scale from the rect:
                // at p nought this is the measured glass exactly,
                // whatever transform or frame produced it.
                view.bounds = layer.bounds
                let mid = CGPoint(x: rect.midX, y: rect.midY)
                view.center = view.superview?.convert(mid, from: window) ?? mid
                view.transform = CGAffineTransform(
                    scaleX: rect.width / layer.bounds.width,
                    y: rect.height / layer.bounds.height)
            }
        }
        HomeWallpaperLayer.showDesktopBlurExitFraction(exitBlurFrom * (1 - p))
        frozenBackdrop?.alpha = exitFrozenFrom * (1 - p)
        teardownSoftener?.alpha = exitShareFrom * (1 - p)
        // The material, which no geometry can land. The
        // 2026-12-20 guest recording, frame-measured: the
        // exit stood settled, then the still swapped for the
        // live desktop in one frame, and aligning the baked
        // icons on the live ones did not lower the dock's
        // difference at all -- an enlarged snapshot's glass
        // is not the live glass refracting the wallpaper
        // under it, and that pop stands on its own. So the
        // still crossfades into the live desktop standing
        // under it ALIGNED with it (the root walked from the
        // baked rect, above), over the exit's middle --
        // raw 0.30 to 0.78, blur fraction still about
        // 0.64 of 0.78 held where it starts and under a tenth
        // where it ends -- so the material changes hands
        // while the one blur can still hide it, and the
        // final sharpening the eye actually watches is live
        // glass alone, nothing swapping inside it. A
        // smoothstep starts and ends the fade gently; the
        // teardown removes a still long at nothing. One alpha on a view already standing,
        // written by the link already running: no snapshot,
        // no second blur, nothing resident. Only where both
        // layers were measured home together; a still with
        // no live root under it keeps the old hard swap,
        // which at least never fades to a hole.
        if exitStillCrossfades, let still = exitStill {
            let t: CGFloat
            if exitStillAligned {
                t = min(max((raw - 0.30) / (0.78 - 0.30), 0), 1)
            } else {
                let fadeStart = exitDuration > 0
                    ? CGFloat(max(0, 1 - 0.14 / exitDuration)) : 0
                t = fadeStart < 1
                    ? min(max((raw - fadeStart) / (1 - fadeStart), 0), 1) : 1
            }
            still.alpha = 1 - t * t * (3 - 2 * t)
        }
    }

    @objc private func unifiedExitTick() {
        let raw = min(max((CACurrentMediaTime() - exitBegan) / exitDuration, 0), 1)
        // Ease in and out, literally shared by all parts.
        let p = CGFloat(raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2)
        applyExitProgress(p, raw: CGFloat(raw))
        guard raw >= 1 else { return }
        exitLink?.invalidate(); exitLink = nil
        // The final transaction whole: the live root, untouched
        // under the opaque still for the whole travel, takes
        // identity (and its window's frame, if UIKit re-framed
        // it under a transform meanwhile) in the same breath
        // the still leaves and the blur is already nothing.
        if let root = desktopRoot {
            root.transform = .identity
            if let window = desktopWindow, root.superview === window {
                root.frame = window.bounds
            }
        }
        exitStill?.removeFromSuperview(); exitStill = nil; exitLayers = []
        HomeWallpaperLayer.showDesktopBlurExitFraction(0)
        desktopShrinkReleasing = false
        LCNavLog("[LCNav] switcher exit: landed, desktop identity, blur gone, teardown now")
        let done = exitDone; exitDone = nil; done?()
    }

    /// Everything lent given back and everything swiped away closed, so
    /// no picture, card or half-closed app outlives the window.
    func tearDown() {
        // Unanimated exits (an app whole on the glass, a peek
        // retreated) give the desktop back in this same
        // transaction; a spring already carrying it home is
        // left to land -- its model is identity already.
        if desktopShrinkHeld { releaseDesktopShrink(duration: nil) }
        desktopStill?.removeFromSuperview()
        desktopStill = nil
        desktopStillRoot = nil
        desktopStillWallpaper = nil
        desktopStillTransform = nil
        desktopStillBakedShrink = nil
        restoreQuarantine()
        for card in departing {
            card.releasePicture()
            card.closeCard()
        }
        departing = []
        for card in cards {
            card.releasePicture()
        }
        cards = []
    }

    // MARK: Layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Only a screen that changed shape lays the stack out again
        // — a rotation, a window resized. A layout landing
        // mid-animation or mid-drag must not put the cards back
        // where they were.
        guard view.bounds.size != laidOutSize, view.bounds.width > 0, view.bounds.height > 0 else { return }
        // A screen that changed shape: a shrink measured on
        // the old one is nobody's geometry any more.
        if laidOutSize != .zero, desktopShrinkHeld { releaseDesktopShrink(duration: nil) }
        laidOutSize = view.bounds.size
        metrics = makeMetrics()
        drag = min(max(drag, 0), maxDrag)
        positionCards()
        layoutStack()
        // A screen that changed shape after the entrance was stood
        // but before it moved — the window sized as it is shown,
        // above all — gets that first frame stood again at the new
        // size, not the settled stack for one visible beat.
        if entrancePrepared, !entranceBegun {
            frozenBackdrop?.frame = view.bounds
            standAtEntranceStart()
        }
    }

    private func makeMetrics() -> Metrics {
        let size = view.bounds.size
        let safe = view.safeAreaInsets
        let header = HomeAppSwitcherCard.headerHeight + HomeAppSwitcherCard.headerGap
        // Room over and under the card for the ground to be tapped, and
        // for a card swiped up to have somewhere to go.
        let available = max(size.height - safe.top - safe.bottom - header - 56, 120)
        let aspect = size.width / size.height
        let width = min((size.width * 0.70).rounded(), available * aspect)
        let picture = CGSize(width: width, height: (width / aspect).rounded())
        let cardHeight = header + picture.height
        return Metrics(pictureSize: picture, cardHeight: cardHeight,
                       // A header icon's height above centre, icon,
                       // name and card together: one frame moves.
                       top: max(safe.top + 8, (size.height - cardHeight) / 2
                                - (HomeAppSwitcherCard.headerHeight - 1)))
    }

    /// Every card the same centred frame; the stack is transforms.
    private func positionCards() {
        guard let metrics else { return }
        let frame = CGRect(x: (view.bounds.width - metrics.pictureSize.width) / 2,
                           y: metrics.top, width: metrics.pictureSize.width,
                           height: metrics.cardHeight)
        for card in cards { card.frame = frame }
        for card in departing { card.frame = frame }
    }

    // MARK: What a finger does

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The ground tap alone is choosy: only a touch on the stack
        // view itself, never one a card stands under. The pan takes
        // a finger anywhere and lets its direction decide.
        gestureRecognizer === groundTap ? touch.view === stackView : true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === stackPan else { return true }
        // Sideways only: a mostly vertical finger is a card's swipe
        // up (or nothing, on the ground), and failing here is what
        // lets the card's own pan begin. Velocity when the finger
        // has barely travelled, as the card's gate reads it.
        let translation = stackPan.translation(in: stackView)
        let velocity = stackPan.velocity(in: stackView)
        let motion = abs(translation.x) + abs(translation.y) > 1 ? translation : velocity
        return abs(motion.x) >= abs(motion.y)
    }

    /// The stack under the finger, one card per 50 points, the
    /// ends rubber-banded; let go and it springs to the card the
    /// throw was headed for — where it stands plus a slice of the
    /// release velocity, rounded to a card.
    @objc private func stackPanned(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // A committed hand is shielded at touch-down; a pan
            // somehow already recognised answers nothing more.
            guard !isOpeningCard, !handCommitted else { return }
            // Less the travel recognition already spent, or the
            // curve — steep where a card leaves — would jump the
            // stack by that much on the first changed frame.
            // A snap or an entrance still running is interrupted
            // at its presentation values, and the drag is offset
            // by how far the front card stands from its target:
            // the finger takes the cards exactly where they are.
            let presentationDelta = interruptCardAnimators()
            dragAtPanStart = drag - gesture.translation(in: stackView).x
                + presentationDelta
        case .changed:
            drag = rubberBanded(dragAtPanStart + gesture.translation(in: stackView).x)
            layoutStack()
        case .ended:
            snap(velocity: gesture.velocity(in: stackView).x)
        case .cancelled, .failed:
            snap(velocity: 0)
        default:
            break
        }
    }

    private func snap(velocity: CGFloat) {
        guard !cards.isEmpty else { drag = 0; return }
        let raw = (drag + velocity * 0.12) / Self.dragPerCard
        let index = min(max(Int(raw.rounded()), 0), cards.count - 1)
        let travel = CGFloat(index) * Self.dragPerCard - drag
        drag = CGFloat(index) * Self.dragPerCard
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.18) { self.layoutStack() }
            return
        }
        interruptCardAnimators()
        UIView.animate(withDuration: 0.45, delay: 0,
                       usingSpringWithDamping: 1.0,
                       initialSpringVelocity: min(max(velocity / 300, -3), 3),
                       options: [.curveEaseOut, .beginFromCurrentState,
                                 .allowUserInteraction]) {
            self.layoutStack()
        }
    }

    /// The ground is home, both ways the cards can be standing.
    /// From an edge pause the cover was already torn down under
    /// them and the app is home, so taking the cards down is the
    /// desktop and nothing else may be closed. A zoom window still
    /// up behind them — cards raised over a cover by some other
    /// door — is closed through its own zoom once the cards are
    /// gone whole, animated, so the picture shrinks into its icon
    /// in the open rather than under a fading switcher.
    @objc private func groundTapped() {
        guard !isOpeningCard, !handCommitted else { return }
        // Read at execution, never at the tap: queued behind a
        // cover's teardown, the zoom window standing at the tap
        // is that very cover, home and gone by the time this runs.
        commitToStage("ground tap home") {
            let zoomWindow = DecoratedAppSceneViewController.lc_zoomPresentedWindow()
            LCNavLog("[LCNav] switcher ground tapped: zoom window behind=%@",
                     zoomWindow != nil ? "yes, closing it home" : "no, desktop already")
            HomeAppSwitcher.dismiss(animated: true) {
                zoomWindow?.lc_closeFullScreenWithZoom(animated: true, completion: {})
            }
        }
    }

    /// To the card's app: this window down whole first, unanimated — an
    /// entrance played under a fading switcher is an entrance half seen,
    /// and the genie back out of an icon needs its picture returned
    /// before it starts — then the one way back on stage every other tap
    /// takes. No icon rect goes with it: the card is not the icon, and a
    /// window grown out of a card's rectangle by a transition built for
    /// icons lands wrong; a small window keeps the icon rect it was last
    /// handed, a full-screen one its desktop icon by name, or the middle
    /// of the screen. An app that died while its card stood brings
    /// nothing back and launches nothing fresh: the desktop is simply
    /// there, its icon the way in, as after any dead window's tap here.
    private func open(_ card: HomeAppSwitcherCard) {
        guard !isOpeningCard, !handCommitted else { return }
        // Opened by this tap, so the newest card from here: the
        // desktop's cards centre it, and a pause inside it
        // centres the app this one was chosen over.
        HomeAppSwitcher.noteCardOpened(guestUUID: card.app?.appUUID,
                                       builtInID: card.builtInID)
        if let id = card.builtInID {
            LCNavLog("[LCNav] switcher built-in card tapped: %@ opener=%@",
                     id, HomeAppSwitcher.builtInOpener != nil ? "set" : "MISSING")
            // Grown from the card where a picture can grow; the
            // screen itself arrives unanimated under the full
            // screen picture, never by way of the desktop or its
            // icon. No picture (or Reduce Motion) keeps the
            // ordinary icon zoom whole.
            if grow(card, contentGrace: 0.12,
                    then: { HomeAppSwitcher.builtInOpener?(id, true) },
                    settled: { HomeAppSwitcher.builtInOnScreen.contains(id) }) {
                return
            }
            commitToStage("built-in card open, no growth") {
                HomeAppSwitcher.dismiss(animated: false) {
                    HomeAppSwitcher.builtInOpener?(id, false)
                }
            }
            return
        }
        guard let uuid = card.app?.appUUID else { return }
        // A full-screen window grows from its card the same way:
        // the one way back on stage still runs whole — dead
        // check, return to stage, cover, strips — only its cover
        // arrives unanimated under the grown picture instead of
        // zooming out of the desktop icon. The system's zoom
        // cannot be handed the card as its source (its source is
        // the real SwiftUI icon, in another window), so the card
        // is the entrance and the system keeps everything after
        // it, edge swipes home included. A small or split window
        // keeps its own restore: its place is a window on the
        // desktop, not the full screen, and growing its card to
        // the glass would promise a full screen it is not.
        if let decorated = card.decorated, decorated.isMaximized,
           grow(card, contentGrace: 0.38, then: {
               decorated.lc_nextZoomOpenUnanimated = true
               _ = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: uuid, from: nil)
           }, settled: {
               decorated.view.window != nil && !decorated.view.isHidden
                   && decorated.view.alpha >= 0.1
           }) {
            return
        }
        commitToStage("small/split card restore") {
            HomeAppSwitcher.dismiss(animated: false) {
                _ = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: uuid, from: nil)
            }
        }
    }

    /// The opaque ground a card's live app can mount under at
    /// the tap itself: the desktop still directly under the
    /// one pinned live blur, both in the main window above
    /// the root and its transition container, neither taking
    /// a touch. A cover door stood that still at the release
    /// already (it is what hid the teardown); the desktop's
    /// door stands it now, one server snapshot of the desktop
    /// exactly as the blur was sampling it, icons whole, so
    /// the ground's pixels do not change -- only what can
    /// change unseen under it does. False where no still can
    /// stand: the open then keeps the old order whole, the
    /// app raised only once the picture is the screen,
    /// rather than a sharp app round a growing card.
    private func standGroundForCardOpen() -> Bool {
        if desktopStill == nil {
            if desktopWindow == nil, let scene = view.window?.windowScene,
               let main = scene.windows.first(where: {
                   $0 !== view.window && $0.rootViewController != nil
                       && $0.windowLevel == .normal && !$0.isHidden
               }) {
                desktopWindow = main
                desktopRoot = main.rootViewController?.view
            }
            standDesktopStill(sourceIconHidden: coverTeardownStarted
                              || quarantineCover != nil || sourceRect != nil)
        }
        guard let still = desktopStill, let window = desktopWindow else {
            LCNavLog("[LCNav] card-handoff: NO opaque ground, live app waits for the growth (old order)")
            return false
        }
        still.isHidden = false
        HomeWallpaperLayer.reassertDesktopBlur()
        _ = HomeWallpaperLayer.reassertStillUnderDesktopBlur(still, in: window)
        guard still.superview === window else { return false }
        // And the whole ground into THIS window, at its back,
        // before the app is asked for -- the tap flash taken
        // out by construction (see `moveDesktopGround`): a
        // level above the window the cover is presented into,
        // no insertion order, display link or commit of the
        // system's can put the live app round the growing
        // card, and no guard of ours races it any more (#87's
        // clock and #88's runloop observer are both gone).
        // Where the move refuses, the old order whole: the
        // app waits for the picture to be the screen.
        return HomeWallpaperLayer.moveDesktopGround(still: still, toBackOf: view)
    }

    /// The card into its app, iOS's way, with what this can
    /// honestly reach: a copy of the card's own picture, stood
    /// exactly where the card stands on the glass this instant
    /// (presentation layers, so a card tapped mid-spring is met
    /// where it is), grown to the full screen while the rest of
    /// the stack and the card's name go, its corners squaring as
    /// it grows, the real app mounting under the opaque
    /// ground in parallel (`standGroundForCardOpen`). The lent
    /// pictures are given back only at the teardown — the guest's cached picture
    /// is the very one its cover is about to install, and taking
    /// it back out of that cover afterwards is the flash this
    /// ordering exists to not have — and the real thing raised
    /// unanimated underneath. The picture stands until the real
    /// window is up and showing (`settled`, asked every 50ms; a
    /// built-in has nothing here to ask, so it gets a fixed beat
    /// for SwiftUI to put its screen up), or the deadline, and
    /// only then does this window go, unanimated, live picture
    /// where the still one stood. Said plainly: the still can
    /// stand a beat at the full screen while the guest resumes,
    /// and a guest whose screen changed while it was away swaps
    /// pictures at that one frame, as iOS's own snapshot does.
    /// False, nothing touched, with no picture to grow, a
    /// picture not the screen's shape, or Reduce Motion.
    private func grow(_ card: HomeAppSwitcherCard, contentGrace: TimeInterval,
                      then openReal: @escaping () -> Void,
                      settled: (() -> Bool)?) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled,
              view.bounds.width > 8, view.bounds.height > 8,
              let copy = card.growthPictureCopy(screenSize: view.bounds.size)
        else { return false }
        let start = card.pictureRect(in: view)
        guard start.width > 24, start.height > 24 else { return false }
        isOpeningCard = true
        openingGrowthDone = false
        openingFastForwarded = false
        openingGrowthDoneWork = nil
        let tappedAt = Date()
        // The opaque ground first, before anything moves: the
        // live app mounts under it in parallel with the growth
        // below (2026-12-21, run #86 on device: card tapped,
        // app on the glass, swiped and nothing answered for a
        // beat, Sources named). Read off the code that was not
        // the passthrough failing -- the blur and still take no
        // touches, the window's nil hit test is UIKit's door
        // below -- it was the ORDER: the app was not even asked
        // for until the 0.46 growth's completion, then the
        // mount and its poll, so a hand landing in that whole
        // stretch (the spring reads full screen well before
        // its completion) was routed to this window's shield,
        // and a touch is its first window's for its whole life:
        // held and swiped, it could never reach the app, at
        // any later clock. No grace or dissolve tuning can fix
        // a touch that landed before the app existed; the app
        // has to exist, hit-testable under the picture, from
        // the tap. The still+blur ground is what makes that
        // invisible -- cover, host and decoder all change
        // under one opaque picture the eye already had.
        let groundStood = standGroundForCardOpen()
        // The bar back while the card grows, on the growth's own
        // 0.46, as iOS brings it in over the app arriving -- not
        // at the handoff, where it would land whole on a screen
        // already live. An open that fails and puts the cards back
        // fades it away again there.
        HomeAppSwitcher.setStatusBarHidden(false, duration: 0.46)
        // The shield, not interaction off: a disabled view hands
        // its touches to the app opening underneath. It stands
        // for the committed growth alone (`updateTouchShield`),
        // and the teardown landing mid-growth cannot take it
        // down — `noteStageReady` never touches it.
        updateTouchShield()

        // The full screen, scaled down onto the card: one
        // transform to animate to identity, the picture at its
        // natural size inside, so nothing is resized at the
        // bounds on the way.
        let overlay = UIView(frame: view.bounds)
        overlay.clipsToBounds = true
        overlay.isUserInteractionEnabled = false
        overlay.backgroundColor = UIColor(white: 0.13, alpha: 1)
        copy.frame = overlay.bounds
        copy.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(copy)
        let scale = start.width / view.bounds.width
        overlay.layer.cornerCurve = .continuous
        // The card's own radius on the glass at the tap, in
        // layer units divided by the scale. Where it ends is
        // the fix, frame-measured 2026-12-20: kept at the
        // card's radius at the full screen, the still stood
        // exact in geometry (edges identical to the live app
        // to the pixel) but with the light blurred desktop
        // showing in its four corners, and the handoff cut
        // those corners to the app in one frame -- corner
        // brightness 23 to 9 in the recording, every tap, the
        // whole of the flash that was left. The live app fills
        // the rectangle and the hardware rounds it, so the
        // still must arrive filling it too: the radius
        // travels to nothing, eased in so nearly all of the
        // squaring happens in the last stretch, where the
        // picture is already the screen's shape.
        let cardRadius = min(max(start.width * (42 / 281), 16), 48)
        overlay.layer.cornerRadius = cardRadius / max(scale, 0.1)
        overlay.transform = CGAffineTransform(scaleX: scale, y: start.height / view.bounds.height)
            .concatenating(CGAffineTransform(translationX: start.midX - view.bounds.midX,
                                             y: start.midY - view.bounds.midY))
        overlay.alpha = card.pictureAlpha
        // The card's shadow, carried with the picture rather
        // than dropped at the tap: the same shape, transform
        // and constant parameters (radius and offset divided
        // by the starting scale, so on the glass they are the
        // card's own), under the clipped overlay, which could
        // carry no shadow itself. Grown to the glass it stands
        // wholly off it; nothing of it is ever faded in.
        let growthShadow = UIView(frame: view.bounds)
        growthShadow.isUserInteractionEnabled = false
        growthShadow.backgroundColor = .black
        growthShadow.layer.cornerCurve = .continuous
        growthShadow.layer.cornerRadius = overlay.layer.cornerRadius
        growthShadow.layer.shadowColor = UIColor.black.cgColor
        growthShadow.layer.shadowOpacity = 0.35
        growthShadow.layer.shadowRadius = 18 / max(scale, 0.1)
        growthShadow.layer.shadowOffset = CGSize(width: 0, height: 8 / max(scale, 0.1))
        growthShadow.transform = overlay.transform
        growthShadow.alpha = card.pictureAlpha
        view.addSubview(growthShadow)
        view.addSubview(overlay)
        // The picture alone steps aside for its copy, never
        // the card whole: hiding the card took its icon and
        // name off the glass in the tap's own frame, a pop
        // plain in the recording before anything had moved.
        // The header stands where it stood and fades in the
        // growing spring below, as iOS lets the name go.
        card.hidePictureForGrowth()
        LCNavLog("[LCNav] switcher card growing from %.0f,%.0f %.0fx%.0f",
                 start.origin.x, start.origin.y, start.width, start.height)

        let corners = CABasicAnimation(keyPath: "cornerRadius")
        corners.fromValue = overlay.layer.cornerRadius
        corners.toValue = 0
        corners.duration = 0.46
        corners.timingFunction = CAMediaTimingFunction(name: .easeIn)
        overlay.layer.cornerRadius = 0
        overlay.layer.add(corners, forKey: "lcCardCorners")
        let shadowCorners = CABasicAnimation(keyPath: "cornerRadius")
        shadowCorners.fromValue = growthShadow.layer.cornerRadius
        shadowCorners.toValue = 0
        shadowCorners.duration = 0.46
        shadowCorners.timingFunction = CAMediaTimingFunction(name: .easeIn)
        growthShadow.layer.cornerRadius = 0
        growthShadow.layer.add(shadowCorners, forKey: "lcCardCorners")
        // The rest of the stack leaves the way it stands, in
        // the growing picture's own spring below -- never faded
        // out where it stood. Index 0 is the newest card, on
        // top of the stack, so the cards above the chosen one
        // (lower indices, the side a drag sends away to the
        // right) go out to the right and the cards below it
        // (higher indices, older, in from the left) go back
        // out to the left, each wholly past its edge, shadow
        // and all. A chosen front or oldest card simply has
        // the one side to send. The offset is the card's own,
        // beside its stack place, so a failed open can put
        // every card back exactly where the stack had it. The
        // blur holds whole under all of it; it goes with this
        // window once the real app is up.
        let chosen = cards.firstIndex(where: { $0 === card }) ?? 0
        for (index, other) in cards.enumerated() where other !== card {
            let half = other.bounds.width / 2 * max(other.stackScale, 0.5)
            let centre = other.center.x + other.stackOffsetX
            other.exitOffsetX = index < chosen
                ? view.bounds.width + half + 64 - centre
                : -half - 64 - centre
        }
        // The real app, asked for once: now, under the ground,
        // where a ground stood; at the growth's landing where
        // none could (the old order, flash-free and slow).
        // Stage work either way -- a cover still being torn
        // down under the cards queues the mount behind it,
        // the growth never waiting.
        var handoffAsked = false
        func askHandoff() {
            guard !handoffAsked else { return }
            handoffAsked = true
            whenStageReady("grown card open") { [weak self] in
                guard let self, self.isOpeningCard else { return }
                self.handOffGrownCard(card, overlay: overlay,
                                      growthShadow: growthShadow,
                                      contentGrace: contentGrace, tappedAt: tappedAt,
                                      then: openReal, settled: settled)
            }
        }
        UIView.animate(withDuration: 0.46, delay: 0,
                       usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState]) {
            overlay.transform = .identity
            overlay.alpha = 1
            growthShadow.transform = .identity
            growthShadow.alpha = 1
            for other in self.cards where other !== card {
                other.applyCardTransform()
            }
            card.setHeaderAlpha(0, icon: 0)
        } completion: { [weak self] _ in
            // Interrupted by the hand's first touch, this
            // completion is the fast-forward's to answer, not
            // a landing: the picture is not the screen yet.
            guard let self, self.isOpeningCard, !self.openingFastForwarded else { return }
            self.openingGrowthDone = true
            let work = self.openingGrowthDoneWork
            self.openingGrowthDoneWork = nil
            work?()
            askHandoff()
        }
        if groundStood { askHandoff() }
        return true
    }

    /// A grown card's still handed over to the real app, run
    /// only once the stage is ready (`whenStageReady`): no cover
    /// standing under the cards, so the presentation this raises
    /// is never the dropped or half-gone one the old shield
    /// existed to prevent.
    private func handOffGrownCard(_ card: HomeAppSwitcherCard, overlay: UIView,
                                  growthShadow: UIView, contentGrace: TimeInterval,
                                  tappedAt: Date,
                                  then openReal: @escaping () -> Void,
                                  settled: (() -> Bool)?) {
        // The picture is the screen, and the cards stand
        // whole behind it until the real thing is proven up.
        // Tearing them down first and dropping the still at a
        // deadline was the failure on device: a presentation
        // SwiftUI delayed or dropped (a cover still settling
        // under the cards, a fixed 0.38s for a built-in)
        // left nothing but the desktop. Now the open is
        // retried twice, the still goes only once the real
        // window or screen is on the glass (plus a beat for
        // its first frame), and a real failure puts the
        // switcher back exactly as it stood.
        // The live root back to full size unseen, under the
        // opaque still (whose picture keeps the shrink the
        // eye has): no cover is ever raised over a root we
        // transformed, and its icon geometry is the ordinary
        // one. NOT `releaseDesktopShrink` any more -- that
        // took the still down with it, right when the still
        // became the shield the app mounts behind. A failed
        // open re-arms the shrink from the still's own
        // transform below, exactly as it did.
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        desktopRoot?.transform = .identity
        LCNavLog("[LCNav] card-handoff: mounting live app %.2fs after tap, growth %@, ground %@",
                 Date().timeIntervalSince(tappedAt),
                 openingGrowthDone ? "landed" : "running",
                 desktopStill != nil ? "opaque still+blur" : "NONE (old order)")
        let began = Date()
        var retries = 0
        var dissolveStarted = false
        // No guard stands over the ground any more: it is at
        // the back of this window, a level above the cover
        // being presented (see `standGroundForCardOpen`), so
        // the mount below is unseen whatever clock SwiftUI
        // and UIKit insert it on. Where no ground could stand
        // this only runs at the landing, the picture already
        // the screen, as it always did.
        openReal()
        // The still let go over the live app, once, whichever
        // asks first: its grace running out untouched, or the
        // hand's first touch on the app under it. Never a
        // recheck, a retry or the cards restored from here --
        // the app was proven live before either could be
        // asked, and by now the hand may already be scrolling
        // it or swiping it home, so a `settled` gone false is
        // the person using their app, not an open failing.
        // (The old recheck after the grace could only ever
        // have seen that, touches having been shielded until
        // the window went down; it is gone with the shield's
        // wait.) Blur off while the still is still the whole
        // opaque screen, so the dissolve can only reveal the
        // sharp live app, wherever the pinned layer stood.
        // The black shadow view OUT, whole, while the still
        // is still opaque over it -- never dissolved with it.
        // That was the tap flash, exact in the frames: a still
        // at alpha a over a full-screen black at alpha a over
        // the live app composes to 1-a+a*a of the picture
        // where still and app agree, 0.75 at the middle, and
        // the recording dips to 0.749 from the guest and
        // 0.752 from Settings for two or three frames, whole
        // screen, no black video layer anywhere in it. With
        // nothing between still and app the dissolve is a
        // plain cross-fade: where they agree nothing moves at
        // all, and what changed while the app was away fades.
        // Untouched it keeps its 0.22 eased both ways, not
        // 0.12 eased out (2026-12-20, run #59: better, still
        // an occasional flash -- ease-out spent most of the
        // still in its first frames, so a decoder a beat
        // later than the grace still cut through). Asked by
        // a touch it is 0.16: the hand is already moving the
        // app under the still, and a frozen ghost cross-faded
        // over scrolling content for the whole 0.22 reads as
        // the app lagging the finger it is in fact following.
        // The ceiling stands either way: no host signal
        // reports a remote video layer's first real frame, so
        // a hand that touches a guest inside its decoder's
        // black stretch can be shown that black -- its own
        // ask for the live app now, where an untouched open
        // still waits the whole grace out unseen.
        func dissolveStill(_ reason: String, duration: TimeInterval) {
            guard !dissolveStarted, self.isOpeningCard else { return }
            dissolveStarted = true
            self.openingGrowthDoneWork = nil
            (self.view.window as? HomeAppSwitcherWindow)?.onLiveAppTouch = nil
            // The ground out whole in this same breath, while
            // the picture is still the opaque screen: left
            // standing it would be the desktop between still
            // and app, and the dissolve would reveal IT.
            // Only ever reached with the picture full screen
            // (landed, or fast-forwarded there by the touch).
            self.desktopStill?.removeFromSuperview()
            self.desktopStill = nil
            self.desktopStillRoot = nil
            self.desktopStillWallpaper = nil
            self.desktopStillTransform = nil
            self.desktopStillBakedShrink = nil
            HomeWallpaperLayer.setDesktopBlur(false, duration: 0)
            growthShadow.removeFromSuperview()
            self.teardownSoftener?.removeFromSuperview()
            self.teardownSoftener = nil
            self.frozenBackdrop?.isHidden = true
            LCNavLog("[LCNav] card-handoff: grace=%.2fs elapsed=%.2fs reason=%@, dissolving still over live app",
                     contentGrace, Date().timeIntervalSince(began), reason)
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState]) {
                overlay.alpha = 0
            } completion: { _ in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                HomeAppSwitcher.dismiss(animated: false, liveAppAlreadyInHand: true)
                CATransaction.commit()
            }
        }
        func poll(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isOpeningCard else { return }
                let elapsed = Date().timeIntervalSince(began)
                if settled?() == true {
                    // In a window is NOT rendered. Frame-proven
                    // 2026-12-20 (the recording abe78f2 was
                    // built from, re-read): the handoff frame
                    // itself cut to a guest whose UI stood but
                    // whose video layer was BLACK, for three
                    // recorded frames, then the picture came
                    // back -- the decoder re-presenting after
                    // the foreground diff. abe78f2 polished
                    // corners and REMOVED 0.12s of wait, so it
                    // handed over earlier into that same black
                    // stretch: the flash could not change. So
                    // the still still stands over the whole
                    // resume, `contentGrace` past the live
                    // window standing (0.38s guest -- the black
                    // stretch measured ~0.25s from the window
                    // showing; 0.12s built-in, no remote
                    // decoder), and dissolves on the clock it
                    // always did -- untouched.
                    //
                    // Touches from this frame, growth running or
                    // not: the live app proven standing under
                    // the ground -- a guest unhidden with its
                    // strips in, a built-in appeared -- so this
                    // window passes every touch through to it
                    // (`HomeAppSwitcherWindow`; still, blur and
                    // picture take none). Run #86 had this same
                    // passthrough and the hand still waited,
                    // because the mount it waited on started
                    // only at the growth's completion; mounted
                    // at the tap, the dead stretch is the mount
                    // alone (logged below), and a finger landing
                    // after it is the app's for its whole life,
                    // scroll and edge strip alike. The ceiling,
                    // plainly: a touch begun inside that mount
                    // stretch itself (or behind a cover teardown
                    // still queued) is still this window's --
                    // UIKit never re-routes a touch, and no code
                    // here can hand it on. It is now the mount's
                    // length, not the animation's.
                    //
                    // The first touch mid-growth fast-forwards
                    // the picture to the screen (0.14s, from the
                    // glass as it stands, neighbours and shadow
                    // on the same clock, corners' model already
                    // square) and only then dissolves: the touch
                    // is already scrolling the app, so the eye
                    // is brought to it at once instead of being
                    // held on a frozen card for the spring's
                    // remainder, and the ground never goes from
                    // round a card not yet whole. Landed, it
                    // dissolves straight away, as before.
                    func firstTouch() {
                        guard self.isOpeningCard, !dissolveStarted else { return }
                        LCNavLog("[LCNav] card-handoff: first touch %.2fs after tap, growth %@",
                                 Date().timeIntervalSince(tappedAt),
                                 self.openingGrowthDone ? "landed" : "running, fast-forwarding")
                        if self.openingGrowthDone {
                            dissolveStill("first touch", duration: 0.16)
                            return
                        }
                        guard !self.openingFastForwarded else { return }
                        self.openingFastForwarded = true
                        // The corners carried from the glass as
                        // they stand, on the fast-forward's own
                        // 0.14 -- never simply removed: their
                        // model is already square, so #87's
                        // removal squared a card still well
                        // rounded in one frame, a pop of its own
                        // on any touch mid-growth.
                        for layer in [overlay.layer, growthShadow.layer] {
                            let standing = layer.presentation()?.cornerRadius ?? 0
                            layer.removeAnimation(forKey: "lcCardCorners")
                            let corners = CABasicAnimation(keyPath: "cornerRadius")
                            corners.fromValue = standing
                            corners.toValue = 0
                            corners.duration = 0.14
                            corners.timingFunction = CAMediaTimingFunction(name: .easeOut)
                            layer.cornerRadius = 0
                            layer.add(corners, forKey: "lcCardCorners")
                        }
                        UIView.animate(withDuration: 0.14, delay: 0,
                                       options: [.curveEaseOut, .beginFromCurrentState]) {
                            overlay.transform = .identity
                            overlay.alpha = 1
                            growthShadow.transform = .identity
                            growthShadow.alpha = 1
                            for other in self.cards where other !== card {
                                other.applyCardTransform()
                            }
                            card.setHeaderAlpha(0, icon: 0)
                        } completion: { _ in
                            self.openingGrowthDone = true
                            dissolveStill("first touch mid-growth", duration: 0.12)
                        }
                    }
                    if let window = self.view.window as? HomeAppSwitcherWindow {
                        window.onLiveAppTouch = {
                            // A runloop on, never inside the hit
                            // test routing this very touch.
                            DispatchQueue.main.async { firstTouch() }
                        }
                        window.passesTouchesToLiveApp = true
                    }
                    LCNavLog("[LCNav] card-handoff: touches live %.2fs after tap (mount %.2fs, growth %@), still stands its grace unless touched",
                             Date().timeIntervalSince(tappedAt), elapsed,
                             self.openingGrowthDone ? "landed" : "running")
                    // Untouched: the OLD visual clock, whole --
                    // a grace after the landing, never the
                    // landing itself. #87 overlapped mount and
                    // growth and dissolved at the landing, so
                    // the still-to-live swap (a guest un-dimming
                    // its paused video, traffic lights arriving
                    // under the still, text sharpening) landed
                    // in the very frames the eye was still
                    // following the card home: frame-measured
                    // 2026-12-21, the video region travelling
                    // 20 to 50 in the four recorded frames after
                    // the corners squared, where the old order
                    // made that same swap a grace later, on a
                    // screen long settled, and was never called
                    // a flash. The hand loses nothing by it:
                    // touches went live above, at the mount, and
                    // a first touch dissolves at once whenever
                    // it lands -- only an untouched picture
                    // stands its grace, exactly as it did before
                    // the parallel mount. Settled after the
                    // landing (a slow mount), the grace runs
                    // from here, as it always did.
                    func dissolveAfterGrace(_ reason: String) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + contentGrace) {
                            guard self.isOpeningCard, !dissolveStarted else { return }
                            dissolveStill(reason, duration: 0.22)
                        }
                    }
                    if self.openingGrowthDone {
                        dissolveAfterGrace("grace")
                    } else if !self.openingFastForwarded {
                        self.openingGrowthDoneWork = {
                            dissolveAfterGrace("grace after the landing")
                        }
                    }
                } else if (elapsed > 0.45 && retries < 1) || (elapsed > 1.0 && retries < 2) {
                    retries += 1
                    LCNavLog("[LCNav] switcher card growth: not up yet, retry %d", retries)
                    openReal()
                    poll(after: 0.016)
                } else if elapsed > 1.7 {
                    LCNavLog("[LCNav] switcher card growth: open failed, cards restored")
                    // The cards stand again, so the bar the
                    // growth brought back goes again, on the
                    // stack's return below.
                    HomeAppSwitcher.setStatusBarHidden(true, duration: 0.30)
                    overlay.removeFromSuperview()
                    growthShadow.removeFromSuperview()
                    // The ground back to the main window first:
                    // the cards stand again over it there, and
                    // every exit below reads it where it lives.
                    if let window = self.desktopWindow {
                        HomeWallpaperLayer.returnDesktopGround(still: self.desktopStill, to: window)
                    }
                    card.restorePictureAfterGrowth()
                    // The cards stand again, so the desktop
                    // under them stands as the app left it.
                    self.holdDesktopShrink()
                    self.isOpeningCard = false
                    self.updateTouchShield()
                    // The neighbours back in from whichever
                    // edge they left by: only their exit
                    // offset ever moved, so the stack they
                    // return to is the stack as it stood.
                    for other in self.cards { other.exitOffsetX = 0 }
                    UIView.animate(withDuration: 0.30, delay: 0,
                                   usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                                   options: [.beginFromCurrentState]) {
                        for other in self.cards { other.alpha = 1 }
                        // The stack whole, so the chosen card's
                        // header comes back at exactly the
                        // alphas the stack had it at.
                        self.layoutStack()
                    }
                } else {
                    poll(after: 0.016)
                }
            }
        }
        // No beat before asking, and a frame between asks
        // after that, not 0.04: the first check used to land
        // 0.04 in whatever SwiftUI had already done, and a
        // built-in proven at 0.07 was only heard of at 0.12
        // (the log's grace=0.12 elapsed=0.23) -- that slack
        // was the hand's now that touches go live the frame
        // this hears it. Bounded by the deadline above, a
        // few dozen main-thread reads of a window and a set
        // at worst, nothing resident past the handoff. The
        // still standing frozen at the full screen is itself
        // what the eye catches (a paused video, then life);
        // the real window proven standing under it before a
        // touch or a dissolve is the part that matters.
        poll(after: 0)
    }

    /// A card swiped up: out of the stack at once, the rest sliding
    /// over as it flies, and its app closed — the red dot's own
    /// close, split partner promoted, zoom taken down, dock entry
    /// dropped by the exit report — when the card has gone, so a
    /// guest terminating under its own picture cannot blank the
    /// card mid-flight. The last card gone is the switcher gone,
    /// as on iOS.
    private func swipeAway(_ card: HomeAppSwitcherCard) {
        guard !isOpeningCard, !handCommitted,
              let index = cards.firstIndex(where: { $0 === card }) else { return }
        let centred = min(max(Int((drag / Self.dragPerCard).rounded()), 0), cards.count - 1)
        cards.remove(at: index)
        departing.append(card)
        card.isUserInteractionEnabled = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // The same card stays centred where one can: a card gone
        // from in front of the centre walks the drag back a step,
        // the centred card itself gone leaves the drag where it is
        // and the older card behind slides in, and the oldest gone
        // from the centre is clamped back to the one now oldest.
        if index < centred { drag -= Self.dragPerCard }
        drag = min(max(drag, 0), maxDrag)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        // From where the finger left it, up off the screen: its
        // stack offset and scale kept, only the swipe carried on,
        // so the card does not jump to the centre to leave from
        // there. Read off the centre and the bounds, which stand
        // where the layout put them — the frame of a transformed
        // view is nobody's promise.
        let flownY = -(card.center.y + card.bounds.height / 2 + 48)
        UIView.animate(withDuration: reduceMotion ? 0.18 : 0.28, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState]) {
            if !reduceMotion {
                // Off the top at full strength, never faded out
                // on the way; only Reduce Motion, which flies
                // nothing anywhere, takes the card down by alpha.
                card.swipeY = flownY
                card.applyCardTransform()
            } else {
                card.alpha = 0
            }
            self.layoutStack()
        } completion: { [weak self] _ in
            guard let self, let gone = self.departing.firstIndex(where: { $0 === card }) else { return }
            self.departing.remove(at: gone)
            card.releasePicture()
            card.removeFromSuperview()
            // The card flew the instant the hand threw it,
            // entrance or not; only the close waits where a
            // cover still stands — the front app killed there
            // is still that cover's child, and the red dot's
            // close over its spring-back would fight the
            // teardown already on its way home. Queued in
            // order, so a card tapped next opens after this
            // one has closed. The last card gone leaves the
            // blur standing the teardown's remainder, then
            // goes, rather than exiting over the cover.
            let last = self.cards.isEmpty
            self.whenStageReady(last ? "last card close + home" : "killed card close") {
                card.closeCard()
                if last { HomeAppSwitcher.dismiss(animated: true) }
            }
        }
    }
}

/// One running window as a card: its icon and name over its picture, the
/// picture rounded as iOS rounds it, its shadow constant round it.
private final class HomeAppSwitcherCard: UIView, UIGestureRecognizerDelegate {
    static let headerHeight: CGFloat = 30
    static let headerGap: CGFloat = 10

    /// A guest card's app and window, both nil on a built-in's;
    /// a built-in card's id, nil on a guest's. Exactly one side
    /// stands, set once from the entry's kind.
    let app: DockAppModel?
    let decorated: DecoratedAppSceneViewController?
    let builtInID: String?

    /// This card closed for good: a guest's window through the
    /// red dot's own close, a built-in simply forgotten — there
    /// is no window and no process behind Settings' card, only
    /// the note that it was left, and swiping it away is saying
    /// the note is done.
    func closeCard() {
        if let decorated {
            decorated.closeWindow()
        } else if let builtInID {
            HomeAppSwitcher.forgetBuiltIn(id: builtInID)
        }
    }
    var onTap: ((HomeAppSwitcherCard) -> Void)?
    var onSwipeAway: ((HomeAppSwitcherCard) -> Void)?
    /// The swipe up, gated to a mostly vertical finger so the
    /// stack's sideways pan and this never want the same touch.
    let swipeGesture = UIPanGestureRecognizer()
    /// Where the stack puts this card, and where its own swipe up
    /// has carried it: one transform written from all three, so a
    /// card swiped up out of the stack keeps its place in the
    /// stack while it flies, and the stack moving never resets a
    /// swipe in flight.
    var stackOffsetX: CGFloat = 0
    var stackScale: CGFloat = 1
    var swipeY: CGFloat = 0
    /// Out of the stack sideways while a chosen card grows
    /// into its app (see `grow`): its own number, never the
    /// stack's, so the stack's place for this card is untouched
    /// underneath and a failed open returns it there whole.
    var exitOffsetX: CGFloat = 0

    func applyCardTransform() {
        transform = CGAffineTransform(scaleX: stackScale, y: stackScale)
            .concatenating(CGAffineTransform(translationX: stackOffsetX + exitOffsetX, y: swipeY))
    }

    /// The title alone: only the centred card's shows (the stack
    /// says how much), and the entrance fades the front card's in
    /// as it shrinks off the full screen, where a title at that
    /// scale would stand huge over the picture.
    func setHeaderAlpha(_ alpha: CGFloat, icon: CGFloat) {
        iconView.alpha = icon
        nameLabel.alpha = alpha
    }

    /// The picture and its shadow softened by the stack
    /// together, the header untouched: the icon's own fade is
    /// the stack's number exactly, never multiplied by this
    /// one. The shadow is the one the cards always had --
    /// black, 0.35, radius 18, eight points down -- and it is
    /// constant: stood whole in the entrance's first frame,
    /// never withheld, never faded in inside a spring or
    /// after landing, its opacity and radius never animated
    /// on their own. Those fades were the ring spreading
    /// round the app (a gaussian's visible edge walks outward
    /// as its opacity rises); a constant shadow only ever
    /// travels and scales with the card's own transform, as
    /// iOS's does, and at the takeover it continues the soft
    /// halo the system already had round the held screen
    /// instead of that halo vanishing in one frame. The one
    /// alpha it shares is the body's own, which the entrance
    /// never moves (every card is stood at its settled share
    /// before it travels) and a drag moves only with the card
    /// itself, picture and shadow as one body.
    func setBodyAlpha(_ alpha: CGFloat) {
        pictureView.alpha = alpha
        shadowView.alpha = alpha
    }

    /// How much of the picture the stack is showing -- whole at
    /// the centre, softened behind it -- so a picture grown
    /// from a card behind starts exactly as bright as the card
    /// stood instead of stepping up to opaque at the tap.
    var pictureAlpha: CGFloat { pictureView.alpha }

    /// The icon the card already holds, for the still to
    /// fade back into the desktop slot the zoom emptied.
    var headerIcon: UIImage? { iconView.image }

    /// The picture and its shadow aside while a copy of them
    /// grows (see `grow`): the header is not theirs to take.
    func hidePictureForGrowth() {
        pictureView.isHidden = true
        shadowView.isHidden = true
    }

    func restorePictureAfterGrowth() {
        pictureView.isHidden = false
        shadowView.isHidden = false
    }

    /// A copy of this card's picture to grow into the app, or
    /// nil where there is none or it is not the screen's shape
    /// (a small window letterboxed in its card). A copy, never
    /// the picture itself: the lent one goes back whole before
    /// the real window opens, and its cover may install that
    /// very view.
    func growthPictureCopy(screenSize: CGSize) -> UIView? {
        guard let picture, picture.bounds.width >= 8, picture.bounds.height >= 8,
              screenSize.width > 0, screenSize.height > 0 else { return nil }
        let pictureAspect = picture.bounds.width / picture.bounds.height
        let screenAspect = screenSize.width / screenSize.height
        guard abs(pictureAspect - screenAspect) / screenAspect < 0.10,
              let copy = picture.snapshotView(afterScreenUpdates: false) else { return nil }
        // Whatever scale the card held it at is the card's, not
        // the copy's: it stands at the full screen inside the
        // growing overlay, which carries the one transform.
        copy.layer.removeAllAnimations()
        copy.transform = .identity
        copy.alpha = 1
        copy.isHidden = false
        copy.isUserInteractionEnabled = false
        return copy
    }

    /// Where the picture stands in `view` this instant,
    /// presentation layers first — a card tapped mid-spring or
    /// mid-entrance is met where the glass has it, not where
    /// the model is headed.
    func pictureRect(in view: UIView) -> CGRect {
        if let window = view.window, pictureView.window === window,
           let rect = HomeAppSwitcher.presentationRect(of: pictureView, in: window),
           rect.width > 8, rect.height > 8 {
            return view.convert(rect, from: window)
        }
        return convert(pictureView.frame, to: view)
    }

    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let pictureView = UIView()
    /// The picture's shadow, on a view of its own under it:
    /// the picture is clipped to its corners, and a clipped
    /// layer casts nothing.
    private let shadowView = UIView()
    /// What stands in the picture's place when the window was never
    /// pictured: the app's icon, large, in the middle of the card.
    private let standingIcon = UIImageView()
    private var picture: UIView?
    /// The lent picture as it was lent, to give it back that way.
    private var lent: (transform: CATransform3D, position: CGPoint, bounds: CGRect, anchor: CGPoint,
                       opacity: Float, hidden: Bool, autoresizing: UIView.AutoresizingMask, interactive: Bool,
                       shadowOpacity: Float, borderWidth: CGFloat)?

    init(_ entry: HomeAppSwitcherViewController.Entry) {
        let title: String
        switch entry.kind {
        case .guest(let app, let decorated):
            self.app = app
            self.decorated = decorated
            builtInID = nil
            title = app.appName
        case .builtIn(let builtIn):
            app = nil
            decorated = nil
            builtInID = builtIn.id
            title = builtIn.title
        }
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button

        // The icon already drawn for the Home Screen, never one drawn
        // here: the switcher opens under a finger, and a disk search or
        // a draw per card is a hitch before the first frame. A
        // built-in's is the one it was noted with. None to hand
        // leaves the tile the name stands beside.
        let icon: UIImage?
        switch entry.kind {
        case .guest(let app, _):
            icon = MultitaskDockManager.shared.cachedIconImage(forAppUUID: app.appUUID, appName: app.appName)
                ?? app.appInfo?.cachedHomeScreenIconIsDarkIcon(LCAppearance.isDarkIcon)
        case .builtIn(let builtIn):
            icon = builtIn.icon
        }
        iconView.image = icon
        iconView.backgroundColor = icon == nil ? UIColor.white.withAlphaComponent(0.22) : .clear
        iconView.contentMode = .scaleAspectFill
        iconView.layer.cornerRadius = 8
        iconView.layer.cornerCurve = .continuous
        iconView.clipsToBounds = true

        nameLabel.text = title
        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.layer.shadowColor = UIColor.black.cgColor
        nameLabel.layer.shadowOpacity = 0.35
        nameLabel.layer.shadowRadius = 6
        nameLabel.layer.shadowOffset = CGSize(width: 0, height: 1)

        shadowView.backgroundColor = .black
        shadowView.layer.shadowColor = UIColor.black.cgColor
        shadowView.layer.shadowOpacity = 0.35
        shadowView.layer.shadowRadius = 18
        shadowView.layer.shadowOffset = CGSize(width: 0, height: 8)

        // Dark under the picture: a small or split window's picture
        // stands whole inside a screen-shaped card, and the ground
        // around it should read as the card's, not as a missing app.
        pictureView.backgroundColor = UIColor(white: 0.13, alpha: 1)
        pictureView.clipsToBounds = true

        standingIcon.image = icon
        standingIcon.backgroundColor = icon == nil ? UIColor.white.withAlphaComponent(0.22) : .clear
        standingIcon.contentMode = .scaleAspectFill
        standingIcon.layer.cornerCurve = .continuous
        standingIcon.clipsToBounds = true

        for subview in [shadowView, pictureView, iconView, nameLabel] {
            subview.isUserInteractionEnabled = false
            addSubview(subview)
        }
        standingIcon.isUserInteractionEnabled = false
        pictureView.addSubview(standingIcon)

        // Handed in first: the front window's scene is hidden under
        // its cover and its cached picture stands in that cover's
        // hierarchy, so asking the window would get nothing (or a
        // genie picture of some earlier screen). An injected picture
        // is this card's own — no `lent`, nothing to give back. A
        // built-in's picture is its own the same way, the image it
        // was noted with at that image's own size, so the layout
        // below stands it whole inside the card by transform like
        // any guest's; no picture noted leaves the standing icon.
        var own: UIView? = entry.injectedPicture
        var borrowed: UIView? = nil
        switch entry.kind {
        case .guest(_, let decorated):
            if own == nil { borrowed = decorated.lc_switcherSnapshotView() }
        case .builtIn(let builtIn):
            if own == nil, let image = builtIn.picture,
               image.size.width > 0, image.size.height > 0 {
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleToFill
                imageView.clipsToBounds = true
                own = imageView
            }
        }
        if let picture = own ?? borrowed {
            if own == nil {
                lent = (picture.layer.transform, picture.layer.position, picture.bounds,
                        picture.layer.anchorPoint, picture.layer.opacity, picture.isHidden,
                        picture.autoresizingMask, picture.isUserInteractionEnabled,
                       picture.layer.shadowOpacity, picture.layer.borderWidth)
            }
            // Whole and showing, whatever trip left it as it stands: the
            // genie's picture lands in its icon at no opacity under a
            // perspective transform, the zoom's under its cover's size.
            // Only the transform is ever the card's to change, never the
            // bounds — the genie reads the picture's natural size off
            // them on the way back out, and its own snapshot stands at a
            // fixed frame inside.
            picture.layer.removeAllAnimations()
            picture.layer.transform = CATransform3DIdentity
            picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            picture.alpha = 1
            // No rim of the picture's own either: a genie flyer
            // lent to a card carries the window's shadow on its
            // layer, and a border would stand the same way. The
            // card's clip already cut most of it; none of it is
            // the card's to show, and a lent picture gets both
            // back exactly as lent (`releasePicture`).
            picture.layer.shadowOpacity = 0
            picture.layer.borderWidth = 0
            picture.isHidden = false
            picture.autoresizingMask = []
            picture.isUserInteractionEnabled = false
            pictureView.addSubview(picture)
            self.picture = picture
            standingIcon.isHidden = true
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        swipeGesture.addTarget(self, action: #selector(swiped(_:)))
        swipeGesture.delegate = self
        addGestureRecognizer(swipeGesture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The picture back exactly as it was lent, in no hierarchy: the
    /// zoom's install sets its frame afresh, but the genie's trip reads
    /// its bounds and stands its model where the last trip landed, and
    /// neither should find the card's geometry on it. A picture captured
    /// fresh for the card is simply dropped with it.
    func releasePicture() {
        guard let picture else { return }
        self.picture = nil
        picture.removeFromSuperview()
        guard let lent else { return }
        self.lent = nil
        picture.bounds = lent.bounds
        picture.layer.anchorPoint = lent.anchor
        picture.layer.position = lent.position
        picture.layer.transform = lent.transform
        picture.layer.opacity = lent.opacity
        picture.isHidden = lent.hidden
        picture.autoresizingMask = lent.autoresizing
        picture.isUserInteractionEnabled = lent.interactive
        picture.layer.shadowOpacity = lent.shadowOpacity
        picture.layer.borderWidth = lent.borderWidth
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let icon = Self.headerHeight - 1
        iconView.frame = CGRect(x: 21, y: (Self.headerHeight - icon) / 2, width: icon, height: icon)
        nameLabel.frame = CGRect(x: iconView.frame.maxX + 9, y: 0,
                                 width: max(bounds.width - iconView.frame.maxX - 11, 0),
                                 height: Self.headerHeight)
        let picture = CGRect(x: 0, y: Self.headerHeight + Self.headerGap, width: bounds.width,
                             height: max(bounds.height - Self.headerHeight - Self.headerGap, 0))
        // iOS's card corners: 42 continuous on a 402-point phone
        // (a 281-point card), scaled by the card's own width so
        // another screen rounds in proportion, never past what a
        // card that size can carry.
        let radius = min(max(picture.width * (42 / 281), 16), 48)
        // Exactly the picture's shape and corners, its path
        // restated with them: a shadow of any other shape is a
        // rim standing out from the card, and a path left at an
        // old size is one that stops matching it.
        shadowView.frame = picture
        shadowView.layer.cornerRadius = radius
        shadowView.layer.cornerCurve = .continuous
        shadowView.layer.shadowPath = UIBezierPath(roundedRect: shadowView.bounds,
                                                   cornerRadius: radius).cgPath
        pictureView.frame = picture
        pictureView.layer.cornerRadius = radius
        pictureView.layer.cornerCurve = .continuous

        let standing = min(picture.width * 0.26, 96)
        standingIcon.frame = CGRect(x: (picture.width - standing) / 2, y: (picture.height - standing) / 2,
                                    width: standing, height: standing)
        standingIcon.layer.cornerRadius = standing * 0.225

        // The picture whole inside the card, by transform alone: a
        // full-screen window's is the card's shape and fills it, a small
        // or split one's stands at its own, never cropped to pretend it
        // was full screen and never resized at the bounds.
        if let view = self.picture, picture.width > 0, picture.height > 0,
           view.bounds.width > 0, view.bounds.height > 0 {
            // A picture of the card's own shape, rounding apart,
            // fills it whole: the smaller share left a hair of
            // the dark ground showing at one edge, a rim that
            // scaled with the entrance. A small or split window,
            // plainly another shape, still stands whole inside.
            let across = picture.width / view.bounds.width
            let down = picture.height / view.bounds.height
            let scale = abs(across - down) / max(across, down) < 0.03
                ? max(across, down) : min(across, down)
            view.transform = CGAffineTransform(scaleX: scale, y: scale)
            view.center = CGPoint(x: picture.width / 2, y: picture.height / 2)
        }
    }

    // MARK: What a finger does to a card

    /// Only a mostly vertical finger is the card's; a sideways one
    /// is the stack's, and failing here is what lets its pan begin.
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipeGesture else { return true }
        let velocity = swipeGesture.velocity(in: self)
        let translation = swipeGesture.translation(in: self)
        let motion = abs(translation.x) + abs(translation.y) > 1 ? translation : velocity
        return abs(motion.y) > abs(motion.x)
    }

    @objc private func tapped() {
        onTap?(self)
    }

    /// Up with the finger, down only against a rubber band, as iOS's
    /// cards move; let go far enough up, or flicked, and the app closes,
    /// let go anywhere else and the card springs back to its place.
    @objc private func swiped(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            // The finger wins whole, as the stack pan's does: an
            // entrance or snap still running would keep the
            // presentation headed where it was going while the
            // finger writes the model, and the card would not
            // move under the hand until that spring landed —
            // the dead beat again, one layer down. The model is
            // the settled stack place, so a card grabbed early
            // in its entrance steps there first; by the time a
            // hand can reach it the spring is most of the way.
            layer.removeAllAnimations()
            applyCardTransform()
        case .changed:
            swipeY = translation.y < 0 ? translation.y : min(translation.y * 0.28, 56)
            applyCardTransform()
            // Whole the whole way up: a card being killed does
            // not fade as it goes, it simply leaves.
            alpha = 1
        case .ended:
            let velocity = gesture.velocity(in: self).y
            if translation.y < -110 || (velocity < -800 && translation.y < -24) {
                onSwipeAway?(self)
            } else {
                settle()
            }
        case .cancelled, .failed:
            settle()
        default:
            break
        }
    }

    private func settle() {
        swipeY = 0
        if UIAccessibility.isReduceMotionEnabled {
            applyCardTransform()
            alpha = 1
            return
        }
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.82,
                       initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.applyCardTransform()
            self.alpha = 1
        }
    }
}

/// The desktop's door: a window-level screen-edge pan on EACH
/// edge, answering only to a pause — a little way in (16 points) and still inside 12 points
/// for 0.25 seconds,
/// either hand. A quick swipe from either edge opens nothing
/// here, and the desktop does not turn under it either: a touch
/// this door received landed in the outer 24 points of the plain
/// desktop, and that hand is this door's whole -- the pages'
/// pan is required to fail by the edge pan and never recognises
/// with it, so the icons stand still under an edge finger
/// on the way to a pause, on a quick swipe and on a pull-back
/// alike, and only a hand that actually stopped well in is
/// answered, with the cards where a card can stand and, where
/// none can, two light taps in the hand and the desktop left
/// exactly as it stands. A finger anywhere else was never
/// received here, so ordinary paging from the blank desktop is
/// untouched whole. That is also why nothing here asks whether
/// a card exists before the pause: an empty desktop has to be
/// able to say so, and asking early was what used to take its
/// edge away.
///
/// What is still gated, at touch-down and again at the pause, is
/// the desktop being the plain desktop: phone, no edit mode,
/// search, open folder, presented screen, launch zoom or guest
/// cover. In any of those the edges belong to what is standing
/// there, whole.
///
/// What this costs, plainly. The quick bar's right-edge swipe
/// (MultitaskDockView) is required to fail by the right pan here,
/// so on the plain desktop one hand is never answered twice —
/// the bar out at 30 points and the cards up at the pause — and
/// the bar keeps its ear, tapped or pulled, and its edge wherever
/// this door is gated off. A drag begun in the outer 24 points
/// of the plain desktop is this door's, pull-to-search from the
/// rim and an icon dragged straight off it included (a long
/// press first still enters edit mode, where this door is gated
/// off and dragging is untouched). And a small or split guest
/// scene standing over an edge takes its touches to the guest
/// process, where no host window gesture can see them.
@MainActor
struct HomeAppSwitcherDesktopEdge: UIViewRepresentable {
    let model: HomeScreenModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.coordinator = context.coordinator
        context.coordinator.model = model
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        context.coordinator.model = model
        view.attachIfNeeded()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: Coordinator) {
        coordinator.remove()
    }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.remove()
            } else {
                attachIfNeeded()
            }
        }

        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var model: HomeScreenModel?
        /// Our own pan, not `UIScreenEdgePanGestureRecognizer`.
        /// The system edge pan was why the desktop still turned
        /// under an edge hand *sometimes*: it only recognises
        /// inside its own (narrower, private) rim and on its own
        /// direction terms, so a finger landing in the outer part
        /// of our 24 points, or travelling with enough vertical
        /// in it, failed it — and a paging pan required to fail
        /// by a recognizer that just failed is free to page. A
        /// plain pan gated by `shouldReceive` to the 24 points
        /// begins on any real movement from that rim, any
        /// direction, fast or slow, and never fails a drag it
        /// received; a tap still never begins it, so edge icons
        /// keep their taps, and a still long press begins before
        /// it, so edit mode keeps its door.
        final class EdgePan: UIPanGestureRecognizer {
            var isLeft = false
        }
        private var edgePans: [EdgePan] = []
        /// The paging scroll views' offsets where this hand
        /// landed, recorded at touch-down (`shouldReceive`), so
        /// the edge pan beginning can put the desktop back on
        /// the page it started from, unanimated, if the pages'
        /// pan got a move in first. No resident
        /// `require(toFail:)` binding stands anywhere: a
        /// requirement left on the paging pan for an edge pan
        /// since removed waits on a recognizer that can never
        /// fail it, and the desktop stops turning whole (the
        /// 27.3.1 regression). The arbitration is the delegate
        /// questions alone, asked fresh for every touch, plus
        /// that one cancel-and-restore where the edge begins.
        private var pagingOffsets: [(view: UIScrollView, offset: CGPoint)] = []
        /// The one edge this hand came in from. A second hand on
        /// the other edge mid-pause is nobody's gesture here.
        private weak var activePan: EdgePan?
        private var dwellWork: DispatchWorkItem?
        private var dwellGeneration = 0
        private var dwellAnchor: CGPoint?
        /// This pan's pause length, read where it begins from
        /// the same tuning the in-app edge driver reads where
        /// its touch lands, so both doors dwell alike.
        private var dwellDuration = HomeZoomAnimationSettings.defaults.holdDuration
        /// This finger already asked — the cards are up, refused,
        /// or answered with two taps — and is not asked again
        /// under the same hand.
        private var firedThisTouch = false
        /// The pause happened over cards that can stand, tapped
        /// once in the hand, and nothing has moved: the cards
        /// are for this finger's release, if it lets go still
        /// armed. Pulled back to the rim first, the pause is
        /// taken back.
        private var holdArmed = false
        /// This drag's peek: cards exist (asked once, at the
        /// drag's start), and they stand off the left edge
        /// following the finger. `isEligible` lets this door's
        /// own peek through, nobody else's switcher.
        private var peekHasCards = false
        private var peekUp = false
        /// Cards the gather counted where this hand began, for
        /// the hold's log line to say whether the answer
        /// changed under the one hand.
        private var beganCardCount = 0

        func install(on window: UIWindow) {
            if let pan = edgePans.first, pan.view === window {
                return
            }
            remove()
            for isLeft in [true, false] {
                let pan = EdgePan(target: self, action: #selector(edgePanned(_:)))
                pan.isLeft = isLeft
                pan.maximumNumberOfTouches = 1
                pan.delegate = self
                window.addGestureRecognizer(pan)
                edgePans.append(pan)
            }
        }

        func remove() {
            cancelDwell()
            for pan in edgePans {
                pan.view?.removeGestureRecognizer(pan)
            }
            edgePans = []
            activePan = nil
            pagingOffsets = []
        }

        /// The plain desktop, asked at touch-down and again at the
        /// pause: a desktop that changed under the finger (a folder
        /// opened by the other hand, a search raised) gets neither
        /// cards nor taps. Whether a card can stand is deliberately
        /// no part of it — see the door's head.
        private var isEligible: Bool {
            guard let model, SharedModel.isPhone, !HomeAppSwitcher.isShown || peekUp,
                  !MultitaskDockManager.shared.isZoomPresented,
                  LCZoomCoverState.shared.cover == nil,
                  !model.isEditing, !model.isSearching, model.searchPresence == 0,
                  !model.isFolderShown, model.presentedScreen == nil,
                  model.launchZoom == nil, model.drag == nil
            else { return false }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            // A window recognizer is offered every touch, so the
            // cheap question first: nowhere near its own edge is
            // never this recognizer's, and no eligibility — the
            // dock manager above all — is touched for an ordinary
            // tap. The strip is narrower than the recognizer's own
            // reach, so a finger that plainly meant a page or an
            // icon near the edge is never even watched. Ineligible
            // at the edge, whatever stands there keeps it whole.
            guard let pan = gestureRecognizer as? EdgePan,
                  let view = pan.view else { return false }
            let x = touch.location(in: view).x
            let atEdge = pan.isLeft ? x <= 24 : x >= view.bounds.width - 24
            guard atEdge, isEligible else { return false }
            // Where the pages stand as this hand lands, before
            // any pan has moved them: the edge pan beginning
            // restores exactly this, unanimated, so no icon
            // follows the finger even if the pages' pan was
            // asked first and got a move in.
            pagingOffsets = []
            func collect(_ root: UIView) {
                if let scroll = root as? UIScrollView, scroll.isPagingEnabled {
                    pagingOffsets.append((scroll, scroll.contentOffset))
                }
                for subview in root.subviews { collect(subview) }
            }
            collect(view)
            return true
        }

        /// Never together with anything. A touch this door received
        /// at all landed within 24 points of an edge of the plain
        /// desktop, and that hand is this door's whole: the pages
        /// do not turn under it, not on the way to a pause, not
        /// on a quick swipe either -- the desktop standing still
        /// while an edge is pulled is the point, and a page
        /// dragged in under the cards was the failure. A finger
        /// anywhere else was never received here (`shouldReceive`
        /// above), so ordinary paging is untouched whole.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        /// Every other pan waits for this edge to fail -- the
        /// paging scroll view's above all, and the quick bar's
        /// right edge with it. An inward pull from the rim is
        /// this door's, so those fail; a hand that turns out not
        /// to be an edge pull at all (straight up the glass, say)
        /// fails this recognizer and gives the touch on. Gated
        /// off, this door never receives the touch and nobody
        /// waits on it. The delegate question alone, no resident
        /// `require(toFail:)` binding: a binding left on a
        /// rebuilt paging pan for an edge pan since removed is
        /// what stopped the desktop turning whole on 27.3.1,
        /// and where the question is not asked of a scroll
        /// view's own pan, the edge beginning cancels that pan
        /// and restores the offset recorded at touch-down.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer
                && !edgePans.contains(where: { $0 === otherGestureRecognizer })
        }

        /// The edge beginning takes the hand whole: the pages'
        /// pan cancelled where it had already begun, and every
        /// paging offset put back where the hand landed,
        /// unanimated -- no page settling back under the blur
        /// at the lock, no icon having followed the finger.
        private func cancelPagingPans() {
            var cancelled = 0
            var restored = 0
            for entry in pagingOffsets {
                let pan = entry.view.panGestureRecognizer
                if pan.state == .began || pan.state == .changed {
                    pan.isEnabled = false
                    pan.isEnabled = true
                    cancelled += 1
                }
                if entry.view.contentOffset != entry.offset {
                    entry.view.setContentOffset(entry.offset, animated: false)
                    restored += 1
                }
            }
            pagingOffsets = []
            LCNavLog("[LCNav] switcher desktop edge began: cancelled %d paging pans, restored %d offsets",
                     cancelled, restored)
        }

        @objc private func edgePanned(_ gesture: EdgePan) {
            guard let window = gesture.view else { return }
            switch gesture.state {
            case .began:
                guard activePan == nil || activePan === gesture else { return }
                activePan = gesture
                dwellDuration = HomeZoomAnimationSettings.tuning.holdDuration
                firedThisTouch = false
                holdArmed = false
                peekUp = false
                let counts = HomeAppSwitcher.cardCounts()
                peekHasCards = counts.cards > 0
                beganCardCount = counts.cards
                LCNavLog("[LCNav] switcher desktop began edge=%@ cards=%d registry=%d decoratedNil=%d dead=%d builtIns=%d dup=%d fallback=%d relaxed=%d onStageUncardable=%d",
                         gesture.isLeft ? "left" : "right", counts.cards,
                         counts.registry, counts.decoratedNil, counts.dead,
                         counts.builtIns, counts.duplicates, counts.fallback,
                         counts.relaxed, counts.onStageUncardable)
                cancelPagingPans()
                cancelDwell()
                updateDwell(gesture, in: window)
                updatePeek(gesture, in: window)
            case .changed:
                guard activePan === gesture else { return }
                updateDwell(gesture, in: window)
                updatePeek(gesture, in: window)
            case .ended:
                guard activePan === gesture else { return }
                cancelDwell()
                let armed = holdArmed
                holdArmed = false
                firedThisTouch = false
                activePan = nil
                pagingOffsets = []
                // Let go still armed: now the cards, over a
                // desktop that never moved. There is no held
                // picture here to spring from, so the stack
                // travels in from the left as it always has from
                // the desktop, and nothing spreads under a finger
                // still down.
                let releaseTravel = gesture.isLeft
                    ? gesture.translation(in: window).x
                    : -gesture.translation(in: window).x
                let releaseVelocity = gesture.isLeft
                    ? gesture.velocity(in: window).x
                    : -gesture.velocity(in: window).x
                if peekUp, armed || releaseTravel >= 90 || releaseVelocity >= 650 {
                    // The cards the finger was already holding a
                    // little way in, carried from there to the
                    // centre — no second entrance.
                    peekUp = false
                    let velocity = gesture.velocity(in: window)
                    let inward = gesture.isLeft ? velocity.x : -velocity.x
                    let shown = HomeAppSwitcher.commitPeek(velocity: inward)
                    if !shown {
                        HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                        // No cards took the pause: its warmed window
                        // and its faded bar go with it (a switcher
                        // somehow standing keeps both).
                        HomeAppSwitcher.cancelPrewarmedWindow()
                    }
                    LCNavLog("[LCNav] switcher desktop peek committed edge=%@ shown=%@",
                             gesture.isLeft ? "left" : "right", shown ? "yes" : "no")
                } else if peekUp {
                    peekUp = false
                    HomeAppSwitcher.cancelPeek()
                } else if armed, isEligible, HomeAppSwitcher.hasRunningCards {
                    // The release asks the gather again: a hand
                    // armed over a registry that could not card
                    // at the pause (see fireHold) stands its
                    // cards here if the answer has come back.
                    let shown = HomeAppSwitcher.show()
                    if !shown {
                        HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                        HomeAppSwitcher.cancelPrewarmedWindow()
                    }
                    LCNavLog("[LCNav] switcher desktop hold released edge=%@ shown=%@",
                             gesture.isLeft ? "left" : "right",
                             shown ? "yes" : "no")
                } else {
                    // Armed once but no longer eligible, or nothing
                    // left to card: the pause ends whole here, its
                    // warmed window and faded bar included, never
                    // left standing over a plain desktop.
                    HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                    HomeAppSwitcher.cancelPrewarmedWindow()
                }
            case .cancelled, .failed:
                guard activePan === gesture else { return }
                cancelDwell()
                if peekUp { peekUp = false; HomeAppSwitcher.cancelPeek() }
                HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                HomeAppSwitcher.cancelPrewarmedWindow()
                holdArmed = false
                firedThisTouch = false
                activePan = nil
                pagingOffsets = []
            default:
                break
            }
        }

        /// Cards behind the desktop, drawn a little way in from
        /// the left — either edge, the stack always lives on the
        /// left — capped well short of the centre, the desktop
        /// itself unmoved. Only once the pause has tapped in the
        /// hand, never from the drag's first points: a peek that
        /// rose with any edge pull showed the cards long before
        /// the pause meant them, quick swipes included. The
        /// haptic is where they first show (`fireHold` stands
        /// them and draws them in); from there the finger carries
        /// them exactly as far as it always could, the same
        /// share of the travel under the same cap, and letting
        /// go armed carries them on to the centre. Nothing
        /// behind, nothing peeks; the pause's two taps still
        /// say so.
        private func updatePeek(_ gesture: EdgePan, in window: UIView) {
            guard peekHasCards else { return }
            let translation = gesture.translation(in: window)
            let travel = gesture.isLeft ? translation.x : -translation.x
            // The cards slide in with the finger from its
            // first points, small and growing (updatePeek's
            // progress), not whole at the haptic: the pause
            // only locks what the hand already holds. A
            // quick swipe shows them travelling and takes
            // them back at the lift, as iOS does.
            if !peekUp, travel > 6 {
                peekUp = HomeAppSwitcher.showPeek()
            }
            guard peekUp else { return }
            HomeAppSwitcher.updatePeek(travel: travel)
        }

        /// The pause's numbers, read off this finger whichever edge
        /// it came in from: armed well in, disarmed pulled back
        /// inside the line or wandered far up or down the glass,
        /// re-anchored and re-timed whenever the hand leaves a
        /// 12-point radius, so a slow drag across never fires
        /// mid-travel and only a hand that actually stopped does.
        /// Stopped for the dwell is the pause: long enough
        /// that a page being turned, however slowly it is let go,
        /// is not one, short enough that the cards answer the hand
        /// that meant them without being waited for.
        private func updateDwell(_ gesture: EdgePan, in window: UIView) {
            guard !firedThisTouch else { return }
            let translation = gesture.translation(in: window)
            let travel = gesture.isLeft ? translation.x : -translation.x
            let point = gesture.location(in: window)
            // Position plus pause, as iOS 27 reads its bottom
            // swipe and the in-app door reads its edge: stopped
            // at or past the lock position (the tuning's share
            // of the width, 25% by default) for the dwell locks
            // multitasking; short of it a pause is just a pause.
            // A fast page swipe is never stolen — it either
            // keeps travelling (every 12 points re-anchors and
            // re-times the dwell) or lifts well inside the
            // dwell, which cancels it whole.
            // Desktop arming is the fixed 16pt it always
            // was; the lock slider governs in-app only.
            let armingTravel: CGFloat = 16
            // No fast-swipe failure here: the edge hand is this
            // door's whole however fast it travels, the pages
            // already failed by it, and failing this recognizer
            // mid-swipe handed the touch to nobody -- the pause
            // simply never armed on a hand that pulled in fast
            // and then stopped. Speed is read only where it
            // belongs, at the release, into the cards.
            if holdArmed {
                // Armed and still down: the desktop stands still
                // however far the hand travels, and only pulling
                // back to the rim (or far up or down the glass)
                // takes the pause back.
                if travel < 8 || abs(translation.y) > 120 {
                    holdArmed = false
                    // The pause taken back takes its cards back
                    // with it: they showed for the haptic, and
                    // nothing armed is left for them to show for.
                    if peekUp { peekUp = false; HomeAppSwitcher.cancelPeek() }
                    HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                    HomeAppSwitcher.cancelPrewarmedWindow()
                    LCNavLog("[LCNav] switcher desktop hold disarmed")
                }
                return
            }
            if travel < armingTravel * 0.6 || abs(translation.y) > 120 {
                cancelDwell()
                return
            }
            if let anchor = dwellAnchor {
                let dx = point.x - anchor.x
                let dy = point.y - anchor.y
                guard (dx * dx + dy * dy).squareRoot() > 12 else { return }
                guard travel >= armingTravel else {
                    cancelDwell()
                    return
                }
            } else {
                guard travel >= armingTravel else { return }
            }
            dwellGeneration += 1
            let generation = dwellGeneration
            dwellWork?.cancel()
            dwellAnchor = point
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self] in
                guard let self, self.dwellGeneration == generation else { return }
                self.fireHold()
                _ = work
            }
            dwellWork = work
            if let work {
                DispatchQueue.main.asyncAfter(deadline: .now() + dwellDuration, execute: work)
            }
        }

        private func fireHold() {
            dwellWork = nil
            dwellAnchor = nil
            dwellGeneration += 1
            guard let edgePan = activePan,
                  edgePan.state == .began || edgePan.state == .changed,
                  !firedThisTouch else { return }
            firedThisTouch = true
            guard isEligible else {
                LCNavLog("[LCNav] switcher desktop hold dropped: no longer eligible")
                return
            }
            // The judgement and the display read the one gather,
            // at this moment: the began snapshot is replaced by
            // the hold's own count, so a card that came to stand
            // (or stopped standing) under this hand is answered
            // as it stands now -- the peek below and the release
            // after it read the same list the double tap would.
            let counts = HomeAppSwitcher.cardCounts()
            peekHasCards = counts.cards > 0
            LCNavLog("[LCNav] switcher desktop hold edge=%@ cards=%d beganCards=%d registry=%d decoratedNil=%d dead=%d builtIns=%d dup=%d fallback=%d relaxed=%d onStageUncardable=%d",
                     edgePan.isLeft ? "left" : "right", counts.cards,
                     beganCardCount, counts.registry, counts.decoratedNil,
                     counts.dead, counts.builtIns, counts.duplicates,
                     counts.fallback, counts.relaxed,
                     counts.onStageUncardable)
            // The pause happened and there is nothing behind it:
            // two light taps say so, and nothing else is touched.
            // The desktop stays the desktop, and the hand finishes
            // what it was doing. A registry window visibly on the
            // stage that still got no card is not nothing, though:
            // it arms like cards can stand, one tap and the blur,
            // and the release asks the gather again rather than
            // the pause answering "nothing" over a window the
            // person can see.
            guard counts.cards > 0 || counts.onStageUncardable > 0 else {
                LCNavLog("[LCNav] switcher desktop hold: no cards, two taps")
                HomeAppSwitcher.nothingBehindHaptic()
                HomeAppSwitcher.flashBlur()
                return
            }
            if counts.cards == 0 {
                LCNavLog("[LCNav] switcher desktop hold: registry on stage but uncardable, armed for release retry, no double tap")
            }
            // Cards can stand, but not yet: one light tap says the
            // pause was read, the desktop has not moved and does
            // not, and the release is where the cards rise.
            firedThisTouch = false
            holdArmed = true
            HomeAppSwitcher.pauseArmedHaptic()
            // The cards' first showing is this haptic: stood off
            // the left edge whole, then drawn in the little way
            // this hand's travel has always shown — the same
            // share under the same cap, only the moment moved,
            // from the drag's first points to the pause itself.
            // The blur follows in the same breath, under them.
            // A refusal (Reduce Motion above all) leaves the
            // release to raise them plain, as it always has.
            if peekHasCards, let window = edgePan.view {
                if !peekUp { peekUp = HomeAppSwitcher.showPeek() }
                if peekUp {
                    let translation = edgePan.translation(in: window)
                    let travel = edgePan.isLeft ? translation.x : -translation.x
                    HomeAppSwitcher.updatePeek(travel: travel)
                }
            }
            // The blur is the scrub's, already travelled
            // with the finger to here; asking it whole at
            // the haptic snapped it.
            LCNavLog("[LCNav] switcher desktop hold armed edge=%@",
                     edgePan.isLeft ? "left" : "right")
        }

        private func cancelDwell() {
            dwellGeneration += 1
            dwellWork?.cancel()
            dwellWork = nil
            dwellAnchor = nil
        }
    }
}

/// The desktop's way home, walked by hand for its 0.46s and
/// then gone: one display link, no resident work, no second
/// blur or snapshot. Retained by itself while it runs so the
/// switcher's teardown (0.38s, before this lands) cannot drop
/// the still mid-return -- that drop was the one-frame pop.
/// Critically-damped spring shape, normalised to land exactly
/// at identity, synced with the cards leaving and the blur
/// clearing on their own clocks.
private final class HomeDesktopReturn: NSObject {
    private static var active: HomeDesktopReturn?
    private weak var root: UIView?
    private let still: UIView?
    private weak var stillRoot: UIView?
    private let from: CGAffineTransform
    private let duration: TimeInterval
    private let began = CACurrentMediaTime()
    private var link: CADisplayLink?
    private let done: () -> Void
    private init(root: UIView?, still: UIView?, stillRoot: UIView?,
                 from: CGAffineTransform, duration: TimeInterval,
                 done: @escaping () -> Void) {
        self.root = root; self.still = still; self.stillRoot = stillRoot
        self.from = from; self.duration = duration; self.done = done
    }
    static func run(root: UIView?, still: UIView?, stillRoot: UIView?,
                    from: CGAffineTransform, duration: TimeInterval,
                    done: @escaping () -> Void) {
        active?.finish()
        let made = HomeDesktopReturn(root: root, still: still, stillRoot: stillRoot,
                                     from: from, duration: duration, done: done)
        active = made
        let link = CADisplayLink(target: made, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        made.link = link
    }
    @objc private func tick() {
        let t = min(max((CACurrentMediaTime() - began) / duration, 0), 1)
        if t >= 1 { finish(); return }
        // Ease in and out, the blur's formula: the old spring
        // was 82% home halfway, which read as the desktop
        // enlarging at once (run #62). No overshoot.
        let p = CGFloat(t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2)
        let m = CGAffineTransform(
            a: from.a + (1 - from.a) * p, b: 0, c: 0,
            d: from.d + (1 - from.d) * p,
            tx: from.tx * (1 - p), ty: from.ty * (1 - p))
        root?.transform = m
        stillRoot?.transform = m
    }
    private func finish() {
        link?.invalidate(); link = nil
        root?.transform = .identity
        stillRoot?.transform = .identity
        still?.removeFromSuperview()
        if Self.active === self { Self.active = nil }
        done()
    }
}
