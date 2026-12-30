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
//  picture is captured fresh; out of sight it is the window's
//  switcher clone, copied for the card
//  (DecoratedAppSceneViewController lc_takeSwitcherPicture --
//  the copy is the card's own, the clone stays with the
//  window for the next raise). The still persisted on disk
//  (`LCSwitcherStillStore`) is asked for either way and
//  cross-faded in where it is newer than memory's picture
//  -- memory's can be a black decoder frame, a masked
//  recapture on disk the frame that must stand -- or
//  where memory has shed its clone altogether; the icon
//  alone stands only where no still exists anywhere.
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

/// The ObjC door to `HomeAppSwitcher.noteGuestUsed`: the
/// leaving landings (zoom cleanup going home, minimize, hide
/// in dock) are ObjC categories on the decorated window, and
/// the switcher itself is a Swift enum no ObjC file can name.
/// One method, no state of its own.
@objc final class HomeAppSwitcherGuestUse: NSObject {
    @objc(noteGuestUsedWithUUID:)
    static func noteGuestUsed(uuid: String) {
        HomeAppSwitcher.noteGuestUsed(uuid: uuid)
    }
}

/// Puts the app switcher up and takes it down. One at a time, and
/// nothing at all while no card — guest or built-in — can stand.
enum HomeAppSwitcher {
    static var window: HomeAppSwitcherWindow?
    static var controller: HomeAppSwitcherViewController?
    /// The switcher's window, stood clear and touchless on the
    /// glass at the pause haptic, before any card exists (see
    /// `prewarmWindow`). Nil at every other time.
    static var prewarmedWindow: HomeAppSwitcherWindow?

    static var isShown: Bool { window != nil }

    /// Cards committed and standing, as opposed to a peek still
    /// under the finger: the peek's guest is still being watched,
    /// so screen keep-awake (MultitaskDockManager) holds through
    /// a peek and only hands the screen back once the cards
    /// commit (commitPeek / a non-peek present).
    static var cardsStanding: Bool {
        window != nil && controller?.isPeeking != true
    }

    /// The status bar, iOS's way: faded away where the cards
    /// actually rise (present, commitPeek -- the release that
    /// commits to them), gone for the whole of the cards, and faded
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
    static var hasRunningCards: Bool { !runningEntries().isEmpty }

    // MARK: Built-in cards (Settings, Sources)

    /// Built-ins noted this run, oldest first, memory only: a
    /// built-in has no window to find again after a relaunch, so
    /// persisting its card would promise a place that is gone.
    static var builtIns: [HomeAppSwitcherBuiltIn] = []

    /// When each card's app was last opened this run, guests by
    /// container and built-ins by id, memory only -- a window
    /// has no card after a relaunch either, so there is nothing
    /// to persist for. One date per card, written at the doors
    /// an app is actually opened through and read only when the
    /// cards are stood: no timer, no observer, nothing per
    /// frame. A guest never stamped (a window standing before
    /// any door here saw it) falls back to its `lastLaunched`,
    /// which is its launch and no more.
    static var lastOpened: [String: Date] = [:]

    /// When each guest was last actually in hand, by container,
    /// memory only. The background cap reads this, never
    /// `lastOpened` alone: a guest opened long ago, used for an
    /// hour and only just sent home is the most recently used
    /// background guest, not the oldest. Stamped at the open
    /// doors below and at the leaving doors through
    /// `noteGuestUsed` (edge home, yellow minimize, hide in
    /// dock); card order keeps reading `lastOpened`, so this
    /// changes eviction only, not the stack.
    static var lastUsed: [String: Date] = [:]

    static func guestKey(_ uuid: String) -> String { "guest:" + uuid }
    static func builtInKey(_ id: String) -> String { "builtIn:" + id }

    /// A guest opened: a window newly standing, or an existing
    /// one brought forward, whichever surface asked -- icon,
    /// dock, card, banner (`bringMultitaskViewToFront` and
    /// `addRunningAppWithInfo`, the two funnels). Said from
    /// whichever thread the window arrived on, kept on the main
    /// one with every other door here.
    static func noteGuestOpened(uuid: String) {
        if Thread.isMainThread {
            guestOpened(uuid: uuid)
        } else {
            DispatchQueue.main.async { guestOpened(uuid: uuid) }
        }
    }

    /// The one main-thread landing of `noteGuestOpened`: the
    /// stamp, the tombstone a standing guest no longer needs,
    /// the memory-warning observer stood once, and the
    /// background cap asked for -- deferred, see
    /// `scheduleGuestCapEnforcement`.
    private static func guestOpened(uuid: String) {
        // A guest standing again (a fresh launch through
        // `addRunningAppWithInfo`, or a window brought forward)
        // is not terminated any more: its tombstone card would
        // only duplicate the running one `runningEntries`
        // already stands, so it goes here, whichever door
        // relaunched it -- icon, dock, banner or its own card.
        forgetTerminatedGuest(uuid: uuid)
        lastOpened[guestKey(uuid)] = Date()
        lastUsed[guestKey(uuid)] = Date()
        registerMemoryWarningObserverIfNeeded()
        scheduleGuestCapEnforcement(justOpened: uuid)
    }

    /// A card tapped here, opened by that tap whatever door it
    /// then goes through -- a built-in's own note lands only
    /// once its screen has settled, and the order should not
    /// wait on that to be true.
    static func noteCardOpened(guestUUID: String?, builtInID: String?) {
        if let guestUUID {
            lastOpened[guestKey(guestUUID)] = Date()
            lastUsed[guestKey(guestUUID)] = Date()
        }
        if let builtInID { lastOpened[builtInKey(builtInID)] = Date() }
    }

