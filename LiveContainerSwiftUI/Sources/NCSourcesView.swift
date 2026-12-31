//
//  NCSourcesView.swift
//  LiveContainerSwiftUI
//
//  The Sources storefront as the old LC #46 page has it: three segments —
//  software, updates and downloads — with the picker as each one's first row
//  so the large title folds into the system bar on scroll. Software keeps the
//  source chips, the rich app cards and a sort menu in the toolbar. Installing always collapses to the Home Screen and hands the package
//  to AppLaunchCoordinator, so the Home install pie carries download/sign/install
//  instead of an in-page download card. Data and source management live in
//  NCSourceStore; this view is presentation only.
//

import SwiftUI

/// One app's detail page, as data: which app, and the source it was
/// opened from. Not the app itself — a copy fetched since (the
/// six-hour refresh) would leave a kept snapshot showing the version
/// before last, so the page is resolved from the catalogue as it
/// stands when Sources is reopened.
struct NCSourcesRoute: Hashable {
    let bundleID: String
    let sourceAddress: String?
    /// One version's page under the detail, named by what
    /// survives a catalogue refresh: its version, build and
    /// download address. All nil is the detail itself.
    var version: String? = nil
    var buildVersion: String? = nil
    var downloadURL: String? = nil

    var isVersionPage: Bool { version != nil }
}

/// Where Sources stands, held OUTSIDE the screen's SwiftUI hierarchy —
/// Settings' store (`SettingsNavigationStore`) for this screen, for
/// the same reason and on the same terms. The detail page used to be
/// a private `@State` behind `navigationDestination(isPresented:)`,
/// the segment, the chosen source and the search text `@State`
/// beside it, so where the screen stood existed only in the hosting
/// controller's graph; closing the cover parks that controller in no
/// window (HomeBuiltInScreenKeepAlive) and SwiftUI stands a graph in
/// that state back at its root, however whole the controller was
/// kept. Handed back as data, the detail left is the detail
/// reopened, over the segment, source and search it was left over —
/// icon, dock, folder or card, same controller or a fresh graph, and
/// standing before the cover is seen, so the list never flashes on
/// the way. Only the card swiped away clears it
/// (`HomeBuiltInScreenKeepAlive.forget`).
///
/// Frozen from the instant the cover starts to leave until it has
/// fully arrived again, as Settings' path is: nobody can navigate,
/// switch segments or type in a screen that is going or still zooming
/// in, so any write in that window is SwiftUI tearing its graph down
/// (a search field cancelling itself empty included) or standing it
/// back up, never the hand. The log names every place write,
/// accepted or refused; the search text itself is never logged.
///
/// What this does not claim: the detail's expanded notes
/// are still the graph's, and the search bar reopens with its text in
/// place rather than raised and focused. The list's and the detail's
/// scroll are data too, kept beside this store in
/// `HomeBuiltInScreenKeepAlive`. The page and the list under
/// it are what survive.
///
/// Memory only, no timer, no observer standing.
@Observable
final class SourcesNavigationStore {
    static let shared = SourcesNavigationStore()

    /// The pages pushed over the list, in order: a card opens
    /// its app's detail, and one version's page stands over
    /// that, both as data on this path.
    private(set) var path: [NCSourcesRoute] = []
    /// Settings' revision, for this screen: bumped when a
    /// write is queued or refused, and read in the stack's
    /// body, so a pop SwiftUI had already begun internally
    /// (a back tap inside the arrival freeze, a teardown
    /// emptying the binding) is reconciled against the
    /// unchanged path in the same turn instead of standing
    /// at the list while the store still says detail.
    private(set) var revision = 0
    /// 0 software, 1 updates, 2 downloads.
    private(set) var segment = 0
    /// nil = every source; otherwise the selected entry's address.
    private(set) var selectedSource: String?
    private(set) var query = ""

    /// The cover is leaving, gone, or not yet fully arrived: writes
    /// are SwiftUI's housekeeping, not the hand's.
    @ObservationIgnored private var isFrozen = false
    /// Frozen because the cover is arriving, and the detail a
    /// fast tap asked for before it settled: Settings' queue
    /// (`SettingsNavigationStore`) for this screen, same terms
    /// -- only a deeper path queues, replayed at the settling,
    /// dropped if the cover leaves first. Segment, source and
    /// search writes stay plainly refused: none of them is a
    /// push the transition could strip of its animation.
    @ObservationIgnored private var isArriving = false
    @ObservationIgnored private var queuedPath: [NCSourcesRoute]?
    /// Settings' push-busy terms, for this screen: when a push
    /// last really ran, so the card picture never lands inside
    /// a slide.
    @ObservationIgnored private var lastPushAt: Date?

