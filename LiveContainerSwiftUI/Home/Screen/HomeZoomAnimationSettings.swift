//
//  HomeZoomAnimationSettings.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Which rim a dismissal swipe came in from. Left and right
/// are the standing edges, guest and built-in screen alike;
/// bottom is the experimental swipe up from the bottom rim,
/// a maximized guest's alone (see `LCBottomSwipeHome`) -- no
/// built-in screen claims it, and the entrance's window-edge
/// door does not either.
enum LCEdgeSide {
    case left, right, bottom

    /// The edge's name in the drive log, said as itself: a
    /// bottom swipe logged as an old edge would hide exactly
    /// the door a device log is read to convict.
    var name: String {
        switch self {
        case .left: return "left"
        case .right: return "right"
        case .bottom: return "bottom"
        }
    }
}

/// Settings > Appearance > Bottom Swipe Home (Experimental),
/// off until turned on. On, a maximized guest gets a bottom
/// sensor strip beside its two edge strips and its cover
/// defers the bottom system gesture, so a swipe up from the
/// bottom rim drives the same dismissal the edges drive --
/// fast home, slow (or paused) into the cards, the one
/// release reading whole. Off, no bottom strip is made and
/// no deferral is declared: the maximized guest stands
/// exactly as it did before the switch existed. Read where
/// a cover's strips are made and where its deferral is
/// asked, never per frame; a change lands on the next
/// maximized open, which is where Settings is left from
/// anyway.
enum LCBottomSwipeHome {
    static let settingKey = "LCBottomSwipeHomeEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: settingKey)
    }
}

/// Settings > Appearance > Adjust System Animation. The picture,
/// its corners and its flight into the icon are drawn by iOS's own
/// zoom either way; all this holds is the input the driver below
/// feeds that zoom while the finger is down — how fast the screen
/// shrinks per screen-width of travel, how small it may get, how
/// far from the rim a deep pull parks it, how fast the hand
/// must be moving at the lift for the release to go home
/// (slower, and the cards rise instead), how long
/// the multitasking pause dwells, how far the picture moves
/// per point of finger, where the multitasking stack stands
/// (its settled card's left margin and size, and how much of
/// the card behind peeks out), and how far in from an edge a
/// pause must travel before it arms -- the desktop's trigger
/// whole, the in-app door's at twice it, its travel measured
/// from inside the strip. The release reads one number, the
/// hand's speed at the lift, against its slider whole: no
/// distance lane stands beside it to fall between. Off, the proven
/// values stand exactly
/// as they did before the sliders existed,
/// the rim margin a share of the width and all. Read once where a
/// touch lands, never per frame.
enum HomeZoomAnimationSettings {
    static let enabledKey = "LCZoomAnimationCustomEnabled"
    static let shrinkKey = "LCZoomAnimationShrinkPerWidth"
    static let minimumScaleKey = "LCZoomAnimationMinimumScale"
    static let marginKey = "LCZoomAnimationMarginPoints"
    static let allowOffscreenKey = "LCZoomAnimationAllowOffscreen"
    /// The release-speed slider keeps the storage key the old
    /// flick-speed slider wrote, so a value already chosen
    /// stands; only its meaning widened, from a flick lane's
    /// speed to the release's one line.
    static let releaseVelocityKey = "LCZoomAnimationFlickVelocity"
    static let holdDurationKey = "LCZoomAnimationHoldDuration"
    static let followRatioKey = "LCZoomAnimationFollowRatio"
    static let switcherLeftMarginKey = "LCZoomAnimationSwitcherLeftMargin"
    static let switcherPeekWidthKey = "LCZoomAnimationSwitcherPeekWidth"
    static let switcherCardShareKey = "LCZoomAnimationSwitcherCardShare"
    static let edgeTriggerDistanceKey = "LCZoomAnimationEdgeTriggerDistance"
    static let defaultsVersionKey = "LCZoomAnimationDefaultsVersion"

    static let defaultShrinkPerWidth: CGFloat = 1.0
    static let defaultMinimumScale: CGFloat = 0.30
    static let defaultMarginPoints: CGFloat = 5
    static let shrinkRange: ClosedRange<CGFloat> = 0.9...1.8
    static let minimumScaleRange: ClosedRange<CGFloat> = 0.15...0.45
    static let marginRange: ClosedRange<CGFloat> = 0...40
    /// The release's one line: the hand's speed at the lift,
    /// in screen-widths a second. Faster goes home, slower
    /// raises the cards, wherever the hand let go. The
    /// default sits between the readings the old lanes were
    /// tuned against -- a steady drag still plainly moving
    /// read about 0.30, a thrown swipe about 0.80 -- so an
    /// ordinary deliberate swipe homes and a slow drag
    /// cards, with the slider either way. The pause dwelt
    /// 0.12 seconds, and the picture moved point for point
    /// with the finger.
    static let defaultReleaseVelocity: CGFloat = 0.55
    static let defaultHoldDuration: CGFloat = 0.12
    static let defaultFollowRatio: CGFloat = 1.0
    static let releaseVelocityRange: ClosedRange<CGFloat> = 0.10...1.50
    static let holdDurationRange: ClosedRange<CGFloat> = 0.05...0.50
    static let followRatioRange: ClosedRange<CGFloat> = 0.50...1.50
    /// The multitasking stack as iOS stands it, not centred:
    /// the settled card's left margin is 42 points on a
    /// 402-point phone (the centred card's was 60), the card
    /// behind peeks out by a 30-point offset (its visible
    /// strip a little less, the stack's scale taken off), and
    /// the card is 0.70 of the screen's width. The desktop
    /// edge pause arms 16 points in, as it always has.
    static let defaultSwitcherLeftMargin: CGFloat = 42
    static let defaultSwitcherPeekWidth: CGFloat = 30
    static let defaultSwitcherCardShare: CGFloat = 0.70
    static let defaultEdgeTriggerDistance: CGFloat = 16
    static let switcherLeftMarginRange: ClosedRange<CGFloat> = 20...72
    static let switcherPeekWidthRange: ClosedRange<CGFloat> = 16...64
    static let switcherCardShareRange: ClosedRange<CGFloat> = 0.62...0.78
    static let edgeTriggerDistanceRange: ClosedRange<CGFloat> = 8...40

