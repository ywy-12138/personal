//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC
import Darwin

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
    weak var nativePinch: UIGestureRecognizer?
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
    /// That finger left (or was abandoned) without the swipe ever
    /// beginning: whatever the owner armed at touch-down — the guest
    /// arms its whole picture swap there now — must be put back.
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
    var onEdgeInteractionHeld: ((CGFloat) -> Bool)? {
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
    /// Which cover this is, for the drive log: guest, settings,
    /// sources or appSettings, so one device log never has to guess.
    var diagnosticLabel = "settings" {
        didSet { driver?.diagnosticLabel = diagnosticLabel }
    }
    /// The system's zoom edge pans, once a scan has found them: every
    /// later suppression (each touch, the timed ones after opening) is
    /// then just re-disabling these, never another whole-window walk
    /// with ivar reflection on the main thread mid-gesture. Weak, and
    /// per mirror — one cover's pans die with its presentation and can
    /// never stand in for the next cover's.
    let cachedZoomPans = NSHashTable<UIGestureRecognizer>.weakObjects()
    /// A pan scan has run since the presentation settled. Until then the
    /// cache is not trusted: a scan during the entrance can match only
    /// part of what the system eventually installs (the real edge pan
    /// lands with the dismissal interaction, after the zoom), and
    /// serving that partial cache forever left the system's own left
    /// pan enabled to drive the cover alongside our driver on the first
    /// swipe after opening — the picture ran off to the top-left once,
    /// then behaved. Cleared with the cache in `remove`.
    var panScanSettled = false
    /// When the last full pan scan ran, and whether a finger has landed
    /// on this cover yet. Settled used to mean trusted forever, and it
    /// was settled by a scan taken before the window was even adopted
    /// into the cover — a nonempty cache of whatever existed then, and
    /// the dismissal the adoption provoked never looked for again. A
    /// touch now forces a full scan on this cover's first finger, and
    /// again whenever the last one is more than a second old; the
    /// timed suppressions between touches still ride the cache.
    var lastFullPanScanAt: TimeInterval = 0
    var didLogSettledRecognizers = false

    /// The strips' tint off while the system scales the cover (they are
    /// inside it and would scale along as a visible band), back on when
    /// the live window returns. Colour only — the touch the strip owns
    /// is untouched.
    func setStripTintVisible(_ visible: Bool) {
        for strip in strips { strip.backgroundColor = visible ? LCEdgeSensorView.tint : .clear }
    }

    /// Guest edge-pan suppression through the cache: a full scan only
    /// until the pans are known, re-disabling the known ones after that
    /// (the system may re-enable them; that costs microseconds here) —
    /// unless the caller forces one, as a touch does (see
    /// `lastFullPanScanAt`).
    func suppressZoomEdgePans(in window: UIWindow, forceFullScan: Bool = false) {
        let known = cachedZoomPans.allObjects
        if !forceFullScan, panScanSettled, !known.isEmpty {
            for pan in known { pan.isEnabled = false }
            return
        }
        for pan in disableNativeZoomEdgePans() { cachedZoomPans.add(pan) }
        // Whatever the cache already held stays off too, matched this
        // time or not.
        for pan in known { pan.isEnabled = false }
        lastFullPanScanAt = CFAbsoluteTimeGetCurrent()
        // Only a scan taken once the presentation has settled *and*
        // the live window adopted into the cover may stand for later
        // ones (see `panScanSettled`). The snapshot controller's one
        // child is that window, so a childless cover is a hierarchy
        // the system has not finished building its dismissal over.
        if strips.isEmpty || (presentationHasSettled && presentedController?.children.isEmpty == false) {
            panScanSettled = true
        }
    }

    /// A finger on a strip: the known pans back off, and nothing
    /// more. A forced full scan used to run here — first touch, and
    /// any touch a second after the last scan, which is the normal
    /// swipe — stalling the main thread at touch-down so the first
    /// moved frames arrived coalesced into one jump the dismissal
    /// then anchored on. The cache is settled only over the finished
    /// hierarchy (see `suppressZoomEdgePans`), and an empty or
    /// unsettled cache still scans in full below, so no cover loses
    /// its one real scan; a known one is just re-disabled.
    func suppressZoomEdgePansAtTouch(in window: UIWindow) {
        // No first-touch recognizer log here any more: it was the one
        // piece of work only the first swipe after opening ever paid
        // — ivar reflection over every ancestor recognizer and a
        // log-file open/write/close inside `touchesBegan`, stalling
        // the main thread at touch-down so the first moved events
        // arrived coalesced. The settled log says the same thing,
        // taken before any finger. First and later touches now run
        // exactly the same code.
        suppressZoomEdgePans(in: window)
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
            let targets = Self.targetPairs(of: recognizer)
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
    /// the edges come off their transition gate, one full pan scan runs
    /// now that the system's dismissal interaction is actually in the
    /// window (so the cache it settles holds the real pans), and the
    /// pinch scan asks again at the same moment instead of waiting for
    /// a timed retry — or worse, for a finger already mid-swipe.
    /// Guest only in practice; Settings never closes the gate and never
    /// calls this.
    func presentationSettled(in window: UIWindow?) {
        edgeInteractionEnabled = true
        presentationHasSettled = true
        entranceInProgress = false
        guard let window, !strips.isEmpty else { return }
        suppressZoomEdgePans(in: window)
        attempt(in: window)
        // The timed suppressions have nothing left to do once the
        // cache is settled on the finished hierarchy: every touch
        // re-disables the known pans before it can be arbitrated.
        // Left running they were first-seconds-only main-thread
        // wakeups landing inside the first swipe and no later one.
        if panScanSettled, !cachedZoomPans.allObjects.isEmpty {
            leftPanSuppression.forEach { $0.cancel() }
            leftPanSuppression.removeAll()
        }
        // Once per cover, after suppression, so the line shows what
        // stands enabled over the finished hierarchy — settled can
        // report twice (the window's finish, then viewDidAppear).
        if !didLogSettledRecognizers {
            didLogSettledRecognizers = true
            logAncestorRecognizers("settled")
        }
    }
    weak var nativeLeftEdgePan: UIGestureRecognizer?
    /// The mirror installed on a window. The presented screen tears it down as
    /// it goes away so the single-finger edge driver can never linger on the
    /// Home Screen and keep driving the old pinch-dismiss interaction.
    static weak var active: HomeNativeZoomMirror?

    static func tearDownActive() {
        active?.remove()
    }
    weak var presentedController: UIViewController?
    var retries: [DispatchWorkItem] = []
    var leftPanSuppression: [DispatchWorkItem] = []
    var isInstalledFlag = false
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
    /// pan cache and the pinch scan's loose passes — never the finger.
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
    /// pay for, done with no finger anywhere: the pan cache settled,
    /// the system's pinch targets joined to the driver if they exist
    /// by now. Called by the cover a beat after the live window
    /// stands; the timed retries still cover an interaction the
    /// system installs later than this.
    func prewarm(in window: UIWindow) {
        guard !strips.isEmpty else { return }
        suppressZoomEdgePans(in: window)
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
            if driver.view === window { return }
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
        }
        gesture.onCommitted = { [weak self] in self?.onEdgeInteractionCommitted?() }
        gesture.onTouchBegan = { [weak self] window in
            // The surest scan there is: a finger is on the edge, the
            // presentation has long settled, and whatever dismissal
            // interaction the system was ever going to install is in the
            // window now. Timed retries can all miss a late or lazily
            // installed interaction; this cannot.
            guard let self else { return }
            // Suppression already ran (the driver puts it first, so no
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
        gesture.onTouchAbandoned = { [weak self] in self?.onEdgeTouchAbandoned?() }
        gesture.onHold = { [weak self] scale in self?.onEdgeInteractionHeld?(scale) ?? false }
        gesture.onHoldArmedMoved = { [weak self] scale, rect in self?.onEdgeHoldArmedMoved?(scale, rect) }
        gesture.onCrossPageClose = { [weak self] rect in self?.onEdgeCrossPageClose?(rect) ?? false }
        gesture.holdSupported = onEdgeInteractionHeld != nil
        gesture.onSuppressEdgePans = { [weak self] window in
            self?.suppressZoomEdgePansAtTouch(in: window)
        }
        return gesture
    }

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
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
        if installedWindow === window, isInstalledFlag { return true }
        // `installedWindow` is the window this mirror is working in, set
        // below whether or not the pinch has been found: asking again in
        // the same window (viewWillAppear, then viewDidAppear) must not
        // tear the guest's driver down and remake it.
        if let installedWindow, window !== installedWindow { remove(detachingStrips: false) }
        installedWindow = window
        // Only a presented screen's mirror is the one `tearDownActive`
        // may take down; a guest cover's mirror lives and dies with its
        // snapshot controller, strips included.
        if strips.isEmpty { Self.active = self }
        self.presentedController = presentedController
        if !strips.isEmpty { ensureWindowDriver(in: window) }
        // The driver may have been made just now, after the
        // coordinate view above was offered to nobody.
        if let presentedController = self.presentedController {
            driver?.coordinateView = presentedController.view
        }

        // 系统左缘 pan 可能比捏合驱动晚装上，也可能被系统重新启用，
        // 在呈现后的几秒内持续压住它，避免左缘两个手势互相抢导致松手回弹。
        scheduleLeftPanSuppression(in: window)
        // 系统的关闭交互在呈现动画结束后才装上，按多个时间点重试。
        attempt(in: window)
        if isInstalledFlag { return true }
        retries.forEach { $0.cancel() }
        retries.removeAll()
        for delay in [0.1, 0.25, 0.45, 0.7, 1.0, 1.4, 2.0, 2.8, 3.8, 5.0, 7.0] {
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window else { return }
                if let work { self.retries.removeAll { $0 === work } }
                guard !self.isInstalledFlag else { return }
                self.attempt(in: window)
            }
            if let work {
                retries.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
        return isInstalledFlag
    }

    func attempt(in window: UIWindow) {
        guard !isInstalledFlag else { return }
        if !strips.isEmpty, driver?.isTrackingTouch == true {
            // Never join the system's targets to a driver a finger is
            // already on: the interaction's first sight of this gesture
            // would be a mid-swipe changed with no began behind it, its
            // anchor built on whatever the driver then reported — on
            // device the first left swipe after opening ran the picture
            // off to the top-left, and every later one (targets long
            // installed, began first) was fine. The touch-down scan is
            // unaffected: it runs inside `touchesBegan` before the touch
            // is tracked. Ask again once the finger has had time to go.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self, weak window] in
                guard let self, let window else { return }
                self.attempt(in: window)
            }
            return
        }
        guard let source = findPinchDismiss(in: window) else { return }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return }

        if strips.isEmpty {
            // Settings/Sources, unchanged: 左缘系统 pan 与我们的左缘触发
            // 二选一，避免它抢走左缘手势。That path is accepted on device
            // and keeps its exact old behaviour, bare screen-edge rule and
            // all — the exact guest rule below is not worth re-testing it.
            Self.disableNativeLeftEdgePans(in: window)
        } else {
            // Guest: the system's zoom edge pans off, exactly matched and
            // all of them. The original pinch stays enabled — Settings
            // never disables it and works; disabling it here may switch
            // off the very interaction our copied target feeds.
            suppressZoomEdgePans(in: window)
        }

        if strips.isEmpty {
            let gesture = makeDriver(guest: false)
            gesture.driverWindow = window
            for pair in pairs {
                gesture.addTarget(pair.target, action: pair.action)
            }
            gesture.pinchTargetsInstalled = true
            window.addGestureRecognizer(gesture)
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
        // The new base's driver wiring, guest and Settings alike: the
        // presented view's coordinate space for translation, the system
        // pinch the delegate must never run alongside, and its targets
        // for the one last changed update on release.
        driver?.coordinateView = presentedController?.view ?? window
        driver?.systemPinch = source
        driver?.systemTargets = pairs.map { (target: $0.target, action: $0.action) }
        nativePinch = source
        LCNavLog("[LCNav] system pinch dismissal installed on window driver (%@), guest=%@",
              NSStringFromClass(type(of: source)), strips.isEmpty ? "no" : "yes")
        installedWindow = window
        isInstalledFlag = true
        // Found: the remaining timed retries could only wake the
        // main thread inside the first seconds — the first swipe's
        // seconds — to find this already done.
        retries.forEach { $0.cancel() }
        retries.removeAll()
        if strips.isEmpty { Self.active = self }

    }

    func remove(detachingStrips: Bool = true) {
        retries.forEach { $0.cancel() }
        retries.removeAll()
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        cachedZoomPans.removeAllObjects()
        panScanSettled = false
        presentationHasSettled = false
        entranceInProgress = false
        lastFullPanScanAt = 0
        didLogSettledRecognizers = false
        // The driver always goes, teardown or window change alike: it is
        // on a window and may carry that presentation's pinch targets, so
        // leaving it would let a dead cover's driver claim edges under the
        // next presentation — a Settings cover's, or another guest's. A
        // window change remakes it at the next `install`; the strips are
        // the window's own views and only a teardown takes them.
        driver?.releaseSystemPinchIfNeeded()
        if let driver { (driver.view ?? installedWindow)?.removeGestureRecognizer(driver) }
        nativePinch = nil
        driver = nil
        if detachingStrips {
            for strip in strips { strip.removeFromSuperview() }
            strips = []
        }
        nativeLeftEdgePan?.isEnabled = true
        nativeLeftEdgePan = nil
        // The system's edge dismiss recognizers are NOT re-enabled: they
        // belong to the presentation that is coming down, and turning them
        // back on mid-dismissal would hand the dismissal a second driver.
        // They die with the transition.
        presentedController = nil
        installedWindow = nil
        isInstalledFlag = false
        if Self.active === self { Self.active = nil }
    }

    var isInstalled: Bool { isInstalledFlag }
}
