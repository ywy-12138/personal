//
//  CertificateFooter.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The note under the certificate: where it came from, then, when Apple
/// couldn't be asked about it, why.
struct CertificateFooter: View {
    @Environment(CertificateState.self) private var certificate

    var body: some View {
        VStack(alignment: .leading, spacing: SettingsDesign.headerSpacing) {
            Text(note)

            if case .unavailable(let reason) = certificate.validity {
                Text("nc.settings.certificate.couldNotCheckReason %@".localizeWithFormat(reason))
            }
        }
    }

    private var note: String {
        certificate.hasCertificate
            ? "nc.settings.certificate.footerImported".loc
            : "lc.settings.jitLessCertificateDesc".loc
    }
}