    struct Tuning {
        var shrinkPerWidth: CGFloat
        var minimumScale: CGFloat
        var marginPoints: CGFloat
        /// On, a deep pull may carry the shrunken screen past
        /// the far rim; the starting side stays parked at
        /// `marginPoints`, so the margin slider keeps its
        /// meaning either way.
        var allowOffscreen: Bool
        /// Release speed the hand must reach to go home, in
        /// screen-widths a second, positive; the driver
        /// compares its signed decision velocity against the
        /// negative of this. Slower is the cards.
        var releaseVelocity: CGFloat
        var holdDuration: TimeInterval
        /// Picture travel per point of finger travel, fitted
        /// to the room on the glass after it is applied.
        var followRatio: CGFloat
        /// The settled multitasking card's left margin, named
        /// on a 402-point phone and scaled by the screen's
        /// width where it is read, so another screen keeps
        /// the same proportions rather than the same points,
        /// and the card-width slider does not move it.
        var switcherLeftMargin: CGFloat
        /// How far behind the settled card the next card's
        /// centre stands, the peeking offset the stack's
        /// curve is scaled to.
        var switcherPeekWidth: CGFloat
        /// The multitasking card's width as a share of the
        /// screen's.
        var switcherCardShare: CGFloat
        /// How far in from an edge a stopped hand must have
        /// travelled before the multitasking pause arms: the
        /// desktop's line whole, the in-app door's at twice it.
        var edgeTriggerDistance: CGFloat

        func margin(width: CGFloat) -> CGFloat {
            marginPoints
        }
    }

    static let defaults = Tuning(shrinkPerWidth: defaultShrinkPerWidth,
                                 minimumScale: defaultMinimumScale,
                                 marginPoints: defaultMarginPoints,
                                 allowOffscreen: false,
                                 releaseVelocity: defaultReleaseVelocity,
                                 holdDuration: TimeInterval(defaultHoldDuration),
                                 followRatio: defaultFollowRatio,
                                 switcherLeftMargin: defaultSwitcherLeftMargin,
                                 switcherPeekWidth: defaultSwitcherPeekWidth,
                                 switcherCardShare: defaultSwitcherCardShare,
                                 edgeTriggerDistance: defaultEdgeTriggerDistance)

    /// The defaults changed once (1.40/22%/edge share to
    /// 1.00/30%/5pt), and the release later became one
    /// speed line where distance lanes stood: values stored
    /// under the old defaults, and the dead lanes' keys, are
    /// dropped once so the sliders open at the new defaults;
    /// the switch itself is kept, and the release-speed
    /// value stands under its old key. Run at launch, before
    /// any view or touch reads the stored values, so the old
    /// values never take effect, opened Settings or not; the
    /// version stamp makes later launches a no-op.
    static func migrateIfNeeded() {
        let store = UserDefaults.standard
        let version = store.integer(forKey: defaultsVersionKey)
        guard version < 3 else { return }
        if version < 2 {
            store.removeObject(forKey: shrinkKey)
            store.removeObject(forKey: minimumScaleKey)
            store.removeObject(forKey: marginKey)
        }
        store.removeObject(forKey: "LCZoomAnimationDeepCloseShare")
        store.removeObject(forKey: "LCZoomAnimationFlickTravelPoints")
        store.set(3, forKey: defaultsVersionKey)
    }

    static var tuning: Tuning {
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
            releaseVelocity: value(releaseVelocityKey, defaultReleaseVelocity, releaseVelocityRange),
            holdDuration: TimeInterval(value(holdDurationKey, defaultHoldDuration, holdDurationRange)),
            followRatio: value(followRatioKey, defaultFollowRatio, followRatioRange),
            switcherLeftMargin: value(switcherLeftMarginKey, defaultSwitcherLeftMargin, switcherLeftMarginRange),
            switcherPeekWidth: value(switcherPeekWidthKey, defaultSwitcherPeekWidth, switcherPeekWidthRange),
            switcherCardShare: value(switcherCardShareKey, defaultSwitcherCardShare, switcherCardShareRange),
            edgeTriggerDistance: value(edgeTriggerDistanceKey, defaultEdgeTriggerDistance, edgeTriggerDistanceRange))
    }
}
