//
//  LCAddOnsView.swift
//  LiveContainerSwiftUI
//
//  Settings > Add-Ons, below Advanced: the add-on management page
//  official LiveContainer keeps in its settings, in Ncontainer's
//  settings dress. The add-ons themselves are the external ones
//  already synced underneath (LCAddOn): a dylib or framework in
//  Tweaks/UIAddOns, loaded into Ncontainer itself at launch and
//  registering through LCUITweakHelper, a `.disabled` suffix turning
//  one off. The page opens with the app sources and each one's
//  switch, as official's add-ons page carries Sources among its
//  add-ons: the switches are NCSourceStore's own, the same ones
//  Manage Sources flips, so a source switched off here is off
//  everywhere at once and there is no second copy of the state.
//  Below them the installed add-ons, each with its switch, its
//  own settings page where it registered one, and
//  swipe/context-menu delete, under the master switch
//  LCBootstrap reads at launch. Importing is the tweaks
//  page's own path: the file moves into UIAddOns, its rpath is
//  patched and it is signed now, because an add-on loaded into
//  Ncontainer itself is not signed again before it loads.
//

import SwiftUI
import UniformTypeIdentifiers

struct LCAddOnsView: View {
    @Environment(\.scenePhase) private var scenePhase

    /// The master switch, the same key and default LCBootstrap and
    /// the Settings.bundle switch read: off, no add-on loads at the
    /// next launch, whatever each one's own switch says. The rows
    /// below stay usable while it is off, so the set can be put in
    /// order before it is turned back on.
    @AppStorage("LCAddOnsEnabled") private var enabled = true

    /// The catalogue whose switches head the page, shared with
    /// the Sources screen and Manage Sources.
    @State private var sourceStore = NCSourceStore.shared
    @State private var showingManageSources = false
    // Source catalogs belong to the primary container, as the
    // Settings root's source row is gated the same way: a
    // secondary container has no sources section here either.
    @ObservedObject private var dataModel = DataManager.shared.model

    @State private var addOns: [LCAddOn] = []
    @State private var errorMessage: String?
    @State private var choosingAddOn = false
    @State private var isImporting = false
    @State private var addOnPendingDeletion: LCAddOn?

    var body: some View {
        List {
            if dataModel.multiLCStatus != 2 {
                Section {
                    if sourceStore.entries.isEmpty {
                        Text("lc.sources.empty".loc)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(sourceStore.entries) { entry in
                            NCSourceToggleRow(entry: entry, store: sourceStore)
                        }
                    }
                    Button {
                        showingManageSources = true
                    } label: {
                        Label("nc.sources.manage.title".loc, systemImage: "slider.horizontal.3")
                    }
                } header: {
                    Text("nc.sources.manage.current".loc + " (\(sourceStore.entries.count))")
                } footer: {
                    Text("nc.addOns.sourcesFooter".loc)
                }
            }

            Section {
                Toggle("nc.addOns.enable".loc, isOn: $enabled)
            } footer: {
                Text("nc.addOns.restart".loc)
            }

            Section {
                if addOns.isEmpty {
                    Text("nc.addOns.empty".loc)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(addOns, id: \.fileURL) { addOn in
                        addOnRow(addOn)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    addOnPendingDeletion = addOn
                                } label: {
                                    Label("lc.common.delete".loc, systemImage: "trash")
                                }
                                // The brand tint can otherwise paint the
                                // destructive action blue; force the
                                // native delete red, as Manage Sources
                                // does.
                                .tint(.red)
                            }
                            .contextMenu {
                                Button(role: .destructive) {
                                    addOnPendingDeletion = addOn
                                } label: {
                                    Label("lc.common.delete".loc, systemImage: "trash")
                                }
                            }
                    }
                }
            } header: {
                Text("nc.addOns.installed".loc + " (\(addOns.count))")
            } footer: {
                Text("nc.addOns.importFooter".loc)
            }

