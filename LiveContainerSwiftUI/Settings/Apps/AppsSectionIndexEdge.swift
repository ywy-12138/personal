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
/// widened to cover the index's target whole, no other recognizer
/// may prevent the driver, and in exchange the driver asks a
/// touch that started there for a little more slop inboard of the
/// glass rim before it begins — the angle itself the ordinary
/// page's own, a stricter cumulative one having proved hard to
/// swipe through on device (2026-12-21; the driver says why,
/// where the gate stands). A tap on a letter and a vertical scrub
/// down the letters never move the screen, a swipe across does,
/// exactly as a scroll bar and an edge swipe share a rim
/// elsewhere. This counter is one witness that the letters show,
/// not the only one: a kept, parked hierarchy is promised no
/// balanced appear/disappear, so the driver also asks the typed
/// Settings path and the stack's depth. The index
/// itself is never touched: no overlay over it, no recognizer of
/// ours on it, no inset moving it, so its own drag, haptics and
/// glass keep the system's behaviour entire. Nothing here runs on
/// a timer or per frame: one counter, written as the page comes
/// and goes, read at touch-down.
///
/// Main thread whole: SwiftUI's appear and disappear and the
/// driver's touches all land there.
enum AppsSectionIndexEdge {
    /// The right rim claimed while the letters show: the driver's
    /// ordinary 34, widened past the index's inboard touch target.
    /// Wider costs nothing a finger can feel — the rows under it
    /// have no horizontal action of their own, a tap never begins
    /// the driver, and a vertical scroll or scrub is refused by
    /// the inboard slop that comes with the width.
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
}
