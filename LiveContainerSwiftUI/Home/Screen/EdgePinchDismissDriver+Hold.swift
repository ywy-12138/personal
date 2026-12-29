//
//  EdgePinchDismissDriver+Hold.swift
//  LiveContainerSwiftUI
//

import UIKit

/// One touch reading at the driver's input definition: the
/// bounded point consumers may use, the raw point the system
/// reported, and whether the frame was rejected whole as a
/// distorted reading (see `sample(of:in:)`).
struct EdgePinchTouchSample {
    let point: CGPoint?
    let rawPoint: CGPoint
    let rejected: Bool
}

extension EdgePinchDismissDriver {
    func cancelDwell(reason: String? = nil) {
        if dwellAnchor != nil, let reason {
            logAsync("[LCNav] %@ hold dwell cancelled: %@", diagnosticLabel, reason)
        }
        dwellGeneration += 1
        dwellWork?.cancel()
        dwellWork = nil
        dwellAnchor = nil
    }

    /// One moved frame's worth of dwell, after the frame itself has
    /// been driven. No log here, armed or re-anchored: a log line
    /// opens and closes a file, and this runs inside the gesture
    /// it would be describing.
    func updateDwell(point: CGPoint, travel: CGFloat) {
        guard hasBegun, holdEnabled, !holdConsumed else {
            if dwellAnchor != nil { cancelDwell() }
            return
        }
        if holdArmed {
            // Still the finger's picture, however far it travels
            // now; pulling back inside the disarming line takes
            // the pause back here, and a hand carrying on across
            // is judged once, where it lets go — not mid-drag,
            // where dwelling again could tap twice for one
            // hand. No new dwell while armed, so no
            // second tap in the hand for one pause either way.
            // 10, not 24: only a hand plainly back on the rim it
            // came from takes the pause back. 24 was inside the
            // drift of a hand that paused just past the 40-point
            // arming line and then settled or rolled on its way
            // off the glass, so a pause the hand felt could be
            // disarmed by the lift itself.
            // The rim line rides the edge-trigger slider at the
            // proportion it always stood to the desktop's trigger
            // (10 at the 16-point default), so a longer trigger
            // is not taken back by a shorter pull than it armed on.
            if travel < zoomTuning.edgeTriggerDistance * 10 / 16 {
                holdArmed = false
                // Pulled back to the rim after the haptic: the
                // pause is taken back, so a later haul across
                // in this same touch is the hand meaning home,
                // never re-read as a distance commit to the
                // cards.
                pauseTakenBackThisTouch = true
                // The pause claimed neither blur nor bar, so
                // taking it back switches nothing visible:
                // the blur is the cover's and the gesture's
                // (the zoom blur standing from began, or the
                // clear layer warmed there for the cards),
                // and re-asking it here only re-armed its
                // placement follow into the spring-back,
                // whose reparent rebuilt the animator round
                // the returning picture. Only the warmed
                // window goes.
                HomeAppSwitcher.cancelPrewarmedWindow()
                LCNavLog("[LCNav] %@ hold disarmed: pulled back to the rim travel=%.0f", diagnosticLabel, travel)
            } else {
                armedScale = currentScale
                armedEdge = startEdge
                // Only when the held picture actually moved: this
                // ran on every move event of an armed pause, and
                // the owner's answer (prewarm, card geometry) is
                // per-rect work the finger pays for.
                let rect = liveHeldRect()
                if let rect { armedRect = rect }
                if let rect, let last = lastArmedRectSent,
                   abs(rect.origin.x - last.origin.x) < 0.5,
                   abs(rect.origin.y - last.origin.y) < 0.5,
                   abs(rect.width - last.width) < 0.5 {
                    return
                }
                lastArmedRectSent = rect
                onHoldArmedMoved?(currentScale, rect)
            }
            return
        }
        // 40 points, not 18% of the width (72 on a 402 phone,
        // measured from wherever inside the 34-point edge the
        // finger landed — the haul that made Settings/Sources
        // above all hard to pause in, since their edge is the
        // whole 34 points and a finger landing deep in it had
        // that much further to go). The swipe's own mathematics
        // are untouched: travel, scale, commit line and
        // velocities are exactly the accepted ones; only where a
        // pause may be read moved in. 24 disarms, so a finger
        // resting near the line does not arm and disarm by
        // trembling.
        // 32, was 40: Settings/Sources above all were hard to
        // pause in (their edge is the whole 34 points, a finger
        // landing deep in it had that much further to go, and
        // the release sprang straight back to full screen).
        // The arming line is the edge-trigger slider's, at twice
        // the desktop's distance: this door's travel is measured
        // from wherever inside the edge strip the finger landed,
        // the desktop's from the rim, and 32 at the 16-point
        // default is the line that was tuned here. It stood
        // hardcoded, so the slider moved the desktop's pause
        // trigger and left this one -- the one in apps -- exactly
        // where it was, however the slider stood. The disarming
        // line keeps its proportion of the arming line (18 of 32),
        // so the hysteresis gap scales with the trigger.
        let armingTravel = zoomTuning.edgeTriggerDistance * 2
        if travel < armingTravel * 18 / 32 {
            cancelDwell(reason: "pulled back inside the line")
            return
        }
        if let anchor = dwellAnchor {
            let dx = point.x - anchor.x
            let dy = point.y - anchor.y
            guard (dx * dx + dy * dy).squareRoot() > 16 else { return }
            // Out of the radius: a hand still travelling re-anchors
            // where it is, one that has drifted back under the
            // arming line (but not yet inside the disarming one)
            // simply disarms — the cards are for a pause well in,
            // not for one on the way back out.
            guard travel >= armingTravel else {
                cancelDwell(reason: "drifted back under the arming line")
                return
            }
        } else {
            guard travel >= armingTravel else { return }
        }
        dwellGeneration += 1
        let generation = dwellGeneration
        // The touch that armed this dwell, by generation and
        // identity both: the timer answers for that finger
        // alone, never for a later one that happens to stand
        // tracked when it lands.
        let touchGen = touchGeneration
        let touch = trackedTouch
        dwellWork?.cancel()
        dwellAnchor = point
        var work: DispatchWorkItem?
        work = DispatchWorkItem { [weak self] in
            guard let self, self.dwellGeneration == generation,
                  self.touchGeneration == touchGen,
                  self.trackedTouch === touch else { return }
            self.fireHold()
            _ = work
        }
        dwellWork = work
        if let work {
            DispatchQueue.main.asyncAfter(deadline: .now() + zoomTuning.holdDuration, execute: work)
        }
    }

