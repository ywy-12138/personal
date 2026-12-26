//
//  LCZoomSnapshotViewController.swift
//  LiveContainerSwiftUI
//
//  A still picture, presented and dismissed by the system's own zoom
//  transition — the same one the Settings and app-source pages use.
//
//  An app window here shows a guest process's remote rendering layer, and the
//  system will not put a foreign layer into its transition: it plays the zoom
//  on plain views only. iOS itself solves this the same way — what zooms out of
//  the icon on the Home Screen is the app's snapshot, not the running app. So
//  this controller carries a snapshot of the window, the system animates it from
//  the icon and back into it, and the live window is only shown once the
//  entrance has finished (and its scene hidden again the moment a close gesture
//  begins, revealing a picture taken that same instant).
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

/// The one guest-app cover, as SwiftUI state — the single truth for whether
/// a guest is presented. This is the refactor that matters: the guest now
/// goes through the very same SwiftUI presentation as Settings and an app's
/// settings (`fullScreenCover` + `navigationTransition(.zoom(sourceID:))`
/// in HomeScreenPresentation), whose source is the real desktop icon marked
/// `matchedTransitionSource`. The old UIKit `preferredTransition = .zoom`
/// could only be handed a transparent stand-in view at the icon's frame, so
/// the system hid the stand-in and the real icon stayed sitting on the
/// desktop while its app grew — seen on device, and hiding the icon by hand
/// never landed on the right frame. SwiftUI's zoom owns the icon itself:
/// it hides it, grows the cover out of it, and lands back on it, exactly as
/// App Settings does on device.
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
    }
    @Published var cover: Cover? {
        didSet {
            // Whoever leaves queues for onDismiss, in leaving order —
            // code clearing the item and SwiftUI clearing it for the
            // system's own dismissal both pass through here.
            if let old = oldValue, cover?.controller !== old.controller,
               !awaitingDismiss.contains(where: { $0 === old.controller }) {
                awaitingDismiss.append(old.controller)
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
    private var awaitingDismiss: [LCZoomSnapshotViewController] = []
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
    @objc var isCoverUp: Bool { cover != nil }

    /// Puts the cover up. Refuses when one is already up — one guest cover
    /// exists at a time, and a second would tear the first's window down.
    @objc(presentController:sourceID:animated:)
    func present(_ controller: LCZoomSnapshotViewController, sourceID: String, animated: Bool) -> Bool {
        guard cover == nil else { return false }
        // An unanimated removal may never call onDismiss at all; its
        // controller was settled by the fallback in `dismissZoom`, and
        // leaving it at the head of the queue would let it swallow the
        // next cover's onDismiss. Settled entries go when a new cover
        // rises — if that missing onDismiss does land late after all,
        // the new cover is still up and not in the queue, so the claim
        // finds nothing and touches nothing.
        awaitingDismiss.removeAll { $0.dismissalReported }
        // Before the cover state, while the desktop is still
        // on the glass (HomeWallpaperLayer.prepareDesktopBlurForCover).
        HomeWallpaperLayer.prepareDesktopBlurForCover()
        if animated {
            cover = Cover(sourceID: sourceID, controller: controller)
        } else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { cover = Cover(sourceID: sourceID, controller: controller) }
        }
        return true
    }
    /// Takes this controller's cover down. The cover's `onDismiss` is what
    /// reports it gone, whichever way it went — code, edge swipe, or the
    /// system's own dismissal — so teardown runs exactly once.
    func dismiss(_ controller: LCZoomSnapshotViewController, animated: Bool) -> Bool {
        guard cover?.controller === controller else { return false }
        if animated {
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
        guard !awaitingDismiss.isEmpty else { return }
        awaitingDismiss.removeFirst().coverDidDismiss()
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
    /// The adopted window's frame while it shrinks inside this
    /// cover to a small window or a half. Null at every other
    /// time, when the window fills the cover. Layout must
    /// honour it: forcing every child to the cover bounds on
    /// every layout pass reset the shrink animation's frame
    /// to full screen inside its own layoutIfNeeded, so the
    /// green dot landed full-size with isMaximized already
    /// false (run #146 log: shrink-in-cover landed frame
    /// {{0,0},{402,874}}).
    @objc var childFrameOverride: CGRect = .null
    /// The entrance has landed once; later appearances are a close gesture
    /// springing back.
    private var didPresent = false
    /// A code dismissal's completion, run by the cover's onDismiss.
    private var pendingDismissCompletion: (() -> Void)?

    /// This controller's one dismissal report has run (the cover's
    /// onDismiss, or the unanimated fallback when none came). The cover
    /// state drops settled controllers from its onDismiss queue.
    private(set) var dismissalReported = false
    private let mirror = HomeNativeZoomMirror()
    private var isDismissing = false
    /// A close gesture ran and its outcome is not settled yet: the live window
    /// is hidden under this picture until the system either finishes or springs
    /// back, and exactly one of those must be reported.
    private var interactionUnsettled = false
    private var settlePoll: DispatchWorkItem?
    /// The standing close gesture began while the entrance was still
    /// growing. Its `viewDidAppear` is the entrance landing, not a
    /// spring-back, and must neither settle the gesture as cancelled
    /// nor show the live window under the finger.
    private var gestureBeganDuringEntrance = false
    /// The entrance landed under that gesture; the settled report
    /// (scans, strips-only edges) waits for the gesture to settle.
    private var settledReportPending = false
    /// The whole close swap — fresh picture standing, live scene
    /// and controls aside — already done at touch-down. The guest
    /// pause is NOT part of it: it rides the swipe's began
    /// (`onInteractionSwipeBegan`), so a finger that only taps the
    /// edge never pauses the video. Swap and pause used to be one
    /// call at touch-down, and every edge tap paused and resumed
    /// the guest for nothing.
    /// before the swipe began. This is the structural half of the
    /// first-swipe jump: Settings' began changes nothing in the
    /// hierarchy the system anchors its dismissal on, while the
    /// guest's used to hide the remote scene, the lights, the scrim
    /// and the stage siblings and clear the container in that very
    /// event, first swipe above all over a hierarchy adopted and
    /// unhidden seconds earlier. Pre-installing the picture hidden
    /// and flushing the transaction still left the hiding itself in
    /// began, and the jump stayed. Now began is as still as
    /// Settings': every change is a recognition gate and at least
    /// one ordinary commit behind it, and a finger that leaves
    /// without swiping puts the live window straight back.
    private var interactionArmed = false
    /// The standing gesture was let go past the commit line: it is
    /// closing, whatever the system makes of it. From the decision
    /// itself (the driver's commit, before the ended after it)
    /// until the gesture settles, no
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
    private var switcherSettlePoll: DispatchWorkItem?

    /// A close gesture has begun: capture the scene as it is right now, hand it
    /// to `updateSnapshot`, then hide the live scene (not the whole window —
    /// the strip carrying the gesture is in it, and hiding it would cancel the
    /// touch mid-swipe).
    @objc var onInteractionBegan: (() -> Void)?
    /// The swipe itself began (past the driver's gate), after the
    /// touch-down swap: the guest pause belongs here, never at
    /// touch-down, so an edge tap does not pause the video.
    @objc var onInteractionSwipeBegan: (() -> Void)?
    /// A finger landed on an edge strip, swipe or not: capture the close
    /// picture now, so a swipe's first moved frame does not pay for a
    /// synchronous remote-scene snapshot.
    @objc var onInteractionTouchBegan: (() -> Void)?
    /// That gesture ended without closing: the window must show itself again.
    @objc var onInteractionCancelled: (() -> Void)?
    /// The presentation is gone by the user's hand: the app is back home.
    @objc var onDismissed: (() -> Void)?
    /// Left-edge arbitration, asked synchronously in the strip's hit test: true
    /// unless the guest is confirmed able to go back.
    @objc var leftEdgeShouldClaim: (() -> Bool)?
    /// The SwiftUI cover's entrance finished: show the live window.
    @objc var onPresented: (() -> Void)?

    /// `initWithSnapshotView:` from Objective-C. No source view and no
    /// UIKit transition: SwiftUI's zoom, named by the real icon's item id
    /// in HomeScreenPresentation, is the whole animation.
    @objc init(withSnapshotView snapshotView: UIView?) {
        self.snapshot = snapshotView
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
            self.interactionUnsettled = true
            self.interactionCommittedToClose = false
            self.releaseOutcome = nil
            if !self.didPresent { self.gestureBeganDuringEntrance = true }
            // Normally armed whole at touch-down and this changes
            // nothing; only a began whose touch-down never armed
            // (no strip door, a scan-time touch) swaps here.
            if !self.interactionArmed {
                self.interactionArmed = true
                LCNavLog("[LCNav] guest swap armed late, in began")
                self.onInteractionBegan?()
            }
            self.onInteractionSwipeBegan?()
        }
        mirror.onEdgeInteractionEnded = { [weak self] outcome, velocity in
            self?.interactionEnded(outcome: outcome, velocity: velocity)
        }
        mirror.onEdgeInteractionCommitted = { [weak self] in
            self?.noteCommittedToClose()
        }
        mirror.onEdgeTouchBegan = { [weak self] in self?.edgeTouchBegan() }
        mirror.onEdgeTouchAbandoned = { [weak self] in self?.edgeTouchAbandoned() }
        mirror.onEdgeInteractionHeld = { [weak self] scale, velocity in
            self?.edgeInteractionHeld(driverScale: scale, peekVelocity: velocity) ?? false
        }
        mirror.onGuestPeekArmed = { [weak self] rect in
            self?.standGuestPeek(sourceRect: rect) ?? false
        }
        mirror.onEdgeHoldArmedMoved = { [weak self] _, rect in self?.noteHeldRect(rect) }
        mirror.onEdgeCrossPageClose = { [weak self] rect in self?.crossPageClose(from: rect) ?? false }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// A finger on an edge: the fresh picture, then the whole swap,
    /// now — see `interactionArmed`. The guest does not pause
    /// here; that is the swipe's began. Mid-entrance the picture
    /// on screen is the
    /// opening snapshot and the capture declines; the swap still
    /// marks the interaction in flight, so the entrance finish
    /// defers under the finger instead of showing the live scene.
    private func edgeTouchBegan() {
        dropReboundShield()
        guard !interactionArmed, !interactionUnsettled else { return }
        onInteractionTouchBegan?()
        interactionArmed = true
        LCNavLog("[LCNav] guest swap armed at touch-down entrance=%@",
                 didPresent ? "no" : "yes")
        onInteractionBegan?()
    }

    /// That finger left without swiping: the live window back,
    /// through the very cancel a spring-back runs (which also runs
    /// an entrance finish deferred under the finger).
    private func edgeTouchAbandoned() {
        guard interactionArmed, !interactionUnsettled else { return }
        interactionArmed = false
        LCNavLog("[LCNav] guest edge touch abandoned; live window restored")
        restoreUnderReboundShield()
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
    /// The front card's picture is a copy of this cover's own: the
    /// scene is hidden under it and cannot be pictured again, and
    /// the cover's picture itself is what the system is still
    /// springing back, so neither can be lent to a card. A copy of
    /// a snapshot view, taken in its own bounds — where the system
    /// has scaled this cover to does not enter into it.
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
        if let rect, rect.width > 8, rect.height > 8 { lastHeldRect = rect }
    }

    /// This cover's one child is the live window adopted into
    /// it; the presented window by name is the same window, for
    /// a cover whose adoption anything has since undone.
    private var decoratedWindow: DecoratedAppSceneViewController? {
        children.compactMap({ $0 as? DecoratedAppSceneViewController }).first
            ?? DecoratedAppSceneViewController.lc_zoomPresentedWindow()
    }

    /// A copy of this cover's own picture for the front card:
    /// the scene is hidden under it and cannot be pictured
    /// again, and the cover's picture itself is what the
    /// system is still springing back, so neither can be lent
    /// to a card. A copy of a snapshot view, taken in its own
    /// bounds -- where the system has scaled this cover to
    /// does not enter into it.
    private var cardPictureCopy: UIView? {
        let picture = snapshot?.snapshotView(afterScreenUpdates: false)
        return (picture?.bounds.width ?? 0) >= 8
            && (picture?.bounds.height ?? 0) >= 8 ? picture : nil
    }

    /// The pause just armed: stand this app's peek cards at
    /// the haptic, uncommitted, for the drag to scrub and an
    /// armed release to commit (`edgeInteractionHeld`). The
    /// front window, its picture and the rect the hand holds
    /// it at are named here, where they are known -- the
    /// desktop's peek door knew none of them and centred the
    /// newest card over a cover it never heard of. False,
    /// nothing stood, while a teardown is already pending,
    /// before the entrance lands, or with no window under
    /// the cover: the release then raises the stack plain.
    private func standGuestPeek(sourceRect: CGRect?) -> Bool {
        guard !switcherTeardownPending, didPresent,
              let decorated = decoratedWindow else {
            LCNavLog("[LCNav] guest peek refused: pending=%@ presented=%@ window=%@",
                     switcherTeardownPending ? "yes" : "no",
                     didPresent ? "yes" : "no",
                     decoratedWindow != nil ? "yes" : "no")
            return false
        }
        return HomeAppSwitcher.showGuestPeek(front: decorated,
                                             picture: cardPictureCopy,
                                             sourceRect: sourceRect)
    }

    private func edgeInteractionHeld(driverScale: CGFloat,
                                     peekVelocity: CGFloat) -> Bool {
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
        guard let decorated = decoratedWindow else {
            LCNavLog("[LCNav] guest hold refused: no window under the cover")
            return false
        }
        // Copied even where a peek stands carrying its own
        // copy: only a commit that lands says which picture
        // the card keeps, and a peek that somehow will not
        // commit falls through to the plain show below.
        let cardPicture = cardPictureCopy
        // This instant whole, cover mid-swipe and desktop around
        // it: static under the cards' blur, so the spring-back and
        // the teardown under them move nothing anybody can see.
        // No frozen backdrop: a window snapshot is the model
        // tree, the app full-screen, and it flashed exactly that
        // on device. The live desktop stands under the blur, and
        // the cover is hidden below in the cards' own transaction.
        let frozen: UIView? = nil
        // Where the picture stands at this pause: the driver's
        // own geometry from the last armed frame, whole. The
        // presentation layers answered the full screen and the
        // card shrank from full size — never asked.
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
        settlePoll?.cancel()
        settlePoll = nil
        // The peek this drag has been carrying since the haptic
        // commits from where the hand left it, at the hand's
        // own inward speed; only a pause with no peek standing
        // (refused at the haptic) raises the stack here, from
        // the held geometry, as before. Either way the
        // quarantine and the settle poll below run whole --
        // the cover is still standing under these cards.
        let peekCommitted = mirror.guestPeekUp
            && HomeAppSwitcher.commitPeek(velocity: peekVelocity)
        guard peekCommitted || HomeAppSwitcher.show(front: decorated, picture: cardPicture,
                                   frozenBackdrop: frozen, sourceRect: sourceRect) else {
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
        decorated.lc_holdGuestBackgroundForSwitcher()
        HomeAppSwitcher.quarantineCover(coverAncestor.viewIfLoaded)
        LCNavLog("[LCNav] guest hold: cards up peek=%@, picture=%@ cover quarantined; waiting for the spring-back to settle",
                 peekCommitted ? "committed" : "none",
                 cardPicture != nil ? "copied" : "MISSING")
        pollForSwitcherSettle(decorated: decorated,
                              deadline: Date().addingTimeInterval(0.9))
        return true
    }

    /// Home to a page this app's icon is not on: the picture
    /// shrinks to the middle of the glass, a third down, and
    /// fades (`HomeCrossPageClose`), never flown across to the
    /// other page. The pause's order whole — the still stood
    /// where the hand left it and the cover hidden in the same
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
              HomeCrossPageClose.isCrossPage(LCZoomCoverState.shared.cover?.sourceID),
              let picture = snapshot?.snapshotView(afterScreenUpdates: false),
              picture.bounds.width >= 8, picture.bounds.height >= 8,
              let decorated = children.compactMap({ $0 as? DecoratedAppSceneViewController }).first
                ?? DecoratedAppSceneViewController.lc_zoomPresentedWindow()
        else { return false }
        interactionCommittedToClose = true
        switcherTeardownPending = true
        settlePoll?.cancel()
        settlePoll = nil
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
        // While the guest's first frame is still coming, this is what fills the
        // screen — the same plain background an app shows while it launches,
        // never a black flash. A cold launch has no picture and shows this.
        view.backgroundColor = .systemBackground
        if let snapshot { install(snapshot) }
        let probe = WindowProbeView(frame: .zero)
        probe.isUserInteractionEnabled = false
        probe.onWindow = { [weak self] window in
            self?.installMirror(in: window, from: "didMoveToWindow")
        }
        view.addSubview(probe)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // The adopted live window fills the cover, whatever frame it had
        // on the stage or while the cover had no size yet — and so does the
        // picture under it, whose autoresizing alone leaves it at whatever
        // size it was captured or installed at when the cover had none yet.
        snapshot?.frame = view.bounds
        for child in children {
            child.view.frame = childFrameOverride.isNull ? view.bounds : childFrameOverride
        }
    }

    private func install(_ picture: UIView) {
        picture.frame = view.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picture.isUserInteractionEnabled = false
        picture.isHidden = false
        // At the very back, always: the live window is this controller's
        // child, above the picture, and a fresh capture taken as a close
        // gesture begins must not land over it — a cancelled gesture would
        // restore the window under a still picture that takes no touches.
        view.insertSubview(picture, at: 0)
    }

    /// Replaces the picture with a fresh capture, dropping the old one: one
    /// snapshot exists at a time, and it is of the screen being closed.
    @objc func updateSnapshot(_ picture: UIView?) {
        // A capture is only handed over when the picture is about to be
        // what the system animates, so it shows — including when the
        // capture failed and the last picture stands in.
        guard let picture, picture !== snapshot else {
            if let snapshot {
                if snapshot.superview == nil { install(snapshot) }
                snapshot.isHidden = false
            }
            return
        }
        snapshot?.removeFromSuperview()
        snapshot = picture
        if isViewLoaded { install(picture) }
    }

    /// A fresh capture put in place *before* it is needed — at
    /// touch-down — resident at the back under the live window,
    /// laid out now: no view is inserted or removed in the event
    /// the system anchors its dismissal on, and the picture's
    /// layer has been through an ordinary commit instead of a
    /// same-event flush.
    @objc func prepareSnapshot(_ picture: UIView?) {
        guard let picture else { return }
        if picture !== snapshot {
            snapshot?.removeFromSuperview()
            snapshot = picture
            if isViewLoaded { install(picture) }
        } else if isViewLoaded, picture.superview == nil {
            install(picture)
        }
        // Resident and visible, under the live window whose opaque
        // background covers it whole: a hidden picture had to be
        // unhidden in the swap, one more render-tree change around
        // the gesture; a standing one is simply revealed when the
        // scene steps aside, as Settings' content always stands.
        picture.isHidden = false
        if isViewLoaded { view.layoutIfNeeded() }
    }

    /// Kept for the window's restore path; the picture is never
    /// hidden any more (see `prepareSnapshot`).
    @objc func setSnapshotHidden(_ hidden: Bool) {
        // Deliberately never hidden any more (see `prepareSnapshot`):
        // the live window above it is opaque, so this costs one
        // covered layer and buys a hierarchy that does not change
        // shape between opening, touch-down and began. The call
        // stays so the window's restore path needs no special case.
        snapshot?.isHidden = false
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

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // The scan starts with the entrance, not after it, as the Settings
        // cover's host view does from `didMoveToWindow`: whenever in the
        // presentation the system installs its dismissal interaction, a
        // retry is already running. `viewDidAppear` asks again, and every
        // edge touch asks once more.
        if let window = view.window {
            installMirror(in: window, from: "viewWillAppear")
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Appearing again under the cards is the cancelled
        // dismissal springing back, and nothing here may answer
        // it: no settle, no live scene shown, no scans. The
        // switcher's poll and teardown own this cover now.
        if switcherTeardownPending {
            LCNavLog("[LCNav] guest cover reappeared under the cards; teardown owns it")
            return
        }
        // Appearing again after a close gesture is the system saying it sprang
        // back — the surest cancel signal there is. Unless the gesture
        // began during the entrance: this appearance is that entrance
        // landing under the finger, and settling it here would cancel
        // the very swipe that interrupted the opening.
        if interactionUnsettled, !gestureBeganDuringEntrance, view.window != nil {
            // A rebound is terminal at EVERY depth. abe78f2
            // exempted `deepClose` here and in the poll, and
            // "deep" is only 30% of the width (~120pt, scale
            // ~0.58) -- an ordinary not-very-far swipe -- so
            // the system sprang it back, this appearance was
            // waved through for the fallback, and 0.7s later
            // the unconditional close shrank the rebounded
            // app home. That is the whole bug, untouched by
            // that version for any swipe past 30%.
            LCNavLog("[LCNav] edge-outcome: cover reappeared, rebound terminal (outcome=%@)",
                     releaseOutcome.map { String(describing: $0) } ?? "none")
            settleInteraction(closed: false)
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
        if !didPresent {
            didPresent = true
            // The window defers its finish itself while a gesture is
            // in flight, so this never shows the live scene under a
            // finger still driving the picture.
            onPresented?()
        }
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
    /// that took no touches). Polling only backs the coordinator up, for a
    /// dismissal the system runs without one.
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
    /// pause stands as it is and cleanup takes the background
    /// hold the way it always did. (Upgrading the pause in place
    /// at this commit, and swallowing activations under it, is
    /// what left the next tap crashing -- that chain is gone.)
    private func noteCommittedToClose() {
        interactionCommittedToClose = true
    }

    private func interactionEnded(outcome: HomeEdgeReleaseOutcome, velocity: CGFloat) {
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
        LCNavLog("[LCNav] edge-outcome: release=%@ (system answer is final; no force-close behind a coordinator)",
                 String(describing: outcome))
        // Said before the beat below, not after it: the driver's
        // commit already said this for an ordinary swipe, and this
        // covers a release that reached the line any other way.
        // The fallback closes under the same hold, never a resumed
        // guest. A spring-back says nothing and keeps its resume.
        if meantToClose { noteCommittedToClose() }
        // A beat first: the recognizer's target action is not dispatched
        // synchronously inside `touchesEnded`, so the coordinator for a
        // dismissal the system really took may not exist on the very turn
        // the finger lifted. After it, exactly one of three things is true.
        // Look for the system's coordinator over the next
        // ~0.2s, not once at 0.15s: one late look could miss
        // a fast rebound whose coordinator had already gone
        // and misread it as "no system interaction", then
        // close it -- the same rebound-then-shrink by the
        // other door. Once a coordinator (or a dismissal in
        // flight) has EVER been seen, the system owns the
        // answer whole: cancelled = rebound stands, at every
        // depth, and no poll or deadline here may close it.
        // The code close below is only for a gesture the
        // system provably never took in any look.
        func look(_ attempt: Int) {
            DispatchQueue.main.asyncAfter(deadline: .now() + (attempt == 0 ? 0.03 : 0.06)) { [weak self] in
                guard let self, self.interactionUnsettled, !self.switcherTeardownPending else { return }
                if self.view.window == nil { return }
                let coordinator = self.coverAncestor.transitionCoordinator ?? self.transitionCoordinator
                if coordinator != nil || self.coverAncestor.isBeingDismissed || self.isBeingDismissed {
                    LCNavLog("[LCNav] edge-outcome: system took it (look %d); its answer stands", attempt)
                    coordinator?.animate(alongsideTransition: nil) { [weak self] context in
                        guard let self else { return }
                        LCNavLog("[LCNav] edge-outcome: system finished cancelled=%@",
                                 context.isCancelled ? "yes, rebound stands" : "no")
                        if context.isCancelled { self.settleInteraction(closed: false) }
                    }
                    self.pollForSettle(deadline: Date().addingTimeInterval(2.5))
                    return
                }
                if attempt < 3 { look(attempt + 1); return }
                if meantToClose {
                    LCNavLog("[LCNav] edge-outcome: no coordinator in any look; closing by code (outcome=%@)",
                             String(describing: outcome))
                    self.interactionUnsettled = false
                    self.interactionArmed = false
                    self.interactionCommittedToClose = false
                    self.releaseOutcome = nil
                    self.settlePoll?.cancel()
                    self.settlePoll = nil
                    if !LCZoomCoverState.shared.dismiss(self, animated: true) {
                        self.onInteractionCancelled?()
                        self.flushSettledReportIfNeeded()
                    }
                    return
                }
                self.settleInteraction(closed: false)
            }
        }
        look(0)
    }

    private func pollForSettle(deadline: Date) {
        settlePoll?.cancel()
        var work: DispatchWorkItem?
        work = DispatchWorkItem { [weak self] in
            guard let self, self.interactionUnsettled, !self.switcherTeardownPending else { return }
            if self.view.window == nil {
                return // Gone; the cover's onDismiss owns that report.
            }
            if !self.coverAncestor.isBeingDismissed, !self.isBeingDismissed,
               self.coverAncestor.transitionCoordinator == nil, self.transitionCoordinator == nil {
                self.settleInteraction(closed: false)
                return
            }
            if Date() < deadline {
                self.pollForSettle(deadline: deadline)
            } else {
                // The deadline is the deadline, `isBeingDismissed` or not:
                // a dismissal the system still claims to be running after
                // this long is one that is never going to report, and
                // gating on it left a still picture holding the screen
                // with the live window hidden under it. Still presented
                // (the nil-presenter case returned above), so the window
                // comes back; if the dismissal does land after all,
                // viewDidDisappear tears it down as usual.
                self.settleInteraction(closed: false)
            }
            _ = work
        }
        settlePoll = work
        if let work {
            // A beat first: the coordinator for the dismissal the gesture just
            // started may not exist on the very turn the finger lifted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }

    /// Run #61 frames, every rebound (6 of 6): the app back
    /// full-screen as this picture, then ONE pure-black frame
    /// (mean 0.9/255, status bar alive), then the live app.
    /// The remote scene, unhidden at the settle, publishes a
    /// black first frame and it stands ABOVE the picture, so
    /// the picture could not cover it. Now the picture the
    /// eye already has is brought to the front for the
    /// handoff, the live window restored under it, and the
    /// picture dissolved after a short grace -- the same
    /// still-over-live shape the card tap already uses. No
    /// new snapshot, no link: one delayed 0.12s fade, and a
    /// new touch takes it down at once. Touches pass through
    /// (the picture takes none), so the guest answers during
    /// the grace; only its first black frames are unseen.
    private var reboundShield: DispatchWorkItem?
    private func restoreUnderReboundShield() {
        reboundShield?.cancel(); reboundShield = nil
        guard isViewLoaded, let snapshot, snapshot.superview === view else {
            onInteractionCancelled?(); return
        }
        snapshot.alpha = 1
        snapshot.isHidden = false
        snapshot.frame = view.bounds
        view.bringSubviewToFront(snapshot)
        onInteractionCancelled?()
        // Adoption re-fronts the live window; the shield goes
        // back over it in the same breath, before any commit.
        view.bringSubviewToFront(snapshot)
        LCNavLog("[LCNav] rebound-shield: still over live scene, dissolve after grace")
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.snapshot === snapshot else { return }
            UIView.animate(withDuration: 0.12, delay: 0,
                           options: [.curveEaseInOut, .allowUserInteraction]) {
                snapshot.alpha = 0
            } completion: { [weak self] _ in
                guard let self, self.snapshot === snapshot else { return }
                snapshot.alpha = 1
                self.view.insertSubview(snapshot, at: 0)
            }
        }
        reboundShield = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }
    private func dropReboundShield() {
        reboundShield?.cancel(); reboundShield = nil
        if let snapshot { snapshot.layer.removeAllAnimations(); snapshot.alpha = 1 }
    }

    private func settleInteraction(closed: Bool) {
        guard interactionUnsettled, !switcherTeardownPending else { return }
        // A flick cleared the zoom blur on its way home and then
        // rebounded: the cover stands, so its ground does too.
        if !closed, let outcome = releaseOutcome, outcome != .springBack {
            HomeWallpaperLayer.restoreDesktopBlurForCover()
        }
        interactionUnsettled = false
        interactionArmed = false
        interactionCommittedToClose = false
        releaseOutcome = nil
        gestureBeganDuringEntrance = false
        settlePoll?.cancel()
        settlePoll = nil
        if !closed {
            restoreUnderReboundShield()
            flushSettledReportIfNeeded()
        }
    }

    /// The entrance landed under a gesture that has now sprung back:
    /// the settled report it deferred, over the finished hierarchy
    /// the cancel just restored (the window's deferred finish may
    /// already have run it through `notePresentationSettled`; running
    /// it again is a cached scan and a guarded attempt).
    private func flushSettledReportIfNeeded() {
        guard settledReportPending else { return }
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
        guard !isDismissing else {
            completion?()
            return
        }
        isDismissing = true
        interactionUnsettled = false
        interactionArmed = false
        interactionCommittedToClose = false
        releaseOutcome = nil
        settlePoll?.cancel()
        settlePoll = nil
        onDismissed = nil
        mirror.remove()
        pendingDismissCompletion = completion
        if !LCZoomCoverState.shared.dismiss(self, animated: animated) {
            // No cover up for this controller (it never landed, or SwiftUI
            // already took it down): nothing to wait for.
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
                done()
            }
        }
    }

    /// The SwiftUI cover is fully gone, whichever way it went. Exactly one
    /// report runs: a code dismissal's completion, or the user's hand.
    func coverDidDismiss() {
        dismissalReported = true
        interactionUnsettled = false
        interactionArmed = false
        interactionCommittedToClose = false
        releaseOutcome = nil
        settlePoll?.cancel()
        settlePoll = nil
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
