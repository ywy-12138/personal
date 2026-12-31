//
//  LCNotificationManager.swift
//  LiveContainerSwiftUI
//

import Foundation
import Observation
import UIKit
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
///
/// The manager is also where the system's notification centre gets
/// its delegate (`start()`, from the app delegate, before launching
/// finishes, so a tap that cold-launches Ncontainer is still heard):
/// a notification arriving while Ncontainer is in front banners as
/// it would from any app -- without a delegate the system shows
/// nothing in the foreground, and the container is in front for
/// nearly everything its guests post -- and a tap opens the page
/// the notification concerns. The container icon's badge is the
/// Sources update count, the same number the Sources icon on the
/// desktop wears.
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

        /// Stamped on every notification of this kind, with the
        /// kind again in the user info, so a tap knows which page
        /// it concerns. A guest's notifications carry neither.
        var categoryIdentifier: String { "LCNotify.\(rawValue)" }
    }

    /// The user-info key naming the kind, where the notification
    /// is Ncontainer's own.
    private static let kindUserInfoKey = "LCNotifyKind"

    /// The system's answer, as the Notifications page shows it.
    private(set) var authorizationStatus: UNAuthorizationStatus = .notDetermined

    private var defaults: UserDefaults { LCUtils.appGroupUserDefault }

    /// The centre's delegate, held here because the centre holds
    /// its delegate weakly.
    private let centerDelegate = LCNotificationCenterDelegate()
    private var isStarted = false

    /// Where a tap asked to go while the scene was not yet active
    /// -- a cold launch, or the notification centre still covering
    /// the screen -- opened when the scene next activates, by
    /// which time the desktop is standing to hear it. A tap on a
    /// banner over the active app routes at once instead.
    private var pendingDestination: Destination?

    /// The badge count last written to the container icon, so the
    /// same count is not written over and over. Nil until the
    /// first write of the run: what the icon wears from the last
    /// run is not known here.
    private var writtenBadgeCount: Int?

    private init() {}

    /// Stands the delegate up and settles the badge. Called from
    /// the app delegate before launching finishes: the system
    /// hands a cold-launch tap to the delegate only where one
    /// stands by then, and a foreground arrival banners only
    /// where one answers for it.
    func start() {
        guard !isStarted else { return }
        isStarted = true
        UNUserNotificationCenter.current().delegate = centerDelegate
        NotificationCenter.default.addObserver(
            forName: UIScene.didActivateNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                LCNotificationManager.shared.openPendingDestination()
            }
        }
        syncBadgeCount()
    }

    // MARK: - The container icon's badge

    /// Writes the Sources update count onto the container icon,
    /// the same number the desktop's Sources icon wears. Called
    /// wherever that count is recomputed or cleared
    /// (NCSourceUpdateMonitor), and once at launch. Where the
    /// built-in add-on is off there is no count and the badge
    /// clears; where it is on but the check has not run yet this
    /// run, the last run's badge stands until it has, rather than
    /// clearing a true count only to write it back a moment later.
    func syncBadgeCount() {
        let count: Int
        if let monitor = NCSourceUpdateMonitor.sharedIfCreated {
            count = monitor.badgeCount
        } else if !NCSourceStore.isBuiltInEnabled {
            count = 0
        } else {
            return
        }
        guard count != writtenBadgeCount else { return }
        writtenBadgeCount = count
        UNUserNotificationCenter.current().setBadgeCount(count) { error in
            if let error {
                NSLog("[LCNotify] badge %ld failed: %@", Int64(count), error.localizedDescription)
            }
        }
        NSLog("[LCNotify] badge = %ld", Int64(count))
    }

    // MARK: - A tap

    /// Where a tapped notification goes.
    private enum Destination {
        case desktop
        case sources
        case settings(SettingsPage)
    }

    /// A notification was tapped. Each kind opens the page it
    /// concerns -- the certificate page, Keep Alive's page, App
    /// Sources -- and anything else, an install finishing or a
    /// guest's own notification, which names no kind here, opens
    /// the desktop, where the app it concerns stands. App Sources
    /// switched off since its update was announced has no page to
    /// open, so that tap lands on the desktop too.
    func handleTap(kind: Kind?) {
        let destination: Destination = switch kind {
        case .certificateExpiry: .settings(.certificate)
        case .keepAliveStatus: .settings(.keepAlive)
        case .sourceUpdates where NCSourceStore.isBuiltInEnabled: .sources
        case .sourceUpdates, .installFinished, nil: .desktop
        }
        NSLog("[LCNotify] tap kind=%@ state=%ld",
              kind?.rawValue ?? "unknown",
              Int64(UIApplication.shared.applicationState.rawValue))
        if UIApplication.shared.applicationState == .active {
            open(destination)
        } else {
            pendingDestination = destination
        }
    }

    private func openPendingDestination() {
        guard let destination = pendingDestination else { return }
        pendingDestination = nil
        open(destination)
    }

    /// Opens the page through the announcement the desktop already
    /// answers for tab selection (HomeScreenView), so the cover,
    /// its zoom and its refusals are the desktop's own, unchanged.
    /// A Settings page is queued behind the cover's arrival the
    /// way the Settings icon's long-press menu queues it
    /// (`openSettings(page:)`): cover first, page after.
    private func open(_ destination: Destination) {
        switch destination {
        case .desktop:
            postTabSelection("apps")
        case .sources:
            postTabSelection("sources")
        case .settings(let page):
            postTabSelection("settings")
            SettingsNavigationStore.shared.openPage(page)
        }
    }

    private func postTabSelection(_ tag: String) {
        NotificationCenter.default.post(name: .LCUITabSelectionDidChange, object: tag)
    }

    /// Which kind a delivered notification is, as far as it can
    /// be told: the user info and the category this manager
    /// stamps, and, for one scheduled or delivered before either
    /// was stamped, the identifier's own prefix. A guest's
    /// notification matches none of them.
    nonisolated fileprivate static func kind(of notification: UNNotification) -> Kind? {
        let content = notification.request.content
        if let raw = content.userInfo[kindUserInfoKey] as? String,
           let kind = Kind(rawValue: raw) {
            return kind
        }
        if let kind = Kind.allCases.first(where: { $0.categoryIdentifier == content.categoryIdentifier }) {
            return kind
        }
        let identifier = notification.request.identifier
        if identifier.hasPrefix(certificateReminderPrefix) { return .certificateExpiry }
        if identifier.hasPrefix("LCNotify.install.") { return .installFinished }
        if identifier == "LCNotify.keepAlive" { return .keepAliveStatus }
        if identifier.hasPrefix("LCNotify.source.") { return .sourceUpdates }
        return nil
    }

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

    /// The expiry this run last scheduled reminders for, so the
    /// same expiry noted again (Settings' root reloads the
    /// certificate on every appearance) neither rewrites the
    /// defaults nor cancels and re-adds the same four requests.
    /// Nil until this run schedules; the requests themselves
    /// stand with the system across runs, and the first
    /// `refresh()` of a run schedules them again regardless.
    private var scheduledCertificateExpiry: TimeInterval?

    /// Remembers when the stored certificate expires and schedules
    /// reminders ahead of it (a week, three days, a day, and the day
    /// itself). Called whenever the expiry becomes known; scheduling
    /// replaces whatever stood for an earlier certificate.
    func noteCertificateExpiry(_ date: Date?) {
        let stored = defaults.double(forKey: Self.certificateExpiryKey)
        let newValue = date?.timeIntervalSince1970 ?? 0
        guard newValue != stored else { return }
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
        let stored = defaults.double(forKey: Self.certificateExpiryKey)
        guard stored > 0 else {
            cancelCertificateReminders()
            return
        }
        guard stored != scheduledCertificateExpiry else { return }
        // Only a schedule the system can actually deliver is
        // marked: one made before authorization is known (or
        // refused) is made again by the next `refresh()`, as
        // it always was, once permission stands.
        if authorizationStatus == .authorized
            || authorizationStatus == .provisional
            || authorizationStatus == .ephemeral {
            scheduledCertificateExpiry = stored
        }
        cancelCertificateReminders(keepingScheduleMark: true)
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
            content.categoryIdentifier = Kind.certificateExpiry.categoryIdentifier
            content.userInfo = [Self.kindUserInfoKey: Kind.certificateExpiry.rawValue]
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

    private func cancelCertificateReminders(keepingScheduleMark: Bool = false) {
        if !keepingScheduleMark {
            scheduledCertificateExpiry = nil
        }
        let identifiers = [7, 3, 1, 0].map { Self.certificateReminderPrefix + "\($0)" }
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    // MARK: - Events as they happen

    /// An install or update landed, posted at once. A tap opens
    /// the desktop, where the app's icon stands.
    func notifyInstallFinished(appName: String, isUpdate: Bool) {
        post(kind: .installFinished,
             identifier: "LCNotify.install.\(appName)",
             title: isUpdate
                ? "nc.notifications.install.updatedTitle".loc
                : "nc.notifications.install.title".loc,
             body: "nc.notifications.install.body %@".localizeWithFormat(appName),
             userInfo: ["appName": appName])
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
                    .localizeWithFormat(update.appName, update.version),
                 userInfo: ["bundleID": update.bundleID])
        }
    }

    private func post(kind: Kind, identifier: String, title: String, body: String,
                      userInfo: [String: String] = [:]) {
        guard isEnabled(kind) else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = kind.categoryIdentifier
        content.userInfo = userInfo.merging([Self.kindUserInfoKey: kind.rawValue]) { _, kind in kind }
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

/// The notification centre's delegate, standing from launch
/// (`LCNotificationManager.start()`). It answers for every
/// notification delivered to the container's bundle, its own and
/// its guests' alike, since a guest posts under the host's
/// identity and the system tells them apart no further than the
/// content they carry.
private final class LCNotificationCenterDelegate: NSObject, UNUserNotificationCenterDelegate {
    /// Arriving while Ncontainer is in front: banner, list and
    /// sound, as a background arrival gets. Without this the
    /// system presents nothing in the foreground, which for a
    /// container is nearly always -- a guest's notification while
    /// the desktop or another guest stands in front was silently
    /// filed into Notification Center.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        NSLog("[LCNotify] willPresent %@ kind=%@",
              notification.request.identifier,
              LCNotificationManager.kind(of: notification)?.rawValue ?? "unknown")
        completionHandler([.banner, .list, .sound, .badge])
    }

    /// A tap opens the page the notification concerns
    /// (`handleTap(kind:)`); a guest's, naming no kind, opens the
    /// desktop. A dismissal or a custom action button is not a
    /// tap and opens nothing -- the action belongs to whoever
    /// posted it, and a guest's handler is not running here to
    /// answer it.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else {
            NSLog("[LCNotify] response %@ action=%@, not a tap",
                  response.notification.request.identifier, response.actionIdentifier)
            completionHandler()
            return
        }
        let kind = LCNotificationManager.kind(of: response.notification)
        Task { @MainActor in
            LCNotificationManager.shared.handleTap(kind: kind)
        }
        completionHandler()
    }
}
