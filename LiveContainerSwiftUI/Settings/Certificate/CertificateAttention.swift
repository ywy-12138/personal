//
//  CertificateAttention.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Why apps can't be signed right now, which Settings shows as a row with a
/// red badge under the card at the top, the way the Settings app shows
/// "Finish Setting Up Your iPhone" under the Apple Account.
enum CertificateAttention: Equatable {
    /// No certificate is stored.
    case notSetUp
    /// The certificate has expired.
    case expired
    /// Apple revoked the certificate.
    case revoked

    /// The row's text.
    var title: String {
        switch self {
        case .notSetUp:
            "zc.settings.attention.notSetUp".loc
        case .expired:
            "zc.settings.attention.expired".loc
        case .revoked:
            "zc.settings.attention.revoked".loc
        }
    }
}
