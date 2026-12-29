//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import UIKit

/// 左右边缘滑动返回，驱动的是系统 zoom 全屏呈现自带的“捏合关闭”交互
/// （`_UITransformGestureRecognizer` / `_UIPinchDismissSubInteraction.handlePinch:`）。
/// 动画、缩小、跟手、松手落回图标全部由系统原生 zoom 转场完成；
/// 这里只负责把边缘单指滑动换算成捏合关闭连续的 scale / velocity / location 输入，
/// 不做任何 layer 位移、缩放补偿、镜像或自写动画。
@MainActor
final class HomeNativeZoomMirror {
    weak var installedWindow: UIWindow?
    /// The one driver, on the window, guest and Settings alike.
    var driver: EdgePinchDismissDriver?
    var strips: [LCEdgeSensorView] = []
    /// A close gesture has begun: whoever put a live view above the presented
    /// picture must step it aside now, or the system's scaling would be
    /// hidden under it. Nil for Settings/Sources, which have nothing above.
    var onEdgeInteractionBegan: (() -> Void)?
    /// That gesture let go, with how far it travelled (a share of the
    /// driver's span) and its release velocity, so the owner can tell a
    /// swipe that meant to close from one that sprang back — and close it
    /// itself, animated, if no system interaction ever took the gesture.
    var onEdgeInteractionEnded: ((HomeEdgeReleaseOutcome, CGFloat) -> Void)?
    /// The hand let go past the commit line: this swipe is closing,
    /// said the instant it is decided — before the synthetic drive
    /// home, before the gesture is ended to the system, and so well
    /// before `onEdgeInteractionEnded`, which a driven release only
    /// reports at the end of the drive. The guest's chance to put
    /// its pause beyond resuming while the picture is still under
    /// the driver's hand; a spring-back never fires it. Nil for
    /// Settings/Sources, which have no guest to pause.
    var onEdgeInteractionCommitted: (() -> Void)?
    /// A finger just landed on a strip, before any swipe: the owner's
    /// chance to capture the close picture now, so the synchronous
    /// snapshot of a remote scene is paid at touch-down instead of on
    /// the first moved frame the system is waiting on.
    var onEdgeTouchBegan: (() -> Void)?
    /// That finger has plainly started across, short of the
    /// swipe beginning: the owner's chance to arm its close
    /// swap on intent, so a tap on the rim arms nothing and
    /// flashes nothing (see the driver's `onTouchIntent`).
    var onEdgeTouchIntent: (() -> Void)?
    /// That finger left (or was abandoned) without the swipe ever
    /// beginning: whatever the owner armed on intent — the guest
    /// arms its whole picture swap there now — must be put back.
    /// A plain tap armed nothing and puts nothing back.
    var onEdgeTouchAbandoned: (() -> Void)?
    /// An edge swipe travelled well in and then held still — iOS's
    /// pause on the way home, the app switcher's in-app door, on
    /// EITHER edge now: the left at level 1 only (at level 2+ that
    /// edge was never claimed here at all — the guest's strip gate
    /// and Settings' pushed-navigation check both leave it to the
    /// back swipe), the right at any level, where a pause opens the
    /// cards and anything else — travelling on, letting go — is the
    /// accepted swipe home with its mathematics untouched. Answers
    /// whether the switcher really took the screen: true cancels
    /// this driver (the system springs the picture back underneath
    /// the cards, unseen, and no ended is ever reported for that
    /// finger), false unlocks it whole and the swipe goes on exactly
    /// as it was. Nil — an app's settings, an iPad screen — means
    /// the driver never dwells at all, which is what `holdSupported`
    /// carries into it: the driver's own `onHold` closure is always
    /// installed, so its presence says nothing.
    var onEdgeInteractionHeld: ((CGFloat, LCEdgeSide?) -> Bool)? {
        didSet { driver?.holdSupported = onEdgeInteractionHeld != nil }
    }
    /// The pause is armed and the hand moved (or it just armed):
    /// the owner's chance to record where the picture stands
    /// under the finger NOW, while the system still holds it
    /// there. Read at release instead, the presentation layers
    /// are already springing back — on device the picture was
    /// seen to grow nearly full-screen for four frames before
    /// the cards covered it, and the front card then started
    /// from that sprung geometry and shrank again: the
    /// enlarge-then-shrink jitter. The last moved frame's rect
    /// is the hand's, and only it may start the card.
    var onEdgeHoldArmedMoved: ((CGFloat, CGRect?) -> Void)?
    /// The hand committed home and the icon is plainly not on
    /// the page showing: the owner's chance to close the cover
    /// itself, from the geometry the hand left the picture at,
    /// instead of the system flying it to another page's icon
    /// (see `HomeCrossPageClose`). True cancels this driver at
    /// rest exactly as an accepted pause does — the owner has
    /// hidden the cover and stood its picture in the same
    /// transaction, and no ended is reported for that finger.
    /// False, or nil, is the ordinary system close whole.
    var onEdgeCrossPageClose: ((CGRect?) -> Bool)?
    /// This presentation's own dismissal interaction attached
    /// to the driver, said at the attach itself: a card gate
    /// whose settled report waits on that attach (never on a
    /// scan that merely ran) hears it here.
    var onDismissalAttached: (() -> Void)?
    /// Which presentation this mirror is serving, advanced
    /// at every reset for a new one: a completion or retry
    /// armed under an older generation may not settle or
    /// attach the presentation that replaced it.
    private(set) var presentationGeneration = 0
    /// The dismissal this mirror itself claimed, and the
    /// generation it claimed it under: identity unchanged
    /// across a rebound or a re-ask is this presentation's
    /// own interaction still, to be restored -- never
    /// marked spent or prepared away by the very door
    /// meant to re-arm it. Weak: the system owns it.
    weak var claimedPinch: UIGestureRecognizer?
    var claimedGeneration = -1
    /// Which cover this is, for the drive log: guest, settings,
    /// sources or appSettings, so one device log never has to guess.
    var diagnosticLabel = "settings" {
        didSet { driver?.diagnosticLabel = diagnosticLabel }
    }
    /// The system's zoom dismissal pans already bound to the
    /// driver with `require(toFail:)` (see `bindZoomEdgePans` /
    /// `bindNativeLeftEdgePans`): weak, and per mirror — one
    /// cover's pans die with its presentation and can never stand
    /// in for the next cover's. The same table is handed to the
    /// gesture delegate, whose simultaneous answer for a bound
    /// pan is always no.
    let boundSystemPans = NSHashTable<UIGestureRecognizer>.weakObjects()
    var didLogSettledRecognizers = false
    var didLogRefusedStalePinch = false
    /// Dismissal interactions no presentation may ever drive
    /// again, and the ones a standing presentation already
    /// owns: recognizer and target objects both, weak, and
    /// process-wide -- never per mirror. A guest cover and
    /// its mirror are born per presentation, so a spent mark
    /// kept on the old mirror died with it: the card-opened
    /// cover's fresh mirror scanned before its own dismissal
    /// stood, found the previous presentation's on the
    /// shared container (branch and window checks both pass
    /// a container ancestor), copied its targets, and the
    /// first edge swipe resumed that progress -- picture
    /// pushed to the corner in a few frames, saturated
    /// there, not following the hand. Identity is the one
    /// witness that cannot pass a spent interaction off as
    /// a fresh one, but only if the witness outlives the
    /// mirror that saw it spent. A dismissal is claimed
    /// where `attempt` joins it to a driver, and spent
    /// where that presentation is torn down -- reset for a
    /// new presentation or `remove`, never at the commit,
    /// hold or cross-page decision itself, where the claim
    /// below is what guards the interaction while it is
    /// still finishing -- so
    /// a cover still standing under the cards refuses its
    /// interaction to the next cover even before its own
    /// teardown has run, and a torn-down one refuses it
    /// for good. A spring-back spends nothing: that
    /// presentation is still the hand's to swipe again.
    /// Weak both: a deallocated interaction leaves no entry
    /// a fresh object at the same address could trip on.
    static let spentDismissals = NSHashTable<AnyObject>.weakObjects()
    static let claimedDismissals = NSHashTable<AnyObject>.weakObjects()