    /// Where the picture stands on the glass this instant, from
    /// this driver's own inputs and nothing else: the system
    /// applies the shrink about the fixed pivot and then adds the
    /// fitted translation, whole (checked against device frames
    /// 2026-12-20: a left pause held at scale 0.652 stood at
    /// x=100pt, a right one at 0.70 at x=35pt — both this
    /// formula to the point). The presentation layers were asked
    /// before and answered the full screen — the zoom's transform
    /// does not stand in this hierarchy's presentation — so the
    /// front card started full-size and shrank: the
    /// enlarge-then-shrink jitter, with a model snapshot of the
    /// window flashing full-screen for one frame ahead of it.
    /// Neither is consulted any more.
    func heldRect() -> CGRect? {
        // The armed picture as last reported, whole: while
        // the pause stands this is the geometry the hand
        // holds, and it survives the reset that clears
        // every input the computation below reads. Only a
        // picture still being driven -- no pause armed, or
        // the hand carried on past it -- is recomputed
        // from the live frame. The armed updates
        // themselves read `liveHeldRect()` directly, so a
        // hand still moving while armed keeps reporting
        // the picture it is actually holding now.
        if holdArmed, let armedRect { return armedRect }
        return liveHeldRect()
    }

    func liveHeldRect() -> CGRect? {
        guard let window, let edge = startEdge ?? armedEdge else { return nil }
        let width = window.bounds.width
        let height = window.bounds.height
        guard width > 8, height > 8 else { return nil }
        let scale = currentScale
        let size = CGSize(width: width * scale, height: height * scale)
        // Clamped whole inside the window: a stale translation
        // or a pivot read off a previous swipe could otherwise
        // hand the switcher a rect hanging off the opposite
        // bottom corner, and the front card faithfully sprang
        // from there. The picture the hand held was on the
        // glass; its rect is too, by construction now.
        return CGRect(x: min(max(anchorX(for: edge, width: width) * (1 - scale)
                                     + currentTranslation.x, 0),
                             max(width - size.width, 0)),
                      y: min(max(startPoint.y * (1 - scale)
                                     + currentTranslation.y, 0),
                             max(height - size.height, 0)),
                      width: size.width, height: size.height)
    }

