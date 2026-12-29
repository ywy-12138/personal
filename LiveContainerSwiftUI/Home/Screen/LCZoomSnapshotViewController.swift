//
//  LCZoomSnapshotViewController.swift
//  LiveContainerSwiftUI
//
//  A still picture, presented and dismissed by the system's own zoom
//  transition — the same one the Settings and app-source pages use.
//
//  An app window here shows a guest process's remote rendering layer, and the
//  system will not put a foreign layer into its entrance transition: it plays
//  the zoom on plain views only. iOS itself solves this the same way — what
//  zooms out of the icon on the Home Screen is the app's snapshot, not the
//  running app. So this controller carries a snapshot of the window for the
//  entrance, the system animates it from the icon, and the live window is
//  only shown once the entrance has finished. A close gesture is the
//  opposite: the live scene stays standing in the cover and the system
//  scales it whole under the finger, springing back with no swap at all;
//  a still is captured only at a commit -- into the switcher's card, or
//  home in the window's cleanup -- never swapped in at intent, which was
//  the flash on sliding in and back out.
//
//  A touch that starts on the guest scene goes straight to the guest process,
//  so a window-level gesture alone never sees an app's edges (which is exactly
//  why Settings, all host views, worked and an app did not). The window puts
//  this controller's two sensor strips inside its own container, above the
//  scene, to claim those touches for the host — and the one driver, on the
//  window exactly as for Settings, knows a strip touch by `touch.view` and
//  feeds the system's pinch dismissal. Drivers on the strips themselves
//  tracked the finger without ever moving the dismissal with it on device.
//

import Combine
import SwiftUI
import UIKit

/// Edge spring-back flash diagnostics: the ONE switch and
/// prefix for this hunt. Every `[LCEdgeFlash]` line in the
/// tree is asked for through here (the window's restore in
/// DecoratedAppSceneViewController+Zoom.m included), so
/// cleaning up after the fix is: flip `enabled` off, or
/// delete this class and grep the prefix. Nothing else in
/// the gesture path logs for this.
@objc(LCEdgeFlashLog)
final class LCEdgeFlashLog: NSObject {
    @objc static let enabled = true
    @objc static func log(_ message: String) {
        guard enabled else { return }
        LCNavLog("[LCEdgeFlash] %@", message)
    }
}

/// A-group diagnostics (maximized pause / distance commit /
/// built-in card open): the ONE switch and prefix for this
/// round. Every `[LC37A]` line in the tree is asked for
/// through here (the ObjC hold in
/// DecoratedAppSceneViewController+Zoom.m included), so
/// cleaning up is: flip `enabled` off, or delete this class
/// and grep the prefix.
@objc(LC37ALog)
final class LC37ALog: NSObject {
    @objc static let enabled = true
    @objc static func log(_ message: String) {
        guard enabled else { return }
        LCNavLog("[LC37A] %@", message)
    }
}

/// The desktop icon a zoom presentation is currently standing in
/// for, by `HomeItem.id`, or nil. Two doors cannot leave the hiding
/// to the system: a built-in raised from its switcher card zooms
/// from a transparent UIKit stand-in at the icon's frame (the real
/// icon is SwiftUI's and cannot be handed to UIKit), so the system
/// hides the stand-in and the real icon stayed sitting on the
/// desktop while Settings grew out of it and shrank back into it;
/// and a guest raised from its card arrives unanimated under the
/// grown card, so no zoom entrance ever hid its icon either. The
/// presentation that raises the screen hides the icon here in the
/// same breath, and its dismissal report clears it, only if it is
/// still its own, once the shrink has landed -- never at the
/// release, where the icon would pop back under the shrinking
/// picture. `HomeIconContent` hides just the icon picture for it,
/// name left standing, as iOS does. The icon door's SwiftUI zoom
/// needs none of this and does not ask: the system hides that
/// source itself.
///
/// Its own tiny object, not a published property on the dock manager:
/// every desktop icon observes this, and observing the manager would
/// force the whole multitask dock (hosting view on the stage, hosting
/// controller, defaults and shake listeners) into existence on the
/// desktop's first frame, then re-render every icon on any of the
/// manager's published changes — a defaults write included.
@objc(LCZoomHiddenIconState)
final class LCZoomHiddenIconState: NSObject, ObservableObject {
    @objc static let shared = LCZoomHiddenIconState()
    /// The one hidden icon, by desktop item id. One place, as
    /// there is one full-screen presentation at a time; a newer
    /// presentation hiding its own icon takes the place whole,
    /// and the older one's dismissal then clears nothing.
    @Published private(set) var itemID: String?
    private override init() { super.init() }

    @objc(hideItemID:)
    func hide(itemID: String) {
        guard !itemID.isEmpty, self.itemID != itemID else { return }
        self.itemID = itemID
        LCNavLog("[LCNav] desktop icon hidden id=%@", itemID)
    }

    /// The icon back, only where this presentation is the one
    /// that hid it: a stale dismissal landing after a newer
    /// screen hid its own icon must not stand that one back up
    /// under its shrink.
    @objc(clearItemID:)
    func clear(itemID: String?) {
        clear(itemID: itemID, reason: "landed")
    }

    /// The icon back with the door named, for the timing lines
    /// that read a late icon off the log: which clear actually
    /// stood it back up, and when.
    func clear(itemID: String?, reason: String) {
        guard let itemID, self.itemID == itemID else { return }
        self.itemID = nil
        LCNavLog("[LCNav] desktop icon back id=%@ reason=%@", itemID, reason)
    }
}

/// The one guest-app cover, as SwiftUI state — the single truth for whether
/// a guest is presented. This is the refactor that matters: the guest now
/// goes through the very same SwiftUI presentation as Settings and an app's
/// settings (`fullScreenCover` + `navigationTransition(.zoom(sourceID:))`
/// in HomeScreenPresentation), whose source is the real desktop icon marked
/// `matchedTransitionSource`. The old UIKit `preferredTransition = .zoom`
/// could only be handed a transparent stand-in view at the icon's frame, so
/// the system hid the stand-in and the real icon stayed sitting on the
/// desktop while its app grew — seen on device, and hiding the icon by hand
/// never landed on the right frame. SwiftUI's zoom grows the cover
/// out of the real icon and lands back on it, exactly as App
/// Settings does on device; the icon's hiding is said here all the
/// same (`LCZoomHiddenIconState`), because a card-raised cover
/// arrives unanimated and no entrance hid it.
@objc(LCZoomCoverState)
final class LCZoomCoverState: NSObject, ObservableObject {
    @objc static let shared = LCZoomCoverState()

    struct Cover: Identifiable {
        /// Unique per presentation, never the icon's id: the same app
        /// reopened while its unanimated dismissal was still settling
        /// handed `fullScreenCover(item:)` an item with the id it was
        /// already dismissing, which SwiftUI may treat as the same item
        /// and simply not present again — a red-dot close, then an icon
        /// that does nothing.
        let id = UUID()
        /// The desktop item id (`HomeItem.id`) of the real icon, what the
        /// zoom transition names as its source.
        let sourceID: String
        let controller: LCZoomSnapshotViewController
        /// Which presentation this is, counted at the
        /// present: every completion, dismissal report and
        /// cleanup names it, so a stale one can never
        /// settle the cover that replaced it.
        let generation: Int
        /// Raised from its switcher card, unanimated under
        /// the grown still: its dismissal is reported by
        /// the controller itself, by identity, never
        /// claimed from the onDismiss queue.
        let cardGate: Bool
        /// The landing, modelled at the present: the icon
        /// stands on the page showing (system zoom lands
        /// on it), or it plainly does not (the cross-page
        /// centre landing answers the close). Read once
        /// here, never re-derived at the release from a
        /// source id a later tap may have overwritten.
        let landingCrossPage: Bool
    }
    private var nextGeneration = 0
    @Published var cover: Cover? {
        didSet {
            // Whoever leaves queues for onDismiss, in leaving order —
            // code clearing the item and SwiftUI clearing it for the
            // system's own dismissal both pass through here.
            if let old = oldValue, cover?.controller !== old.controller,
               !awaitingDismiss.contains(where: { $0.controller === old.controller }) {
                awaitingDismiss.append((controller: old.controller,
                                        sourceID: old.sourceID,
                                        generation: old.generation,
                                        cardGate: old.cardGate))
            }
        }
    }
    /// Controllers whose cover has left and whose onDismiss has not been
    /// claimed yet. onDismiss carries no item, and "the controller most
    /// recently up" named the wrong one whenever a dismissal reported
    /// late: red dot, a quick tap putting a new cover up, then the old
    /// cover's onDismiss arriving and tearing the new window down as if
    /// the user had swiped it home. A queue can only ever claim a
    /// controller that actually left, oldest first.
    private var awaitingDismiss: [(controller: LCZoomSnapshotViewController,
                                   sourceID: String,
                                   generation: Int,
                                   cardGate: Bool)] = []
    /// Which desktop icon each bundle id was last tapped from, noted by the
    /// Home Screen at tap time (only when that icon is actually on screen).
    /// The window — created layers below, or brought forward, or maximised
    /// later from a small window — claims it from here.
    private var sourceByBundleId: [String: String] = [:]
    private override init() { super.init() }

