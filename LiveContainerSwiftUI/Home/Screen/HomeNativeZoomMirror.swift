//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC
import Darwin

enum LCEdgeSide { case left, right }

/// Settings > Appearance > Adjust System Animation. The picture,
/// its corners and its flight into the icon are drawn by iOS's own
/// zoom either way; all this holds is the input the driver below
/// feeds that zoom while the finger is down — how fast the screen
/// shrinks per screen-width of travel, how small it may get, how
/// far from the rim a deep pull parks it, where the release
/// commits home (deep, or a flick's travel and speed), how long
/// the multitasking pause dwells, and how far the picture moves
/// per point of finger. Off, the proven values stand exactly
/// as they did before the sliders existed,
/// the rim margin a share of the width and all. Read once where a
/// touch lands, never per frame.
enum HomeZoomAnimationSettings {
    static let enabledKey = "LCZoomAnimationCustomEnabled"
    static let shrinkKey = "LCZoomAnimationShrinkPerWidth"
    static let minimumScaleKey = "LCZoomAnimationMinimumScale"
    static let marginKey = "LCZoomAnimationMarginPoints"
    static let allowOffscreenKey = "LCZoomAnimationAllowOffscreen"
    static let deepCloseKey = "LCZoomAnimationDeepCloseShare"
    static let flickTravelKey = "LCZoomAnimationFlickTravelPoints"
    static let flickVelocityKey = "LCZoomAnimationFlickVelocity"
    static let holdDurationKey = "LCZoomAnimationHoldDuration"
    static let holdLockShareKey = "LCZoomAnimationHoldLockShare"
    static let followRatioKey = "LCZoomAnimationFollowRatio"
    static let defaultsVersionKey = "LCZoomAnimationDefaultsVersion"

    static let defaultShrinkPerWidth: CGFloat = 1.0
    static let defaultMinimumScale: CGFloat = 0.30
    static let defaultMarginPoints: CGFloat = 5
    static let shrinkRange: ClosedRange<CGFloat> = 0.9...1.8
    static let minimumScaleRange: ClosedRange<CGFloat> = 0.15...0.45
    static let marginRange: ClosedRange<CGFloat> = 0...40
    /// The release's closing line: a deep pull of 30% of the
    /// width, or a flick of 64 points at 1.80 screen-widths a
    /// second (about 724 points a second on a 402-point phone,
    /// through the 1.0 default shrink). The earlier 36 points
    /// at 1.29 read a light edge swipe — and a hand that had
    /// stopped before lifting — as a flick home. The pause
    /// dwells 0.12 seconds, and the picture moves point for
    /// point with the finger.
    static let defaultDeepCloseShare: CGFloat = 0.30
    static let defaultFlickTravelPoints: CGFloat = 64
    static let defaultFlickVelocity: CGFloat = 1.80
    static let defaultHoldDuration: CGFloat = 0.12
    /// iOS 27 reads position plus pause: the swipe must be
    /// this far in (share of the width) and then stop for
    /// `holdDuration` before multitasking locks.
    /// About 3mm on a 402pt phone (~19pt), iOS's own
    /// bottom-swipe reading: past this, a slow hand locks
    /// multitasking and a fast one goes home; only a slow
    /// release inside it springs back.
    static let defaultHoldLockShare: CGFloat = 0.05
    static let defaultFollowRatio: CGFloat = 1.0
    static let deepCloseRange: ClosedRange<CGFloat> = 0.15...0.60
    static let flickTravelRange: ClosedRange<CGFloat> = 12...80
    static let flickVelocityRange: ClosedRange<CGFloat> = 0.50...2.50
    static let holdDurationRange: ClosedRange<CGFloat> = 0.05...0.50
    static let holdLockShareRange: ClosedRange<CGFloat> = 0.01...0.50
    static let followRatioRange: ClosedRange<CGFloat> = 0.50...1.50

    struct Tuning {
        var shrinkPerWidth: CGFloat
        var minimumScale: CGFloat
        var marginPoints: CGFloat
        /// On, a deep pull may carry the shrunken screen past
        /// the far rim; the starting side stays parked at
        /// `marginPoints`, so the margin slider keeps its
        /// meaning either way.
        var allowOffscreen: Bool
        var deepCloseShare: CGFloat
        var flickTravelPoints: CGFloat
        /// Closing speed a flick must reach, in screen-widths
        /// a second, positive; the driver compares its signed
        /// decision velocity against the negative of this.
        var flickVelocity: CGFloat
        var holdDuration: TimeInterval
        var holdLockShare: CGFloat
        /// Picture travel per point of finger travel, fitted
        /// to the room on the glass after it is applied.
        var followRatio: CGFloat

        func margin(width: CGFloat) -> CGFloat {
            marginPoints
        }
    }

    static let defaults = Tuning(shrinkPerWidth: defaultShrinkPerWidth,
                                 minimumScale: defaultMinimumScale,
                                 marginPoints: defaultMarginPoints,
                                 allowOffscreen: false,
                                 deepCloseShare: defaultDeepCloseShare,
                                 flickTravelPoints: defaultFlickTravelPoints,
                                 flickVelocity: defaultFlickVelocity,
                                 holdDuration: TimeInterval(defaultHoldDuration),
                                 holdLockShare: defaultHoldLockShare,
                                 followRatio: defaultFollowRatio)

    /// The defaults changed twice (1.40/22%/edge share to
    /// 1.00/30%/5pt, then the flick line to 64pt at 1.80):
    /// values stored under the old defaults are dropped once
    /// so the sliders open at the new defaults; the switch
    /// itself, and every other slider a later version did not
    /// move, is kept.
    static func migrateIfNeeded() {
        let store = UserDefaults.standard
        let version = store.integer(forKey: defaultsVersionKey)
        guard version < 4 else { return }
        if version < 2 {
            store.removeObject(forKey: shrinkKey)
            store.removeObject(forKey: minimumScaleKey)
            store.removeObject(forKey: marginKey)
        }
        if version < 3 {
            store.removeObject(forKey: flickTravelKey)
            store.removeObject(forKey: flickVelocityKey)
        }
        store.removeObject(forKey: holdLockShareKey)
        store.set(4, forKey: defaultsVersionKey)
    }

    static var tuning: Tuning {
        migrateIfNeeded()
        let store = UserDefaults.standard
        guard store.bool(forKey: enabledKey) else { return defaults }
        func value(_ key: String, _ fallback: CGFloat,
                   _ range: ClosedRange<CGFloat>) -> CGFloat {
            guard let stored = store.object(forKey: key) as? Double else { return fallback }
            return min(max(CGFloat(stored), range.lowerBound), range.upperBound)
        }
        return Tuning(
            shrinkPerWidth: value(shrinkKey, defaultShrinkPerWidth, shrinkRange),
            minimumScale: value(minimumScaleKey, defaultMinimumScale, minimumScaleRange),
            marginPoints: value(marginKey, defaultMarginPoints, marginRange),
            allowOffscreen: store.bool(forKey: allowOffscreenKey),
            deepCloseShare: value(deepCloseKey, defaultDeepCloseShare, deepCloseRange),
            flickTravelPoints: value(flickTravelKey, defaultFlickTravelPoints, flickTravelRange),
            flickVelocity: value(flickVelocityKey, defaultFlickVelocity, flickVelocityRange),
            holdDuration: TimeInterval(value(holdDurationKey, defaultHoldDuration, holdDurationRange)),
            holdLockShare: value(holdLockShareKey, defaultHoldLockShare, holdLockShareRange),
            followRatio: value(followRatioKey, defaultFollowRatio, followRatioRange))
    }
}

/// The one decision a release makes, said once by the driver
/// and obeyed by everyone after it. There used to be only a
/// progress number, and the owner re-judged it: a short fast
/// swipe the driver committed on velocity alone could be
/// sprung back whole by the system -- the app plainly home
/// in the hand again -- and the owner's unconditional
/// fallback then closed it into the icon a beat later, the
/// rebound-then-shrink reported on device (2026-12-20). Now
/// a rebound is terminal wherever the hand had not travelled
/// deep: only `deepClose` may be forced home over a system
/// that bounced it, and `springBack` is handed to the system
/// as a cancellation at rest, so its own threshold can never
/// finish a swipe the driver had already kept.
enum HomeEdgeReleaseOutcome {
    /// Inside the commit line: the app stays, for good.
    case springBack
    /// Committed on velocity alone, well inside the deep
    /// line: the system is asked to finish it, and if the
    /// system springs it back instead, that rebound stands.
    case flickClose
    /// Travelled deep: home, even over a system that bounced
    /// it or never took the gesture at all.
    case deepClose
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
    private static var isolation: HomeCrossPageCloneIsolation?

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
    /// this first, but its quarantine only truly isolates with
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
        overlay.layer.add(shrink, forKey: "crossPageShrink")
        let fade = CAKeyframeAnimation(keyPath: "opacity")
        fade.values = opacities
        fade.keyTimes = keyTimes
        fade.calculationMode = .linear
        fade.duration = duration
        overlay.layer.add(fade, forKey: "crossPageFade")
        // Gone whole when the trip lands, as before: the model
        // already stands faded at the landing, so this only
        // takes the empty picture off the window.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            overlay.removeFromSuperview()
        }
        LCNavLog("[LCNav] cross-page close entered: from=%.0f,%.0f %.0fx%.0f startScale=%.3f endScale=%.3f centre=0.50,0.30 duration=0.35 exponential-ease-out fade=smoothstep-from-0.22 cover=%@",
                 rect.origin.x, rect.origin.y, rect.width, rect.height,
                 startScaleX, endScale, cover != nil ? "isolated" : "MISSING")
    }
}

/// The system's zoom clone, kept off the glass for one
/// cross-page close — this close's own isolation, deliberately
/// not the switcher's quarantine reused: that one is wound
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
/// Bounded whole: one display link re-hides on every frame (a
/// copy the cancelled dismissal adds or unhides mid-spring
/// never reaches the glass, the link running before the frame
/// renders), and it dies six frames after the cover really
/// leaves the window, at a hard two seconds whatever happens
/// (the owners' settle polls take the cover down by ~1.5), or
/// when a newer close supersedes it. No standing timer, no
/// snapshot, no second blur; the per-frame work is one
/// container's subview list for well under two seconds.
///
/// Given back: only a recorded view still standing directly in
/// the window and not the cover's branch — a view of ours the
/// container pass caught. A transition container's siblings
/// are never restored, so a lingering clone cannot be put back
/// on the glass by the cleanup, and the cover's branch stays
/// its owner's, hidden, exactly as the old close left it. New
/// subviews are only ever taken while the old cover still
/// stands in the window: once it is gone the link only re-hides
/// what it already holds, so a fresh cover presented straight
/// after can never be caught by a dying isolation.
private final class HomeCrossPageCloneIsolation: NSObject {
    private final class HeldView { weak var view: UIView?; init(_ v: UIView) { view = v } }

    private weak var cover: UIView?
    private weak var window: UIWindow?
    private weak var picture: UIView?
    private weak var container: UIView?
    private var held: [(view: HeldView, wasHidden: Bool, isCoverBranch: Bool)] = []
    private var link: CADisplayLink?
    private var startedAt: CFTimeInterval = 0
    private var coverGoneFrames = 0
    private var finished = false
    var onFinish: (() -> Void)?

    init(cover: UIView, window: UIWindow, picture: UIView) {
        self.cover = cover
        self.window = window
        self.picture = picture
        super.init()
    }

