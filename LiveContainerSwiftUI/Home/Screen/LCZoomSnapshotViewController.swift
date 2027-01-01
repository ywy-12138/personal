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
//  a still is captured at the release decision, home or
//  cards, never during the follow, and never swapped in at
//  intent, which was the flash on sliding in and back out.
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
/// never landed on the right frame. SwiftUI's zoom grows the cover
/// out of the real icon and lands back on it, exactly as App
/// Settings does on device. The icon's hiding is the system's
/// whole, at every door: a card-raised cover arrives unanimated
/// under the grown card, and its dismissal still shrinks back
/// into the real icon through the same zoom, as it did before
/// any hand hiding was added.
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
            // The surface AddOns read: a guest cover up is
            // the desktop out of sight, exactly as a host
            // screen over it is, so overlays and timers
            // stand down under the guest. Down again, home
            // answers where the guest surface was the one
            // standing (a presented screen that changed
            // under the cover has already said its own).
            if cover != nil {
                LCUITweakHelper.setHostSurface(.guestCover)
            } else if LCUITweakHelper.hostSurface() == .guestCover {
                LCUITweakHelper.setHostSurface(.home)
            }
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
            // The bottom deferral's gate stands exactly
            // while a guest cover does (see
            // LCBottomSwipeDeferral): refreshed at this one
            // funnel every present and dismissal passes.
            LCBottomSwipeDeferral.refresh(reason: "cover")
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
    }
    @objc func sourceID(forBundleId bundleId: String?) -> String? {
        guard let bundleId else { return nil }
        let found = sourceByBundleId[bundleId]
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
        // A live swap excepted: its live window stands full
        // screen in the root the blur is placed over, so
        // raising the blur now would soften the running guest
        // itself for the runloops before adoption moves it
        // into the cover -- a step of blur over the picture
        // that never left the glass. Its blur rises at the
        // finish instead (`notePresentationSettled`), over
        // the root behind the settled cover, where it stands
        // for the dismissal exactly as an entrance's does.
        if !controller.entranceWasLiveSwap {
            HomeWallpaperLayer.prepareDesktopBlurForCover()
        }
        // Only the cards hide the bar: a card-raised cover
        // is a hidden-bar door by construction. A folder
        // icon's cover takes the bar exactly as a desktop
        // icon's does.
        controller.statusBarHiddenUntilSettled = cardGate
        controller.zoomSourceID = sourceID
        nextGeneration += 1
        let generation = nextGeneration
        controller.coverGeneration = generation
        controller.isCardGateCover = cardGate
        let landingCrossPage = HomeCrossPageClose.isCrossPage(sourceID)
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
    /// A dismissal settled by its own fallback (no onDismiss
    /// coming): its queue entry goes by identity now, not at
    /// the next present, so the dead cover and its picture
    /// are not retained until somebody opens another app.
    func forgetAwaitingDismiss(controller: LCZoomSnapshotViewController) {
        awaitingDismiss.removeAll { $0.controller === controller }
    }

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
        controller.coverDidDismiss()
        return true
    }
}

/// The experimental bottom swipe's system-gesture
/// deferral, declared at the one place UIKit actually
/// asks. The cover content's SwiftUI declaration was on a
/// controller UIKit never asks -- the presented hosting
/// controller answers for the cover, and the child
/// snapshot controller's own declaration was never read
/// either -- so the first bottom swipe stayed the
/// system's home gesture whole. This hooks the
/// UIViewController base getter itself, host process
/// only (guests never load it), narrowly gated on a
/// cached flag: the switch on, a guest cover up, the
/// cards not shown, no built-in cover over the guest.
/// Gate on, the answer is .bottom; gate off, the
/// original implementation answers untouched, so the
/// desktop, Settings and every other screen stand
/// exactly as they did before the experiment. The flag
/// is refreshed at its change points alone -- cover
/// present/dismiss, cards show/hide, a built-in cover
/// coming or going, the switch itself -- never per
/// frame, and each refresh asks the root and the
/// presented chain's top to re-ask. Installed once, on
/// the first refresh with the switch on; off, nothing
/// is hooked and nothing is asked.
enum LCBottomSwipeDeferral {
    private static var installed = false
    /// The cached gate the hooked getter reads. Written
    /// only by refresh and the spring-back reset.
    private(set) static var gateOn = false
    private static var queryCount = 0

    static func refresh(reason: String) {
        // Off and standing off: nothing installed, nothing
        // asked -- the experiment leaves no trace at all
        // until its switch is turned on. Turning it off
        // under a standing gate still passes here, gateOn
        // being on, and stands the gate down.
        guard LCBottomSwipeHome.isEnabled || gateOn else { return }
        installIfNeeded()
        let on = LCBottomSwipeHome.isEnabled
            && LCZoomCoverState.shared.isCoverUp
            && !HomeAppSwitcher.isShown
            && MultitaskDockManager.shared.presentedScreenCount == 0
        if on != gateOn {
            gateOn = on
            LCNavLog("[LCNav] bottom deferral gate=%@ reason=%@ queries=%d",
                     on ? "on" : "off", reason, queryCount)
        }
        askUpdate()
    }

