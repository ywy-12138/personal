//
//  EdgePinchDismissDriver.swift
//  LiveContainerSwiftUI
//

import UIKit

/// 左右边缘单指滑动，伪装成系统的“捏合缩小”：scale 从 1 递减、
/// velocity 为负、中心点就是手指真实位置。它把系统的 `handlePinch:` 当作
/// 自己的 target，所以缩放、跟手、松手回图标全部由系统原生 zoom 关闭交互完成。
final class EdgePinchDismissDriver: UIPinchGestureRecognizer {
    /// How far inboard a finger must plainly travel before this
    /// driver begins the system's dismissal at all, on an ordinary
    /// page. It was 3 points, inside a tap's own wander: a row or
    /// a card tapped within the 34-point rim (a Settings row's
    /// icon or chevron, a Sources card's trailing side) drifts a
    /// few points toward the middle over a normal tap's lifetime,
    /// past the 45ms pinch gate, so the dismissal began under the
    /// tap -- the whole cover shrank and shifted a few points,
    /// then sprang back on release, over the very push the tap
    /// asked for: the screen swaying left-right once on the way
    /// into a second-level page, in Settings and Sources alike
    /// because both ride this one driver. 12 points is past tap
    /// wander and about where the system's own pans begin; a
    /// deliberate edge swipe crosses it in its first frames, and
    /// everything past it -- scale, translation, the hold's
    /// arming line, the release line -- is untouched. The Apps
    /// section index keeps its proven 3 (see `touchesMoved`):
    /// its arbitration, not tap wander, is what that rim fights.
    static let beginTravel: CGFloat = 12

    /// Guest only: this window driver takes a touch only when a sensor
    /// strip claimed it (`touch.view` is one of the two strips, which is
    /// also what names the edge). Every other host touch — traffic lights,
    /// the dock, the desktop under the cover — is ignored outright, so
    /// moving the driver back to the window cannot widen what it claims.
    /// False for Settings/Sources, where the touch's x decides, exactly as
    /// it always has.
    var claimsOnlyStrips = false
    weak var leftStrip: LCEdgeSensorView?
    weak var rightStrip: LCEdgeSensorView?
    /// The experimental bottom strip, where the switch made
    /// one (see `LCBottomSwipeHome`); nil the standing way,
    /// and a nil strip claims nothing.
    weak var bottomStrip: LCEdgeSensorView?
    var isTrackingEnabled = true
    /// Guest entrance only (see the mirror's `entranceInProgress`):
    /// a touch on the window's own edge counts too, since the strips
    /// are hidden with the live window inside the scaling cover.
    var acceptsWindowEdges = false
    /// Fired once when the edge swipe turns into a real gesture (before the
    /// state change hands the system its first pinch), and again when the
    /// finger leaves.
    var onBegan: (() -> Void)?
    /// Release progress (a share of the span) and velocity; (0, 0) when
    /// the touch was cancelled rather than let go.
    var onEnded: ((HomeEdgeReleaseOutcome, CGFloat) -> Void)?
    /// The release decided home (see the mirror's
    /// `onEdgeInteractionCommitted`): fired once, at the decision,
    /// before the drive home or the ended that follows it.
    var onCommitted: (() -> Void)?
    /// A finger just landed on a strip: the owner's chance for one last,
    /// surest scan for the system's dismissal interaction.
    var onTouchBegan: ((UIWindow) -> Void)?
    /// Guest only: the finger on a strip has plainly started
    /// across -- inboard past `intentTravel` at the swipe's
    /// own angle, still short of `beginTravel`. The owner's
    /// chance to arm its close swap on intent rather than
    /// on touch-down: armed at touch-down, a mere tap on
    /// the rim (a guest edge button the strip stands over,
    /// a tap to raise a player's progress bar) swapped the
    /// live scene for the still picture, hid the controls
    /// and paused the guest, then put it all back on
    /// release -- the flash on every edge tap. Armed here,
    /// a tap changes nothing on screen, and a real swipe
    /// still arms a move event and an ordinary commit
    /// before this driver begins and hands the system its
    /// first pinch, so began itself stays as still as it
    /// was when the swap armed at touch-down.
    var onTouchIntent: (() -> Void)?
    /// How far inboard counts as intent: past a tap's own
    /// wander, half the travel that begins the dismissal.
    static let intentTravel: CGFloat = 6
    var intentReported = false
    /// The mirror binds the system's dismissal pans to this
    /// driver (`require(toFail:)`): guest at every strip touch,
    /// Settings at a left touch-down, so a pan the system
    /// installed late is bound before it can claim the touch.
    var onBindSystemPans: ((UIWindow) -> Void)?
    /// A claimed finger left, or was abandoned, before the swipe
    /// began (see the mirror's `onEdgeTouchAbandoned`).
    var onTouchAbandoned: (() -> Void)?
    /// The swipe held still well in (see the mirror's
    /// `onEdgeInteractionHeld`): true when the switcher took the
    /// screen, and this driver is cancelled under it.
    var onHold: ((CGFloat, LCEdgeSide?) -> Bool)?
    var onHoldArmedMoved: ((CGFloat, CGRect?) -> Void)?
    /// The release committed home, offered to the owner first
    /// with the held geometry (see the mirror's
    /// `onEdgeCrossPageClose`): true only when the icon is not
    /// on the page showing and the owner took the close whole.
    var onCrossPageClose: ((CGRect?) -> Bool)?
    /// Somebody really answers that hold. Separate from `onHold`,
    /// which the mirror always installs: without this an app's
    /// settings would dwell, be refused, and log a switcher that
    /// was never offered the screen.
    var holdSupported = false
    var diagnosticLabel = "settings"
    /// A built-in screen logically stands on a pushed page --
    /// queued push included -- so its left edge is the back
    /// swipe's, never this driver's. Asked of the store that
    /// owns where the screen stands, not the UIKit mirror's
    /// depth: between a row tap inside the arrival and
    /// SwiftUI standing the page up the mirror still reads
    /// root (device log: queued push replayed, first push
    /// +131ms navDepth=1, and a left touch at x=12 was
    /// claimed, began at scale=0.926 and armed the hold at
    /// travel=78 -- the whole cover shrinking sideways over
    /// the push the hand had just asked for). An app's
    /// settings and a guest keep their own answers whole:
    /// no store stands for them here.
    var logicalPushBlocksLeftEdge: Bool {
        guard !claimsOnlyStrips else { return false }
        switch diagnosticLabel {
        case "settings": return SettingsNavigationStore.shared.hasLogicalPush
        case "sources": return SourcesNavigationStore.shared.hasLogicalPush
        default: return false
        }
    }
    /// The system's pinch targets are on this driver — logged at every
    /// claimed touch and every began, so a device log separates "no
    /// system interaction was ever copied" from "copied, and it did not
    /// follow the finger".
    var pinchTargetsInstalled = false
    weak var driverWindow: UIWindow?
    /// The system zoom-dismiss recognizer this driver feeds when a single
    /// finger swipes in from an edge. While our edge swipe owns the gesture
    /// it is paused, so a second finger landing later (a pinch started from an
    /// edge) cannot also drive the same interaction and leave an enlarged
    /// ghost layer.
    weak var systemPinch: UIGestureRecognizer?
    var trackedTouch: UITouch?
    /// A touch whose touch-down reading was rejected whole:
    /// it is not claimed yet, but it is not dead either --
    /// the first good moved sample claims and initializes
    /// it. The edge is the strip/entrance edge already
    /// known at touch-down, nil where the claim itself
    /// must read it off the first good point.
    var pendingTouch: UITouch?
    var pendingEdge: LCEdgeSide?
    /// Which claimed touch this driver is on, advanced at every
    /// claim and every new presentation. Async doors (the dwell
    /// timer, the reset fallback) capture it where they arm and
    /// answer only for that same touch: a boolean alone cannot
    /// tell the pause this finger armed from one a later finger
    /// armed after it, and a stale door committing over a fresh
    /// swipe is the picture flying to a place no hand held.
    var touchGeneration = 0
    /// A finger is on this driver right now, swipe begun or not. The
    /// mirror must never add the system's pinch targets in this state
    /// (see `attempt`).
    var isTrackingTouch: Bool { trackedTouch != nil }
    var startPoint: CGPoint = .zero
    var latestPoint: CGPoint = .zero
    /// The point reported to the native pinch-dismiss interaction while the
    /// edge swipe is driving it: the far side of the screen from the edge
    /// being pulled from, so the whole screen shrinks toward the direction
    /// the finger is travelling (left→right swipe shrinks and drifts right,
    /// right→left shrinks and drifts left) instead of collapsing around the
    /// finger/center. Not all the way at the opposite edge: pinning the very
    /// edge kept that side from shrinking at all, so 0.78 leaves it moving a
    /// little too while the near side leads.
    var reportedPoint: CGPoint = .zero
    /// Pivot the shrink on the edge the swipe starts from. With a shrink of
    /// one screen-width the fitted translation then equals the finger travel
    /// for the entire swipe, keeping the leading edge under the finger and
    /// the far edge pinned inside the screen, instead of the translation
    /// saturating a sixth of the way across.
    func pivot(for edge: LCEdgeSide, width: CGFloat,
               height: CGFloat) -> CGPoint {
        // One pivot for guest and Settings: the very edge. Settings
        // has always reported x = 0 / width and is accepted on
        // device, so a centroid on the rim cannot be what ran the
        // guest's picture to the corner -- the guest's clamp to 12
        // was twelve points *safer* than the working path. Every
        // guest-only correction below went the same way (frozen
        // centroid y, re-based start, capped travel, capped
        // velocity, flipped velocity sign): device frames showed
        // them all producing smooth, sane numbers while the picture
        // still ran off, so none of them was the cause and none is
        // kept. The driver math is now Settings' verbatim; the only
        // guest difference left is touch arbitration (the strips),
        // which decides whose finger this is, never what is reported.
        // The bottom swipe's pivot is the same rule turned: the
        // bottom rim itself, at the height the finger landed
        // across -- the picture shrinks toward the rim it came
        // from and travels up with the hand, exactly as a left
        // swipe's shrinks toward the left rim and travels right.
        switch edge {
        case .left: return CGPoint(x: 0, y: startPoint.y)
        case .right: return CGPoint(x: width, y: startPoint.y)
        case .bottom: return CGPoint(x: startPoint.x, y: height)
        }
    }

    /// How far the hand has travelled inboard from the rim it
    /// came in by, signed: positive across, negative pulled
    /// back past where it landed. One reading for every door
    /// that asks -- intent, the direction gate's travel, the
    /// dwell, the release and its velocity samples -- so the
    /// bottom swipe's up is the left swipe's right by
    /// construction and no site can drift into its own axis.
    /// The left and right answers are the formulas those
    /// sites always computed, verbatim.
    func outwardTravel(edge: LCEdgeSide, from start: CGPoint,
                       to point: CGPoint) -> CGFloat {
        switch edge {
        case .left: return point.x - start.x
        case .right: return start.x - point.x
        case .bottom: return start.y - point.y
        }
    }
    /// Drive diagnostics, guest and Settings in the same format,
    /// buffered and written as one line when the
    /// finger leaves: `LCNavLog` opens, writes and closes a file per
    /// call, and a line per frame would stall the very gesture it is
    /// measuring. Frames and getter callers, both capped.
    /// One frame's diagnostic numbers, kept raw: formatting the line
    /// (`String(format:)` over twenty values) ran on every frame of the
    /// gesture being measured. The numbers are formatted in
    /// `diagFlush`'s async block instead, into the identical line.
    struct DiagFrame {
        var index: Int
        var state: Int
        var scale: CGFloat
        var translation: CGPoint
        var reported: CGPoint
        var velocity: CGFloat
        var travel: CGFloat
        var point: CGPoint
        var rawPoint: CGPoint
        var coalescedIndex: Int
        var coalescedCount: Int
        var rejected: Bool

        var line: String {
            String(
                format: "f%d st=%d s=%.3f t=(%.1f,%.1f) c=(%.0f,%.0f) v=%.2f travel=%.0f x=%.0f y=%.0f raw=(%.0f,%.0f) ci=%d/%d rej=%@",
                index, state, scale,
                translation.x, translation.y,
                reported.x, reported.y, velocity,
                travel, point.x, point.y,
                rawPoint.x, rawPoint.y,
                coalescedIndex, coalescedCount,
                rejected ? "yes" : "no")
        }
    }
    var diagFrames: [DiagFrame] = []
    var diagGetters: [(kind: String, view: String, near: UInt, far: UInt)] = []
    /// Read once where a touch is claimed: the frame and
    /// getter recorders below ask on every frame/read, and
    /// each ask was a defaults read on the gesture's path.
    /// Toggling the switch mid-swipe answers next swipe.
    var diagnosticEnabledThisTouch = false