    func begin() {
        startedAt = CACurrentMediaTime()
        applyPass()
        LCNavLog("[LCNav] cross-page isolation: container=%@ hid=%d views=%@",
                 container.map { NSStringFromClass(type(of: $0)) } ?? "none",
                 held.count,
                 held.compactMap { $0.view.view.map { NSStringFromClass(type(of: $0)) } }
                     .joined(separator: ","))
        let standing = CADisplayLink(target: self, selector: #selector(tick(_:)))
        standing.add(to: .main, forMode: .common)
        link = standing
    }

    @objc private func tick(_ link: CADisplayLink) {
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

    func finish(reason: String) {
        guard !finished else { return }
        finished = true
        link?.invalidate()
        link = nil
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
    private func applyPass() {
        cover?.isHidden = true
        for entry in held { entry.view.view?.isHidden = true }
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
        let exempt = HomeWallpaperLayer.quarantineExemptViews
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
                sub.isHidden = true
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
    private static func isPlainDimming(_ view: UIView, in container: UIView) -> Bool {
        guard view.subviews.isEmpty, view.layer.contents == nil,
              let colour = view.backgroundColor,
              view.bounds.width > container.bounds.width * 0.8,
              view.bounds.height > container.bounds.height * 0.8 else { return false }
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        return colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            && red < 0.15 && green < 0.15 && blue < 0.15 && alpha > 0.02
    }
}

/// A narrow sensor strip sitting *inside* a guest window's container, above
/// the guest scene — the one spot proven to receive touches over a remote
/// scene (the drag strip and the tap-outside scrim live there too). A gesture
/// on the host window never sees a touch that starts on the scene: the system
/// routes those straight to the guest process, which is why the window-level
/// driver that works for Settings (all host views) cannot work over an app.
///
/// The right strip always claims its touch (going home). The left strip asks
/// its gate first — synchronously, inside the hit test — and declining means
/// the touch falls through to the scene below untouched, so the guest's own
/// interactive pop runs exactly as if the strip were not there.
///
/// The strip only *claims* the touch; it carries no recognizer of its own.
/// The driver lives on the window, exactly as it does for Settings, and
/// recognises a strip touch by `touch.view`. A driver on the 24-point strip
/// itself (exclusive touch, touches cancelled in the view, the system's
/// targets copied onto it after the fact) tracked the finger on device but
/// never moved the system's dismissal with it — the cover only closed when
/// the release fallback fired. Whatever the private interaction checks
/// about the recognizer feeding it, the window-level shape is the one
/// proven to follow the finger, so the guest now uses that shape verbatim
/// and the strips are reduced to touch arbitration.
final class LCEdgeSensorView: UIView {
    /// Mid grey at the exact alpha already proven to claim touches
    /// over the guest scene. The alpha is the part that must not move:
    /// 0.004 claimed on device, and fully clear did not (the run that
    /// cleared the strips lost both edges outright), so whatever
    /// non-clear test the remote-scene hit path makes, 0.004 passes
    /// it and no smaller value is known to. What was wrong was the
    /// colour, not the alpha: white at 0.004 is the first step above
    /// an OLED's true black, plainly a pale band on a dark app, and
    /// black would merely trade that for a step below white on a
    /// light one. Mid grey halves the worst case in both directions
    /// by construction — over black it adds 0.5 * 0.004, over white
    /// it takes the same away, about half of one 8-bit step either
    /// way, and over anything mid-toned less still — while the
    /// colour's alpha, the only thing the touch path can be testing,
    /// stays bit-for-bit the proven value. Deliberately not pushed
    /// lower: a strip a hair more visible is a cosmetic fault, a
    /// strip that stops claiming is dead edges, and that trade was
    /// already made once and lost.
    /// During the close interaction itself the tint goes fully clear
    /// (see `setStripTintVisible`) — a background-colour change never
    /// cancels a touch; only hidden / alpha < 0.01 / interaction off do.
    static var tint: UIColor { UIColor(white: 0.5, alpha: 0.004) }
    let side: LCEdgeSide
    /// Left only: true unless the guest is confirmed able to go back.
    var shouldClaim: (() -> Bool)?

    init(side: LCEdgeSide) {
        self.side = side
        super.init(frame: .zero)
        // The same faintest tint the drag strip carries, and nothing else:
        // a fully clear view does not claim touches over the guest scene in
        // this window stack. A stretched near-clear `layer.contents` pixel
        // was added here on a touch-deferring theory and was plainly
        // visible as a pale band down the right edge on device, while the
        // plain tinted top strip claims its touches fine — so one layer,
        // like the top strip, view alpha untouched, not opaque.
        backgroundColor = Self.tint
        alpha = 1
        isOpaque = false
        accessibilityElementsHidden = true
        // No exclusive touch either: the window's driver must be offered
        // this touch as an ancestor's recognizer, and exclusivity is one
        // more difference from the accepted Settings shape for nothing.
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        // The left gate is asked unconditionally, event or no event. An
        // `event != nil` loophole here meant a probe with no event (and any
        // routing pass that asks before the event exists) saw the strip
        // claim the edge, and a tinted host view that has claimed a touch
        // cannot hand it on to the guest afterwards — level 2 went home.
        // The window also physically hides this strip whenever the guest
        // is confirmed able to go back; this is the belt to that brace.
        guard side == .left else { return true }
        return shouldClaim?() ?? false
    }
}

/// 左右边缘滑动返回，驱动的是系统 zoom 全屏呈现自带的“捏合关闭”交互
/// （`_UITransformGestureRecognizer` / `_UIPinchDismissSubInteraction.handlePinch:`）。
/// 动画、缩小、跟手、松手落回图标全部由系统原生 zoom 转场完成；
/// 这里只负责把边缘单指滑动换算成捏合关闭连续的 scale / velocity / location 输入，
/// 不做任何 layer 位移、缩放补偿、镜像或自写动画。
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    /// The one driver, on the window, guest and Settings alike.
    private var driver: EdgePinchDismissDriver?
    private weak var nativePinch: UIGestureRecognizer?
    private var strips: [LCEdgeSensorView] = []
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
    private let cachedZoomPans = NSHashTable<UIGestureRecognizer>.weakObjects()
    /// A pan scan has run since the presentation settled. Until then the
    /// cache is not trusted: a scan during the entrance can match only
    /// part of what the system eventually installs (the real edge pan
    /// lands with the dismissal interaction, after the zoom), and
    /// serving that partial cache forever left the system's own left
    /// pan enabled to drive the cover alongside our driver on the first
    /// swipe after opening — the picture ran off to the top-left once,
    /// then behaved. Cleared with the cache in `remove`.
    private var panScanSettled = false
    /// When the last full pan scan ran, and whether a finger has landed
    /// on this cover yet. Settled used to mean trusted forever, and it
    /// was settled by a scan taken before the window was even adopted
    /// into the cover — a nonempty cache of whatever existed then, and
    /// the dismissal the adoption provoked never looked for again. A
    /// touch now forces a full scan on this cover's first finger, and
    /// again whenever the last one is more than a second old; the
    /// timed suppressions between touches still ride the cache.
    private var lastFullPanScanAt: TimeInterval = 0
    private var didLogSettledRecognizers = false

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
    private func suppressZoomEdgePans(in window: UIWindow, forceFullScan: Bool = false) {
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
    private func suppressZoomEdgePansAtTouch(in window: UIWindow) {
        // No first-touch recognizer log here any more: it was the one
        // piece of work only the first swipe after opening ever paid
        // — ivar reflection over every ancestor recognizer and a
        // log-file open/write/close inside `touchesBegan`, stalling
        // the main thread at touch-down so the first moved events
        // arrived coalesced. The settled log says the same thing,
        // taken before any finger. First and later touches now run
        // exactly the same code.
        let known = cachedZoomPans.allObjects
        if panScanSettled, !known.isEmpty {
            for pan in known { pan.isEnabled = false }
            return
        }
        // Scan off the touch path: this touch rides the cache as
        // it stands, the full ancestor scan lands a runloop later.
        for pan in known { pan.isEnabled = false }
        DispatchQueue.main.async { [weak self, weak window] in
            guard let self, let window else { return }
            self.suppressZoomEdgePans(in: window)
        }
    }

    /// The presented view's recognizers and its ancestors' up to the
    /// window, one line: class, enabled, state, targets. Which of the
    /// system's dismissal gestures this system really installs — edge
    /// pan, pinch, and the content swipe that was never suppressed —
    /// is a private name away from guesswork, and a device log should
    /// say it outright instead of leaving the next round to infer it
    /// from a picture running to the top-left. Guest only, at settled
    /// and at the first touch, never per swipe.
    private func logAncestorRecognizers(_ label: String) {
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

    private func ancestorRecognizers() -> [UIGestureRecognizer] {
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
    private func logRecognizersDrivingAlongside() {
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
        // Settled: no timed full scans any more, settled cache or
        // not. A touch re-disables the known pans, and an unknown
        // set is scanned off the touch path (see
        // `suppressZoomEdgePansAtTouch`).
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        // Once per cover, after suppression, so the line shows what
        // stands enabled over the finished hierarchy — settled can
        // report twice (the window's finish, then viewDidAppear).
        if !didLogSettledRecognizers {
            didLogSettledRecognizers = true
            logAncestorRecognizers("settled")
        }
    }
    private weak var nativeLeftEdgePan: UIGestureRecognizer?
    /// The mirror installed on a window. The presented screen tears it down as
    /// it goes away so the single-finger edge driver can never linger on the
    /// Home Screen and keep driving the old pinch-dismiss interaction.
    private static weak var active: HomeNativeZoomMirror?

    static func tearDownActive() {
        active?.remove()
    }
    private weak var presentedController: UIViewController?
    private var retries: [DispatchWorkItem] = []
    private var leftPanSuppression: [DispatchWorkItem] = []
    private var isInstalledFlag = false
    private let gestureDelegate = EdgePinchGestureDelegate()
    /// One driver per window, across mirrors: a guest cover and a
    /// Settings cover share the main window, and a driver left
    /// standing by one must never drive under the other.
    private static let windowDrivers =
        NSMapTable<UIWindow, EdgePinchDismissDriver>.weakToWeakObjects()

    private func claimWindowDriver(_ gesture: EdgePinchDismissDriver, in window: UIWindow) {
        if let existing = Self.windowDrivers.object(forKey: window), existing !== gesture {
            LCNavLog("[LCNav] window driver replaced: %@ driver removed for %@",
                     existing.diagnosticLabel, diagnosticLabel)
            existing.view?.removeGestureRecognizer(existing)
        }
        Self.windowDrivers.setObject(gesture, forKey: window)
    }

    /// The system's targets join once each, however often a scan
    /// lands: a duplicate target would hand `handlePinch:` the
    /// same frame twice.
    private func addTargets(_ pairs: [TargetAction], to gesture: EdgePinchDismissDriver) {
        for pair in pairs {
            let key = "\(ObjectIdentifier(pair.target))|\(NSStringFromSelector(pair.action))"
            guard gesture.addedTargetKeys.insert(key).inserted else { continue }
            gesture.addTarget(pair.target, action: pair.action)
        }
    }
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
    private var presentationHasSettled = false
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
    private func ensureWindowDriver(in window: UIWindow) {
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
        claimWindowDriver(gesture, in: window)
        window.addGestureRecognizer(gesture)
        driver = gesture
    }

    private func makeDriver(guest: Bool) -> EdgePinchDismissDriver {
        let gesture = EdgePinchDismissDriver(target: nil, action: nil)
        // Verbatim the accepted Settings shape, guest included: on the
        // window, touches not cancelled in the view, nothing delayed.
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        // Named, so the section index's veto bypass can answer for
        // this one recognizer and no other (see `AppsSectionIndexEdge`).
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
            // Snapshot capture and the pinch scan off the touch
            // path: a runloop later, still ahead of the first
            // moved frame in the ordinary run, and a began that
            // somehow lands first captures fresh on its own door.
            DispatchQueue.main.async { [weak self, weak window] in
                guard let self, let window else { return }
                self.onEdgeTouchBegan?()
                guard !self.isInstalledFlag else { return }
                self.attempt(in: window)
                if !self.isInstalledFlag {
                    LCNavLog("[LCNav] edge touch: no system pinch dismissal found in window; release fallback armed")
                }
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
            gestureDelegate.presentedView = presentedController.view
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

    private func attempt(in window: UIWindow) {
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

        // Guest and Settings alike: the system's zoom dismissal
        // pans off, both edges, exactly matched, ancestor chain
        // only. Settings used to switch off one bare-rule left
        // pan found anywhere in any window; the right edge's pan
        // stayed live beside our driver. The original pinch stays
        // enabled — disabling it may switch off the very
        // interaction our copied target feeds.
        suppressZoomEdgePans(in: window)

        if strips.isEmpty {
            let gesture = makeDriver(guest: false)
            gesture.driverWindow = window
            addTargets(pairs, to: gesture)
            gesture.pinchTargetsInstalled = true
            claimWindowDriver(gesture, in: window)
            window.addGestureRecognizer(gesture)
            driver = gesture
        } else {
            // The one window driver, already tracking fingers since
            // `install`; the system's pinch targets simply join it.
            // Everything after the touch lands — scale, velocity, release
            // — is the very driver Settings/Sources use, unchanged.
            ensureWindowDriver(in: window)
            guard let gesture = driver else { return }
            addTargets(pairs, to: gesture)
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
        if let driver {
            if let installedWindow,
               Self.windowDrivers.object(forKey: installedWindow) === driver {
                Self.windowDrivers.removeObject(forKey: installedWindow)
            }
            (driver.view ?? installedWindow)?.removeGestureRecognizer(driver)
        }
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

    // MARK: 查找系统的关闭驱动

    private static func allRecognizers(in window: UIWindow) -> [UIGestureRecognizer] {
        var roots: [UIView] = [window]
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for candidate in windowScene.windows where !roots.contains(where: { $0 === candidate }) {
                roots.append(candidate)
            }
        }
        var result: [UIGestureRecognizer] = []
        var seen: Set<ObjectIdentifier> = []
        for root in roots {
            collect(in: root, into: &result, seen: &seen)
        }
        return result
    }

    private static func collect(in view: UIView, into result: inout [UIGestureRecognizer],
                                seen: inout Set<ObjectIdentifier>) {
        if let recognizers = view.gestureRecognizers {
            // A set, not `result.contains`: the desktop under the cover
            // makes this list long, and the quadratic check was part of
            // every scan's main-thread stall.
            for recognizer in recognizers where seen.insert(ObjectIdentifier(recognizer)).inserted {
                result.append(recognizer)
            }
        }
        for subview in view.subviews {
            collect(in: subview, into: &result, seen: &seen)
        }
    }

    /// Where the dismissal is looked for, nearest first: the presented
    /// view and its ancestors up to the window (the presentation container
    /// the system hangs its dismissal on is one of them), then the rest of
    /// this window, then every other window. Through the SwiftUI cover the
    /// desktop stays in the window under the presentation, so a flat
    /// hierarchy walk meets the desktop's recognizers first — which is how
    /// a loose match copies a bystander. Tiers keep the loose passes, but
    /// make them look at this cover before anything else.
    ///
    /// Lazy, tier by tier, and memoised: the dismissal is on an
    /// ancestor in the normal case, and building all three up front
    /// walked the whole window and then every window — desktop,
    /// icons, dock and all — on the main thread for a scan whose
    /// first tier already had the answer. Same tiers, same order,
    /// same matches; a wider tier is only walked when a pass really
    /// reaches it.
    private func recognizerTierProvider(in window: UIWindow) -> (Int) -> [UIGestureRecognizer] {
        var seen: Set<ObjectIdentifier> = []
        var computed: [[UIGestureRecognizer]] = []
        let presentedView = presentedController?.viewIfLoaded
        func fresh(_ list: [UIGestureRecognizer]) -> [UIGestureRecognizer] {
            list.filter { recognizer in
                !(recognizer is EdgePinchDismissDriver)
                    && seen.insert(ObjectIdentifier(recognizer)).inserted
            }
        }
        func tier(_ index: Int) -> [UIGestureRecognizer] {
            while computed.count <= index {
                switch computed.count {
                case 0:
                    var ancestors: [UIGestureRecognizer] = []
                    var view = presentedView
                    while let current = view {
                        ancestors += current.gestureRecognizers ?? []
                        if current === window { break }
                        view = current.superview
                    }
                    computed.append(fresh(ancestors))
                case 1:
                    var inWindow: [UIGestureRecognizer] = []
                    var collected: Set<ObjectIdentifier> = []
                    Self.collect(in: window, into: &inWindow, seen: &collected)
                    computed.append(fresh(inWindow))
                default:
                    computed.append(fresh(Self.allRecognizers(in: window)))
                }
            }
            return computed[index]
        }
        return tier
    }

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    private func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        let tier = recognizerTierProvider(in: window)
        // Memoised for the scan: four passes ask every recognizer its
        // names, and each answer is ivar reflection — once each is enough.
        var namesCache: [ObjectIdentifier: (className: String, pairs: [(selector: String, targetClass: String)])] = [:]
        func names(_ recognizer: UIGestureRecognizer) -> (className: String, pairs: [(selector: String, targetClass: String)]) {
            if let cached = namesCache[ObjectIdentifier(recognizer)] { return cached }
            let found = (NSStringFromClass(type(of: recognizer)).lowercased(),
                         Self.targetPairs(of: recognizer).map {
                             (NSStringFromSelector($0.action).lowercased(),
                              NSStringFromClass(type(of: $0.target)).lowercased())
                         })
            namesCache[ObjectIdentifier(recognizer)] = found
            return found
        }
        // Exact passes first, then the baseline's loose passes
        // restored verbatim — exact-only left the guest's edges
        // with no follow-finger at all on device (flash to the
        // icon corner / spring-back), and the baseline scan is
        // the one Settings was accepted with.
        func firstMatch(pass: String, tiers: ClosedRange<Int> = 0...2,
                        where matches: (UIGestureRecognizer) -> Bool) -> UIGestureRecognizer? {
            for index in tiers {
                for recognizer in tier(index) where matches(recognizer) {
                    let found = names(recognizer)
                    LCNavLog("[LCNav] pinch scan hit pass=%@ tier=%d class=%@ targets=%@ view=%@ enabled=%@",
                          pass, index, NSStringFromClass(type(of: recognizer)),
                          found.pairs.map { "\($0.targetClass).\($0.selector)" }.joined(separator: ","),
                          recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil",
                          recognizer.isEnabled ? "yes" : "no")
                    return recognizer
                }
            }
            return nil
        }
        if let hit = firstMatch(pass: "exact-target", where: {
            names($0).pairs.contains(where: { $0.targetClass.contains("pinchdismiss") })
        }) { return hit }
        if let hit = firstMatch(pass: "exact-selector", where: {
            names($0).pairs.contains(where: { $0.selector.contains("handlepinch") && $0.targetClass.contains("dismiss") })
        }) { return hit }
        let looseTiers: ClosedRange<Int> =
            (strips.isEmpty || presentationHasSettled) ? 0...2 : 0...0
        if let hit = firstMatch(pass: "baseline-loose", tiers: looseTiers, where: { recognizer in
            let found = names(recognizer)
            return found.pairs.contains { pair in
                pair.selector.contains("pinch")
                    || pair.targetClass.contains("pinchdismiss")
                    || found.className.contains("transformgesturerecognizer")
            }
        }) { return hit }
        if let hit = firstMatch(pass: "baseline-pinch", tiers: looseTiers, where: {
            $0 is UIPinchGestureRecognizer && !names($0).pairs.isEmpty
        }) { return hit }
        LCNavLog("[LCNav] pinch scan: nothing among %d recognizers",
              (0...2).reduce(0) { $0 + tier($1).count })
        return nil
    }

    /// Guest path only: the system's zoom dismissal pans, all of them,
    /// exactly matched — `_UIParallaxTransitionPanGestureRecognizer` by
    /// class, or a target naming `_UIEdgePanDismissSubInteraction`, and
    /// now the third dismissal gesture the zoom installs, the content
    /// swipe / swipe-down, which nothing here had ever suppressed.
    /// That asymmetry is the left edge's: our synthetic pinch is a
    /// continuous mirror of the right, but the delegate allows simultaneous
    /// recognition, so a content swipe left enabled takes a leftward-
    /// starting finger first and drives the same cover its own way —
    /// on device, off to the top-left. Pans only, still: the original
    /// pinch stays enabled, as it does for Settings, and the delegate
    /// is not turned to false, which would let a bystander cancel the
    /// edge swipe instead.
    ///
    /// The old finder returned the *first* match and tried a bare
    /// `UIScreenEdgePanGestureRecognizer` before the exact rule, with no
    /// `isEnabled` filter: through the cover the desktop is still in the
    /// window, its navigation pop is exactly such a bare left edge pan and
    /// comes first in the walk, so the system's own parallax pan was never
    /// the one switched off — a left swipe just after opening was the
    /// system pan and our driver driving the same cover at once. No bare
    /// rule here, so no navigation pop, the desktop's included, can match.
    /// Returns every pan it matched, enabled or not, so the caller can
    /// cache them and never scan for them again.
    /// Ancestor chain only — the presented view up to the window, where
    /// the system hangs this cover's dismissal. The old walk crossed
    /// every window and the whole desktop under the cover, so the
    /// widened rules below could never be trusted: somebody else's
    /// sheet swipe, or the desktop navigation's own pop, was one
    /// private name away. In the chain there is no desktop pop (it
    /// lives on the navigation view, a sibling under the cover, never
    /// an ancestor) and no other window's anything, so a target that
    /// names a dismissal and not the pinch is this cover's, whatever
    /// this system calls it. Every full scan logs its whole matched
    /// list, already-disabled included: "nothing was disabled" and
    /// "it was already off" used to read exactly alike in a log.
    @discardableResult
    private func disableNativeZoomEdgePans() -> [UIGestureRecognizer] {
        let ancestors = ancestorRecognizers()
        let matched = ancestors.filter {
            !($0 is EdgePinchDismissDriver) && Self.isNativeZoomDismissPan($0)
        }
        let entries = matched.map { recognizer in
            let targets = Self.targetPairs(of: recognizer)
                .map { "\(NSStringFromClass(type(of: $0.target))).\(NSStringFromSelector($0.action))" }
                .joined(separator: ",")
            return "\(NSStringFromClass(type(of: recognizer)))"
                + "[on=\(recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil")"
                + " wasEnabled=\(recognizer.isEnabled)"
                + " targets=\(targets.isEmpty ? "none" : targets)]"
        }
        LCNavLog("[LCNav] zoom pan full scan ancestors=%d matched=%d: %@",
                 ancestors.count, matched.count,
                 entries.isEmpty ? "none" : entries.joined(separator: " | "))
        for recognizer in matched { recognizer.isEnabled = false }
        return matched
    }

    private static func isNativeZoomDismissPan(_ recognizer: UIGestureRecognizer) -> Bool {
        let className = NSStringFromClass(type(of: recognizer)).lowercased()
        if className.contains("parallaxtransition")
            || className.contains("contentswipedismiss") || className.contains("swipedown") {
            return true
        }
        // The pinch is never touched, by shape or by name: it is the
        // interaction our driver feeds, and disabling it may switch
        // the very dismissal off.
        if recognizer is UIPinchGestureRecognizer
            || className.contains("pinch") || className.contains("transformgesture") {
            return false
        }
        return targetPairs(of: recognizer).contains {
            let target = NSStringFromClass(type(of: $0.target)).lowercased()
            if target.contains("edgepandismiss") || target.contains("swipedismiss")
                || target.contains("contentpan") {
                return true
            }
            // Fallback, safe only because the caller walks the ancestor
            // chain alone: any other dismissal target this system
            // hangs over the cover, the pinch's excepted. A renamed
            // private interaction is then still suppressed instead of
            // driving the cover alongside our driver.
            return target.contains("dismiss") && !target.contains("pinch")
        }
    }

    private func scheduleLeftPanSuppression(in window: UIWindow) {
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        for delay in [0.15, 0.4, 0.8, 1.3, 2.0, 3.0, 4.5] {
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window else { return }
                if let work { self.leftPanSuppression.removeAll { $0 === work } }
                // Cached once known, so the timed suppressions that
                // land inside a swipe just after opening no longer
                // walk the ancestor chain mid-gesture. Cancelled
                // whole at settled; Settings, which never reports
                // settled, keeps them as its late-pan cover.
                self.suppressZoomEdgePans(in: window)
            }
            if let work {
                leftPanSuppression.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
    }

    /// 左缘在导航子页面里应优先返回上一页，不抢系统的交互返回。
    static func hasPushedNavigation(in window: UIWindow) -> Bool {
        var result = false
        func visit(_ vc: UIViewController?) {
            guard !result, let vc else { return }
            if let nav = vc as? UINavigationController {
                if nav.viewControllers.count > 1 { result = true; return }
                for child in nav.viewControllers { visit(child) }
            }
            if let presented = vc.presentedViewController { visit(presented) }
            for child in vc.children { visit(child) }
        }
        visit(window.rootViewController)
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows where w !== window {
                visit(w.rootViewController)
            }
        }
        return result
    }

    /// Deepest navigation stack in this one window (0: none).
    /// Touch-down only, for the section-index check below: the
    /// typed Settings path still says Apps while an app's own
    /// settings stand pushed over it, and the depth is what tells
    /// the letters' page (2) from that page (3). This window
    /// alone, never the others `hasPushedNavigation` walks: a
    /// guest or desktop stack elsewhere says nothing about which
    /// Settings page is on the glass here.
    static func navigationDepth(in window: UIWindow) -> Int {
        var depth = 0
        func visit(_ vc: UIViewController?) {
            guard let vc else { return }
            if let nav = vc as? UINavigationController {
                depth = max(depth, nav.viewControllers.count)
                for child in nav.viewControllers { visit(child) }
            }
            if let presented = vc.presentedViewController { visit(presented) }
            for child in vc.children { visit(child) }
        }
        visit(window.rootViewController)
        return depth
    }

    // MARK: target/action 读取

    private struct TargetAction {
        let target: AnyObject
        let action: Selector
    }

    /// `_targets` read defensively: the ivar must exist with an
    /// object type, hold an array, and each entry must carry an
    /// object `_target` and a selector `_action` the target
    /// actually responds to. Anything else degrades to no pairs
    /// — the scan finds nothing and the release fallback closes
    /// the cover — never a crash or a copied bystander.
    private static func targetPairs(of gesture: UIGestureRecognizer) -> [TargetAction] {
        guard let rawTargets = objectIvar(gesture, named: "_targets") as? [AnyObject] else {
            return []
        }
        var result: [TargetAction] = []
        for rawTarget in rawTargets {
            guard let target = objectIvar(rawTarget, named: "_target"),
                  let action = selectorIvar(rawTarget, named: "_action"),
                  target.responds(to: action) else { continue }
            result.append(TargetAction(target: target, action: action))
        }
        return result
    }

    private static func objectIvar(_ object: AnyObject, named name: String) -> AnyObject? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                // Object-typed only: reading a struct/scalar ivar
                // as an object is a crash, not a nil.
                guard let encoding = ivar_getTypeEncoding(ivar),
                      encoding.pointee == UInt8(ascii: "@") else { return nil }
                return object_getIvar(object, ivar) as AnyObject?
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }

    private static func selectorIvar(_ object: AnyObject, named name: String) -> Selector? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                guard let encoding = ivar_getTypeEncoding(ivar),
                      encoding.pointee == UInt8(ascii: ":") else { return nil }
                let offset = ivar_getOffset(ivar)
                let pointer = Unmanaged.passUnretained(object).toOpaque().advanced(by: offset)
                return pointer.assumingMemoryBound(to: Selector.self).pointee
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }
}

/// 左右边缘单指滑动，伪装成系统的“捏合缩小”：scale 从 1 递减、
/// velocity 为负、中心点就是手指真实位置。它把系统的 `handlePinch:` 当作
/// 自己的 target，所以缩放、跟手、松手回图标全部由系统原生 zoom 关闭交互完成。
private final class EdgePinchDismissDriver: UIPinchGestureRecognizer {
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
    /// The release crossed the commit line (see the mirror's
    /// `onEdgeInteractionCommitted`): fired once, at the decision,
    /// before the drive home or the ended that follows it.
    var onCommitted: (() -> Void)?
    /// A finger just landed on a strip: the owner's chance for one last,
    /// surest scan for the system's dismissal interaction.
    var onTouchBegan: ((UIWindow) -> Void)?
    /// Guest: the mirror's cached edge-pan suppression, so a touch never
    /// pays a whole-window scan for pans already known.
    var onSuppressEdgePans: ((UIWindow) -> Void)?
    /// A claimed finger left, or was abandoned, before the swipe
    /// began (see the mirror's `onEdgeTouchAbandoned`).
    var onTouchAbandoned: (() -> Void)?
    /// The swipe held still well in (see the mirror's
    /// `onEdgeInteractionHeld`): true when the switcher took the
    /// screen, and this driver is cancelled under it.
    var onHold: ((CGFloat) -> Bool)?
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
    private var trackedTouch: UITouch?
    /// A finger is on this driver right now, swipe begun or not. The
    /// mirror must never add the system's pinch targets in this state
    /// (see `attempt`).
    var isTrackingTouch: Bool { trackedTouch != nil }
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    /// The point reported to the native pinch-dismiss interaction while the
    /// edge swipe is driving it: the far side of the screen from the edge
    /// being pulled from, so the whole screen shrinks toward the direction
    /// the finger is travelling (left→right swipe shrinks and drifts right,
    /// right→left shrinks and drifts left) instead of collapsing around the
    /// finger/center. Not all the way at the opposite edge: pinning the very
    /// edge kept that side from shrinking at all, so 0.78 leaves it moving a
    /// little too while the near side leads.
    private var reportedPoint: CGPoint = .zero
    /// Pivot the shrink on the edge the swipe starts from. With a shrink of
    /// one screen-width the fitted translation then equals the finger travel
    /// for the entire swipe, keeping the leading edge under the finger and
    /// the far edge pinned inside the screen, instead of the translation
    /// saturating a sixth of the way across.
    private func anchorX(for edge: LCEdgeSide, width: CGFloat) -> CGFloat {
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
        edge == .left ? 0 : width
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
    private struct DiagFrame {
        var index: Int
        var state: Int
        var scale: CGFloat
        var translation: CGPoint
        var reported: CGPoint
        var velocity: CGFloat
        var travel: CGFloat
        var point: CGPoint

        var line: String {
            String(
                format: "f%d st=%d s=%.3f t=(%.1f,%.1f) c=(%.0f,%.0f) v=%.2f travel=%.0f x=%.0f y=%.0f",
                index, state, scale,
                translation.x, translation.y,
                reported.x, reported.y, velocity,
                travel, point.x, point.y)
        }
    }
    private var diagFrames: [DiagFrame] = []
    private var diagGetters: [(kind: String, view: String, near: UInt, far: UInt)] = []

    @inline(never)
    private func diagRecordGetter(_ kind: String, view: UIView?) {
        guard hasBegun, diagGetters.count < 8 else { return }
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

    private func diagFlush(_ label: String) {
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
    private var hasLocation = false
    private var startTimestamp: TimeInterval = 0
    private var startEdge: LCEdgeSide?
    /// This touch landed on the right rim of Settings > Apps while
    /// the system's section index of letters stood there (see
    /// `AppsSectionIndexEdge`): the rim was claimed wider for it,
    /// its hit chain may not veto this driver, and
    /// `touchesMoved` asks it for the ordinary page's angle
    /// alone, so a tap on a letter or a scrub down the letters
    /// is the index's, and a swipe across is the driver's.
    private var startOverSectionIndex = false
    /// The letters are showing, and this is Settings' own driver:
    /// named as well as counted, so a Settings kept alive for the
    /// cards can never lend its wide rim to Sources or an app's
    /// settings if its disappear was never called.
    private var appsSectionIndexShowing: Bool {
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
    private var indexDiagMaxInboard: CGFloat = 0
    private var indexDiagDyAtMax: CGFloat = 0
    private var indexDiagMoves = 0
    /// What this index touch landed on, and the chain recognizers
    /// stopped when it plainly came across (see
    /// `AppsSectionIndexEdge`): restored whole in `clearTracking`,
    /// the one door every exit of a touch already goes through —
    /// ended, cancelled, reset, abandoned, cards — so no path can
    /// leave the list's own recognizers off.
    private weak var indexHitView: UIView?
    private var indexStoppedRecognizers: [UIGestureRecognizer] = []

    private func logSectionIndexRefusal(_ how: String) {
        guard startOverSectionIndex, !hasBegun else { return }
        LCNavLog("[LCNav] apps index right edge REFUSED how=%@ startX=%.0f moves=%d maxInboard=%.0f dyAtMax=%.0f state=%d",
                 how, startPoint.x, indexDiagMoves,
                 indexDiagMaxInboard, indexDiagDyAtMax, state.rawValue)
    }
    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var currentScale: CGFloat = 1
    private var currentVelocity: CGFloat = 0
    /// Finger velocity in window points/second, sign and all: a left-edge
    /// swipe moving right reports +x. This used to be derived in
    /// `velocityInView` from the pinch velocity, which is negative while
    /// closing on EITHER edge -- so the left edge told the system the
    /// picture was flying back toward the rim at the very moment it was
    /// deciding whether to finish the dismissal.
    private var currentTranslationVelocity: CGPoint = .zero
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
    private var zoomTuning = HomeZoomAnimationSettings.defaults
    private var shrinkPerWidth: CGFloat { zoomTuning.shrinkPerWidth }

    /// A pinch velocity as the commit lines were tuned against
    /// it, through the default shrink. The hand that closes is
    /// the same hand whatever the slider says, so slowing the
    /// shrink must not quietly demand a harder flick; what the
    /// system is handed stays the real velocity of the picture
    /// it is actually holding.
    private func decisionVelocity(_ velocity: CGFloat) -> CGFloat {
        velocity * HomeZoomAnimationSettings.defaultShrinkPerWidth / shrinkPerWidth
    }

    /// The one release velocity both closing lines read — the
    /// ordinary release and a pause taken back by swiping on —
    /// so the two can never judge the same hand differently.
    /// Only the last 30ms count, the touch-down sample never
    /// does, and a hand with fewer than two samples in that
    /// window, or under 8ms of span, let go from rest: the
    /// old 60ms window, landing sample and all, read a light
    /// swipe that had already stopped as still flicking home.
    /// Signed as `currentVelocity` is: negative closing. The
    /// velocity reported while dragging keeps its 60ms window;
    /// only the release's decision reads this.
    private func releaseDecisionVelocity(edge: LCEdgeSide, width: CGFloat,
                                         releasePoint: CGPoint,
                                         releaseTimestamp: TimeInterval) -> CGFloat {
        var windowSamples = samples.filter {
            releaseTimestamp - $0.time <= 0.03 && $0.time != startTimestamp
        }
        windowSamples.append((releaseTimestamp, releasePoint))
        guard windowSamples.count >= 2,
              let first = windowSamples.first, let last = windowSamples.last,
              last.time - first.time >= 0.008 else { return 0 }
        let outward: CGFloat = edge == .left ? 1 : -1
        let dt = CGFloat(last.time - first.time)
        return -((outward * (last.point.x - first.point.x) / dt) / width)
            * shrinkPerWidth
    }
    private var hasBegun = false
    private var currentTranslation: CGPoint = .zero
    /// The native pinch-dismiss targets, also called directly with the
    /// changed updates of a release completion (see below), which run
    /// after the finger has left and so cannot ride a touch event.
    var systemTargets: [(target: AnyObject, action: Selector)] = []
    /// Targets already joined, for dedup (see the mirror).
    var addedTargetKeys: Set<String> = []
    private var diagFrameCounter = 0

    /// A committed release the hand did not carry far enough, being
    /// driven the rest of the way.
    /// While one stands, this recognizer is still mid-gesture as far
    /// as the system is concerned: the tracked touch is kept, new
    /// touches are turned away, and `reset` leaves the values alone.
    private struct ReleaseCompletion {
        let edge: LCEdgeSide
        let width: CGFloat
        let height: CGFloat
        /// Outward travel at release, and the travel being driven to.
        let startTravel: CGFloat
        let targetTravel: CGFloat
        /// The hand's vertical offset at release, held: the screen
        /// keeps the height it was let go at while it shrinks, the
        /// fitted room under it only growing.
        let dy: CGFloat
        let startedAt: TimeInterval
        let duration: TimeInterval
        /// What the owner is told when the gesture really ends.
        let progress: CGFloat
        let releaseVelocity: CGFloat
    }
    private var releaseCompletion: ReleaseCompletion?
    private var releaseDisplayLink: CADisplayLink?

    private var window: UIWindow? {
        (view as? UIWindow) ?? view?.window ?? driverWindow
    }

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
        // The letters' chain back exactly as it stood, whichever
        // exit this was; only what we stopped, never a recognizer
        // that was already off.
        for recognizer in indexStoppedRecognizers { recognizer.isEnabled = true }
        indexStoppedRecognizers = []
        indexHitView = nil
    }

    // MARK: The hold that opens the app switcher

    /// A pause well into an edge swipe, iOS's own: swipe fast
    /// or let go and the swipe is exactly the accepted one — same
    /// math, same commit line, same velocities, nothing below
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
    private var dwellWork: DispatchWorkItem?
    private var dwellGeneration = 0
    private var dwellAnchor: CGPoint?
    /// Re-lock while armed: the hand carried on deeper and
    /// stopped again, so the armed mark moves to where it
    /// stopped (no second haptic) instead of the release
    /// reading the whole haul past the first pause as home.
    private var relockWork: DispatchWorkItem?
    private var relockAnchor: CGPoint?
    /// This touch may dwell at all, decided where it landed: for
    /// a guest, a strip claimed it, outside the entrance; for a
    /// built-in screen, this driver claimed an edge at all (its
    /// left already refused a pushed page). Decided then and not
    /// re-read, so a swipe that began mid-entrance cannot become
    /// eligible when the entrance lands under it.
    private var holdEligibleThisTouch = false
    /// The switcher refused this touch once (no cards to show, no
    /// window to show them for): the swipe is unlocked whole and
    /// not asked again under the same finger, or a hand resting
    /// there would re-ask every half second.
    private var holdDeclinedThisTouch = false
    /// The switcher took the screen. Sticky for this driver's whole
    /// life on purpose: the cover it drove is torn down under the
    /// cards and this driver removed with it, and until then no
    /// finger — the one still down, a second one landing on a
    /// strip through the cards' shield, one arriving after UIKit
    /// resets the cancelled recognizer — may drive the picture
    /// under the cards or report an ended for a gesture the
    /// switcher owns.
    private var holdConsumed = false
    /// The pause happened and was answered in the hand alone:
    /// one light tap, nothing on the glass moved, the picture
    /// still the finger's whole. The cards are for the release
    /// — let go still armed and the picture springs from where
    /// the hand held it to its card. Two hands take the pause
    /// back first, as iOS's own gesture reads them: pulling
    /// back inside the disarming line, and carrying on across
    /// plainly — a flick or a long haul past where the pause
    /// armed, let go still meaning home (see
    /// `holdTakenBackBySwipe`). Either way the swipe is simply
    /// the accepted one again. (The cards rising at the pause
    /// itself, picture growing and stack spreading under a
    /// finger still down, is what the device refused.)
    private var holdArmed = false
    /// The scale the hand last held while armed, kept apart from
    /// `currentScale`: UIKit may move this recognizer's state on
    /// (ended, failed, reset under the finger) and `reset` puts
    /// `currentScale` back to 1, but the cards must still start
    /// from the picture the hand was actually holding.
    private var armedScale: CGFloat = 1
    /// Where the pause armed, outward travel and all: the one
    /// mark a hand carrying on across is measured from, never
    /// the rim — a pause taken deep and let go from rest is
    /// past every absolute closing line and is still the cards,
    /// so only what the hand did AFTER the haptic may take the
    /// pause back. Written in `fireHold`, read only while
    /// `holdArmed` stands, so no exit has to clear it.
    private var armedTravel: CGFloat = 0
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
    private var holdEnabled: Bool {
        holdSupported && !acceptsWindowEdges && holdEligibleThisTouch
            && !holdDeclinedThisTouch && onHold != nil
    }

    private func cancelDwell(reason: String? = nil) {
        if dwellAnchor != nil, let reason {
            LCNavLog("[LCNav] %@ hold dwell cancelled: %@", diagnosticLabel, reason)
        }
        dwellGeneration += 1
        dwellWork?.cancel()
        dwellWork = nil
        dwellAnchor = nil
        relockWork?.cancel()
        relockWork = nil
        relockAnchor = nil
    }

    /// One moved frame's worth of dwell, after the frame itself has
    /// been driven. No log here, armed or re-anchored: a log line
    /// opens and closes a file, and this runs inside the gesture
    /// it would be describing.
    private func updateDwell(point: CGPoint, travel: CGFloat, width: CGFloat) {
        guard hasBegun, holdEnabled, !holdConsumed else {
            if dwellAnchor != nil { cancelDwell() }
            return
        }
        if holdArmed {
            // Still the finger's picture, however far it travels
            // now; pulling back inside the disarming line takes
            // the pause back here, and a hand carrying on across
            // is judged once, where it lets go — not mid-drag,
            // where taking the blur and the bar back and then
            // dwelling again could flicker both and tap twice
            // for one hand. No new dwell while armed, so no
            // second tap in the hand for one pause either way.
            // 10, not 24: only a hand plainly back on the rim it
            // came from takes the pause back. 24 was inside the
            // drift of a hand that paused just past the 40-point
            // arming line and then settled or rolled on its way
            // off the glass, so a pause the hand felt could be
            // disarmed by the lift itself.
            if travel < 10 {
                relockWork?.cancel()
                relockWork = nil
                relockAnchor = nil
                holdArmed = false
                HomeWallpaperLayer.restoreDesktopBlurForCover()
                HomeAppSwitcher.cancelPrewarmedWindow()
                LCNavLog("[LCNav] %@ hold disarmed: pulled back to the rim travel=%.0f", diagnosticLabel, travel)
            } else {
                armedScale = currentScale
                onHoldArmedMoved?(currentScale, heldRect())
                // Position plus pause, iOS 27's reading: carried
                // on past the first lock and stopped again well
                // in, the lock moves to this stop. Still means
                // inside 16 points for the same dwell; travelling
                // re-anchors, so a flick home never re-locks.
                let lockTravel = width * zoomTuning.holdLockShare
                if travel >= lockTravel {
                    let movedFar: Bool
                    if let anchor = relockAnchor {
                        let dx = point.x - anchor.x
                        let dy = point.y - anchor.y
                        movedFar = (dx * dx + dy * dy).squareRoot() > 16
                    } else {
                        movedFar = true
                    }
                    if movedFar {
                            relockAnchor = point
                            relockWork?.cancel()
                            var work: DispatchWorkItem?
                            work = DispatchWorkItem { [weak self] in
                                guard let self, self.holdArmed,
                                      self.trackedTouch != nil else { return }
                                self.relockWork = nil
                                self.relockAnchor = nil
                                self.armedTravel = self.startEdge == .right
                                    ? self.startPoint.x - self.latestPoint.x
                                    : self.latestPoint.x - self.startPoint.x
                                self.armedScale = self.currentScale
                                _ = work
                            }
                            relockWork = work
                            if let work {
                                DispatchQueue.main.asyncAfter(
                                    deadline: .now() + zoomTuning.holdDuration,
                                    execute: work)
                            }
                    }
                }
            }
            return
        }
        // Position plus pause, as iOS 27 reads its bottom
        // swipe: only a hand stopped at or past the lock
        // position (the tuning's share of the width, 25% by
        // default) locks multitasking; a pause short of it
        // is just a pause, and letting go there is the
        // ordinary release. Inside 60% of the lock position
        // the dwell cancels, so trembling near the line does
        // not arm and disarm.
        let armingTravel = width * zoomTuning.holdLockShare
        if travel < armingTravel * 0.6 {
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
    private func heldRect() -> CGRect? {
        guard let window, let edge = startEdge else { return nil }
        let width = window.bounds.width
        let height = window.bounds.height
        guard width > 8, height > 8 else { return nil }
        let scale = currentScale
        return CGRect(x: anchorX(for: edge, width: width) * (1 - scale)
                          + currentTranslation.x,
                      y: startPoint.y * (1 - scale) + currentTranslation.y,
                      width: width * scale, height: height * scale)
    }

    /// The hand stopped, well in, for long enough. Nothing on
    /// the glass answers — no cards, no growth, no spread under
    /// a finger still down — only one light tap in the hand says
    /// the pause was read, and the picture goes on following the
    /// finger exactly as before. `commitHoldOnRelease` is where
    /// the cards actually rise, if the hand lets go still armed.
    private func fireHold() {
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
        armedScale = currentScale
        armedTravel = travel
        onHoldArmedMoved?(currentScale, heldRect())
        HomeAppSwitcher.pauseArmedHaptic()
        // The ground blurs from the haptic itself, not from the
        // release: the same one live layer the cards will stand
        // on, faded in under the held screen (already standing
        // where the zoom-blur setting put it there, in which
        // case this changes nothing). Taken back whole if the
        // pause is — rim, refusal or a close.
        // Gradual, on the search pull's clock, where the zoom
        // setting had left the desktop sharp; already standing
        // where it had not, and then this changes nothing.
        // 0.55, the search pull's pace, and it truly
        // travels now: the fraction is the layer's own and
        // the release's pin takes it over mid-travel instead
        // of the reparent snapping it whole (run #59).
        HomeWallpaperLayer.setDesktopBlur(true, duration: 0.55)
        LCNavLog("[LCNav] %@ hold armed edge=%@ travel=%.0f scale=%.3f; picture still the finger's",
                 diagnosticLabel, startEdge == .left ? "left" : "right",
                 travel, currentScale)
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
    /// whole by the ordinary closing line:
    /// - a flick: at least 24 points past the pause AND the
    ///   ordinary flick velocity itself (the tuning's),
    ///   about 724 points a second on a 402 phone). 24 is past
    ///   the dwell's own 16-point still radius and a lifting
    ///   finger's roll, so letting go briskly from the pause
    ///   cannot read as swiping on; a real flick across is
    ///   several times it at several times the speed.
    /// - a haul: 16% of the width past the pause (about 64
    ///   points on that phone, twice the arming travel), at
    ///   any speed — a hand that dragged that much further and
    ///   let go meant the desktop, however slowly it got there,
    ///   while the slow tens of points of settling after a
    ///   haptic stay the cards.
    /// - and either way the release must stand where the
    ///   ordinary line already closes (deep, or flick travel at
    ///   flick velocity), read with the ordinary release's own
    ///   numbers: the same width and the shared release
    ///   velocity (last 30ms, landing sample out). The samples
    ///   are only read, not touched, so the ordinary release
    ///   below re-reads them and finds exactly this velocity —
    ///   a pause taken back here can only land in
    ///   its close (icon, or the cross-page shrink where the
    ///   icon is not on this page), never a spring-back.
    /// A pause taken deep is the case the relative mark exists
    /// for: armed at 180 and let go from rest, delta nothing,
    /// the cards, although every absolute line says deep.
    /// Judged at the lift alone, on purpose: nothing per frame,
    /// no timer, no link, and the blur and status bar the
    /// haptic moved are never flickered mid-drag or dwelt over
    /// twice. A cancelled touch or a reset never asks this —
    /// the system taking the finger is not a hand meaning home,
    /// and those doors keep the cards exactly as before.
    /// One line per armed lift, cards or home, so one device
    /// log convicts a threshold that read a hand wrong.
    private func holdTakenBackBySwipe(edge: LCEdgeSide, point: CGPoint,
                                      timestamp: TimeInterval,
                                      travel: CGFloat) -> Bool {
        guard hasBegun, let window else { return false }
        let width = max(window.bounds.width, 320)
        let velocity = releaseDecisionVelocity(edge: edge, width: width,
                                               releasePoint: point,
                                               releaseTimestamp: timestamp)
        let delta = travel - armedTravel
        let closes = travel >= width * zoomTuning.deepCloseShare
            || (travel >= zoomTuning.flickTravelPoints
                && decisionVelocity(velocity) <= -zoomTuning.flickVelocity)
        let flick = delta >= 24 && decisionVelocity(velocity) <= -zoomTuning.flickVelocity
        let haul = delta >= width * 0.16
        let goesHome = closes && (flick || haul)
        LCNavLog("[LCNav] %@ hold release edge=%@ armedTravel=%.0f travel=%.0f delta=%.0f v=%.2f closes=%@ decision=%@",
                 diagnosticLabel, edge == .left ? "left" : "right",
                 armedTravel, travel, delta, velocity,
                 closes ? "yes" : "no",
                 goesHome ? (flick ? "home-flick" : "home-haul") : "cards")
        return goesHome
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
    private func commitHoldOnRelease(source: String) -> Bool {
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
        guard holdArmed, !holdConsumed, onHold != nil else { return false }
        holdArmed = false
        LCNavLog("[LCNav] %@ hold commit source=%@ state=%d begun=%@ armedScale=%.3f",
                 diagnosticLabel, source, state.rawValue,
                 hasBegun ? "yes" : "no", armedScale)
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
        guard onHold?(armedScale) == true else {
            holdConsumed = false
            HomeWallpaperLayer.restoreDesktopBlurForCover()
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
        if state == .began || state == .changed { state = .cancelled }
        LCNavLog("[LCNav] %@ hold accepted at release; driver cancelled at rest under the cards", diagnosticLabel)
        return true
    }

    /// Teardown's way out of a release completion: the cover is going
    /// away under it, so the drive stops where it stands and nobody
    /// is told a gesture ended — the owner tearing this down already
    /// knows. A no-op on every ordinary path, which clears the
    /// completion before it can be called.
    func releaseSystemPinchIfNeeded() {
        cancelDwell()
        releaseDisplayLink?.invalidate()
        releaseDisplayLink = nil
        releaseCompletion = nil
    }

    /// 尚未开始驱动系统关闭交互时悄悄放弃跟踪（例如第二根手指落下，这是
    /// 真正的双指捏合）。绝不能把 state 设成 .cancelled：那会通知系统
    /// `_UIPinchDismissSubInteraction` 取消并瞬间跳回 1.0，造成画面闪一下。
    private func abandonBeforeDriving() {
        // A claimed guest touch armed the picture swap at touch-down;
        // abandoning it must put the live window back, or a second
        // finger would leave a still picture holding the screen.
        let wasTracking = trackedTouch != nil
        cancelDwell()
        clearTracking()
        if wasTracking { onTouchAbandoned?() }
        startEdge = nil
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        if state == .possible { state = .failed }
    }

    private func point(of touch: UITouch) -> CGPoint? {
        guard let window else { return nil }
        return touch.location(in: window)
    }

    private func stripEdge(for touch: UITouch) -> LCEdgeSide? {
        if let leftStrip, touch.view === leftStrip { return .left }
        if let rightStrip, touch.view === rightStrip { return .right }
        return nil
    }

    /// The window's own edge, entrance only, at the width Settings'
    /// driver has always claimed. The left asks the strip's own gate
    /// — the guest confirmed able to go back keeps its edge even
    /// mid-entrance, where no strip is there to decline for it.
    private func windowEdge(for touch: UITouch, in window: UIWindow) -> LCEdgeSide? {
        let x = touch.location(in: window).x
        let edgeWidth: CGFloat = 34
        if x <= edgeWidth { return (leftStrip?.shouldClaim?() ?? false) ? .left : nil }
        if x >= window.bounds.width - edgeWidth { return .right }
        return nil
    }

    /// While the section index of Settings > Apps shows, nothing
    /// but the system's own pinch may prevent this driver. The
    /// index recognises at touch-down; this driver, on purpose,
    /// only past 3pt — and the delegate's simultaneous recognition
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
        // A release is still being driven to its close: a finger
        // landing inside those few frames is landing on a cover that
        // is already leaving, and must not restart the driver under it.
        if releaseCompletion != nil {
            for touch in touches { ignore(touch, for: event) }
            return
        }
        // The cards stand over this cover and it is being torn down
        // under them: no new finger drives it meanwhile.
        if holdConsumed {
            for touch in touches { ignore(touch, for: event) }
            return
        }
        guard let window else { return }
        zoomTuning = HomeZoomAnimationSettings.tuning
        guard isTrackingEnabled else {
            // The entrance is still running. The strip has claimed the
            // touch, so nothing else gets it either; it simply does not
            // become a dismissal the system is still growing.
            if claimsOnlyStrips { for touch in touches { ignore(touch, for: event) } }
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
        guard let point = point(of: touch) else { return }
        if !claimsOnlyStrips {
            // 真正的双指捏合必须交给系统自己的捏合识别器：已经在跟踪一根
            // 手指时来了第二根，还没开始驱动就悄悄让给系统（已经开始则继续
            // 跟第一根，绝不能 cancel 让画面跳回）；同时落下多根、或系统捏合
            // 已在驱动，同样放弃。Guest 不走这里：条带只认领一根手指，场景
            // 里的触摸根本到不了宿主。
            if trackedTouch != nil {
                if !hasBegun { abandonBeforeDriving() }
                return
            }
            if touches.count > 1 || (event.allTouches?.count ?? 0) > 1 {
                abandonBeforeDriving()
                return
            }
            if let systemPinch, systemPinch.numberOfTouches > 1
                || systemPinch.state == .began || systemPinch.state == .changed {
                abandonBeforeDriving()
                return
            }
        }
        latestPoint = point
        reportedPoint = point
        hasLocation = true
        startOverSectionIndex = false
        indexHitView = nil
        indexDiagMaxInboard = 0
        indexDiagDyAtMax = 0
        indexDiagMoves = 0
        if claimsOnlyStrips {
            // A sensor strip claimed it: its hit test already arbitrated
            // this touch (left unless the guest is confirmed able to go
            // back, right always), so the edge is known and no position or
            // host-navigation check applies. One last scan, now that the
            // presentation has certainly settled, then the system's own
            // zoom edge pans back off — exactly matched, pinch untouched —
            // before this touch can be arbitrated against them. If no pinch
            // was ever found the release fallback still closes the cover,
            // so a native pan left on would only be a second driver.
            guard let edge = stripEdge(for: touch) ?? entranceEdge else { return }
            // Suppression before the snapshot and the pinch scan: both
            // are slow, and a system dismissal gesture still enabled
            // through them has that much longer to claim this touch
            // before our driver begins past its first 3pt.
            // Always the mirror's: suppression walks this cover's
            // ancestor chain only, which only the mirror knows.
            onSuppressEdgePans?(window)
            onTouchBegan?(window)
            startEdge = edge
        } else {
            let width = window.bounds.width
            let edgeWidth: CGFloat = 34
            if point.x <= edgeWidth {
                if HomeNativeZoomMirror.hasPushedNavigation(in: window) { return }
                startEdge = .left
            } else if point.x >= width - (appsSectionIndexShowing
                                            ? AppsSectionIndexEdge.claimWidth
                                            : edgeWidth) {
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
                startOverSectionIndex = appsSectionIndexShowing
                    || (diagnosticLabel == "settings"
                        && SettingsNavigationStore.shared.path.last == .apps)
                if startOverSectionIndex, let hitView = touch.view {
                    indexHitView = hitView
                    // Before this touch can be arbitrated: the hit
                    // chain may not veto this driver (see
                    // `AppsSectionIndexEdge`). Once per class; the
                    // chain line says who was already driving.
                    AppsSectionIndexEdge.allowDriverToBegin(over: hitView)
                    // Chain walk + log off the touch path.
                    DispatchQueue.main.async { [weak hitView] in
                        guard let hitView else { return }
                        LCNavLog("[LCNav] apps index touch-down chain: %@",
                                 AppsSectionIndexEdge.describedChain(over: hitView))
                    }
                }
            } else {
                return
            }
        }
        if !claimsOnlyStrips {
            // Both edges: the known ancestor pans back off before
            // arbitration; a scan, if one is owed, runs async.
            onSuppressEdgePans?(window)
        }
        // One line per claimed edge swipe, so a device log says which edge
        // the driver actually took, whether the window driver was offered
        // the strip's touch at all, and whether the system's targets are
        // on it by then.
        // `hit` names who the touch landed on — on Settings > Apps
        // the system's own index view, by its real class — so one
        // device log separates "the driver was never offered the
        // letters' touch" from "offered it, and out-arbitrated".
        // Log write off the touch path; values captured whole.
        let beganEdge = startEdge, beganGuest = claimsOnlyStrips
        let beganX = point.x, beganTargets = pinchTargetsInstalled
        let beganIndex = startOverSectionIndex
        let beganHit = touch.view.map { NSStringFromClass(type(of: $0)) } ?? "none"
        DispatchQueue.main.async {
            LCNavLog("[LCNav] driver touchesBegan edge=%@ guest=%@ x=%.0f pinchTargets=%@ index=%@ hit=%@",
                  beganEdge == .left ? "left" : "right", beganGuest ? "yes" : "no",
                  beganX, beganTargets ? "installed" : "MISSING",
                  beganIndex ? "yes" : "no", beganHit)
        }
        trackedTouch = touch
        startPoint = point
        startTimestamp = touch.timestamp
        let startWidth = max(window.bounds.width, 320)
        diagFrames = []
        diagGetters = []
        let anchorX = anchorX(for: startEdge ?? .left, width: startWidth)
        reportedPoint = CGPoint(x: anchorX, y: point.y)
        samples = [(touch.timestamp, point)]
        diagFrameCounter = 0
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        cancelDwell()
        holdArmed = false
        holdDeclinedThisTouch = false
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
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        // The switcher owns this finger now; the picture under the
        // cards is springing back on the system's own, and a moved
        // frame fed into a cancelled recognizer could only fight it.
        if holdConsumed { return }
        // 只跟着开始跟踪的那根手指，别的手指移动一律忽略。
        guard let tracked = touches.first(where: { $0 === trackedTouch }),
              let window, let edge = startEdge else { return }
        let touch = tracked
        guard let point = point(of: touch) else { return }
        latestPoint = point
        let time = touch.timestamp
        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        let width = max(window.bounds.width, 320)
        let height = max(window.bounds.height, 320)
        let anchorX = anchorX(for: edge, width: width)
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
        reportedPoint = CGPoint(x: anchorX, y: startPoint.y)

        let isHorizontal: Bool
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
            // less than the ordinary 3, exactly as a row tapped
            // at any other rim does. What stays is the arc's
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
                isHorizontal = (dx < -3 && abs(dx) > abs(dy) * 0.8)
                    || (dx < -28 && abs(dx) > abs(dy) * 0.55)
            } else {
                isHorizontal = dx < -3 && abs(dx) > abs(dy) * 0.8
            }
        case .left:
            isHorizontal = dx > 3 && abs(dx) > abs(dy) * 0.8
        }
        if !isHorizontal, !hasBegun {
            currentTranslation = CGPoint(x: dx * zoomTuning.followRatio,
                                         y: dy * zoomTuning.followRatio)
            return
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
                return
            }
            if let systemPinch, systemPinch.numberOfTouches > 1
                || systemPinch.state == .began || systemPinch.state == .changed {
                abandonBeforeDriving()
                return
            }
            // First horizontal travel past 3pt (the angle gate
            // above) begins: no timed pinch gate. A second finger
            // landing after began is refused by the checks above
            // on its own frame, not by making every swipe wait.
        }
        samples.append((time, point))
        samples.removeAll { time - $0.time > 0.06 }

        // Outward only, signed by the edge: identical to `abs(dx)` for
        // every frame of a swipe heading across, but a hand pulled
        // back past where it landed now reads as no travel and a
        // scale of 1, instead of shrinking the screen again on the
        // wrong side of its own starting point.
        let travel = max(0, edge == .left ? dx : -dx)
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
            anchorX: anchorX, anchorY: startPoint.y,
            width: width, height: height)
        if let last = samples.last, let first = samples.first, last.time - first.time > 0.008 {
            let deltaX = last.point.x - first.point.x
            let outward = edge == .left ? deltaX : -deltaX
            let dt = CGFloat(last.time - first.time)
            currentVelocity = -((outward / dt) / width) * shrinkPerWidth
            currentTranslationVelocity = CGPoint(x: deltaX / dt,
                                                  y: (last.point.y - first.point.y) / dt)
        }
        if !hasBegun {
            guard state == .possible || state == .began || state == .changed else {
                // State already terminal before began: abandon
                // whole and say so, never drive over a dead state.
                LCNavLog("[LCNav] %@ driver state abnormal before began=%d, abandoning",
                         diagnosticLabel, state.rawValue)
                abandonBeforeDriving()
                return
            }
            hasBegun = true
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
            LCNavLog("[LCNav] driver began edge=%@ pinchTargets=%@ state=%d scale=%.3f",
                  edge == .left ? "left" : "right",
                  pinchTargetsInstalled ? "installed" : "MISSING",
                  state.rawValue, currentScale)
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
            // built from that). The swap itself now happens whole at
            // touch-down (see LCZoomSnapshotViewController), so this
            // event changes nothing in the hierarchy, exactly as
            // Settings' began never has, and there is nothing left
            // to flush or to disguise.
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
        } else if state == .began || state == .changed {
            state = .changed
        } else if state == .possible {
            // Reset under the finger mid-swipe: re-send began so
            // the system re-anchors on the values standing.
            LCNavLog("[LCNav] %@ driver state possible mid-swipe, re-sending began",
                     diagnosticLabel)
            state = .began
        } else {
            LCNavLog("[LCNav] %@ driver state abnormal mid-swipe=%d, abandoning",
                     diagnosticLabel, state.rawValue)
            hasBegun = false
            abandonBeforeDriving()
            return
        }
        // Ring buffer, last 60 frames, raw numbers only: no
        // conversion or frame reads in the touch path.
        diagFrames.append(DiagFrame(
            index: diagFrameCounter, state: state.rawValue, scale: currentScale,
            translation: currentTranslation,
            reported: reportedPoint, velocity: currentVelocity,
            travel: travel, point: point))
        diagFrameCounter += 1
        if diagFrames.count > 60 { diagFrames.removeFirst(diagFrames.count - 60) }
        // Last, after the system has this frame whole: the dwell
        // reads the finger and changes nothing it was handed.
        updateDwell(point: point, travel: travel, width: width)
    }

    /// Translation that keeps the scaled screen inside the display:
    /// horizontally with a small margin, vertically the finger's own
    /// `dy`, whole, until the shrunken screen's top or bottom would
    /// leave the display. That is the system's own pinch behaviour —
    /// the content under the centroid travels with the hand — with
    /// the room to travel growing exactly as the screen shrinks, and
    /// no extra attenuation: `translation(in:)` already converts
    /// this window-space vector through `coordinateView`, the same
    /// conversion the accepted horizontal following rides, so up and
    /// down match across in sign and size by construction.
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
    private func fittedTranslation(dx: CGFloat, dy: CGFloat, scale: CGFloat,
                                   anchorX: CGFloat, anchorY: CGFloat,
                                   width: CGFloat, height: CGFloat) -> CGPoint {
        // The follow ratio first, the fit after: past 1 the
        // picture simply reaches the parked margin sooner,
        // under 1 it trails the finger the whole way.
        let follow = zoomTuning.followRatio
        let dy = dy * follow
        let marginX = zoomTuning.margin(width: width)
        let minX = marginX - anchorX * (1 - scale)
        let maxX = (width - anchorX) * (1 - scale) - marginX
        let x: CGFloat
        if zoomTuning.allowOffscreen {
            // Out past the far edge is allowed whole: candidate
            // is the followed travel, clamped only on the near
            // side so pulling back past the start cannot carry
            // the picture out the wrong way. No compensation or
            // excess additions — the shrink itself carries the
            // far edge in, the follow carries it out.
            let outward: CGFloat = anchorX <= width / 2 ? 1 : -1
            let candidate = follow * dx
            x = outward > 0 ? max(candidate, minX) : min(candidate, maxX)
        } else {
            let dx = dx * follow
            x = minX <= maxX ? min(max(dx, minX), maxX) : (minX + maxX) / 2
        }
        let minY = -anchorY * (1 - scale)
        let maxY = (height - anchorY) * (1 - scale)
        let y = min(max(dy, minY), maxY)
        return CGPoint(x: x, y: y)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        // A finger we never tracked (e.g. a second finger during an already
        // committed edge swipe) lifting must not finish the gesture.
        guard let touch = touches.first(where: { $0 === trackedTouch }) else { return }
        cancelDwell(reason: "finger lifted")
        if holdConsumed {
            // Let go over the cards: cleared, and nothing reported.
            // An ended here would settle the cover as a spring-back
            // or a close under a teardown already running.
            hasBegun = false
            clearTracking()
            releaseSystemPinchIfNeeded()
            return
        }
        if holdArmed {
            // The release point read for two questions only —
            // did the hand plainly pull back to the rim in a
            // final frame no moved event carried, or carry on
            // across past the pause meaning home (see
            // `holdTakenBackBySwipe`) — never into the geometry:
            // the cards start from the last frame the hand
            // actually held. Anything else, a still lift or a
            // slight drift either way, is the cards. A refusal
            // falls through to the ordinary release below, whole.
            if let edge = startEdge, let point = point(of: touch) {
                let travel = edge == .left ? point.x - startPoint.x : startPoint.x - point.x
                if travel < 10 {
                    holdArmed = false
                    HomeWallpaperLayer.restoreDesktopBlurForCover()
                    HomeAppSwitcher.cancelPrewarmedWindow()
                    LCNavLog("[LCNav] %@ hold cancelled at release: back on the rim travel=%.0f",
                             diagnosticLabel, travel)
                } else if holdTakenBackBySwipe(edge: edge, point: point,
                                               timestamp: touch.timestamp,
                                               travel: travel) {
                    // Home, through the ordinary release below,
                    // whole — its close is guaranteed by the gate
                    // that just read its own line. The warmed
                    // window goes and the status bar the haptic
                    // faded comes back with it (the one door,
                    // `cancelPrewarmedWindow`); the blur is NOT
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
                releaseSystemPinchIfNeeded()
                return
            }
        }
        if let point = point(of: touch) {
            latestPoint = point
        }
        // Past the lock position (~3mm by default) there is
        // no spring-back, as on iOS's bottom swipe: a fast
        // hand goes home through the ordinary release below
        // (forced flick), a slow one locks multitasking at
        // the lift even if its pause was shorter than the
        // dwell. Only a slow release inside the lock
        // position springs back. Lowering the slider to 1%
        // alone could never do this: a fast hand keeps
        // re-anchoring the dwell and lifts before it fires.
        var forceFlickClose = false
        if hasBegun, holdEnabled, let window, let edge = startEdge {
            let width = max(window.bounds.width, 320)
            let travel = edge == .left ? latestPoint.x - startPoint.x
                                       : startPoint.x - latestPoint.x
            let deep = travel >= width * zoomTuning.deepCloseShare
            let velocity = releaseDecisionVelocity(edge: edge, width: width,
                                                   releasePoint: latestPoint,
                                                   releaseTimestamp: touch.timestamp)
            let flick = travel >= zoomTuning.flickTravelPoints
                && decisionVelocity(velocity) <= -zoomTuning.flickVelocity
            if travel >= width * zoomTuning.holdLockShare, !deep, !flick {
                if decisionVelocity(velocity) <= -0.90 {
                    forceFlickClose = true
                } else {
                    holdArmed = true
                    armedScale = currentScale
                    armedTravel = travel
                    if commitHoldOnRelease(source: "ended-slow-lock") {
                        hasBegun = false
                        diagFlush("hold-release")
                        clearTracking()
                        releaseSystemPinchIfNeeded()
                        return
                    }
                    holdArmed = false
                }
            }
        }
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
                let outward: CGFloat = edge == .left ? 1 : -1
                // Outward, signed, as in touchesMoved: a hand pulled
                // back to the edge it came from has travelled nothing,
                // whatever side of its landing point it stops on.
                let travel = max(0, outward * dx)
                // The natural values where the finger actually left,
                // which a fast hand can be a frame past its last moved
                // event: the same scale and fitted translation the
                // drag itself would have reported there, centroid
                // still on its edge at the height it landed.
                currentScale = max(zoomTuning.minimumScale, 1 - travel / width * shrinkPerWidth)
                currentTranslation = fittedTranslation(
                    dx: dx, dy: dy, scale: currentScale,
                    anchorX: anchorX(for: edge, width: width),
                    anchorY: startPoint.y, width: width, height: height)
                // The decision velocity is the shared one: last
                // 30ms, landing sample out, rest where the hand
                // had stopped (see `releaseDecisionVelocity`).
                // The translation velocity the system is handed
                // keeps the drag's own 60ms window, release point
                // in, scaled by the fitted factor offscreen.
                currentVelocity = releaseDecisionVelocity(
                    edge: edge, width: width,
                    releasePoint: latestPoint,
                    releaseTimestamp: touch.timestamp)
                releaseVelocity = currentVelocity
                samples.append((touch.timestamp, latestPoint))
                samples.removeAll { touch.timestamp - $0.time > 0.06 }
                if let last = samples.last, let first = samples.first,
                   last.time - first.time > 0.008 {
                    let dt = CGFloat(last.time - first.time)
                    currentTranslationVelocity = CGPoint(
                        x: (last.point.x - first.point.x) / dt,
                        y: (last.point.y - first.point.y) / dt)
                }
                // The one line between closing and springing back, and
                // it is the hand's, not the system's: a swipe that
                // travelled this far and let go meant to go home, and
                // one pulled back inside it meant to stay. Twelve
                // points is past a landing finger's wander and well
                // inside the smallest deliberate swipe; because it is
                // read off the travel at release, dragging halfway
                // across and back to the edge springs back to full
                // screen exactly as before, guest resuming with it.
                // About a third of the width, or a real flick: with
                // the 1.4 shrink that is scale ~0.53 or a closing
                // velocity the system finishes from. No synthetic
                // release drive any more -- direct handler calls
                // after the finger left only delayed the ended by
                // up to a quarter second while the system watched a
                // parked recognizer, and fast swipes sprang back.
                let deep = travel >= width * zoomTuning.deepCloseShare
                let committed = deep || forceFlickClose
                    || (travel >= zoomTuning.flickTravelPoints
                        && decisionVelocity(currentVelocity) <= -zoomTuning.flickVelocity)
                if committed {
                    outcome = deep ? .deepClose : .flickClose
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
                        LCNavLog("[LCNav] %@ release edge=%@ travel=%.0f scale=%.3f decision=cross-page-shrink-fade",
                                 diagnosticLabel, edge == .left ? "left" : "right",
                                 travel, currentScale)
                    } else {
                        onCommitted?()
                        currentVelocity = min(currentVelocity, -2.5)
                        LCNavLog("[LCNav] %@ release edge=%@ travel=%.0f scale=%.3f v=%.2f tv=(%.0f,%.0f) decision=close-now",
                                 diagnosticLabel, edge == .left ? "left" : "right",
                                 travel, currentScale, currentVelocity,
                                 currentTranslationVelocity.x, currentTranslationVelocity.y)
                    }
                } else {
                    outcome = .springBack
                    LCNavLog("[LCNav] %@ release edge=%@ travel=%.0f scale=%.3f v=%.2f decision=spring-back",
                             diagnosticLabel, edge == .left ? "left" : "right",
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
                CATransaction.flush()
                currentVelocity = 0
                currentTranslationVelocity = .zero
                if state == .began || state == .changed { state = .cancelled }
                hasBegun = false
                diagFlush("cross-page")
                clearTracking()
                releaseSystemPinchIfNeeded()
                return
            }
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
                if state == .began || state == .changed { state = .cancelled }
            } else if state == .began || state == .changed {
                state = .ended
            }
            hasBegun = false
            onEnded?(outcome, releaseVelocity)
        } else {
            // A tap, or a hold that never swiped: the swap armed at
            // touch-down goes back before anything else reads state.
            logSectionIndexRefusal("ended")
            onTouchAbandoned?()
        }
        diagFlush("ended")
        clearTracking()
        releaseSystemPinchIfNeeded()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        // The tracked finger already lifted and its release is being
        // driven home; a bystander touch cancelling now does not get
        // to cancel a close the hand already committed to.
        if releaseCompletion != nil { return }
        if claimsOnlyStrips, let trackedTouch, !touches.contains(trackedTouch) { return }
        cancelDwell(reason: "touch cancelled")
        // A cancelled touch is a lifted one for an armed pause:
        // the system taking the finger (its own interaction
        // settling, a recognizer above cancelling) must not be
        // one more door the cards are swallowed through. Only a
        // refusal falls through to the ordinary cancelled below.
        if commitHoldOnRelease(source: "cancelled") {
            hasBegun = false
            clearTracking()
            releaseSystemPinchIfNeeded()
            return
        }
        if holdConsumed {
            hasBegun = false
            clearTracking()
            releaseSystemPinchIfNeeded()
            return
        }
        if hasBegun {
            if state == .began || state == .changed { state = .cancelled }
            hasBegun = false
            onEnded?(.springBack, 0)
        } else if trackedTouch != nil {
            // Cancelled before ever beginning, over the letters:
            // the one line that convicts arbitration outright if
            // it is arbitration, moves and all.
            logSectionIndexRefusal("cancelled")
            onTouchAbandoned?()
        }
        diagFlush("cancelled")
        clearTracking()
        releaseSystemPinchIfNeeded()
    }

    override func reset() {
        // Mid-completion the values are the gesture: a reset here
        // (UIKit tidying up after the last touch left, say) must not
        // hand the interaction scale 1 and no translation halfway
        // through its close. The completion clears itself before it
        // ends the gesture, so the reset that follows a real ended
        // runs whole.
        if releaseCompletion != nil { return }
        super.reset()
        cancelDwell()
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
                guard let self, self.holdArmed else { return }
                if !self.commitHoldOnRelease(source: "reset-fallback") {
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
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        startEdge = nil
        releaseSystemPinchIfNeeded()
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
    private func translation(in view: UIView?) -> CGPoint {
        diagRecordGetter("translation", view: view)
        guard let window, let view, view !== window else { return currentTranslation }
        let origin = window.convert(CGPoint.zero, to: view)
        let moved = window.convert(currentTranslation, to: view)
        return CGPoint(x: moved.x - origin.x, y: moved.y - origin.y)
    }

    @objc func setTranslation(_ translation: CGPoint, in view: UIView?) {
        currentTranslation = translation
    }

    @objc var rotation: CGFloat {
        get { 0 }
        set { _ = newValue }
    }

    @objc func velocityInView(_ view: UIView?) -> CGPoint {
        // The finger's own velocity, converted through the
        // requested view like the translation is.
        guard let window, let view, view !== window else { return currentTranslationVelocity }
        let origin = window.convert(CGPoint.zero, to: view)
        let moved = window.convert(currentTranslationVelocity, to: view)
        return CGPoint(x: moved.x - origin.x, y: moved.y - origin.y)
    }

    override var velocity: CGFloat {
        get { currentVelocity }
    }

    override var numberOfTouches: Int {
        get { trackedTouch != nil ? 2 : 0 }
    }

    override func location(ofTouch touchIndex: Int, in view: UIView?) -> CGPoint {
        // 和 3.8.88 一样：只要收到过触摸，结束时也持续返回最后的手指位置。
        // 松手后系统收尾动画仍会读取这个位置来决定图标落点，结束后清掉
        // 就会退回 super（0,0 左上角），让缩回图标的动画变得很别扭。
        diagRecordGetter("locationOfTouch", view: view)
        guard hasLocation, let window else { return super.location(ofTouch: touchIndex, in: view) }
        guard let view, view !== window else { return reportedPoint }
        return window.convert(reportedPoint, to: view)
    }

    override func location(in view: UIView?) -> CGPoint {
        diagRecordGetter("location", view: view)
        guard hasLocation, let window else { return super.location(in: view) }
        guard let view, view !== window else { return reportedPoint }
        return window.convert(reportedPoint, to: view)
    }
}

/// 允许边缘驱动与滚动/导航等其它识别器同时识别，避免手势途中被抢而取消回弹；
/// 但绝不允许它和系统真正的双指捏合关闭识别器同时驱动同一个 zoom 关闭交互
/// （两者同时驱动会让缩放互相叠加，出现放大虚影）。边缘单指一旦开始驱动，
/// 后落下的第二根手指不会再唤醒系统捏合，松手时也不会触发系统取消回弹。
private final class EdgePinchGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    /// The presented view: recognizers on it or its ancestors
    /// (the presentation container, navigation, window) never
    /// run alongside the driver — those are the system's own
    /// dismissal/pop gestures over this cover. Recognizers
    /// inside the content (scroll views) still may.
    weak var presentedView: UIView?

    private func isInAncestorChain(_ recognizer: UIGestureRecognizer) -> Bool {
        guard let recognizerView = recognizer.view else { return false }
        var view = presentedView
        while let current = view {
            if current === recognizerView { return true }
            view = current.superview
        }
        return false
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        let driver = (gestureRecognizer as? EdgePinchDismissDriver)
            ?? (otherGestureRecognizer as? EdgePinchDismissDriver)
        guard let driver else { return true }
        let other = gestureRecognizer === driver ? otherGestureRecognizer : gestureRecognizer
        if let systemPinch = driver.systemPinch, systemPinch === other { return false }
        if isInAncestorChain(other) { return false }
        return true
    }
}

/// SwiftUI bridge that installs the edge driver on the presented
/// Settings/Sources screen.
@MainActor
struct HomeNativeZoomHost: UIViewRepresentable {
    let enabled: Bool
    var diagnosticLabel = "settings"
    /// The edge pause that opens the cards, for a screen that has
    /// a card to open them from (Settings/Sources on a phone);
    /// nil leaves the driver never dwelling, as before.
    var onHold: ((CGFloat) -> Bool)? = nil
    var onHoldArmedMoved: ((CGFloat, CGRect?) -> Void)? = nil
    var onCrossPageClose: ((CGRect?) -> Bool)? = nil
    /// Who was presented and in which window, each time the host
    /// attaches: the card session's way to the view it pictures
    /// and the coordinator it waits on, neither of which SwiftUI
    /// hands the screen itself.
    var onInstall: ((UIViewController?, UIWindow) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.enabled = enabled
        context.coordinator.mirror.diagnosticLabel = diagnosticLabel
        context.coordinator.onHold = onHold
        context.coordinator.mirror.onEdgeHoldArmedMoved = onHoldArmedMoved
        context.coordinator.mirror.onEdgeCrossPageClose = onCrossPageClose
        context.coordinator.onInstall = onInstall
        context.coordinator.hostView = view
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.onHold = onHold
        context.coordinator.mirror.onEdgeHoldArmedMoved = onHoldArmedMoved
        context.coordinator.mirror.onEdgeCrossPageClose = onCrossPageClose
        context.coordinator.onInstall = onInstall
        context.coordinator.hostView = view
        view.attachIfNeeded()
        view.ensureOpaqueBacking()
    }

    static func dismantleUIView(_ view: HostView, coordinator: Coordinator) {
        coordinator.remove()
    }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.remove()
            } else {
                attachIfNeeded()
                ensureOpaqueBacking()
            }
        }

        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window, presentedController: enclosingViewController())
        }

        func enclosingViewController() -> UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }

        func ensureOpaqueBacking() {
            guard let controller = enclosingViewController() else { return }
            controller.view.backgroundColor = .systemBackground
        }
    }

    @MainActor
    final class Coordinator {
        weak var hostView: HostView?
        var enabled = false
        let mirror = HomeNativeZoomMirror()
        /// Kept in step with the representable's, and handed to
        /// the mirror at once: the driver may already stand, and
        /// its `holdSupported` follows this through the mirror.
        var onHold: ((CGFloat) -> Bool)? {
            didSet { mirror.onEdgeInteractionHeld = onHold }
        }
        var onInstall: ((UIViewController?, UIWindow) -> Void)?

        func install(on window: UIWindow, presentedController: UIViewController?) {
            guard enabled else { return }
            _ = mirror.install(in: window, presentedController: presentedController)
            onInstall?(presentedController, window)
        }

        func remove() {
            mirror.remove()
        }
    }
}