    /// Settings' logical-push answer, for this screen: the
    /// edge driver reads where Sources logically stands --
    /// queued detail included -- never the UIKit mirror's
    /// depth alone, which still reads root while a queued or
    /// just-replayed push is standing itself up.
    var hasLogicalPush: Bool { !path.isEmpty || queuedPath != nil }

    var isPushBusy: Bool {
        queuedPath != nil
            || lastPushAt.map { Date().timeIntervalSince($0) < 0.7 } == true
    }

    var describedPlace: String {
        let page = path.last.map { $0.isVersionPage ? "version \($0.bundleID) \($0.version ?? "")" : "detail \($0.bundleID)" } ?? "root"
        return "\(page) segment=\(segment)"
    }

    /// The stack's binding, writing here: SwiftUI itself says when
    /// the hand backs out of the detail, edge swipe included.
    func setPath(_ newPath: [NCSourcesRoute]) {
        guard newPath != path else { return }
        // Deeper, and the cover has not settled (Settings'
        // queue, same terms): queued whole until the cover is
        // verifiably at rest, and no timed hold past that --
        // readiness is the settling's actual-rest answer, not
        // a clock (see SettingsNavigationStore.setPath).
        if newPath.count > path.count, isFrozen && isArriving {
            queuedPath = newPath
            LCNavLog("[LCNav] sources push QUEUED at=+%.2fs frozen=yes depth=%d",
                     HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: "sources"),
                     newPath.count)
            revision += 1
            return
        }
        guard !isFrozen else {
            LCNavLog("[LCNav] sources path write REFUSED while frozen: wantedDepth=%d kept=%@",
                     newPath.count, describedPlace)
            revision += 1
            return
        }
        if newPath.count > path.count { lastPushAt = Date() }
        path = newPath
        LCNavLog("[LCNav] sources place = %@ at=+%.2fs", describedPlace,
                 HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: "sources"))
        if !newPath.isEmpty { HomeBuiltInScreenKeepAlive.noteFirstPush(id: "sources") }
    }

    /// A card tapped: its detail over the list as it stands.
    func openDetail(bundleID: String, sourceAddress: String?) {
        setPath([NCSourcesRoute(bundleID: bundleID, sourceAddress: sourceAddress)])
    }

    func setSegment(_ newSegment: Int) {
        guard newSegment != segment, !isFrozen else { return }
        segment = newSegment
        LCNavLog("[LCNav] sources place = %@", describedPlace)
    }

    func setSelectedSource(_ address: String?) {
        guard address != selectedSource, !isFrozen else { return }
        selectedSource = address
    }

    func setQuery(_ newQuery: String) {
        guard newQuery != query else { return }
        // The one refusal worth a line: a search field emptying
        // itself as the cover goes is exactly what the freeze is for.
        guard !isFrozen else {
            LCNavLog("[LCNav] sources search write REFUSED while frozen")
            return
        }
        query = newQuery
    }

    /// The cover started to leave (`viewWillDisappear`, before
    /// anything else answers the leaving), or is arriving and
    /// has not settled yet (`arriving`, from the attach). A
    /// leaving freeze drops any queued detail with it.
    func freeze(arriving: Bool = false) {
        isFrozen = true
        isArriving = arriving
        if !arriving { queuedPath = nil }
        LCNavLog("[LCNav] sources place frozen at %@ arriving=%@",
                 describedPlace, arriving ? "yes" : "no")
    }

    /// The cover has settled (the container's own answer): the
    /// hand owns the place again, and a detail queued on the
    /// way in slides in now, over a stack at rest.
    func unfreeze() {
        guard isFrozen else { return }
        isFrozen = false
        isArriving = false
        let queued = queuedPath
        queuedPath = nil
        LCNavLog("[LCNav] sources place live again at %@ queued=%@",
                 describedPlace, queued != nil ? "yes" : "no")
        if let queued {
            LCNavLog("[LCNav] sources queued push REPLAYED at=+%.2fs",
                     HomeBuiltInScreenKeepAlive.secondsSinceArrivalStart(id: "sources"))
            setPath(queued)
        }
    }

    /// The card swiped away in the switcher, the one thing that
    /// starts Sources over: the software list, every source, no
    /// search, frozen or not.
    func reset() {
        isFrozen = false
        isArriving = false
        queuedPath = nil
        path = []
        segment = 0
        selectedSource = nil
        query = ""
        LCNavLog("[LCNav] sources place reset to root: card swiped away")
    }
}