    /// The hand stopped, well in, for long enough. Nothing on
    /// the glass answers — no cards, no growth, no spread under
    /// a finger still down — only one light tap in the hand says
    /// the pause was read, and the picture goes on following the
    /// finger exactly as before. `commitHoldOnRelease` is where
    /// the cards actually rise, if the hand lets go still armed.
    func fireHold() {
        dwellWork = nil
        dwellAnchor = nil
        dwellGeneration += 1
        // No recognizer-state gate, the release's own lesson
        // (5bd8536) applied one step earlier: in Settings/Sources
        // this driver shares the window with scroll and SwiftUI
        // recognizers (a guest's strips are exclusive), and UIKit
        // may have moved its state on while the touch is still
        // tracked and the picture still following the finger.
        // Begun, tracking and eligible is the pause's whole truth.
        guard hasBegun, trackedTouch != nil, holdEnabled, !holdConsumed, !holdArmed else {
            LCNavLog("[LCNav] %@ hold dropped: begun=%@ tracking=%@ state=%d",
                     diagnosticLabel, hasBegun ? "yes" : "no",
                     trackedTouch != nil ? "yes" : "no", state.rawValue)
            return
        }
        let travel = startEdge == .right
            ? startPoint.x - latestPoint.x : latestPoint.x - startPoint.x
        holdArmed = true
        armedRect = liveHeldRect()
        lastArmedRectSent = armedRect
        armedScale = currentScale
        armedTravel = travel
        armedEdge = startEdge
        onHoldArmedMoved?(currentScale, armedRect)
        HomeAppSwitcher.pauseArmedHaptic()
        // No ground blur from the haptic, and no status-bar
        // claim (pauseArmedHaptic): the pause is the hand still
        // deciding, and raising both here meant a hand that
        // slid back in or let go into a spring-back watched
        // the ground blur and clear and the bar fade out and
        // back around a picture that ended where it started
        // -- the flash on sliding in and back out. Where the
        // zoom-blur setting already blurred the ground at
        // began, that stands untouched either way. The cards'
        // entrance pins the one live layer and fades it on
        // its own clock where the release actually commits
        // to them (pinDesktopBlurForSwitcher), so a committed
        // pause loses nothing but the early start.
        LCNavLog("[LCNav] %@ hold armed edge=%@ travel=%.0f scale=%.3f gen=%d; picture still the finger's",
                 diagnosticLabel, startEdge == .left ? "left" : "right",
                 travel, currentScale, touchGeneration)
    }

    /// The pause armed, and then the hand carried on across
    /// anyway — iOS's own reading, asked once where the finger
    /// leaves: a swipe that pauses and then flicks or hauls on
    /// home goes home, into its icon, and only a hand that lets
    /// go from the pause (from rest, or after a slow small
    /// adjustment) gets the cards. Before this, an armed
    /// release was the cards whatever the hand did after the
    /// haptic, which is what the device refused (2026-12-21).
    ///
    /// Measured from `armedTravel`, never the rim, and gated
    /// whole by a closing line of its own:
    /// - a flick: at least 16 points past the pause AND the
    ///   ordinary flick velocity itself (the tuning's),
    ///   about 520 points a second on a 402 phone). 16 at that
    ///   speed is a hand already thrown, not a lifting
    ///   finger's roll -- a roll covers those points over the
    ///   whole lift, an order slower -- and the velocity is
    ///   read over the last 60ms with the release point in,
    ///   so a brisk let-go from rest still cannot read as
    ///   swiping on.
    /// - a haul: 40 points past the pause, at any speed — a
    ///   hand that dragged that much further after feeling
    ///   the tap and let go meant the desktop, however slowly
    ///   it got there, while the slow settling inside it
    ///   stays the cards. It was 16% of the width (about 64
    ///   points) with the deep line demanded besides, and
    ///   that pair is what made home hard to reach on
    ///   device: a crawl arms the pause early, hauls on at
    ///   its own tempo to a plainly deliberate travel, and
    ///   was read as the cards for stopping short of either
    ///   number.
    /// - and either way the release must stand past 22% of
    ///   the width (or at flick travel and velocity), read
    ///   with the ordinary release's own numbers: the same
    ///   width, the same last-60ms samples with the release
    ///   point in, the same formula. Inside the deep line on
    ///   purpose: the pause and the haul after it are the
    ///   deliberation the deep line exists to measure, so
    ///   demanding both counted the same intent twice. The
    ///   samples are copied, not touched, and the release
    ///   below owes a hand judged home here its close
    ///   outright (`pauseCarriedHome`) — a pause taken back
    ///   can only land in its close (icon, or the cross-page
    ///   shrink where the icon is not on this page), never a
    ///   spring-back.
    /// A pause taken deep is the case the relative mark exists
    /// for: armed at 180 and let go from rest, delta nothing,
    /// the cards, although every absolute line says deep.
    /// Judged at the lift alone, on purpose: nothing per frame,
    /// no timer, no link. A cancelled touch or a reset never
    /// asks this —
    /// the system taking the finger is not a hand meaning home,
    /// and those doors keep the cards exactly as before.
    /// One line per armed lift, cards or home, so one device
    /// log convicts a threshold that read a hand wrong.
    /// How an armed pause's release reads, whole: the cards, a
    /// hand that carried on home, or a hand that plainly pulled
    /// back toward the rim and let go travelling that way --
    /// the pause taken back into a spring-back, never the
    /// cards. One reading, one place, both directions.
    enum HoldReleaseReading {
        case cards, home, opening
    }

