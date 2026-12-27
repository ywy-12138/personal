//
//  LCCertificateImport.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Stores a .p12 as the certificate apps are signed with, writing what
/// importing one by hand always wrote. Settings' Import Certificate, a
/// certificate link, a .p12 opened with the app and the AltStore/SideStore
/// import all store it here.
enum LCCertificateImport {
    // The keys in the shared defaults, which signing reads.
    static let certificateDataKey = "LCCertificateData"
    static let certificatePasswordKey = "LCCertificatePassword"
    static let certificateDateKey = "LCCertificateUpdateDate"

    /// The team a .p12 belongs to, once the signer opens it with the password, or
    /// nil when it doesn't open.
    static func teamID(of data: Data, password: String) async -> String? {
        // The signer opens the .p12 on the calling thread, so it runs away from
        // the main one.
        await Task.detached(priority: .userInitiated) {
            LCUtils.getCertTeamId(withKeyData: data, password: password)
        }.value
    }

    /// Stores a .p12 that the signer opened with the password, in place of the
    /// current certificate. Nothing is known yet about whether it signs:
    /// the JIT-less check tells.
    @MainActor
    static func store(_ data: Data, password: String) {
        let defaults = LCUtils.appGroupUserDefault
        defaults.set(data, forKey: certificateDataKey)
        defaults.set(password, forKey: certificatePasswordKey)
        defaults.set(Date.now, forKey: certificateDateKey)
        JITLessCheck.lastCheckPassed = nil
    }
}
