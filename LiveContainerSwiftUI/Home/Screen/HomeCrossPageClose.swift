//
//  HomeCrossPageClose.swift
//  LiveContainerSwiftUI
//

import UIKit

/// The one decision a release makes, said once by the driver
/// and obeyed by everyone after it. There used to be only a
/// progress number, and the owner re-judged it: a short fast
/// swipe the driver committed on velocity alone could be
/// sprung back whole by the system -- the app plainly home
/// in the hand again -- and the owner's unconditional
/// fallback then closed it into the icon a beat later, the
/// rebound-then-shrink reported on device (2026-12-20). Now
/// the driver's word stands whole: `close` is home, asked of
/// the system with a closing velocity it finishes from, and
/// `springBack` is handed to the system as a cancellation at
/// rest, so its own threshold can never finish a swipe the
/// driver had already kept. The cards never reach here: a
/// slow release commits them in the driver itself.
enum HomeEdgeReleaseOutcome {
    /// The hand took the swipe back, or never plainly made
    /// one: the app stays, for good.
    case springBack
    /// Fast at the lift, or no cards to raise: home into
    /// the icon.
    case close
}

/// Going home to a page the icon is not on — opened from the
/// second page, home, the first page turned to, the app raised
/// again from the cards, then an edge swipe home. The system
/// zoom knows one landing, the icon, so it flew the picture
/// back across to the other page. iOS does no such thing: with
/// the icon nowhere on the glass, the screen shrinks to the
/// middle of the glass and only fades at the very end.
/// Frame-measured off iOS 27 (2026-12-20): the picture
/// converges on (0.50, 0.30) of the glass, keeps shrinking
/// the whole way down to some 2.7% of the screen's width, and
/// fades only over the last ~0.13 seconds, under 4% wide.
/// What stood here before landed at 92x200 points — 22.9% of
/// the width, three icon heights tall whatever its comment
/// said — so after the release it barely shrank and then
/// faded on the spot. That last stretch is drawn here, and
/// only it: the finger is followed by the system exactly as
/// before, and this is asked at the release, once the hand
/// has plainly committed home — a spring-back and an armed
/// pause never reach it. One still picture, one 0.35-second
/// transform and fade, one bounded clone isolation (below),
/// nothing kept after: no resident memory, no standing cost,
/// nothing in the package.
enum HomeCrossPageClose {
    /// Whether an icon, by its desktop item id, stands on the
    /// page showing (the dock counts, it is always showing).
    /// Nil — a folder's icon, an id no page holds, no desktop
    /// registered — keeps the system zoom whole: a landing
    /// nobody can swear to is the system's to make. Set by the
    /// desktop, which owns the layout and the page.
    static var iconIsOnShowingPage: ((String) -> Bool?)?

    /// Plainly not on the glass, the only answer that takes the
    /// close away from the system.
    static func isCrossPage(_ sourceID: String?) -> Bool {
        guard let sourceID, !sourceID.isEmpty,
              !UIAccessibility.isReduceMotionEnabled else { return false }
        return iconIsOnShowingPage?(sourceID) == false
    }

    /// The one isolation standing, if any: a second cross-page
    /// close supersedes the first whole rather than two links
    /// hiding each other's stage.
    static var isolation: HomeCrossPageCloneIsolation?