    /// Both names an app goes by: the window asks by `relativeBundlePath`
    /// (`appSceneVC.bundleId` is the folder, not the bundle identifier),
    /// while the desktop knows the bundle identifier. Keying only the
    /// latter meant the lookup always missed, the cover was never
    /// presented at all, and the edges had nothing to drive — on device
    /// two builds in a row with no reaction whatsoever.
    func noteSource(_ sourceID: String, bundleId: String, relativeBundlePath: String?) {
        guard !sourceID.isEmpty else { return }
        if !bundleId.isEmpty { sourceByBundleId[bundleId] = sourceID }
        if let relativeBundlePath, !relativeBundlePath.isEmpty {
            sourceByBundleId[relativeBundlePath] = sourceID
        }
        LCNavLog("[LCNav] noteSource id=%@ bundleId=%@ relativeBundlePath=%@",
              sourceID, bundleId, relativeBundlePath ?? "nil")
    }
    @objc func sourceID(forBundleId bundleId: String?) -> String? {
        guard let bundleId else { return nil }
        let found = sourceByBundleId[bundleId]
        LCNavLog("[LCNav] sourceID lookup key=%@ -> %@", bundleId, found ?? "MISS")
        return found
    }
    /// The icon's place can no longer be sworn to (a
    /// folder, an unknown id): the last noted source is
    /// stale and must not stand in for this open -- a
    /// cover zooming from another app's icon, or landing
    /// on a page the icon left. Cleared whole; the open
    /// then shows plain or waits for a sworn note.
    func clearSource(bundleId: String, relativeBundlePath: String?) {
        if !bundleId.isEmpty { sourceByBundleId[bundleId] = nil }
        if let relativeBundlePath, !relativeBundlePath.isEmpty {
            sourceByBundleId[relativeBundlePath] = nil
        }
        LCNavLog("[LCNav] clearSource bundleId=%@ relativeBundlePath=%@",
              bundleId, relativeBundlePath ?? "nil")
    }
    @objc var isCoverUp: Bool { cover != nil }

    /// Puts the cover up. Refuses when one is already up — one guest cover
    /// exists at a time, and a second would tear the first's window down.
    @objc(presentController:sourceID:animated:)
    func present(_ controller: LCZoomSnapshotViewController, sourceID: String, animated: Bool) -> Bool {
        present(controller, sourceID: sourceID, animated: animated, cardGate: false)
    }

    /// The card gate's present: unanimated under the grown
    /// still, generation-bound whole (see `Cover`).
    @objc(presentController:sourceID:animated:cardGate:)
    func present(_ controller: LCZoomSnapshotViewController, sourceID: String,
                 animated: Bool, cardGate: Bool) -> Bool {
        guard cover == nil else { return false }
        // An unanimated removal may never call onDismiss at all; its
        // controller was settled by the fallback in `dismissZoom`, and
        // leaving it at the head of the queue would let it swallow the
        // next cover's onDismiss. Settled entries go when a new cover
        // rises — if that missing onDismiss does land late after all,
        // the new cover is still up and not in the queue, so the claim
        // finds nothing and touches nothing.
        awaitingDismiss.removeAll { $0.controller.dismissalReported }
        // Before the cover state, while the desktop is still
        // on the glass (HomeWallpaperLayer.prepareDesktopBlurForCover).
        HomeWallpaperLayer.prepareDesktopBlurForCover()
        // The desktop icon this cover stands in for, hidden
        // from this breath until its dismissal lands
        // (`handleCoverOnDismiss` / the controller's own
        // fallback): an icon-door entrance is the system's to
        // hide and this agrees with it, a card door's
        // unanimated arrival hid nothing and the icon sat on
        // the desktop through the whole edge shrink home.
        controller.zoomSourceID = sourceID
        nextGeneration += 1
        let generation = nextGeneration
        controller.coverGeneration = generation
        controller.isCardGateCover = cardGate
        let landingCrossPage = HomeCrossPageClose.isCrossPage(sourceID)
        LCZoomHiddenIconState.shared.hide(itemID: sourceID)
        let made = Cover(sourceID: sourceID, controller: controller,
                         generation: generation, cardGate: cardGate,
                         landingCrossPage: landingCrossPage)
        if animated {
            cover = made
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { cover = made }
        }
        return true
    }
    /// Takes this controller's cover down. The cover's `onDismiss` is what
    /// reports it gone, whichever way it went — code, edge swipe, or the
    /// system's own dismissal — so teardown runs exactly once.
    func dismiss(_ controller: LCZoomSnapshotViewController, animated: Bool) -> Bool {
        guard cover?.controller === controller else { return false }
        if animated {
            // The icon back at the shrink's first breath, not
            // at its landing: clearing only in onDismiss left
            // the artwork hidden until the animation had fully
            // landed and the teardown's synchronous cleanup had
            // run, so the picture reached the icon's place,
            // vanished, and the icon popped in a beat later --
            // the yellow dot's late desktop icon. The system's
            // zoom hides its matched source for the whole
            // transition and restores it at the landing, so
            // clearing the manual hide here only lets SwiftUI
            // render the icon back underneath during the
            // shrink; the landing frame then already has it.
            // A code dismissal cannot spring back, so nothing
            // can strand the icon standing under a returning
            // cover; onDismiss's clear remains the backstop
            // for every other door, identity-guarded as before.
            LCZoomHiddenIconState.shared.clear(
                itemID: controller.zoomSourceID,
                reason: "code-dismissal-start")
            cover = nil
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { cover = nil }
        }
        return true
    }
    /// SwiftUI's `onDismiss`: a cover is fully gone. Claimed from the
    /// queue of controllers that left, oldest first — never the cover
    /// currently up, which a late report used to tear down.
    func handleCoverOnDismiss() {
        // Entries already reported by identity (the card
        // gate's own report below) claim nothing here: a
        // late onDismiss must not swallow the next cover's.
        awaitingDismiss.removeAll { $0.controller.dismissalReported }
        guard !awaitingDismiss.isEmpty else { return }
        let gone = awaitingDismiss.removeFirst()
        LCNavLog("[LCNav] cover onDismiss id=%@ generation=%d",
                 gone.sourceID, gone.generation)
        // The shrink has landed: the icon stands back up in
        // the place the picture just reached, unless a newer
        // cover has since hidden its own.
        LCZoomHiddenIconState.shared.clear(itemID: gone.sourceID)
        gone.controller.coverDidDismiss()
    }

    /// A card-gate cover gone, reported by its own
    /// controller at its disappearance, by identity and
    /// generation: the queue entry is removed by name,
    /// never claimed oldest-first, so no other cover's
    /// late report can be answered with this one's
    /// teardown, and this one's cannot be answered with
    /// another's. False where the generation no longer
    /// names a standing or queued cover (already
    /// reported whole).
    @discardableResult
    func noteCardGateDismissed(controller: LCZoomSnapshotViewController,
                               generation: Int) -> Bool {
        guard controller.coverGeneration == generation,
              !controller.dismissalReported else { return false }
        let queued = awaitingDismiss.firstIndex {
            $0.controller === controller && $0.generation == generation
        }
        let standing = cover?.controller === controller
            && cover?.generation == generation
        guard queued != nil || standing else { return false }
        if let queued { awaitingDismiss.remove(at: queued) }
        LCZoomHiddenIconState.shared.clear(itemID: controller.zoomSourceID)
        controller.coverDidDismiss()
        return true
    }
}

/// The guest cover's content: the snapshot controller itself, live window
/// adopted inside it, edge strips and all.
struct LCZoomCoverView: UIViewControllerRepresentable {
    let controller: LCZoomSnapshotViewController
    func makeUIViewController(context: Context) -> LCZoomSnapshotViewController { controller }
    func updateUIViewController(_ controller: LCZoomSnapshotViewController, context: Context) {}
}

@objc(LCZoomSnapshotViewController)
final class LCZoomSnapshotViewController: UIViewController {
    /// The picture the system scales. Exactly one at a time: the window
    /// replaces it with a fresh capture before every close, and hands back the
    /// last one on a reopen, so it is never blank or from an earlier screen.
    private var snapshot: UIView?
    /// The entrance has landed once; later appearances are a close gesture
    /// springing back.
    private var didPresent = false
    /// A code dismissal's completion, run by the cover's onDismiss.
    private var pendingDismissCompletion: (() -> Void)?

