//
//  AppLaunchCoordinator+GuestURLSchemes.swift
//  LiveContainerSwiftUI
//

import Foundation

/// The URL schemes of the apps on the Home Screen, which the guest hook reads
/// (`LCGuestURLSchemes`) to send links for them back to Ncontainer.
extension AppLaunchCoordinator {
    /// Writes the schemes down again from the apps on the Home Screen, the way
    /// launch does, after an app is installed, replaced, removed, hidden or
    /// shown. Hidden apps' schemes don't count. A secondary Ncontainer leaves
    /// the list to the primary one.
    func refreshGuestURLSchemes() {
        guard sharedModel.multiLCStatus != 2 else {
            return
        }
        var schemes = Set<String>()
        for app in sharedModel.apps {
            schemes.formUnion(app.appInfo.urlSchemes() as? [String] ?? [])
        }
        // Written only where changed, as at launch and in
        // SharedModel.refreshAppIndexes: the app-group write
        // wakes every reader of the shared defaults.
        let saved = Set(UserDefaults.lcShared().stringArray(forKey: "LCGuestURLSchemes") ?? [])
        if saved != schemes {
            UserDefaults.lcShared().set(Array(schemes), forKey: "LCGuestURLSchemes")
        }
    }
}