    /// The picture, stood exactly where the hand left it (the
    /// driver's own geometry, as the cards start), shrunk to a
    /// speck at the horizontal middle, 0.30 of the height down,
    /// fading over its small stretch (below). Stood on the window
    /// itself, over the hidden cover and the desktop under it,
    /// taking no touches and gone whole at the end; the cover's
    /// own teardown runs underneath on its own clock, as it
    /// does under the cards.
    ///
    /// `cover` is the presented cover's own view, handed over so
    /// the system's second copy can be isolated with it: hiding
    /// the cover alone was the "flown into the other page"
    /// report, frame-proven 2026-12-20 — a second icon split off
    /// beside the picture and flew up-right while the desktop
    /// never moved. The zoom clone stands in the transition
    /// container, not under the cover, and its source is the
    /// real icon, so the system knows it lives on the other page
    /// and finishes its dismissal there. The switcher learned
    /// this first, but its cover hiding only truly isolates with
    /// cards standing; this close has its own, bounded one
    /// (`HomeCrossPageCloneIsolation`), and neither touches the
    /// other.
    static func animate(picture: UIView, from rect: CGRect, in window: UIWindow,
                        hidingCover cover: UIView?) {
        let bounds = window.bounds
        guard bounds.width > 8, bounds.height > 8,
              rect.width > 8, rect.height > 8 else { return }
        // The full screen scaled onto where the hand held it,
        // the switcher card's own construction: one transform
        // to animate, the picture at its natural size inside.
        let overlay = UIView(frame: bounds)
        overlay.clipsToBounds = true
        overlay.isUserInteractionEnabled = false
        overlay.backgroundColor = UIColor(white: 0.13, alpha: 1)
        picture.frame = overlay.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(picture)
        let startScaleX = rect.width / bounds.width
        let startScaleY = rect.height / bounds.height
        overlay.layer.cornerCurve = .continuous
        overlay.layer.cornerRadius =
            min(max(rect.width * (42 / 281), 16), 48) / max(startScaleX, 0.1)
        func transform(scaleX: CGFloat, scaleY: CGFloat, centre: CGPoint) -> CGAffineTransform {
            CGAffineTransform(scaleX: scaleX, y: scaleY)
                .concatenating(CGAffineTransform(translationX: centre.x - bounds.midX,
                                                 y: centre.y - bounds.midY))
        }
        let startCentre = CGPoint(x: rect.midX, y: rect.midY)
        overlay.transform = transform(scaleX: startScaleX, scaleY: startScaleY,
                                      centre: startCentre)
        window.addSubview(overlay)
        // The clone isolated in the same transaction the picture
        // stood, before the driver cancels to the system and the
        // spring-back can put a second copy on the glass.
        isolation?.finish(reason: "superseded")
        isolation = nil
        if let cover {
            let standing = HomeCrossPageCloneIsolation(cover: cover, window: window,
                                                        picture: overlay)
            standing.onFinish = { [weak standing] in
                if isolation === standing { isolation = nil }
            }
            isolation = standing
            standing.begin()
        }
        // iOS 27's own numbers, above: 3.2% of the screen's
        // width at (0.50, 0.30) over 0.35 seconds. The shrink is
        // exponential, not a transform eased in a straight line:
        // a linear scale spends its last stretch crawling the
        // last few points, which is the "stops, then fades" the
        // frames showed, while a constant share of the remaining
        // size per instant keeps plainly shrinking to the end.
        // Progress itself eases out cubically, which lands the
        // measured points whatever the hand let go at — under 4%
        // wide by ~0.22 seconds from a deep swipe or a flick
        // alike, still closing after. Keyframes because no
        // stock timing function says this; 25 values, computed
        // once, run by the render server, no per-frame work of
        // ours and no new layer beyond the picture already here.
        let duration: TimeInterval = 0.35
        let endScale = min(0.032, startScaleX * 0.25)
        let endCentre = CGPoint(x: bounds.midX, y: bounds.height * 0.30)
        let steps = 24
        var values: [NSValue] = []
        var opacities: [NSNumber] = []
        var keyTimes: [NSNumber] = []
        for step in 0...steps {
            let t = CGFloat(step) / CGFloat(steps)
            let remaining = 1 - t
            let progress = 1 - remaining * remaining * remaining
            func shrunk(_ start: CGFloat) -> CGFloat {
                start * CGFloat(pow(Double(endScale / max(start, 0.001)),
                                    Double(progress)))
            }
            let centre = CGPoint(
                x: startCentre.x + (endCentre.x - startCentre.x) * progress,
                y: startCentre.y + (endCentre.y - startCentre.y) * progress)
            values.append(NSValue(caTransform3D: CATransform3DMakeAffineTransform(
                transform(scaleX: shrunk(startScaleX), scaleY: shrunk(startScaleY),
                          centre: centre))))
            // The fade, on this very timeline. It used to be a
            // delayed UIView ease-in over the last 0.13 seconds,
            // iOS's measured share — but the cubic progress above
            // has already spent the shrink by then: from a deep
            // release the picture is some 15x33 points when that
            // fade starts and 13x28 when it ends, and an ease-in
            // keeps it near whole for most of even that, so on
            // device (2026-12-21) there was plainly no fade to
            // see, only a speck gone. A share of the clock is the
            // wrong measure here; the size is. So the fade starts
            // at 0.22 of the trip, when the picture is already
            // under an eighth of the width — never a big ghost —
            // and smoothsteps to nothing exactly as the shrink
            // lands: still 0.97 whole at 34 points wide, about
            // half at 15, a twentieth a beat before the end, so
            // the eye is given the whole small stretch to watch
            // it go, and the landing cannot pop. Keyframes beside
            // the shrink's, in the same transaction, so the two
            // can never drift or be parted by the teardown under
            // them; no new layer, timer or per-frame work.
            let fade = min(max((t - 0.22) / 0.78, 0), 1)
            opacities.append(NSNumber(value: Double(1 - fade * fade * (3 - 2 * fade))))
            keyTimes.append(NSNumber(value: Double(t)))
        }
        // The model at the landing first, the keyframes over it
        // in this same transaction: nothing renders between, and
        // the animation leaving can never snap the picture back.
        overlay.transform = transform(scaleX: endScale, scaleY: endScale,
                                      centre: endCentre)
        overlay.alpha = 0
        let shrink = CAKeyframeAnimation(keyPath: "transform")
        shrink.values = values
        shrink.keyTimes = keyTimes
        shrink.calculationMode = .linear
        shrink.duration = duration
        CATransaction.begin()
        CATransaction.setCompletionBlock { overlay.removeFromSuperview() }
        overlay.layer.add(shrink, forKey: "crossPageShrink")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = opacities
        fade.keyTimes = keyTimes
        fade.calculationMode = .linear
        fade.duration = duration
        overlay.layer.add(fade, forKey: "crossPageFade")
        CATransaction.commit()
        LCNavLog("[LCNav] cross-page close entered: from=%.0f,%.0f %.0fx%.0f startScale=%.3f endScale=%.3f centre=0.50,0.30 duration=0.35 exponential-ease-out fade=smoothstep-from-0.22 cover=%@",
                 rect.origin.x, rect.origin.y, rect.width, rect.height,
                 startScaleX, endScale, cover != nil ? "isolated" : "MISSING")
    }
}