    /// This controller's one dismissal report has run (the cover's
    /// onDismiss, or the unanimated fallback when none came). The cover
    /// state drops settled controllers from its onDismiss queue.
    private(set) var dismissalReported = false
    /// The desktop icon this cover zooms from, named by
    /// `LCZoomCoverState.present`: the dismissal paths that
    /// never reach the cover's `onDismiss` (the unanimated
    /// fallback, a cover that never landed) give that icon
    /// back by this name, identity-guarded in the state.
    var zoomSourceID: String?
    /// The generation `LCZoomCoverState` raised this
    /// cover under, and whether it came through the card
    /// gate: dismissal and completion reports name both.
    var coverGeneration = 0
    var isCardGateCover = false
    /// This cover's own dismissal interaction is attached
    /// to the driver (the mirror's installed flag, read
    /// where it stands): a card gate's settled report
    /// waits on this, not on a scan having run.
    @objc var dismissalAttached: Bool { mirror.isDismissalAttached }
    /// Said at the attach itself, for a settled report
    /// deferred until the dismissal stood.
    @objc var onDismissalAttached: (() -> Void)?
    private let mirror = HomeNativeZoomMirror()
    private var isDismissing = false
    /// A close gesture ran and its outcome is not settled yet: the live
    /// scene stands in the cover being scaled until the system either
    /// finishes or springs back, and exactly one of those must be reported.
    private var interactionUnsettled = false
    /// The standing close gesture began while the entrance was still
    /// growing. Its `viewDidAppear` is the entrance landing, not a
    /// spring-back, and must neither settle the gesture as cancelled
    /// nor show the live window under the finger.
    private var gestureBeganDuringEntrance = false
    /// The entrance landed under that gesture; the settled report
    /// (scans, strips-only edges) waits for the gesture to settle.
    private var settledReportPending = false
    /// The close gesture's arming -- controls and siblings aside,
    /// guest paused, entrance picture hidden over the live
    /// window -- done on the finger's plain intent to swipe
    /// (inboard travel past a tap's wander, the driver's
    /// `onTouchIntent`), before the swipe began. The live scene
    /// itself is never hidden and no still is swapped in: the
    /// system scales the remote layer standing in the cover, and
    /// a spring-back simply resumes it, so there is no
    /// still-to-live exchange at either end of the swipe to
    /// flash. Arming on intent, not at began, is the
    /// first-swipe-jump half that remains: Settings' began
    /// changes nothing in the hierarchy the system anchors its
    /// dismissal on, and the guest's arming changes (hidden
    /// controls, hidden siblings, the pause) likewise all land
    /// a move event and an ordinary commit before began. A tap
    /// arms nothing and changes nothing on screen; a finger that
    /// armed and then leaves without beginning puts the controls
    /// back and resumes the guest.
    private var interactionArmed = false
    /// The host is turning: this cover's layout must not write
    /// the live window's frame. The window's own
    /// viewWillTransition animates that frame alongside the
    /// turn; a layout pass of the turn writing the turned
    /// bounds here, outside that animation, landed the window
    /// at the turned size instantly, anchored top-left, while
    /// the screen still stood the old way — the picture shrunk
    /// to the left for the rest of the turn. The completion
    /// clears this and lays out once at the landed size.
    private var rotationInFlight = false
    private var rotationGeneration = 0
    /// Which deferred snapshot-hide stands (see
    /// `hideSnapshotAfterLiveRestore`): showing the
    /// picture again, by any door, retires it.
    private var snapshotHideGeneration = 0
    /// The display link counting compositor frames before the
    /// still hides under a restored live window (see
    /// `hideSnapshotAfterLiveRestore`), and the generation,
    /// frame count and start it is counting for. Bounded by
    /// the gate's ceiling and cancelled wherever the picture
    /// is shown again, so nothing resident stands past the
    /// landing.
    private var snapshotHideLink: CADisplayLink?
    private var snapshotHideLinkGeneration = 0
    private var snapshotHideFramesElapsed = 0
    private var snapshotHideStartedAt: TimeInterval = 0
    /// The standing picture is the guest's own launch screen,
    /// not a still of it: a disk still arriving late may take
    /// its place, where a real still is never replaced under
    /// the live window.
    @objc private(set) var snapshotIsLaunchScreen = false
    @objc var isSnapshotHidden: Bool { snapshot?.isHidden ?? true }
    /// The standing gesture was let go past the commit line: it is
    /// closing, whatever the system makes of it. From the decision
    /// itself (the driver's commit, before its synthetic drive
    /// home and the ended after it) until the gesture settles, no
    /// path here may read it as a spring-back — a `viewDidAppear`
    /// from a dismissal the system bounced used to settle it as
    /// cancelled whole, resuming the guest, and the fallback then
    /// closed a playing app into the icon. The poll and the
    /// fallback own a committed gesture; only their own refusal
    /// (no cover to close) puts the live window back.
    private var interactionCommittedToClose = false
    /// The driver's one release decision (see
    /// `HomeEdgeReleaseOutcome`), kept so a reappearance or a
    /// coordinator can tell a rebound that stands from a deep
    /// swipe the fallback still owes a close. Nil until the
    /// finger lifts; cleared wherever the gesture settles.
    private var releaseOutcome: HomeEdgeReleaseOutcome?
    /// The system took the standing close gesture (read at
    /// began, a runloop on, and again at ended; never
    /// polled). Reset at every began.
    private var systemTookGesture = false
    private var dismissalCompletionRegistered = false
    private var gestureWatchToken = 0
    /// Which close gesture stands, advanced at every
    /// began: a coordinator completion registered under
    /// an older gesture may not settle the one that
    /// replaced it.
    private var interactionGeneration = 0
    /// The app switcher's cards stand over this cover and the cover
    /// is being taken down under them (see `edgeInteractionHeld`).
    /// From the moment the cards are asked for, no path here may
    /// read the cancelled gesture as a spring-back, a close or an
    /// appearance: the system springs the picture back unseen, the
    /// poll below waits for that to settle, and the unanimated
    /// teardown home is the only report this cover still makes.
    /// Never cleared on the way through — this controller dies
    /// with the teardown — only when the switcher refuses and the
    /// swipe is handed back whole.
    private var switcherTeardownPending = false
    private var switcherDecorated: DecoratedAppSceneViewController?
    private var switcherSettlePoll: DispatchWorkItem?

    /// A close gesture plainly started across (intent, or a late
    /// began): the window arms -- controls and siblings aside,
    /// guest paused -- with the live scene left standing for the
    /// system to scale.
    @objc var onInteractionBegan: (() -> Void)?
    /// That gesture ended without closing: the window must show itself again.
    @objc var onInteractionCancelled: (() -> Void)?
    /// The presentation is gone by the user's hand: the app is back home.
    @objc var onDismissed: (() -> Void)?
    /// Left-edge arbitration, asked synchronously in the strip's hit test: true
    /// unless the guest is confirmed able to go back.
    @objc var leftEdgeShouldClaim: (() -> Bool)?
    /// The SwiftUI cover's entrance finished: show the live window.
    @objc var onPresented: (() -> Void)?
    /// Whether the live guest scene has a real picture in it
    /// this instant, read off the render server's snapshot by
    /// the window (`lc_liveSceneHasRealPicture`): the still or
    /// launch picture hides over the restored live window
    /// only once this answers yes, bounded by the gate's
    /// ceiling. Nil keeps the old fixed-frame hide.
    @objc var liveSceneHasRealPicture: (() -> Bool)?
    // No snapshot-did-hide report: the ground under the
    // live window stays clear for the cover's whole life
    // (the cover's own system background is under it), so
    // the still leaving the render tree changes nothing
    // anybody can see and nobody needs telling. The
    // opaque-ground flip that report drove was a second
    // visible step a few frames after every landing.

    @objc convenience init(withSnapshotView snapshotView: UIView?) {
        self.init(withSnapshotView: snapshotView, isLaunchScreen: false)
    }

