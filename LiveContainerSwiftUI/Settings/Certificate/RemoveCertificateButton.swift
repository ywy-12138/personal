//
//  RemoveCertificateButton.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Removes the stored certificate, after asking, so apps stop being signed
/// apps until it has one again.
struct RemoveCertificateButton: View {
    @Environment(CertificateState.self) private var certificate
    @State private var isConfirming = false

    var body: some View {
        Button("lc.settings.removeCertificate".loc, role: .destructive, action: confirm)
            .confirmationDialog("nc.settings.certificate.removeTitle".loc, isPresented: $isConfirming, titleVisibility: .visible) {
                Button("lc.common.remove".loc, role: .destructive, action: remove)
            } message: {
                Text("nc.settings.certificate.removeMessage".loc)
            }
    }

    private func confirm() {
        isConfirming = true
    }

    private func remove() {
        certificate.removeCertificate()
    }
}
