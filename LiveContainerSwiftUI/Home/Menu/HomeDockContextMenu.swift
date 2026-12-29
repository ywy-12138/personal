//
//  HomeDockContextMenu.swift
//  LiveContainerSwiftUI
//

// The dock has no menu mechanism of its own. Its icons are
// HomeIconCell like the pages', carrying the same SwiftUI
// `contextMenu` on the icon's own view, identified by the one
// dock-namespaced `.id` HomeDock puts on the cell and by
// nothing inside it, as SpringBoard's dock and pages share the
// one SBIconView: the system lifts that view itself as the
// preview, hides the icon in its slot while the menu stands,
// anchors the menu to the pressed icon and hands the icon back
// as the dismissal lands, safe-area lift included, untouched.
// The UIKit UIContextMenuInteraction anchor, the display-link
// calibrator that shifted the presented menu back over its
// slot, and the `[LCDockMenu]` diagnostics that stood here are
// all gone -- each was a way for the menu presented to lag or
// answer for another icon, and the dock's menu is settled on
// device without them. This file stays only because a snapshot
// push cannot delete it; nothing in it draws, presents, logs
// or handles a touch. Delete the file itself when a push route
// that can delete files is used.