    /// This dismissal, recognizer and targets whole, is
    /// spent: no later presentation may copy it, however
    /// fresh its mirror is. Asked of the recognizer's own
    /// targets here, at the ending, because the driver
    /// names only the recognizer -- and a fresh recognizer
    /// feeding the spent interaction object is the same
    /// stale dismissal wearing a new name.
    static func markSpent(_ pinch: UIGestureRecognizer?) {
        guard let pinch else { return }
        spentDismissals.add(pinch)
        claimedDismissals.remove(pinch)
        for pair in SystemZoomDismissal.targets(of: pinch) {
            spentDismissals.add(pair.target)
            claimedDismissals.remove(pair.target)
        }
    }

    /// Whether this source is a dismissal some presentation
    /// already spent or still owns -- by recognizer or by
    /// any target it feeds. The one exception is this
    /// mirror's own standing claim, which `attempt` never
    /// asks about (`isInstalledFlag` answers first).
    static func isSpentOrClaimed(_ source: UIGestureRecognizer,
                                 pairs: [SystemZoomDismissal.TargetAction]) -> Bool {
        spentDismissals.contains(source) || claimedDismissals.contains(source)
            || pairs.contains {
                spentDismissals.contains($0.target)
                    || claimedDismissals.contains($0.target)
            }
    }

    /// Spent alone, without the claim: a standing
    /// presentation's own claim is the ordinary state, but
    /// its dismissal standing spent under it -- committed
    /// home, taken into the cards, then this same screen
    /// reopened from its card -- is a new presentation
    /// wearing the old one's installed flag.
    static func isSpent(_ pinch: UIGestureRecognizer?) -> Bool {
        guard let pinch else { return false }
        return spentDismissals.contains(pinch)
            || SystemZoomDismissal.targets(of: pinch).contains {
                spentDismissals.contains($0.target)
            }
    }

    /// The driver's dismissal is the one this mirror
    /// claimed for the presentation standing now, unspent
    /// and not consumed into the cards: restoring it is
    /// re-arming, never a new presentation's cleanup.
    var standsOnOwnClaim: Bool {
        guard let pinch = driver?.systemPinch,
              pinch === claimedPinch,
              claimedGeneration == presentationGeneration,
              driver?.holdConsumed != true,
              !Self.isSpent(pinch) else { return false }
        return true
    }

    /// Attached in so many words, for a settled report
    /// waiting on it: flag standing, driver on the
    /// window, targets joined, and the claimed dismissal
    /// itself standing in that window -- a nil-view
    /// source, or one detached under a standing flag,
    /// is not attached however the flag reads.
    var isDismissalAttached: Bool {
        guard isInstalledFlag, standsOnOwnClaim,
              let driver, let window = installedWindow,
              driver.view === window, driver.pinchTargetsInstalled,
              let pinch = driver.systemPinch,
              pinch.view?.window === window else { return false }
        return true
    }

    /// This presentation's own claim restored whole:
    /// driver back on the window (the touch-down door
    /// stands whether or not the dismissal does),
    /// coordinate view re-named, claim re-said. The
    /// installed flag answers only for a dismissal
    /// standing in the window; identity alone never
    /// settles a card gate.
    @discardableResult
    func restoreOwnClaim(in window: UIWindow) -> Bool {
        guard standsOnOwnClaim, let driver,
              let pinch = driver.systemPinch else { return false }
        installedWindow = window
        driver.driverWindow = window
        if driver.view !== window {
            driver.view?.removeGestureRecognizer(driver)
            window.addGestureRecognizer(driver)
        }
        driver.isTrackingEnabled = edgeInteractionEnabled
        driver.coordinateView = presentedController?.view ?? window
        Self.claimedDismissals.add(pinch)
        for pair in SystemZoomDismissal.targets(of: pinch) {
            Self.claimedDismissals.add(pair.target)
        }
        isInstalledFlag = driver.pinchTargetsInstalled
            && pinch.view?.window === window
        if isInstalledFlag { onDismissalAttached?() }
        return true
    }

    /// A built-in attach that found nothing leaves its
    /// driver on the window all the same: the driver is
    /// the touch-down door whose scan asks again at the
    /// finger, and a failed scan that took it off the
    /// window left no door for that ask to arrive by.
    func restoreBuiltInDriverForTouchDown(in window: UIWindow) {
        guard strips.isEmpty else { return }
        let gesture = driver ?? makeDriver(guest: false)
        gesture.driverWindow = window
        gesture.isTrackingEnabled = edgeInteractionEnabled
        gesture.coordinateView = presentedController?.view ?? window
        if gesture.view !== window {
            gesture.view?.removeGestureRecognizer(gesture)
            window.addGestureRecognizer(gesture)
        }
        driver = gesture
        installedWindow = window
    }

