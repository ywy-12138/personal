//
//  NCSourceManagementView.swift
//  LiveContainerSwiftUI
//
//  Settings > Source Management. Mirrors LiveContainer's section: the
//  downloads library switch and the keep-downloaded-packages switch that
//  depends on it. Source catalogs themselves are managed from the Sources
//  Home Screen page.
//

import SwiftUI

struct NCSourceManagementView: View {
    // Same keys and defaults as LiveContainer's settings, so the future
    // downloads library and any imported preferences behave identically.
    @AppStorage("LCDownloadsPageEnabled") private var downloadsPageEnabled = true
    @AppStorage("LCSaveDownloadedPackages") private var saveDownloadedPackages = true
    // The source list's card colors, on as LiveContainer ships
    // them (NCSourceDynamicColor: each card's own icon color,
    // taken once from the icon the row loads anyway and cached,
    // so the switch is looks only, not power).
    @AppStorage(NCSourceDynamicColors.defaultsKey) private var dynamicColors = true

    var body: some View {
        List {
            Section {
                Toggle(isOn: $downloadsPageEnabled) {
                    Text("lc.settings.enableDownloadsPage".loc)
                }
                .onChange(of: downloadsPageEnabled) { enabled in
                    // Turning the downloads page off turns package keeping off
                    // with it, exactly as LiveContainer does.
                    if !enabled {
                        saveDownloadedPackages = false
                    }
                }

                Toggle(isOn: $saveDownloadedPackages) {
                    Text("lc.settings.savePackages".loc)
                }
                .disabled(!downloadsPageEnabled)
            } header: {
                Text("lc.settings.sourceManagement".loc)
            } footer: {
                Text("nc.settings.sourceManagementFooter".loc)
            }

            // Under the downloads switches, in a section of its
            // own: it is how the list looks, nothing to do with
            // the downloads page or the packages kept for it, and
            // the footer above belongs to those two.
            Section {
                Toggle(isOn: $dynamicColors) {
                    Text("lc.settings.dynamicColors".loc)
                }
            }
        }
        .navigationTitle("lc.settings.sourceManagement".loc)
        .navigationBarTitleDisplayMode(.inline)
    }
}
