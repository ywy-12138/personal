//
//  AppsSectionIndexEdge.swift
//  LiveContainerSwiftUI
//

import UIKit

/// Settings > Apps is the one built-in page whose trailing edge is
/// already taken: on iOS 26 and later the system draws its section
/// index of letters there (`sectionIndexLabel` /
/// `listSectionIndexVisibility`, see `AppsSectionIndexLabel` and
/// `AppsSectionIndexVisibility` — wholly the system's, nothing of
/// ours drawn or hit-tested). That index ate the right edge swipe
/// whole on device (2026-12-20): no swipe home, no pause into the
/// cards, from the one page with letters along the rim.
///
/// Two things about it conspire, and the edge driver is told about
/// both while this page shows, and only then:
///
/// - Geometry. The driver claims a Settings touch by its x alone,
///   34 points of rim. The letters stand inside that, but the
///   index's touch target reaches well inboard of the letters
///   themselves, so a finger that lands on the index as a finger
///   naturally does — on the letters, not on the very glass rim —
///   can land inboard of 34 and never be offered to the driver as
///   an edge touch at all.
/// - Arbitration. The index takes its touch at once, at touch-down,
///   while the driver on purpose does not begin for 45ms (the gate
///   that keeps a real two-finger pinch from ever being started by
///   its first finger). Simultaneous recognition is already
///   allowed by the driver's delegate, but a system interaction
///   that has plainly recognised first is not bound to leave a
///   still-possible recognizer standing.
///
/// So while the letters show, the right rim the driver claims is
/// widened to cover the index's target whole and no other
/// recognizer may prevent the driver. That was not enough on
/// device (still hard to swipe home, 2026-12-21, after the wide
/// rim, the ordinary angle and `canBePrevented` all shipped), and
/// a line-by-line audit of the touch path says why it could not
/// be: the gate by then differed from an ordinary page's by five
/// points of slop, simultaneous recognition was already allowed
/// (which by itself stops ordinary prevention), and the claim
/// was wider than any rim a finger lands on — none of those can
/// make one page hard and its neighbours easy. What is left in
/// UIKit's arbitration, and what none of those three touches, is
/// the two doors a control at the rim really holds:
///
/// - The hit view's veto. `UIView.gestureRecognizerShouldBegin`
///   is asked when a recognizer tries to leave `.possible`, and a
///   false sends it to `.failed` without a single target call —
///   the documented way `UISlider` keeps swipes off its thumb.
///   A section index must keep the scroll pan off its scrub the
///   same way, and our driver setting `.began` by hand is asked
///   exactly as a pan is. It then stood `hasBegun` with a failed
///   state, driving nothing, which is also why a finger that
///   missed the letters' target — above them, below them, on the
///   very glass — sometimes worked.
/// - A failure requirement. A recognizer the index (or SwiftUI
///   under it) requires to fail first holds the driver in
///   `.possible` however simultaneous its delegate says it is;
///   simultaneous recognition does not override a requirement,
///   and an index drag that recognises at touch-down never fails
///   while the finger is down.
///
/// So the two doors are answered where UIKit asks them, with
/// the public arbitration the driver itself owns, and only
/// for this driver: its delegate says it may begin, that it
/// recognises simultaneously with everything at the rim but
/// the system's own pinch, and that no failure requirement
/// stands in either direction between it and the index's
/// recognizers while a touch over the letters is live (see
/// the `should…` answers below, which the driver's delegate
/// returns verbatim for such a touch); `canBePrevented`
/// already refuses prevention on this page. No system class
/// is modified and no implementation is replaced: the
/// answers are the driver's own, given through
/// `UIGestureRecognizerDelegate`, the mechanism UIKit
/// provides for exactly this negotiation. And at the moment
/// a touch over the letters has plainly come across — never
/// before, so a tap and a vertical scrub are untouched
/// whole — the enabled recognizers in that chain are stopped
/// for the rest of that one touch and restored as it leaves,
/// and a control's tracking is cancelled with them, so a
/// requirement the index established for itself, which no
/// delegate answer of ours can reach, cannot hold the driver
/// in `.possible` once the hand has chosen across. No overlay
/// over the index, no recognizer of ours on it, no inset
/// moving it: its drag, haptics and glass keep the system's
/// behaviour entire until a hand has already chosen across
/// over down. Nothing here runs on a timer or per frame: one
/// counter, a chain walk at touch-down for the log line, one
/// stop and one restore per swipe.
///
/// This counter is one witness that the letters show, not the
/// only one: a kept, parked hierarchy is promised no balanced
/// appear/disappear, so the driver also asks the typed Settings
/// path and the stack's depth, and the arbitration above
/// is offered to any Settings right-edge touch while that path
/// says Apps, so a witness left at zero cannot leave it unentered.
///
/// Main thread whole: SwiftUI's appear and disappear and the
/// driver's touches all land there.
enum AppsSectionIndexEdge {
    /// The right rim claimed while the letters show: the driver's
    /// ordinary 34, widened past the index's inboard touch target.
    /// Wider costs nothing a finger can feel — the rows under it
    /// have no horizontal action of their own, a tap never begins
    /// the driver, and a vertical scroll or scrub is refused by
    /// the ordinary page's own angle, as it is there.
    static let claimWidth: CGFloat = 54

    /// Counted, not a flag: a push and its pop can overlap an
    /// appear and a disappear, and the page under a pushed app's
    /// settings must not leave the wide rim standing there.
    private static var showingCount = 0

    static var isShowing: Bool { showingCount > 0 }

