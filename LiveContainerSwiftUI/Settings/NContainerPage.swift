//
//  NContainerPage.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The page behind the NContainer card at the top of Settings: the mark,
/// the certificate NContainer signs its apps with (what Apple says about
/// it, its team and when it expires), the ways to put a certificate in or
/// take it out, and the JIT-less diagnostics.
struct NContainerPage: View {
    @Environment(CertificateState.self) private var certificate

    var body: some View {
        List {
            Section {
                NContainerPageHeader()
            }
            .listRowBackground(Color.clear)

            if certificate.hasCertificate {
                CertificateSection()
            }

            if certificate.isSecondary {
                Section {
                    Text("lc.settings.multiLCIsSecond".loc)
                        .foregroundStyle(.secondary)
                }
            } else {
                CertificateActions()
            }

            // JIT-less signing/diagnostics are a primary-container concern;
            // a secondary copy only reports that it is one.
            if !certificate.isSecondary {
                Section {
                    NavigationLink {
                        LCJITLessDiagnoseView()
                    } label: {
                        Label("lc.settings.jitlessDiagnose".loc, systemImage: "stethoscope")
                    }
                } header: {
                    Text("nc.settings.diagnostics".loc)
                }
            }
        }
        .listSectionSpacing(.compact)
        .navigationTitle("nc.settings.title".loc)
        .navigationBarTitleDisplayMode(.inline)
        .sensoryFeedback(.success, trigger: certificate.certificateVersion)
        .onAppear(perform: certificate.reload)
        .task(id: certificate.certificateVersion) {
            await certificate.checkCertificateIfNeeded()
        }
    }
}

/// The top of the NContainer page, like the Apple Account page's but smaller:
/// the same N mark as the card on the list, then the name and a line on what
/// the page holds.
private struct NContainerPageHeader: View {
    var body: some View {
        VStack(spacing: SettingsDesign.headerSpacing) {
            NContainerMark(size: SettingsDesign.headerMarkSize)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            VStack(spacing: SettingsDesign.subtitleSpacing) {
                Text("nc.settings.title".loc)
                    .font(.title2)
                    .bold()

                Text("nc.settings.detail".loc)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