/// The system's zoom clone, kept off the glass for one
/// cross-page close — this close's own isolation, deliberately
/// not the switcher's cover hiding reused: that one is wound
/// through the cards' still, dimming share, shrink guard and
/// teardown softener, and only truly isolates while a switcher
/// controller stands, which a cross-page close never has.
/// Nothing here knows the cards exist, and the cards' path is
/// untouched; a same-page system zoom, a spring-back and a
/// cancellation never reach this at all, because only a
/// committed cross-page release stands it.
///
/// What is hidden: every subview of the lowest container the
/// cover and the desktop share except the desktop's own branch,
/// the wallpaper and the one live blur layer, our picture, and a
/// plain dimming view — the cover's branch, the zoom
/// clone/snapshot the system animates instead of it, known or
/// not. The dimming is left standing on purpose: the blur is
/// already clearing on its own 0.45-second clock, and taking
/// the system's dim in the release frame would lighten the
/// ground in one step, a fault this close did not have; it
/// leaves with the teardown exactly as before. A dimming view
/// is only ever excused where it plainly cannot be the clone —
/// no subviews, no layer contents, near-black, near full-size.
///
/// Bounded whole: a probe inside the cover reports it
/// leaving the window (`didMoveToWindow`), and that event --
/// checked a beat later, so a transient reparent cannot end
/// it -- is what finishes the isolation; one display link
/// stays only as the fallback re-hide (a copy the cancelled
/// dismissal adds or unhides mid-spring never reaches the
/// glass, the link running before the frame renders; a
/// signature fast path keeps an unchanged frame to identity
/// compares), and it dies six frames after the cover really
/// leaves the window, at a hard two seconds whatever happens
/// (the owners' settle polls take the cover down by ~1.5), or
/// when a newer close supersedes it. No standing timer, no
/// snapshot, no second blur; the per-frame work is one
/// container's subview list for well under two seconds. This
/// is the #97 mechanism restored whole: the KVO that replaced
/// it observed layer `sublayers`/`superlayer`, which are
/// derived properties Core Animation does not notify on
/// (adding or removing a sublayer goes through no setter), so
/// a copy stood in a container the two observed layers did
/// not bound, and the cover's own leaving, could both pass
/// unreported until the two-second deadline -- the isolation
/// lingering over a rapid reopen, holding window views
/// hidden, with only the deadline to end it. The link asks
/// the hierarchy itself every frame, so no notification has
/// to be trusted.
///
/// Given back: only a recorded view still standing directly in
/// the window and not the cover's branch — a view of ours the
/// container pass caught. A transition container's siblings
/// are never restored, so a lingering clone cannot be put back
/// on the glass by the cleanup, and the cover's branch stays
/// its owner's, hidden, exactly as the old close left it. New
/// subviews are only ever taken while the old cover still
/// stands in the window: once it is gone a pass only re-hides
/// what it already holds, so a fresh cover presented straight
/// after can never be caught by a dying isolation.
final class HomeCrossPageCloneIsolation: NSObject {
    final class HeldView { weak var view: UIView?; init(_ v: UIView) { view = v } }