    /// `initWithSnapshotView:isLaunchScreen:` from Objective-C. No
    /// source view and no UIKit transition: SwiftUI's zoom, named
    /// by the real icon's item id in HomeScreenPresentation, is
    /// the whole animation. `isLaunchScreen` says the picture is
    /// the guest's own launch screen, standing in for a still
    /// that does not exist yet.
    @objc init(withSnapshotView snapshotView: UIView?, isLaunchScreen: Bool) {
        self.snapshot = snapshotView
        self.snapshotIsLaunchScreen = isLaunchScreen && snapshotView != nil
        super.init(nibName: nil, bundle: nil)
        // The edges are live from the presentation's first moment, as
        // Settings' are: for the entrance alone the driver also takes
        // a window-edge touch (the strips are hidden with the live
        // window inside the scaling cover), so the opening can be
        // swiped back mid-animation. What the entrance used to gate —
        // trusting the pan cache and the pinch scan's loose passes —
        // is gated on the settled report itself now, in the mirror.
        // The picture a mid-entrance swipe drives is the opening
        // snapshot already on screen; nothing is swapped under it.
        mirror.entranceInProgress = true
        mirror.diagnosticLabel = "guest"
        mirror.onEdgeInteractionBegan = { [weak self] in
            guard let self else { return }
            self.interactionGeneration += 1
            self.interactionUnsettled = true
            self.interactionCommittedToClose = false
            self.releaseOutcome = nil
            if !self.didPresent { self.gestureBeganDuringEntrance = true }
            // Normally armed whole on intent and this changes
            // nothing; only a began whose finger never reported
            // intent (no strip door, a scan-time touch, a swipe
            // fast enough to cross intent and begin in one move)
            // arms here.
            if !self.interactionArmed {
                self.interactionArmed = true
                LCNavLog("[LCNav] guest close armed late, in began")
                self.onInteractionBegan?()
            }
            self.watchForSystemDismissal()
        }
        mirror.onEdgeInteractionEnded = { [weak self] outcome, velocity in
            self?.interactionEnded(outcome: outcome, velocity: velocity)
        }
        mirror.onEdgeInteractionCommitted = { [weak self] in
            self?.noteCommittedToClose()
        }
        mirror.onEdgeTouchIntent = { [weak self] in self?.edgeTouchIntent() }
        mirror.onEdgeTouchAbandoned = { [weak self] in self?.edgeTouchAbandoned() }
        mirror.onEdgeInteractionHeld = { [weak self] scale, edge in self?.edgeInteractionHeld(driverScale: scale, edge: edge) ?? false }
        mirror.onEdgeHoldArmedMoved = { [weak self] _, rect in self?.noteHeldRect(rect) }
        mirror.onEdgeCrossPageClose = { [weak self] rect in self?.crossPageClose(from: rect) ?? false }
        mirror.onDismissalAttached = { [weak self] in self?.onDismissalAttached?() }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// That finger has plainly started across: arm now — see
    /// `interactionArmed`. The guest pauses here too, a
    /// recognition gate earlier than began, its live layer
    /// frozen as the picture the system scales. Mid-entrance
    /// the arming still marks the interaction in flight, so the
    /// entrance finish defers under the finger instead of
    /// showing the live scene.
    private func edgeTouchIntent() {
        // A new finger plainly swiping, over a cover standing
        // whole, with the last gesture still unsettled and no
        // coordinator or dismissal anywhere: that gesture's
        // settle was missed (its spring-back appearance landed
        // before its ended, so neither door ever ran), and
        // leaving it standing refused every later arm -- the
        // edge that stopped answering after a few swipes, the
        // guest left paused and the strips' gate frozen with
        // it. The new touch is the proof the old interaction
        // is over; settle it as the rebound it was, then arm
        // this one whole.
        if interactionUnsettled, releaseOutcome != nil,
           coverAncestor.transitionCoordinator == nil,
           transitionCoordinator == nil,
           !coverAncestor.isBeingDismissed, !isBeingDismissed {
            LCEdgeFlashLog.log("stale unsettled gesture settled at next intent")
            settleInteraction(closed: false)
        }
        guard !interactionArmed, !interactionUnsettled else { return }
        interactionArmed = true
        LCNavLog("[LCNav] guest close armed on intent entrance=%@",
                 didPresent ? "no" : "yes")
        onInteractionBegan?()
    }

    /// That finger left without swiping. Armed on intent, the
    /// controls come back and the guest resumes through the
    /// very cancel a spring-back runs (which also runs an
    /// entrance finish deferred under the finger); the live
    /// scene never left, so nothing is swapped back. Never
    /// armed — a plain tap — nothing was changed and nothing
    /// is restored; the entrance picture is merely kept hidden
    /// over the live window, so no stale frame stands over
    /// the guest's transparent regions. Mid-entrance that
    /// picture is the opening snapshot itself and stays.
    private func edgeTouchAbandoned() {
        // This touch's held geometry dies with it: a pause
        // armed, noted its rect, then was taken back or
        // abandoned must not leave that rect standing for a
        // later commit that notes none of its own to start
        // its source card from -- the previous pause's corner
        // of the screen, a card shrunk into the bottom-right
        // over the blur with no hand ever having held it there.
        lastHeldRect = nil
        guard !interactionUnsettled else { return }
        if interactionArmed {
            interactionArmed = false
            LCNavLog("[LCNav] guest edge touch abandoned; live window restored")
            onInteractionCancelled?()
        } else if didPresent {
            setSnapshotHidden(true)
        }
        flushSettledReportIfNeeded()
    }

    /// The edge swipe paused well in: the app switcher, iOS's door
    /// in place of the desktop swipe up there used to be. The order
    /// is the whole of it. The cards' own window goes up first —
    /// frozen picture of this instant under its blur, touches
    /// shielded — and only a switcher really standing answers
    /// true, which is what cancels the driver at rest: the system
    /// springs this picture back underneath the cards where nobody
    /// sees it, the poll waits for its coordinator to settle, and
    /// the window then goes home unanimated under the cards, the
    /// cards live only once it has. A switcher that refuses (no
    /// window to name, no card to show) answers false with nothing
    /// changed, and the swipe goes on under the same finger.
    ///
    /// The front card's picture is captured at this commit from
    /// the live scene, which stood visible under the finger the
    /// whole swipe; the cover's entrance picture is only the
    /// fallback, copied in its own bounds — where the system has
    /// scaled this cover to does not enter into it either way.
    /// Where the picture stood under the finger on the last
    /// moved frame of an armed pause. The card starts here and
    /// nowhere else: at release the presentation layers are
    /// already springing back, and starting from them was the
    /// enlarge-then-shrink jitter on device.
    private var lastHeldRect: CGRect?

    private func noteHeldRect(_ rect: CGRect?) {
        // The driver's own geometry, whole: pivot, scale and
        // fitted translation are what the system was handed, and
        // device frames put the picture exactly there. The
        // presentation layers answered the full screen and the
        // card shrank from full size — never asked again.
        // A nil or degenerate rect clears the note whole: it is
        // this pause saying it has no geometry, and keeping the
        // previous pause's rect would start this card from that
        // pause's side of the screen -- the opposite-side shrink
        // when the two pauses came from opposite edges. The
        // centred fallback at the commit is the honest start
        // then, never a stale one.
        if let rect, rect.width > 8, rect.height > 8 {
            lastHeldRect = rect
        } else {
            lastHeldRect = nil
        }
    }

    private func edgeInteractionHeld(driverScale: CGFloat, edge: LCEdgeSide?) -> Bool {
        // Not `interactionUnsettled` besides: the driver's armed
        // flag is the pause's own record, and a settle that landed
        // between the pause and the lift (an appearance report, a
        // poll) must not refuse cards the hand was already
        // promised by the tap it felt. A cover presented and not
        // already being torn down is enough; the poll below owns
        // it from here either way.
        guard !switcherTeardownPending, didPresent else {
            LCNavLog("[LCNav] guest hold refused: pending=%@ unsettled=%@ presented=%@",
                     switcherTeardownPending ? "yes" : "no",
                     interactionUnsettled ? "yes" : "no", didPresent ? "yes" : "no")
            return false
        }
        // This cover's one child is the live window adopted into
        // it; the presented window by name is the same window, for
        // a cover whose adoption anything has since undone.
        guard let decorated = children.compactMap({ $0 as? DecoratedAppSceneViewController }).first
            ?? DecoratedAppSceneViewController.lc_zoomPresentedWindow() else {
            LCNavLog("[LCNav] guest hold refused: no window under the cover")
            return false
        }
        // Captured at this commit, from the live scene that stood
        // visible under the finger the whole swipe -- the still
        // exists only from here. The entrance picture copied is
        // only the fallback for a capture that came back empty.
        let picture = decorated.lc_takeSwitcherPicture()
            ?? snapshot?.snapshotView(afterScreenUpdates: false)
        let cardPicture = (picture?.bounds.width ?? 0) >= 8 && (picture?.bounds.height ?? 0) >= 8
            ? picture : nil
        // This instant whole, cover mid-swipe and desktop around
        // it: static under the cards' blur, so the spring-back and
        // the teardown under them move nothing anybody can see.
        // No frozen backdrop: a window snapshot is the model
        // tree, the app full-screen, and it flashed exactly that
        // on device. The live desktop stands under the blur, and
        // the cover is hidden below in the cards' own transaction.
        // Where the picture stands at this pause, read off the
        // presentation layers first — what the render server is
        // actually showing this instant, the transition container
        // above the cover included — because an interactive
        // dismissal may hold its transform there alone, where the
        // model still reads as the full screen and the front card
        // would shrink from a screen the hand already left. The
        // model conversion stands behind it for a geometry the
        // presentation walk will not swear to (a perspective
        // transform, a sublayer transform), and anything
        // implausible either way (a sliver, a rect past the
        // window) is no geometry at all: the card takes the
        // desktop's entrance instead of shrinking from nonsense.
        // Said plainly: even the presentation rect is the last
        // committed frame, and the frozen picture under the cards
        // is the same instant, so the two agree — what neither
        // can promise is the system's corner radius or shadow at
        // that scale, which are the switcher's to match.
        var sourceRect: CGRect? = lastHeldRect
        lastHeldRect = nil
        var rectOrigin = "driver-math"
        if sourceRect == nil, let window = viewIfLoaded?.window {
            // No armed frame recorded (a pause committed through
            // a reset with no moved frame after it): the driver's
            // scale about the centre is at least the size the hand
            // held — never the full-screen model.
            rectOrigin = "driver-scale-centred"
            let scale = min(max(driverScale, 0.15), 1)
            let size = CGSize(width: window.bounds.width * scale,
                              height: window.bounds.height * scale)
            sourceRect = CGRect(x: window.bounds.midX - size.width / 2,
                                y: window.bounds.midY - size.height / 2,
                                width: size.width, height: size.height)
        }
        let shownRect = sourceRect ?? .zero
        LCNavLog("[LCNav] guest hold source rect=%.0f,%.0f %.0fx%.0f driverScale=%.3f from=%@",
                 shownRect.origin.x, shownRect.origin.y, shownRect.width,
                 shownRect.height, driverScale, rectOrigin)
        // The guard before the cards, not after: putting a window
        // up can report appearances, and none of them may settle
        // this gesture while the switcher is rising.
        switcherTeardownPending = true
        guard HomeAppSwitcher.show(front: decorated, picture: cardPicture,
                                   sourceRect: sourceRect, edge: edge) else {
            switcherTeardownPending = false
            LCNavLog("[LCNav] guest hold refused: switcher would not show")
            return false
        }
        // The cover hidden in the same transaction the cards
        // appeared in — the front card stands exactly over the
        // held picture, so nothing moves on the glass — and the
        // system's spring-back, whenever the cancelled reaches
        // it, runs on a hidden view under the cards. The poll
        // below tears it down whole either way.
        // Before the driver is cancelled (it cancels only once
        // this returns): the pause becomes the background hold,
        // so the spring-back's activation cannot replay the
        // guest under the forming card.
        // Maximized commit (pause or distance, the one door):
        // the card above is a still copy, and the guest now
        // goes truly background under it -- video and sound
        // stop, as iOS leaves an app in the switcher. A small
        // window never reaches this cover, so nothing here
        // can pause one.
        LC37ALog.log("maximized switcher commit: still card up, guest to background hold")
        decorated.lc_holdGuestBackgroundForSwitcher()
        HomeAppSwitcher.quarantineCover(coverAncestor.viewIfLoaded)
        LCNavLog("[LCNav] guest hold: cards up, picture=%@ cover quarantined; waiting for the spring-back to settle",
                 cardPicture != nil ? "copied" : "MISSING")
        pollForSwitcherSettle(decorated: decorated,
                              deadline: Date().addingTimeInterval(0.9))
        return true
    }

    /// Home to a page this app's icon is not on: the picture
    /// shrinks to the middle of the glass, a third down, and
    /// fades (`HomeCrossPageClose`), never flown across to the
    /// other page. The pause's order whole — the still captured
    /// at this commit where the hand left it and the cover hidden in the same
    /// transaction, the driver then cancelled at rest by its
    /// caller, the same settle poll taking the window home
    /// unanimated underneath (its `enableInteraction` is a
    /// no-op with no cards standing). False, nothing touched,
    /// whenever the icon is here or nobody can swear it is not,
    /// mid-entrance, or with no picture to shrink: the system
    /// close then runs exactly as accepted.
    private func crossPageClose(from rect: CGRect?) -> Bool {
        guard !switcherTeardownPending, didPresent,
              let rect, rect.width > 8, rect.height > 8,
              let window = viewIfLoaded?.window,
              LCZoomCoverState.shared.cover?.controller === self,
              LCZoomCoverState.shared.cover?.landingCrossPage == true,
              let decorated = children.compactMap({ $0 as? DecoratedAppSceneViewController }).first
                ?? DecoratedAppSceneViewController.lc_zoomPresentedWindow(),
              // Captured at this commit from the live scene, as
              // the cards' front picture is; the entrance picture
              // copied only if that capture came back empty.
              let picture = decorated.lc_takeSwitcherPicture()
                ?? snapshot?.snapshotView(afterScreenUpdates: false),
              picture.bounds.width >= 8, picture.bounds.height >= 8
        else { return false }
        interactionCommittedToClose = true
        switcherTeardownPending = true
        // The cards' hold and parking, before the cover hides:
        // this door used to hide the cover on the gesture pause
        // alone and let the teardown's cleanup take the
        // background hold a spring-back later, which left the
        // same one-turn activating updateSettings: standing
        // between -- a video could play a beat while its
        // picture shrank to the middle. The picture was copied
        // in the guard above and the cover hides in this same
        // turn, so nothing visible moves; the spring-back and
        // the teardown are then appearances of an empty shell.
        decorated.lc_holdGuestBackgroundForSwitcher()
        coverAncestor.viewIfLoaded?.isHidden = true
        HomeCrossPageClose.animate(picture: picture, from: rect, in: window,
                                   hidingCover: coverAncestor.viewIfLoaded)
        LCNavLog("[LCNav] guest cross-page close: picture shrinking to the middle, cover hidden")
        pollForSwitcherSettle(decorated: decorated,
                              deadline: Date().addingTimeInterval(0.9))
        return true
    }

    /// The cancelled dismissal settling under the cards, asked
    /// every 80ms: its coordinator gone and nothing being
    /// dismissed is the spring-back landed (or no system
    /// interaction ever took the swipe, in which case there is
    /// nothing to land). The deadline is the deadline either way —
    /// a coordinator still claiming a transition after 0.9 seconds
    /// is one that will never report, and the cards must not stand
    /// shielded over a cover nobody can reach.
    private func pollForSwitcherSettle(decorated: DecoratedAppSceneViewController, deadline: Date) {
        switcherDecorated = decorated
        switcherSettlePoll?.cancel()
        var work: DispatchWorkItem?
        // This controller held whole for the poll's life, a cycle
        // the teardown breaks: a guest dying under the cards takes
        // its cover down by another path, and a weak self gone with
        // it would leave the cards shielded for good.
        work = DispatchWorkItem {
            guard self.switcherTeardownPending else { return }
            let coordinator = self.coverAncestor.transitionCoordinator ?? self.transitionCoordinator
            let settled = coordinator == nil
                && !self.coverAncestor.isBeingDismissed && !self.isBeingDismissed
            if settled || Date() >= deadline {
                LCNavLog("[LCNav] guest hold settle: settled=%@ deadline=%@ coordinator=%@",
                         settled ? "yes" : "no", Date() >= deadline ? "hit" : "no",
                         coordinator != nil ? "standing" : "none")
                self.tearDownUnderSwitcher(decorated: decorated)
            } else {
                self.pollForSwitcherSettle(decorated: decorated, deadline: deadline)
            }
            _ = work
        }
        switcherSettlePoll = work
        if let work {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }

    /// Home, unanimated, under the cards — the window's own one
    /// way down (`lc_dismissZoomAnimated:NO goesHome:YES`, by its
    /// public name), so the guest is left paused under its
    /// background hold, the window back on the stage hidden, the
    /// strips and this driver gone, exactly as a swipe home leaves
    /// them. That is also what makes the cards honest from here:
    /// a card tapped finds its window on the stage and takes the
    /// ordinary entrance, this app's included, and the ground
    /// tapped is simply the desktop, this app already home. The
    /// cards take touches only in the completion, never over a
    /// cover still standing.
    private func tearDownUnderSwitcher(decorated: DecoratedAppSceneViewController) {
        guard switcherDecorated === decorated else { return }
        switcherDecorated = nil
        switcherSettlePoll?.cancel()
        switcherSettlePoll = nil
        let live = {
            LCNavLog("[LCNav] guest hold teardown done; cards live")
            HomeAppSwitcher.enableInteraction()
        }
        // In this breath, before the teardown: the frame that
        // gives the system's dimming back is met softened, not
        // chased after it has flashed. Nothing with no cards up.
        HomeAppSwitcher.coverTeardownStarting()
        guard decorated.isZoomPresented else {
            // The window no longer owns this cover (a teardown
            // landed first, by a path that left the cover item
            // standing): the cover itself comes down, or the cards
            // would be handed a desktop with a picture over it.
            LCNavLog("[LCNav] guest hold teardown: window owns no cover; cover down on its own")
            dismissZoom(animated: false, completion: live)
            return
        }
        LCNavLog("[LCNav] guest hold teardown: cover home unanimated under the cards")
        decorated.lc_closeFullScreenWithZoom(animated: false, completion: live)
    }

    /// The mirror installed the moment this cover reaches a window,
    /// through a probe view exactly as Settings' `HomeNativeZoomHost`
    /// does — the difference that made Settings' opening
    /// interruptible and the guest's not. The guest installed from
    /// `viewWillAppear` only if a window was already there, and
    /// otherwise not until `viewDidAppear`: for the whole entrance
    /// there was often no driver on the window at all, so no edge
    /// touch had anything to land on, whatever gates were opened.
    /// Settings' host view installs in `didMoveToWindow`, its scan
    /// and retries run through the animation, and the system's
    /// dismissal targets join whenever the system installs them.
    /// Now the guest's do too, same door, same timing.
    private final class WindowProbeView: UIView {
        var onWindow: ((UIWindow) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let window { onWindow?(window) }
        }
    }

    /// Install against the cover's topmost controller — the SwiftUI
    /// hosting controller the system actually transitions, the role
    /// Settings' enclosing controller has always had. The guest used
    /// to name this child controller, so its coordinate view, its
    /// ancestor scans and the geometry in its logs were all one
    /// level below the view being scaled; mathematically the same
    /// while frames coincide, and one more needless difference from
    /// the working path when they do not (safe-area sizing of the
    /// representable, a hosting view the system has re-framed).
    private func installMirror(in window: UIWindow, from label: String) {
        let presented = coverAncestor
        LCNavLog("[LCNav] guest mirror install from %@ presented=%@",
                 label, NSStringFromClass(type(of: presented)))
        mirror.install(in: window, presentedController: presented)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // Only the ground under the picture: a cold launch's
        // picture is the guest's own launch screen, as iOS
        // shows it, and this shows only where that picture is
        // transparent or could not be rendered at all.
        view.backgroundColor = .systemBackground
        if let snapshot { install(snapshot) }
        let probe = WindowProbeView(frame: .zero)
        probe.isUserInteractionEnabled = false
        probe.onWindow = { [weak self] window in
            guard let self else { return }
            // The probe installs the mirror only. The finish
            // waits for the presented report (appearance or
            // coordinator completion): reaching a window is not
            // the entrance landing, and adopting the live window
            // a runloop later put the reparenting cascade inside
            // a presentation transition still standing up.
            self.installMirror(in: window, from: "didMoveToWindow")
        }
        view.addSubview(probe)
    }

    override func viewWillTransition(to size: CGSize,
                                     with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        rotationInFlight = true
        rotationGeneration += 1
        let generation = rotationGeneration
        // The completion, and a watchdog a breath past the
        // turn: this flag gates the cover's whole layout,
        // so a completion that never arrives would leave
        // the adopted window unfilled at its old size for
        // good. Idempotent by generation, whichever lands.
        let settle = { [weak self] in
            guard let self, generation == self.rotationGeneration,
                  self.rotationInFlight else { return }
            self.rotationInFlight = false
            // Landed (or cancelled back): the fill this
            // cover's layout owes, once, at the size standing.
            self.view.setNeedsLayout()
            self.view.layoutIfNeeded()
        }
        _ = coordinator.animate(alongsideTransition: nil) { _ in settle() }
        DispatchQueue.main.asyncAfter(
            deadline: .now() + coordinator.transitionDuration + 0.4) { settle() }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Mid-turn the window's transition coordinator owns
        // its frame (see `rotationInFlight`); writing the
        // turned bounds here snapped it to the left.
        guard !rotationInFlight else { return }
        // The adopted live window fills the cover, whatever frame it had
        // on the stage or while the cover had no size yet — and so does the
        // picture standing over it, whose autoresizing alone leaves it at
        // whatever size it was captured or installed at when the cover had
        // none yet. Only a real change writes: re-writing the model
        // geometry a presentation animation is flying to can cut the
        // flight and snap the picture to its landed size.
        if let snapshot { standSnapshot(snapshot) }
        for child in children where child.view.frame != view.bounds {
            child.view.frame = view.bounds
        }
        // While the hide gate counts, the picture stands
        // over the live window (see `install`): an adoption
        // landing after the gate started re-fronts the live
        // view, and the guest's black first frame would
        // cover the still again for the rest of the gate.
        // Re-asserted here, only while the gate stands --
        // at rest the picture is hidden and order is
        // nobody's business.
        if snapshotHideLink != nil, let snapshot, !snapshot.isHidden,
           snapshot.superview === view, view.subviews.last !== snapshot {
            view.bringSubviewToFront(snapshot)
        }
    }

    /// The picture's geometry normalised and stood whole
    /// over the cover, by bounds and centre, never by
    /// frame under a transform: a reused snapshot arrives
    /// carrying whatever trip last held it -- a genie's
    /// perspective, a card's scale, an anchor at a corner,
    /// a bounds origin shifted -- and writing only its
    /// frame left that geometry standing, the picture
    /// shrunk into the cover's top-left corner on device.
    /// Alpha is `install`'s to restore; layout must not
    /// fight a fade standing on it.
    private func standSnapshot(_ picture: UIView) {
        if !picture.transform.isIdentity { picture.transform = .identity }
        if !CATransform3DIsIdentity(picture.layer.transform) {
            picture.layer.transform = CATransform3DIdentity
        }
        if picture.layer.anchorPoint != CGPoint(x: 0.5, y: 0.5) {
            picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        }
        if picture.bounds.origin != .zero { picture.bounds.origin = .zero }
        guard !view.bounds.isEmpty else { return }
        if picture.bounds.size != view.bounds.size {
            picture.bounds.size = view.bounds.size
        }
        let centre = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if picture.center != centre { picture.center = centre }
    }

    private func install(_ picture: UIView) {
        picture.layer.removeAllAnimations()
        picture.alpha = 1
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Hit testing passes through whole: the edge strips
        // and the guest scene under it take every touch,
        // exactly as they did with the picture behind them.
        picture.isUserInteractionEnabled = false
        picture.isHidden = false
        standSnapshot(picture)
        // Over the live window, not under it. Under it, the
        // hide gate's whole count -- eight frames at the
        // least, 0.9s at the most, until the guest's first
        // real frame -- was pictured by the guest itself:
        // its first frame after a reopen is opaque black,
        // and black over the still is the reopen black
        // screen on device, however long the gate politely
        // waited underneath. Over it, the still is what
        // stands until the gate answers, and the live app
        // is revealed only once it has a real picture (or
        // the ceiling lands). Nothing else changes order:
        // the picture takes no touches, an edge swipe hides
        // it at intent before the system scales anything,
        // and hidden at rest it is out of the render tree
        // wherever it stands in the hierarchy.
        view.addSubview(picture)
    }

    /// Replaces the picture with a fresh capture, dropping the old one: one
    /// snapshot exists at a time. Entrance and code dismissals only --
    /// an edge swipe never swaps one in (see `interactionArmed`).
    @objc func updateSnapshot(_ picture: UIView?) {
        updateSnapshot(picture, isLaunchScreen: false)
    }

    @objc func updateSnapshot(_ picture: UIView?, isLaunchScreen: Bool) {
        snapshotHideGeneration += 1
        cancelSnapshotHide()
        // A capture is only handed over when the picture is about to be
        // what the system animates, so it shows — including when the
        // capture failed and the last picture stands in.
        guard let picture else {
            // Shown again whole: normalised and over the
            // live window, wherever a previous trip left it.
            if let snapshot, isViewLoaded { install(snapshot) }
            return
        }
        snapshotIsLaunchScreen = isLaunchScreen
        guard picture !== snapshot else {
            if isViewLoaded { install(picture) }
            return
        }
        snapshot?.removeFromSuperview()
        snapshot = picture
        if isViewLoaded { install(picture) }
    }

    /// The mirror's half of the post-opening prewarm: its scans
    /// warmed, no picture captured -- a swipe scales the live
    /// scene and a still is taken only at a commit.
    @objc func prewarmInteraction() {
        if let window = viewIfLoaded?.window { mirror.prewarm(in: window) }
    }

    /// The picture leaves the render tree instead of standing
    /// full-screen over a running guest past its gate.
    /// Hidden at an edge swipe's intent -- before the system
    /// scales anything, so the live scene is the picture
    /// under the finger -- and after an entrance landing's
    /// gate; `updateSnapshot` shows it again for an entrance
    /// or a code dismissal.
    @objc func setSnapshotHidden(_ hidden: Bool) {
        if !hidden { snapshotHideGeneration += 1 }
        cancelSnapshotHide()
        if hidden {
            snapshot?.isHidden = true
        } else if let snapshot, isViewLoaded {
            install(snapshot)
        }
    }

    private func cancelSnapshotHide() {
        snapshotHideLink?.invalidate()
        snapshotHideLink = nil
        snapshotHideFramesElapsed = 0
        snapshotHideStartedAt = 0
    }

    /// The live window is back under the picture (an entrance
    /// landing; a spring-back finds it already hidden): the
    /// picture leaves the render tree only once the live
    /// scene has a real picture in it, never in the same
    /// transaction and never on a fixed clock alone.
    /// Showing the remote scene and hiding the still
    /// under it in one breath left a frame where the
    /// scene's layer had not composited yet and nothing
    /// stood under it but the cover's system background;
    /// the fixed eight frames that followed were the same
    /// guess with a number on it -- a guest resuming from
    /// its pause, or cold-starting under its launch
    /// picture, does not promise a first real frame inside
    /// eight frames at either refresh rate, and the still
    /// hiding first was the white flash. So eight frames
    /// is now only the floor (the compositor presenting
    /// over the picture at all), and past it the window's
    /// content read answers: no contents, transparent,
    /// uniform black and uniform white are all "not yet",
    /// sampled one frame in four as the card handoff's
    /// gate samples, until the guest's picture is real or
    /// the same 0.9s ceiling lands -- a guest whose first
    /// screen legitimately stands plain white or black is
    /// indistinguishable from one still coming, and past
    /// the ceiling the live app as it stands is the honest
    /// screen. The picture stands OVER the live window
    /// meanwhile -- under it, the guest's opaque black
    /// first frame after a reopen covered the still for
    /// the gate's whole count, the reopen black screen --
    /// taking no touches, so the strips and the scene
    /// answer through it. Showing the picture again (an
    /// update, or an unhide) retires the pending hide by
    /// generation and cancels the link. An armed or
    /// unsettled gesture hides it at once instead of
    /// cancelling the gate over it: the system scales the
    /// live scene under the finger, and a still left
    /// standing over it would freeze that picture whole.
    @objc func hideSnapshotAfterLiveRestore() {
        snapshotHideGeneration += 1
        cancelSnapshotHide()
        guard let snapshot, !snapshot.isHidden else { return }
        // Over the live window for the gate's whole count,
        // wherever the adoption left the order.
        if isViewLoaded, snapshot.superview === view {
            view.bringSubviewToFront(snapshot)
        }
        snapshotHideLinkGeneration = snapshotHideGeneration
        snapshotHideStartedAt = CACurrentMediaTime()
        let link = CADisplayLink(target: self,
                                 selector: #selector(snapshotHideTick(_:)))
        link.add(to: .main, forMode: .common)
        snapshotHideLink = link
    }

    @objc private func snapshotHideTick(_ link: CADisplayLink) {
        guard snapshotHideLinkGeneration == snapshotHideGeneration else {
            cancelSnapshotHide()
            return
        }
        snapshotHideFramesElapsed += 1
        let frames = snapshotHideFramesElapsed
        guard frames >= 8 else { return }
        guard !interactionArmed, !interactionUnsettled else {
            // A gesture owns the cover now: the still hides
            // in this breath, never left standing over the
            // live scene the system is scaling. (Intent
            // ordinarily hid it already; this is the gate
            // that was still counting when the finger came.)
            cancelSnapshotHide()
            snapshot?.isHidden = true
            LCNavLog("[LCNav] cover picture hidden at gesture arm frames=%d", frames)
            return
        }
        let elapsed = CACurrentMediaTime() - snapshotHideStartedAt
        // No content read wired: the old fixed-frame hide.
        guard let liveSceneHasRealPicture else {
            cancelSnapshotHide()
            snapshot?.isHidden = true
            LCEdgeFlashLog.log("snapshot hidden over live window")
            return
        }
        if frames % 4 == 0, liveSceneHasRealPicture() {
            cancelSnapshotHide()
            snapshot?.isHidden = true
            LCNavLog("[LCNav] cover picture hidden on guest content frames=%d elapsed=%.2fs launch=%@",
                     frames, elapsed, snapshotIsLaunchScreen ? "yes" : "no")
            LCEdgeFlashLog.log("snapshot hidden over live window")
        } else if elapsed >= 0.9 {
            cancelSnapshotHide()
            snapshot?.isHidden = true
            LCNavLog("[LCNav] cover picture hidden at content-gate ceiling frames=%d elapsed=%.2fs launch=%@",
                     frames, elapsed, snapshotIsLaunchScreen ? "yes" : "no")
            LCEdgeFlashLog.log("snapshot hidden over live window")
        }
    }

    /// The strips' tint off while the system scales this cover, back on
    /// with the live window (see the mirror).
    @objc func setEdgeSensorTintVisible(_ visible: Bool) {
        mirror.setStripTintVisible(visible)
    }

    /// The two edge sensors (left, right), for the window to place inside its
    /// container above the guest scene and below its traffic lights.
    @objc func edgeSensorViews() -> [UIView] {
        mirror.sensorViews { [weak self] in self?.leftEdgeShouldClaim?() ?? false }
    }

    /// The entrance landed, said once by whichever signal
    /// lands first: `viewDidAppear` or the coordinator's
    /// completion. The window defers its finish under a
    /// gesture itself.
    private func reportPresented() {
        guard !didPresent else { return }
        didPresent = true
        onPresented?()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // A spring-back's reappearance is not an entrance:
        // the mirror, the blur placement and the presented
        // report all stand from the opening, and re-asking
        // any of them here put a scan, a blur reparent and
        // an appearance update inside the spring the system
        // was still flying. The one thing this door owes a
        // rebound is the coordinator completion that owns
        // its settle (registered below, once), so the live
        // window is restored after the transition cleanup,
        // never in an appearance callback ahead of it.
        if didPresent, interactionUnsettled {
            LCEdgeFlashLog.log("cover will reappear (spring-back); coordinator owns settle, coordinator=\((transitionCoordinator ?? coverAncestor.transitionCoordinator) != nil)")
            _ = readSystemDismissal(requireDismissing: false)
            return
        }
        // The scan starts with the entrance, not after it, as the Settings
        // cover's host view does from `didMoveToWindow`: whenever in the
        // presentation the system installs its dismissal interaction, a
        // retry is already running. `viewDidAppear` asks again, and every
        // edge touch asks once more.
        if let window = view.window {
            installMirror(in: window, from: "viewWillAppear")
        }
        // The desktop blur follows the root by transition
        // event, not by timed re-placement. Not on a
        // spring-back's reappearance: the blur already
        // stands where the driver's began placed it, wanted
        // whole, and re-placing it here -- plus the bounded
        // follow at 60/140/300ms, mid-spring -- reparents
        // the effect view under the still-scaled picture,
        // which rebuilds its animator and resamples the
        // backdrop for a frame: the flash round the picture
        // on sliding in and back out. The root's return
        // needs no placement; the blur is under this cover
        // either way, and the next swipe's began places it
        // again before anything shrinks.
        HomeWallpaperLayer.noteCoverTransition(
            transitionCoordinator ?? coverAncestor.transitionCoordinator)
        // The coordinator's completion beside the appearance
        // report; a cancelled entrance reports nothing, and
        // a spring-back's answers to `didPresent` already true.
        if let coordinator = transitionCoordinator ?? coverAncestor.transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self, !context.isCancelled else { return }
                self.reportPresented()
            }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Appearing again under the cards is the cancelled
        // dismissal springing back, and nothing here may answer
        // it: no settle, no live scene shown, no scans. The
        // switcher's poll and teardown own this cover now:
        // appearing is not proof the spring-back landed, and
        // tearing down here would arm the desktop shrink
        // while the system still holds its geometry.
        if switcherTeardownPending {
            LCNavLog("[LCNav] guest cover reappeared under the cards; teardown owns it")
            return
        }
        // Appearing again after a close gesture is the
        // system springing back, but appearance is not the
        // transition finishing: settling here restored the
        // live scene, the siblings, the lights and the
        // status-bar fix inside the appearance callback,
        // ahead of the system's own cleanup (transition
        // container out, presenting root and status bar
        // restored) -- two visible steps at the landing,
        // the flash on sliding in and back out, however
        // each step was cushioned on its own. One owner
        // now: the coordinator's cancelled completion,
        // registered at began, at the release and at
        // will-appear, settles the rebound whole after
        // that cleanup. A rebound is still terminal at
        // every depth -- the completion's cancelled says
        // so, and no deadline closes behind it.
        // The one fallback kept: the finger already lifted,
        // no coordinator standing and nothing being
        // dismissed -- the transition is provably over (or
        // never stood), so this appearance is the last
        // signal there will be and it settles here.
        if didPresent, interactionUnsettled, view.window != nil {
            let coordinator = coverAncestor.transitionCoordinator ?? transitionCoordinator
            LCEdgeFlashLog.log("cover reappeared outcome=\(releaseOutcome.map { String(describing: $0) } ?? "none") coordinator=\(coordinator != nil) dismissing=\(coverAncestor.isBeingDismissed || isBeingDismissed)")
            if coordinator != nil {
                _ = readSystemDismissal(requireDismissing: false)
                return
            }
            if releaseOutcome != nil, !coverAncestor.isBeingDismissed, !isBeingDismissed {
                LCEdgeFlashLog.log("cover reappeared, no coordinator after release; fallback settle")
                settleInteraction(closed: false)
                return
            }
            // Finger still down (an entrance interrupted):
            // nothing settles under it.
            return
        }
        // Install before the window is told the entrance landed:
        // `onPresented` adopts the live window into this cover and can
        // settle the presentation from inside itself, and a mirror
        // asked to settle before it was ever installed in this window
        // — viewWillAppear having found no window yet — scanned no
        // ancestors, suppressed nothing, and left the edges to
        // whatever a timer later happened to find.
        // Not under a gesture that interrupted the entrance: the
        // driver is installed by construction (it is driving), and
        // asking again would reschedule scan timers into the swipe.
        if let window = view.window, !(interactionUnsettled && gestureBeganDuringEntrance) {
            installMirror(in: window, from: "viewDidAppear")
        }
        reportPresented()
        if interactionUnsettled, gestureBeganDuringEntrance {
            // No scans and no strips-only switch mid-gesture; the
            // settled report runs when the gesture settles.
            settledReportPending = true
            return
        }
        // Settled, entrance or spring-back alike: the edges are live,
        // the pan cache is settled on a scan of the finished
        // presentation, and the pinch scan asks now rather than on a
        // timer that could land mid-swipe.
        mirror.presentationSettled(in: view.window)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Off the glass, the pending picture hide has nothing
        // left to hide under: retire it whole, or the display
        // link's target keeps this cover alive counting frames
        // for a landing that already left.
        snapshotHideGeneration += 1
        cancelSnapshotHide()
        // The card gate's dismissal, reported here by
        // identity: gone means being dismissed or no
        // presenter left -- a cover merely covered by
        // another presentation reports nothing.
        if isCardGateCover, !dismissalReported,
           isBeingDismissed || coverAncestor.isBeingDismissed
            || coverAncestor.presentingViewController == nil {
            LCZoomCoverState.shared.noteCardGateDismissed(
                controller: self, generation: coverGeneration)
        }
    }

    /// The window finished the open itself (its timeout found the cover up
    /// and only the appearance report missing): the edges must not stay
    /// gated for a `viewDidAppear` that is never coming. No `onPresented`
    /// here — the caller is that report's own work.
    @objc func notePresentationSettled() {
        didPresent = true
        // Install first, for the same reason viewDidAppear does: this
        // report exists for the cover whose appearance never landed,
        // which is exactly the one whose mirror may never have been
        // installed in a window at all.
        if let window = viewIfLoaded?.window {
            installMirror(in: window, from: "notePresentationSettled")
        }
        mirror.presentationSettled(in: viewIfLoaded?.window)
    }

    // MARK: - How a close gesture settled

    /// The finger is gone; the system now either finishes shrinking into the
    /// icon or springs back. Its transition coordinator knows which, so ask it
    /// instead of guessing a duration (a fixed half second restored the live
    /// window over a slow spring, and left a fast one showing a still picture
    /// that took no touches). Read at the gesture's began and
    /// again at its ended, never polled.
    /// This controller is the SwiftUI cover's child, so the dismissal and
    /// its coordinator live on an ancestor, not here.
    private var coverAncestor: UIViewController {
        var current: UIViewController = self
        while let parent = current.parent { current = parent }
        return current
    }

    /// This swipe is closing, said once and remembered, so the
    /// teardown that follows closes instead of springing back.
    /// Nothing is done to the guest's scene here: the inactive
    /// pause stands as it is, the live layer shrinks whole, and
    /// cleanup takes the background hold and tells the guest to
    /// truly pause. (Upgrading the pause in place at this
    /// commit, and swallowing activations under it, is what
    /// left the next tap crashing -- that chain is gone.)
    private func noteCommittedToClose() {
        interactionCommittedToClose = true
    }

    /// At began, one runloop on, once: whether the system
    /// took this gesture. What this read misses, the
    /// ended's synchronous re-read catches.
    private func watchForSystemDismissal() {
        systemTookGesture = false
        dismissalCompletionRegistered = false
        gestureWatchToken += 1
        let token = gestureWatchToken
        DispatchQueue.main.async { [weak self] in
            guard let self, token == self.gestureWatchToken,
                  self.interactionUnsettled, !self.switcherTeardownPending
            else { return }
            // Dismissing in so many words at this read: a
            // lone coordinator this early can be the
            // entrance's own.
            _ = self.readSystemDismissal(requireDismissing: true)
        }
    }

    /// The system's dismissal, read once; its completion
    /// registered first time seen -- cancelled is a rebound
    /// standing, at every depth.
    @discardableResult
    private func readSystemDismissal(requireDismissing: Bool) -> Bool {
        let coordinator = coverAncestor.transitionCoordinator ?? transitionCoordinator
        let dismissing = coverAncestor.isBeingDismissed || isBeingDismissed
        guard coordinator != nil || dismissing,
              !requireDismissing || dismissing else { return false }
        if !systemTookGesture {
            systemTookGesture = true
            LCNavLog("[LCNav] edge-outcome: system took it; its answer stands")
        }
        if let coordinator, !dismissalCompletionRegistered {
            dismissalCompletionRegistered = true
            let generation = interactionGeneration
            let registered = coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self, generation == self.interactionGeneration else {
                    LCEdgeFlashLog.log("stale coordinator completion ignored gen=\(generation)")
                    return
                }
                LCEdgeFlashLog.log("coordinator finished cancelled=\(context.isCancelled) outcome=\(self.releaseOutcome.map { String(describing: $0) } ?? "none")")
                if context.isCancelled {
                    self.settleInteraction(closed: false, generation: generation)
                }
            }
            // No transition in flight to register against: the
            // coordinator outlived its animation, its completion
            // will never be called, and waiting on it left the
            // gesture unsettled for good. Nothing being
            // dismissed beside it is the rebound already landed.
            if !registered, releaseOutcome != nil,
               !coverAncestor.isBeingDismissed, !isBeingDismissed {
                LCEdgeFlashLog.log("coordinator already finished at registration; fallback settle")
                settleInteraction(closed: false)
            }
        }
        return true
    }

    private func interactionEnded(outcome: HomeEdgeReleaseOutcome, velocity: CGFloat) {
        // As in `edgeTouchAbandoned`: an ordinary release --
        // home, or a spring-back after a pause taken back --
        // spends this touch's held rect whole. A cards commit
        // never reaches here with one standing (it is consumed
        // where the cards rise), so clearing unconditionally
        // can only retire a stale one.
        lastHeldRect = nil
        guard interactionUnsettled, !switcherTeardownPending else { return }
        // The driver's decision, never re-judged here. This used
        // to re-derive "meant to close" from a progress number
        // and then force every such swipe home at a deadline,
        // so a short fast swipe the system had already sprung
        // back whole -- app back on the glass, rebound plainly
        // finished -- shrank into the icon a beat later
        // (reported on device 2026-12-20). A rebound is
        // terminal now: only a deep travel is ever forced.
        _ = velocity
        releaseOutcome = outcome
        let meantToClose = outcome != .springBack
        LCEdgeFlashLog.log("release outcome=\(outcome) systemTook=\(systemTookGesture) coordinator=\((coverAncestor.transitionCoordinator ?? transitionCoordinator) != nil) dismissing=\(coverAncestor.isBeingDismissed || isBeingDismissed)")
        // Said before the decision below, not after it: the driver's
        // commit already said this for an ordinary swipe, and this
        // covers a release that reached the line any other way.
        // The fallback closes under the same hold, never a resumed
        // guest. A spring-back says nothing and keeps its resume.
        if meantToClose { noteCommittedToClose() }
        // The decision, synchronously, on what the began's
        // one read found and one re-read here: the
        // coordinator for a dismissal the system took may
        // only stand by the release (or may already be gone
        // behind a fast rebound the began's read caught --
        // `systemTookGesture` is that catch, kept). Once a
        // dismissal has EVER been seen the system owns the
        // answer whole: cancelled = rebound stands, at every
        // depth, and no deadline here may close it. The code
        // close below is only for a gesture the system
        // provably never took in either read.
        if systemTookGesture || readSystemDismissal(requireDismissing: false) {
            // The system took it and already gave it back: a
            // spring-back whose appearance landed before this
            // ended (the picture back under a finger still
            // down, then lifted) has no coordinator, no
            // dismissal and no further appearance coming --
            // waiting here left the gesture unsettled, the
            // guest paused and every later edge swipe refused
            // at intent. A close outcome still waits: its
            // dismissal may only be starting.
            if !meantToClose,
               coverAncestor.transitionCoordinator == nil,
               transitionCoordinator == nil,
               !coverAncestor.isBeingDismissed, !isBeingDismissed,
               view.window != nil {
                LCEdgeFlashLog.log("spring-back already landed at ended; settle")
                settleInteraction(closed: false)
            }
            return
        }
        if view.window == nil { return }
        if meantToClose {
            LCNavLog("[LCNav] edge-outcome: no coordinator at began or ended; closing by code (outcome=%@)",
                     String(describing: outcome))
            interactionUnsettled = false
            interactionArmed = false
            interactionCommittedToClose = false
            releaseOutcome = nil
            systemTookGesture = false
            if !LCZoomCoverState.shared.dismiss(self, animated: true) {
                onInteractionCancelled?()
                flushSettledReportIfNeeded()
            }
            return
        }
        settleInteraction(closed: false)
    }

    private func settleInteraction(closed: Bool, generation: Int? = nil) {
        if let generation, generation != interactionGeneration { return }
        guard interactionUnsettled, !switcherTeardownPending else { return }
        LCEdgeFlashLog.log("settle closed=\(closed) outcome=\(releaseOutcome.map { String(describing: $0) } ?? "none")")
        // A flick cleared the zoom blur on its way home and then
        // rebounded: the cover stands, so its ground does too.
        if !closed, let outcome = releaseOutcome, outcome != .springBack {
            HomeWallpaperLayer.restoreDesktopBlurForCover()
        }
        interactionUnsettled = false
        interactionArmed = false
        interactionCommittedToClose = false
        releaseOutcome = nil
        systemTookGesture = false
        if !closed {
            // The rebound stands whole; its edge is
            // re-armed and self-checked here, at the
            // settle, so the next swipe is never answered
            // by a flag standing over a dead attach.
            mirror.rearmAfterRebound(in: viewIfLoaded?.window)
            onInteractionCancelled?()
            // After the restore, and reading the entrance
            // flag before it is cleared: an entrance that
            // landed under this gesture owes its settled
            // report here whichever door reported it.
            flushSettledReportIfNeeded()
        }
        gestureBeganDuringEntrance = false
    }

    /// The entrance landed under a gesture that has now sprung back:
    /// the settled report it deferred, over the finished hierarchy
    /// the cancel just restored (the window's deferred finish may
    /// already have run it through `notePresentationSettled`; running
    /// it again is a cached scan and a guarded attempt).
    private func flushSettledReportIfNeeded() {
        guard settledReportPending || gestureBeganDuringEntrance else { return }
        settledReportPending = false
        gestureBeganDuringEntrance = false
        mirror.presentationSettled(in: viewIfLoaded?.window)
    }

    /// Closes the same way: clearing the SwiftUI cover item shrinks this
    /// picture back into the real icon. Dismissal by code reports through
    /// `completion` alone, run by the cover's onDismiss; `onDismissed` is
    /// the user's hand, and firing both ran the window's teardown twice.
    @objc(dismissZoomAnimated:completion:)
    func dismissZoom(animated: Bool, completion: (() -> Void)?) {
        LCNavLog("[LCNav] cover dismissal start animated=%@ id=%@",
                 animated ? "yes" : "no", zoomSourceID ?? "nil")
        cancelSnapshotHide()
        guard !isDismissing else {
            completion?()
            return
        }
        isDismissing = true
        interactionUnsettled = false
        interactionArmed = false
        interactionCommittedToClose = false
        releaseOutcome = nil
        onDismissed = nil
        mirror.remove()
        pendingDismissCompletion = completion
        if !LCZoomCoverState.shared.dismiss(self, animated: animated) {
            // No cover up for this controller (it never landed, or SwiftUI
            // already took it down): nothing to wait for, and
            // no onDismiss is coming to give the icon back.
            LCZoomHiddenIconState.shared.clear(itemID: zoomSourceID)
            let done = pendingDismissCompletion
            pendingDismissCompletion = nil
            dismissalReported = true
            done?()
        } else if !animated {
            // An unanimated cover removal may not call onDismiss at all;
            // if it does, coverDidDismiss finds nothing left to run.
            DispatchQueue.main.async { [weak self] in
                guard let self, let done = self.pendingDismissCompletion else { return }
                self.pendingDismissCompletion = nil
                self.dismissalReported = true
                LCZoomHiddenIconState.shared.clear(itemID: self.zoomSourceID)
                done()
            }
        }
    }

    /// The SwiftUI cover is fully gone, whichever way it went. Exactly one
    /// report runs: a code dismissal's completion, or the user's hand.
    func coverDidDismiss() {
        cancelSnapshotHide()
        dismissalReported = true
        interactionUnsettled = false
        interactionArmed = false
        interactionCommittedToClose = false
        releaseOutcome = nil
        mirror.remove()
        if let done = pendingDismissCompletion {
            pendingDismissCompletion = nil
            onDismissed = nil
            done()
            return
        }
        let handler = onDismissed
        onDismissed = nil
        handler?()
    }
}
