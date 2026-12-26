//
//  CertificateSection.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The certificate apps are signed with: what Apple says about it, its team
/// and when it expires. The note under it says where it came from.
struct CertificateSection: View {
    @Environment(CertificateState.self) private var certificate

    var body: some View {
        Section {
            LabeledContent("nc.settings.certificate.status".loc) {
                CertificateValidityLabel(validity: certificate.validity)
            }

            if let teamID = certificate.teamID {
                LabeledContent("lc.jitlessDiag.teamId".loc, value: teamID)
            }

            if let expiresAt = certificate.expiresAt {
                LabeledContent("nc.settings.certificate.expires".loc) {
                    Text(expiresAt, format: .dateTime.day().month().year())
                        .foregroundStyle(certificate.isExpired ? Color.red : Color.secondary)
                }
            }
        } header: {
            Text("nc.settings.certificate.certificate".loc)
        } footer: {
            CertificateFooter()
        }
    }
}