struct NCSourcesView: View {
    @Environment(AppLaunchCoordinator.self) private var coordinator

    @State private var store = NCSourceStore.shared
    @State private var updates = NCSourceUpdateMonitor.shared

    /// Where this screen stands, outside its hierarchy so a close
    /// cannot take it down (see the store). Read in the body below,
    /// so observation stands the screen back up the moment it moves.
    private var navigation: SourcesNavigationStore { .shared }

    /// 0 software, 1 updates, 2 downloads — the three segments of the old
    /// LC #46 sources page, each one carrying the picker as its first row.
    /// A downloads segment switched off elsewhere while this screen was
    /// closed reads as software here, whatever the store still holds:
    /// the picker is never handed a selection it has no row for.
    private var segment: Int {
        navigation.segment == 2 && !downloadsPageEnabled ? 0 : navigation.segment
    }
    /// The chosen source, while it is still one that shows: a
    /// source switched off (or removed) in Manage Sources stops
    /// being the selection here, so the list falls back to every
    /// enabled source instead of standing empty over a chip that
    /// is no longer drawn. The stored choice itself is left alone,
    /// so switching the source back on restores it.
    private var selectedSource: String? {
        guard let selected = navigation.selectedSource,
              store.entries.contains(where: { $0.address == selected && $0.isEnabled })
        else { return nil }
        return selected
    }
    private var query: String { navigation.query }

    @State private var isRefreshing = false
    @State private var showManage = false
    // The Downloads segment exists while Settings > Source Management has it on.
    @AppStorage("LCDownloadsPageEnabled") private var downloadsPageEnabled = true
    // Settings > Sources > App List Dynamic Colors, on as
    // LiveContainer ships it: each card wears its own icon's
    // color (NCSourceDynamicColor). Off, no color is ever asked
    // for and the cards are the plain ones.
    @AppStorage(NCSourceDynamicColors.defaultsKey) private var dynamicColors = true
    @Environment(\.colorScheme) private var colorScheme
    /// Saved packages, for the downloads segment's count in the picker.
    @State private var downloadCount = 0

    /// The software segment's ordering, as the old page's sort menu had it.
    @AppStorage("LCSourceAppSortAll") private var sortRaw = LCSourceAppSort.sourceOrder.rawValue

    /// Bundle ids currently downloading/installing, so the card button spins.
    /// bundle id -> installed version, recomputed on appear / after install.
    @State private var installedVersions: [String: String] = [:]

