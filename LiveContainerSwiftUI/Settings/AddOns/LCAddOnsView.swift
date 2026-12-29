//
//  LCAddOnsView.swift
//  LiveContainerSwiftUI
//
//  Settings > Add-Ons, below Multitasking: the add-on management page
//  official LiveContainer keeps in its settings, in Ncontainer's
//  settings dress, in official's own order -- the master switch,
//  the built-in add-ons, then the external ones. The one built-in
//  add-on is App Sources itself, under its own switch: off, its
//  icon leaves the Home Screen and the dock at once and the
//  feature itself stops -- no source refresh, no update check,
//  no source download, no source-update notification, and its
//  switch in Settings > Notifications goes with it -- as
//  official's source manager, a separate add-on, is simply not
//  loaded while off; on again, the icon returns where it stood
//  and the feature resumes (HomeScreenModel and the source
//  store follow the same key). The master switch over them all
//  does the same to App Sources at once: off, the whole
//  feature stops exactly as its own switch off stops it, and
//  its own switch is left as it stood for the master's return.
//  Each source's own switch is not
//  here: managing sources
//  belongs to the Sources page, whose + opens Manage Sources, as
//  it always has. The external add-ons are the ones already
//  synced underneath (LCAddOn): a dylib or framework in
//  Tweaks/UIAddOns, loaded into Ncontainer itself at launch and
//  registering through LCUITweakHelper, a `.disabled` suffix
//  turning one off, each with its switch, its own settings page
//  where it registered one, and swipe/context-menu delete, under
//  the master switch LCBootstrap reads at launch. Below them,
//  where any add-on registered a whole page
//  (`registerAddOnPageWithID`), the pages themselves: icon,
//  title, the add-on each belongs to and whether it is on,
//  and a switch for the page's desktop icon alone, hiding it
//  through the same layout reconcile a switch-off takes and
//  returning it to its remembered place. Importing is
//  the tweaks page's own path: the file moves into UIAddOns, its
//  rpath is patched and it is signed now, because an add-on
//  loaded into Ncontainer itself is not signed again before it
//  loads.
//

import SwiftUI
import UniformTypeIdentifiers

struct LCAddOnsView: View {
    @Environment(\.scenePhase) private var scenePhase

    /// The master switch, the same key and default LCBootstrap and
    /// the Settings.bundle switch read: off, no external add-on
    /// loads at the next launch and the built-in App Sources
    /// feature stops at once, whatever each one's own switch
    /// says. The rows below stay usable while it is off, so the
    /// set can be put in order before it is turned back on.
    @AppStorage(NCSourceStore.masterSettingKey) private var enabled = true

    /// The built-in App Sources add-on's switch, the same key the
    /// Home Screen and the source feature itself follow: off, the
    /// Sources icon is gone from the desktop and the dock in the
    /// same breath and nothing source-shaped runs, with no
    /// restart either way.
    @AppStorage(NCSourceStore.builtInSettingKey) private var sourcesEnabled = true
    // Sources belong to the primary container, as the Settings
    // root's source row is gated the same way: a secondary
    // container has no Sources icon, and no built-in section here
    // either.
    @ObservedObject private var dataModel = DataManager.shared.model

    @State private var addOns: [LCAddOn] = []
    /// The whole pages AddOns registered (`registerAddOnPageWithID`),
    /// in registration order, and which of their icons the user
    /// hid here: the section below stands only where a page is
    /// registered, and its switch is the icon's alone -- the
    /// AddOn's own switch above still says whether it runs.
    @State private var pages: [LCUIAddOnPage] = []
    @State private var hiddenPageIDs: Set<String> = []
    @State private var errorMessage: String?
    @State private var choosingAddOn = false
    @State private var isImporting = false
    @State private var addOnPendingDeletion: LCAddOn?