    /// A diagnostic line off the gesture's path: `LCNavLog`
    /// formats and appends to a file synchronously, and the
    /// release's decision lines ran inside `touchesEnded`,
    /// before the ended/cancelled dispatch the landing
    /// waits on -- a file write the picture paid for at
    /// the exact frame it should start home. The line is
    /// formatted here, where its numbers stand, and only
    /// the write moves a runloop on, as began's already did.
    func logAsync(_ format: String, _ args: CVarArg...) {
        guard LCSharedUtils.diagnosticLogEnabled() else { return }
        let line = String(format: format, arguments: args)
        DispatchQueue.main.async { LCNavLog("%@", line) }
    }

    /// The last getter conversion, whole: the system reads
    /// translation, velocity and location several times
    /// per dispatched frame, and each read converted
    /// through the presented view -- a walk up the tree
    /// whose answer cannot change while the frame's own
    /// numbers (scale, translation, centroid) stand. Keyed
    /// on those numbers and the view asked, so a moved
    /// frame or a different view converts fresh exactly
    /// as before; only the repeated reads of one frame
    /// are spared, which is where the hitch was.
    weak var conversionCacheView: UIView?
    var conversionCache: (scale: CGFloat,
                          translation: CGPoint, reported: CGPoint,
                          velocity: CGPoint,
                          convertedTranslation: CGPoint?,
                          convertedVelocity: CGPoint?,
                          convertedLocation: CGPoint?)?

    enum ConversionKind { case translation, velocity, location }

    func converted(_ kind: ConversionKind, in view: UIView) -> CGPoint {
        guard let window else {
            switch kind {
            case .translation: return currentTranslation
            case .velocity: return currentTranslationVelocity
            case .location: return reportedPoint
            }
        }
        // Only while the finger drives: then the cover's
        // transform is a function of these numbers, and a
        // repeated read in one frame has one answer. After
        // the lift the system animates that transform on
        // its own clock while the numbers stand, and a
        // cached conversion would freeze the landing's
        // reading where the finger left it.
        var cache = (hasBegun && conversionCacheView === view)
            ? conversionCache : nil
        if let standing = cache,
           standing.scale != currentScale
            || standing.translation != currentTranslation
            || standing.reported != reportedPoint
            || standing.velocity != currentTranslationVelocity {
            cache = nil
        }
        if let cache {
            switch kind {
            case .translation:
                if let value = cache.convertedTranslation { return value }
            case .velocity:
                if let value = cache.convertedVelocity { return value }
            case .location:
                if let value = cache.convertedLocation { return value }
            }
        }
        // Only the value asked for: converting all three on
        // every frame's first getter walked the tree four
        // times for answers the system may not read that
        // frame. A later getter in the same frame fills its
        // own slot in the cache above.
        let value: CGPoint
        switch kind {
        case .translation, .velocity:
            let point = kind == .translation
                ? currentTranslation : currentTranslationVelocity
            let origin = window.convert(CGPoint.zero, to: view)
            let moved = window.convert(point, to: view)
            value = CGPoint(x: moved.x - origin.x, y: moved.y - origin.y)
        case .location:
            value = window.convert(reportedPoint, to: view)
        }
        if hasBegun {
            var next = cache ?? (scale: currentScale,
                                 translation: currentTranslation,
                                 reported: reportedPoint,
                                 velocity: currentTranslationVelocity,
                                 convertedTranslation: nil,
                                 convertedVelocity: nil,
                                 convertedLocation: nil)
            switch kind {
            case .translation: next.convertedTranslation = value
            case .velocity: next.convertedVelocity = value
            case .location: next.convertedLocation = value
            }
            conversionCache = next
            conversionCacheView = view
        }
        return value
    }

    @inline(never)
    func diagRecordGetter(_ kind: String, view: UIView?) {
        guard diagnosticEnabledThisTouch, hasBegun, diagGetters.count < 8 else { return }
        // Return addresses only, resolved at flush: `callStackSymbols`
        // symbolicates the whole stack here, mid-gesture. Two frames
        // up is the getter's caller on one path and the getter itself
        // on the other (`translation` passes through `translation(in:)`),
        // so both are kept and the log can tell.
        let stack = Thread.callStackReturnAddresses
        diagGetters.append((kind,
                            view.map { NSStringFromClass(type(of: $0)) } ?? "nil",
                            stack.count > 2 ? stack[2].uintValue : 0,
                            stack.count > 3 ? stack[3].uintValue : 0))
    }

    func diagFlush(_ label: String) {
        guard !diagFrames.isEmpty || !diagGetters.isEmpty else {
            diagFrames = []; diagGetters = []; return
        }
        // Symbolication and the synchronous log write happen
        // after this turn: on the hold-release path this ran
        // between the cards being stood and their entrance
        // starting, a beat of main-thread work the release
        // paid for before anything moved. The arrays are
        // taken whole here, so nothing is lost or mixed
        // with the next gesture's.
        let frames = diagFrames
        let pendingGetters = diagGetters
        let owner = diagnosticLabel
        diagFrames = []
        diagGetters = []
        DispatchQueue.main.async {
            func symbol(_ address: UInt) -> String {
                guard address != 0, let pointer = UnsafeRawPointer(bitPattern: address) else { return "-" }
                var info = Dl_info()
                guard dladdr(pointer, &info) != 0, let name = info.dli_sname else {
                    return String(format: "%#lx", address)
                }
                return String(cString: name)
            }
            let getters = pendingGetters.map {
                "\($0.kind)[view=\($0.view) \(symbol($0.near)) <- \(symbol($0.far))]"
            }.joined(separator: " ")
            LCNavLog("[LCNav] %@ drive %@: %@ || getters: %@", owner, label,
                     frames.map(\.line).joined(separator: " | "),
                     getters.isEmpty ? "none" : getters)
        }
    }
    /// View whose flipped coordinate space the native zoom interaction reads
    /// translation in.
    weak var coordinateView: UIView?
    var hasLocation = false
    var startTimestamp: TimeInterval = 0
    var startEdge: LCEdgeSide?
    /// This touch landed on the right rim of Settings > Apps while
    /// the system's section index of letters stood there (see
    /// `AppsSectionIndexEdge`): the rim was claimed wider for it,
    /// the delegate arbitrates it by the public answers there,
    /// and `touchesMoved` asks it for the ordinary page's angle
    /// alone, so a tap on a letter or a scrub down the letters
    /// is the index's, and a swipe across is the driver's.
    var startOverSectionIndex = false
    /// The same fact for the delegate, which UIKit asks while
    /// this touch is live and which answers by
    /// `AppsSectionIndexEdge`'s arbitration only then.
    var isOverSectionIndex: Bool { startOverSectionIndex }
    /// `appsSectionIndexShowing` as read where this touch landed.
    /// The live answer walks the navigation tree; arbitration asks
    /// it again mid-gesture (`canBePrevented`), and a tree walk on
    /// the gesture's own path is a hitch the finger feels. The
    /// page cannot change under a claimed touch, so the touch-down
    /// reading is the whole truth for that touch.
    var sectionIndexShowingAtClaim: Bool?
    /// The letters are showing, and this is Settings' own driver:
    /// named as well as counted, so a Settings kept alive for the
    /// cards can never lend its wide rim to Sources or an app's
    /// settings if its disappear was never called.
    var appsSectionIndexShowing: Bool {
        if trackedTouch != nil, let sectionIndexShowingAtClaim {
            return sectionIndexShowingAtClaim
        }
        guard !claimsOnlyStrips, diagnosticLabel == "settings" else { return false }
        if AppsSectionIndexEdge.isShowing { return true }
        // The appear/disappear counter is not the only witness,
        // and on device (2026-12-21, right edge of Apps still
        // hard to swipe home after the wide rim shipped) it
        // cannot be trusted as one: Settings is a kept hosting
        // controller parked parent-to-parent in no window
        // (`HomeBuiltInScreenKeepAlive`), its graph taken out of
        // the window and stood back whole, and SwiftUI promises
        // a graph in that state no balanced appear/disappear --
        // the same unpromise that lost the navigation stack
        // itself. A counter left at zero loses the wide rim AND
        // `canBePrevented` together, which is the index eating
        // the edge exactly as it did before either existed. So
        // where Settings stands is asked of the data that
        // already answers it for the reopen: the typed path says
        // Apps, and the stack is two deep -- three is an app's
        // settings pushed over the letters, which keeps the
        // ordinary rim whole. Asked at touch-down and at
        // arbitration only, and only when the counter already
        // said no; nothing per frame, nothing standing.
        guard #available(iOS 26.0, *),
              SettingsNavigationStore.shared.path.last == .apps,
              let window else { return false }
        return HomeNativeZoomMirror.navigationDepth(in: window) == 2
    }
    /// One refused section-index touch, measured for one log line
    /// when it leaves: the furthest inboard it ever got, the
    /// vertical travel standing beside that frame, and how many
    /// moved events the driver was actually offered. Together
    /// they separate the three ways this edge can still fail --
    /// no moves at all (the touch never reached the window
    /// driver, or was cancelled out from under it), moves that
    /// never travelled (a tap), and travel the angle refused.
    var indexDiagMaxInboard: CGFloat = 0
    var indexDiagDyAtMax: CGFloat = 0
    var indexDiagMoves = 0
    /// What this index touch landed on, and the chain recognizers
    /// stopped when it plainly came across (see
    /// `AppsSectionIndexEdge`): restored whole in `clearTracking`,
    /// the one door every exit of a touch already goes through —
    /// ended, cancelled, reset, abandoned, cards — so no path can
    /// leave the list's own recognizers off.
    weak var indexHitView: UIView?
    var indexStoppedRecognizers: [UIGestureRecognizer] = []

    func logSectionIndexRefusal(_ how: String) {
        guard startOverSectionIndex, !hasBegun else { return }
        LCNavLog("[LCNav] apps index right edge REFUSED how=%@ startX=%.0f moves=%d maxInboard=%.0f dyAtMax=%.0f state=%d",
                 how, startPoint.x, indexDiagMoves,
                 indexDiagMaxInboard, indexDiagDyAtMax, state.rawValue)
    }
    var samples: [(time: TimeInterval, point: CGPoint)] = []
    /// The fitted translation actually shown, sampled beside
    /// the finger: translation velocity is its finite
    /// difference, never the raw hand's -- the fitted y is
    /// scale-weighted and clamped, the fitted x parked at the
    /// margin, and a velocity the picture never moved at is
    /// what timed the landing into the corner.
    var translationSamples: [(time: TimeInterval, translation: CGPoint)] = []
    /// Append the fitted translation standing now and read
    /// translation velocity off the last ~60ms whole: stale
    /// samples prune without keeping one behind, and a
    /// single point -- or a span too short to read -- is a
    /// velocity of zero, never the last swipe's standing.
    func refreshTranslationVelocity(at timestamp: TimeInterval) {
        translationSamples.append((timestamp, currentTranslation))
        while let first = translationSamples.first,
              timestamp - first.time > 0.06 {
            translationSamples.removeFirst()
        }
        guard translationSamples.count > 1,
              let first = translationSamples.first,
              let last = translationSamples.last,
              last.time - first.time > 0.008 else {
            currentTranslationVelocity = .zero
            return
        }
        let dt = CGFloat(last.time - first.time)
        currentTranslationVelocity = CGPoint(
            x: (last.translation.x - first.translation.x) / dt,
            y: (last.translation.y - first.translation.y) / dt)
    }
    var currentScale: CGFloat = 1
    var currentVelocity: CGFloat = 0
    /// Finger velocity in window points/second, sign and all: a left-edge
    /// swipe moving right reports +x. This used to be derived in
    /// `velocityInView` from the pinch velocity, which is negative while
    /// closing on EITHER edge -- so the left edge told the system the
    /// picture was flying back toward the rim at the very moment it was
    /// deciding whether to finish the dismissal.
    var currentTranslationVelocity: CGPoint = .zero
    /// Shrink per screen-width of travel. 1.0 pinned the far edge but put
    /// the system's finish line (scale ~0.5) past mid-screen, so even a
    /// fast swipe that let go at a third sprang back. 1.4 reaches that
    /// scale at about a third of the width; the leading edge still sits
    /// exactly under the finger (translation is the raw travel, inside
    /// the fitted room), the far edge only gives back 0.4 of the travel,
    /// and a short pull (under ~15% of the width, scale >0.79) still
    /// springs back.
    /// The tuning this touch rides, read where it lands (see
    /// `HomeZoomAnimationSettings`): a slider moved mid-swipe
    /// could only make the picture jump under the finger.
    var zoomTuning = HomeZoomAnimationSettings.defaults
    var shrinkPerWidth: CGFloat { zoomTuning.shrinkPerWidth }