    /// The strips' tint off while the system scales the cover (they are
    /// inside it and would scale along as a visible band), back on when
    /// the live window returns. Colour only — the touch the strip owns
    /// is untouched.
    func setStripTintVisible(_ visible: Bool) {
        for strip in strips { strip.backgroundColor = visible ? LCEdgeSensorView.tint : .clear }
    }

    /// The presented view's recognizers and its ancestors' up to the
    /// window, one line: class, enabled, state, targets. Which of the
    /// system's dismissal gestures this system really installs — edge
    /// pan, pinch, and the content swipe that was never suppressed —
    /// is a private name away from guesswork, and a device log should
    /// say it outright instead of leaving the next round to infer it
    /// from a picture running to the top-left. Guest only, at settled
    /// and at the first touch, never per swipe.
    func logAncestorRecognizers(_ label: String) {
        guard !strips.isEmpty else { return }
        let entries = ancestorRecognizers().prefix(32).map { recognizer in
            let targets = SystemZoomDismissal.targets(of: recognizer)
                .map { "\(NSStringFromClass(type(of: $0.target))).\(NSStringFromSelector($0.action))" }
                .joined(separator: ",")
            return "\(NSStringFromClass(type(of: recognizer)))"
                + "[on=\(recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil")"
                + " enabled=\(recognizer.isEnabled) state=\(recognizer.state.rawValue)"
                + " targets=\(targets.isEmpty ? "none" : targets)]"
        }
        LCNavLog("[LCNav] recognizers %@ (%d): %@", label, entries.count, entries.joined(separator: " | "))
    }

    func ancestorRecognizers() -> [UIGestureRecognizer] {
        var result: [UIGestureRecognizer] = []
        var seen: Set<ObjectIdentifier> = []
        var view = presentedController?.viewIfLoaded
        while let current = view {
            for recognizer in current.gestureRecognizers ?? []
            where seen.insert(ObjectIdentifier(recognizer)).inserted {
                result.append(recognizer)
            }
            view = current.superview
        }
        return result
    }

    /// Our driver just began: who else is already driving? The
    /// delegate allows simultaneous recognition on purpose (refusing
    /// it would let a bystander cancel the edge swipe), so a system
    /// dismissal gesture left enabled can still take the same touch —
    /// this line names it if one did.
    func logRecognizersDrivingAlongside() {
        guard !strips.isEmpty else { return }
        let others = ancestorRecognizers().filter {
            !($0 is EdgePinchDismissDriver) && ($0.state == .began || $0.state == .changed)
        }
        LCNavLog("[LCNav] driver began, others driving: %@",
              others.isEmpty ? "none" : others.map {
                  "\(NSStringFromClass(type(of: $0))) state=\($0.state.rawValue)"
              }.joined(separator: " | "))
    }

    /// The guest cover's entrance is over, by whichever report landed:
    /// the edges come off their transition gate, the system's
    /// dismissal pans are bound to the driver now that its
    /// interaction is actually in the window, and the pinch scan
    /// asks again at the same moment instead of waiting for a
    /// timed retry — or worse, for a finger already mid-swipe.
    /// Guest only in practice; Settings never closes the gate and never
    /// calls this.
    func presentationSettled(in window: UIWindow?) {
        edgeInteractionEnabled = true
        presentationHasSettled = true
        entranceInProgress = false
        guard let window, !strips.isEmpty else { return }
        bindZoomEdgePans()
        attempt(in: window)
        if !isInstalledFlag, !didSettledAsyncRetry {
            // One more ask a runloop on, no ladder: the dismissal
            // interaction can land a beat after the settled report,
            // and the next signal after that is a finger. Once per
            // cover, however many times settled reports.
            didSettledAsyncRetry = true
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window, !self.isInstalledFlag else { return }
                self.bindZoomEdgePans()
                self.attempt(in: window)
            }
        }
        // Once per cover, after binding, so the line shows what
        // stands enabled over the finished hierarchy — settled can
        // report twice (the window's finish, then viewDidAppear).
        if !didLogSettledRecognizers {
            didLogSettledRecognizers = true
            logAncestorRecognizers("settled")
        }
    }
    /// The mirror installed on a window. The presented screen tears it down as
    /// it goes away so the single-finger edge driver can never linger on the
    /// Home Screen and keep driving the old pinch-dismiss interaction.
    static weak var active: HomeNativeZoomMirror?

    /// Only the disappearing screen's own mirror: `active` is
    /// whichever built-in screen installed last, and a stale
    /// screen's disappear (a kept hierarchy leaving after the
    /// next screen already stood) tore that screen's driver
    /// off the window whole -- its edges dead until some later
    /// install happened to remake them.
    static func tearDownActive(label: String? = nil,
                               controller: UIViewController? = nil) {
        if let label, active?.diagnosticLabel != label { return }
        // Same label is not same screen: the old Settings cover's
        // disappear arrives after the card-reopened Settings has
        // already installed its own mirror under the same label,
        // and tearing down by label alone removed the new
        // screen's driver from the window. Identity decides.
        if let controller, let active,
           active.presentedController !== controller { return }
        active?.remove()
    }
    weak var presentedController: UIViewController?
    var isInstalledFlag = false
    /// The install-time transition completion is armed once per
    /// presentation; install itself can be asked twice.
    var didArmTransitionCompletion = false
    /// The settled report's one async re-ask has been spent.
    var didSettledAsyncRetry = false
    /// An attempt found a finger already tracking and stood
    /// down; the touch's own end (or abandonment) asks again.
    var attemptDeferredUntilTouchEnds = false
    let gestureDelegate = EdgePinchGestureDelegate()
    /// The driver's tracking gate. It no longer closes for a guest
    /// entrance — the opening can be swiped back mid-animation, as
    /// Settings' can — and stays only as the one switch that could
    /// stop tracking whole.
    var edgeInteractionEnabled = true {
        didSet { driver?.isTrackingEnabled = edgeInteractionEnabled }
    }
    /// The entrance has landed (`presentationSettled`). Separate from
    /// the tracking gate above, which no longer closes for the
    /// entrance: what settled still gates is trusting scans — the
    /// pinch scan's loose passes — never the finger.
    var presentationHasSettled = false
    /// A guest cover is still growing out of its icon. The strips
    /// cannot take the touch then — they sit in the live window,
    /// hidden with it, inside a cover the system is still scaling,
    /// so the screen's edge is not where they are — so for the
    /// entrance alone the driver also takes a window-edge touch,
    /// the shape Settings has always used and the reason its opening
    /// can be swiped back mid-animation. Settled turns it off and
    /// the strips are the only door again, exactly as accepted.
    var entranceInProgress = false {
        didSet { driver?.acceptsWindowEdges = entranceInProgress }
    }

    /// Everything the first swipe would otherwise be the first to
    /// pay for, done with no finger anywhere: the system's pans
    /// bound to the driver, its pinch targets joined if they exist
    /// by now. Called by the cover a beat after the live window
    /// stands; settled and the first touch cover an interaction
    /// the system installs later than this.
    func prewarm(in window: UIWindow) {
        guard !strips.isEmpty else { return }
        // Binding is per-presentation (see `onBindSystemPans`):
        // prewarm, settled and install each re-walked every
        // ancestor's recognizers to re-find the pans already
        // bound, inside the entrance the hand is watching.
        if boundSystemPans.count == 0 { bindZoomEdgePans() }
        attempt(in: window)
    }

    /// The two edge sensors for a guest window, for the window to place inside
    /// its own container above the scene (left first). They claim touches
    /// only; the driver is made on the window at `install` and knows a strip
    /// touch by `touch.view`. A scene touch never reaches the host at all,
    /// but a touch a host strip has claimed is an ordinary host touch, and
    /// an ancestor's recognizer is offered it like any other.
    /// `leftGate` is asked synchronously in the left strip's hit test.
    func sensorViews(leftGate: @escaping () -> Bool) -> [UIView] {
        if strips.isEmpty {
            let left = LCEdgeSensorView(side: .left)
            left.shouldClaim = leftGate
            strips = [left, LCEdgeSensorView(side: .right)]
        } else {
            strips.first?.shouldClaim = leftGate
        }
        for strip in strips { strip.isUserInteractionEnabled = true }
        return strips
    }

    /// The guest's one window driver, made at `install` whether or not the
    /// system's pinch dismissal has been found yet: tracking the finger
    /// never waits for it, the targets join whenever a scan lands, and a
    /// swipe that still has no system interaction behind it closes the
    /// cover animated on release instead of doing nothing. Settings keeps
    /// its old shape — its driver is made in `attempt`, with the targets.
    func ensureWindowDriver(in window: UIWindow) {
        if let driver {
            // A driver whose pause became the cards, or one
            // still carrying targets this mirror no longer
            // stands installed behind, is the last
            // presentation's whole -- targets, sticky
            // consumption and held geometry included. Reusing
            // it as it stands is the card-opened app whose
            // first edge swipe resumed the old dismissal to
            // the corner instead of following the finger.
            // Prepared here, at the one door every guest
            // install and attempt passes, so no caller has
            // to remember a teardown that never came.
            // Identity unchanged is the exception whole:
            // this presentation's own claimed dismissal,
            // flag fallen under a rebound or a re-ask, is
            // restored -- driver, coordinate view and
            // claim -- never marked spent or prepared away
            // by its own re-arm.
            if standsOnOwnClaim {
                restoreOwnClaim(in: window)
                return
            }
            if driver.holdConsumed
                || (driver.pinchTargetsInstalled && !isInstalledFlag) {
                Self.markSpent(driver.systemPinch)
                claimedPinch = nil
                (driver.view ?? installedWindow)?.removeGestureRecognizer(driver)
                driver.prepareForNewPresentation()
                driver.isTrackingEnabled = edgeInteractionEnabled
                driver.holdSupported = onEdgeInteractionHeld != nil
                driver.diagnosticLabel = diagnosticLabel
                driver.acceptsWindowEdges = entranceInProgress
                boundSystemPans.removeAllObjects()
            }
            if driver.view === window { return }
            if driver.view == nil {
                // Prepared for this presentation by the reset
                // below and standing off-window since: the
                // same driver, residuals and the old
                // presentation's targets already cleared,
                // simply re-attached. A driver still on
                // another window is the case under this one.
                driver.driverWindow = window
                window.addGestureRecognizer(driver)
                return
            }
            // A driver from another window carries that presentation's
            // targets; it never moves house.
            driver.view?.removeGestureRecognizer(driver)
            self.driver = nil
            isInstalledFlag = false
        }
        let gesture = makeDriver(guest: true)
        gesture.driverWindow = window
        window.addGestureRecognizer(gesture)
        driver = gesture
    }

    func makeDriver(guest: Bool) -> EdgePinchDismissDriver {
        let gesture = EdgePinchDismissDriver(target: nil, action: nil)
        // Verbatim the accepted Settings shape, guest included: on the
        // window, touches not cancelled in the view, nothing delayed.
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        // Named, so the section-index arbitration and the device
        // log can name this one recognizer (see `AppsSectionIndexEdge`).
        gesture.name = AppsSectionIndexEdge.driverRecognizerName
        gestureDelegate.boundSystemPans = boundSystemPans
        gesture.delegate = gestureDelegate
        gesture.isTrackingEnabled = edgeInteractionEnabled
        gesture.diagnosticLabel = diagnosticLabel
        gesture.acceptsWindowEdges = entranceInProgress
        if guest {
            gesture.claimsOnlyStrips = true
            gesture.leftStrip = strips.first
            gesture.rightStrip = strips.last
        }
        gesture.onBegan = { [weak self] in
            // The diagnostic walk and its log-file write after this
            // event, never inside it: the began the system anchors
            // on must not wait on ivar reflection, first swipe above
            // all (a cold log file, cold caches). A runloop later a
            // second driver is still in began/changed if one exists.
            DispatchQueue.main.async { self?.logRecognizersDrivingAlongside() }
            self?.onEdgeInteractionBegan?()
        }
        gesture.onEnded = { [weak self] outcome, velocity in
            self?.onEdgeInteractionEnded?(outcome, velocity)
            self?.retryDeferredAttemptIfNeeded()
        }
        gesture.onCommitted = { [weak self] in
            // Committed home: this dismissal is finishing.
            // It is NOT spent at the decision -- the claim
            // taken at attach guards it whole while the
            // drive home and the teardown run, and only
            // that teardown (`remove`, or the reset that
            // replaces this presentation) marks it spent.
            // Spent at commit, a rebound the system then
            // handed back stood over a dismissal its own
            // mirror had already buried, and the next swipe
            // had nothing sound to drive.
            self?.onEdgeInteractionCommitted?()
        }
        gesture.onTouchBegan = { [weak self] window in
            // The surest scan there is: a finger is on the edge, the
            // presentation has long settled, and whatever dismissal
            // interaction the system was ever going to install is in the
            // window now. Every earlier signal can miss a late or
            // lazily installed interaction; this cannot.
            guard let self else { return }
            // Binding already ran (the driver puts it first, so no
            // system gesture can claim this touch while a snapshot is
            // being taken); the picture now, of the screen exactly as
            // the finger found it, then the pinch scan.
            self.onEdgeTouchBegan?()
            guard !self.isInstalledFlag else { return }
            self.attempt(in: window)
            if !self.isInstalledFlag {
                LCNavLog("[LCNav] edge touch: no system pinch dismissal found in window; release fallback armed")
            }
        }
        gesture.onTouchIntent = { [weak self] in self?.onEdgeTouchIntent?() }
        gesture.onTouchAbandoned = { [weak self] in
            self?.onEdgeTouchAbandoned?()
            self?.retryDeferredAttemptIfNeeded()
        }
        gesture.onHold = { [weak self] scale, edge in
            let took = self?.onEdgeInteractionHeld?(scale, edge) ?? false
            // The cards took the screen: this presentation
            // is torn down under them and its dismissal,
            // left mid-progress by the pause, stays claimed
            // from this breath -- before the teardown
            // poll, before any card can be tapped open
            // over it -- and is marked spent only by that
            // teardown or the reset that replaces it. A
            // refused hold claims nothing new; the swipe
            // is still this presentation's own.
            return took
        }
        gesture.onHoldArmedMoved = { [weak self] scale, rect in self?.onEdgeHoldArmedMoved?(scale, rect) }
        gesture.onCrossPageClose = { [weak self] rect in
            // As the commit: claimed through the close the
            // owner runs, spent at its teardown, never at
            // the decision.
            self?.onEdgeCrossPageClose?(rect) ?? false
        }
        gesture.holdSupported = onEdgeInteractionHeld != nil
        gesture.onBindSystemPans = { [weak self] window in
            guard let self else { return }
            if self.strips.isEmpty {
                // Built-in, asked at every left touch-down
                // for the guest's reason below: the bound
                // set's count is not this presentation's
                // identity, and a pan bound at install can
                // be the previous cover's. The finder is
                // ancestor-scoped now and skips every pan
                // already bound, so the re-ask costs the
                // chain's names and binds only a pan this
                // presentation has not dealt with yet.
                self.bindNativeLeftEdgePans(in: window)
            } else {
                // Guest: asked at every strip touch-down,
                // bound set or not. The set's count is not
                // this presentation's identity: pans bound
                // at install can be the previous cover's,
                // standing on the shared container before
                // this cover's own dismissal pans existed,
                // and a count guard then never bound the
                // fresh ones -- the system pan and the
                // driver driving the same swipe together,
                // the picture running to the corner ahead
                // of the hand. `bindZoomEdgePans` skips
                // every pan already bound whole, so the
                // re-ask costs the ancestor walk and the
                // unbound remainder's names, never a second
                // requirement on a known pan.
                self.bindZoomEdgePans()
            }
        }
        return gesture
    }

    /// A touch that deferred `attempt` has ended or been
    /// abandoned: ask again, a runloop on — the ended callback
    /// itself still stands inside the driver's tracking, and
    /// the owner's ended may tear this mirror down first, in
    /// which case `remove` has cleared the flag and the window
    /// and this asks nothing. A new finger already tracking by
    /// then simply defers again, on its own end.
    func retryDeferredAttemptIfNeeded() {
        guard attemptDeferredUntilTouchEnds else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.attemptDeferredUntilTouchEnds,
                  let window = self.installedWindow,
                  !self.isInstalledFlag else { return }
            self.attemptDeferredUntilTouchEnds = false
            self.attempt(in: window)
        }
    }

    /// A new presentation stands where the last one stood:
    /// the kept screen's graph -- this mirror and its driver
    /// with it -- is borrowed by cover after cover and card
    /// hosting after card hosting, and nothing in that
    /// borrowing promises a teardown between them. What the
    /// last presentation left is therefore cleared here, at
    /// the one signal that cannot be the same presentation
    /// asking again: a different presented controller. The
    /// driver is prepared, not discarded (`prepareForNewPresentation`
    /// clears the pause's sticky consumption, the dwell, the
    /// tracking and the old presentation's pinch targets
    /// whole) and stands off-window until `attempt` joins
    /// this presentation's dismissal to it; the bound pans,
    /// the settled/entrance flags and the one-shot retries
    /// reset with it, so this cover's scan, binding and
    /// settled log all run as a first cover's do. Without
    /// this, the early return below answered a card-opened
    /// Settings with the previous cover's driver whole --
    /// installed flag standing, dead pinch targets, a pause
    /// already consumed under the cards -- and its edges
    /// never swiped again.
    func resetForNewPresentation(previous: UIViewController,
                                 next: UIViewController) {
        presentationGeneration += 1
        let residuals = driver.map {
            "holdConsumed=\($0.holdConsumed) holdArmed=\($0.holdArmed) begun=\($0.hasBegun) springBack=\($0.springBackInFlight) pinchTargets=\($0.pinchTargetsInstalled)"
        } ?? "no driver"
        boundSystemPans.removeAllObjects()
        // The settled/entrance flags are the guest owner's to
        // drive cover by cover; only a built-in screen, which
        // has no settled report of its own, resets them here.
        if strips.isEmpty {
            presentationHasSettled = false
            entranceInProgress = false
        }
        didLogSettledRecognizers = false
        didLogRefusedStalePinch = false
        didArmTransitionCompletion = false
        didSettledAsyncRetry = false
        attemptDeferredUntilTouchEnds = false
        if let driver {
            driver.cancelDwell()
            Self.markSpent(driver.systemPinch)
            claimedPinch = nil
            (driver.view ?? installedWindow)?.removeGestureRecognizer(driver)
            driver.prepareForNewPresentation()
            // The mirror's own settings re-said to the reused
            // driver, as `makeDriver` says them to a fresh
            // one: a didSet that fired while no driver stood,
            // or against the last presentation, must not
            // leave this one tracking, dwelling or logging
            // by the last one's answers.
            driver.isTrackingEnabled = edgeInteractionEnabled
            driver.holdSupported = onEdgeInteractionHeld != nil
            driver.diagnosticLabel = diagnosticLabel
            driver.acceptsWindowEdges = entranceInProgress
        }
        isInstalledFlag = false
        if strips.isEmpty {
            LCCardLog.log("mirror reset for new presentation label=\(diagnosticLabel) previous=\(type(of: previous)) next=\(type(of: next)) residuals: \(residuals)")
        }
    }

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        // A different presented controller is a new
        // presentation borrowing this mirror, whatever window
        // it stands in and however installed the last one
        // left it: reset before anything below can answer
        // for it with the last presentation's state. The
        // same controller asking again (viewWillAppear, then
        // viewDidAppear), and a first ask that named no
        // controller followed by one that does, are the same
        // presentation and reset nothing.
        if let previous = self.presentedController,
           let presentedController,
           previous !== presentedController {
            resetForNewPresentation(previous: previous,
                                    next: presentedController)
        } else if driver?.holdConsumed == true,
                  let presentedController {
            // Same controller, new life: the pause became
            // the cards and this screen was reopened from
            // its card under the very controller that was
            // swiped away, so the identity check above saw
            // no new presentation and the early return below
            // answered with the spent driver whole -- dead
            // targets, sticky consumption, held geometry.
            // A consumed hold can only be answered by a
            // reopen; nothing of the presentation that
            // paused is still the hand's to swipe.
            resetForNewPresentation(previous: presentedController,
                                    next: presentedController)
        } else if isInstalledFlag, let presentedController,
                  !standsOnOwnClaim,
                  driver == nil || driver?.view !== window
                    || Self.isSpent(driver?.systemPinch)
                    || (driver?.systemPinch?.view != nil
                        && driver?.systemPinch?.view !== window
                        && driver?.systemPinch?.view?.window !== window) {
            // Same controller, same window, installed flag
            // standing -- and the dismissal under it spent
            // or detached, or the driver itself off the
            // window: the presentation that installed is
            // gone (committed home, then reopened from its
            // card by the desktop's door, which never
            // consumed a hold on this driver; or a teardown
            // the kept graph never reported) and this ask
            // is a new presentation's. The early return
            // below answered it with the old dismissal
            // whole, and its first edge swipe resumed that
            // progress to the corner. A standing
            // presentation answers none of these: its
            // driver is on the window, its dismissal
            // unspent and in the window, spring-back
            // reappearances included.
            resetForNewPresentation(previous: presentedController,
                                    next: presentedController)
        }
        // Who is presented, and whose coordinates the driver reports in,
        // before any early return: the first install can land with no
        // controller (or a cover not yet in its hierarchy) and still
        // find the pinch, and every later ask — viewDidAppear above all
        // — then returned here with `presentedController` still nil.
        // Ancestor scans walked nothing, the system's own dismissal
        // pans were never suppressed, and translation stayed in window
        // coordinates: the left edge dead or crooked for that cover's
        // whole life, with no log line saying why.
        if let presentedController {
            self.presentedController = presentedController
            // The presented view, guest and Settings alike. The guest
            // used to name the window, on a feedback-loop theory: the
            // presented view is the layer the system is scaling, so a
            // translation converted through it changes with the
            // transition. That is exactly what Settings -- accepted on
            // device -- has always reported, and it is the one input
            // where the two paths differed by more than a few points:
            // bare `translation` (no view) converts through this view,
            // so Settings' fitted translation grows in local
            // coordinates as the cover shrinks (window vector divided
            // by the current scale), while the guest reported the raw
            // window vector, which in the cover's local space is that
            // much too small -- a left swipe's picture shrank toward
            // its edge pivot instead of travelling with the finger.
            // Device frames proved the guest's own numbers smooth and
            // sane (s 0.960 -> 0.58, t horizontal, centroid fixed) and
            // the picture still ran to the corner, so the divergence
            // is in what the system reads, not in these numbers.
            driver?.coordinateView = presentedController.view
        }
        // Identity unchanged: restore this presentation's
        // own claim whole and answer for the attach as it
        // stands -- never reset, mark spent or rescan
        // over a dismissal this mirror already owns.
        if standsOnOwnClaim {
            restoreOwnClaim(in: window)
            return isInstalledFlag
        }
        if installedWindow === window, isInstalledFlag {
            // The flag alone is not the attach: a driver
            // taken off the window, targets never joined,
            // or a dismissal spent or detached under a
            // standing flag answered every later ask with
            // an edge that could not swipe. Verified here,
            // at the early return itself; anything short
            // falls through and attaches for real.
            let pinch = driver?.systemPinch
            if let driver, driver.view === window,
               driver.pinchTargetsInstalled,
               let pinch, !Self.isSpent(pinch),
               pinch.view?.window === window {
                return true
            }
            isInstalledFlag = false
        }
        // `installedWindow` is the window this mirror is working in, set
        // below whether or not the pinch has been found: asking again in
        // the same window (viewWillAppear, then viewDidAppear) must not
        // tear the guest's driver down and remake it.
        if let installedWindow, window !== installedWindow { remove(detachingStrips: false) }
        installedWindow = window
        // Only a presented screen's mirror is the one `tearDownActive`
        // may take down; a guest cover's mirror lives and dies with its
        // snapshot controller, strips included.
        if strips.isEmpty {
            // One built-in driver on the window at a time. A new
            // presentation installing over the old one left both
            // mirrors' drivers claiming the same edge touch; the
            // delegate refuses simultaneous drivers, so one was
            // failed mid-swipe and its cancel/abandon side effects
            // landed on the gesture the other was driving. The
            // topmost screen owns the edge: a mirror whose screen
            // has another presented over it does not steal it back
            // on a SwiftUI update.
            if let previous = Self.active, previous !== self {
                guard presentedController?.presentedViewController == nil
                else { return isInstalledFlag }
                previous.remove()
            }
            Self.active = self
        }
        self.presentedController = presentedController
        if !strips.isEmpty { ensureWindowDriver(in: window) }
        // The driver may have been made just now, after the
        // coordinate view above was offered to nobody.
        if let presentedController = self.presentedController {
            driver?.coordinateView = presentedController.view
        }

        // 系统的关闭交互可能比呈现晚装上：先绑已有的 pan、找一次
        // 捏合，呈现转场结束时再各问一次（见下），之后靠 settled /
        // prewarm / 触摸这些已有信号，不再按时间点轮询。
        if !strips.isEmpty { bindZoomEdgePans() }
        attempt(in: window)
        if !isInstalledFlag, !didArmTransitionCompletion,
           let coordinator = presentedController?.transitionCoordinator {
            // The entrance's own end, the moment the dismissal
            // interaction is installed by construction. Armed
            // once: install can be asked again (viewWillAppear,
            // then viewDidAppear) over the same transition.
            didArmTransitionCompletion = true
            _ = coordinator.animate(alongsideTransition: nil) { [weak self, weak window] context in
                guard let self, let window, !context.isCancelled,
                      !self.isInstalledFlag else { return }
                if !self.strips.isEmpty { self.bindZoomEdgePans() }
                self.attempt(in: window)
            }
        }
        return isInstalledFlag
    }

    func attempt(in window: UIWindow) {
        // Identity unchanged first: restoring this
        // presentation's own claim is the whole answer,
        // attached only where the dismissal stands in
        // the window. A flag standing over anything else
        // falls through and attaches for real.
        if standsOnOwnClaim {
            restoreOwnClaim(in: window)
            return
        }
        if isDismissalAttached { return }
        isInstalledFlag = false
        if driver?.isTrackingTouch == true {
            // Never join the system's targets to a driver a finger is
            // already on: the interaction's first sight of this gesture
            // would be a mid-swipe changed with no began behind it, its
            // anchor built on whatever the driver then reported — on
            // device the first left swipe after opening ran the picture
            // off to the top-left, and every later one (targets long
            // installed, began first) was fine. The touch-down scan is
            // unaffected: it runs inside `touchesBegan` before the touch
            // is tracked. The touch's own end asks again (see
            // `retryDeferredAttemptIfNeeded`), not a timer.
            // Guest and built-in alike: this guard stood for the
            // guest alone, so a built-in cover whose scan landed
            // late (settled, the transition's completion, a
            // re-install) joined its targets mid-swipe and the
            // system anchored that swipe on geometry no began
            // had named -- the picture flying on a repeat swipe
            // that the first, targets long installed, never did.
            attemptDeferredUntilTouchEnds = true
            return
        }
        // A driver still carrying the last presentation's
        // targets is prepared before the scan, never after
        // it: prepared after, the scan could find that
        // very dismissal, pass every check (its spent mark
        // was only written inside the preparation), and
        // then have its targets re-added whole to the
        // freshly cleared driver -- the stale interaction
        // reinstalled by the door meant to clear it.
        // `attempt` is reached from prewarm, settled and
        // touch-down as well as install, and none of those
        // promised a reset first. Guest and built-in
        // alike; a driver with no targets, or this
        // presentation's own standing installed, is
        // untouched (`isInstalledFlag` answered above).
        if let driver, driver.holdConsumed || driver.pinchTargetsInstalled {
            Self.markSpent(driver.systemPinch)
            claimedPinch = nil
            if strips.isEmpty {
                driver.cancelDwell()
                (driver.view ?? installedWindow)?.removeGestureRecognizer(driver)
                driver.prepareForNewPresentation()
                driver.isTrackingEnabled = edgeInteractionEnabled
                driver.holdSupported = onEdgeInteractionHeld != nil
                driver.diagnosticLabel = diagnosticLabel
                driver.acceptsWindowEdges = entranceInProgress
                boundSystemPans.removeAllObjects()
            } else {
                ensureWindowDriver(in: window)
            }
        }
        guard let source = findPinchDismiss(in: window) else {
            restoreBuiltInDriverForTouchDown(in: window)
            return
        }
        let pairs = SystemZoomDismissal.targets(of: source)
        guard !pairs.isEmpty, source.view?.window === window else {
            restoreBuiltInDriverForTouchDown(in: window)
            return
        }
        // A source already driving, or disabled, is not
        // this presentation's to join: copying its targets
        // mid-flight anchors the swipe on progress no
        // began of ours named -- the picture running to
        // the opposite corner -- and a disabled source
        // feeds an interaction that cannot answer. Refused
        // whole; the existing retry signals (settled, the
        // transition's completion, touch-down, the deferred
        // touch's end) ask again when it stands possible.
        guard source.state == .possible, source.isEnabled else {
            attemptDeferredUntilTouchEnds = true
            if !didLogRefusedStalePinch {
                didLogRefusedStalePinch = true
                LCNavLog("[LCNav] pinch scan refused a driving/disabled dismissal: state=%d enabled=%@ label=%@",
                         source.state.rawValue,
                         source.isEnabled ? "yes" : "no", diagnosticLabel)
            }
            restoreBuiltInDriverForTouchDown(in: window)
            return
        }
        // A spent or already-claimed interaction, by
        // identity, recognizer and targets both (see
        // `spentDismissals`), and any source standing in
        // another window -- the switcher's above all,
        // where the last presentation's dismissal can
        // outlive its cover: neither is this
        // presentation's, whatever branch it stands on.
        // The branch check below cannot say this: the
        // previous dismissal hangs on the shared container,
        // an ancestor of this cover too. Refused whole;
        // settled, the transition's completion and
        // touch-down ask again, and this presentation's
        // own dismissal, a different object, is taken
        // then.
        if Self.isSpentOrClaimed(source, pairs: pairs)
            || (source.view != nil && source.view !== window
                && source.view?.window !== window) {
            if !didLogRefusedStalePinch {
                didLogRefusedStalePinch = true
                LCNavLog("[LCNav] pinch scan refused a spent dismissal: source on %@ label=%@",
                         source.view.map { NSStringFromClass(type(of: $0)) } ?? "none",
                         diagnosticLabel)
            }
            restoreBuiltInDriverForTouchDown(in: window)
            return
        }
        // This presentation's interaction, nobody else's. The scan
        // reaches past this screen's ancestors into the whole
        // window and every other window, and a screen reopened
        // from its card installs before its own dismissal
        // interaction stands -- so the scan found the previous
        // presentation's, left mid-dismissal by the pause that
        // became the cards, and this driver copied its targets.
        // The next edge swipe then resumed that interaction's
        // progress instead of starting its own: the picture was
        // pushed to the corner in a few frames and sat there
        // saturated, not following the hand. A source on this
        // screen's own branch (its view, an ancestor container,
        // a descendant) or on the window itself is this
        // presentation's; anything else is refused and the
        // existing retries (settled, transition completion,
        // touch-down) ask again once this screen's own stands.
        if let presentedView = presentedController?.viewIfLoaded,
           let sourceView = source.view,
           sourceView !== window,
           !presentedView.isDescendant(of: sourceView),
           !sourceView.isDescendant(of: presentedView) {
            if !didLogRefusedStalePinch {
                didLogRefusedStalePinch = true
                LCNavLog("[LCNav] pinch scan refused a stale dismissal: source on %@, presented %@ label=%@",
                         NSStringFromClass(type(of: sourceView)),
                         NSStringFromClass(type(of: presentedView)),
                         diagnosticLabel)
            }
            restoreBuiltInDriverForTouchDown(in: window)
            return
        }
        if strips.isEmpty {
            // The driver the reset prepared, where one
            // stands: its old targets were cleared there, so
            // this presentation's join it whole and nothing
            // of the last presentation's dismissal is fed
            // beside them. No driver standing, a fresh one,
            // exactly as a first cover makes it.
            let gesture = driver ?? makeDriver(guest: false)
            gesture.driverWindow = window
            for pair in pairs {
                gesture.addTarget(pair.target, action: pair.action)
            }
            gesture.pinchTargetsInstalled = true
            if gesture.view !== window {
                window.addGestureRecognizer(gesture)
            }
            driver = gesture
        } else {
            // The one window driver, already tracking fingers since
            // `install`; the system's pinch targets simply join it.
            // Everything after the touch lands — scale, velocity, release
            // — is the very driver Settings/Sources use, unchanged.
            ensureWindowDriver(in: window)
            guard let gesture = driver else { return }
            for pair in pairs {
                gesture.addTarget(pair.target, action: pair.action)
            }
            gesture.pinchTargetsInstalled = true
        }
        if strips.isEmpty {
            // Settings/Sources: 左缘系统 pan 绑到我们的驱动上等它失败，
            // 避免它抢走左缘手势。The bare screen-edge rule and all —
            // the exact guest rule below is not worth re-testing it.
            bindNativeLeftEdgePans(in: window)
        } else {
            // Guest: the system's zoom edge pans bound to the driver,
            // exactly matched and all of them. The original pinch
            // stays enabled and unbound — Settings never disables it
            // and works; touching it may switch off the very
            // interaction our copied target feeds.
            bindZoomEdgePans()
        }
        // The new base's driver wiring, guest and Settings alike: the
        // presented view's coordinate space for translation, and the
        // system pinch the delegate must never run alongside.
        driver?.coordinateView = presentedController?.view ?? window
        driver?.systemPinch = source
        // Claimed whole, recognizer and targets: while
        // this presentation stands -- under the cards
        // included, before its teardown runs -- no other
        // mirror's scan may copy this dismissal into a
        // cover raised over it.
        Self.claimedDismissals.add(source)
        for pair in pairs { Self.claimedDismissals.add(pair.target) }
        claimedPinch = source
        claimedGeneration = presentationGeneration
        LCNavLog("[LCNav] system pinch dismissal installed on window driver (%@), guest=%@",
              NSStringFromClass(type(of: source)), strips.isEmpty ? "no" : "yes")
        if strips.isEmpty {
            LCCardLog.log("mirror driver installed label=\(diagnosticLabel) pinch=\(NSStringFromClass(type(of: source))) presented=\(presentedController.map { "\(type(of: $0))" } ?? "none")")
        }
        installedWindow = window
        isInstalledFlag = true
        attemptDeferredUntilTouchEnds = false
        onDismissalAttached?()
        if strips.isEmpty { Self.active = self }

    }

    /// A rebound settled: the presentation stands whole
    /// again, and its edge must answer the next swipe.
    /// Self-checked here, at the settle, never assumed:
    /// a healthy driver on the window with its claimed
    /// dismissal unspent and in the window is simply
    /// re-armed (tracking said again, coordinate view
    /// re-named); anything short -- driver off the
    /// window, targets gone, dismissal spent or detached
    /// -- drops the installed flag and attaches afresh
    /// through the ordinary scan, whose claimed/spent
    /// guards refuse the old interaction whole. Without
    /// this, one rebound left the flag standing over a
    /// dead attach and every later edge swipe was refused
    /// by the early return above.
    func rearmAfterRebound(in window: UIWindow?) {
        guard let window else { return }
        // Identity unchanged: driver, coordinate view
        // and claim restored, nothing else -- no scan
        // over its own claimed dismissal, no spent mark,
        // no preparation. Marking spent belongs to
        // teardown and to the reset that replaces this
        // presentation, never to its rebound.
        if standsOnOwnClaim {
            restoreOwnClaim(in: window)
            return
        }
        isInstalledFlag = false
        if !strips.isEmpty { ensureWindowDriver(in: window) }
        attempt(in: window)
    }

    func remove(detachingStrips: Bool = true) {
        boundSystemPans.removeAllObjects()
        presentationHasSettled = false
        entranceInProgress = false
        didLogSettledRecognizers = false
        didLogRefusedStalePinch = false
        didArmTransitionCompletion = false
        didSettledAsyncRetry = false
        attemptDeferredUntilTouchEnds = false
        // The driver always goes, teardown or window change alike: it is
        // on a window and may carry that presentation's pinch targets, so
        // leaving it would let a dead cover's driver claim edges under the
        // next presentation — a Settings cover's, or another guest's. A
        // window change remakes it at the next `install`; the strips are
        // the window's own views and only a teardown takes them.
        driver?.cancelDwell()
        Self.markSpent(driver?.systemPinch)
        claimedPinch = nil
        if let driver { (driver.view ?? installedWindow)?.removeGestureRecognizer(driver) }
        driver = nil
        if detachingStrips {
            for strip in strips { strip.removeFromSuperview() }
            strips = []
        }
        // The bound system pans keep their failure requirement:
        // they belong to the presentation that is coming down, and
        // unbinding mid-dismissal would hand it a second driver.
        // They die with the transition, requirement and all.
        presentedController = nil
        installedWindow = nil
        isInstalledFlag = false
        if Self.active === self { Self.active = nil }
    }

    var isInstalled: Bool { isInstalledFlag }
}
