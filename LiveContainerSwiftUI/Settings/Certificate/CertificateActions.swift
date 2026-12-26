//
//  CertificateActions.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The ways to get a certificate: importing one by hand, importing from
/// AltStore or SideStore, and removing the one stored.
struct CertificateActions: View {
    @Environment(CertificateState.self) private var certificate

    var body: some View {
        Section {
            if certificate.hasCertificate {
                RemoveCertificateButton()
            } else {
                ImportCertificateButton(title: "lc.settings.importCertificate".loc)
            }

            // Import from an installed AltStore/SideStore, below the manual
            // .p12 entry. It renders nothing when neither store is present.
            NCStoreCertificateButton()
        } footer: {
            Text(footer)
        }
    }

    private var footer: String {
        certificate.hasCertificate
            ? "nc.settings.certificate.actionsFooterImported".loc
            : "nc.settings.certificate.actionsFooterNone".loc
    }
}