    static func appeared() {
        // Under iOS 26 there is no index (both modifiers pass the
        // list through untouched), so there is nothing to share
        // the rim with and the driver keeps its ordinary shape.
        guard #available(iOS 26.0, *) else { return }
        showingCount += 1
        LCNavLog("[LCNav] apps section index showing=%d; right rim %.0f, driver unpreventable, ordinary angle",
                 showingCount, claimWidth)
    }

    static func disappeared() {
        guard #available(iOS 26.0, *) else { return }
        showingCount = max(0, showingCount - 1)
        LCNavLog("[LCNav] apps section index showing=%d", showingCount)
    }

    /// The edge driver's recognizer name, so a device log and
    /// the arbitration answers below can name the one
    /// recognizer they are for.
    static let driverRecognizerName = "lc.edgePinchDriver"

    /// The hit view and its ancestors below the window: the chain
    /// UIKit arbitrates this touch against, and no wider.
    private static func chain(over hitView: UIView) -> [UIView] {
        var views: [UIView] = []
        var view: UIView? = hitView
        while let current = view, !(current is UIWindow) {
            views.append(current)
            view = current.superview
        }
        return views
    }

    // MARK: - Arbitration over the letters
    //
    // The driver's delegate answers, for a touch that landed
    // over the letters and no other. Each is a public
    // `UIGestureRecognizerDelegate` answer the driver gives
    // for itself; nothing of the system's is modified, and
    // the index's recognizers keep every answer of their own
    // for every recognizer but this driver on this rim.

    /// The driver may begin: a hand that has come across the
    /// letters at the ordinary page's angle is a swipe home,
    /// and the delegate's own answer is yes. (The angle and
    /// the 45ms gate in the driver are what keep a tap and a
    /// scrub from ever asking.)
    static func driverShouldBegin() -> Bool { true }

    /// Simultaneous with everything at the rim — the index's
    /// scrub, the list's scroll pan — except the system's own
    /// pinch, which must never drive the same zoom dismissal
    /// alongside the driver. Simultaneity is what stops the
    /// index, recognised at touch-down, from failing the
    /// driver for recognising second.
    static func shouldRecognizeSimultaneously(
        with other: UIGestureRecognizer,
        systemPinch: UIGestureRecognizer?
    ) -> Bool {
        other !== systemPinch
    }

    /// The driver waits for nothing at the rim to fail: a
    /// requirement to wait for the index — which recognises
    /// at touch-down and does not fail while the finger is
    /// down — is a requirement never to begin.
    static func shouldRequireFailure(
        of other: UIGestureRecognizer,
        systemPinch: UIGestureRecognizer?
    ) -> Bool {
        false
    }

    /// And nothing at the rim may require the driver to fail
    /// first, the index included: that requirement, held over
    /// a driver that begins 45ms late on purpose, is the
    /// other half of the edge never swiping. The system's
    /// pinch is no exception in either direction — it is kept
    /// exclusive by simultaneity above, not by a failure
    /// requirement.
    static func shouldBeRequiredToFail(
        by other: UIGestureRecognizer,
        systemPinch: UIGestureRecognizer?
    ) -> Bool {
        false
    }

    /// Who stands in this touch's chain, one bounded line at
    /// touch-down, so a device log names the recognizer that was
    /// already driving — or plainly says none was, which convicts
    /// the veto alone.
    static func describedChain(over hitView: UIView) -> String {
        let entries = chain(over: hitView).flatMap { view in
            (view.gestureRecognizers ?? []).map { recognizer in
                "\(NSStringFromClass(type(of: recognizer)))"
                    + "[on=\(NSStringFromClass(type(of: view)))"
                    + " enabled=\(recognizer.isEnabled) state=\(recognizer.state.rawValue)]"
            }
        }
        return entries.isEmpty ? "none" : entries.prefix(16).joined(separator: " | ")
    }

    /// A touch over the letters has plainly come across: stop the
    /// chain's enabled recognizers for the rest of that one touch,
    /// so no failure requirement any of them holds can keep the
    /// driver in `.possible`, and cancel a control's own tracking
    /// so the list stops scrubbing under the shrinking picture.
    /// The driver and the system's pinch it feeds are never
    /// touched, an already disabled recognizer (the suppressed
    /// zoom pans above all) is left disabled and never restored
    /// by us, and what was stopped is handed back whole for the
    /// driver to restore as the finger leaves, on every exit.
    static func stopCompetingRecognizers(over hitView: UIView,
                                         driver: UIGestureRecognizer,
                                         systemPinch: UIGestureRecognizer?,
                                         event: UIEvent) -> [UIGestureRecognizer] {
        var stopped: [UIGestureRecognizer] = []
        for view in chain(over: hitView) {
            for recognizer in view.gestureRecognizers ?? []
            where recognizer !== driver && recognizer !== systemPinch && recognizer.isEnabled {
                recognizer.isEnabled = false
                stopped.append(recognizer)
            }
        }
        let wasTracking = (hitView as? UIControl)?.isTracking == true
        if let control = hitView as? UIControl, wasTracking {
            control.cancelTracking(with: event)
        }
        LCNavLog("[LCNav] apps index swipe across: stopped %d chain recognizers (%@), hit=%@ wasTracking=%@",
                 stopped.count,
                 stopped.map { NSStringFromClass(type(of: $0)) }.joined(separator: ","),
                 NSStringFromClass(type(of: hitView)),
                 wasTracking ? "yes" : "no")
        return stopped
    }
}
