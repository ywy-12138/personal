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
//  turning one off, each with its switch and swipe/context-menu
//  delete, under the master switch LCBootstrap reads at launch.
//  An add-on with something to show -- its own settings page, a
//  whole page it registered (`registerAddOnPageWithID`), or
//  both -- opens its detail page from its name: the host's own
//  rows for its pages and their desktop icons above, its
//  settings page filling the rest, or the settings page alone
//  full-screen where it registered no page, as official
//  presents it. Importing takes a dylib, a framework or a zip
//  holding them: every candidate is validated and its rpath
//  patched where it stands, then it moves into UIAddOns over
//  any add-on of the same name (the old one kept aside until
//  the new one is signed, and put back where anything fails)
//  and is signed now, because an add-on loaded into Ncontainer
//  itself is not signed again before it loads.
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
    /// Which add-ons registered a whole page, by identifier, so a
    /// row knows whether its name opens the detail page even
    /// where the add-on registered no settings page of its own.
    @State private var pageOwnerIDs: Set<String> = []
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
        .betterFileImporter(isPresented: $choosingAddOn, types: [.dylib, .lcFramework, .zip], multiple: true, callback: { fileUrls in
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
        pageOwnerIDs = Set(LCUITweakHelper.addOnPages().map(\.ownerIdentifier))
    }

    /// One add-on: its signature mark and name as the tweaks page
    /// rows have them, a chevron into its detail page where it
    /// has one to show -- a settings page of its own, a whole
    /// page registered under its name, or both -- and its switch.
    /// The link is hidden behind the name, as a tweak folder's
    /// row hides its own, so flipping the switch never pushes
    /// the page; an add-on with neither is a plain switch row.
    private func addOnRow(_ addOn: LCAddOn) -> some View {
        let hasDetail = pageOwnerIDs.contains(addOn.identifier)
            || LCUITweakHelper.settingsPage(forAddOn: addOn.identifier) != nil
        return HStack(spacing: 8) {
            NCTweakSignatureMark(fileURL: addOn.fileURL,
                                 isFramework: addOn.name.hasSuffix(".framework"))
            Group {
                if hasDetail {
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

    /// Imports each picked file (see the file header), one
    /// failing file neither stopping the rest nor hiding: the
    /// first error is the one shown. The list reloads whatever
    /// landed, signed or not — an unsigned add-on still shows,
    /// with its red mark, rather than vanishing.
    @MainActor
    private func importAddOns(_ urls: [URL]) async {
        guard !urls.isEmpty, !isImporting else { return }
        isImporting = true
        defer {
            isImporting = false
            reload()
            LCAddOnPages.postEnabledStateDidChange()
        }
        var firstError: String?
        var anyImported = false
        for url in urls {
            // Unpacking, validating, patching, installing and
            // signing run off the main thread; only the answer
            // comes back here.
            let failure = await Task.detached(priority: .userInitiated) { () -> String? in
                do {
                    try await LCAddOnImporter.importPicked(url)
                    return nil
                } catch {
                    return error.localizedDescription
                }
            }.value
            if failure == nil {
                anyImported = true
            }
            if firstError == nil {
                firstError = failure
            }
        }
        // The automatic-signing switch answers here and only
        // here (and at a module import): one pass over the
        // whole Tweaks tree, like pressing the Tweaks page
        // root sign button after importing. No launch pass,
        // no background scanning between imports.
        if anyImported {
            do {
                try await LCUtils.autoSignAfterImportIfEnabled(root: LCPath.tweakPath)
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

/// One add-on's detail page, behind its row: the host's rows
/// for the whole pages it registered, each with the switch for
/// its desktop icon alone, above the add-on's own settings
/// page filling what is left. Where it registered no page the
/// settings page stands full-screen alone, as official
/// presents it; where it has neither -- a restored path to an
/// add-on since deleted -- the list itself stands, as it did
/// before.
struct LCAddOnDetailView: View {
    let identifier: String

    private let pages: [LCUIAddOnPage]
    private let builder: LCUISettingsPageBuilder?
    /// Which of its pages' icons the user hid here, read as the
    /// page opens and kept in step by the switches below.
    @State private var hiddenPageIDs: Set<String>

    init(identifier: String) {
        self.identifier = identifier
        let pages = LCUITweakHelper.addOnPages()
            .filter { $0.ownerIdentifier == identifier }
        self.pages = pages
        self.builder = LCUITweakHelper.settingsPage(forAddOn: identifier)
        _hiddenPageIDs = State(initialValue: Set(
            pages.map(\.pageID).filter { !LCAddOnPages.isIconShown(id: $0) }))
    }

    /// The add-on's name, as its row has it: the identifier
    /// without the host's prefix.
    private var title: String {
        for prefix in ["external.", "builtin."] where identifier.hasPrefix(prefix) {
            return String(identifier.dropFirst(prefix.count))
        }
        return identifier
    }

    var body: some View {
        Group {
            if pages.isEmpty {
                if let builder {
                    LCAddOnSettingsPage(builder: builder)
                        .ignoresSafeArea(.container)
                } else {
                    LCAddOnsView()
                        .settingsPageMargins()
                }
            } else {
                VStack(spacing: 0) {
                    hostSection
                    if let builder {
                        LCAddOnSettingsPage(builder: builder)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The host's own card over the add-on's settings page: one
    /// row per whole page it registered, in registration order.
    private var hostSection: some View {
        VStack(spacing: 0) {
            ForEach(pages, id: \.pageID) { page in
                if page.pageID != pages.first?.pageID {
                    Divider()
                        .padding(.leading, 57)
                }
                pageIconRow(page)
            }
        }
        .background(Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, builder == nil ? 16 : 12)
    }

    /// One registered whole page: its icon and title as the
    /// desktop has them, and the switch for its desktop icon
    /// alone. Flipping it answers in the same breath through
    /// the same post the add-on's own switch takes, so the
    /// desktop behind Settings takes the icon back (its place
    /// remembered) or returns it to that place at once; the
    /// page itself stays registered either way, and a page
    /// whose add-on is off keeps its answer here for the
    /// add-on's return.
    private func pageIconRow(_ page: LCUIAddOnPage) -> some View {
        HStack(spacing: 12) {
            Group {
                HomeAddOnArtwork(pageID: page.pageID, size: 29, cornerRadius: 7)
                Text(page.title)
            }
            .opacity(LCAddOnPages.isOwnerEnabled(page) ? 1 : 0.4)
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
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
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

/// Importing a picked add-on, whole and off the main thread: a
/// dylib or framework as picked, or every add-on a zip holds.
/// Nothing under UIAddOns is touched until every candidate has
/// been validated and patched where it stands -- the staging
/// folder a zip unpacks into, or the copy the picker handed
/// over -- so a refused package leaves the installed set
/// exactly as it was, and a failure while installing or
/// signing puts the replaced add-ons back.
private enum LCAddOnImporter {
    /// One add-on ready to install: its name in UIAddOns, where
    /// it stands now, and the Mach-O files whose rpath is
    /// patched -- the dylib itself, or a framework's main
    /// binary and the dylibs embedded in it.
    private struct Candidate {
        let name: String
        let sourceURL: URL
        let machOURLs: [URL]
    }

    static func importPicked(_ url: URL) async throws {
        let fm = FileManager.default
        let staging = fm.temporaryDirectory
            .appendingPathComponent("LCAddOnImport-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        let candidateURLs: [URL]
        if url.pathExtension.lowercased() == "zip" {
            let extracted = staging.appendingPathComponent("Extracted", isDirectory: true)
            try fm.createDirectory(at: extracted, withIntermediateDirectories: true)
            // The same libarchive unpacking an IPA takes, path
            // traversal refused there, under a ceiling an
            // add-on package has no business passing.
            let result = extractWithLimits(url.path, extracted.path, Progress(),
                                           200 * 1024 * 1024, 10_000)
            guard result == 0 else {
                throw (result == 2 ? "nc.addOns.zipTooLarge"
                                   : "nc.addOns.zipExtractFailed").loc
            }
            candidateURLs = try discoverCandidates(in: extracted)
        } else {
            candidateURLs = [url]
        }

        // One name twice refuses the whole package: which of
        // the two would stand in UIAddOns is not a guess to
        // make. Names are compared as the filesystem holds
        // them, case aside.
        var seen: Set<String> = []
        for candidateURL in candidateURLs {
            let name = candidateURL.lastPathComponent
            guard seen.insert(name.lowercased()).inserted else {
                throw "nc.addOns.zipDuplicate %@".localizeWithFormat(name)
            }
        }

        let candidates = try candidateURLs.map(validate)
        for candidate in candidates {
            try patchRPaths(of: candidate)
        }
        try await install(candidates, staging: staging)
    }

    // MARK: What a zip holds

    /// The add-ons at the top of an unpacked zip: dylib files
    /// and framework folders, all of them, and nothing else
    /// besides the packaging noise every zip carries. Where
    /// the top holds no add-on and one plain folder, that
    /// folder is peeled once -- the shape a zipped folder
    /// takes -- and the same rule stands inside it. Anything
    /// else is refused by name rather than guessed at: loose
    /// files, a framework's contents scattered bare, an app.
    private static func discoverCandidates(in folder: URL, peeling: Bool = true) throws -> [URL] {
        let entries = try visibleEntries(in: folder)
        if let app = entries.first(where: { $0.lastPathComponent.hasSuffix(".app") }) {
            throw "nc.addOns.zipAppUnsupported %@".localizeWithFormat(app.lastPathComponent)
        }
        let candidates = entries.filter(isCandidateShape)
        let others = entries.filter { !isCandidateShape($0) }
        if !candidates.isEmpty {
            guard others.isEmpty else {
                throw "nc.addOns.zipUnexpected %@".localizeWithFormat(
                    others.map(\.lastPathComponent).sorted().joined(separator: ", "))
            }
            return candidates.sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
        if peeling, entries.count == 1, let only = entries.first, isDirectory(only) {
            return try discoverCandidates(in: only, peeling: false)
        }
        guard !entries.isEmpty else {
            throw "nc.addOns.zipNoAddOn".loc
        }
        throw "nc.addOns.zipUnexpected %@".localizeWithFormat(
            entries.map(\.lastPathComponent).sorted().joined(separator: ", "))
    }

    /// A folder's entries without the noise macOS zips carry:
    /// `__MACOSX`, `.DS_Store` and the `._` AppleDouble files.
    private static func visibleEntries(in folder: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.fileResourceTypeKey], options: []
        ).filter { entry in
            let name = entry.lastPathComponent
            return name != "__MACOSX" && name != ".DS_Store" && !name.hasPrefix("._")
        }
    }

    private static func isCandidateShape(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return (name.hasSuffix(".dylib") && isRegularFile(url))
            || (name.hasSuffix(".framework") && isDirectory(url))
    }

    private static func fileResourceType(_ url: URL) -> URLFileResourceType? {
        try? url.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        fileResourceType(url) == .regular
    }

    private static func isDirectory(_ url: URL) -> Bool {
        fileResourceType(url) == .directory
    }

    // MARK: Validating

    /// One candidate checked whole, before UIAddOns is touched:
    /// a dylib that is a regular Mach-O file, or a framework
    /// whose Info.plist parses, names its executable by one
    /// plain file name, and holds that executable as a regular
    /// Mach-O file, with every embedded dylib a Mach-O too.
    /// A symbolic link is none of these, wherever it points.
    private static func validate(_ url: URL) throws -> Candidate {
        let name = url.lastPathComponent
        if name.hasSuffix(".dylib") {
            guard name != ".dylib", isRegularFile(url) else {
                throw "nc.addOns.invalidMachO %@".localizeWithFormat(name)
            }
            try checkMachO(url, name: name)
            return Candidate(name: name, sourceURL: url, machOURLs: [url])
        }
        guard name.hasSuffix(".framework") else {
            throw "nc.addOns.importUnsupported".loc
        }
        let infoURL = url.appendingPathComponent("Info.plist")
        let info = (try? Data(contentsOf: infoURL)).flatMap {
            try? PropertyListSerialization.propertyList(from: $0, format: nil)
        } as? [String: Any]
        guard name != ".framework", isDirectory(url), isRegularFile(infoURL),
              let executable = info?["CFBundleExecutable"] as? String,
              isSingleFileName(executable) else {
            throw "nc.addOns.invalidFramework %@".localizeWithFormat(name)
        }
        let executableURL = url.appendingPathComponent(executable)
        guard isRegularFile(executableURL) else {
            throw "nc.addOns.invalidFramework %@".localizeWithFormat(name)
        }
        try checkMachO(executableURL, name: name)
        var machOURLs = [executableURL]
        // The dylibs embedded in the framework take the rpath
        // too, as the main binary does. Symbolic links among
        // them are left alone: patching through one could
        // write wherever it points.
        if let enumerator = FileManager.default.enumerator(
            at: url, includingPropertiesForKeys: [.fileResourceTypeKey], options: []) {
            for case let file as URL in enumerator
            where file.lastPathComponent.hasSuffix(".dylib") && isRegularFile(file) {
                try checkMachO(file, name: name)
                machOURLs.append(file)
            }
        }
        return Candidate(name: name, sourceURL: url, machOURLs: machOURLs)
    }

    /// Whether a name is one plain file name, as a framework's
    /// executable must be: no path, no `.` or `..`, nothing
    /// empty or NUL-bearing to lead the patch outside the
    /// framework.
    private static func isSingleFileName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\0")
    }

    /// Whether a file opens as a Mach-O this host can load and
    /// patch: a thin 64-bit image or a fat one, by the magic
    /// LCParseMachO reads. Anything else -- a text file named
    /// .dylib, a 32-bit image, a fat64 -- is refused here
    /// rather than failing obscurely at the next launch.
    private static func checkMachO(_ url: URL, name: String) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let magicData = try handle.read(upToCount: 4) ?? Data()
        let magic = magicData.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        // The magics as they stand in the file: a thin 64-bit
        // image little-endian (cf fa ed fe), a fat header
        // big-endian (ca fe ba be).
        guard magicData.count == 4, magic == 0xCFFA_EDFE || magic == 0xCAFE_BABE else {
            throw "nc.addOns.invalidMachO %@".localizeWithFormat(name)
        }
    }

    // MARK: Patching and installing

    /// The rpath patch, checked: every arm64 slice of every
    /// Mach-O the candidate holds -- a framework's main binary
    /// included, which the old import never reached, patching
    /// the bundle folder instead -- and a slice with no header
    /// room refuses the candidate whole rather than standing
    /// half-patched. Slices for other architectures are left
    /// as they are; a candidate with no arm64 slice at all
    /// would never load here, and is refused too.
    private static func patchRPaths(of candidate: Candidate) throws {
        for machO in candidate.machOURLs {
            var patchedArm64 = false
            var failed = false
            let error = LCParseMachO((machO.path as NSString).utf8String, false) { path, header, _, _, size in
                // CPU_TYPE_ARM64; the header and its load
                // commands must lie inside the slice before
                // they are walked.
                guard let header, header.pointee.cputype == 0x0100_000C else { return }
                guard UInt64(header.pointee.sizeofcmds) + 32 <= size else {
                    failed = true
                    return
                }
                if LCPatchAddRPath(path, header) {
                    patchedArm64 = true
                } else {
                    failed = true
                }
            }
            if let error {
                throw "nc.addOns.patchFailed %@".localizeWithFormat("\(candidate.name): \(error)")
            }
            guard patchedArm64, !failed else {
                throw "nc.addOns.patchFailed %@".localizeWithFormat(candidate.name)
            }
        }
    }

    /// Moves every candidate into UIAddOns, over any add-on of
    /// the same name -- enabled or `.disabled`, so the list
    /// never holds both spellings of one name -- and signs
    /// each now. What stood there is kept in staging until
    /// every candidate stands signed; where anything fails,
    /// the new files come back out and the old ones return,
    /// so a failed update is not a lost add-on.
    private static func install(_ candidates: [Candidate], staging: URL) async throws {
        let fm = FileManager.default
        let root = LCAddOn.folderURL
        try fm.createDirectory(at: LCPath.tweakPath, withIntermediateDirectories: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        let backupFolder = staging.appendingPathComponent("Backup", isDirectory: true)
        try fm.createDirectory(at: backupFolder, withIntermediateDirectories: true)

        var installed: [(destination: URL, saved: [(from: URL, to: URL)])] = []
        do {
            for candidate in candidates {
                var saved: [(from: URL, to: URL)] = []
                for existingName in [candidate.name,
                                     candidate.name + LCTweakItem.disabledSuffix] {
                    let existing = root.appendingPathComponent(existingName)
                    if exists(existing) {
                        let savedURL = backupFolder.appendingPathComponent(existingName)
                        try fm.moveItem(at: existing, to: savedURL)
                        saved.append((from: existing, to: savedURL))
                    }
                }
                let destination = root.appendingPathComponent(candidate.name)
                installed.append((destination: destination, saved: saved))
                try fm.moveItem(at: candidate.sourceURL, to: destination)
            }
            // Signed on import, as the tweaks page signs its
            // imports: an add-on is not signed again before it
            // loads into Ncontainer.
            for candidate in candidates {
                try await LCUtils.signTweaks(
                    tweakFolderUrl: root.appendingPathComponent(candidate.name),
                    force: true)
            }
        } catch {
            for (destination, saved) in installed.reversed() {
                try? fm.removeItem(at: destination)
                for (from, to) in saved {
                    try? fm.moveItem(at: to, to: from)
                }
            }
            throw error
        }
    }

    /// Whether anything stands at a path, a symbolic link
    /// included even where its target is gone.
    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
            || (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }
}
