//
//  CertificateState.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The signing certificate as Settings shows it: whether one is stored, its
/// team, when it expires and what Apple says about it. It also imports
/// (through LCCertificateImport) and removes certificates.
///
/// Settings makes one when it opens and hands it to its pages through the
/// environment. Nothing here runs at launch.
@MainActor
@Observable
final class CertificateState {
    /// Whether a certificate is stored, so apps can be signed.
    private(set) var hasCertificate = false
    /// The team the certificate belongs to, once known: read from the
    /// stored .p12, or told by Apple when asked about it.
    private(set) var teamID: String?
    /// When the certificate expires, once Apple has been asked about it.
    private(set) var expiresAt: Date?
    /// Whether this is a second copy, which signs with the first one's
    /// certificate and has none of its own to manage.
    private(set) var isSecondary = false
    /// What Apple said about the certificate when last asked.
    private(set) var validity: CertificateValidity = .unknown
    /// Goes up by one whenever a different certificate is stored or none
    /// is, so pages can ask Apple about the new one.
    private(set) var certificateVersion = 0

    @ObservationIgnored private var teamTask: Task<Void, Never>?

    private var defaults: UserDefaults {
        LCUtils.appGroupUserDefault
    }

    /// Reads what is stored, which takes no time. Reading the certificate's
    /// team waits for `reload()`, which the pages call when they appear.
    init() {
        readStoredState()
    }

    /// Whether the certificate's expiry date has passed.
    var isExpired: Bool {
        expiresAt.map { $0 < .now } ?? false
    }

    /// Why apps can't be signed right now, or nil when nothing is known to
    /// be wrong.
    var attention: CertificateAttention? {
        guard !isSecondary else {
            return nil
        }
        if !hasCertificate {
            return .notSetUp
        }
        if isExpired {
            return .expired
        }
        if validity == .revoked {
            return .revoked
        }
        return nil
    }

    /// One line on the certificate: its team and when it expires, as far as
    /// they are known.
    var summary: String {
        if isSecondary {
            return "lc.settings.multiLCIsSecond".loc
        }
        guard hasCertificate else {
            return "nc.settings.certificate.noCertificate".loc
        }
        var parts = ["nc.settings.certificate.importedCertificate".loc]
        if let teamID {
            parts.append("lc.certificate.team %@".localizeWithFormat(teamID))
        }
        if let expiresAt {
            let date = expiresAt.formatted(date: .abbreviated, time: .omitted)
            let key = isExpired ? "lc.certificate.expired %@" : "lc.certificate.expires %@"
            parts.append(key.localizeWithFormat(date))
        }
        return parts.joined(separator: " · ")
    }

    /// Reads the stored certificate again. Its team is read from the .p12
    /// when it isn't known yet.
    func reload() {
        readStoredState()
        if hasCertificate && teamID == nil {
            readCertificateTeam()
        }
    }

    private func readStoredState() {
        // Assigned only where changed: `reload()` runs on every
        // appearance of Settings' root and the certificate page,
        // and an unchanged assignment still stands every observer
        // back up (and, with no certificate, used to rewrite the
        // notification manager's stored expiry and cancel its
        // reminders each time).
        let secondary = DataManager.shared.model.multiLCStatus == 2
        if secondary != isSecondary {
            isSecondary = secondary
        }
        let stored = LCSharedUtils.certificatePassword() != nil
        if stored != hasCertificate {
            hasCertificate = stored
        }
        if !hasCertificate {
            if teamID != nil {
                teamID = nil
            }
            if expiresAt != nil {
                expiresAt = nil
            }
            LCNotificationManager.shared.noteCertificateExpiry(nil)
        }
    }

    /// Asks Apple whether the certificate is still good, as the JIT-less
    /// diagnosis does, which also tells when it expires. It asks again only
    /// when there's no answer yet for this certificate.
    func checkCertificateIfNeeded() async {
        switch validity {
        case .unknown, .unavailable:
            break
        case .checking, .valid, .revoked:
            return
        }
        guard hasCertificate else {
            return
        }
        let version = certificateVersion
        validity = .checking
        let answer = await Self.askApple()
        guard version == certificateVersion else {
            return
        }
        if let date = answer.expiresAt {
            expiresAt = date
            LCNotificationManager.shared.noteCertificateExpiry(date)
        }
        if let team = answer.teamID, !team.isEmpty {
            teamID = team
        }
        switch answer.status {
        case 0:
            validity = .valid
        case 1:
            validity = .revoked
        default:
            validity = .unavailable(answer.error?.localizedDescription ?? "lc.common.unknown".loc)
        }
    }

    /// Stores a .p12 of the person's own in place of the current
    /// certificate, once it opens with the password, as long as it
    /// belongs to the team that signed this app (or that team can't be
    /// told), the way a certificate link is checked. Throws the error to
    /// show when it doesn't open or belongs to another team.
    func importCertificate(_ data: Data, password: String) async throws {
        guard let team = await LCCertificateImport.teamID(of: data, password: password) else {
            throw "lc.settings.invalidCertError".loc
        }
        // Apps signed with another team's certificate wouldn't open.
        if let ownTeam = LCSharedUtils.teamIdentifier(), ownTeam != team {
            throw "nc.certificateImport.otherTeam %@ %@".localizeWithFormat(team, ownTeam)
        }
        LCCertificateImport.store(data, password: password)
        certificateChanged()
    }

    /// Forgets the certificate, so apps can't be signed until there is one
    /// again.
    func removeCertificate() {
        defaults.removeObject(forKey: LCCertificateImport.certificateDataKey)
        defaults.removeObject(forKey: LCCertificateImport.certificatePasswordKey)
        defaults.removeObject(forKey: LCCertificateImport.certificateDateKey)
        JITLessCheck.lastCheckPassed = false
        certificateChanged()
    }

    /// Starts over with whatever certificate is stored now: nothing is
    /// known about it from Apple yet. Pages call it when a certificate was
    /// stored elsewhere.
    func certificateChanged() {
        teamTask?.cancel()
        validity = .unknown
        teamID = nil
        expiresAt = nil
        certificateVersion += 1
        reload()
    }

    /// Reads which team the stored certificate belongs to, which takes
    /// opening the .p12, away from the main thread.
    private func readCertificateTeam() {
        guard let data = LCUtils.certificateData(),
              let password = LCSharedUtils.certificatePassword() else {
            return
        }
        let version = certificateVersion
        teamTask?.cancel()
        teamTask = Task { [weak self] in
            let team = await Task.detached(priority: .utility) {
                LCUtils.getCertTeamId(withKeyData: data, password: password)
            }.value
            guard let self, !Task.isCancelled, version == self.certificateVersion else {
                return
            }
            self.teamID = team
        }
    }

    /// Asks Apple about the stored certificate, through
    /// `LCUtils.validateCertificate` (Security.framework). Status 0 means
    /// good and 1 revoked; anything else comes with the error.
    private static func askApple() async -> (status: Int32, expiresAt: Date?, teamID: String?, error: (any Error)?) {
        await withCheckedContinuation { continuation in
            LCUtils.validateCertificate { status, expiresAt, teamID, error in
                continuation.resume(returning: (status, expiresAt, teamID, error))
            }
        }
    }
}