    var body: some View {
        // Read here, so a graph rebuilt after a close is handed the
        // place it was left in before its first frame.
        _ = navigation.path
        _ = navigation.revision
        // Filtered once for the toolbar's two asks: the computed
        // property re-filtered the entries on each of them, on
        // every render -- and a download's progress stands this
        // body back up many times a second.
        let hasEnabledEntries = store.entries.contains(where: \.isEnabled)
        return NavigationStack(path: Binding(
            get: { navigation.path },
            set: { navigation.setPath($0) }
        )) {            // As in the old LC #46 page: each segment's scroll view is the
            // navigation view's direct content, with the picker as its first
            // row. Scrolling up slides the picker under the bar and folds the
            // large title into the middle of it, so the bar keeps iOS 26/27
            // system glass instead of sitting below a custom header.
            Group {
                if segment == 2 && downloadsPageEnabled {
                    downloadsSegment
                } else if segment == 1 {
                    updatesSegment
                } else {
                    appsSegment
                }
            }
            // Grouped canvas behind every segment, so white cards and chips
            // keep their contrast instead of merging into a flat white page.
            .background(Color(uiColor: .systemGroupedBackground))
            // Green switches in Manage Sources and other source sheets.
            .nativeGreenSwitches()
            .navigationTitle("nc.sources.title".loc)
            .navigationBarTitleDisplayMode(.large)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if isRefreshing {
                        ProgressView()
                    } else {
                        Button {
                            refresh()
                        } label: {
                            Label("lc.sources.refreshAll".loc, systemImage: "arrow.clockwise")
                        }
                        .tint(Color.primary)
                        // Nothing enabled, nothing to refresh: a
                        // switched-off source is not fetched.
                        .disabled(!hasEnabledEntries)
                    }
                }
                // The sort menu keeps the trailing slot beside the add button,
                // and only the software segment has anything to sort.
                ToolbarItem(placement: .topBarTrailing) {
                    if segment == 0 && hasEnabledEntries {
                        sortMenuButton
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        showManage = true
                    } label: {
                        Label("lc.sources.addSource".loc, systemImage: "plus")
                    }
                    .tint(Color.primary)
                }
            }
            .onAppear {
                refreshInstalled()
                reloadDownloadCount()
                NCSourceUpdateMonitor.shared.refresh()
            }
            // The page stays alive while installing collapses to the Home
            // Screen, so coming back doesn't run onAppear again. Follow the
            // loaded app list and the install finishing instead of waiting
            // for a trip through the Updates segment to recompute "Open".
            .onReceive(DataManager.shared.model.$apps) { _ in
                refreshInstalled()
            }
            .onChange(of: coordinator.isInstalling) { _, installing in
                if !installing {
                    Task {
                        try? await Task.sleep(for: .milliseconds(700))
                        refreshInstalled()
                    }
                }
            }
            .onChange(of: updates.updates) { _, _ in
                // Updates that arrive while the page is open have been seen.
            }
            .onChange(of: downloadsPageEnabled) { _, on in
                // The downloads segment can vanish under the selection; fall
                // back to the software segment, whose empty state offers the
                // way into Manage Sources.
                if !on, navigation.segment == 2 { navigation.setSegment(0) }
            }
            .onChange(of: segment) { _, _ in
                if segment == 2 { reloadDownloadCount() }
            }
            .navigationDestination(for: NCSourcesRoute.self) { route in
                detail(for: route)
            }
            .sheet(isPresented: $showManage) {
                NCSourceManageView()
            }
        }
        // As in Settings: the pushed app/version pages and the manage
        // sheet name their inset grouped cards rather than trusting
        // the automatic style (plain on iOS 27.3.1). The Downloads
        // segment names .plain itself, closer in, and keeps it.
        .listStyle(.insetGrouped)
    }

    // MARK: - Segments / chips

    private var enabledEntries: [NCSourceStore.Entry] {
        store.entries.filter(\.isEnabled)
    }

    /// The picker every segment carries as its first row.
    private var segmentPicker: some View {
        Picker("lc.sources.segment".loc, selection: Binding(
            get: { segment },
            set: { navigation.setSegment($0) }
        )) {
            Text("lc.sources.segment.software".loc).tag(0)
            Text("lc.sources.segment.updatesWithCount".localizeWithFormat(updates.updates.count)).tag(1)
            if downloadsPageEnabled {
                Text("lc.sources.segment.downloadsWithCount".localizeWithFormat(downloadCount)).tag(2)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
    }

    // MARK: - Sort

    private var sortMode: LCSourceAppSort {
        LCSourceAppSort(rawValue: sortRaw) ?? .sourceOrder
    }

    /// The App page's sort menu: a Menu holding a Picker of icon-labelled
    /// rows, so the selection takes the system checkmark.
    private var sortMenuButton: some View {
        Menu {
            Picker("nc.sources.sort".loc, selection: Binding(
                get: { sortMode },
                set: { sortRaw = $0.rawValue }
            )) {
                ForEach(LCSourceAppSort.allCases, id: \.self) { mode in
                    Label(mode.title, systemImage: mode.systemImage).tag(mode)
                }
            }
        } label: {
            Label("nc.sources.sort".loc, systemImage: "line.3.horizontal.decrease.circle")
        }
        .tint(Color.primary)
    }

    private func chipsBar(enabled: [NCSourceStore.Entry]) -> some View {
        // The selection answered once for every chip: asking the
        // computed property per chip re-scanned the entries for
        // the selected address each time.
        let selected = selectedSource
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "nc.sources.all".loc,
                     count: enabled.reduce(0) { $0 + ($1.source?.apps.count ?? 0) },
                     iconURL: nil, systemImage: "square.grid.2x2", tint: nil,
                     selected: selected == nil) {
                    navigation.setSelectedSource(nil)
                }
                ForEach(enabled) { entry in
                    chip(title: entry.name,
                         count: entry.source?.apps.count,
                         iconURL: entry.source?.iconURL, systemImage: nil,
                         tint: entry.source?.tintColor,
                         selected: selected == entry.address) {
                        navigation.setSelectedSource(entry.address)
                    }
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 10)
        }
    }

    private func chip(title: String, count: Int?, iconURL: URL?, systemImage: String? = nil, tint: Color?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let iconURL {
                    AsyncImage(url: iconURL) { phase in
                        switch phase {
                        case .success(let image):
                            image.resizable().scaledToFill()
                        default:
                            (tint ?? Color.secondary.opacity(0.3))
                        }
                    }
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                } else if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .semibold))
                }
                Text(title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                if let count {
                    Text("(\(count))")
                        .font(.subheadline.weight(selected ? .semibold : .regular))
                        .opacity(selected ? 0.85 : 0.55)
                }
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(selected
                               ? Color.accentColor
                               : Color(uiColor: .secondarySystemGroupedBackground))
            )
            .foregroundStyle(selected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Apps

    private var appsSegment: some View {
        // The groups and the enabled entries, each worked out
        // once for this render: `visibleGroups` filters (and, in
        // the recent sort, sorts) every app of every source, and
        // it stood twice in the body below -- once to ask whether
        // anything matched, once to draw it -- so the whole
        // catalogue was filtered twice per render.
        let enabled = enabledEntries
        let groups = visibleGroups(enabled: enabled)
        return ScrollView {
            LazyVStack(spacing: 14) {
                segmentPicker
                if store.entries.isEmpty {
                    emptyState
                } else if enabled.isEmpty {
                    disabledState
                } else {
                    chipsBar(enabled: enabled)
                    if groups.allSatisfy({ $0.apps.isEmpty }) {
                        noResults
                    }
                    ForEach(groups, id: \.entry.address) { group in
                        ForEach(group.apps) { app in
                            appCard(app, sourceName: group.entry.name, sourceAddress: group.entry.address)
                        }
                    }
                }
            }
            .padding(.bottom, 24)
        }
        // The drawer search bar on the scroll view itself, as the old page
        // has it: only this segment searches, and the bar hides on scroll
        // so the large title folds into the bar.
        .searchable(text: Binding(
            get: { query },
            set: { navigation.setQuery($0) }
        ), prompt: Text("nc.sources.search".loc))
    }

    /// Every source present but switched off in Manage Sources.
    private var disabledState: some View {
        VStack(spacing: 12) {
            Image(systemName: "switch.2")
                .font(.system(size: 48))
                .foregroundStyle(.secondary)
            Text("lc.sources.allDisabled".loc)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 30)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.full")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("lc.sources.empty".loc)
                .font(.headline)
            Text("nc.sources.addFirst".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                showManage = true
            } label: {
                Label("lc.sources.addSource".loc, systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 30)
    }

    private var noResults: some View {
        Text("lc.sources.section.noApps".loc)
            .foregroundStyle(.secondary)
            .padding(.top, 40)
    }

    private struct AppGroup {
        let entry: NCSourceStore.Entry
        let apps: [AltStoreSourceApp]
    }

    private func visibleGroups(enabled: [NCSourceStore.Entry]) -> [AppGroup] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let selected = selectedSource
        return enabled
            .filter { selected == nil || $0.address == selected }
            .map { entry in
                var apps = (entry.source?.apps ?? []).filter { app in
                    guard !q.isEmpty else { return true }
                    // Case-insensitive search in place, rather
                    // than a lowercased copy of every field of
                    // every app allocated per render.
                    return app.name.range(of: q, options: .caseInsensitive) != nil
                        || (app.developerName?.range(of: q, options: .caseInsensitive) != nil)
                        || (app.subtitle?.range(of: q, options: .caseInsensitive) != nil)
                        || app.bundleIdentifier.range(of: q, options: .caseInsensitive) != nil
                }
                if sortMode == .recentlyUpdated {
                    apps.sort {
                        ($0.latestVersion?.releaseDate ?? .distantPast)
                            > ($1.latestVersion?.releaseDate ?? .distantPast)
                    }
                }
                return AppGroup(entry: entry, apps: apps)
            }
    }

    /// The card's ground: the plain grouped card, with the
    /// icon's color at half strength over the system background
    /// laid over it when there is one (opaque, so the grouped
    /// canvas behind the list never greys it and scrolling
    /// composites no translucency). One shape either way, so a
    /// color arriving after its icon fades in instead of the
    /// card changing under the eye in a frame.
    private func cardBackground(_ palette: NCSourceCardPalette?) -> some View {
        Color(uiColor: .secondarySystemGroupedBackground)
            .overlay {
                if let palette {
                    Color(uiColor: .systemBackground)
                        .overlay(palette.primary.opacity(0.5))
                        .transition(.opacity)
                }
            }
    }

    private func appCard(_ app: AltStoreSourceApp, sourceName: String, sourceAddress: String) -> some View {
        NCSourceIconColors(iconURL: app.iconURL, isEnabled: dynamicColors) { palette in
            appCardContent(app, sourceName: sourceName, sourceAddress: sourceAddress, palette: palette)
        }
    }

    private func appCardContent(_ app: AltStoreSourceApp, sourceName: String, sourceAddress: String, palette: NCSourceCardPalette?) -> some View {
        // The name keeps the label color; the smaller text takes
        // the card's own readable shade, as the old app list's
        // banner does.
        let secondary = palette?.secondaryText(dark: colorScheme == .dark) ?? Color.secondary
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 13) {
                NCSourceAppIcon(url: app.iconURL, tint: app.tintColor, size: 60)

                VStack(alignment: .leading, spacing: 3) {
                    Text(app.name)
                        .font(.headline)
                        .lineLimit(1)
                    Text(app.developerName?.isEmpty == false ? app.developerName! : sourceName)
                        .font(.subheadline)
                        .foregroundStyle(secondary)
                        .lineLimit(1)
                    if let subtitle = app.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 8)
                cardAction(for: app, palette: palette)
            }

            if !app.screenshots.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(app.screenshots.prefix(6).enumerated()), id: \.offset) { _, url in
                            AsyncImage(url: url) { phase in
                                switch phase {
                                case .success(let image):
                                    image.resizable().scaledToFill()
                                default:
                                    Rectangle().fill(Color.secondary.opacity(0.15))
                                }
                            }
                            .frame(width: 92, height: 164)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }

            if let description = app.description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(secondary)
                    .lineLimit(3)
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(palette))
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .padding(.horizontal)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { navigation.openDetail(bundleID: app.bundleIdentifier, sourceAddress: sourceAddress) }
    }

    @ViewBuilder
    private func cardAction(for app: AltStoreSourceApp, palette: NCSourceCardPalette?) -> some View {
        let bundleID = app.bundleIdentifier
        // Fixed-width trailing slot: swapping the capsule for the 36pt ring
        // never shifts the row's text or the control's trailing edge.
        NCSourceActionButton(
            bundleID: bundleID,
            isBusy: isInstalling(bundleID),
            hasUpdate: updates.updates.contains { $0.id == bundleID },
            isInstalled: installedVersions[bundleID] != nil,
            tint: palette?.primary,
            tintText: palette?.onPrimary ?? .white,
            onGet: { install(app) },
            onUpdate: {
                if let item = updates.updates.first(where: { $0.id == bundleID }) {
                    updateApp(item)
                }
            },
            onOpen: { openApp(bundleID) }
        )
        .frame(width: 80, alignment: .trailing)
    }

    // MARK: - Downloads

    /// The saved packages as the third segment, the same place the old page
    /// keeps them: its own list carrying the picker as the first row.
    private var downloadsSegment: some View {
        NCDownloadsSegment(picker: AnyView(segmentPicker)) { count in
            downloadCount = count
        }
    }

    // MARK: - Updates

    private var updatesSegment: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                segmentPicker
                if updates.updates.isEmpty {
                    updatesEmpty
                } else {
                    if updates.updates.count > 1 {
                        Button {
                            updateAll()
                        } label: {
                            Text("lc.sources.updateAll %lld".localizeWithFormat(Int64(updates.updates.count)))
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .frame(height: 40)
                                .modifier(SourceGlassCapsuleButton())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal)
                    }
                    ForEach(updates.updates) { item in
                        updateCard(item)
                    }
                }
            }
            .padding(.bottom, 24)
        }
    }

    private func updateCard(_ item: NCSourceUpdate) -> some View {
        NCSourceIconColors(iconURL: item.app.iconURL, isEnabled: dynamicColors) { palette in
            updateCardContent(item, palette: palette)
        }
    }

    private func updateCardContent(_ item: NCSourceUpdate, palette: NCSourceCardPalette?) -> some View {
        let secondary = palette?.secondaryText(dark: colorScheme == .dark) ?? Color.secondary
        return HStack(spacing: 13) {
            NCSourceAppIcon(url: item.app.iconURL, tint: item.app.tintColor, size: 52)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.app.name).font(.headline).lineLimit(1)
                HStack(spacing: 5) {
                    Text(item.installedLabel)
                    Image(systemName: "arrow.right")
                    Text(item.latestLabel)
                }
                .font(.caption)
                .foregroundStyle(secondary)
                .lineLimit(1)
            }

            Spacer(minLength: 8)

            NCSourceActionButton(
                bundleID: item.id,
                isBusy: isInstalling(item.id),
                hasUpdate: true,
                isInstalled: true,
                tint: palette?.primary,
                tintText: palette?.onPrimary ?? .white,
                onGet: {},
                onUpdate: { updateApp(item) },
                onOpen: { openApp(item.id) }
            )
            .frame(width: 80, alignment: .trailing)
        }
        .padding(14)
        .background(cardBackground(palette))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal)
        .contentShape(Rectangle())
        .onTapGesture { navigation.openDetail(bundleID: item.id, sourceAddress: item.sourceAddress) }
    }

    private var updatesEmpty: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 46))
                .foregroundStyle(.secondary)
            Text("nc.sources.updates.empty".loc)
                .font(.headline)
            Text("nc.sources.updates.emptyDesc".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.horizontal, 30)
    }

    private func openApp(_ bundleID: String) {
        Task { await coordinator.openInstalledApp(bundleIdentifier: bundleID) }
    }

    // MARK: - Detail

    /// The app a kept route names, from the catalogue as it stands
    /// now: the source it was opened from first, then any other
    /// source still carrying the app, so a refresh or a removed
    /// mirror does not lose the page. Switched-off sources do not
    /// show, here either: a detail left open over a source since
    /// switched off resolves through an enabled source carrying
    /// the app, or not at all.
    private func app(for route: NCSourcesRoute) -> AltStoreSourceApp? {
        let opened = store.entries.first { $0.address == route.sourceAddress && $0.isEnabled }
        if let app = opened?.source?.apps.first(where: { $0.bundleIdentifier == route.bundleID }) {
            return app
        }
        return store.entries.lazy
            .filter(\.isEnabled)
            .compactMap { $0.source?.apps.first { $0.bundleIdentifier == route.bundleID } }
            .first
    }

    @ViewBuilder
    private func detail(for route: NCSourcesRoute) -> some View {
        if let detailApp = app(for: route), route.isVersionPage {
            // The version page, resolved from the catalogue as it
            // stands: flat versions and every channel's releases,
            // matched on version, build and download address. A
            // version the source has dropped since falls back to
            // the detail under it, said by standing there.
            if let version = (detailApp.versions
                + detailApp.releaseChannels.flatMap(\.releases))
                .first(where: {
                    $0.version == route.version
                        && $0.buildVersion == route.buildVersion
                        && $0.downloadURL.absoluteString == route.downloadURL
                }) {
                NCSourceVersionDetailView(
                    app: detailApp, version: version,
                    install: { version in install(detailApp, version: version) })
            } else {
                detailPage(for: route, app: detailApp)
            }
        } else if let detailApp = app(for: route) {
            detailPage(for: route, app: detailApp)
        } else {
            // Every source has dropped the app since its page was left
            // open. Said plainly, with the way back where it always is,
            // rather than a blank page or a silent jump to the list.
            Text("lc.sources.section.noApps".loc)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailPage(for route: NCSourcesRoute,
                            app detailApp: AltStoreSourceApp) -> some View {
        NCSourceAppDetailView(
            app: detailApp,
            sourceAddress: route.sourceAddress,
            install: { version in install(detailApp, version: version) },
            isBusy: isInstalling(route.bundleID),
            hasUpdate: updates.updates.contains { $0.id == route.bundleID },
            isInstalled: installedVersions[route.bundleID] != nil,
            onUpdate: {
                if let item = updates.updates.first(where: { $0.id == route.bundleID }) {
                    updateApp(item)
                }
            },
            onOpen: { openApp(route.bundleID) }
        )
    }

    // MARK: - Actions

    private func refreshInstalled() {
        var versions: [String: String] = [:]
        for app in DataManager.shared.model.apps {
            versions[app.bundleIdentifier] = app.version
        }
        // On appear and on the app list's first publish alike,
        // the same answer stands: assigning it again stood the
        // whole page back up for nothing.
        if versions != installedVersions {
            installedVersions = versions
        }
    }

    private func reloadDownloadCount() {
        // The count alone: `load()` also stats every package
        // and decodes every sidecar, work the picker's number
        // never needed, on every appearance of the page.
        let count = NCDownloadedPackages.count()
        if count != downloadCount {
            downloadCount = count
        }
    }

    /// Whether the row for `bundleID` shows a progress ring: either a queued
    /// parallel download/install job, or the legacy single active install.
    private func isInstalling(_ bundleID: String) -> Bool {
        if coordinator.downloadJob(for: bundleID) != nil { return true }
        return coordinator.isInstalling && coordinator.activeSourceBundleID == bundleID
    }

    private func install(_ app: AltStoreSourceApp, version requested: AltStoreSourceAppVersion? = nil) {
        guard let version = requested ?? app.latestVersion ?? app.versions.first else { return }
        let address = version.downloadURL.absoluteString
        Task {
            await coordinator.enqueueSourceInstall(
                bundleID: app.bundleIdentifier,
                name: app.name,
                version: version.version,
                address: address,
                iconURL: app.iconURL
            )
        }
    }

    private func updateApp(_ item: NCSourceUpdate) {
        guard let address = item.downloadURL?.absoluteString else { return }
        Task {
            await coordinator.enqueueSourceInstall(
                bundleID: item.id,
                name: item.app.name,
                version: item.latestVersion,
                address: address,
                iconURL: item.app.iconURL,
                policy: .sourceUpdate(bundleIdentifier: item.id)
            )
        }
    }

    /// Starts every listed update at once; each row then shows its own ring.
    private func updateAll() {
        for item in updates.updates {
            updateApp(item)
        }
    }

    private func refresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        Task {
            await store.refreshAll()
            isRefreshing = false
            refreshInstalled()
            NCSourceUpdateMonitor.shared.refresh()
        }
    }
}

