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
/// So the two doors are closed where they stand, and only for
/// this driver: at touch-down the hit chain's own
/// `gestureRecognizerShouldBegin` implementations are taught to
/// let the named edge driver begin (every other recognizer gets
/// the original answer, the scroll pan included), and at the
/// moment a touch over the letters has plainly come across —
/// never before, so a tap and a vertical scrub are untouched
/// whole — the enabled recognizers in that chain are stopped for
/// the rest of that one touch and restored as it leaves, and a
/// control's tracking is cancelled with them. No overlay over
/// the index, no recognizer of ours on it, no inset moving it:
/// its drag, haptics and glass keep the system's behaviour
/// entire until a hand has already chosen across over down.
/// Nothing here runs on a timer or per frame: one counter, a
/// chain walk at touch-down, one stop and one restore per swipe.
///
/// This counter is one witness that the letters show, not the
/// only one: a kept, parked hierarchy is promised no balanced
/// appear/disappear, so the driver also asks the typed Settings
/// path and the stack's depth, and the arbitration bypass above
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

    /// The edge driver's recognizer name, the one recognizer the
    /// veto bypass below ever answers for.
    static let driverRecognizerName = "lc.edgePinchDriver"

    /// Classes already taught, so a touch-down never wraps an
    /// implementation twice. A few names, for the run of the app.
    private static var vetoTaughtClasses: Set<String> = []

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

    /// Let the named edge driver begin over this hit chain.
    ///
    /// Only a class with its OWN `gestureRecognizerShouldBegin`
    /// is wrapped — the default already answers true, and wrapping
    /// an inherited method would really wrap the superclass that
    /// owns it — and the wrapper answers true for the driver
    /// alone, the original implementation for everything else, so
    /// the index keeps its veto over the scroll pan and every
    /// other recognizer it was written for. The class hierarchy
    /// of each view is walked as well as the view chain, because
    /// the veto may stand on a superclass of whatever private
    /// view the finger actually landed on. Once per class, at
    /// touch-down; nothing standing, nothing per frame.
    static func allowDriverToBegin(over hitView: UIView) {
        let selector = #selector(UIView.gestureRecognizerShouldBegin(_:))
        typealias ShouldBegin = @convention(c) (AnyObject, Selector, UIGestureRecognizer) -> Bool
        var taught: [String] = []
        for view in chain(over: hitView) {
            var cls: AnyClass? = type(of: view)
            while let current = cls, ObjectIdentifier(current) != ObjectIdentifier(UIView.self) {
                defer { cls = class_getSuperclass(current) }
                let name = NSStringFromClass(current)
                guard !vetoTaughtClasses.contains(name),
                      let method = class_getInstanceMethod(current, selector)
                else { continue }
                // Inherited, not its own: the owning superclass is
                // reached by this same walk, or is UIView itself.
                if let superclass = class_getSuperclass(current),
                   let inherited = class_getInstanceMethod(superclass, selector),
                   method_getImplementation(inherited) == method_getImplementation(method) {
                    continue
                }
                vetoTaughtClasses.insert(name)
                let original = unsafeBitCast(method_getImplementation(method), to: ShouldBegin.self)
                let block: @convention(block) (AnyObject, UIGestureRecognizer) -> Bool = { receiver, recognizer in
                    if recognizer.name == AppsSectionIndexEdge.driverRecognizerName { return true }
                    return original(receiver, selector, recognizer)
                }
                method_setImplementation(method, imp_implementationWithBlock(block))
                taught.append(name)
            }
        }
        if !taught.isEmpty {
            LCNavLog("[LCNav] apps index veto taught to let the edge driver begin: %@",
                     taught.joined(separator: ","))
        }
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