    /// A bottom swipe sprang back: the deferral is one
    /// swipe deep, and the next swipe up would be the
    /// system's again. The gate toggles off and back on
    /// across a runloop turn, each with its update ask,
    /// so UIKit re-reads the declaration whole instead
    /// of holding the spent one. Only the bottom
    /// spring-back calls this; an edge rebound spends
    /// nothing. The re-on recomputes the gate, so a
    /// cover dismissed in between stays off.
    static func resetAfterBottomSpringBack() {
        guard gateOn else { return }
        gateOn = false
        LCNavLog("[LCNav] bottom deferral reset: gate off, re-asking")
        askUpdate()
        DispatchQueue.main.async {
            refresh(reason: "bottom-spring-back-reset")
        }
    }

    /// Asked of the root and the presented chain's top,
    /// the controllers UIKit may hold controlling; asking
    /// both is nothing, and no other door re-asks.
    private static func askUpdate() {
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows
            where window.windowLevel == .normal {
                guard let root = window.rootViewController else { continue }
                root.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                var top = root
                while let presented = top.presentedViewController {
                    top = presented
                }
                if top !== root {
                    top.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
                }
            }
        }
    }

    private static func installIfNeeded() {
        guard !installed else { return }
        installed = true
        guard let original = class_getInstanceMethod(
                UIViewController.self,
                #selector(getter: UIViewController.preferredScreenEdgesDeferringSystemGestures)),
              let hook = class_getInstanceMethod(
                UIViewController.self,
                #selector(UIViewController.lc_preferredScreenEdgesDeferringSystemGestures)),
              method_getImplementation(original) != method_getImplementation(hook)
        else {
            LCNavLog("[LCNav] bottom deferral hook: getter not found, not installed")
            return
        }
        method_exchangeImplementations(original, hook)
        LCNavLog("[LCNav] bottom deferral hook installed")
    }

    /// One getter query, counted and answered by the
    /// hook below; logged only with diagnostics on, so
    /// the standing state pays a counter increment.
    static func noteQuery() -> Bool {
        queryCount += 1
        if LCSharedUtils.diagnosticLogEnabled() {
            LCNavLog("[LCNav] bottom deferral query=%d answer=%@",
                     queryCount, gateOn ? "bottom" : "original")
        }
        return gateOn
    }
}

extension UIViewController {
    /// Exchanged with the base getter at install: gate
    /// on answers .bottom, gate off calls through to the
    /// original implementation this selector then holds.
    @objc func lc_preferredScreenEdgesDeferringSystemGestures() -> UIRectEdge {
        if LCBottomSwipeDeferral.noteQuery() {
            return .bottom
        }
        return lc_preferredScreenEdgesDeferringSystemGestures()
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
    /// The picture the system scales on the entrance. Exactly
    /// one at a time: the standing still from the last slow
    /// slide into the cards, or the guest's own launch
    /// picture, handed back on a reopen. A close captures
    /// nothing and swaps nothing in: the live window shrinks.
    private var snapshot: UIView?
    /// The entrance has landed once; later appearances are a close gesture
    /// springing back.
    private var didPresent = false
    /// The status bar style this cover declares from its
    /// first moment: the host's chosen appearance, preset
    /// at init. Without a declaration of its own, UIKit
    /// switched ownership to this cover the instant
    /// presentation began and showed the bar in the
    /// desktop's dark style, then flipped it when the
    /// cover's trait landed -- the flicker. The guest's
    /// own style has no channel here yet (logged at the
    /// present from its scene's clientSettings), so a
    /// guest interface wanting the opposite of the host's
    /// appearance still guesses wrong; that is the limit.
    private let targetStatusBarStyle: UIStatusBarStyle
    /// The cards had the bar hidden before the tap: keep it
    /// hidden until settled, then fade it in once, already
    /// in the target style. Every icon door -- desktop and
    /// folder alike -- leaves it standing and only the style
    /// travels, on the transition coordinator.
    var statusBarHiddenUntilSettled = false
    private var statusBarSettled = false

    override var preferredStatusBarStyle: UIStatusBarStyle {
        targetStatusBarStyle
    }
    override var prefersStatusBarHidden: Bool {
        statusBarHiddenUntilSettled && !statusBarSettled
    }
    override var preferredStatusBarUpdateAnimation: UIStatusBarAnimation {
        .fade
    }
    // No screen-edge deferral is declared here: this
    // controller is a child of the SwiftUI cover's hosting
    // controller, and UIKit asks the presented controller
    // without forwarding to the child, so a declaration
    // here was never read. The one declaration is the
    // gated base getter (`LCBottomSwipeDeferral`).
    /// The host's chosen appearance as a color scheme, for
    /// the SwiftUI cover content to declare beside this
    /// controller's own style, so the two never disagree.
    static var hostColorScheme: ColorScheme {
        let style = AppAppearance.saved.interfaceStyle
            ?? UITraitCollection.current.userInterfaceStyle
        return style == .dark ? .dark : .light
    }
    /// A code dismissal's completion, run by the cover's onDismiss.
    private var pendingDismissCompletion: (() -> Void)?

    /// This controller's one dismissal report has run (the cover's
    /// onDismiss, or the unanimated fallback when none came). The cover
    /// state drops settled controllers from its onDismiss queue.
    private(set) var dismissalReported = false
    /// The desktop icon this cover zooms from, named by
    /// `LCZoomCoverState.present`: the dismissal logs name
    /// it, so a landing read off the log says which icon
    /// the system zoom was shrinking into.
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
    /// The window the mirror was last installed against
    /// during the entrance: probe, willAppear and
    /// didAppear all ask, and the same window asked again
    /// before the entrance lands only re-runs the scan.
    private weak var mirrorInstalledWindow: UIWindow?
    /// The mirror's settled scan has run: the finish and
    /// a gesture's flush both report it, and the second
    /// report only re-scanned the same hierarchy.
    private var mirrorSettledReported = false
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
    /// entrance picture hidden over the live window -- done on
    /// the finger's plain intent to swipe
    /// (inboard travel past a tap's wander, the driver's
    /// `onTouchIntent`), before the swipe began. The live scene
    /// itself is never hidden and no still is swapped in: the
    /// system scales the remote layer standing in the cover, and
    /// a spring-back simply resumes it, so there is no
    /// still-to-live exchange at either end of the swipe to
    /// flash. The guest is told nothing under the finger: it
    /// keeps playing until a commit, and a spring-back has
    /// nothing to undo. Arming on intent, not at began, is the
    /// first-swipe-jump half that remains: Settings' began
    /// changes nothing in the hierarchy the system anchors its
    /// dismissal on, and the arming changes (hidden controls,
    /// hidden siblings) likewise all land a move event and an
    /// ordinary commit before began. A tap arms nothing and
    /// changes nothing on screen; a finger that armed and then
    /// leaves without beginning puts the controls back.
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
    /// The entrance picture has sunk to ground under the live
    /// window (see `hideSnapshotAfterLiveRestore`), which the
    /// window asks for only once the guest's real frame
    /// stands under it. No door may swap another picture over
    /// the live guest in its place. Cleared wherever a
    /// picture is installed to be looked at (an entrance, a
    /// dismissal shrink).
    @objc private(set) var snapshotIsGroundUnderLive = false
    /// The standing picture is the guest's own launch screen,
    /// not a still of it.
    @objc private(set) var snapshotIsLaunchScreen = false
    /// The entrance was a live swap: the live window never
    /// left the glass (green-dot maximize landing, promoted
    /// partner), so this cover carries no picture; its opaque
    /// systemBackground ground stands only until the cover
    /// reaches a window and adopts the live window over it,
    /// in that same breath. A still or a launch screen over
    /// a running guest for those runloops was the flash on
    /// maximizing again.
    @objc private(set) var entranceWasLiveSwap: Bool
    @objc var isSnapshotHidden: Bool { snapshot?.isHidden ?? true }
    /// The standing gesture was let go past the commit line: it is
    /// closing, whatever the system makes of it. From the decision
    /// itself (the driver's commit, before its synthetic drive
    /// home and the ended after it) until the gesture settles, no
    /// path here may read it as a spring-back — a `viewDidAppear`
    /// from a dismissal the system bounced used to settle it as
    /// cancelled whole, and the fallback then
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
    /// Which rim the released swipe came from, captured at
    /// the release beside the outcome: the driver's own
    /// startEdge may be cleared by UIKit's recognizer
    /// reset before the settle reads it, and the bottom
    /// spring-back's deferral reset keys on exactly this.
    private var releaseEdge: LCEdgeSide?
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
    /// began): the window arms -- controls and siblings aside --
    /// with the live scene left standing for the system to
    /// scale, and the guest told nothing.
    @objc var onInteractionBegan: (() -> Void)?
    /// That gesture ended without closing: the window must show itself again.
    @objc var onInteractionCancelled: (() -> Void)?
    /// The release committed to leaving: the window takes the
    /// minimize commit in that breath (still, word), while the
    /// shrink still scales the live window.
    @objc var onInteractionCommitted: (() -> Void)?
    /// This cover reached a window: the window adopts itself
    /// into the cover and unhides over the opaque ground,
    /// under the entrance picture, so the guest renders while
    /// the zoom grows.
    @objc var onCoverInWindow: (() -> Void)?
    /// The presentation is gone by the user's hand: the app is back home.
    @objc var onDismissed: (() -> Void)?
    /// Left-edge arbitration, asked synchronously in the strip's hit test: true
    /// unless the guest is confirmed able to go back.
    @objc var leftEdgeShouldClaim: (() -> Bool)?
    /// The SwiftUI cover's entrance finished: show the live window.
    @objc var onPresented: (() -> Void)?
    // No picture-hide report: the window sinks the entrance
    // picture itself once the guest's frame stands under it
    // (see `hideSnapshotAfterLiveRestore`), so its leaving
    // is not a visible step anybody needs telling about.

    @objc convenience init(withSnapshotView snapshotView: UIView?) {
        self.init(withSnapshotView: snapshotView, isLaunchScreen: false,
                  liveSwap: false)
    }

    /// `initWithSnapshotView:isLaunchScreen:` from Objective-C. No
    /// source view and no UIKit transition: SwiftUI's zoom, named
    /// by the real icon's item id in HomeScreenPresentation, is
    /// the whole animation. `isLaunchScreen` says the picture is
    /// the guest's own launch screen, standing in for a still
    /// that does not exist yet.
    @objc init(withSnapshotView snapshotView: UIView?, isLaunchScreen: Bool,
               liveSwap: Bool) {
        self.snapshot = snapshotView
        self.snapshotIsLaunchScreen = isLaunchScreen && snapshotView != nil
        self.entranceWasLiveSwap = liveSwap
        let hostStyle = AppAppearance.saved.interfaceStyle
            ?? UITraitCollection.current.userInterfaceStyle
        self.targetStatusBarStyle = hostStyle == .dark
            ? .lightContent : .darkContent
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = hostStyle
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
    /// `interactionArmed`. The guest is told nothing; its live
    /// layer is the picture the system scales. Mid-entrance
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
        // strips' gate frozen with it. The new touch is the
        // proof the old interaction
        // is over; settle it as the rebound it was, then arm
        // this one whole.
        if interactionUnsettled, releaseOutcome != nil,
           coverAncestor.transitionCoordinator == nil,
           transitionCoordinator == nil,
           !coverAncestor.isBeingDismissed, !isBeingDismissed {
            settleInteraction(closed: false)
        }
        guard !interactionArmed, !interactionUnsettled else { return }
        interactionArmed = true
        onInteractionBegan?()
    }

    /// That finger left without swiping. Armed on intent, the
    /// controls come back through the very cancel a
    /// spring-back runs (which also runs an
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
        // The commit first, whole: the hold captures the
        // one still the card then reads.
        // The card's copy then reads the standing tier;
        // nothing is pictured fresh a second time, and
        // nothing under the cards' quarantine pictures black
        // over it. No standing tier, the card stands plain.
        decorated.lc_minimizeGuestForSwitcher()
        let picture = decorated.lc_takeSwitcherPicture()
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
        if sourceRect == nil, let window = viewIfLoaded?.window {
            // No armed frame recorded (a pause committed through
            // a reset with no moved frame after it): the driver's
            // scale about the centre is at least the size the hand
            // held — never the full-screen model.
            let scale = min(max(driverScale, 0.15), 1)
            let size = CGSize(width: window.bounds.width * scale,
                              height: window.bounds.height * scale)
            sourceRect = CGRect(x: window.bounds.midX - size.width / 2,
                                y: window.bounds.midY - size.height / 2,
                                width: size.width, height: size.height)
        }
        // The guard before the cards, not after: putting a window
        // up can report appearances, and none of them may settle
        // this gesture while the switcher is rising.
        switcherTeardownPending = true
        guard HomeAppSwitcher.show(front: decorated, picture: cardPicture,
                                   sourceRect: sourceRect, edge: edge) else {
            switcherTeardownPending = false
            // The cards refused after the commit: the window
            // stands after all, so the leaving is taken back
            // whole -- video resumed.
            decorated.lc_clearGuestMinimizedForStaying()
            LCNavLog("[LCNav] guest hold refused: switcher would not show")
            return false
        }
        // The cover hidden in the same transaction the cards
        // appeared in — the front card stands exactly over the
        // held picture, so nothing moves on the glass — and the
        // system's spring-back, whenever the cancelled reaches
        // it, runs on a hidden view under the cards. The poll
        // below tears it down whole either way.
        // The commit already landed above, before the
        // cards rose: the guest stands minimized under the
        // card's still copy -- video paused, audio and the
        // process running on -- and the spring-back under
        // the cards is an appearance of an empty shell. A
        // small window never reaches this cover, so
        // nothing here can minimize one.
        HomeAppSwitcher.quarantineCover(coverAncestor.viewIfLoaded)
        pollForSwitcherSettle(decorated: decorated,
                              deadline: Date().addingTimeInterval(0.9))
        return true
    }

    /// Home to a page this app's icon is not on: the picture
    /// shrinks to the middle of the glass, a third down, and
    /// fades (`HomeCrossPageClose`), never flown across to the
    /// other page. The shrinking picture is a copy of the
    /// standing still from the last leaving, and with none
    /// standing this answers false and the system close runs
    /// exactly as accepted. The commit -- the one still at
    /// the release decision, minimized word --
    /// lands only once a picture stands to shrink, the cover
    /// hidden in the same transaction, the driver then
    /// cancelled at rest by its caller, the same settle poll
    /// taking the window home unanimated underneath (its
    /// `enableInteraction` is a no-op with no cards standing).
    /// False, nothing touched, whenever the icon is here or
    /// nobody can swear it is not or mid-entrance.
    private func crossPageClose(from rect: CGRect?) -> Bool {
        guard !switcherTeardownPending, didPresent,
              let rect, rect.width > 8, rect.height > 8,
              let window = viewIfLoaded?.window,
              LCZoomCoverState.shared.cover?.controller === self,
              LCZoomCoverState.shared.cover?.landingCrossPage == true,
              let decorated = children.compactMap({ $0 as? DecoratedAppSceneViewController }).first
                ?? DecoratedAppSceneViewController.lc_zoomPresentedWindow(),
              let picture = decorated.lc_takeSwitcherPicture(),
              picture.bounds.width >= 8, picture.bounds.height >= 8
        else { return false }
        decorated.lc_minimizeGuestHome()
        interactionCommittedToClose = true
        switcherTeardownPending = true
        coverAncestor.viewIfLoaded?.isHidden = true
        HomeCrossPageClose.animate(picture: picture, from: rect, in: window,
                                   hidingCover: coverAncestor.viewIfLoaded)
        pollForSwitcherSettle(decorated: decorated,
                              deadline: Date().addingTimeInterval(0.9))
        return true
    }

    /// The cancelled dismissal settling under the cards: the
    /// transition coordinator's completion is the spring-back
    /// landed, said by the system itself (the built-in cover's
    /// `armTeardown` shape); no coordinator and nothing being
    /// dismissed is no system interaction ever took the swipe,
    /// settled after one runloop recheck -- the cross-page
    /// door arms this before its caller cancels the driver, so
    /// a coordinator may only stand a breath later. One
    /// bounded deadline fallback covers a coordinator that
    /// never completes, so the cards must not stand shielded
    /// over a cover nobody can reach. This controller held
    /// whole until the teardown, a cycle the teardown breaks:
    /// a guest dying under the cards takes its cover down by
    /// another path, and a weak self gone with it would leave
    /// the cards shielded for good.
    private func pollForSwitcherSettle(decorated: DecoratedAppSceneViewController, deadline: Date) {
        switcherDecorated = decorated
        switcherSettlePoll?.cancel()
        func settle(_ why: String) {
            guard self.switcherTeardownPending,
                  self.switcherDecorated === decorated else { return }
            LCNavLog("[LCNav] guest hold settle: %@", why)
            self.tearDownUnderSwitcher(decorated: decorated)
        }
        var deadlineWork: DispatchWorkItem?
        deadlineWork = DispatchWorkItem {
            settle("deadline")
            _ = deadlineWork
        }
        switcherSettlePoll = deadlineWork
        if let deadlineWork {
            DispatchQueue.main.asyncAfter(
                deadline: .now() + max(deadline.timeIntervalSinceNow, 0),
                execute: deadlineWork)
        }
        func register(_ coordinator: UIViewControllerTransitionCoordinator) -> Bool {
            coordinator.animate(alongsideTransition: nil) { _ in
                if self.coverAncestor.isBeingDismissed || self.isBeingDismissed {
                    // A completion that was not the dismissal's
                    // own: one recheck, then the deadline above
                    // is the bound, as it always was.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                        if !self.coverAncestor.isBeingDismissed,
                           !self.isBeingDismissed {
                            settle("coordinator-recheck")
                        }
                    }
                } else {
                    settle("coordinator")
                }
            }
        }
        if let coordinator = coverAncestor.transitionCoordinator
            ?? transitionCoordinator, register(coordinator) {
            return
        }
        DispatchQueue.main.async {
            if let coordinator = self.coverAncestor.transitionCoordinator
                ?? self.transitionCoordinator, register(coordinator) {
                return
            }
            if !self.coverAncestor.isBeingDismissed, !self.isBeingDismissed {
                settle("no-coordinator")
            }
            // Being dismissed with no coordinator to ask: the
            // deadline fallback alone, bounded as before.
        }
    }

    /// Home, unanimated, under the cards — the window's own one
    /// way down (`lc_dismissZoomAnimated:NO goesHome:YES`, by its
    /// public name), so the guest is left minimized and
    /// running, the window back on the stage hidden, the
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
        // Entrance asks dedupe on the window: the probe
        // installs first in the ordinary open, and the
        // willAppear/didAppear asks behind it found the
        // same window and scanned again. After the
        // entrance lands an ask is a sheet returning over
        // this cover, and that scan is wanted.
        if !didPresent, mirrorInstalledWindow === window { return }
        mirrorInstalledWindow = window
        let presented = coverAncestor
        mirror.install(in: window, presentedController: presented)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The official ground, opaque systemBackground,
        // whatever stands over it: a cold launch's picture is
        // the guest's own launch screen, as iOS shows it;
        // where the guest declared none and no still exists,
        // this ground alone is what the zoom scales -- not a
        // launch picture of ours, never a clear frame the
        // desktop shows through, never black. A live swap
        // carries no picture and the same ground, covered in
        // the breath the cover reaches a window by the live
        // window adopted over it.
        view.backgroundColor = .systemBackground
        view.isOpaque = true
        if let snapshot { install(snapshot) }
        let probe = WindowProbeView(frame: .zero)
        probe.isUserInteractionEnabled = false
        probe.onWindow = { [weak self] window in
            guard let self else { return }
            // The mirror first, then the adoption: the live
            // window comes inside this cover and unhides over
            // the ground, under the entrance picture, so the
            // guest renders while the zoom grows. The finish
            // still waits for the presented report (appearance
            // or coordinator completion) for the picture sink
            // and the settled report; reaching a window is the
            // adoption's moment, not the landing's.
            self.installMirror(in: window, from: "didMoveToWindow")
            // The wallpaper/blur note from here, not
            // viewWillAppear: there the cover may not stand in
            // any window yet, its coordinator unresolvable, so
            // the alongside registration missed and the guest
            // opened with no wallpaper enlargement travelling
            // (built-in pages' probe sits inside the presented
            // hierarchy and never missed). In a window, the
            // presented chain answers in this same breath.
            if !self.didPresent, !self.interactionUnsettled {
                HomeWallpaperLayer.noteCoverTransition(
                    self.transitionCoordinator
                        ?? self.coverAncestor.transitionCoordinator,
                    cover: self)
            }
            self.onCoverInWindow?()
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
        // Order by entrance. Reopen/cold: over the live
        // window rendering under it -- the picture is the
        // screen the zoom grows, and the zoom finish sinks
        // it directly (`hideSnapshotAfterLiveRestore`). Live
        // swap: under it -- the entrance itself installs no
        // picture, so a picture standing here is a later
        // door's, and it waits under the live window. Either
        // way the picture takes no touches.
        snapshotIsGroundUnderLive = false
        if entranceWasLiveSwap {
            view.insertSubview(picture, at: 0)
        } else {
            view.addSubview(picture)
        }
    }

    /// The adopted live window under the entrance picture,
    /// over the opaque ground: it renders while the zoom
    /// grows, and the picture sinks once its frame stands.
    /// No picture standing (a live swap, a guest with no
    /// launch screen and no still): the live window stands
    /// over the ground whole, its first frame the screen
    /// the moment it arrives.
    @objc func keepLiveWindowUnderSnapshot(_ live: UIView) {
        guard isViewLoaded, live.superview === view else { return }
        // Reorder only where the standing order is wrong:
        // adoption already lands the live window in place,
        // and re-inserting it in that same transaction
        // reparented its layer for no change of place.
        if let snapshot, snapshot.superview === view, !snapshot.isHidden {
            let subviews = view.subviews
            if let liveIndex = subviews.firstIndex(of: live),
               let snapshotIndex = subviews.firstIndex(of: snapshot),
               liveIndex < snapshotIndex {
                return
            }
            view.insertSubview(live, belowSubview: snapshot)
        } else if view.subviews.last !== live {
            view.bringSubviewToFront(live)
        }
    }

    /// Replaces the entrance picture, dropping the old one: one
    /// snapshot exists at a time, and nil is no picture at all -- the
    /// old one leaves whole rather than standing in where no
    /// still and no launch picture of the guest's own stands,
    /// and the cover's systemBackground ground stands in
    /// its place (see `viewDidLoad`). Entrances only -- a
    /// leaving never swaps one in.
    @objc func updateSnapshot(_ picture: UIView?) {
        updateSnapshot(picture, isLaunchScreen: false)
    }

    @objc func updateSnapshot(_ picture: UIView?, isLaunchScreen: Bool) {
        guard let picture else {
            snapshot?.removeFromSuperview()
            snapshot = nil
            snapshotIsLaunchScreen = false
            snapshotIsGroundUnderLive = false
            // The ground never changes: opaque
            // systemBackground under picture, live window
            // and nothing alike, so no flip lands at a
            // landing or a dismissal.
            if isViewLoaded { view.backgroundColor = .systemBackground }
            return
        }
        if isViewLoaded { view.backgroundColor = .systemBackground }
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

    /// The picture out of the render tree, or back in it.
    /// Hidden at an edge swipe's intent -- before the system
    /// scales anything, so the live scene alone is the
    /// picture under the finger, with no stale ground
    /// showing through its transparent regions -- and after
    /// a plain edge tap at rest, for the same reason.
    /// `updateSnapshot` shows a picture again for an
    /// entrance.
    @objc func setSnapshotHidden(_ hidden: Bool) {
        if hidden {
            snapshot?.isHidden = true
        } else if let snapshot, isViewLoaded {
            install(snapshot)
        }
    }

    /// The zoom finish sinks the entrance picture directly
    /// (`lc_sinkCoverPictureAtZoomFinish`): no ack waited on,
    /// no frame probed. It sinks to ground under the live
    /// window and stays there until a door with a reason
    /// takes it -- an edge swipe's intent hides it, the
    /// cover going down takes it with it.
    @objc func hideSnapshotAfterLiveRestore() {
        guard let snapshot, !snapshot.isHidden, isViewLoaded,
              snapshot.superview === view else { return }
        // Under the live window, wherever the adoption or a
        // late install left the order: over it, the picture
        // would stand between the hand and the guest until
        // some door hid it, which is the wait this removes.
        view.insertSubview(snapshot, at: 0)
        // Sunk means out of the render tree whole: hidden,
        // not merely under the live window compositing a
        // full-screen bitmap nobody sees. A door that wants
        // it again installs it, which unhides.
        snapshot.isHidden = true
        snapshotIsGroundUnderLive = true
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

    /// The experimental bottom sensor, asked after
    /// `edgeSensorViews` (which is where it is made, switch
    /// permitting): nil where the switch is off, and the
    /// window then places nothing and stands as it always
    /// has. The window lays it along the bottom rim inside
    /// its own container, above the scene and below its
    /// chrome, exactly as it places the pair.
    @objc func bottomEdgeSensorView() -> UIView? {
        mirror.bottomSensorView()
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
        // The desktop blur/wallpaper note rides the window
        // probe above (didMoveToWindow), not this appearance:
        // here the cover may stand in no window yet. Not on a
        // spring-back's reappearance either -- the early
        // return above answers that, and the probe does not
        // refire while the cover stays in its window.
        // The coordinator's completion beside the appearance
        // report; a cancelled entrance reports nothing, and
        // a spring-back's answers to `didPresent` already true.
        if let coordinator = transitionCoordinator ?? coverAncestor.transitionCoordinator {
            // The style switch rides the transition itself,
            // so the bar travels with the zoom instead of
            // flipping at either end of it.
            coordinator.animate(alongsideTransition: { [weak self] _ in
                self?.setNeedsStatusBarAppearanceUpdate()
            }) { [weak self] context in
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
            if coordinator != nil {
                _ = readSystemDismissal(requireDismissing: false)
                return
            }
            if releaseOutcome != nil, !coverAncestor.isBeingDismissed, !isBeingDismissed {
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
        // The settled report is the finish's alone
        // (`notePresentationSettled`, reached through
        // `reportPresented` above or the coordinator's
        // completion): asking here too ran the same bind
        // and pinch scan a second time in the landing
        // breath. A reappearance after a sheet still gets
        // its scan from the install above.
        reportPresented()
        if interactionUnsettled, gestureBeganDuringEntrance {
            // No scans and no strips-only switch mid-gesture; the
            // settled report runs when the gesture settles.
            settledReportPending = true
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // Leaving for good, not covered by another presentation: the
        // wallpaper settles back on this dismissal's own progress,
        // with the picture shrinking into its icon, as a built-in
        // cover's does. A spring-back reverses it whole with the
        // transition, and the reappearance above answers nothing.
        guard isBeingDismissed || coverAncestor.isBeingDismissed else { return }
        HomeWallpaperLayer.noteCoverDismissal(
            transitionCoordinator ?? coverAncestor.transitionCoordinator,
            cover: self)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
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
        // The finish adopted the live window into this cover
        // before saying so, so a live swap's desktop blur
        // rises now -- over the root behind the settled
        // cover, never over the guest that stood in that
        // root until this breath (see LCZoomCoverState.present).
        // Standing from here, it is the ground an edge
        // dismissal reveals, as an entrance's blur is.
        if entranceWasLiveSwap {
            HomeWallpaperLayer.prepareDesktopBlurForCover()
        }
        // The cover stands settled full-screen: the desktop
        // blur behind it sleeps (effect nil) until an edge
        // swipe or a dismissal asks for the root back.
        HomeWallpaperLayer.sleepDesktopBlurForCover()
        // Settled: a hidden-bar door fades the bar in once,
        // here, already in the target style.
        if statusBarHiddenUntilSettled, !statusBarSettled {
            statusBarSettled = true
            UIView.animate(withDuration: 0.25) {
                self.setNeedsStatusBarAppearanceUpdate()
            }
        }
        // No install ask here: every finish door stands
        // over a cover already in a window, whose mirror
        // installed at `didMoveToWindow` (and asked again
        // at `viewDidAppear` where that landed) -- a third
        // ask in this breath only re-ran the same scan.
        // The settled bind/attempt below is this report's
        // own work, once -- a gesture flush behind this
        // report finds the flag and does not scan again.
        reportMirrorSettledOnce()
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
    /// The minimize commit lands in this breath -- word
    /// posted, the one still captured, video stopped in
    /// the guest
    /// -- while the live layer still shrinks whole; hiding
    /// the shell waits for cleanup. Once per gesture:
    /// a second commit word finds the first standing.
    private func noteCommittedToClose() {
        guard !interactionCommittedToClose else { return }
        interactionCommittedToClose = true
        onInteractionCommitted?()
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
                    return
                }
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
        releaseEdge = mirror.driver?.startEdge
        let meantToClose = outcome != .springBack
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
            // waiting here left the gesture unsettled and every
            // later edge swipe refused at intent. A close
            // outcome still waits: its
            // dismissal may only be starting.
            if !meantToClose,
               coverAncestor.transitionCoordinator == nil,
               transitionCoordinator == nil,
               !coverAncestor.isBeingDismissed, !isBeingDismissed,
               view.window != nil {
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
            // The cover stands full-screen again: the
            // desktop blur behind it goes back to sleep.
            HomeWallpaperLayer.sleepDesktopBlurForCover()
            // The rebound stands whole; its edge is
            // re-armed and self-checked here, at the
            // settle, so the next swipe is never answered
            // by a flag standing over a dead attach.
            mirror.rearmAfterRebound(in: viewIfLoaded?.window)
            // The deferral is one swipe deep: a bottom swipe
            // that sprang back spent it, and the next swipe
            // up would be the system's home gesture again
            // instead of this cover's. Reset here, at the
            // settle, where the cover stands whole -- the
            // gate toggled off and on with its update asks
            // (`LCBottomSwipeDeferral`), only where this
            // rebound came from the bottom rim; an edge
            // rebound spends nothing and resets nothing.
            if releaseEdge == .bottom
                || mirror.driver?.startEdge == .bottom {
                LCBottomSwipeDeferral.resetAfterBottomSpringBack()
            }
            releaseEdge = nil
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
    /// already have run it through `notePresentationSettled`; the
    /// once flag keeps the second report from scanning again).
    private func flushSettledReportIfNeeded() {
        guard settledReportPending || gestureBeganDuringEntrance else { return }
        settledReportPending = false
        gestureBeganDuringEntrance = false
        reportMirrorSettledOnce()
    }

    /// The mirror's settled scan, once per cover whichever
    /// door reports the landing first.
    private func reportMirrorSettledOnce() {
        guard !mirrorSettledReported else { return }
        mirrorSettledReported = true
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
        // The root shows round the shrinking picture again:
        // a desktop blur slept under this cover stands back
        // up before the shrink's first frame.
        HomeWallpaperLayer.warmDesktopBlur()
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
            // no onDismiss is coming to report it.
            let done = pendingDismissCompletion
            pendingDismissCompletion = nil
            dismissalReported = true
            LCZoomCoverState.shared.forgetAwaitingDismiss(controller: self)
            done?()
            dismantleAfterDismissal()
        } else if !animated {
            // An unanimated cover removal may not call onDismiss at all;
            // if it does, coverDidDismiss finds nothing left to run.
            DispatchQueue.main.async { [weak self] in
                guard let self, let done = self.pendingDismissCompletion else { return }
                self.pendingDismissCompletion = nil
                self.dismissalReported = true
                LCZoomCoverState.shared.forgetAwaitingDismiss(controller: self)
                done()
                self.dismantleAfterDismissal()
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
        mirror.remove()
        LCZoomCoverState.shared.forgetAwaitingDismiss(controller: self)
        if let done = pendingDismissCompletion {
            pendingDismissCompletion = nil
            onDismissed = nil
            done()
            dismantleAfterDismissal()
            return
        }
        let handler = onDismissed
        onDismissed = nil
        handler?()
        dismantleAfterDismissal()
    }

    /// The cover is gone by whichever door reported it: the
    /// full-screen picture leaves the hierarchy and every
    /// callback is let go in this breath, not retained by a
    /// queue entry or a stale closure until the next open.
    private func dismantleAfterDismissal() {
        snapshot?.removeFromSuperview()
        snapshot = nil
        snapshotIsLaunchScreen = false
        snapshotIsGroundUnderLive = false
        onInteractionBegan = nil
        onInteractionCancelled = nil
        onInteractionCommitted = nil
        onCoverInWindow = nil
        onDismissed = nil
        onPresented = nil
        onDismissalAttached = nil
        leftEdgeShouldClaim = nil
        mirrorInstalledWindow = nil
        switcherSettlePoll?.cancel()
        switcherSettlePoll = nil
        switcherDecorated = nil
    }
}
