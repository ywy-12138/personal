//
//  OnboardingModel.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Holds the install queue: install links that arrive while another app
/// installs, or while apps the queue took are still coming in, wait in
/// `pendingInstalls`, so none is lost, even when the app closes before
/// they're installed. There is no first-run setup screen; signing and
/// sources are configured from Settings.
@MainActor
@Observable
final class OnboardingModel {
    /// Whether a setup screen shows over the Home Screen. It never does;
    /// the flag stays so callers that defer to it keep their shape.
    private(set) var isPresented = false

    /// The apps on their way in.
    let pendingInstalls: PendingInstallQueue

    init(coordinator: AppLaunchCoordinator) {
        pendingInstalls = PendingInstallQueue(coordinator: coordinator, holdsForOnboarding: false)
    }

    /// Takes an install link while apps the queue took are still coming
    /// in, or while another app installs, so the link waits its turn
    /// rather than being turned away by the install that's running.
    /// Returns false for any other link, and whenever AppLaunchCoordinator
    /// should handle the link as usual.
    /// - Parameters:
    ///   - link: An app link the app was opened with.
    ///   - whileInstalling: Whether AppLaunchCoordinator is installing an
    ///     app, which the queue can't see for itself.
    func takeLink(_ link: AppLink, whileInstalling: Bool) -> Bool {
        guard case .install(let address) = link,
              pendingInstalls.hasUnfinishedItems || whileInstalling else {
            return false
        }
        return pendingInstalls.receive(address: address)
    }
}
