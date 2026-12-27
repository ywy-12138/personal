//
//  HomeRouter+Certificates.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// What happens to a certificate sent to the app: one sent as a
/// certificate link, or a .p12 file opened with the app. A file's password
/// is asked for, then the person is asked whether the app should sign apps
/// with it, and once it's stored, it's checked the way the JIT-less check
/// checks it. A certificate of another team than the one that signed this
/// app is turned down, since the apps it signed wouldn't open.
/// CertificateImportPresentation shows the questions; what goes wrong
/// shows through `launchProblem`.
extension HomeRouter {
    /// Asks whether to use the certificate a link sent, once it has been opened with its password.
    func review(_ certificate: CertificateLink) async {
        guard acceptsCertificates() else {
            return
        }
        guard let teamID = await LCCertificateImport.teamID(of: certificate.certificateData, password: certificate.password) else {
            launchProblem = "lc.settings.invalidCertError".loc
            return
        }
        askToUse(certificate, teamID: teamID, source: .link)
    }

    /// Reads a .p12 file the app was asked to open, then asks for its
    /// password. A copy iOS left in the Inbox is deleted once read, so the
    /// private key doesn't stay behind there.
    func openCertificateFile(_ url: URL) {
        guard acceptsCertificates() else {
            return
        }
        let isAccessing = url.startAccessingSecurityScopedResource()
        defer {
            if isAccessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let data = try Data(contentsOf: url)
            let inbox = URL.documentsDirectory.appendingPathComponent("Inbox")
            if url.deletingLastPathComponent().standardizedFileURL == inbox.standardizedFileURL {
                try? FileManager.default.removeItem(at: url)
            }
            lockedCertificate = LockedCertificate(data: data, isRetry: false)
        } catch {
            launchProblem = "nc.certificateImport.unreadable".loc
        }
    }

    /// Opens a .p12 file with the password typed for it and asks whether to
    /// use it, or asks for the password again when it doesn't open.
    func unlock(_ locked: LockedCertificate, password: String) async {
        let certificate = CertificateLink(certificateData: locked.data, password: password)
        guard let teamID = await LCCertificateImport.teamID(of: locked.data, password: password) else {
            lockedCertificate = LockedCertificate(data: locked.data, isRetry: true)
            return
        }
        askToUse(certificate, teamID: teamID, source: .file)
    }

    /// Stores the certificate the person said to use, then checks that it
    /// signs, and says it's ready or what went wrong.
    func use(_ offer: CertificateOffer) async {
        let certificate = offer.certificate
        LCCertificateImport.store(certificate.certificateData, password: certificate.password)
        let (passed, error) = await JITLessCheck.validateJITLessSetup()
        JITLessCheck.lastCheckPassed = passed
        guard passed else {
            var reason = "lc.jitlessSetup.error.testLibLoadFailed".loc
            if let error {
                reason += "\n" + error.localizedDescription.loc
            }
            launchProblem = reason
            return
        }
        storedCertificateTeam = offer.teamID
    }

    /// Keeps the certificate the app has, as the person chose, and closes
    /// the question.
    func decline(_ offer: CertificateOffer) {
        if certificateOffer == offer {
            certificateOffer = nil
        }
    }

    /// Whether this copy takes certificates. A second copy signs with the
    /// first one's certificate, so it says where to import instead.
    private func acceptsCertificates() -> Bool {
        guard sharedModel.multiLCStatus != 2 else {
            launchProblem = "nc.certificateImport.secondary".loc
            return false
        }
        return true
    }

    /// Asks whether to use an opened certificate, when it belongs to
    /// the team that signed this app, or to a team that can't be told. A
    /// question still open about another certificate is answered as
    /// declined, since only one shows at a time.
    func askToUse(_ certificate: CertificateLink, teamID: String, source: CertificateSource) {
        if let ownTeamID = LCSharedUtils.teamIdentifier(), ownTeamID != teamID {
            launchProblem = "nc.certificateImport.otherTeam %@ %@".localizeWithFormat(teamID, ownTeamID)
            return
        }
        if let openOffer = certificateOffer {
            decline(openOffer)
        }
        certificateOffer = CertificateOffer(
            certificate: certificate,
            teamID: teamID,
            replacesCurrent: LCSharedUtils.certificatePassword() != nil,
            source: source
        )
    }
}
