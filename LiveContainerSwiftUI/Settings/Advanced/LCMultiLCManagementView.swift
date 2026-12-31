//
//  LCMultiLCManagementView.swift
//  LiveContainerSwiftUI
//
//  Install another Ncontainer (Ncontainer2/Ncontainer3) and choose the launch priority
//  between the ones installed. This is the share-to-SideStore path: the app
//  bundle is repacked under the new name and handed to the system share
//  sheet, where SideStore/AltStore signs and installs it. The one-tap
//  "built-in SideStore" path from the upstream fork is intentionally not
//  ported — it runs a whole guest store app and is tied to the download
//  stack this build does not carry.
//

import SwiftUI
import UIKit

/// One installed Ncontainer scheme in the launch-priority list.
private struct LaunchPriorityLC: Identifiable, Hashable {
    let scheme: String
    let displayName: String

    var id: String { scheme }
}

private let multiLCLaunchPriorityKey = "LCMultiLaunchPriority"

private let knownNcontainers = [
    LaunchPriorityLC(scheme: "ncontainer", displayName: "Ncontainer"),
    LaunchPriorityLC(scheme: "ncontainer2", displayName: "Ncontainer2"),
    LaunchPriorityLC(scheme: "ncontainer3", displayName: "Ncontainer3"),
]

struct LCMultiLCManagementView: View {
    @AppStorage("LCMultiAllowGameCategory") private var useGameCategory = false
    @AppStorage("LCMultiAllowGameMode") private var allowGameMode = false

    @State private var launchPriorityItems: [LaunchPriorityLC] = []
    /// Which of the known containers are installed, as last
    /// reloaded: the install rows asked `canOpenURL` of the
    /// system again on every render.
    @State private var installedSchemes: Set<String> = []

    /// The name waiting for the install confirmation.
    @State private var pendingName: String?
    @State private var isPacking = false
    @State private var shareURL: URL?

    @State private var showError = false
    @State private var errorInfo = ""

    @Environment(\.scenePhase) private var scenePhase

    private var storeName: String {
        let groupID = LCSharedUtils.appGroupID() ?? ""
        if groupID.contains("SideStore") { return "SideStore" }
        if groupID.contains("AltStore") { return "AltStore" }
        return "SideStore / AltStore"
    }