    weak var cover: UIView?
    weak var window: UIWindow?
    weak var picture: UIView?
    weak var container: UIView?
    var held: [(view: HeldView, wasHidden: Bool, isCoverBranch: Bool)] = []
    /// The stage and window subview identities the last full
    /// sweep left, so an unchanged frame skips the ancestor
    /// walks and descendant checks whole.
    var sweepSignature: [ObjectIdentifier] = []
    /// Reports the cover leaving its window from inside it:
    /// zero-size, hidden, touchless, removed at `finish`.
    final class CoverProbe: UIView {
        var onWindow: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }
    var coverProbe: CoverProbe?
    var link: CADisplayLink?
    var startedAt: CFTimeInterval = 0
    var coverGoneFrames = 0
    var finished = false
    var onFinish: (() -> Void)?

    init(cover: UIView, window: UIWindow, picture: UIView) {
        self.cover = cover
        self.window = window
        self.picture = picture
        super.init()
    }

    func begin() {
        startedAt = CACurrentMediaTime()
        if let cover {
            let probe = CoverProbe(frame: .zero)
            probe.isHidden = true
            probe.isUserInteractionEnabled = false
            probe.onWindow = { [weak self] window in
                guard window == nil, let self, !self.finished else { return }
                // The event, a beat on: a cover reparented
                // through no window for an instant is back by
                // then and this does nothing; a cover really
                // gone finishes here, six frames' grace the
                // link's count gave it, without the link
                // having to be the one that notices.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                    guard let self, !self.finished,
                          self.cover?.window == nil else { return }
                    self.finish(reason: "cover-gone-event")
                }
            }
            cover.addSubview(probe)
            coverProbe = probe
        }
        applyPass()
        LCNavLog("[LCNav] cross-page isolation: container=%@ hid=%d views=%@",
                 container.map { NSStringFromClass(type(of: $0)) } ?? "none",
                 held.count,
                 held.compactMap { $0.view.view.map { NSStringFromClass(type(of: $0)) } }
                     .joined(separator: ","))
        // The link retains this isolation until finish
        // invalidates it, so a standing isolation can never
        // be dropped out from under its own sweep; every end
        // -- cover gone, deadline, superseded -- goes through
        // finish, and the deadline in tick bounds even a cover
        // that never leaves.
        let standing = CADisplayLink(target: self, selector: #selector(tick(_:)))
        standing.add(to: .main, forMode: .common)
        link = standing
    }

    @objc func tick(_ link: CADisplayLink) {
        guard !finished else { return }
        applyPass()
        if cover?.window == nil {
            coverGoneFrames += 1
            if coverGoneFrames >= 6 { finish(reason: "cover-gone"); return }
        } else {
            coverGoneFrames = 0
        }
        if link.timestamp - startedAt > 2.0 { finish(reason: "deadline") }
    }

    deinit {
        link?.invalidate()
    }