    func holdReleaseReading(edge: LCEdgeSide, point: CGPoint,
                            timestamp: TimeInterval,
                            travel: CGFloat) -> HoldReleaseReading {
        guard hasBegun, let window else { return .cards }
        let width = max(window.bounds.width, 320)
        let outward: CGFloat = edge == .left ? 1 : -1
        // Freshness whole: one point in the window, or a
        // span too short to read, is velocity zero --
        // never the standing velocity of an older frame
        // deciding home or opening for a still hand.
        var velocity: CGFloat = 0
        var windowSamples = samples
        windowSamples.append((timestamp, point))
        while let first = windowSamples.first, timestamp - first.time > 0.06 { windowSamples.removeFirst() }
        if windowSamples.count > 1,
           let last = windowSamples.last, let first = windowSamples.first,
           last.time - first.time > 0.008 {
            let dt = CGFloat(last.time - first.time)
            velocity = -((outward * (last.point.x - first.point.x) / dt) / width)
                * shrinkPerWidth
        }
        let delta = travel - armedTravel
        // Every line here rides its slider at the proportion it
        // stood to that slider's default, so the defaults are the
        // accepted numbers whole (deep 22% of the width, a 16-point
        // flick past the pause, a 40-point haul) and no slider is
        // capped or bypassed: the deep line was clamped at 22%
        // however far the deep-pull slider went, and the flick and
        // haul past the pause were fixed points the flick-distance
        // slider never reached.
        let closes = travel >= width * zoomTuning.deepCloseShare * 22 / 30
            || (travel >= zoomTuning.flickTravelPoints
                && decisionVelocity(velocity) <= -zoomTuning.flickVelocity)
        let flick = delta >= zoomTuning.flickTravelPoints * 16 / 36
            && decisionVelocity(velocity) <= -zoomTuning.flickVelocity
        let haul = delta >= zoomTuning.flickTravelPoints + 4
        let goesHome = closes && (flick || haul)
        // Pulled plainly back from where the pause armed and
        // let go still travelling that way: the mirror of the
        // haul, same 40 points, direction the ordinary
        // release's opening lane reads. A slow settle back
        // inside it, or a still lift, stays the cards.
        let opening = delta <= -40
            && decisionVelocity(velocity) >= 0.35
        logAsync("[LCNav] %@ hold release edge=%@ armedTravel=%.0f travel=%.0f delta=%.0f v=%.2f closes=%@ decision=%@ gen=%d",
                 diagnosticLabel, edge == .left ? "left" : "right",
                 armedTravel, travel, delta, velocity,
                 closes ? "yes" : "no",
                 goesHome ? (flick ? "home-flick" : "home-haul")
                     : opening ? "opening-springback" : "cards",
                 touchGeneration)
        if goesHome { return .home }
        return opening ? .opening : .cards
    }

