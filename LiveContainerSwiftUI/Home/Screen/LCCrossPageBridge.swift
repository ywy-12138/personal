//
//  LCCrossPageBridge.swift
//  LiveContainerSwiftUI
//
//  The cross-page question, for the Objective-C window code: the
//  very same `HomeCrossPageClose.isCrossPage` the full-screen
//  close asks, read only — no second judgement to drift from it.
//  True means plainly on another page -- a closed large
//  folder's direct icon by its tile's page (the dock counts as
//  showing; the open folder's icons, a cluster's and an id no
//  page holds answer nil inside and so false here, and Reduce
//  Motion is false too),
//  which is the only answer a floating small window's genie may
//  take its landing away from the remembered icon rect on.
//  Asked on the main thread by construction (a minimize or a
//  restore), as the edge release asks it.
//

import Foundation

@objc(LCCrossPageBridge)
final class LCCrossPageBridge: NSObject {
    @objc static func isCrossPage(_ sourceID: String?) -> Bool {
        HomeCrossPageClose.isCrossPage(sourceID)
    }
}