    /// A pinch velocity as the release line is tuned against
    /// it, through the default shrink. The hand that closes is
    /// the same hand whatever the slider says, so slowing the
    /// shrink must not quietly demand a faster hand; what the
    /// system is handed stays the real velocity of the picture
    /// it is actually holding.
    func decisionVelocity(_ velocity: CGFloat) -> CGFloat {
        velocity * HomeZoomAnimationSettings.defaultShrinkPerWidth / shrinkPerWidth
    }
    var hasBegun = false
    /// A spring-back was handed to the system (cancelled at
    /// rest) and its animation may still be reading this
    /// recognizer's scale/translation/velocity: `reset`
    /// must not zero them under it. Cleared where the next
    /// touch lands, which re-initialises every value whole.
    var springBackInFlight = false
    /// A commit was handed to the system (home, cross-page,
    /// the cards) and its landing may still be reading this
    /// recognizer's scale/translation/location: `reset`
    /// must not zero them under it, exactly as through a
    /// spring-back. Cleared where the next touch is claimed,
    /// which re-initialises every value whole.
    var landingGeometryInFlight = false
    var currentTranslation: CGPoint = .zero
    var window: UIWindow? {
        (view as? UIWindow) ?? view?.window ?? driverWindow
    }

    func clearTracking() {
        trackedTouch = nil
        pendingTouch = nil
        pendingEdge = nil
        intentReported = false
        samples.removeAll()
        translationSamples.removeAll()
        // The letters' chain back exactly as it stood, whichever
        // exit this was; only what we stopped, never a recognizer
        // that was already off.
        for recognizer in indexStoppedRecognizers { recognizer.isEnabled = true }
        indexStoppedRecognizers = []
        indexHitView = nil
    }

    /// This driver, borrowed by a new presentation of the
    /// screen it last drove: every residual of the last one
    /// cleared whole, in one place, before this
    /// presentation's dismissal targets join it. The pause's
    /// consumption above all -- sticky for a driver's whole
    /// life on purpose, so no finger drives the picture
    /// under the cards, but a screen reopened from its card
    /// is a new life: left standing, `touchesBegan` ignored
    /// every finger on the reopened screen and its edges
    /// were dead until the graph itself was rebuilt. With
    /// it go the armed pause and its marks, the dwell (work
    /// cancelled, generation advanced, so a timer armed
    /// under the last presentation can never fire into this
    /// one), the tracking, the letters' stopped chain
    /// (restored by `clearTracking`), the diagnostics, and
    /// the old presentation's pinch targets themselves --
    /// removed before the state is touched, so nothing here
    /// dispatches into a dismissal that is already gone.
    ///
    /// What stands is the last frame's geometry alone --
    /// scale, translation, the reported point: the landing
    /// frame the last presentation's spring or zoom-out may
    /// still be reading in this breath, exactly as `reset`
    /// leaves it through a spring-back. Zeroing it here
    /// could snap that picture full-size for a frame inside
    /// its own landing; the next claimed touch
    /// re-initialises every value whole where it lands, and
    /// no target stands to read them before then. Velocity
    /// is not geometry and does not stand: a new
    /// presentation is at rest.
    func prepareForNewPresentation() {
        cancelDwell()
        // A new presentation owns no warmed window from the
        // last one's gesture; where the cards took that
        // window it is theirs already and this is nothing.
        HomeAppSwitcher.cancelPrewarmedWindow()
        clearTracking()
        removeTarget(nil, action: nil)
        pinchTargetsInstalled = false
        systemPinch = nil
        coordinateView = nil
        // The outcome flags settle before the state is touched:
        // `hasBegun` standing means the owner has not been told
        // an outcome yet (see `reset`), and this presentation's
        // owner is told by the borrowing itself, never by a
        // spring-back reported into the next one.
        touchGeneration += 1
        hasBegun = false
        holdArmed = false
        if state == .began || state == .changed { state = .cancelled }
        // The targets are already gone, so nothing is dispatched
        // by standing back at `.possible` -- and standing anywhere
        // else is how a borrowed driver stayed dead: removed from
        // the window before UIKit reset it, its state stayed
        // `.cancelled`/`.ended` into the next presentation, the
        // began dispatch below (`state == .possible`) never ran,
        // and no changed ever reached the system interaction.
        state = .possible
        // The landing geometry stands whole, location
        // included, until the next claimed touch; only a
        // driver with no landing in flight starts placeless.
        if !landingGeometryInFlight { hasLocation = false }
        sectionIndexShowingAtClaim = nil
        springBackInFlight = false
        intentReported = false
        holdConsumed = false
        holdEligibleThisTouch = false
        pauseTakenBackThisTouch = false
        armedScale = 1
        armedTravel = 0
        armedEdge = nil
        armedRect = nil
        lastArmedRectSent = nil
        startEdge = nil
        startOverSectionIndex = false
        startTimestamp = 0
        currentVelocity = 0
        currentTranslationVelocity = .zero
        indexDiagMaxInboard = 0
        indexDiagDyAtMax = 0
        indexDiagMoves = 0
        diagFrames = []
        diagGetters = []
        diagnosticEnabledThisTouch = false
    }

    // MARK: The hold that opens the app switcher

    /// A pause well into an edge swipe, iOS's own: swipe fast
    /// or let go and the swipe is exactly the accepted one — same
    /// math, same release line, same velocities, nothing below
    /// touches any of it — but travel in and hold still and the
    /// cards come up instead. The dwell is read off the finger
    /// alone, at the end of `touchesMoved`, after the system has
    /// already been handed that frame unchanged.
    ///
    /// Armed only past 18% of the width (clamped to 64...120
    /// points, so a small screen is not asked for a proportionally
    /// longer pull than a large one), disarmed again inside 14% —
    /// the gap is hysteresis, so a finger resting near the line
    /// does not arm and disarm by trembling. Still means inside 12
    /// points of where the timer was set for the dwell:
    /// leaving that radius re-anchors and re-times it, so a drag
    /// travelling at any real speed never fires mid-travel, however
    /// long it takes, and only a hand that actually stopped does.
    /// Both edges, guest and built-in screen alike, read this one
    /// number. It was 0.45, then 0.25, and 0.25 still read as a
    /// wait on device: the timer only starts at the last
    /// re-anchor (every 16 points of travel re-times it), so a
    /// hand easing to a stop pays its deceleration AND the whole
    /// timer after it. 0.17 puts the felt pause after the hand
    /// actually stops at about that, at the stated cost that a
    /// crawl slower than the 16-point radius per pause (under
    /// about 94 points a second) counts as stopped. A quick
    /// swipe is untouched either way: it travels far faster than
    /// the radius, re-anchoring as it goes, or lifts well inside
    /// the timer, which cancels it whole.
    /// The number itself is the tuning's `holdDuration`, read
    /// where the touch landed; the desktop's own edge, in
    /// HomeAppSwitcher, reads the same tuning where its pan
    /// begins, so the two doors dwell alike.
    var dwellWork: DispatchWorkItem?
    var dwellGeneration = 0
    var dwellAnchor: CGPoint?
    /// This touch may dwell at all, decided where it landed: for
    /// a guest, a strip claimed it, outside the entrance; for a
    /// built-in screen, this driver claimed an edge at all (its
    /// left already refused a pushed page). Decided then and not
    /// re-read, so a swipe that began mid-entrance cannot become
    /// eligible when the entrance lands under it.
    var holdEligibleThisTouch = false
    /// The switcher took the screen. Sticky for this driver's whole
    /// life on purpose: the cover it drove is torn down under the
    /// cards and this driver removed with it, and until then no
    /// finger — the one still down, a second one landing on a
    /// strip through the cards' shield, one arriving after UIKit
    /// resets the cancelled recognizer — may drive the picture
    /// under the cards or report an ended for a gesture the
    /// switcher owns.
    var holdConsumed = false
    /// The pause happened and was answered in the hand alone:
    /// one light tap, nothing on the glass moved, the picture
    /// still the finger's whole. The cards are for the release
    /// — let go still armed and the picture springs from where
    /// the hand held it to its card. Two hands take the pause
    /// back first, as iOS's own gesture reads them: pulling
    /// back inside the disarming line, and carrying on fast
    /// past where the pause armed, let go still meaning home
    /// (see `holdReleaseReading`). Either way the swipe is simply
    /// the accepted one again. (The cards rising at the pause
    /// itself, picture growing and stack spreading under a
    /// finger still down, is what the device refused.)
    var holdArmed = false
    /// This hand armed the pause and then plainly took it
    /// back (pulled to the rim, or carried on fast meaning
    /// home -- `holdReleaseReading`): the one release the
    /// velocity commit below must not re-read as the cards.
    /// Reset where the touch lands.
    var pauseTakenBackThisTouch = false
    /// The scale the hand last held while armed, kept apart from
    /// `currentScale`: UIKit may move this recognizer's state on
    /// (ended, failed, reset under the finger) and `reset` puts
    /// `currentScale` back to 1, but the cards must still start
    /// from the picture the hand was actually holding.
    var armedScale: CGFloat = 1
    /// Where the pause armed, outward travel and all: the one
    /// mark a hand carrying on across is measured from, never
    /// the rim — a pause taken deep and let go from rest is
    /// past every absolute closing line and is still the cards,
    /// so only what the hand did AFTER the haptic may take the
    /// pause back. Written in `fireHold`, read only while
    /// `holdArmed` stands, so no exit has to clear it.
    var armedTravel: CGFloat = 0
    /// Which edge the pause armed on, kept apart from
    /// `startEdge` for the same reason `armedScale` is kept
    /// apart from `currentScale`: UIKit may reset this
    /// recognizer under the finger, and `reset` clears
    /// `startEdge` before its own fallback commits the pause
    /// a runloop later. That commit then handed the switcher
    /// no edge at all, which the switcher read as the left
    /// edge's rest place -- a right-edge pause's front card
    /// springing across the screen to the right, shrinking
    /// toward the opposite side as it entered, only on the
    /// releases that arrived through the reset. Written in
    /// `fireHold`, read only while `holdArmed` stands.
    var armedEdge: LCEdgeSide?
    /// The last held rect handed to the owner while armed, so
    /// `updateDwell` only re-reports a picture that moved.
    var lastArmedRectSent: CGRect?
    /// Where the picture stood under the hand while armed,
    /// kept whole beside `armedScale`/`armedEdge` for the
    /// same reason they are kept: `heldRect()` recomputed
    /// it from `startEdge`, `startPoint`, `currentScale`
    /// and `currentTranslation`, every one of which
    /// `reset` may clear or restore under the finger --
    /// the reset-fallback commit then read no rect at all
    /// (or a full-screen one at scale 1), the owner fell
    /// back to a centred guess at the armed scale, and
    /// the front card sprang from geometry no hand had
    /// held. Written wherever the armed picture is
    /// reported, read by `heldRect()` while the pause
    /// stands, cleared where the touch lands and where a
    /// new presentation prepares the driver.
    var armedRect: CGRect?
    /// The ordinary release's closing line, named once because
    /// two readers must never drift apart: the release itself,
    /// and the armed pause asking whether the hand that carried
    /// on would really close there. A pause may only be taken
    /// back into a close this line already commits — never into
    /// a spring-back nobody asked for.
    /// The line's numbers are the tuning's, read where the
    /// touch landed (see `HomeZoomAnimationSettings` for the
    /// defaults they replace).

    /// Never the entrance (`acceptsWindowEdges` is the mirror's
    /// `entranceInProgress`, mirrored in), and only while somebody
    /// really answers the hold — a guest cover, or Settings/Sources
    /// on a phone. Which touches were eligible was decided where
    /// they landed; nothing here widens that.
    var holdEnabled: Bool {
        holdSupported && !acceptsWindowEdges && holdEligibleThisTouch
            && onHold != nil
    }


