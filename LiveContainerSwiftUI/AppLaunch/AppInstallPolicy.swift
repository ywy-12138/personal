//
//  AppInstallPolicy.swift
//  LiveContainerSwiftUI
//

/// What an install does when the app is installed already.
enum AppInstallPolicy: Equatable, Sendable {
    /// Asks whether the app replaces one of the installed copies or installs
    /// as a new app, as installs from links, files and Files do.
    case ask

    /// An update started from a source's Updates list. The tap on Update is
    /// itself the confirmation, so the installed copy with the same bundle id
    /// is replaced in place without the install-type question or a second
    /// prompt; when no copy is present the IPA installs as new. An IPA whose
    /// bundle id differs from the one the update was asked for is turned away.
    case sourceUpdate(bundleIdentifier: String)
}