/// An app's icon in a source row: the rounded square an icon would use, with
/// the source's tint behind it while it loads. Drawn from
/// `NCSourceIconLoader` rather than AsyncImage, so the picture and the
/// card's color are one download between them and an icon already decoded
/// is there on the row's first frame instead of after a spinner.
struct NCSourceAppIcon: View {
    let url: URL?
    var tint: Color?
    var size: CGFloat = 44

    /// What has arrived, kept with the address it belongs to: a row whose
    /// icon changes under it never shows the old one, and a failure is
    /// remembered for as long as the row stands, so scrolling does not
    /// ask a dead server again every time the row is drawn. A row built
    /// again asks again.
    private struct Loaded {
        let url: URL
        let image: UIImage?
    }

    @State private var loaded: Loaded?

    init(url: URL?, tint: Color? = nil, size: CGFloat = 44) {
        self.url = url
        self.tint = tint
        self.size = size
        _loaded = State(initialValue: url.flatMap { url in
            NCSourceIconLoader.cachedImage(for: url).map { Loaded(url: url, image: $0) }
        })
    }

    var body: some View {
        Group {
            if loaded?.url == url, let image = loaded?.image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if url == nil || loaded?.url == url {
                // No icon to load, or one that did not: the plain
                // placeholder, with no spinner standing forever.
                placeholder
            } else {
                placeholder
                    .overlay(ProgressView().controlSize(.small))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * HomeDesign.iconCornerFraction, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: size * HomeDesign.iconCornerFraction, style: .continuous)
                .stroke(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
        .task(id: url) {
            guard let url, loaded?.url != url else { return }
            let image = await NCSourceIconLoader.image(for: url)
            guard !Task.isCancelled else { return }
            loaded = Loaded(url: url, image: image)
        }
    }

    private var placeholder: some View {
        (tint ?? Color.secondary.opacity(0.25))
            .overlay(
                Image(systemName: "square.stack.3d.up")
                    .foregroundStyle(.white.opacity(0.85))
            )
    }
}
