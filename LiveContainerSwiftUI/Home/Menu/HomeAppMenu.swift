//
//  HomeAppMenu.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// An app's long-press menu: the container to run it in when it has several,
/// Open with JIT, whether it always opens with JIT, whether it opens in a
/// multitasking window (on iPhone: Open in Split Screen, and whether it
/// opens with multitasking), Open in New Container and its settings; then Add to
/// Home Screen, which puts it on the iPhone's own Home Screen; then locking
/// it behind Face ID, Edit Home Screen, and Remove App.
struct HomeAppMenu: View {
    @ObservedObject var app: LCAppModel
    /// Whether Edit Home Screen shows, which it doesn't for apps found in search.
    let showsEditHomeScreen: Bool
    /// Whether it's the menu of a recent app in the iPad's dock, whose
    /// settings zoom out of its place there.
    var isRecent = false
    /// The icon this menu was lifted from, so Edit Home Screen knows which
    /// icon the system is hiding under the platter and can hold its wobble
    /// level until the hand-back. Nil where the menu has no Edit Home
    /// Screen, as in search.
    var homeItem: HomeItem?

    @Environment(HomeScreenModel.self) private var model
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    var body: some View {
        if app.uiContainers.count > 1 {
            Picker(selection: $app.uiSelectedContainer) {
                ForEach(app.uiContainers, id: \.self) { container in
                    Text(verbatim: container.name)
                        .tag(Optional(container))
                }
            } label: {
                Label("lc.common.container".loc, systemImage: "shippingbox")
            }
            .pickerStyle(.menu)
            .tint(.primary)
        }

        // Arranged like Ncontainer 2.0's app menu (see the reference
        // screenshots): opening in a window and as a small window at the top,
        // then a "More Options" submenu holding the JIT and split-screen opens
        // with the container, Home Screen and lock choices, beside App
        // Settings; then Edit Home Screen and Remove App.
        Section {
            Toggle("nc.home.openInWindow".loc, systemImage: "macwindow", isOn: $app.opensInWindow)
            Button("lc.appBanner.runSmallWindow".loc, systemImage: "macwindow", action: openAsSmallWindow)
                .disabled(!model.canRunWithMultitasking(app))
        }
        .tint(.primary)

        Section {
            Menu {
                if SharedModel.isPhone {
                    // An iPhone has no windows: an app with multitasking fills
                    // the screen, or a half of the split screen.
                    Button("nc.home.openInSplitScreen".loc, systemImage: "rectangle.split.1x2", action: openInSplitScreen)
                        .disabled(!model.canOpenInSplitScreen(app))
                        .tint(.primary)
                }
                Button("nc.home.openWithJIT".loc, systemImage: "bolt", action: openWithJIT)
                    .tint(.primary)
                // A 32-bit app always opens with JIT.
                Toggle("nc.home.alwaysOpenWithJIT".loc, systemImage: "bolt.badge.automatic", isOn: $app.uiIsJITNeeded)
                    .disabled(app.uiIs32bit)
                    .tint(.primary)
                Divider()
                Button("nc.home.openInNewContainer".loc, systemImage: "plus.square.on.square", action: openInNewContainer)
                    .tint(.primary)
                Button("lc.appBanner.addToHomeScreen".loc, systemImage: "plus.app", action: addToHomeScreen)
                    .tint(.primary)
                Divider()
                HomeLockMenu(app: app)
            } label: {
                Label("nc.home.moreOptions".loc, systemImage: "slider.horizontal.3")
            }
            Button("nc.home.appSettings".loc, systemImage: "gearshape", action: showSettings)
        }
        .tint(.primary)

        Section {
            if showsEditHomeScreen {
                Button("nc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: homeItem, isRecent: isRecent)
                }
                .tint(.primary)
            }
            if !app.uiIsShared {
                Button("nc.home.removeApp".loc, systemImage: "minus.circle", role: .destructive, action: requestRemoval)
                    .tint(.red)
            }
        }
    }

    private func openWithJIT() {
        model.openWithJIT(app)
    }

    private func addToHomeScreen() {
        model.addToHomeScreen(app, style: darkModeIcon ? .Dark : .Light)
    }

    private func openInSplitScreen() {
        model.openInSplitScreen(app)
    }

    private func openAsSmallWindow() {
        model.openAsSmallWindow(app)
    }

    private func openInNewContainer() {
        model.openInNewContainer(app)
    }

    private func showSettings() {
        model.showSettings(for: app, fromRecent: isRecent)
    }

    private func requestRemoval() {
        model.requestRemoval(of: app)
    }
}