    /// A guest leaving the hand: edge-swipe home landed, yellow
    /// minimize landed, or the window hidden into the dock. The
    /// doors themselves live in the decorated window's ObjC
    /// categories, so this is the one stamp they call (through
    /// `HomeAppSwitcherGuestUse` above); whichever thread the
    /// landing reported on, the stamp lands on the main one
    /// with every other door here. The cap is asked for too: a
    /// guest sent home is exactly when the maximized background
    /// class can grow past its bound with no open following, and
    /// the ask's own delay plus the ten-second just-used
    /// exemption keep the guest just sent home from being the
    /// one taken.
    static func noteGuestUsed(uuid: String) {
        let stamp = {
            lastUsed[guestKey(uuid)] = Date()
            scheduleGuestCapEnforcement(justOpened: nil)
        }
        if Thread.isMainThread {
            stamp()
        } else {
            DispatchQueue.main.async(execute: stamp)
        }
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
    /// The return is the open's synchronous verdict: true where
    /// the raise was issued or chained behind a running
    /// transition (the screen's appearance is then the settled
    /// signal, `waitForBuiltInOpen`, and a presentation that
    /// does not land reports settled NO itself), false where it
    /// was refused on the spot (an unknown id, no window to
    /// present from) -- a grown card's handoff fails on that
    /// false at once, with no deadline retry asking again. The
    /// raise is the icon door's own SwiftUI cover, refused
    /// whole while another cover stands rather than swallowed
    /// by an occupied presentation slot.
    static var builtInOpener: ((String, Bool) -> Bool)?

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

    /// A grown built-in card waiting for its screen to
    /// report how its open settled, by id -- the signal
    /// replacing the 16ms `builtInOnScreen` poll. The Bool is
    /// standing (appeared) or not (disappeared before/without
    /// appearing), the String the reason, logged at the report
    /// so a device log names the path. Keyed by token so a
    /// cancel takes out only its own waiter; nothing resident
    /// past the handoff.
    static var builtInOpenWaiters: [String: [UUID: (Bool, String) -> Void]] = [:]

    /// A fresh card open of `id` is being presented: the
    /// on-screen set starts empty for it, so the appearance
    /// that answers a grown card's waiter is this
    /// presentation's, never a previous session's entry a
    /// missed disappearance left behind -- a stale entry
    /// answered standing at registration, the still
    /// dissolved, and whatever then took the screen down
    /// left the desktop with the outcome already spent.
    /// Waiters are not touched: the one registered for this
    /// open is waiting on exactly the appearance to come.
    static func beginBuiltInOpen(id: String) {
        let stale = builtInOnScreen.remove(id) != nil
        LC35CDebugLog.log("beginBuiltInOpen id=\(id) staleOnScreen=\(stale) waiters=\(builtInOpenWaiters[id]?.count ?? 0) generation=\(HomeBuiltInCardSession.currentGeneration(id: id))")
    }

    /// A built-in's screen appeared: on the glass, and every
    /// waiter for it told in this breath. `source` names the
    /// reporting door in the one log -- the session's
    /// SwiftUI appearance, which reports only for the
    /// presentation it was born under.
    static func noteBuiltInOnScreen(id: String, source: String = "unspecified") {
        LC35CDebugLog.log("noteBuiltInOnScreen id=\(id) source=\(source) already=\(builtInOnScreen.contains(id)) waiters=\(builtInOpenWaiters[id]?.count ?? 0) generation=\(HomeBuiltInCardSession.currentGeneration(id: id))")
        builtInOnScreen.insert(id)
        let waiters = builtInOpenWaiters.removeValue(forKey: id) ?? [:]
        if !waiters.isEmpty {
            LCNavLog("[LCNav] built-in open settled signal: standing=yes id=%@ reason=%@", id, source)
        }
        for waiter in waiters.values { waiter(true, source) }
    }

    /// A built-in's screen disappeared (`screenDidDisappear`):
    /// off the glass, and a waiter still standing for it is an
    /// open that ended without the screen standing -- dismissed
    /// under the cards, closed by another door before it
    /// appeared -- told standing NO here, at the disappearance
    /// itself, rather than left for a handoff deadline to
    /// guess. A disappearance after the appearance finds no
    /// waiter (the appearance took it) and says nothing.
    static func noteBuiltInOffScreen(id: String, source: String = "unspecified") {
        LC35CDebugLog.log("noteBuiltInOffScreen id=\(id) source=\(source) wasOnScreen=\(builtInOnScreen.contains(id)) waiters=\(builtInOpenWaiters[id]?.count ?? 0) generation=\(HomeBuiltInCardSession.currentGeneration(id: id))")
        // A disappearance is only ever said by the session
        // that owns the standing presentation (its own
        // generation and currency guards), or by the card
        // open's never-appeared report: either way it is
        // this screen leaving, and a waiter still standing
        // is told NO here.
        builtInOnScreen.remove(id)
        let waiters = builtInOpenWaiters.removeValue(forKey: id) ?? [:]
        if !waiters.isEmpty {
            LCNavLog("[LCNav] built-in open settled signal: standing=NO id=%@ reason=%@", id, source)
        }
        for waiter in waiters.values {
            waiter(false, source)
        }
    }

    /// Told once how `id`'s open settles. The returned
    /// cancel removes only this waiter. Never answered from
    /// the on-screen set alone: a stale session's appearance
    /// landing between the tap's `beginBuiltInOpen` clear and
    /// this registration re-stood that entry, the waiter
    /// answered standing for a screen that was not this
    /// tap's, the still dissolved, and the teardown that
    /// followed left the desktop with the outcome already
    /// spent. The set is logged, not believed; the appearance
    /// that answers this waiter is this presentation's own,
    /// after registration in the handoff's order, and a raise
    /// that never appears reports NO itself
    /// (`presentFromCard`).
    static func waitForBuiltInOpen(id: String,
                                   _ waiter: @escaping (Bool, String) -> Void) -> () -> Void {
        LC35CDebugLog.log("waitForBuiltInOpen id=\(id) onScreen=\(builtInOnScreen.contains(id)) generation=\(HomeBuiltInCardSession.currentGeneration(id: id))")
        let token = UUID()
        builtInOpenWaiters[id, default: [:]][token] = waiter
        return {
            HomeAppSwitcher.builtInOpenWaiters[id]?[token] = nil
            if HomeAppSwitcher.builtInOpenWaiters[id]?.isEmpty == true {
                HomeAppSwitcher.builtInOpenWaiters[id] = nil
            }
        }
    }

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

    // MARK: Terminated guests (the background cap's cards)

    /// A guest the background cap terminated, kept as a card
    /// the way a built-in is kept: data, not a window. The
    /// dead window itself is never kept -- `lc_isDead`, the
    /// dock entry's removal and the presenter's destruction
    /// are load-bearing corpse defences, and a card standing
    /// on a kept corpse is how a tap used to bring back an
    /// app that would not open. What stands instead is this
    /// record: who it was, the picture taken from its window
    /// before the close, and the shape it stood in. Tapping
    /// the card relaunches the app fresh through
    /// `AppLaunchCoordinator`, the icon tap's own door;
    /// swiping it up forgets the record, picture and all.
    /// Memory only, like the built-ins: after a relaunch
    /// there is no guest to promise a card for.
    struct TerminatedGuest {
        let uuid: String
        let title: String
        let icon: UIImage?
        /// The still taken before the close, owned here and
        /// lent to each card that stands for it (the card
        /// unparents it at teardown, never drops the record's
        /// hold), so the card shows the same picture at every
        /// raise until the record is forgotten or a memory
        /// warning sheds it. Nil asks the disk for the
        /// persisted still, and only no file stands the
        /// icon instead.
        var picture: UIView?
    }

    /// Cap-terminated guests, oldest termination first.
    static var terminatedGuests: [TerminatedGuest] = []

    /// Tombstones kept at most: each holds a card still, so
    /// an unbounded registry would re-create in pictures the
    /// footprint the cap took out of guest processes. Past
    /// this the oldest record goes whole, card and picture.
    static let terminatedGuestLimit = 12

    /// Maximized background guests kept at most (see
    /// `enforceGuestCap`): hidden maximized windows past this
    /// are terminated least-recently-used first, their cards
    /// kept above as tombstones.
    /// Inside the limit nothing is downgraded, warned or
    /// frozen as the spell lengthens, so a card opens onto
    /// the live app as it was left; past it the oldest goes
    /// whole, the Android way, rather than every guest
    /// standing degraded. Small and split windows are not
    /// counted and never squeeze a maximized guest out.
    static let backgroundGuestLimit = 6

    /// Hidden guests whose cached pictures a memory warning
    /// spares, most recently used first (see
    /// `handleMemoryWarning`); a visible guest's picture is
    /// never the shed's to take and consumes no place here.
    static let memoryWarningKeepPictures = 3

    /// Records a cap-terminated guest for its card. Its
    /// place in the stack is the `lastOpened` it already
    /// holds -- the cap takes the oldest, and stamping the
    /// termination would jump that oldest card to the front
    /// of the stack it was just taken from the back of.
    static func noteTerminatedGuest(_ guest: TerminatedGuest) {
        terminatedGuests.removeAll { $0.uuid == guest.uuid }
        terminatedGuests.append(guest)
        while terminatedGuests.count > terminatedGuestLimit {
            let dropped = terminatedGuests.removeFirst()
            // Evicted whole, persisted still with it: no
            // card will ever ask for this container's still
            // again, and left standing it would outlive the
            // record that was its only reason to exist.
            LCSwitcherStillStore.lc_deleteStill(forDataUUID: dropped.uuid)
            LCNavLog("[LCNav] switcher terminated card dropped (registry full): uuid=%@ title=%@ kept=%d",
                     dropped.uuid, dropped.title, terminatedGuests.count)
        }
        LCNavLog("[LCNav] switcher terminated guest noted: uuid=%@ title=%@ picture=%@ tombstones=%d",
                 guest.uuid, guest.title, guest.picture != nil ? "yes" : "no",
                 terminatedGuests.count)
    }

    /// Drops a terminated guest's card -- its swipe up, or
    /// the guest standing again (`guestOpened`, a card tap's
    /// relaunch landing). `lastOpened` is left standing: a
    /// relaunched guest is restamped by its own opening, and
    /// a forgotten one's stale date is read by no entry, so
    /// card order is untouched either way. `lastUsed` goes
    /// with the tombstone: it is the cap's eviction reading
    /// for a standing guest, and a forgotten guest's stamp
    /// must not outlive the record it belonged to -- a
    /// guest coming back is restamped by `guestOpened`
    /// itself, after this call. The persisted still is
    /// left standing too, for the same reason as
    /// `lastOpened`: two of the three doors here are the
    /// guest coming back, whose next capture overwrites
    /// the file, and only the swipe up -- in `closeCard`,
    /// where the doors can be told apart -- deletes it.
    static func forgetTerminatedGuest(uuid: String) {
        guard terminatedGuests.contains(where: { $0.uuid == uuid }) else { return }
        terminatedGuests.removeAll { $0.uuid == uuid }
        lastUsed[guestKey(uuid)] = nil
        LCNavLog("[LCNav] switcher terminated guest forgotten: uuid=%@ tombstones=%d",
                 uuid, terminatedGuests.count)
    }

    /// A container's data wiped under it: every picture of
    /// the state being deleted goes, whole -- the tombstone
    /// record's still (the record and card stand,
    /// pictureless), the disk still in the container folder
    /// where it lives (deleted here, not left to whichever
    /// door asked; the delete also retires any card load
    /// queued before it), and every window standing for
    /// this uuid, visible or under its cover, dead or not:
    /// each clears its three pictures unconditionally and
    /// caches/persists no further still for the wiped state,
    /// so a running guest going home cannot write it back.
    static func wipeGuestPictures(uuid: String) {
        for index in terminatedGuests.indices
        where terminatedGuests[index].uuid == uuid {
            terminatedGuests[index].picture = nil
        }
        LCSwitcherStillStore.lc_deleteStill(forDataUUID: uuid)
        var seen = Set<ObjectIdentifier>()
        for app in MultitaskDockManager.shared.apps {
            guard let decorated = app.view?.lc_windowController()
                    as? DecoratedAppSceneViewController,
                  app.appUUID == uuid || decorated.dataUUID == uuid,
                  seen.insert(ObjectIdentifier(decorated)).inserted
            else { continue }
            decorated.lc_wipeCachedPictures()
        }
    }

    /// A terminated card tapped: no growth (a fresh launch
    /// has no window yet to register a settled signal on, so
    /// there is nothing honest to grow into), the switcher
    /// already down whole, and the app relaunched through
    /// `AppLaunchCoordinator` -- the icon tap's door, Face ID
    /// for a locked app and all -- looked up by the
    /// container the guest ran in. Forgotten only where the
    /// open lands; a refusal (no coordinator standing, the
    /// container no longer among the app's own, Face ID
    /// cancelled) keeps the card for another tap.
    static func relaunchTerminatedGuest(uuid: String) {
        Task { @MainActor in
            guard let coordinator = AppLaunchCoordinator.current else {
                LCNavLog("[LCNav] switcher terminated relaunch refused: uuid=%@ no launch coordinator standing", uuid)
                return
            }
            let opened = await coordinator.open(containerFolderName: uuid)
            LCNavLog("[LCNav] switcher terminated relaunch: uuid=%@ opened=%@",
                     uuid, opened ? "yes" : "no")
            if opened {
                HomeAppSwitcher.forgetTerminatedGuest(uuid: uuid)
            }
        }
    }

    /// The background cap, asked for a beat after a guest
    /// opens rather than in the opening's own breath: a
    /// newly standing window joins the dock's list in a
    /// main-queue block queued after the stamp, and the
    /// guest it replaced is still visible or under its zoom
    /// cover in that breath, so a count taken at once would
    /// exempt the very guest the cap exists to bound and
    /// never bite on that open. One pending ask at a time --
    /// a newer open replaces the older ask whole, so the
    /// just-opened exemption always names the newest guest.
    static var pendingCapWork: DispatchWorkItem?

    /// A cap ask that landed while the cards stood, with the
    /// just-opened exemption it carried: the switcher's own
    /// teardown re-asks it, so a deferred ask is answered at
    /// the cards' close instead of waiting for a next open
    /// that may never come.
    /// Double optional: nil is no deferred ask, `.some(nil)`
    /// is a deferred ask carrying no just-opened exemption.
    static var capDeferredWhileCards: String??

    static func scheduleGuestCapEnforcement(justOpened uuid: String?) {
        pendingCapWork?.cancel()
        let work = DispatchWorkItem {
            pendingCapWork = nil
            enforceGuestCap(limit: backgroundGuestLimit, justOpened: uuid)
        }
        pendingCapWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    /// Bounds the maximized background guests: at most
    /// `limit` hidden maximized windows stand, and past it
    /// the least recently used (`lastUsed`, so a guest used
    /// for an hour and just sent home is the newest, not
    /// the first taken) are terminated -- the red dot's own
    /// close path for the process, the card kept standing
    /// as a `TerminatedGuest` tombstone showing its last
    /// picture, the way iOS keeps a jetsammed app's card:
    /// tapping it relaunches the app fresh, swiping it up
    /// forgets the place.
    /// Inside the limit there is no ladder at all: no
    /// downgrade, no synthetic memory warning, no freeze,
    /// however long the spell, so a card tap opens onto a
    /// guest that runs in that breath. The count is that
    /// class only: a small or split window (those keep
    /// playing by design and publish no signal to ask), a
    /// visible window, one under its zoom presentation and
    /// one standing in picture in picture are neither
    /// counted nor taken, so none of them can squeeze a
    /// maximized guest out. Of the counted class, exempt
    /// from being taken: the just-opened guest and any used
    /// in the last ten seconds (a hand still moving between
    /// apps is not background yet), and a guest publishing
    /// that its audio is playing (`lc_guestAudioPlaying`)
    /// -- music does not stop for the cap. A guest standing
    /// over a paused, Control-Center-resumable player
    /// (`lc_guestAudioResumable`) is taken only after every
    /// silent guest past the limit, oldest first among its
    /// own kind, so a paused video keeps its restart as
    /// long as the bound allows. Exempt guests still count
    /// toward the limit they are exempt from, or the bound
    /// would mean nothing beside them; where exemptions
    /// alone stand past it, the cap logs itself unmet and
    /// takes nobody it promised to spare.
    ///
    /// Audio, said plainly: a maximized hidden guest allowed
    /// background audio may be playing music, and the
    /// playing signal is its exemption; allowed but silent
    /// and not resumable is a candidate like any other, and
    /// its state goes the way a killed background app's
    /// goes. The signal is the guest's own publish and only
    /// as complete as its player hooks, so no signal is not
    /// proof of silence; the termination log names the
    /// allowance beside the signal so a device log can tell
    /// a silent kill from a musical one.
    ///
    /// Nothing is taken while the cards stand: every card
    /// already holds a copy of its window's picture, so a
    /// guest killed under its own card would leave a
    /// tombstone with no still and a standing card tapping
    /// into a corpse. The ask is remembered and re-asked at
    /// the switcher's teardown (`dismiss`).
    static func enforceGuestCap(limit: Int, justOpened: String? = nil) {
        guard !isShown else {
            capDeferredWhileCards = .some(justOpened)
            LCNavLog("[LCNav] guest cap deferred: cards standing")
            return
        }
        capDeferredWhileCards = nil
        var seen = Set<String>()
        var background: [(app: DockAppModel,
                          decorated: DecoratedAppSceneViewController,
                          used: Date)] = []
        for app in MultitaskDockManager.shared.apps
        where seen.insert(app.appUUID).inserted {
            guard let decorated = app.view?.lc_windowController()
                    as? DecoratedAppSceneViewController,
                  !decorated.lc_isDead else { continue }
            // The counted class, whole: hidden, maximized, no
            // split slot, not under a zoom presentation and
            // not standing in picture in picture. Anything
            // else -- visible, small, split, zooming, PiP --
            // is not background for this cap and cannot push
            // a maximized guest past the limit.
            guard decorated.isMaximized, decorated.snapSlot == 0,
                  !decorated.isZoomPresented,
                  PiPManager.sharedIfCreated?.isPiP(withDecoratedVC: decorated) != true,
                  let view = app.view ?? decorated.view,
                  view.isHidden || view.alpha < 0.1 else { continue }
            background.append((app, decorated,
                               lastUsed[guestKey(app.appUUID)]
                                   ?? lastOpened[guestKey(app.appUUID)]
                                   ?? app.appInfo?.lastLaunched
                                   ?? .distantPast))
        }
        var backgroundCount = background.count
        guard backgroundCount > limit else { return }
        let recentlyUsed = Date().addingTimeInterval(-10)
        // Silent first, resumable last, oldest first inside
        // each kind; playing never.
        let candidates = background
            .filter { guest in
                guest.app.appUUID != justOpened
                    && guest.used < recentlyUsed
                    && !guest.decorated.lc_guestAudioPlaying()
            }
            .sorted { lhs, rhs in
                let lhsResumable = lhs.decorated.lc_guestAudioResumable()
                let rhsResumable = rhs.decorated.lc_guestAudioResumable()
                if lhsResumable != rhsResumable {
                    return !lhsResumable
                }
                return lhs.used < rhs.used
            }
        for candidate in candidates {
            guard backgroundCount > limit else { break }
            let app = candidate.app
            let decorated = candidate.decorated
            // Exact bundle identity where the dock model
            // carries it; the relative door only where exact
            // answers unknown (it is nil on disagreement).
            let audioAllowed = app.appInfo?.bundlePath().flatMap {
                    MultitaskManager.guestAllowsBackgroundAudio(bundlePath: $0)
                } ?? app.appInfo?.relativeBundlePath.flatMap {
                    MultitaskManager.guestAllowsBackgroundAudio(relativeBundlePath: $0)
                }
            // The picture before the close, never after: the
            // close hides the scene and takes the presenter
            // down, and a capture asked then returns a stale
            // still or none. Taken by the host from the
            // window as it stands, it is the tombstone's --
            // the card keeps showing the app's last interface
            // (a privacy mask included, as captured), and the
            // persisted still under it stands as its disk
            // tier. No picture anywhere stands the plain card
            // face with its header, never a centred icon.
            let picture = decorated.lc_takeSwitcherPicture()
            let icon = MultitaskDockManager.shared.cachedIconImage(
                    forAppUUID: app.appUUID, appName: app.appName)
                ?? app.appInfo?.cachedHomeScreenIconIsDarkIcon(LCAppearance.isDarkIcon)
            noteTerminatedGuest(TerminatedGuest(
                uuid: app.appUUID, title: app.appName, icon: icon,
                picture: picture))
            LCNavLog("[LCNav] guest cap terminated: uuid=%@ title=%@ reason=background-cap background=%d limit=%d cardKept=yes picture=%@ audioAllowed=%@ audioPlaying=no audioResumable=%@",
                     app.appUUID, app.appName, backgroundCount, limit,
                     picture != nil ? "yes" : "no",
                     audioAllowed.map { $0.boolValue ? "yes" : "no" } ?? "unknown",
                     decorated.lc_guestAudioResumable() ? "yes" : "no")
            // The red dot's own close for the process:
            // SIGTERM, SIGKILL behind it, the dock entry
            // dropped by the exit report. The card is the
            // tombstone's now, not the window's.
            decorated.closeWindow()
            backgroundCount -= 1
        }
        if backgroundCount > limit {
            LCNavLog("[LCNav] guest cap unmet: background=%d limit=%d candidates=%d (the rest of the maximized class exempt: audio playing, just used)",
                     backgroundCount, limit, candidates.count)
        }
    }

    // MARK: Memory warning

    /// Stood once, at the first guest opened or the first
    /// cards presented, and kept for the process: a memory
    /// warning is the one moment retained stills must go
    /// before the system takes the host instead.
    static var memoryWarningObserver: NSObjectProtocol?

    static func registerMemoryWarningObserverIfNeeded() {
        guard memoryWarningObserver == nil else { return }
        memoryWarningObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil, queue: .main) { _ in
                HomeAppSwitcher.handleMemoryWarning()
            }
    }

    /// The memory-warning shed: every hidden guest past the most
    /// recently used `memoryWarningKeepPictures` drops its
    /// cached stills (`lc_dropCachedPictures`, which itself
    /// refuses a visible or cover-standing window, so nothing
    /// on the glass blanks), tombstone pictures past the
    /// same few go with them (the records and icons stand),
    /// and the app-info caches are cleared whole -- they
    /// rebuild on the next ask. Built-in pictures stand:
    /// there are two, and their screens are kept alive on
    /// purpose. The persisted stills stand too, whole:
    /// they are the tier under this one, and a purged
    /// guest's next card loads its still off disk, so the
    /// shed is invisible where a file exists and the plain
    /// dark ground where none does;
    /// its next capture clones afresh either way.
    static func handleMemoryWarning() {
        var seen = Set<String>()
        var guests: [(uuid: String,
                      decorated: DecoratedAppSceneViewController,
                      used: Date)] = []
        for app in MultitaskDockManager.shared.apps
        where seen.insert(app.appUUID).inserted {
            guard let decorated = app.view?.lc_windowController()
                    as? DecoratedAppSceneViewController,
                  !decorated.lc_isDead else { continue }
            // Visible (or under its zoom cover) is excluded
            // whole: its picture is on the glass, the drop
            // would refuse it anyway, and counting it in the
            // kept few would shed a hidden guest the hand
            // used a moment ago.
            guard let view = app.view ?? decorated.view,
                  !decorated.isZoomPresented,
                  view.isHidden || view.alpha < 0.1 else { continue }
            guests.append((app.appUUID, decorated,
                           lastUsed[guestKey(app.appUUID)]
                               ?? lastOpened[guestKey(app.appUUID)]
                               ?? app.appInfo?.lastLaunched
                               ?? .distantPast))
        }
        guests.sort { $0.used > $1.used }
        var dropped = 0
        for guest in guests.dropFirst(memoryWarningKeepPictures) {
            if guest.decorated.lc_dropCachedPictures() { dropped += 1 }
        }
        let keptTombstones = Set(terminatedGuests
            .sorted { (lastUsed[guestKey($0.uuid)]
                        ?? lastOpened[guestKey($0.uuid)] ?? .distantPast)
                        > (lastUsed[guestKey($1.uuid)]
                        ?? lastOpened[guestKey($1.uuid)] ?? .distantPast) }
            .prefix(memoryWarningKeepPictures)
            .map { $0.uuid })
        var tombstonePicturesDropped = 0
        for index in terminatedGuests.indices
        where !keptTombstones.contains(terminatedGuests[index].uuid)
            && terminatedGuests[index].picture != nil {
            terminatedGuests[index].picture = nil
            tombstonePicturesDropped += 1
        }
        AppInfoProvider.shared.purgeCaches()
        LCNavLog("[LCNav] memory warning purge: guests=%d keptPictures=%d dropped=%d tombstones=%d tombstonePicturesDropped=%d appInfoCaches=cleared",
                 guests.count,
                 min(guests.count, memoryWarningKeepPictures), dropped,
                 terminatedGuests.count, tombstonePicturesDropped)
    }

    /// The pause read, said by the hand as lightly as the Taptic
    /// Engine can say it: a light impact at well under half
    /// strength, never the full tap a button gives. At the pause
    /// itself, while nothing on the glass has moved; the cards
    /// rising on the release add no second tap.
    static func pauseArmedHaptic() {
        // Already warmed at the swipe's began where the
        // touch may raise cards; asked again here for the
        // pause that re-armed after a disarm took that
        // window down. Nothing where one stands.
        prewarmWindow()
        // No status-bar claim here, and no blur either (the
        // driver's fireHold): the pause is still the hand
        // deciding, and a hand that slides back in or lets go
        // into a spring-back was given the bar's fade out and
        // back (hidden over 0.42, shown over 0.24) and the
        // ground's blur in and out for a gesture that ended
        // where it started -- the flash on sliding in and back
        // out. Both are claimed where the cards rise instead:
        // present/commitPeek fade the bar, the entrance pins
        // the blur, on the cards' own clock. The prewarmed
        // window above is clear and touchless, so warming it
        // here switches nothing anybody can see.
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
    static func flashBlur(in window: UIWindow) {
        // The one shared live layer (HomeWallpaperLayer), flashed:
        // same instance, material and dim the cards would have
        // stood on, no window of its own.
        _ = window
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
    /// has lost nor miss one it holds; a window whose app is dead, or
    /// whose view answers to no window at all, gets no card —
    /// bringing a corpse back is the failure `lc_isDead` exists to
    /// stop.
    static func runningEntries() -> [HomeAppSwitcherViewController.Entry] {
        var seen = Set<String>()
        var running = Set<String>()
        var dated: [(entry: HomeAppSwitcherViewController.Entry, opened: Date)] = []
        for app in MultitaskDockManager.shared.apps where seen.insert(app.appUUID).inserted {
            guard let decorated = app.view?.lc_windowController() as? DecoratedAppSceneViewController,
                  !decorated.lc_isDead else { continue }
            running.insert(app.appUUID)
            dated.append((.init(kind: .guest(app: app, decorated: decorated)),
                          lastOpened[guestKey(app.appUUID)]
                              ?? app.appInfo?.lastLaunched ?? .distantPast))
        }
        // Cap-terminated guests stand in the same order by
        // the opening they last had, skipping any running
        // again -- that guest's running card is the one card
        // it gets, and its tombstone is forgotten at its
        // opening besides. A dead corpse still listed by the
        // dock is not running, so its tombstone stands.
        for guest in terminatedGuests where !running.contains(guest.uuid) {
            dated.append((.init(kind: .terminated(guest)),
                          lastOpened[guestKey(guest.uuid)] ?? .distantPast))
        }
        for builtIn in builtIns {
            dated.append((.init(kind: .builtIn(builtIn)),
                          lastOpened[builtInKey(builtIn.id)] ?? .distantPast))
        }
        return dated.sorted { $0.opened < $1.opened }.map { $0.entry }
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

    @discardableResult
    static func commitPeek() -> Bool {
        guard let window, let controller, controller.isPeeking else { return false }
        controller.isPeeking = false
        window.isUserInteractionEnabled = true
        setStatusBarHidden(true, duration: 0.42)
        controller.beginEntrance()
        // The cards stand now, not a peek: the guest is no
        // longer being watched, so keep-awake hands the screen
        // back to system auto-lock.
        MultitaskDockManager.shared.updateKeepScreenAwake()
        return true
    }

    static func cancelPeek() {
        // Only a peek still standing retreats, and only what
        // the peek itself claimed goes back: the scrubbed
        // blur, on the retreat's own clock. The peek never
        // claimed the status bar (present(peek:) leaves it,
        // commitPeek is the claim, dismiss its release), so
        // answering for the bar here faded it back over a
        // spring-back -- or under cards already committed,
        // where this guard used to stand behind the ask.
        guard let controller, controller.isPeeking else { return }
        HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
        controller.retreatPeek { HomeAppSwitcher.dismiss(animated: false) }
    }

    static func showDesktop(peek: Bool) -> Bool {
        guard window == nil else { return false }
        let entries = runningEntries()
        guard !entries.isEmpty else { return false }
        // Already last-opened last (`runningEntries`), and the
        // stack comes to rest at its first card: the newest
        // centred and on top, the peek's cards no less than the
        // committed ones.
        let shown = present(entries: entries,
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
    /// there is no other app to centre. No frozen backdrop
    /// stands under the blur (a window snapshot is the model
    /// tree at full screen and flashed exactly that): the
    /// cover is hidden in the cards' own transaction and its
    /// spring-back runs unseen under them. The hand is NOT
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
                     sourceRect: CGRect? = nil, edge: LCEdgeSide? = nil) -> Bool {
        guard window == nil else {
            LCNavLog("[LCNav] switcher refused: already up")
            return false
        }
        var entries = runningEntries()
        guard let index = entries.firstIndex(where: { $0.decorated === front }) else {
            LCNavLog("[LCNav] switcher refused: front window has no card (%d running)", entries.count)
            return false
        }
        var entry = entries.remove(at: index)
        entry.injectedPicture = picture
        entries.append(entry)
        // The app in hand is the newest, whatever door opened
        // it and whether that door stamped it: the desktop's
        // cards then stand it in front, as these do.
        noteCardOpened(guestUUID: entry.guestUUID, builtInID: nil)
        // Where the stack rests follows the hand that brought
        // it: a left-edge pause held the picture pinned to the
        // right, and the entrance carrying its card on to the
        // right (one card on, the previous app centred) is the
        // same direction the finger travelled. A right-edge
        // pause held the picture pinned to the LEFT; the same
        // fixed rest place then sprang the card across the
        // whole screen to the opposite side as it shrank --
        // the offset shrink seen on device, and only from that
        // edge, which is why it came and went. From the right
        // the front card rests centred instead: the entrance
        // continues from where the hand held it, shrinking
        // into the middle, and the stack's own drag still
        // reaches every card from there.
        let centred = edge == .right ? 0 : 1
        let shown = present(entries: entries,
                            coverStanding: true, sourceRect: sourceRect,
                            centredIndex: centred)
        LCNavLog("[LCNav] switcher hold show: cards=%d centred=%d edge=%@ shown=%@ coverStanding=yes",
                 entries.count, min(centred, entries.count - 1),
                 // "none" said as itself, never as left: a nil edge
                 // here is a door that lost it, and logging it as
                 // the left edge hid exactly that loss.
                 edge == .right ? "right" : edge == .left ? "left" : "none",
                 shown ? "yes" : "no")
        return shown
    }

    /// The cards from inside a built-in (Settings/Sources), the
    /// guest door's twin: that built-in named in front, the
    /// hand live at once and only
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
    static func show(frontBuiltInID id: String,
                     sourceRect: CGRect?, edge: LCEdgeSide? = nil) -> Bool {
        guard window == nil else { return false }
        var entries = runningEntries()
        guard let index = entries.firstIndex(where: { $0.builtInID == id }) else {
            LCNavLog("[LCNav] switcher refused: built-in %@ has no card (%d running)", id, entries.count)
            return false
        }
        let entry = entries.remove(at: index)
        entries.append(entry)
        noteCardOpened(guestUUID: nil, builtInID: id)
        // The guest door's rule, edge and all (see show(front:)).
        let centred = edge == .right ? 0 : 1
        let shown = present(entries: entries,
                            coverStanding: true, sourceRect: sourceRect,
                            centredIndex: centred)
        LCNavLog("[LCNav] switcher built-in hold show: cards=%d centred=%d edge=%@ shown=%@ coverStanding=yes",
                 entries.count, min(centred, entries.count - 1),
                 // "none" said as itself, never as left: a nil edge
                 // here is a door that lost it, and logging it as
                 // the left edge hid exactly that loss.
                 edge == .right ? "right" : edge == .left ? "left" : "none",
                 shown ? "yes" : "no")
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
    /// release by a frame. Instead the swipe's began -- the
    /// finger still down, the whole drag before any release,
    /// a slow slide that never pauses included -- stands
    /// the very window the cards will use, clear, touchless,
    /// never key, so its surface has long composited when
    /// the release fills it in the same transaction the
    /// cover hides in. Every ending that is not the cards
    /// takes it down (`cancelPrewarmedWindow`, the driver's
    /// audited doors); the desktop peek already has its
    /// window up, so this is nothing there. Cost: one clear
    /// window for the length of an edge swipe that may
    /// raise cards, no content, no link, nothing resident
    /// past it.
    static func prewarmWindow() {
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

    /// Any ending that is not the cards -- a pause taken
    /// back or refused, home, a spring-back, a cancellation,
    /// a reset: the empty window goes with it, so no clear
    /// window outlives the hand that asked for it. Nothing
    /// where none stands, and never the switcher's own
    /// window once cards are in it.
    static func cancelPrewarmedWindow() {
        prewarmedWindow?.isHidden = true
        prewarmedWindow?.rootViewController = nil
        prewarmedWindow = nil
        // Nothing else: the pause this window was warmed for
        // claimed neither the bar nor the blur
        // (pauseArmedHaptic), so taking it back answers for
        // neither. The bar's claim belongs to present /
        // commitPeek and its release to dismiss alone; a
        // restore asked here was a residue of the pause
        // claiming it, and wherever a claim really stood it
        // faded the bar back over the spring-back that
        // followed the disarm -- the flash on sliding in
        // and back out. A refused commitPeek never claimed
        // it either (its guard stands before the claim).
    }

    /// `centredIndex` is where the stack comes to rest, counted
    /// from the newest card: the desktop's 0, an app's 1. The
    /// controller clamps it to the cards there are.
    static func present(entries: [HomeAppSwitcherViewController.Entry],
                                coverStanding: Bool,
                                sourceRect: CGRect?, peek: Bool = false,
                                centredIndex: Int = 0) -> Bool {
        registerMemoryWarningObserverIfNeeded()
        guard window == nil, !entries.isEmpty,
              let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return false }

        let controller = HomeAppSwitcherViewController(entries: entries,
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
        // Gone for the cards, whichever door raised them, faded
        // here on the entrance's clock: the pause claimed nothing
        // while the hand was still deciding, so this is the one
        // claim, and a pause taken back never switches the bar
        // at all. After the prewarmed
        // window is taken or refused above, whose refusal gives
        // the bar back where no cards stand.
        // A peek stands under a finger that may take it
        // back, so the bar stays until it commits.
        if !peek { setStatusBarHidden(true, duration: 0.42) }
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
        // The cards stand; only now may the persisted stills
        // be swept, and never in this turn (see below).
        sweepPersistedStills(presented: entries)
        // Cards standing hand the screen back to auto-lock; a
        // peek does not (cardsStanding tells them apart), so
        // this same call holds keep-awake through a peek.
        MultitaskDockManager.shared.updateKeepScreenAwake()
        return true
    }

    /// Orphaned persisted stills collected once the cards
    /// stand: a still whose guest was closed at its red
    /// dot, uninstalled, or evicted by a door that could
    /// not delete it has no card left to ask for it, and
    /// this is where it goes. Detached whole -- the keep
    /// set is read a runloop out, on the main queue where
    /// the registries live, and the sweep itself runs at
    /// utility priority -- so nothing here can hitch the
    /// raise or the entrance. The keep set is every
    /// container that could still card: the dock's apps
    /// whole, dead-but-standing included, every tombstone,
    /// the cards just presented and any already departing,
    /// and the presented entries themselves. A union, read
    /// fresh at the sweep's own moment beside the entries
    /// that raised it, so a guest carded or docked can
    /// never be swept from under its card; a guest closed
    /// since the raise merely keeps its file until the
    /// next sweep.
    static func sweepPersistedStills(presented entries: [HomeAppSwitcherViewController.Entry]) {
        let presentedUUIDs = entries.compactMap { $0.guestUUID }
        DispatchQueue.main.async {
            var keeping = Set(presentedUUIDs)
            keeping.formUnion(MultitaskDockManager.shared.apps.map { $0.appUUID })
            keeping.formUnion(terminatedGuests.map { $0.uuid })
            if let controller {
                keeping.formUnion(controller.cards.compactMap { $0.app?.appUUID ?? $0.terminatedUUID })
                keeping.formUnion(controller.departing.compactMap { $0.app?.appUUID ?? $0.terminatedUUID })
            }
            LCNavLog("[LCNav] switcher still sweep: keeping=%d", keeping.count)
            DispatchQueue.global(qos: .utility).async {
                LCSwitcherStillStore.lc_sweepStillFilesKeepingDataUUIDs(keeping)
            }
        }
    }

    /// Takes the switcher down whole — every card's picture
    /// dropped with it, every card already swiped away closed
    /// for good — and only then runs what follows, so a window
    /// being brought forward finds the stage exactly as its
    /// own entrance expects it.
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
            MultitaskDockManager.shared.updateKeepScreenAwake()
            return
        }
        self.window = nil
        self.controller = nil
        // The cards are leaving from this breath: whatever
        // window stands visible under the exit (a card's app
        // already in hand, a small window beside the desktop)
        // holds keep-awake again; the teardown below asks once
        // more when visibility has settled.
        MultitaskDockManager.shared.updateKeepScreenAwake()
        // Nothing lands on it while it fades: a card tapped
        // mid-fade would bring its window forward over a
        // switcher already leaving.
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
            MultitaskDockManager.shared.updateKeepScreenAwake()
            // A cap ask deferred while these cards stood is
            // answered now the cards are down, on this event
            // rather than a timer: after `then`, so a card
            // tap's open is already issued and its guest
            // stands under the just-used exemption, never
            // taken by the ask its own tap released.
            if let deferred = capDeferredWhileCards {
                capDeferredWhileCards = nil
                enforceGuestCap(limit: backgroundGuestLimit,
                                justOpened: deferred)
            }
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

extension DecoratedAppSceneViewController {
    /// Told once how an open settled -- standing on the glass
    /// or ended without it, with the reason -- or nil to take
    /// a standing handler back. Set before the open; every
    /// terminal open path reports (see `lc_onOpenSettled`).
    func setOpenSettledHandler(_ handler: ((Bool, String) -> Void)?) {
        guard let handler else {
            lc_onOpenSettled = nil
            return
        }
        lc_onOpenSettled = { standing, reason in
            handler(standing, reason)
        }
    }
}
