//
//  HomeDockContextMenu.swift
//  LiveContainerSwiftUI
//

import Foundation

/// The dock menu's diagnostics, gathered in this one place so
/// they can be taken out in one place: every line written for
/// the dock's menu goes through here, under the one
/// `[LCDockMenu]` prefix, into the same Documents/LCNav.log the
/// rest of the Home Screen's diagnostics use. To silence them,
/// turn `isEnabled` off; to remove them once the dock's menu is
/// settled on device, delete this enum and its call sites in
/// HomeIconCell -- nothing else logs for the dock menu, and
/// nothing reads these lines.
enum HomeDockMenuLog {
    /// The single switch for every `[LCDockMenu]` line.
    static let isEnabled = true

    static func log(_ message: String) {
        guard isEnabled else { return }
        LCNavLog("[LCDockMenu] %@", message)
    }
}

// The dock has no menu mechanism of its own any more. Its icons
// are HomeIconCell like the pages', carrying the same SwiftUI
// `contextMenu` on the icon's own view under a dock-namespaced
// identity (see HomeIconCell and HomeDock), as SpringBoard's
// dock and pages share the one SBIconView: the system lifts
// that view itself as the preview, hides the icon in its slot
// while the menu stands, anchors the menu to the pressed icon
// and hands the icon back as the dismissal lands. The UIKit
// UIContextMenuInteraction anchor that stood here -- its own
// preview view, targeted by hand at the slot, with the slot's
// icon hidden and returned by hand -- is gone, and with it the
// lifted ghost and the menu that could be another icon's.
// Nothing stands beside that one mechanism in HomeIconCell
// either: the calibrator that shifted the presented menu back
// over its slot from a display link is gone, because working
// on the menu while the system presented it left the previous
// icon's menu standing first, this icon's swapping in late,
// and the icon jumping as the shift followed the morph. The
// safe-area lift of a dock icon under its menu stands as the
// system makes it. This file stays only for
// the log above, because a snapshot push cannot delete it;
// nothing in it draws, presents or handles a touch.