    var body: some View {
        List {
            Section {
                Toggle("nc.addOns.enable".loc, isOn: $enabled)
            } footer: {
                Text("nc.addOns.restart".loc)
            }

            if dataModel.multiLCStatus != 2 {
                Section {
                    HStack(spacing: 12) {
                        HomeSourcesArtwork(size: 29, cornerRadius: 7)
                        Text("nc.sources.title".loc)
                        Spacer()
                        Toggle("", isOn: $sourcesEnabled)
                            .labelsHidden()
                            .accessibilityLabel("nc.sources.title".loc)
                    }
                } header: {
                    Text("nc.addOns.builtIn".loc)
                } footer: {
                    Text("nc.addOns.builtInFooter".loc)
                }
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
                Text("nc.addOns.external".loc + " (\(addOns.count))")
            } footer: {
                Text("nc.addOns.importFooter".loc)
            }

            if !pages.isEmpty {
                Section {
                    ForEach(pages, id: \.pageID) { page in
                        pageRow(page)
                    }
                } header: {
                    Text("nc.addOns.pages".loc + " (\(pages.count))")
                } footer: {
                    Text("nc.addOns.pagesFooter".loc)
                }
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
                        // The normal toolbar color, not the brand
                        // tint the root view hands every button.
                        Label("nc.addOns.import".loc, systemImage: "plus")
                            .foregroundStyle(.primary)
                    }
                    .tint(.primary)
                }
            }
        }
        .betterFileImporter(isPresented: $choosingAddOn, types: [.dylib, .lcFramework], multiple: true, callback: { fileUrls in
            Task { await importAddOns(fileUrls) }
        }, onDismiss: {
            choosingAddOn = false
        })
        .onChange(of: enabled) {
            // The master switch over every AddOn page at once.
            LCAddOnPages.postEnabledStateDidChange()
        }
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
        pages = LCUITweakHelper.addOnPages()
        hiddenPageIDs = Set(pages.map(\.pageID).filter { !LCAddOnPages.isIconShown(id: $0) })
    }

    /// One registered whole page: its icon and title as the
    /// desktop has them, the AddOn it belongs to and whether
    /// that AddOn is on, and the switch for its desktop icon
    /// alone. Flipping it answers in the same breath through
    /// the same post a switch above takes, so the desktop
    /// behind Settings takes the icon back (its place
    /// remembered) or returns it to that place at once; the
    /// page itself stays registered either way, and a page
    /// whose AddOn is off keeps its answer here for the
    /// AddOn's return.
    private func pageRow(_ page: LCUIAddOnPage) -> some View {
        let ownerEnabled = LCAddOnPages.isOwnerEnabled(page)
        return HStack(spacing: 12) {
            HomeAddOnArtwork(pageID: page.pageID, size: 29, cornerRadius: 7)
            VStack(alignment: .leading, spacing: 2) {
                Text(page.title)
                Text(ownerTitle(page) + " · "
                     + (ownerEnabled ? "nc.addOns.pageEnabled".loc
                                     : "nc.addOns.pageDisabled".loc))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .opacity(ownerEnabled ? 1 : 0.4)
            Spacer()
            Text("nc.addOns.showIcon".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
            Toggle("", isOn: Binding(
                get: { !hiddenPageIDs.contains(page.pageID) },
                set: { shown in
                    if shown {
                        hiddenPageIDs.remove(page.pageID)
                    } else {
                        hiddenPageIDs.insert(page.pageID)
                    }
                    LCAddOnPages.setIconShown(shown, id: page.pageID)
                }
            ))
            .labelsHidden()
            .accessibilityLabel("nc.addOns.showIcon".loc + " " + page.title)
        }
    }

    /// The AddOn a page belongs to, by the name its row above
    /// has where that row stands, else by the file or image
    /// the host read the registration from.
    private func ownerTitle(_ page: LCUIAddOnPage) -> String {
        if let addOn = addOns.first(where: { $0.identifier == page.ownerIdentifier }) {
            return addOn.title
        }
        for prefix in ["external.", "builtin."] where page.ownerIdentifier.hasPrefix(prefix) {
            return String(page.ownerIdentifier.dropFirst(prefix.count))
        }
        return page.ownerIdentifier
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
                if LCUITweakHelper.settingsPage(forAddOn: addOn.identifier) != nil {
                    ZStack {
                        NavigationLink(value: SettingsPage.addOnSettings(addOn.identifier)) {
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
                    // Its whole page's icon, card and kept
                    // screen answer in the same breath, as
                    // Sources' do at its switch.
                    LCAddOnPages.postEnabledStateDidChange()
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
        LCAddOnPages.postEnabledStateDidChange()
    }
}

/// An add-on's own settings page, built by the add-on when opened,
/// as official's management page presents it.
struct LCAddOnSettingsPage: UIViewControllerRepresentable {
    let builder: LCUISettingsPageBuilder

    func makeUIViewController(context: Context) -> UIViewController {
        builder()
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}
