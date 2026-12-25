//
//  CertificateSource.swift
//  LiveContainerSwiftUI
//

import Foundation

/// How a certificate reached the app.
enum CertificateSource: Equatable {
    /// A `certificate?cert=&password=` link, which any app can open.
    case link
    /// A .p12 (or .pfx) file opened with the app, once its password was
    /// typed.
    case file
}
