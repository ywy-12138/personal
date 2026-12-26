//
//  CertificateOffer.swift
//  LiveContainerSwiftUI
//

import Foundation

/// A certificate sent to Ncontainer that ZSign opened with its password and
/// that belongs to Ncontainer's own team, while the person is asked whether
/// Ncontainer should sign apps with it.
struct CertificateOffer: Equatable {
    let certificate: CertificateLink
    /// The team the certificate belongs to.
    let teamID: String
    /// Whether Ncontainer already has a certificate, which this one replaces.
    let replacesCurrent: Bool
    /// How the certificate reached Ncontainer.
    let source: CertificateSource
}
