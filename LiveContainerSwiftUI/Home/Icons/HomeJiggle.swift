//
//  HomeJiggle.swift
//  LiveContainerSwiftUI
//

import Combine
import SwiftUI

/// The wobble icons make in edit mode, as SpringBoard makes it: three
/// motions at once, each back and forth at its own pace, easing in and out
/// at each end: a tilt around the icon's center, a shift across and a shift
/// up and down. Each icon starts each motion at its own point, so no two
/// move in step. When edit mode ends, the icon eases back to rest. The
/// whole icon moves as one, its glass, name and badge with it.
struct HomeJiggle: ViewModifier {
    /// Whether the icon jiggles. It comes to rest when this turns false.
    let isActive: Bool
    /// Picks where in each motion the icon starts. It is 0 or more.
    let seed: Int
    /// How far it tilts, as a fraction of an icon's tilt: less for a widget.
    var strength = 1.0
    /// The point it tilts around: its icon's center, or a widget's.
    var anchor = UnitPoint.center
    /// How much of the wobble may show yet; see `HomeJiggleRamp`.
    var ramp = HomeJiggleRamp.full

    /// Low Power Mode stills the wobble whole, as Reduce
    /// Motion does at the call sites: no timeline redraws.
    @State private var isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    func body(content: Content) -> some View {
        let jiggling = isActive && !isLowPower
        TimelineView(.animation(minimumInterval: nil, paused: !jiggling)) { timeline in
            let time = timeline.date.timeIntervalSinceReferenceDate
            let motion = jiggling
                ? HomeJiggleMotion(time: time, seed: seed, strength: strength, amplitude: ramp.amplitude(at: time))
                : .rest
            // Only the motion's own change back to rest animates, not every
            // step while it jiggles, nor anything else in the icon.
            content.animation(jiggling ? nil : HomeDesign.jiggleSettle) { icon in
                icon
                    .rotationEffect(.radians(motion.tilt), anchor: anchor)
                    .offset(x: motion.x, y: motion.y)
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name.NSProcessInfoPowerStateDidChange)) { _ in
            isLowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

/// Where a jiggling icon is at a moment: how far it's tilted and shifted.
struct HomeJiggleMotion: Equatable {
    /// The tilt, in radians.
    var tilt: Double
    /// The shift across and down, in points.
    var x: Double
    var y: Double

    /// Level and in its place.
    static let rest = HomeJiggleMotion(tilt: 0, x: 0, y: 0)

    init(tilt: Double, x: Double, y: Double) {
        self.tilt = tilt
        self.x = x
        self.y = y
    }

    /// Where an icon is at `time`, in seconds. As in SpringBoard, the tilt
    /// starts from one side and the shifts from the other, each at a point
    /// up to a second into its swing that `seed` picks. `amplitude` is how
    /// much of the whole wobble shows, shifts and all, while it is still
    /// growing from nothing -- the shifts must grow with the tilt, or the
    /// icons would still jump sideways in the first frame. It is kept
    /// apart from `strength`, which is the tilt's alone, so a widget at
    /// full wobble moves exactly as it always has.
    init(time: TimeInterval, seed: Int, strength: Double, amplitude: Double = 1) {
        tilt = -HomeDesign.jiggleTilt * strength * amplitude * Self.swing(time + Self.start(seed, motion: 0), oneWay: HomeDesign.jiggleTiltDuration)
        x = HomeDesign.jiggleShift * amplitude * Self.swing(time + Self.start(seed, motion: 1), oneWay: HomeDesign.jiggleShiftXDuration)
        y = HomeDesign.jiggleShift * amplitude * Self.swing(time + Self.start(seed, motion: 2), oneWay: HomeDesign.jiggleShiftYDuration)
    }

    /// From 1 to -1 and back, taking `oneWay` seconds each way, easing in
    /// and out at each end.
    private static func swing(_ time: Double, oneWay: Double) -> Double {
        let cycle = (time / oneWay).truncatingRemainder(dividingBy: 2)
        if cycle < 1 {
            return 1 - 2 * HomeDesign.jiggleCurve.value(at: cycle)
        }
        return -1 + 2 * HomeDesign.jiggleCurve.value(at: cycle - 1)
    }

    /// How far into a motion an icon starts, in hundredths of a second up
    /// to 0.99, as SpringBoard picks it, the same for an icon each time.
    private static func start(_ seed: Int, motion: UInt64) -> Double {
        var hash = UInt64(truncatingIfNeeded: seed) &* 0x9E37_79B9_7F4A_7C15 &+ (motion &+ 1) &* 0xBF58_476D_1CE4_E5B9
        hash ^= hash >> 31
        hash = hash &* 0x94D0_49BB_1331_11EB
        hash ^= hash >> 29
        return Double(hash % 100) / 100
    }
}

/// How much of an icon's wobble may show yet. The wobble is worked out
/// from the clock, so an icon switched into it at full strength jumps in
/// one frame to whatever tilt that moment holds; growing it from nothing
/// is what keeps that jump out of edit mode however it was started --
/// under a closing menu, from a long press on empty desktop, or at an
/// open folder's settle, where the panel's icons take over from the
/// level ones that zoomed (see `HomeDesign.jiggleRampDuration`). The
/// icon whose menu it was
/// needs one step more: the system hides it while its platter is up and
/// only hands it back, level, as the platter lands, so a ramp started
/// with the rest of the screen runs unseen underneath and the icon is
/// revealed already at full wobble -- the same one-frame jump, that
/// icon's alone. It is held level instead, and its ramp starts at the
/// hand-back, so what is revealed is exactly what the platter landed.
enum HomeJiggleRamp: Equatable {
    /// The whole wobble, as a ramp long over amounts to.
    case full
    /// Nothing yet: the icon stands level, waiting for the system to
    /// hand it back from its closing menu.
    case held
    /// Growing from nothing since this reference date interval.
    case growing(from: TimeInterval)

    /// How much of the wobble shows at `time`: nothing at the ramp's
    /// start, all of it once the ramp is over, eased at both ends in
    /// between so neither the start nor the arrival has a corner in it.
    /// Worked out from the same clock as the wobble itself, inside the
    /// timeline that already redraws every frame while it jiggles, so the
    /// ramp costs no timer, no state and nothing at all once it is over.
    func amplitude(at time: TimeInterval) -> Double {
        switch self {
        case .full:
            return 1
        case .held:
            return 0
        case .growing(let start):
            let progress = (time - start) / HomeDesign.jiggleRampDuration
            guard progress > 0 else { return 0 }
            guard progress < 1 else { return 1 }
            return progress * progress * (3 - 2 * progress)
        }
    }
}

extension View {
    /// Makes the view jiggle like a Home Screen icon in edit mode while
    /// `isActive` is true, tilting around `anchor`.
    func homeJiggle(isActive: Bool, seed: Int, strength: Double = 1, anchor: UnitPoint = .center,
                    ramp: HomeJiggleRamp = .full) -> some View {
        modifier(HomeJiggle(isActive: isActive, seed: seed, strength: strength, anchor: anchor, ramp: ramp))
    }
}
