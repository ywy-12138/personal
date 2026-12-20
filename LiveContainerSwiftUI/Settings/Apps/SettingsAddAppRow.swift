//
//  SettingsAddAppRow.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The plus at the top right of Settings > Apps. It installs an app from an
/// IPA in Files or from a link, exactly as the Add App row Settings used to
/// open on did, through the same install: Settings closes first, so Files
/// or the link question open over the Home Screen, where the new app shows
/// as it installs.
///
/// It is a plain toolbar item on purpose. On iOS 26 and later the system
/// puts a lone toolbar icon in its own Liquid Glass circle, the same glass
/// and size as the back button opposite it and as the plus on the sources
/// page, so there is no glassEffect of our own to size or to sit inside the
/// system's. Before iOS 26 it is the plain plus those bars have.
struct SettingsAddAppButton: View {
    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var coordinator

    var body: some View {
        Menu {
            Button("lc.appList.installFromIpa".loc, systemImage: "doc.badge.plus", action: addFromFiles)
            Button("lc.appList.installFromUrl".loc, systemImage: "link.badge.plus", action: addFromLink)
        } label: {
            Label("zc.home.addApp".loc, systemImage: "plus")
        }
        // No chevron beside the plus, or the glass would be a capsule, not
        // the circle the back button has.
        .menuIndicator(.hidden)
        // A menu's label takes the accent color; a bar button's doesn't,
        // as on the sources page.
        .tint(Color.primary)
        .disabled(coordinator.isInstalling)
    }

    private func addFromFiles() {
        model.addApp(.ipaFile)
    }

    private func addFromLink() {
        model.addApp(.link)
    }
}
