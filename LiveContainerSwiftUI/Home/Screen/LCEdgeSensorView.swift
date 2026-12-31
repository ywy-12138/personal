//
//  LCEdgeSensorView.swift
//  LiveContainerSwiftUI
//

import UIKit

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
/// interactive pop runs exactly as if the strip were not there. The bottom
/// strip, where the experimental bottom swipe is on (see
/// `LCBottomSwipeHome`), claims like the right: it stands in the bottom
/// rim, under where a tab bar's buttons sit, so a tap on the bar itself
/// never lands on it -- only a finger starting in the rim itself is its,
/// and a tap there begins nothing (the driver's intent and direction
/// gates see to that), though the host cannot hand that tap on to the
/// guest afterwards, exactly as a tap inside either edge rim cannot.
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
    /// The same value LCEdgeClaimColor defines in
    /// DecoratedAppSceneViewController+Internal.h, where the
    /// remote-scene compositor's non-clear requirement and
    /// the chrome's separate 0.01 are written down; this file
    /// has no sight of that internal header, so the value is
    /// mirrored here bit-for-bit and moves only with it.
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
        // The edge claim tint, and nothing else:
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