    /// Let go still armed: now the cards. The switcher is asked
    /// first, with the picture standing exactly where the hand
    /// last held it (the last moved frame's scale and geometry,
    /// never recomputed from the release point, so the frozen
    /// screen, the presentation rect and the front card all
    /// agree), and this driver cancelled only once its window
    /// really stands over the picture — the front card then
    /// springs from that held geometry to its card size in the
    /// open, which is the whole entrance. Velocities are cleared
    /// before the cancelled is handed over, so the system
    /// springs back from rest under the cards rather than
    /// flinging a dismissal. False when the switcher refuses:
    /// the release then runs whole as the ordinary one, commit
    /// line and all, so a refusal costs the hand nothing.
    func commitHoldOnRelease(source: String) -> Bool {
        guard holdArmed else { return false }
        return commitSwitcherOnRelease(source: source)
    }

    /// The switcher commit itself, shared by the pause's
    /// release and the distance commit in the ordinary
    /// release: `armedScale`/`armedEdge` already name where
    /// the hand held the picture, whichever door read them.
    func commitSwitcherOnRelease(source: String) -> Bool {
        // Our own armed flag alone, never the recognizer's state
        // or `hasBegun` besides. That gate was the bug the device
        // reported (pause felt in the hand, release straight back
        // to full screen): by the time `touchesEnded` runs, UIKit
        // has already moved a continuous recognizer whose last
        // touch ended on from began/changed — the ordinary release
        // below says the same of a state "the system had already
        // moved on (failed, reset under the finger)" — so the
        // armed commit refused itself, fell through to the
        // ordinary release, and a paused hand (well inside the
        // commit line, no velocity) is exactly a spring-back.
        // Eligibility was decided where the touch landed and
        // again when the pause armed; nothing at release may
        // re-ask it. The state is logged, so one device log proves
        // which shape the release arrived in.
        guard !holdConsumed, onHold != nil else { return false }
        holdArmed = false
        // The edge the pause armed on, never `startEdge` read
        // back here: the reset fallback commits a runloop after
        // `reset` cleared `startEdge`, and a nil edge was read
        // downstream as the left edge's rest place -- the
        // right-edge pause whose card sprang to the opposite
        // side. Logged beside the source, so one device log
        // separates the doors and proves which edge each took.
        logAsync("[LCNav] %@ hold commit source=%@ edge=%@ state=%d begun=%@ armedScale=%.3f",
                 diagnosticLabel, source,
                 armedEdge == .right ? "right" : armedEdge == .left ? "left" : "none",
                 state.rawValue,
                 hasBegun ? "yes" : "no", armedScale)
        // The held geometry, said once more at the commit
        // itself: the owner's copy is whatever the last
        // moved frame reported, and a release that arrived
        // through reset -- no moved frame since the pause
        // armed, its inputs already cleared -- left that
        // copy nil or stale, so the card started from a
        // centred guess instead of the hand's picture.
        // `armedRect` is the hand's; only it may start
        // the card.
        if let armedRect {
            lastArmedRectSent = armedRect
            onHoldArmedMoved?(armedScale, armedRect)
        }
        holdConsumed = true
        // No frozen glass, no snapshot of the window: that
        // snapshot was the model tree — the app full-screen,
        // whatever the hand was holding — and on device it was
        // itself the one-frame jump to full size (frames of
        // 2026-12-20: held at 0.65, one frame at 0.99, then the
        // card shrinking from 0.94). The system interaction is
        // in this process and hears nothing until the cancelled
        // below, after the cards stand and are flushed, so its
        // spring-back cannot run ahead of them; the owner hides
        // the cover in the same transaction the cards appear in,
        // so it cannot show behind them either.
        guard onHold?(armedScale, armedEdge) == true else {
            holdConsumed = false
            // No blur answer: the pause claimed none, and
            // the ordinary release below owns the ground
            // from here -- a close fades it, a spring-back
            // leaves the cover's standing.
            HomeAppSwitcher.cancelPrewarmedWindow()
            LCNavLog("[LCNav] %@ hold declined at release; ordinary release runs", diagnosticLabel)
            return false
        }
        // The cards committed to the render server before the
        // system hears the cancelled, not in the same transaction
        // as it: one transaction carrying both could composite
        // the spring-back's first frame and the cards' first
        // frame in either order the server pleases, and that
        // order is the one-frame flash this whole dance exists
        // to not show.
        CATransaction.flush()
        currentVelocity = 0
        currentTranslationVelocity = .zero
        // The held geometry stands until the next claimed
        // touch, as a spring-back's does: the cards and the
        // unseen spring under them may still read it, and
        // `reset` zeroing it was the one asymmetry left.
        landingGeometryInFlight = true
        if state == .possible || state == .began || state == .changed {
            state = .cancelled
        }
        logAsync("[LCNav] %@ hold accepted at release; driver cancelled at rest under the cards", diagnosticLabel)
        return true
    }