    var body: some View {
        List {
            Section {
                installRow("Ncontainer2")
                installRow("Ncontainer3")
            } header: {
                Text("lc.settings.multiLCInstall".loc)
            } footer: {
                Text("lc.settings.multiLCInstallAlertDesc %@".localizeWithFormat(storeName))
            }

            Section {
                ForEach(launchPriorityItems) { item in
                    Text(item.displayName)
                }
                .onMove(perform: move)
            } header: {
                Text("lc.settings.multiLCLaunchPriority".loc)
            } footer: {
                Text("lc.settings.multiLCLaunchPriorityDesc".loc)
            }
            .environment(\.editMode, .constant(.active))

            Section {
                Toggle("lc.settings.multiLCInstall.useGameCategory".loc, isOn: $useGameCategory)
                Toggle("lc.settings.multiLCInstall.allowGameMode".loc, isOn: $allowGameMode)
            } header: {
                Text("lc.common.miscellaneous".loc)
            } footer: {
                Text("lc.settings.multiLCDesc".loc)
            }
        }
        .navigationTitle("lc.settings.multiLC".loc)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear(perform: reloadPriority)
        .onChange(of: scenePhase) { phase in
            if phase == .active { reloadPriority() }
        }
        .alert("lc.settings.multiLCInstall".loc,
               isPresented: Binding(get: { pendingName != nil },
                                    set: { if !$0 { pendingName = nil } })) {
            Button("lc.common.continue".loc) {
                let name = pendingName
                pendingName = nil
                if let name { Task { await packAndShare(name) } }
            }
            Button("lc.common.cancel".loc, role: .cancel) { pendingName = nil }
        } message: {
            Text("lc.settings.multiLCInstallAlertDesc %@".localizeWithFormat(storeName))
        }
        .alert("lc.common.error".loc, isPresented: $showError) {
            Button("lc.common.ok".loc, role: .cancel) {}
        } message: {
            Text(errorInfo)
        }
        .sheet(isPresented: Binding(get: { shareURL != nil },
                                    set: { if !$0 { shareURL = nil } })) {
            if let shareURL {
                ActivityViewController(activityItems: [shareURL])
            }
        }
        .overlay {
            if isPacking {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("lc.settings.multiLC.packing".loc)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(20)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color(uiColor: .systemBackground))
                    )
                }
            }
        }
    }

    private func installRow(_ name: String) -> some View {
        let detected = installedSchemes.contains(name.lowercased())
        return Button {
            askToInstall(name)
        } label: {
            HStack {
                Text(name)
                    .foregroundStyle(.primary)
                Spacer()
                if detected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: "xmark.circle")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Actions

    private func askToInstall(_ name: String) {
        guard LCSharedUtils.hasAppGroup() else {
            errorInfo = "lc.settings.unsupportedInstallMethod".loc
            showError = true
            return
        }
        pendingName = name
    }

    private func packAndShare(_ name: String) async {
        isPacking = true
        defer { isPacking = false }

        var extraInfo: [String: Any] = [:]
        if useGameCategory {
            extraInfo["LSApplicationCategoryType"] = "public.app-category.games"
        }
        if allowGameMode {
            extraInfo["GCSupportsGameMode"] = true
            extraInfo["LSSupportsGameMode"] = true
        }

        do {
            let url = try await Task.detached(priority: .userInitiated) {
                try LCUtils.archiveIPA(withBundleName: name,
                                       includingExtraInfoDict: extraInfo)
            }.value
            shareURL = url
        } catch {
            errorInfo = error.localizedDescription
            showError = true
        }
    }

    // MARK: Launch priority

    private func isInstalled(scheme: String) -> Bool {
        if scheme == LCSharedUtils.hostAppUrlScheme().lowercased() { return true }
        guard let url = URL(string: "\(scheme)://") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    private func reloadPriority() {
        let installed = knownNcontainers.filter { isInstalled(scheme: $0.scheme) }
        let byScheme = Dictionary(uniqueKeysWithValues: installed.map { ($0.scheme, $0) })
        let installedSchemes = Set(installed.map(\.scheme))
        if installedSchemes != self.installedSchemes {
            self.installedSchemes = installedSchemes
        }
        let saved = LCUtils.appGroupUserDefault.array(forKey: multiLCLaunchPriorityKey) as? [String] ?? []

        var ordered: [LaunchPriorityLC] = []
        for raw in saved {
            let scheme = raw.lowercased()
            if installedSchemes.contains(scheme), !ordered.contains(where: { $0.scheme == scheme }),
               let item = byScheme[scheme] {
                ordered.append(item)
            }
        }
        for item in installed where !ordered.contains(item) {
            ordered.append(item)
        }
        if ordered != launchPriorityItems {
            launchPriorityItems = ordered
        }
        savePriority()
    }

    private func move(from source: IndexSet, to destination: Int) {
        launchPriorityItems.move(fromOffsets: source, toOffset: destination)
        savePriority()
    }

    private func savePriority() {
        // Only where changed: this runs on every appearance
        // and every return to active, and the app-group write
        // wakes every reader of the shared defaults.
        let schemes = launchPriorityItems.map(\.scheme)
        let saved = LCUtils.appGroupUserDefault.array(forKey: multiLCLaunchPriorityKey) as? [String]
        guard saved != schemes else {
            return
        }
        LCUtils.appGroupUserDefault.set(schemes,
                                        forKey: multiLCLaunchPriorityKey)
    }
}

/// The system share sheet for the packed IPA.
private struct ActivityViewController: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