    func finish(reason: String) {
        guard !finished else { return }
        finished = true
        link?.invalidate()
        link = nil
        coverProbe?.onWindow = nil
        coverProbe?.removeFromSuperview()
        coverProbe = nil
        var restored = 0
        for entry in held where !entry.isCoverBranch {
            guard let view = entry.view.view, view.superview is UIWindow else { continue }
            view.isHidden = entry.wasHidden
            restored += 1
        }
        LCNavLog("[LCNav] cross-page isolation done: reason=%@ held=%d restoredWindowViews=%d after=%.2fs",
                 reason, held.count, restored, CACurrentMediaTime() - startedAt)
        held = []
        onFinish?()
        onFinish = nil
    }

    /// One pass: the cover hidden, everything already held
    /// hidden again wherever the system put it back, and — only
    /// while the cover still stands — any new non-exempt sibling
    /// of the shared container taken with them. The container is
    /// re-read each pass while the cover stands, because the
    /// cancelled dismissal may reparent it; with no container
    /// shared with the desktop (a full-screen cover can take the
    /// presenter out of the window) the window itself is the
    /// container, its exempt views and our picture aside.
    func applyPass() {
        guard !finished else { return }
        // This pass runs every frame of the close; a view already
        // hidden is not hidden again.
        if cover?.isHidden == false { cover?.isHidden = true }
        for entry in held where entry.view.view?.isHidden == false {
            entry.view.view?.isHidden = true
        }
        // Nothing new is taken once the cover has left, but
        // what is already held keeps being re-hidden until the
        // end, so a copy put back in the last frames is still
        // answered.
        guard let cover, cover.window != nil, let window else { return }
        let root = window.rootViewController?.view
        func ancestors(of v: UIView) -> [UIView] {
            var out: [UIView] = []; var cur: UIView? = v
            while let c = cur { out.append(c); cur = c.superview }
            return out
        }
        let rootChain = Set((root.map { ancestors(of: $0) } ?? [])
            .map { ObjectIdentifier($0) })
        let shared = ancestors(of: cover).first { rootChain.contains(ObjectIdentifier($0)) }
        let stage = shared ?? window
        container = stage
        // Unchanged stage and window, everything held still
        // hidden: nothing arrived for a sweep to take, and
        // the exempt walks would only re-prove it.
        var signature = [ObjectIdentifier(stage)]
        signature += stage.subviews.map(ObjectIdentifier.init)
        if stage !== window {
            signature.append(ObjectIdentifier(window))
            signature += window.subviews.map(ObjectIdentifier.init)
        }
        if signature == sweepSignature, cover.isHidden,
           held.allSatisfy({ $0.view.view?.isHidden != false }) {
            return
        }
        sweepSignature = signature
        let exempt = HomeWallpaperLayer.coverHidingExemptViews
        func sweep(_ stage: UIView, sparing spared: UIView?) {
            for sub in stage.subviews {
                if sub === picture { continue }
                if let spared, sub === spared || spared.isDescendant(of: sub) { continue }
                if let root, sub === root || root.isDescendant(of: sub) { continue }
                if exempt.contains(where: { $0 === sub || $0.isDescendant(of: sub) }) { continue }
                let isCoverBranch = sub === cover || cover.isDescendant(of: sub)
                if !isCoverBranch, Self.isPlainDimming(sub, in: stage) { continue }
                if !held.contains(where: { $0.view.view === sub }) {
                    held.append((HeldView(sub), sub.isHidden, isCoverBranch))
                }
                if !sub.isHidden { sub.isHidden = true }
            }
        }
        sweep(stage, sparing: nil)
        // And the window itself, the container's own branch
        // spared: a copy the system stands beside the transition
        // container rather than in it is the same second icon,
        // and anything of ours caught here stands directly in
        // the window, so the cleanup gives it back whole.
        if stage !== window { sweep(window, sparing: stage) }
    }

    /// A plain dimming view and nothing that could be a picture
    /// of the app: no subviews, no layer contents, a near-black
    /// ground, near the container's whole size.
    static func isPlainDimming(_ view: UIView, in container: UIView) -> Bool {
        guard view.subviews.isEmpty, view.layer.contents == nil,
              let colour = view.backgroundColor,
              view.bounds.width > container.bounds.width * 0.8,
              view.bounds.height > container.bounds.height * 0.8 else { return false }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        return colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            && red < 0.15 && green < 0.15 && blue < 0.15 && alpha > 0.02
    }
}
