//
//  NotificationsSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import UserNotifications

/// Settings > Notifications: Ncontainer's own local notifications,
/// each kind with its own switch. Certificate reminders are
/// scheduled ahead and arrive with Ncontainer killed; the rest
/// report events as they happen and need it alive at that moment.
/// Remote push is not on offer, for the reason the manager gives.
/// The source-updates switch stands only while the built-in App
/// Sources add-on is on, under the add-ons master switch over
/// it: either off, that feature does not run and
/// there is nothing for the switch to govern, so the row goes
/// with it and returns, its setting untouched, when the add-on
/// comes back on.
struct NotificationsSettingsView: View {
    private var manager: LCNotificationManager { .shared }

    @AppStorage(NCSourceStore.builtInSettingKey) private var sourcesEnabled = true
    @AppStorage(NCSourceStore.masterSettingKey) private var addOnsEnabled = true

    @State private var certificateExpiry = LCNotificationManager.shared.isEnabled(.certificateExpiry)
    @State private var installFinished = LCNotificationManager.shared.isEnabled(.installFinished)
    @State private var keepAliveStatus = LCNotificationManager.shared.isEnabled(.keepAliveStatus)
    @State private var sourceUpdates = LCNotificationManager.shared.isEnabled(.sourceUpdates)

    var body: some View {
        List {
            Section {
                switch manager.authorizationStatus {
                case .authorized, .provisional, .ephemeral:
                    LabeledContent("nc.notifications.permission".loc,
                                   value: "nc.notifications.permission.on".loc)
                case .denied:
                    LabeledContent("nc.notifications.permission".loc,
                                   value: "nc.notifications.permission.off".loc)
                    Button("nc.notifications.openSettings".loc) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                default:
                    Button("nc.notifications.allow".loc) {
                        Task { await manager.requestAuthorization() }
                    }
                }
            } footer: {
                Text("nc.notifications.footer".loc)
            }

            Section {
                Toggle("nc.notifications.certificate.toggle".loc, isOn: $certificateExpiry)
                    .onChange(of: certificateExpiry) { _, enabled in
                        manager.setEnabled(enabled, for: .certificateExpiry)
                    }
            } footer: {
                Text("nc.notifications.certificate.footer".loc)
            }

            Section {
                Toggle("nc.notifications.install.toggle".loc, isOn: $installFinished)
                    .onChange(of: installFinished) { _, enabled in
                        manager.setEnabled(enabled, for: .installFinished)
                    }
                Toggle("nc.notifications.keepAlive.toggle".loc, isOn: $keepAliveStatus)
                    .onChange(of: keepAliveStatus) { _, enabled in
                        manager.setEnabled(enabled, for: .keepAliveStatus)
                    }
                if sourcesEnabled && addOnsEnabled {
                    Toggle("nc.notifications.source.toggle".loc, isOn: $sourceUpdates)
                        .onChange(of: sourceUpdates) { _, enabled in
                            manager.setEnabled(enabled, for: .sourceUpdates)
                        }
                }
            } footer: {
                Text("nc.notifications.events.footer".loc)
            }
        }
        .navigationTitle("nc.notifications.title".loc)
        .task {
            await manager.refresh()
        }
    }
}