    /// While the section index of Settings > Apps shows, nothing
    /// but the system's own pinch may prevent this driver. The
    /// index recognises at touch-down; this driver, on purpose,
    /// not for 45ms — and the delegate's simultaneous recognition
    /// alone did not keep it standing on device, where the right
    /// edge of that one page simply never swiped. Scoped to that
    /// page whole: a guest's strips, every other Settings page and
    /// Sources arbitrate exactly as they always have, and the
    /// system pinch keeps its exclusivity everywhere, this page
    /// included (two drivers on one zoom interaction is the
    /// enlarged ghost the delegate exists to refuse).
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        if appsSectionIndexShowing,
           preventingGestureRecognizer !== systemPinch {
            return false
        }
        return super.canBePrevented(by: preventingGestureRecognizer)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // 不调用 super：单指捏合会被系统判失败，这里自己驱动状态。
        // The cards stand over this cover and it is being torn down
        // under them: no new finger drives it meanwhile.
        if holdConsumed {
            for touch in touches { ignore(touch, for: event) }
            return
        }
        guard let window else { return }
        guard isTrackingEnabled else {
            // The entrance is still running. The strip has claimed the
            // touch, so nothing else gets it either; it simply does not
            // become a dismissal the system is still growing.
            if claimsOnlyStrips { for touch in touches { ignore(touch, for: event) } }
            return
        }
        if pendingTouch != nil {
            for touch in touches { ignore(touch, for: event) }
            return
        }
        let touch: UITouch
        var entranceEdge: LCEdgeSide?
        if claimsOnlyStrips {
            guard trackedTouch == nil else {
                for other in touches { ignore(other, for: event) }
                return
            }
            if let claimed = touches.first(where: { stripEdge(for: $0) != nil }) {
                touch = claimed
            } else if acceptsWindowEdges,
                      let claimed = touches.first(where: { windowEdge(for: $0, in: window) != nil }) {
                // Mid-entrance: the cover is a scaling picture, the
                // live window and its strips hidden inside it, so
                // this touch landed on the transition container or
                // the desktop showing around the picture. The driver
                // is on the window and is offered it like any other
                // host touch — the same door Settings' opening is
                // interrupted through. Whether the system's pinch
                // dismissal exists yet decides only follow-finger
                // versus the release fallback's animated close.
                touch = claimed
                entranceEdge = windowEdge(for: claimed, in: window)
            } else {
                for other in touches { ignore(other, for: event) }
                return
            }
            for other in touches where other !== touch { ignore(other, for: event) }
        } else {
            guard let first = touches.first else { return }
            touch = first
        }
        guard let reading = sample(of: touch) else { return }
        guard let point = reading.point else {
            // A rejected touch-down frame does not kill the
            // touch whole: it stands pending, edge known
            // where a strip or the entrance already named
            // it, and the first good moved sample claims
            // and initializes it there.
            pendingTouch = touch
            // The raw reading still names its side even
            // where its other axis distorted: the first
            // good sample may already stand inboard of
            // the rim, and the claim must not refuse the
            // touch for having travelled while unreadable.
            pendingEdge = stripEdge(for: touch) ?? entranceEdge
                ?? (reading.rawPoint.x <= window.bounds.width / 2
                    ? .left : .right)
            return
        }
        _ = claimTouch(touch, point: point, timestamp: touch.timestamp,
                       entranceEdge: entranceEdge, window: window,
                       event: event)
    }

    /// Claim and initialize one touch whole, from a good
    /// reading: touch-down's own, or the first good moved
    /// sample of a touch whose touch-down frame was
    /// rejected. False where the claim refuses it.
    @discardableResult
    func claimTouch(_ touch: UITouch, point: CGPoint,
                    timestamp: TimeInterval,
                    entranceEdge: LCEdgeSide?,
                    window: UIWindow, event: UIEvent) -> Bool {
        if !claimsOnlyStrips {
            // 真正的双指捏合必须交给系统自己的捏合识别器：已经在跟踪一根
            // 手指时来了第二根，还没开始驱动就悄悄让给系统（已经开始则继续
            // 跟第一根，绝不能 cancel 让画面跳回）；同时落下多根、或系统捏合
            // 已在驱动，同样放弃。Guest 不走这里：条带只认领一根手指，场景
            // 里的触摸根本到不了宿主。
            if trackedTouch != nil {
                if !hasBegun { abandonBeforeDriving() }
                return false
            }
            if (event.allTouches?.count ?? 0) > 1 {
                abandonBeforeDriving()
                return false
            }
            if let systemPinch, systemPinch.numberOfTouches > 1
                || systemPinch.state == .began || systemPinch.state == .changed {
                abandonBeforeDriving()
                return false
            }
        }
        // Nothing of this touch is written into the driver yet:
        // the claim below decides first. This recognizer stands
        // on the window and is offered every touch on it -- a
        // scroll starting mid-screen, a row tap inside a pushed
        // page's left rim -- and writing the point, the reported
        // centroid or the tuning here, before the claim refused
        // it, rewrote the geometry a spring-back or a close
        // still flying from the last swipe was reading through
        // `location(in:)`: repeat swipes and taps between them
        // sent the picture to wherever the unclaimed finger
        // landed. Only a claimed touch initializes the driver.
        startOverSectionIndex = false
        sectionIndexShowingAtClaim = nil
        indexHitView = nil
        if claimsOnlyStrips {
            // A sensor strip claimed it: its hit test already arbitrated
            // this touch (left unless the guest is confirmed able to go
            // back, right always), so the edge is known and no position or
            // host-navigation check applies. One last scan, now that the
            // presentation has certainly settled, then the system's own
            // zoom edge pans bound — exactly matched, pinch untouched —
            // before this touch can be arbitrated against them. If no pinch
            // was ever found the release fallback still closes the cover,
            // so a native pan left unbound would only be a second driver.
            guard let edge = stripEdge(for: touch) ?? entranceEdge else { return false }
            // Binding before the snapshot and the pinch scan: both
            // are slow, and a system dismissal gesture not yet bound
            // through them has that much longer to claim this touch
            // before our driver begins at its direction gate.
            // Always the mirror's: binding walks this cover's
            // ancestor chain only, which only the mirror knows.
            onBindSystemPans?(window)
            onTouchBegan?(window)
            startEdge = edge
        } else {
            let width = window.bounds.width
            let edgeWidth: CGFloat = 34
            if point.x <= edgeWidth || entranceEdge == .left {
                if logicalPushBlocksLeftEdge {
                    if LCSharedUtils.diagnosticLogEnabled() {
                        LCNavLog("[LCNav] driver left edge refused label=%@ x=%.0f: logical push standing (queued or pushed), mirror depth=%d",
                                 diagnosticLabel, point.x,
                                 HomeNativeZoomMirror.navigationDepth(in: window))
                    }
                    return false
                }
                if HomeNativeZoomMirror.hasPushedNavigation(in: window) { return false }
                // 左缘手指刚落下就再绑一次系统左缘 pan，防止它晚到抢手势。
                onBindSystemPans?(window)
                startEdge = .left
            } else if point.x >= width - edgeWidth
                        || entranceEdge == .right
                        || (point.x > width / 2 && appsSectionIndexShowing
                            && point.x >= width - AppsSectionIndexEdge.claimWidth) {
                // The letters of Settings > Apps, when they show,
                // stand inboard of the ordinary rim and their touch
                // target further inboard still, so the rim claimed
                // here covers that target whole — and the touch is
                // marked, so only a swipe across ever
                // takes it from the index (see `AppsSectionIndexEdge`).
                startEdge = .right
                // The wide rim above is the letters' witnesses';
                // the arbitration bypass is wider on purpose — any
                // Settings right edge while the typed path says
                // Apps — so a counter left at zero by a parked
                // hierarchy, or a depth read off some other stack
                // in this window, cannot leave the fix unentered,
                // which is how earlier rounds changed nothing on
                // device. An app's settings pushed over Apps gets
                // it too, harmlessly: the gate is the ordinary
                // page's own, and the chain is only stopped once a
                // hand has plainly come across, then restored.
                // Read once for this touch: the getter walks
                // the navigation tree, and it was asked three
                // times in this one touch-down (claim width,
                // here, and the claim cache below).
                sectionIndexShowingAtClaim = appsSectionIndexShowing
                startOverSectionIndex = (sectionIndexShowingAtClaim ?? false)
                    || (diagnosticLabel == "settings"
                        && SettingsNavigationStore.shared.path.last == .apps)
                if startOverSectionIndex, let hitView = touch.view {
                    indexHitView = hitView
                    // Arbitration for this touch is the delegate's
                    // public answers (see `AppsSectionIndexEdge`),
                    // given while `startOverSectionIndex` stands;
                    // nothing is installed or modified here. The
                    // chain line says who was already driving.
                    if LCSharedUtils.diagnosticLogEnabled() {
                        LCNavLog("[LCNav] apps index touch-down chain: %@",
                                 AppsSectionIndexEdge.describedChain(over: hitView))
                    }
                }
            } else {
                return false
            }
        }
        // Claimed: this touch initializes the driver whole, and
        // only now -- tuning read where it lands, geometry its
        // own, the pause's marks the last touch's no longer.
        zoomTuning = HomeZoomAnimationSettings.tuning
        // A claimed touch is a new gesture at rest, whatever the
        // last presentation left standing: the held scale and
        // translation of a pause that became the cards must not
        // be the geometry this presentation's interaction first
        // reads, or it starts part-dismissed and races the finger
        // to the corner instead of following it. Same for a state
        // UIKit never reset because the driver left the window
        // first, and for the spring-back's two-touch stand-in.
        landingGeometryInFlight = false
        if !springBackInFlight {
            currentScale = 1
            currentTranslation = .zero
            currentVelocity = 0
            currentTranslationVelocity = .zero
        }
        lastArmedRectSent = nil
        if state != .possible { state = .possible }
        if sectionIndexShowingAtClaim == nil {
            sectionIndexShowingAtClaim = startOverSectionIndex
                ? appsSectionIndexShowing : false
        }
        latestPoint = point
        reportedPoint = point
        hasLocation = true
        indexDiagMaxInboard = 0
        indexDiagDyAtMax = 0
        indexDiagMoves = 0
        touchGeneration += 1
        armedScale = 1
        armedTravel = 0
        armedEdge = nil
        armedRect = nil
        // One line per claimed edge swipe, so a device log says which edge
        // the driver actually took, whether the window driver was offered
        // the strip's touch at all, and whether the system's targets are
        // on it by then.
        // `hit` names who the touch landed on — on Settings > Apps
        // the system's own index view, by its real class — so one
        // device log separates "the driver was never offered the
        // letters' touch" from "offered it, and out-arbitrated".
        // Off the gesture's path: LCNavLog formats and appends to
        // a file synchronously, and this line plus the began line
        // below were two file writes inside the swipe's first
        // frames -- the hitch at the start of every edge home.
        // Through `logAsync`, which asks the log switch
        // before formatting or dispatching: with the log
        // off (the standing state) this line and the
        // began line below still paid a format and a
        // dispatch on every edge swipe's first frames.
        logAsync("[LCNav] driver touchesBegan edge=%@ guest=%@ x=%.0f pinchTargets=%@ index=%@ hit=%@",
              startEdge?.name ?? "none", claimsOnlyStrips ? "yes" : "no",
              point.x, pinchTargetsInstalled ? "installed" : "MISSING",
              startOverSectionIndex ? "yes" : "no",
              touch.view.map { NSStringFromClass(type(of: $0)) } ?? "none")
        trackedTouch = touch
        pendingTouch = nil
        pendingEdge = nil
        intentReported = false
        startPoint = point
        startTimestamp = timestamp
        let startWidth = max(window.bounds.width, 320)
        diagFrames = []
        diagGetters = []
        diagnosticEnabledThisTouch = LCSharedUtils.diagnosticLogEnabled()
        reportedPoint = pivot(for: startEdge ?? .left, width: startWidth,
                              height: max(window.bounds.height, 320))
        samples = [(timestamp, point)]
        translationSamples = [(timestamp, currentTranslation)]
        hasBegun = false
        // Scale/translation/velocity stand as the last gesture
        // left them, spring-back included: zeroing them at
        // touch-down snapped a picture still springing back
        // (a quick re-swipe) to full size inside its own
        // spring, and the system then anchored the new
        // dismissal on values no finger had reported -- the
        // picture running to the opposite corner. This touch
        // overwrites all three in `touchesMoved` before it
        // begins, which is the first moment the system is
        // handed anything of it.
        cancelDwell()
        holdArmed = false
        pauseTakenBackThisTouch = false
        // Either edge, and the levels come free from who claimed
        // this touch. A guest's left strip only claims at level 1
        // (its gate, and the window hiding it when the guest can
        // go back), its right strip always claims; Settings'
        // driver refused a pushed page's left edge above and took
        // its right at any level. So a left pause at level 2+
        // cannot reach here — that finger is the back swipe's,
        // never tracked — and a right pause can, at any level.
        // The entrance is out whole: a cover still growing has no
        // settled picture to card, and its window-edge touch is
        // not a strip's. No haptic anywhere in this driver: the
        // switcher taps once, when its cards really stand.
        holdEligibleThisTouch = holdSupported && !acceptsWindowEdges
            && (!claimsOnlyStrips || stripEdge(for: touch) != nil)
        return true
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        // The switcher owns this finger now; the picture under the
        // cards is springing back on the system's own, and a moved
        // frame fed into a cancelled recognizer could only fight it.
        if holdConsumed { return }
        // 只跟着开始跟踪的那根手指，别的手指移动一律忽略。
        // A pending touch (rejected touch-down frame) is
        // followed the same way: its first good sample
        // below claims it.
        guard let tracked = touches.first(where: {
            $0 === trackedTouch || $0 === pendingTouch
        }) else { return }
        // Every sample the system coalesced into this delivery,
        // in the order the finger made them -- but read whole
        // into values before any of them is replayed. Reading
        // each coalesced touch's location inside the replay
        // re-asked the hierarchy after the previous sample's
        // callbacks (intent, began, the dwell) had already
        // changed it, so later samples were converted through
        // a tree that no longer stood where the finger made
        // them. The snapshot is the delivery as it arrived;
        // geometry, velocity and the dwell then consume the
        // full sequence from it, while the system is handed
        // only the first eligible began and one final changed
        // carrying the sequence's last geometry -- a changed
        // per intermediate sample dispatched the dismissal
        // through frames no display ever showed.
        let coalesced = event.coalescedTouches(for: tracked)
        let sequence: [UITouch] = (coalesced?.isEmpty == false)
            ? coalesced! : [tracked]
        let snapshot: [(reading: EdgePinchTouchSample, timestamp: TimeInterval)] =
            sequence.compactMap { sample in
                self.sample(of: sample).map { ($0, sample.timestamp) }
            }
        var startIndex = 0
        if trackedTouch == nil, pendingTouch === tracked {
            // The first good moved sample claims and
            // initializes the pending touch whole; samples
            // behind it replay as its moved frames. No
            // good sample yet: it stands pending, not dead.
            guard let window,
                  let goodIndex = snapshot.firstIndex(where: {
                      $0.reading.point != nil
                  }),
                  let point = snapshot[goodIndex].reading.point
            else { return }
            let edge = pendingEdge
            guard claimTouch(tracked, point: point,
                             timestamp: snapshot[goodIndex].timestamp,
                             entranceEdge: edge, window: window,
                             event: event) else {
                pendingTouch = nil
                pendingEdge = nil
                return
            }
            startIndex = goodIndex + 1
        }
        var changedPending = false
        for (index, entry) in snapshot.enumerated().dropFirst(startIndex) {
            // A sample can end the tracking it stands in -- the
            // pinch abandonment, the cards taking the finger --
            // and the samples behind it belong to a gesture
            // this driver no longer owns.
            if holdConsumed || trackedTouch !== tracked { return }
            switch processMovedSample(entry.reading, timestamp: entry.timestamp,
                                      coalescedIndex: index,
                                      coalescedCount: snapshot.count,
                                      with: event) {
            case .geometry:
                changedPending = true
            case .began:
                // The began just dispatched carries this
                // sample's geometry whole; only geometry
                // after it owes a changed.
                changedPending = false
            case .rejected, .gated:
                break
            case .abandoned:
                return
            }
        }
        if changedPending, hasBegun, !holdConsumed,
           trackedTouch === tracked {
            if state == .began || state == .changed {
                state = .changed
            }
            // Terminal under the replay's own callbacks
            // (UIKit removed the state under a begun drag,
            // Settings/Sources above all): no changed can
            // be dispatched, but the drag rides to its
            // release decision whole -- settling it here
            // as a spring-back stole homes the hand had
            // already made.
        }
    }

    /// What one replayed sample did, for the dispatch
    /// coalescing above: geometry after began owes the
    /// sequence one final changed; a began dispatched
    /// itself owes nothing.
    enum MovedOutcome {
        case rejected, gated, began, geometry, abandoned
    }

    /// The recognizer is already terminal while an
    /// unbegun touch still stands tracked: UIKit moved
    /// its state on -- arbitration, removal, a reset
    /// under the touch -- before this driver ever began,
    /// so there is no drag to ride and no outcome to
    /// compute; the touch is abandoned before driving.
    /// A begun drag is never settled here: terminal
    /// state under it (UIKit removing the state under
    /// Settings/Sources' follow-finger above all) still
    /// rides to the release decision whole, where a
    /// committed outcome sets the landing geometry and
    /// reports onCommitted/onEnded, and only a
    /// spring-back outcome settles as one. `.ended` is
    /// exempt throughout: the system already delivered
    /// it, and the release outcome stands beside that
    /// delivery.
    func settleZombie() {
        guard !hasBegun else { return }
        cancelDwell(reason: "recognizer terminal")
        // Not the cards, armed or not: the window warmed at
        // began goes with this touch.
        holdArmed = false
        HomeAppSwitcher.cancelPrewarmedWindow()
        abandonBeforeDriving()
        diagFlush("zombie")
    }

    func recordDiagFrame(point: CGPoint, rawPoint: CGPoint,
                         coalescedIndex: Int, coalescedCount: Int,
                         rejected: Bool, travel: CGFloat) {
        guard diagnosticEnabledThisTouch, diagFrames.count < 12 else { return }
        diagFrames.append(DiagFrame(
            index: diagFrames.count, state: state.rawValue,
            scale: currentScale, translation: currentTranslation,
            reported: reportedPoint, velocity: currentVelocity,
            travel: travel, point: point, rawPoint: rawPoint,
            coalescedIndex: coalescedIndex,
            coalescedCount: coalescedCount, rejected: rejected))
    }

    /// One moved sample of the tracked finger, whole: the gates,
    /// the geometry, the velocity samples and the dwell,
    /// exactly as a lone `touchesMoved` delivery always ran
    /// them. The state dispatch is the caller's coalescing:
    /// a began dispatches here, where it becomes eligible,
    /// and changed frames only report their geometry.
    private func processMovedSample(_ reading: EdgePinchTouchSample,
                                    timestamp: TimeInterval,
                                    coalescedIndex: Int,
                                    coalescedCount: Int,
                                    with event: UIEvent) -> MovedOutcome {
        guard let window, let edge = startEdge else { return .gated }
        // A rejected frame is skipped whole -- no geometry,
        // no dispatch, no velocity sample, no dwell -- and
        // only its diagnostic stands. The last good frame
        // remains the picture the hand holds.
        guard let point = reading.point else {
            // A rejected frame cancels the dwell: the hand
            // cannot be read as still through a frame the
            // system distorted, and a timer armed before
            // it must not fire the pause off geometry no
            // finger reported.
            cancelDwell(reason: "rejected frame")
            let travel = max(0, outwardTravel(edge: edge,
                                              from: startPoint,
                                              to: latestPoint))
            recordDiagFrame(point: latestPoint, rawPoint: reading.rawPoint,
                            coalescedIndex: coalescedIndex,
                            coalescedCount: coalescedCount,
                            rejected: true, travel: travel)
            return .rejected
        }
        // Terminal before this frame drives anything: an
        // unbegun touch settles now, never geometry into
        // a dead recognizer. A begun drag rides whole --
        // its geometry keeps following the finger and the
        // release decides -- and `.ended` is exempt, the
        // system having already delivered it. An armed
        // pause is exempt while the finger stands: its
        // release still commits the cards whole, the
        // hold's own no-state-gate lesson.
        if !hasBegun,
           state == .cancelled || state == .failed,
           !holdArmed, !holdConsumed {
            settleZombie()
            return .abandoned
        }
        latestPoint = point
        let time = timestamp
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        // Intent, guest only, once: inboard past a tap's
        // wander at the swipe's angle, before the begin
        // gate below can begin this driver on this same
        // move. The owner arms its swap here; a tap that
        // never travels this far never arms anything.
        if claimsOnlyStrips, !hasBegun, !intentReported {
            let inboard = outwardTravel(edge: edge, from: startPoint,
                                        to: point)
            let angled = edge == .bottom
                ? abs(dy) > abs(dx) * 0.8
                : abs(dx) > abs(dy) * 0.8
            if inboard > Self.intentTravel, angled {
                intentReported = true
                onTouchIntent?()
            }
        }
        let width = max(window.bounds.width, 320)
        let height = max(window.bounds.height, 320)
        let pivotPoint = pivot(for: edge, width: width, height: height)
        // The centroid never moves for the whole swipe: the edge the
        // finger came from, at the height it landed. On device the
        // interaction plainly anchors on the centroid it is handed at
        // began and does not re-read it while changing — mirroring the
        // finger's vertical offset into the centroid (with translation
        // y cleared) left the shrunken screen unable to move up or
        // down at all, however far the hand travelled. Vertical
        // following therefore belongs in the translation, the one
        // input proven to move the picture (see `fittedTranslation`),
        // and a centroid that stays put is also the fixed pivot that
        // translation is fitted against.
        reportedPoint = pivotPoint

        let isInboard: Bool
        switch edge {
        case .right:
            // Over the section index, the ANGLE is the ordinary
            // page's own again, and that is the fix, not a
            // loosening for its own sake. The first version asked
            // 12 points and |dx| > 1.1|dy| CUMULATIVE from
            // touch-down -- and cumulative is what made it hard
            // on device (2026-12-21): a thumb leaving the right
            // rim travels an arc, down or up as it comes across,
            // and any swipe steeper than about 42 degrees, or one
            // whose first frames slid a little along the letters
            // before turning across, could travel the whole
            // screen without the ratio ever coming true, because
            // the early vertical is never given back. The
            // ordinary pages prove 0.8 daily against a vertical
            // scroll on this very rim, and a scrub down the
            // letters is that scroll: its dy grows by hundreds
            // while its inboard drift stays a thumb's few points,
            // so the same angle refuses it whole. The inboard
            // slop this page used to ask on top (8 points, 3 on
            // the outermost 18) is gone: it was the last way this
            // rim differed from an ordinary page's in the hand,
            // and the audit that found the veto and the failure
            // requirement (see `AppsSectionIndexEdge`) left it
            // with nothing to protect — a letter tapped moves
            // less than this page's 3. What stays is the arc's
            // rescue: 28 points plainly inboard at better than
            // 0.55 of the vertical is a hand coming across however
            // it started -- a scrub that drifted 28 inboard has
            // travelled far past 51 down the letters by then and
            // still refuses. Until one of these is true the index
            // is never touched, delayed or required to fail, so
            // its scrub and haptics stay the system's whole.
            if startOverSectionIndex {
                if !hasBegun {
                    indexDiagMoves += 1
                    if -dx > indexDiagMaxInboard {
                        indexDiagMaxInboard = -dx
                        indexDiagDyAtMax = dy
                    }
                }
                isInboard = (dx < -3 && abs(dx) > abs(dy) * 0.8)
                    || (dx < -28 && abs(dx) > abs(dy) * 0.55)
            } else {
                isInboard = dx < -Self.beginTravel && abs(dx) > abs(dy) * 0.8
            }
        case .left:
            isInboard = dx > Self.beginTravel && abs(dx) > abs(dy) * 0.8
        case .bottom:
            // Up from the bottom rim at the edges' own angle:
            // a tab bar's sideways scrub or a scroll starting
            // in the rim travels across or down and never
            // begins this; a hand coming up plainly does.
            isInboard = dy < -Self.beginTravel && abs(dy) > abs(dx) * 0.8
        }
        if !isInboard, !hasBegun {
            currentTranslation = CGPoint(x: dx * zoomTuning.followRatio,
                                         y: dy * zoomTuning.followRatio)
            return .gated
        }
        // Once begun, every move is driven, horizontal or not. This
        // gate used to return here for a begun swipe too, values
        // updated but no changed ever dispatched, so the moment the
        // hand travelled more up or down than across — exactly the
        // move that should carry the shrunken screen with it — the
        // system simply stopped hearing from the finger. Pulling
        // back toward the edge was silenced the same way, freezing
        // the scale wherever the last horizontal frame left it
        // instead of growing the screen back to full.

        if !hasBegun {
            // 还没开始驱动系统前，如果第二根手指也在场就是双指捏合，安静放弃。
            if (event.allTouches?.count ?? 0) > 1 {
                abandonBeforeDriving()
                return .abandoned
            }
            if let systemPinch, systemPinch.numberOfTouches > 1
                || systemPinch.state == .began || systemPinch.state == .changed {
                abandonBeforeDriving()
                return .abandoned
            }
            // The claim is re-asked where it is made, not only
            // where the finger landed: a push queued or run
            // under this still-unbegun touch (the other hand's
            // row tap, a replay landing) makes the left edge
            // the back swipe's from that instant, and beginning
            // the shrink over it is the sideways slide. Right
            // edge and guest are untouched -- theirs is the
            // home/multitask edge at every level.
            if edge == .left, logicalPushBlocksLeftEdge {
                LCNavLog("[LCNav] driver left claim abandoned label=%@: logical push stood up under the touch",
                         diagnosticLabel)
                abandonBeforeDriving()
                return .abandoned
            }
            // Built-in pages wait 45ms (or travel plainly across)
            // before taking over: a real pinch's second finger
            // almost always lands within 20-40ms, so the driver
            // never begins only to be stolen from, jumping the
            // system's dismissal. A guest strip is exclusive --
            // no second finger can land over it, and the checks
            // above already refuse a system pinch in flight --
            // so a strip touch does not wait at all once the
            // direction gate above has plainly read across.
            // The entrance's window-edge touch keeps the wait:
            // it stands on the window like a built-in page's.
            // Over the letters, 10 points of already-angled
            // travel is intent enough to not wait the pinch gate
            // out: the index recognised at touch-down, and every
            // frame spent still-possible is a frame arbitration
            // can still take. Ordinary built-in pages keep 16:
            // past `beginTravel` alone, a pinch's first finger
            // could begin this driver inside the 45ms before
            // its second finger lands.
            let guestStripTouch = claimsOnlyStrips && !acceptsWindowEdges
            if !guestStripTouch,
               time - startTimestamp < 0.045
                && abs(dx) < (startOverSectionIndex ? 10 : 16) {
                currentTranslation = CGPoint(x: dx * zoomTuning.followRatio,
                                         y: dy * zoomTuning.followRatio)
                return .gated
            }
        }

        samples.append((time, point))
        while let first = samples.first, time - first.time > 0.06 { samples.removeFirst() }

        // Outward only, signed by the edge: identical to `abs(dx)` for
        // every frame of a swipe heading across, but a hand pulled
        // back past where it landed now reads as no travel and a
        // scale of 1, instead of shrinking the screen again on the
        // wrong side of its own starting point.
        let travel = max(0, outwardTravel(edge: edge, from: startPoint,
                                          to: point))
        // Constant, modest shrink: the screen follows the finger through the
        // translation, and the pivot adds a steady fraction of opposite-side
        // drift for the whole swipe.
        currentScale = max(zoomTuning.minimumScale, 1 - travel / width * shrinkPerWidth)
        // The system applies the shrink around the pivot and then adds the
        // translation. Left unbounded, translation + pivot push the whole
        // screen off the display halfway through a long swipe, which also
        // made the release bounce. Fit the translation to the remaining room
        // so even the smallest style stays wholly on screen, pinned near the
        // far side, while still following the finger as far as it can.
        currentTranslation = fittedTranslation(
            dx: dx,
            dy: dy,
            scale: currentScale,
            edge: edge,
            anchorX: pivotPoint.x, anchorY: pivotPoint.y,
            width: width, height: height)
        if let last = samples.last, let first = samples.first, last.time - first.time > 0.008 {
            // Signed by the swipe direction so pulling back toward the edge
            // reports opening velocity and can cancel the dismissal.
            // The span the speed is read against stays the width
            // on every rim, the tuning's own unit (shrink per
            // screen-width, release line in widths a second), so
            // the same hand at the same speed in points reads
            // the same velocity -- and the same release decision
            // -- from the bottom as from either edge.
            let outward = outwardTravel(edge: edge, from: first.point,
                                        to: last.point)
            let dt = CGFloat(last.time - first.time)
            let speed = outward / dt
            currentVelocity = -(speed / width) * shrinkPerWidth
        } else {
            currentVelocity = 0
        }
        // Translation velocity is the fitted translation's
        // own finite difference over the same window: the
        // picture the system is landing moved at this speed,
        // y weighted and clamped as shown, x parked as shown.
        refreshTranslationVelocity(at: time)
        var beganThisSample = false
        if !hasBegun {
            beganThisSample = true
            hasBegun = true
            springBackInFlight = false
            // The dismissal gives the presenting root back; the
            // one live blur layer is re-placed over it at the
            // hand's first move, where the setting allows, and
            // follows it into the system's transition container,
            // so the screen shrinks over a blurred desktop.
            if HomeWallpaperLayer.zoomBlurEnabled {
                HomeWallpaperLayer.setDesktopBlur(true, duration: 0.18)
            } else {
                // Clear and in place from the first move, so a
                // pause haptic can blur gradually instead of
                // inserting a layer and animating it in one
                // breath, which landed whole in one frame.
                HomeWallpaperLayer.warmDesktopBlur()
            }
            // The cards' window landed here too, beside the
            // blur warm, wherever this touch may raise them:
            // a slow slide that never pauses commits the
            // cards at its lift with no pause haptic before
            // it, and a window first stood in that breath
            // composited a frame late -- the desktop flashed
            // whole between cover hidden and cards shown.
            // Clear and touchless, it switches nothing the
            // eye can see; every ending that is not the
            // cards takes it down (`cancelPrewarmedWindow`
            // at each, audited), and the pause haptic's own
            // prewarm stands behind it for a disarm that
            // cancelled this one and then paused again.
            if holdEnabled {
                HomeAppSwitcher.prewarmWindow()
            }
            logAsync("[LCNav] driver began edge=%@ pinchTargets=%@ state=%d scale=%.3f gen=%d",
                  edge.name,
                  pinchTargetsInstalled ? "installed" : "MISSING",
                  state.rawValue, currentScale, touchGeneration)
            // A new swipe invalidates the last one's held
            // geometry at its first frame, in the owner too: the
            // rect noted under a previous pause stood until some
            // later pause or velocity commit overwrote it, and a
            // commit that notes none of its own (a cancelled or
            // reset release) started its card from that stale
            // corner. This swipe notes its own where it arms or
            // commits, or the centred fallback answers honestly.
            onHoldArmedMoved?(currentScale, nil)
            onBegan?()
            // Began carries the finger's real scale, translation and
            // velocity, guest and Settings alike. The guest used to
            // report an identity began (scale 1, no translation) and
            // flush the transaction here, on the theory that its
            // same-event hierarchy swap needed settling before the
            // system anchored — on device the first left swipe still
            // ran to the top-left, and it left the guest the only
            // path whose first frame the system could not read a
            // dismissal from at all (a real pinch that has not moved
            // is also a dismissal that has not started, and whatever
            // the interaction lazily builds on its first began was
            // built from that). The swap itself now happens whole on
            // intent, a move before this event (see
            // LCZoomSnapshotViewController), so this event changes
            // nothing in the hierarchy, exactly as Settings' began
            // never has, and there is nothing left to flush or to
            // disguise.
            if startOverSectionIndex, let indexHitView {
                // The hand has plainly come across, and only now:
                // the letters' chain stopped for the rest of this
                // touch, so a failure requirement held by any of
                // it cannot keep this driver in `.possible`, and
                // the list stops scrubbing under the picture (see
                // `AppsSectionIndexEdge`). Restored in
                // `clearTracking`, every exit alike.
                indexStoppedRecognizers = AppsSectionIndexEdge.stopCompetingRecognizers(
                    over: indexHitView, driver: self,
                    systemPinch: systemPinch, event: event)
            }
            // Terminal under began's own callbacks: the
            // owner was told began and the drag rides to
            // its release decision whole -- no changed can
            // follow a removed state, but the hand's home
            // is still its own to make at the lift.
            // `.ended` likewise stands.
            if state == .possible { state = .began }
            if startOverSectionIndex {
                // The line that convicts whatever is left: began
                // (1) is the swipe working, failed (5) a veto
                // still standing somewhere, possible (0) a
                // requirement still holding — never again a
                // driver silently `hasBegun` over a dead state.
                LCNavLog("[LCNav] apps index driver state after began=%d moves=%d maxInboard=%.0f",
                         state.rawValue, indexDiagMoves, indexDiagMaxInboard)
            }
        }
        // Numbers only, no hierarchy conversions: converting the
        // presented and host frames walked the view tree on each
        // of the gesture's first twelve frames, measuring the
        // hitch into the gesture it was meant to explain.
        recordDiagFrame(point: point, rawPoint: reading.rawPoint,
                        coalescedIndex: coalescedIndex,
                        coalescedCount: coalescedCount,
                        rejected: false, travel: travel)
        // Last, after the geometry stands whole: the dwell
        // reads the finger and changes nothing it was handed.
        updateDwell(point: point, travel: travel)
        return beganThisSample ? .began : .geometry
    }

    /// Translation that keeps the scaled screen inside the display:
    /// horizontally with a small margin, vertically the finger's own
    /// `dy` weighted by the scale the picture currently stands at,
    /// until the shrunken screen's top or bottom would leave the
    /// display. The weighting is the corner fix: an edge swipe is a
    /// horizontal gesture whose thumb travels an arc, and `dy`
    /// followed whole carried that arc's whole downward drift into
    /// the picture while the horizontal fit parked it flush against
    /// the far rim -- a long left-edge swipe ending with the small
    /// picture in the bottom-right corner (and its mirror from the
    /// right), the held rect and the switcher's source card
    /// faithfully starting from that corner. Weighted by scale, the
    /// vertical following is whole while the picture is near full
    /// size and eases off exactly as the picture gets small enough
    /// for a corner to read as one; a deliberate vertical drag
    /// still moves it plainly at every scale, and the sign and the
    /// conversion through `coordinateView` are untouched, so up
    /// and down still match across by construction. The far rim's
    /// margin grows with the shrink for the same reason: a picture
    /// a third of the screen wide parked five points off the rim
    /// is in the corner whatever its height, so the parked place
    /// steps inboard as the picture shrinks.
    ///
    /// `anchorY` must be the fixed pivot the interaction anchored on
    /// at began (`startPoint.y`), never the finger's current height.
    /// Fitting against the moving finger is what ran the screen
    /// backwards on device: every point the hand moved down raised
    /// the anchor, which shrank the room below by that point times
    /// `1 - scale`, so past the clamp the reported y *fell* as the
    /// finger descended. Clearing y and mirroring the centroid
    /// instead only traded backwards for frozen, because the
    /// centroid is not re-read while changing. No vertical margin,
    /// unlike x: the bounds then always contain zero, so a purely
    /// horizontal swipe reports y = 0 at every scale and the screen
    /// never drifts toward the middle on its own.
    func fittedTranslation(dx: CGFloat, dy: CGFloat, scale: CGFloat,
                                   edge: LCEdgeSide,
                                   anchorX: CGFloat, anchorY: CGFloat,
                                   width: CGFloat, height: CGFloat) -> CGPoint {
        // The follow ratio first, the fit after: past 1 the
        // picture simply reaches the parked margin sooner,
        // under 1 it trails the finger the whole way.
        let dx = dx * zoomTuning.followRatio
        let dy = dy * zoomTuning.followRatio
        if edge == .bottom {
            // The same fit turned: vertically with the margin
            // (the picture parks a margin off the top on a
            // deep pull, a margin off the bottom pulled back
            // to its rim, the margin growing with the shrink
            // as the edges' does), horizontally the finger's
            // own `dx` scale-weighted and clamped inside the
            // display, so a thumb arcing sideways on its way
            // up does not carry the small picture into a
            // corner -- the corner fix, transposed whole.
            // `anchorY` is the bottom rim, fixed at began
            // like the edges' `anchorX`; no horizontal margin,
            // so a purely vertical swipe reports x = 0 at
            // every scale and the picture never drifts
            // sideways on its own.
            let marginY = zoomTuning.margin(width: width)
                + (1 - scale) * height * 0.05
                    * min(zoomTuning.marginPoints
                          / HomeZoomAnimationSettings.defaultMarginPoints, 1)
            let minY = marginY - anchorY * (1 - scale)
            let maxY = (height - anchorY) * (1 - scale) - marginY
            let y: CGFloat
            if zoomTuning.allowOffscreen {
                // Only the far side (the top) is let go; the
                // bottom stays parked at the margin.
                y = min(dy, maxY)
            } else {
                y = minY <= maxY ? min(max(dy, minY), maxY) : (minY + maxY) / 2
            }
            let minX = -anchorX * (1 - scale)
            let maxX = (width - anchorX) * (1 - scale)
            let x = min(max(dx * max(scale, 0.35), minX), maxX)
            return CGPoint(x: x, y: y)
        }
        // The shrink's own step inboard, scaled by the margin
        // slider against its default: at the default (and above)
        // it stands whole as it always has, under it it gives
        // back in proportion, and at zero the parked picture
        // really stands on the rim the slider names -- the extra
        // used to stand whole whatever the slider said, so zero
        // still parked some 14 points in at the smallest scale.
        let marginX = zoomTuning.margin(width: width)
            + (1 - scale) * width * 0.05
                * min(zoomTuning.marginPoints
                      / HomeZoomAnimationSettings.defaultMarginPoints, 1)
        let minX = marginX - anchorX * (1 - scale)
        let maxX = (width - anchorX) * (1 - scale) - marginX
        let x: CGFloat
        if zoomTuning.allowOffscreen {
            // Only the far side is let go: the screen may
            // slide out past the rim it is heading for,
            // while the starting side stays parked at the
            // margin, so pulling back past the start still
            // cannot carry it out the wrong way.
            x = anchorX <= width / 2 ? max(dx, minX) : min(dx, maxX)
        } else {
            x = minX <= maxX ? min(max(dx, minX), maxX) : (minX + maxX) / 2
        }
        let minY = -anchorY * (1 - scale)
        let maxY = (height - anchorY) * (1 - scale)
        // Scale-weighted, floored so a deliberate drag at the
        // smallest scale still answers: at the 0.30 floor a
        // 250-point arc drift reports 88, not 250, and the
        // picture ends low on its far side, never in the corner.
        let y = min(max(dy * max(scale, 0.35), minY), maxY)
        return CGPoint(x: x, y: y)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        // A finger we never tracked (e.g. a second finger during an already
        // committed edge swipe) lifting must not finish the gesture.
        guard let touch = touches.first(where: { $0 === trackedTouch }) else {
            if touches.contains(where: { $0 === pendingTouch }) {
                pendingTouch = nil
                pendingEdge = nil
            }
            return
        }
        cancelDwell(reason: "finger lifted")
        // The pause was armed and the hand then carried on
        // fast meaning home, judged whole in
        // `holdReleaseReading` below: the ordinary release
        // owes that hand its close outright, at whatever
        // travel the pause's own gate accepted. Distinct
        // from `pauseTakenBackThisTouch`, which a pull back
        // to the rim also sets and which only suppresses the
        // velocity commit to the cards.
        var pauseCarriedHome = false
        if holdConsumed {
            // Let go over the cards: cleared, and nothing reported.
            // An ended here would settle the cover as a spring-back
            // or a close under a teardown already running.
            hasBegun = false
            clearTracking()
            return
        }
        if holdArmed {
            // The release point read for two questions only —
            // did the hand plainly pull back to the rim in a
            // final frame no moved event carried, or carry on
            // across past the pause meaning home (see
            // `holdReleaseReading`) — never into the geometry:
            // the cards start from the last frame the hand
            // actually held. Anything else, a still lift or a
            // slight drift either way, is the cards. A refusal
            // falls through to the ordinary release below, whole.
            // A rejected release frame reads the last good
            // point whole: its delta from where the pause
            // armed still decides cards, opening or home,
            // instead of the cards answering by default
            // for a hand that had plainly carried on.
            if let edge = startEdge {
                let point = point(of: touch) ?? latestPoint
                let travel = outwardTravel(edge: edge, from: startPoint,
                                           to: point)
                // The rim line as `updateDwell` reads it: the
                // edge-trigger slider's proportion, 10 at default.
                // One reading of this release, both directions,
                // asked once (it logs its own line).
                let rim = zoomTuning.edgeTriggerDistance * 10 / 16
                let reading = travel < rim ? EdgePinchDismissDriver.HoldReleaseReading.cards
                    : holdReleaseReading(edge: edge, point: point,
                                         timestamp: touch.timestamp,
                                         travel: travel)
                if travel < rim {
                    holdArmed = false
                    // The pause claimed no blur; the cover's
                    // stands, un-re-asked (see the disarm in
                    // EdgePinchDismissDriver+Hold).
                    HomeAppSwitcher.cancelPrewarmedWindow()
                    LCNavLog("[LCNav] %@ hold cancelled at release: back on the rim travel=%.0f",
                             diagnosticLabel, travel)
                } else if reading == .opening {
                    // Pulled back from the pause and let go
                    // travelling back: the ordinary release
                    // below springs it whole (its opening
                    // reading reads the same direction), and
                    // the velocity commit must not re-read this
                    // hand as the cards on its way through.
                    pauseTakenBackThisTouch = true
                    holdArmed = false
                    HomeAppSwitcher.cancelPrewarmedWindow()
                } else if reading == .home {
                    pauseTakenBackThisTouch = true
                    pauseCarriedHome = true
                    // Home, through the ordinary release below,
                    // whole — its close is guaranteed by the gate
                    // that just read its own line. The warmed
                    // window goes (`cancelPrewarmedWindow`;
                    // the haptic claimed neither bar nor blur,
                    // so nothing visible answers for it); the blur is NOT
                    // restored here, because that close fades it
                    // out on the dismissal's own clock a breath
                    // later, and asking it up or down first could
                    // only restart or shorten that fade. The
                    // held rect the owner noted while armed is
                    // simply never asked for — the next pause
                    // overwrites it where it arms.
                    holdArmed = false
                    HomeAppSwitcher.cancelPrewarmedWindow()
                }
            }
            if commitHoldOnRelease(source: "ended") {
                hasBegun = false
                diagFlush("hold-release")
                clearTracking()
                return
            }
        }
        let releaseReading = sample(of: touch)
        if let point = releaseReading?.point {
            latestPoint = point
        } else if let releaseReading {
            // A rejected release frame: the last good frame
            // is the release geometry whole, and only the
            // diagnostic records what the system reported.
            let travel = max(0, outwardTravel(edge: startEdge ?? .left,
                                              from: startPoint,
                                              to: latestPoint))
            recordDiagFrame(point: latestPoint,
                            rawPoint: releaseReading.rawPoint,
                            coalescedIndex: 0, coalescedCount: 1,
                            rejected: true, travel: travel)
        }
        // Cancelled/failed under a begun drag -- UIKit
        // removing the state under Settings/Sources'
        // follow-finger above all -- settles nothing
        // here: the release decision below runs whole,
        // a committed outcome sets the landing geometry
        // and reports onCommitted/onEnded, and only a
        // spring-back outcome settles as one. `.ended`
        // is exempt likewise: the system already
        // delivered it, and the outcome stands beside
        // that delivery.
        // `hasBegun` alone, never the recognizer's state besides: a state
        // the system had already moved on (failed, reset under the finger)
        // used to swallow the release whole, leaving the guest cover with
        // an unsettled interaction, a hidden live scene and no fallback.
        if hasBegun {
            // The guest cover's own measure of the swipe, taken before
            // anything below touches the velocity: progress over the
            // span its fallback was tuned against, and the hand's real
            // release velocity.
            var outcome: HomeEdgeReleaseOutcome = .springBack
            var releaseVelocity = currentVelocity
            var crossPageTook = false
            if let window, let edge = startEdge {
                let width = max(window.bounds.width, 320)
                let height = max(window.bounds.height, 320)
                let dx = latestPoint.x - startPoint.x
                let dy = latestPoint.y - startPoint.y
                // Outward, signed, as in touchesMoved: a hand pulled
                // back to the edge it came from has travelled nothing,
                // whatever side of its landing point it stops on.
                let travel = max(0, outwardTravel(edge: edge,
                                                  from: startPoint,
                                                  to: latestPoint))
                // The natural values where the finger actually left,
                // which a fast hand can be a frame past its last moved
                // event: the same scale and fitted translation the
                // drag itself would have reported there, centroid
                // still on its edge at the height it landed.
                // The hand's real release velocity, release point
                // included and only the last ~60ms: averaging 100ms
                // (landing included) diluted a flick to a drag, and
                // the last moved event can be a frame stale.
                samples.append((touch.timestamp, latestPoint))
                while let first = samples.first, touch.timestamp - first.time > 0.06 { samples.removeFirst() }
                if samples.count > 1,
                   let last = samples.last, let first = samples.first,
                   last.time - first.time > 0.008 {
                    let dt = CGFloat(last.time - first.time)
                    let outwardDelta = outwardTravel(edge: edge,
                                                     from: first.point,
                                                     to: last.point)
                    currentVelocity = -((outwardDelta / dt) / width) * shrinkPerWidth
                    releaseVelocity = currentVelocity
                } else {
                    // One point, or a span too short to
                    // read: velocity zero, never a stale
                    // flick standing from an older frame.
                    currentVelocity = 0
                    releaseVelocity = 0
                }
                currentScale = max(zoomTuning.minimumScale, 1 - travel / width * shrinkPerWidth)
                let pivotPoint = pivot(for: edge, width: width, height: height)
                currentTranslation = fittedTranslation(
                    dx: dx, dy: dy, scale: currentScale,
                    edge: edge,
                    anchorX: pivotPoint.x, anchorY: pivotPoint.y,
                    width: width, height: height)
                // Translation velocity from the fitted
                // translation actually shown, the release
                // frame appended unconditionally -- a
                // rejected release still appends the last
                // good geometry at the lift's own time, so
                // freshness is read whole and a still hand
                // reads zero instead of an older window's
                // velocity standing. No correction layer
                // at the commit: the number is the
                // picture's own motion by construction, x
                // parked and y weighted as shown.
                refreshTranslationVelocity(at: touch.timestamp)
                // The release reads one number: the hand's
                // speed at the lift. Faster than the tuning's
                // line goes home, slower raises the cards,
                // wherever the hand let go -- distance no
                // longer votes, so no combination of travel
                // and tempo falls between lanes into a
                // spring-back nobody meant (the slow drag let
                // go a fifth in, short of every home lane and
                // past the cards', was exactly that dead
                // band, and no slider setting closed it).
                // Two readings stand before the line, both
                // the hand taking the swipe back: let go
                // inside a landing finger's wander (twelve
                // points, well inside the smallest deliberate
                // swipe, read off the travel at release so a
                // drag halfway across and back to the edge
                // springs back whole), or plainly travelling
                // back toward the rim at the lift. A pause
                // carried home has already been judged whole
                // above and owes its close outright. A cover
                // with no switcher door (an app's settings,
                // an iPad) has no cards for a slow hand to
                // raise, so past the wander it goes home at
                // any speed; a switcher that refuses the
                // cards falls through to that same close, so
                // a refusal costs the hand nothing.
                let switcherDoor = holdEnabled
                let openingAtRelease = !pauseCarriedHome
                    && decisionVelocity(currentVelocity) >= 0.35
                let fastAtRelease = decisionVelocity(currentVelocity)
                    <= -zoomTuning.releaseVelocity
                var goesHome = pauseCarriedHome
                if !goesHome, travel >= 12, !openingAtRelease {
                    if fastAtRelease || !switcherDoor {
                        goesHome = true
                    } else {
                        armedScale = currentScale
                        armedEdge = edge
                        armedRect = heldRect()
                        onHoldArmedMoved?(currentScale, armedRect)
                        if commitSwitcherOnRelease(source: "velocity") {
                            hasBegun = false
                            diagFlush("velocity-commit")
                            clearTracking()
                            return
                        }
                        goesHome = true
                    }
                }
                let committed = goesHome
                if committed {
                    outcome = .close
                    // Home for good: the blurred desktop clears
                    // on the dismissal's own clock, so the icon
                    // lands on the sharp desktop. A spring-back
                    // leaves it standing, as the cover does.
                    HomeWallpaperLayer.setDesktopBlur(false, duration: 0.45)
                    // Home, but perhaps not to an icon on this
                    // glass: the owner is asked once, with the
                    // geometry the hand just left the picture at,
                    // and only a plain cross-page answer takes
                    // the close from the system. Everything else
                    // — the icon here, in the dock, in a folder,
                    // nobody sure — falls through to the accepted
                    // close below, mathematics untouched.
                    crossPageTook = onCrossPageClose?(heldRect()) == true
                    if crossPageTook {
                        logAsync("[LCNav] %@ release edge=%@ travel=%.0f scale=%.3f decision=cross-page-shrink-fade",
                                 diagnosticLabel, edge.name,
                                 travel, currentScale)
                    } else {
                        // The final geometry stands until the
                        // next claimed touch, as a spring-back's
                        // does: the landing reads scale,
                        // translation and location from here,
                        // and `reset` zeroing them at the ended
                        // was the commit path's asymmetry --
                        // location fell back to (0,0) mid-flight.
                        landingGeometryInFlight = true
                        onCommitted?()
                        currentVelocity = min(currentVelocity, -2.5)
                        // The tell whole: the system reads the
                        // transform recognizer's translation
                        // velocity beside the pinch velocity,
                        // and forcing only the pinch left a
                        // medium hand's real translation speed
                        // standing for the system to project a
                        // cancel from -- slow went to the cards
                        // around it, fastest passed on its own
                        // numbers, medium sprang back. Force
                        // the same closing speed in points:
                        // currentVelocity = -(speed/width)*shrink
                        // at -2.5 is speed 2.5*width/shrink.
                        let forcedSpeed = 2.5 * width
                            / max(zoomTuning.shrinkPerWidth, 0.01)
                        switch edge {
                        case .left:
                            currentTranslationVelocity.x = max(
                                currentTranslationVelocity.x, forcedSpeed)
                        case .right:
                            currentTranslationVelocity.x = -max(
                                -currentTranslationVelocity.x, forcedSpeed)
                        case .bottom:
                            // Up is the closing direction, said in
                            // the axis the hand actually travelled.
                            currentTranslationVelocity.y = -max(
                                -currentTranslationVelocity.y, forcedSpeed)
                        }
                        logAsync("[LCNav] %@ release edge=%@ travel=%.0f scale=%.3f v=%.2f tv=(%.0f,%.0f) decision=close-now",
                                 diagnosticLabel, edge.name,
                                 travel, currentScale, currentVelocity,
                                 currentTranslationVelocity.x, currentTranslationVelocity.y)
                    }
                } else {
                    outcome = .springBack
                    logAsync("[LCNav] %@ release edge=%@ travel=%.0f scale=%.3f v=%.2f decision=spring-back",
                             diagnosticLabel, edge.name,
                             travel, currentScale, currentVelocity)
                }
            } else {
                reportedPoint = latestPoint
            }
            if crossPageTook {
                // As an accepted pause: the owner's picture
                // committed to the render server first, then
                // this driver cancelled at rest, so the system
                // springs the hidden cover back unseen rather
                // than flying it to another page, and no ended
                // is reported for a finger the owner now owns.
                // Home by the cross-page door, not the cards:
                // the warmed window goes.
                HomeAppSwitcher.cancelPrewarmedWindow()
                CATransaction.flush()
                currentVelocity = 0
                currentTranslationVelocity = .zero
                landingGeometryInFlight = true
                // Settled before the dispatch, as every terminal
                // door below: `hasBegun` standing is the one
                // record that the owner is still owed an outcome
                // (see `reset`), and this door owes none -- the
                // owner took the close whole.
                hasBegun = false
                if state == .possible || state == .began || state == .changed {
                    state = .cancelled
                }
                diagFlush("cross-page")
                clearTracking()
                return
            }
            // The owner is told below, after the dispatch, with
            // this outcome; `hasBegun` settles first so a reset
            // arriving inside the dispatch cannot also report a
            // spring-back for a gesture already answered.
            hasBegun = false
            if outcome == .springBack {
                // A cancellation at rest, exactly as an accepted
                // pause hands the system: an `ended` carrying the
                // hand's real closing velocity and a shrunken
                // scale left the system's own threshold free to
                // finish a swipe this driver had just kept --
                // one decision, made above, and the system is
                // told that one. It springs the picture back
                // from rest, as it does under the cards.
                currentVelocity = 0
                currentTranslationVelocity = .zero
                springBackInFlight = true
                landingGeometryInFlight = false
                // The root is about to be given back to the
                // window; the blur's placement follow from
                // began must not chase it there mid-spring,
                // reparenting the effect view and rebuilding
                // its animator round the returning picture.
                // The layer stands where it is; the next
                // began re-places it before anything shrinks.
                HomeWallpaperLayer.cancelDesktopBlurPlacementFollow()
                // Terminal from `.possible` too: a begun swipe
                // whose state the system had already moved on
                // (reset under the finger) still owes the
                // pinch targets their cancelled, or the
                // interaction stands begun under the next
                // swipe and anchors it on this one's geometry.
                if state == .possible || state == .began || state == .changed {
                    state = .cancelled
                }
            } else if state == .possible || state == .began || state == .changed {
                if state == .began || state == .changed {
                    // The landing's last frame, dispatched before
                    // the ended that closes on it: the values
                    // above were recomputed at the release point,
                    // a frame past the last moved event a fast
                    // hand can be, and an ended alone left the
                    // system to start its zoom home from that
                    // stale frame -- or from wherever its own
                    // reading of the ended put it. One changed
                    // carrying the release geometry, velocity and
                    // centroid whole, then the ended on the same
                    // numbers: the picture the hand let go of is
                    // the picture that lands in the icon.
                    state = .changed
                }
                state = .ended
            }
            // Home or spring-back, either way not the cards:
            // the warmed window goes before the owner hears
            // the outcome, so nothing it stands up in answer
            // can be read as standing in that window.
            HomeAppSwitcher.cancelPrewarmedWindow()
            onEnded?(outcome, releaseVelocity)
        } else {
            // A tap, or a hold that never swiped: whatever the
            // touch armed on intent goes back before anything
            // else reads state; a plain tap armed nothing.
            logSectionIndexRefusal("ended")
            HomeAppSwitcher.cancelPrewarmedWindow()
            onTouchAbandoned?()
        }
        diagFlush("ended")
        clearTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        // The tracked finger's cancellation only, guest and
        // built-in alike -- the identity `touchesEnded` has
        // always asked. A built-in driver stands on the window
        // and is offered every cancellation on it (a scroll
        // view taking its touches back, a second finger the
        // system drops): answering one of those cancelled the
        // swipe under the finger still driving it, cleared its
        // tracking, and left that finger's moves and lift
        // unheard -- the edge dead mid-drag, the picture
        // springing under a hand still holding it.
        guard let trackedTouch, touches.contains(trackedTouch) else {
            if touches.contains(where: { $0 === pendingTouch }) {
                pendingTouch = nil
                pendingEdge = nil
            }
            return
        }
        cancelDwell(reason: "touch cancelled")
        // A cancelled touch is a lifted one for an armed pause:
        // the system taking the finger (its own interaction
        // settling, a recognizer above cancelling) must not be
        // one more door the cards are swallowed through. Only a
        // refusal falls through to the ordinary cancelled below.
        if commitHoldOnRelease(source: "cancelled") {
            hasBegun = false
            clearTracking()
            return
        }
        if holdConsumed {
            hasBegun = false
            clearTracking()
            return
        }
        if hasBegun {
            // A cancellation at rest, exactly as the
            // spring-back release hands it: this path used
            // to cancel carrying the hand's closing
            // velocity whole, so the system was told
            // "cancelled, still flying shut" and could
            // finish or overshoot a dismissal the finger
            // never committed -- the picture flashing
            // toward closed and back on a swipe in and
            // back out that the system, not the hand,
            // cancelled. One decision, at rest.
            currentVelocity = 0
            currentTranslationVelocity = .zero
            springBackInFlight = true
            landingGeometryInFlight = false
            // As the spring-back release: no placement
            // follow chasing the root back mid-spring.
            HomeWallpaperLayer.cancelDesktopBlurPlacementFollow()
            hasBegun = false
            if state == .possible || state == .began || state == .changed {
                state = .cancelled
            }
            HomeAppSwitcher.cancelPrewarmedWindow()
            onEnded?(.springBack, 0)
        } else if trackedTouch != nil {
            // Cancelled before ever beginning, over the letters:
            // the one line that convicts arbitration outright if
            // it is arbitration, moves and all.
            logSectionIndexRefusal("cancelled")
            HomeAppSwitcher.cancelPrewarmedWindow()
            onTouchAbandoned?()
        }
        diagFlush("cancelled")
        clearTracking()
    }

    override func reset() {
        super.reset()
        cancelDwell()
        // Who still owes the owner an outcome, read before
        // anything below clears it. Every ordinary door --
        // ended, cancelled, the cards, cross-page, a new
        // presentation -- settles `hasBegun` before it
        // dispatches its terminal state, so a reset that finds
        // it standing is a gesture no release ever answered:
        // arbitration took the recognizer, or it was removed
        // from its window, under a finger whose lift this
        // driver will now never hear (`touchesEnded` asks for
        // the tracked touch, and the tracking is cleared
        // below). Left unreported, the owner stood armed over
        // it -- guest paused, controls aside, interaction
        // unsettled -- until a later swipe's intent settled it
        // as stale: the edge that stopped answering after a
        // few swipes. The reset that kills the gesture settles
        // it, here, as the spring-back it is. An armed pause
        // is the fallback's below, and a consumed hold is the
        // switcher's; neither is reported twice.
        let orphanedBegun = hasBegun && !holdArmed && !holdConsumed
        let orphanedIntent = !hasBegun && intentReported
            && trackedTouch != nil && !holdConsumed
        let generation = touchGeneration
        // An armed pause stands through the reset, and is
        // committed a runloop later if no ended/cancelled ever
        // came for it: reset is UIKit tidying a terminal
        // recognizer, and clearing the flag here was a second way
        // a felt pause could vanish before any release path read
        // it. The ordinary paths clear it in the commit itself,
        // so this breath then finds nothing; a new touch clears
        // it where it lands. A refusal here still settles the
        // owner, whom no release ever told.
        if holdArmed {
            DispatchQueue.main.async { [weak self] in
                // This touch's pause only: a new claimed touch
                // in between advanced the generation and owns
                // the driver now, whatever its own flags say.
                guard let self, self.holdArmed,
                      self.touchGeneration == generation else { return }
                if !self.commitHoldOnRelease(source: "reset-fallback") {
                    HomeAppSwitcher.cancelPrewarmedWindow()
                    self.onEnded?(.springBack, 0)
                }
            }
        }
        // `holdConsumed` stands through the reset UIKit runs after
        // the hold's own cancelled: this driver dies with its cover
        // under the cards, and must not come back eligible first.
        diagFlush("reset")
        clearTracking()
        hasBegun = false
        // Mid-spring-back the values are the gesture, as
        // they are mid-release-completion above: UIKit
        // resets this recognizer the moment the cancelled
        // lands, while the system's spring is still
        // flying the picture back and may still read
        // scale/translation from here. Zeroing them in
        // that breath snapped the picture to full size
        // for a frame inside its own spring -- the flash
        // on sliding in and back out. They stand until
        // the next touch lands and re-initialises them
        // whole in `touchesBegan`; nothing else reads
        // them between gestures.
        sectionIndexShowingAtClaim = nil
        if !springBackInFlight, !landingGeometryInFlight {
            currentScale = 1
            currentVelocity = 0
            currentTranslation = .zero
            startEdge = nil
            hasLocation = false
        }
        // `startEdge` stands with the values above through
        // the spring: it is part of the gesture the system
        // is still reading, and clearing it here while
        // scale/translation stand was the one asymmetry
        // left in this reset. The next touch re-names it
        // where it lands.
        // Last, with the driver already whole for whatever the
        // owner does next: the orphan's outcome, exactly once.
        if orphanedBegun {
            LCNavLog("[LCNav] %@ reset settled an unreported gesture gen=%d; spring-back reported",
                     diagnosticLabel, generation)
            HomeAppSwitcher.cancelPrewarmedWindow()
            onEnded?(.springBack, 0)
        } else if orphanedIntent {
            LCNavLog("[LCNav] %@ reset settled an unreported intent gen=%d; touch abandoned",
                     diagnosticLabel, generation)
            HomeAppSwitcher.cancelPrewarmedWindow()
            onTouchAbandoned?()
        }
    }

    override var scale: CGFloat {
        get { currentScale }
        set { currentScale = newValue }
    }

    // `_UITransformGestureRecognizer` 的 handlePinch: 会读取 translation / rotation
    // 等组合手势属性；补上这些 selector，避免 unrecognized selector 崩溃。
    @objc var translation: CGPoint {
        get { translation(in: coordinateView) }
        set { currentTranslation = newValue }
    }

    @objc func translationInView(_ view: UIView?) -> CGPoint {
        translation(in: view)
    }

    /// Reports the translation in the requested view's coordinate space. The
    /// SwiftUI-hosted Settings/Sources view is vertically flipped, so returning
    /// the window-space y directly made the zoomed screen move opposite the
    /// finger vertically while horizontal movement stayed correct.
    func translation(in view: UIView?) -> CGPoint {
        diagRecordGetter("translation", view: view)
        guard let window, let view, view !== window else { return currentTranslation }
        return converted(.translation, in: view)
    }

    @objc func setTranslation(_ translation: CGPoint, in view: UIView?) {
        currentTranslation = translation
    }

    @objc var rotation: CGFloat {
        get { 0 }
        set { _ = newValue }
    }

    @objc func velocityInView(_ view: UIView?) -> CGPoint {
        // The finger's own velocity, correct sign per edge, converted
        // through the requested view like the translation is.
        guard let window, let view, view !== window else { return currentTranslationVelocity }
        return converted(.velocity, in: view)
    }

    override var velocity: CGFloat {
        get { currentVelocity }
    }

    override var numberOfTouches: Int {
        // Two through the spring-back as under the finger:
        // `touchesEnded` clears the tracked touch in the
        // same breath it hands the system its cancelled,
        // so this read 0 for the whole spring while scale,
        // translation and location still stood as the
        // gesture's -- one input collapsing under an
        // animation still reading the others. The next
        // touch clears the flag where it lands.
        get { trackedTouch != nil || springBackInFlight
            || landingGeometryInFlight ? 2 : 0 }
    }

    override func location(ofTouch touchIndex: Int, in view: UIView?) -> CGPoint {
        // 和 3.8.88 一样：只要收到过触摸，结束时也持续返回最后的手指位置。
        // 松手后系统收尾动画仍会读取这个位置来决定图标落点，结束后清掉
        // 就会退回 super（0,0 左上角），让缩回图标的动画变得很别扭。
        diagRecordGetter("locationOfTouch", view: view)
        guard hasLocation, let window else { return super.location(ofTouch: touchIndex, in: view) }
        guard let view, view !== window else { return reportedPoint }
        return converted(.location, in: view)
    }

    override func location(in view: UIView?) -> CGPoint {
        diagRecordGetter("location", view: view)
        guard hasLocation, let window else { return super.location(in: view) }
        guard let view, view !== window else { return reportedPoint }
        return converted(.location, in: view)
    }
}
