//
//  LCNotificationManager.swift
//  LiveContainerSwiftUI
//

import Foundation
import Observation
import UserNotifications

/// Ncontainer's own local notifications. There is no remote push here:
/// a guest has no push entitlement of its own, and the host's token
/// belongs to Ncontainer's bundle. What stands is local notification,
/// in two kinds. Certificate expiry is known ahead, so its reminders
/// are scheduled with the system and arrive even when Ncontainer has
/// been killed. The rest report events as they happen (an install
/// finishing, keep-alive stopping, a source offering an update) and
/// so need the process alive at that moment, which is when they are
/// posted.
@MainActor
@Observable
final class LCNotificationManager {
    static let shared = LCNotificationManager()

    enum Kind: String, CaseIterable {
        case certificateExpiry
        case installFinished
        case keepAliveStatus
        case sourceUpdates

        var defaultsKey: String { "LCNotify.\(rawValue)" }
    }

    /// The system's answer, as the Notifications page shows it.
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private var defaults: UserDefaults { LCUtils.appGroupUserDefault }

    private init() {}

    func isEnabled(_ kind: Kind) -> Bool {
        defaults.object(forKey: kind.defaultsKey) as? Bool ?? true
    }

    func setEnabled(_ enabled: Bool, for kind: Kind) {
        defaults.set(enabled, forKey: kind.defaultsKey)
        if kind == .certificateExpiry {
            if enabled {
                scheduleCertificateReminders()
            } else {
                cancelCertificateReminders()
            }
        }
    }

    /// Reads the current authorization and, when certificate reminders
    /// stand scheduled from a stored expiry, keeps them standing.
    func refresh() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorizationStatus = settings.authorizationStatus
        if isEnabled(.certificateExpiry) {
            scheduleCertificateReminders()
        }
    }

    /// Asks the system for permission, as the page's button does.
    func requestAuthorization() async {
        let granted = (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .badge, .sound])) ?? false
        NSLog("[LCNotify] authorization granted=%@", granted ? "yes" : "no")
        await refresh()
    }

    // MARK: - Certificate expiry

    private static let certificateExpiryKey = "LCNotify.certificateExpiresAt"
    private static let certificateReminderPrefix = "LCNotify.certificate."

    /// Remembers when the stored certificate expires and schedules
    /// reminders ahead of it (a week, three days, a day, and the day
    /// itself). Called whenever the expiry becomes known; scheduling
    /// replaces whatever stood for an earlier certificate.
    func noteCertificateExpiry(_ date: Date?) {
        if let date {
            defaults.set(date.timeIntervalSince1970, forKey: Self.certificateExpiryKey)
        } else {
            defaults.removeObject(forKey: Self.certificateExpiryKey)
        }
        if isEnabled(.certificateExpiry) {
            scheduleCertificateReminders()
        } else {
            cancelCertificateReminders()
        }
    }

    private func scheduleCertificateReminders() {
        cancelCertificateReminders()
        let stored = defaults.double(forKey: Self.certificateExpiryKey)
        guard stored > 0 else { return }
        let expiry = Date(timeIntervalSince1970: stored)
        let center = UNUserNotificationCenter.current()
        for days in [7, 3, 1, 0] {
            guard let fire = Calendar.current.date(byAdding: .day, value: -days, to: expiry),
                  fire > .now else { continue }
            let content = UNMutableNotificationContent()
            content.title = "nc.notifications.certificate.title".loc
            content.body = days == 0
                ? "nc.notifications.certificate.bodyToday".loc
                : "nc.notifications.certificate.body %@".localizeWithFormat("\(days)")
            content.sound = .default
            let components = Calendar.current.dateComponents(
                [.year, .month, .day, .hour, .minute], from: fire)
            let request = UNNotificationRequest(
                identifier: Self.certificateReminderPrefix + "\(days)",
                content: content,
                trigger: UNCalendarNotificationTrigger(dateMatching: components, repeats: false))
            center.add(request) { error in
                if let error {
                    NSLog("[LCNotify] certificate reminder failed: %@", error.localizedDescription)
                }
            }
        }
        NSLog("[LCNotify] certificate reminders scheduled, expiry=%@", "\(expiry)")
    }

    private func cancelCertificateReminders() {
        let identifiers = [7, 3, 1, 0].map { Self.certificateReminderPrefix + "\($0)" }
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    // MARK: - Events as they happen

    /// An install or update landed. Posted at once; the system shows
    /// it while Ncontainer is in the background, and holds it in
    /// Notification Center when it is in front.
    func notifyInstallFinished(appName: String, isUpdate: Bool) {
        post(kind: .installFinished,
             identifier: "LCNotify.install.\(appName)",
             title: isUpdate
                ? "nc.notifications.install.updatedTitle".loc
                : "nc.notifications.install.title".loc,
             body: "nc.notifications.install.body %@".localizeWithFormat(appName))
    }

    /// Keep-alive stopped for a reason worth knowing (its limit, not
    /// an ordinary refresh), or a JIT request came back unanswered.
    func notifyKeepAliveStatus(body: String) {
        post(kind: .keepAliveStatus,
             identifier: "LCNotify.keepAlive",
             title: "nc.notifications.keepAlive.title".loc,
             body: body)
    }

    /// A source newly offers an update for an installed app. Each
    /// bundle-and-version pair is announced once, however often the
    /// sources are rechecked.
    func notifySourceUpdates(_ updates: [(bundleID: String, appName: String, version: String)]) {
        // The built-in add-on off means the feature does not
        // run: nothing is posted, and nothing is marked seen
        // either, so an update still waiting when it comes
        // back on is announced then.
        guard NCSourceStore.isBuiltInEnabled,
              isEnabled(.sourceUpdates), !updates.isEmpty else { return }
        let seenKey = "LCNotify.sourceUpdatesSeen"
        var seen = Set(defaults.stringArray(forKey: seenKey) ?? [])
        var fresh: [(bundleID: String, appName: String, version: String)] = []
        for update in updates {
            let mark = "\(update.bundleID)@\(update.version)"
            if seen.insert(mark).inserted {
                fresh.append(update)
            }
        }
        defaults.set(Array(seen), forKey: seenKey)
        for update in fresh {
            post(kind: .sourceUpdates,
                 identifier: "LCNotify.source.\(update.bundleID)",
                 title: "nc.notifications.source.title".loc,
                 body: "nc.notifications.source.body %@ %@"
                    .localizeWithFormat(update.appName, update.version))
        }
    }

    private func post(kind: Kind, identifier: String, title: String, body: String) {
        guard isEnabled(kind) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: identifier,
                                            content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NSLog("[LCNotify] post %@ failed: %@", identifier, error.localizedDescription)
            }
        }
        NSLog("[LCNotify] posted %@", identifier)
    }
}
