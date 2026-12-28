//
//  HomeZoomAnimationSettings.swift
//  LiveContainerSwiftUI
//

import Foundation

enum LCEdgeSide { case left, right }

/// Settings > Appearance > Adjust System Animation. The picture,
/// its corners and its flight into the icon are drawn by iOS's own
/// zoom either way; all this holds is the input the driver below
/// feeds that zoom while the finger is down — how fast the screen
/// shrinks per screen-width of travel, how small it may get, how
/// far from the rim a deep pull parks it, where the release
/// commits home (deep, or a flick's travel and speed), how long
/// the multitasking pause dwells, how far the picture moves
/// per point of finger, where the multitasking stack stands
/// (its settled card's left margin and size, and how much of
/// the card behind peeks out), and how far in from an edge a
/// pause must travel before it arms -- the desktop's trigger
/// whole, the in-app door's at twice it, its travel measured
/// from inside the strip. Every lane the release reads (the
/// haul past the deep line, the still-moving carried line, a
/// pause taken back, the desktop's commit distance) rides its
/// slider at the proportion it stood to that slider's default,
/// so no slider is clamped dead or bypassed by a fixed number
/// and the defaults are the proven values whole. Off, the proven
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
    static let deepCloseKey = "LCZoomAnimationDeepCloseShare"
    static let flickTravelKey = "LCZoomAnimationFlickTravelPoints"
    static let flickVelocityKey = "LCZoomAnimationFlickVelocity"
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
    /// The release's closing line as it stood before these
    /// sliders: a deep pull of 30% of the width, or a flick of
    /// 36 points at 1.29 screen-widths a second (about 519
    /// points a second on a 402-point phone, through the 1.0
    /// default shrink — the same hand the old -1.8 named
    /// through 1.4). The pause dwelt 0.12 seconds, and the
    /// picture moved point for point with the finger.
    static let defaultDeepCloseShare: CGFloat = 0.30
    static let defaultFlickTravelPoints: CGFloat = 36
    static let defaultFlickVelocity: CGFloat = 1.29
    static let defaultHoldDuration: CGFloat = 0.12
    static let defaultFollowRatio: CGFloat = 1.0
    static let deepCloseRange: ClosedRange<CGFloat> = 0.15...0.60
    static let flickTravelRange: ClosedRange<CGFloat> = 12...80
    static let flickVelocityRange: ClosedRange<CGFloat> = 0.50...2.50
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
        var deepCloseShare: CGFloat
        var flickTravelPoints: CGFloat
        /// Closing speed a flick must reach, in screen-widths
        /// a second, positive; the driver compares its signed
        /// decision velocity against the negative of this.
        var flickVelocity: CGFloat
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
                                 deepCloseShare: defaultDeepCloseShare,
                                 flickTravelPoints: defaultFlickTravelPoints,
                                 flickVelocity: defaultFlickVelocity,
                                 holdDuration: TimeInterval(defaultHoldDuration),
                                 followRatio: defaultFollowRatio,
                                 switcherLeftMargin: defaultSwitcherLeftMargin,
                                 switcherPeekWidth: defaultSwitcherPeekWidth,
                                 switcherCardShare: defaultSwitcherCardShare,
                                 edgeTriggerDistance: defaultEdgeTriggerDistance)

    /// The defaults changed once (1.40/22%/edge share to
    /// 1.00/30%/5pt): values stored under the old defaults
    /// are dropped once so the sliders open at the new
    /// defaults; the switch itself is kept. Run at launch,
    /// before any view or touch reads the stored values, so
    /// the old values never take effect, opened Settings or
    /// not; the version stamp makes later launches a no-op.
    static func migrateIfNeeded() {
        let store = UserDefaults.standard
        guard store.integer(forKey: defaultsVersionKey) < 2 else { return }
        store.removeObject(forKey: shrinkKey)
        store.removeObject(forKey: minimumScaleKey)
        store.removeObject(forKey: marginKey)
        store.set(2, forKey: defaultsVersionKey)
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
            deepCloseShare: value(deepCloseKey, defaultDeepCloseShare, deepCloseRange),
            flickTravelPoints: value(flickTravelKey, defaultFlickTravelPoints, flickTravelRange),
            flickVelocity: value(flickVelocityKey, defaultFlickVelocity, flickVelocityRange),
            holdDuration: TimeInterval(value(holdDurationKey, defaultHoldDuration, holdDurationRange)),
            followRatio: value(followRatioKey, defaultFollowRatio, followRatioRange),
            switcherLeftMargin: value(switcherLeftMarginKey, defaultSwitcherLeftMargin, switcherLeftMarginRange),
            switcherPeekWidth: value(switcherPeekWidthKey, defaultSwitcherPeekWidth, switcherPeekWidthRange),
            switcherCardShare: value(switcherCardShareKey, defaultSwitcherCardShare, switcherCardShareRange),
            edgeTriggerDistance: value(edgeTriggerDistanceKey, defaultEdgeTriggerDistance, edgeTriggerDistanceRange))
    }
}