            Section {
                Button {
                    choosingAddOn = true
                } label: {
                    if isImporting {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                    } else {
                        Label("nc.addOns.import".loc, systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                }
                .disabled(isImporting)
            }
        }
        .navigationTitle("nc.addOns.title".loc)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if isImporting {
                    ProgressView()
                } else {
                    Button {
                        choosingAddOn = true
                    } label: {
                        Label("nc.addOns.import".loc, systemImage: "plus")
                    }
                }
            }
        }
        .sheet(isPresented: $showingManageSources) {
            NCSourceManageView()
        }
        .betterFileImporter(isPresented: $choosingAddOn, types: [.dylib, .lcFramework], multiple: true, callback: { fileUrls in
            Task { await importAddOns(fileUrls) }
        }, onDismiss: {
            choosingAddOn = false
        })
        .onAppear(perform: reload)
        .onChange(of: scenePhase) { _, phase in
            // An add-on dropped into UIAddOns from Files while this
            // page stood open shows on the return, as official's
            // page reloads.
            if phase == .active { reload() }
        }
        .alert("lc.common.error".loc, isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("lc.common.ok".loc, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .confirmationDialog(
            "nc.addOns.deleteTitle %@".localizeWithFormat(addOnPendingDeletion?.title ?? ""),
            isPresented: Binding(
                get: { addOnPendingDeletion != nil },
                set: { if !$0 { addOnPendingDeletion = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("lc.common.delete".loc, role: .destructive) {
                if let addOnPendingDeletion {
                    delete(addOnPendingDeletion)
                }
                addOnPendingDeletion = nil
            }
            Button("lc.common.cancel".loc, role: .cancel) {
                addOnPendingDeletion = nil
            }
        } message: {
            Text("nc.addOns.deleteMessage".loc)
        }
    }

    private func reload() {
        do {
            addOns = try LCAddOn.externalAddOns()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// One add-on: its signature mark and name as the tweaks page
    /// rows have them, a chevron into its own settings page where
    /// it registered one, and its switch. The link is hidden behind
    /// the name, as a tweak folder's row hides its own, so flipping
    /// the switch never pushes the page.
    private func addOnRow(_ addOn: LCAddOn) -> some View {
        HStack(spacing: 8) {
            NCTweakSignatureMark(fileURL: addOn.fileURL,
                                 isFramework: addOn.name.hasSuffix(".framework"))
            Group {
                if let builder = LCUITweakHelper.settingsPage(forAddOn: addOn.identifier) {
                    ZStack {
                        NavigationLink {
                            LCAddOnSettingsPage(builder: builder)
                                .ignoresSafeArea(.container)
                        } label: {
                            EmptyView()
                        }
                        .opacity(0)
                        HStack {
                            Text(addOn.title)
                            Spacer()
                            Image(systemName: "chevron.forward")
                                .font(.footnote.weight(.semibold))
                                .foregroundColor(.secondary)
                        }
                    }
                } else {
                    Text(addOn.title)
                    Spacer()
                }
            }
            .opacity(addOn.isEnabled ? 1 : 0.4)
            Toggle("", isOn: Binding(
                get: { addOn.isEnabled },
                set: { value in
                    do {
                        try addOn.setEnabled(value)
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                    reload()
                }
            ))
            .labelsHidden()
        }
    }

    /// Imports each picked file the tweaks page's way (see the file
    /// header), one failing file neither stopping the rest nor
    /// hiding: the first error is the one shown. The list reloads
    /// whatever landed, signed or not — an unsigned add-on still
    /// shows, with its red mark, rather than vanishing.
    private func importAddOns(_ urls: [URL]) async {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        defer {
            isImporting = false
            reload()
        }
        var firstError: String?
        for url in urls {
            do {
                let destination = try LCAddOn.importAddOn(from: url)
                LCParseMachO((destination.path as NSString).utf8String, false) { path, header, _, _, _ in
                    LCPatchAddRPath(path, header)
                }
                try await LCUtils.signTweaks(tweakFolderUrl: destination, force: true)
            } catch {
                if firstError == nil {
                    firstError = error.localizedDescription
                }
            }
        }
        if let firstError {
            errorMessage = firstError
        }
    }

    private func delete(_ addOn: LCAddOn) {
        do {
            try addOn.delete()
        } catch {
            errorMessage = error.localizedDescription
        }
        reload()
    }
}

/// An add-on's own settings page, built by the add-on when opened,
/// as official's management page presents it.
private struct LCAddOnSettingsPage: UIViewControllerRepresentable {
    let builder: LCUISettingsPageBuilder

    func makeUIViewController(context: Context) -> UIViewController {
        builder()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