    /// 尚未开始驱动系统关闭交互时悄悄放弃跟踪（例如第二根手指落下，这是
    /// 真正的双指捏合）。绝不能把 state 设成 .cancelled：那会通知系统
    /// `_UIPinchDismissSubInteraction` 取消并瞬间跳回 1.0，造成画面闪一下。
    func abandonBeforeDriving() {
        // A claimed guest touch armed the picture swap at touch-down;
        // abandoning it must put the live window back, or a second
        // finger would leave a still picture holding the screen.
        let wasTracking = trackedTouch != nil
        cancelDwell()
        clearTracking()
        if wasTracking { onTouchAbandoned?() }
        sectionIndexShowingAtClaim = nil
        // A spring-back from the last swipe may still be
        // reading this driver's geometry and state: zeroing
        // the values, or dispatching a failed into the
        // interaction already springing from its cancelled,
        // snapped that picture mid-spring when a quick
        // re-touch was abandoned (a second finger, a push
        // standing up). The abandoned touch is simply not
        // tracked; the spring's values stand until the next
        // claimed touch overwrites them whole, exactly as
        // `reset` leaves them.
        guard !springBackInFlight, !landingGeometryInFlight else { return }
        startEdge = nil
        hasLocation = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        if state == .possible { state = .failed }
    }

    /// The one definition of where the finger is. A small
    /// overshoot past the glass (a thumb rolling off the rim)
    /// clamps to the bounds; a reading further out than the
    /// 24-point epsilon is not a finger position at all -- it
    /// is a coordinate read while the hierarchy under the
    /// touch is being torn down (the switcher still dissolving
    /// over a card just reopened reported y=1611 on an
    /// 874-tall phone). Clamping that frame saturated it into
    /// the opposite-bottom corner whole, so it is rejected
    /// whole instead: `point` is nil, the raw reading stands
    /// for the diagnostics, and every caller skips the frame
    /// -- no geometry, no dispatch, no velocity sample, no
    /// dwell update. 24 points is past any real overshoot a
    /// tracked touch reports and far inside the distortion
    /// seen on device.
    func sample(of touch: UITouch, in explicitWindow: UIWindow? = nil) -> EdgePinchTouchSample? {
        guard let window = explicitWindow ?? self.window else { return nil }
        let raw = touch.location(in: window)
        let bounds = window.bounds
        let epsilon: CGFloat = 24
        guard raw.x.isFinite, raw.y.isFinite,
              raw.x >= bounds.minX - epsilon, raw.x <= bounds.maxX + epsilon,
              raw.y >= bounds.minY - epsilon, raw.y <= bounds.maxY + epsilon else {
            return EdgePinchTouchSample(point: nil, rawPoint: raw, rejected: true)
        }
        return EdgePinchTouchSample(
            point: CGPoint(x: min(max(raw.x, bounds.minX), bounds.maxX),
                           y: min(max(raw.y, bounds.minY), bounds.maxY)),
            rawPoint: raw, rejected: false)
    }

    func point(of touch: UITouch, in explicitWindow: UIWindow? = nil) -> CGPoint? {
        sample(of: touch, in: explicitWindow)?.point
    }

    func stripEdge(for touch: UITouch) -> LCEdgeSide? {
        if let leftStrip, touch.view === leftStrip { return .left }
        if let rightStrip, touch.view === rightStrip { return .right }
        return nil
    }

    /// The window's own edge, entrance only, at the width Settings'
    /// driver has always claimed. The left asks the strip's own gate
    /// — the guest confirmed able to go back keeps its edge even
    /// mid-entrance, where no strip is there to decline for it.
    func windowEdge(for touch: UITouch, in window: UIWindow) -> LCEdgeSide? {
        // Through `point(of:)`, the driver's one bounded reading
        // of where a finger is, never a raw location of its own.
        guard let x = point(of: touch, in: window)?.x else { return nil }
        let edgeWidth: CGFloat = 34
        if x <= edgeWidth { return (leftStrip?.shouldClaim?() ?? false) ? .left : nil }
        if x >= window.bounds.width - edgeWidth { return .right }
        return nil
    }
}
