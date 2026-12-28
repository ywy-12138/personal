//
//  HomeIconCell.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// One icon on the pages or in the dock, and everything it does: a tap opens
/// it, a long press lifts it with its menu, and dragging it from there starts
/// edit mode with it in hand. In edit mode it jiggles while on screen, shows
/// its minus badge and can be held and dragged to a new place, or moved with
/// VoiceOver's actions.
struct HomeIconCell: View {
    /// The icon.
    let item: HomeItem
    /// The app behind the icon, or nil for Settings.
    let app: LCAppModel?
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon. Icons in the dock have none.
    let showsLabel: Bool
    /// Whether this icon is being dragged. Its view stays put and hidden while
    /// a copy follows the finger, so the drag gesture on it keeps going.
    let isLifted: Bool
    /// Whether the icon is on the page showing or in the dock. Only those
    /// jiggle in edit mode, so the pages off screen cost nothing each frame.
    let isOnScreen: Bool
    /// Whether the app's icon shows in its dark version, as the dark icons
    /// setting asks.
    let darkModeIcon: Bool
    /// The namespace Settings and app settings zoom out of icons in.
    let zoomNamespace: Namespace.ID
    /// Whether the icon is one of the iPad dock's recent apps, which opens,
    /// jiggles and has its minus badge and menu as the app's own icon does,
    /// but isn't picked up or moved: the app's own icon is elsewhere.
    var isRecent = false
    /// How much smaller than the pages' icons the icon is drawn, as in an
    /// iPad dock that holds more than fit across it. Its minus badge shrinks
    /// with it, as SpringBoard scales an icon's close box with its content.
    var contentScale = 1.0
    /// This cell's identity, namespaced by the place it stands
    /// in -- `dock:` / `dock-recent:` from HomeDock, `page:` from
    /// HomePageIcons, `folder:<folder id>:` from HomeFolderIcons,
    /// each plus the item's id -- distinct from the same item's
    /// cell anywhere else and from every other icon's cell. The
    /// caller names it and also puts it on the cell itself
    /// (`.id`), and it is the explicit identity of this cell's
    /// whole interaction subtree -- button, SwiftUI `contextMenu`
    /// and drag alike -- and of the menu that subtree presents,
    /// so SwiftUI never reuses another icon's view, interaction
    /// or menu for this one, and a cell is never reused for a
    /// different icon under an identity that stayed the same:
    /// Settings in the dock presents Settings' menu, Sources
    /// presents Sources', and neither is ever answered with an
    /// installed app's. It is required, with no default derived
    /// here: a folder cell used to fall back to the pages'
    /// namespace, so the same item stood in the hierarchy twice
    /// under one identity while it was dragged between a folder
    /// and the pages, and which cell a menu belonged to was
    /// left for SwiftUI to guess.
    let identity: String
    /// Whether this cell stands in the dock. Only a dock cell
    /// is gated by a folder or search standing over the Home
    /// Screen; the menu mechanism itself is the pages' own
    /// either way, with nothing dock-only attached to it.
    var isDock = false

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var installCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isHeld = false

    /// This cell's menu identity, which is its identity: it
    /// binds the interaction subtree and the menu it presents
    /// to this icon alone (see `identity`). The dock's icons
    /// are the pages' icons in every mechanism -- same button,
    /// same SwiftUI `contextMenu`, same drag out of the menu,
    /// same edit-mode pick-up -- as SpringBoard's dock and
    /// pages share the one SBIconView; only the name, the
    /// identity's namespace and the folder/search gate below
    /// tell a dock cell apart.
    private var menuIdentity: String { identity }

    /// Whether a folder or search stands over the Home Screen.
    /// The dock stays reachable under both, where the pages do
    /// not, so a dock icon's menu, menu drag and edit-mode
    /// pick-up are gated on it, as they were when the dock had
    /// its own interaction; a page or folder cell is covered
    /// then and keeps the pages' behaviour untouched.
    private var isDockGated: Bool {
        isDock && (model.isFolderShown || model.isSearching)
    }

    /// The parallel-download queue job updating this exact app, while it
    /// downloads, waits or installs.
    private var queueUpdateJob: NCDownloadJob? {
        guard let bundleID = app?.bundleIdentifier else { return nil }
        guard let job = installCoordinator.downloadJob(for: bundleID), job.isUpdate else { return nil }
        return job
    }

    /// True while this very app is the one being updated from Sources: the
    /// install pie draws over its existing icon instead of a new placeholder.
    private var isUpdatingHere: Bool {
        if queueUpdateJob != nil { return true }
        guard installCoordinator.isInstalling,
              let activeID = installCoordinator.activeSourceBundleID else { return false }
        return app?.bundleIdentifier == activeID
    }

    var body: some View {
        // An empty place holds a page's gap: it draws nothing, and nothing
        // can be tapped, held, dragged or retired there.
        if item.isBlank {
            Color.clear
        } else {
            icon
        }
    }

    private var icon: some View {
        let isMergeTarget = !isRecent && model.drag?.mergeTarget == item
        let isFormingGhost = model.folderFormationGhosts.contains { $0.item == item }
        // Read once, for the wobble below and for the minus badge's hold:
        // `.held` is exactly the one icon a closing menu lifted, from the
        // tap on Edit Home Screen until the system hands it back.
        let jiggleRamp: HomeJiggleRamp = model.jiggleRamp(for: item, isRecent: isRecent)
        let isBadgeHeldForHandBack: Bool = jiggleRamp == .held
        let button = Button(action: open) {
            HomeIconContent(
                item: item,
                app: app,
                metrics: metrics,
                showsLabel: showsLabel,
                darkModeIcon: darkModeIcon,
                zoomNamespace: zoomSourceNamespace,
                hidesFolderTile: isOpenFolder,
                // An app being updated is renamed for the whole job,
                // download, queue and install alike, the way a new
                // app's place says what is happening to it — its own
                // name stood there before, under a pie that gave no
                // word for itself. The dock has no label to rename.
                labelOverride: isUpdatingHere ? "nc.home.updating".loc : nil
            )
            .scaleEffect(mergeScale(isMergeTarget), anchor: iconAnchor)
            .background(alignment: .top) {
                if isMergeTarget && !item.isFolder {
                    newFolderGlass
                }
            }
            .animation(HomeDesign.mergeHighlight, value: isMergeTarget)
            // The icon's whole place takes touches, its name too, as on iOS,
            // not only what's drawn there: a folder's glass between its small
            // icons, or an app icon's clear corners.
            .contentShape(.rect)
            .overlay(alignment: .top) {
                if let job = queueUpdateJob {
                    HomeIconUpdateProgress(
                        metrics: metrics,
                        download: job.download,
                        isWaiting: job.phase == .waiting,
                        installProgressOverride: job.phase == .installing
                            ? Double(installCoordinator.installProgress) : 0,
                        onCancel: { installCoordinator.cancelJob(job.bundleID) },
                        includesDownload: true
                    )
                    .frame(width: metrics.iconSize, height: metrics.iconSize)
                } else if isUpdatingHere {
                    HomeIconUpdateProgress(metrics: metrics,
                                           download: installCoordinator.downloadHelper)
                        .frame(width: metrics.iconSize, height: metrics.iconSize)
                }
            }
        }
        // The bounds are exactly what is drawn: an icon with its
        // name on a page, the bare icon in the dock, as a folder's
        // and a widget's menus lift only their tile (their names
        // are overlays, outside the tile's bounds). In the dock
        // these bounds are the slot itself -- placed in real layout
        // by HomeDock's `dockPlaced`, so this frame's center is the
        // slot's -- and the system's context-menu preview is taken
        // from the slot and anchored to it, never from a
        // screen-sized frame. The system lays the lifted platter
        // out inside the safe area, which stands a dock icon
        // about 18 points up out of its slot while its menu is
        // open; that lift is left exactly as the system makes
        // it. Shifting the presented menu back over the slot
        // from a display link -- the calibrator that stood here
        // -- worked on the menu while the system was presenting
        // it, and the menu paid for it: the previous icon's menu
        // stood first and this icon's, checkmarks included,
        // swapped in late, and the icon jumped as the shift
        // followed the morph. The menu standing correct the
        // moment it appears is worth more than the lift, so
        // nothing here touches the presented menu at all.
        .frame(width: showsLabel ? metrics.cellWidth : metrics.iconSize,
               height: showsLabel ? metrics.cellHeight : metrics.iconSize,
               alignment: .top)
        .accessibilityLabel(title)
        .homeIconMoveActions(for: item, isEnabled: !isRecent)

        // Keep the same views attached in and out of edit mode. Switching
        // between `content.contextMenu { ... }` and plain `content` made
        // SwiftUI rebuild the whole icon when edit mode began, which recreated
        // the folder glass and flashed its edges. The menu items simply go
        // empty during edit mode; the icon's drag gesture still wins the
        // first move.
        //
        // One mechanism for every icon, dock and pages alike, as
        // SpringBoard has the one SBIconView in both places: the
        // button itself carries the SwiftUI `contextMenu`, so the
        // preview the system lifts is this icon's own view, cut to
        // `previewShape`, raised and grown by the system while it
        // hides the icon in its place and hands it back as the
        // dismissal lands -- no second preview view is built,
        // targeted or hidden by hand, so no ghost can rise over an
        // icon that never moved, and the menu is anchored to the
        // view that was pressed. The subtree's explicit identity
        // is this icon's alone (`menuIdentity`), so no other
        // icon's interaction or menu is ever reused for it.
        //
        // A dock cell adds nothing to this mechanism: no press
        // reporting, no probe view, no interaction shape of its
        // own beyond the icon content's `.rect` above. Each of
        // those stood here at some point to feed or shape the
        // menu from outside, and each was a way for the menu
        // presented to lag the icon pressed; the pages' plain
        // mechanism, which never had them, presents the pressed
        // icon's menu at once, so the dock uses it untouched.
        return button
            .buttonStyle(HomeIconButtonStyle())
            .contentShape(.contextMenuPreview, previewShape)
            // The icon keeps the desktop's dark environment, named
            // again inside; the system's menu follows Settings >
            // Appearance (see SystemAppearance).
            .environment(\.colorScheme, .dark)
            .contextMenu { menuItems }
            .homeChosenColorScheme()
            // Lets the icon be dragged out of its menu, which starts
            // edit mode. UIKit draws nothing under the finger: the
            // Home Screen's own lifted icon follows it, through
            // HomeIconDropDelegate. Whether a recent app has this is
            // fixed; edit mode no longer swaps the modifier out, and
            // neither does the dock's folder/search gate, which
            // empties the provider instead (`menuDragItem`).
            .modifier(HomeIconMenuDrag(isEnabled: !isRecent, provider: menuDragItem))
            .highPriorityGesture(editGesture,
                                 including: model.isEditing && !isRecent && !isDockGated ? .all : .subviews)
            .id(menuIdentity)
            .onChange(of: isHeld) { wasHeld, isHeld in
                if wasHeld && !isHeld {
                    model.iconReleased(item)
                }
            }
            // The badge sits over the icon, outside the drag gesture, so a tap on
            // it isn't taken for the start of a drag.
            // A folder's corner resizes it into its large tile and back, as a
            // widget's does, so it carries the same handle in edit mode.
            .overlay(alignment: .topLeading) {
                if model.isEditing && item.isFolder && !isLifted {
                    let side = metrics.iconSize
                    HomeWidgetResizeHandle(size: CGSize(width: side, height: side),
                                           cornerRadius: metrics.iconCornerRadius) { finger, _ in
                        model.folderResizeChanged(item, finger: finger)
                    } onEnd: {
                        model.folderResizeEnded(item)
                    }
                    .offset(x: iconLeft)
                }
            }
            // The one badge that waits: the icon whose menu Edit Home Screen
            // was picked from. This overlay is outside the `contextMenu`
            // above, so the system neither lifts nor hides it with the icon
            // -- shown as edit mode starts, it faded in at the icon's place
            // while the platter was still morphing back over it, and the
            // platter is the system's own container, presented above
            // everything here, so no order inside the cell can put the badge
            // over it:
            // the part of the badge overlapping the icon read as the badge
            // slipped under the icon, then back on top as the platter left.
            // So it is held with the icon's wobble, on the same hand-back
            // the closing menu already reports (see
            // `beginEditingAfterMenu`) -- no second timer or poll -- and
            // fades in on top of the icon the system has just handed back,
            // which is the first moment anything here can be over it. Every
            // other badge, and this one in edit mode started any other way,
            // arrives exactly as before.
            .overlay(alignment: .topLeading) {
                Group {
                    if model.isEditing && model.isRemovable(item) && !isLifted && !isBadgeHeldForHandBack {
                        HomeMinusBadge(title: title, action: requestRemoval)
                            .scaleEffect(contentScale)
                            .position(x: iconLeft + HomeDesign.minusBadgeInset * contentScale, y: HomeDesign.minusBadgeInset * contentScale)
                    }
                }
                // The hand-back is a plain state change in the watch, with no
                // animation of its own, so the badge's fade is asked for
                // here, on the hold alone: the same mode change the rest of
                // the screen's badges arrived with, and nothing else in the
                // cell is animated by it.
                .animation(HomeDesign.modeChange, value: isBadgeHeldForHandBack)
            }
            .homeJiggle(isActive: model.isEditing && isOnScreen && !reduceMotion && !isLifted, seed: jiggleSeed, anchor: iconAnchor, ramp: jiggleRamp)
            // An open folder's icon hides, but its desktop name stays put; the
            // folder's tile only hides its own artwork in HomeFolderIcon.
            .opacity(isLifted || isFormingGhost ? 0 : 1)
            // HomeLiftedIcon's copy takes the icon's place in the same spot and
            // look, and an open folder's view zooms out of its icon and back into
            // it, so the icon hides and comes back at once, with no fade.
            .animation(nil, value: isLifted)
            .animation(nil, value: isFormingGhost)
            .animation(nil, value: isOpenFolder)
            .onDisappear {
                if isHeld { model.iconReleased(item) }
            }
            .accessibilityHidden(isLifted || isFormingGhost)
    }

    /// This icon's long-press menu, empty while editing unless the icon is
    /// being dragged out of its menu, for the reason where it is attached,
    /// and empty for a dock icon while a folder or search stands over the
    /// Home Screen (`isDockGated`), so the reachable dock opens no menu
    /// then. The menu's identity is this cell's alone (`identity`,
    /// namespaced by the place it stands in), and its content is
    /// built from this cell's item and app, so the menu presented is the
    /// pressed icon's -- Settings' and Sources' in the dock included.
    @ViewBuilder
    private var menuItems: some View {
        if !isDockGated,
           !model.isEditing || model.isMenuDragging || model.keepsClosingMenuActions {
            HomeIconMenu(item: item, app: app, isRecent: isRecent)
                .environment(model)
                .environment(\.prefersDarkAppIcons, darkModeIcon)
                .id(menuIdentity)
                .onAppear {
                    if isDock {
                        HomeDockMenuLog.log("menu identity=\(menuIdentity) item=\(item.id) isRecent=\(isRecent)")
                    }
                }
        }
    }

    /// The icon's name, which VoiceOver reads even in the dock, where it
    /// doesn't show.
    private var title: String {
        model.title(of: item)
    }

    /// Whether this is a folder's icon while the folder is open over the Home
    /// Screen, or zooming back into it. A folder an icon is being dragged out
    /// of has gone back into its icon, which shows again.
    private var isOpenFolder: Bool {
        guard case .folder(let id) = item, id == model.openFolderID else {
            return false
        }
        return model.isFolderShown || model.drag == nil
    }

    /// The icon's center in this view, which it grows and shrinks and
    /// jiggles around.
    private var iconAnchor: UnitPoint {
        showsLabel ? UnitPoint(x: 0.5, y: metrics.iconSize / 2 / metrics.cellHeight) : .center
    }

    /// How big the icon shows while a dragged icon hovers over it to go in: a
    /// folder grows to take it, and an app or Settings shrinks into the glass
    /// of the folder the two would make.
    /// The lifted long-press preview of this icon; the Sources icon enlarges
    /// its shape to keep its update badge whole.
    private var previewShape: HomeIconPreviewShape {
        // Read without creating the monitor: while the built-in
        // add-on is off the update check does not run, and a
        // preview shape must not bring it into being.
        let badgeCount = item == .sources
            ? (NCSourceUpdateMonitor.sharedIfCreated?.badgeCount ?? 0) : 0
        return HomeIconPreviewShape(iconSize: metrics.iconSize,
                                    cornerRadius: metrics.iconCornerRadius,
                                    badgeCount: badgeCount)
    }

    private func mergeScale(_ isMergeTarget: Bool) -> Double {
        guard isMergeTarget else {
            return 1
        }
        return item.isFolder ? HomeDesign.mergeFolderScale : HomeDesign.mergeIconScale
    }

    /// The glass of the folder an app or Settings would make with the icon
    /// hovering over it, grown out behind the icon.
    private var newFolderGlass: some View {
        let size = metrics.iconSize * HomeDesign.mergeTileScale
        return Color.clear
            .frame(width: size, height: size)
            .homeFolderGlass(cornerRadius: metrics.iconCornerRadius * HomeDesign.mergeTileScale)
            // Centered on the icon, which sits at the top of this view.
            .offset(y: (metrics.iconSize - size) / 2)
            .transition(.scale(scale: 1 / HomeDesign.mergeTileScale).combined(with: .opacity))
    }

    /// Where the icon's left edge is in this view.
    private var iconLeft: Double {
        showsLabel ? (metrics.cellWidth - metrics.iconSize) / 2 : 0
    }

    /// A number that stays the same for this icon, so it always jiggles its
    /// own way, and a recent app other than the app's own icon does.
    private var jiggleSeed: Int {
        let seed = item.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
        return isRecent ? seed ^ 0x5A5A : seed
    }

    /// The namespace the icon is the source of its screen's zoom in: an
    /// app's or Settings' own icon, unless its screen opened from its place
    /// among the dock's recent apps, which is the source then, so only one
    /// icon at a time is.
    private var zoomSourceNamespace: Namespace.ID? {
        return isRecent == (model.zoomsFromRecent == item) ? zoomNamespace : nil
    }

    /// What a finger on an icon does in edit mode: holding it for a moment
    /// picks it up, and a quick tap opens a folder, as on iOS. The tap runs
    /// alongside the hold, since neither the button underneath nor a tap
    /// waiting on the hold hears a finger the hold had when it lifts. A
    /// quick swipe fails both, so it turns the page instead.
    private var editGesture: some Gesture {
        editDrag.simultaneously(with: TapGesture().onEnded(tappedWhileEditing))
    }

    /// Opens a folder tapped in edit mode. A folder held long enough to be
    /// picked up opens when let go instead, through iconReleased, which the
    /// tap that ends that hold leaves alone. Tapped while another finger
    /// holds an icon, the icon joins it, to be moved together, as on iOS.
    private func tappedWhileEditing() {
        if let drag = model.drag, drag.item != item {
            model.joinDrag(item)
            return
        }
        guard !isHeld, model.drag == nil, model.openFolderID == nil else {
            return
        }
        open()
    }

    /// In edit mode an icon is picked up as soon as the finger moves past the
    /// tap slop, with no hold delay that could fail and leave a drag stuck.
    private var editDrag: some Gesture {
        DragGesture(minimumDistance: HomeDesign.tapSlop,
                    coordinateSpace: .named(HomeDesign.coordinateSpace))
            .updating($isHeld) { _, isHeld, _ in
                isHeld = true
            }
            .onChanged { value in
                model.dragChanged(item, finger: value.location, start: value.startLocation)
            }
            // Also end on the gesture's own end, so a release isn't lost if
            // the gesture state resets without reporting it.
            .onEnded { _ in
                model.iconReleased(item)
            }
    }

    private func menuDragItem() -> NSItemProvider {
        // A dock icon under a folder or search offers no drag
        // out of a menu it cannot open: the empty provider
        // carries no icon type, so the drop delegate never
        // takes it and no drag begins, without swapping the
        // `onDrag` modifier out from under the icon.
        guard !isDockGated else { return NSItemProvider() }
        return model.menuDragProvider(for: item)
    }

    private func open() {
        // Tapping an icon that is updating toggles pause via its overlay;
        // a tap on its label must not launch the half-replaced app.
        if let job = queueUpdateJob, job.phase == .downloading {
            if job.download.isPaused { job.download.resumeDownload() } else { job.download.pauseDownload() }
            return
        }
        if isUpdatingHere {
            let download = installCoordinator.downloadHelper
            if download.isDownloading {
                if download.isPaused { download.resumeDownload() } else { download.pauseDownload() }
            }
            return
        }
        if isRecent {
            model.openRecent(item)
        } else {
            model.open(item)
        }
    }

    private func requestRemoval() {
        model.requestRemoval(of: item)
    }
}

/// Lets an icon be dragged out of its menu, unless it's one of the iPad
/// dock's recent apps, which aren't moved.
private struct HomeIconMenuDrag: ViewModifier {
    let isEnabled: Bool
    let provider: () -> NSItemProvider

    func body(content: Content) -> some View {
        if isEnabled {
            content.onDrag(provider) {
                Color.clear.frame(width: 1, height: 1)
            }
        } else {
            content
        }
    }
}

/// The iOS-style download/install pie drawn over the existing icon of an app
/// being updated. Tapping during download pauses/resumes; a long press offers
/// cancellation. Signing/installing cannot be interrupted.
struct HomeIconUpdateProgress: View {
    let metrics: HomeMetrics
    @ObservedObject var download: DownloadHelper
    /// Queued behind the serial install pump: show an indeterminate spinner.
    var isWaiting: Bool = false
    /// Install fraction while this job signs; nil uses the global progress.
    var installProgressOverride: Double? = nil
    /// Cancel this specific job; nil cancels the legacy active download.
    var onCancel: (() -> Void)? = nil
    /// A download stands before this install, so the pie is the one
    /// continuous fraction (HomeInstallProgress), as a new app's is.
    /// Queue jobs always; the legacy path latches it below.
    var includesDownload: Bool = false

    @Environment(AppLaunchCoordinator.self) private var coordinator
    @State private var askCancel = false
    @State private var sawDownload = false

    private var progress: Double {
        HomeInstallProgress.combined(
            isDownloading: download.isDownloading,
            download: Double(download.downloadProgress),
            isWaiting: isWaiting,
            install: installProgressOverride ?? Double(coordinator.installProgress),
            includesDownload: includesDownload || sawDownload
        )
    }

    var body: some View {
        ZStack {
            HomeProgressPie(progress: progress, cornerRadius: metrics.iconCornerRadius)

            // The spinner is the queue's alone, over the dimmed pie
            // standing where the download left it — the same waiting
            // a new app shows. Installing has a moving wedge and
            // needs no spinner arguing with it.
            if isWaiting {
                ProgressView().controlSize(.small).tint(.white)
            } else if download.isDownloading {
                Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: metrics.iconSize * 0.2, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(radius: 2)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            guard download.isDownloading else { return }
            if download.isPaused { download.resumeDownload() } else { download.pauseDownload() }
        }
        .onLongPressGesture(minimumDuration: 0.5) {
            guard download.isDownloading || isWaiting else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            askCancel = true
        }
        .confirmationDialog(
            "nc.install.cancelTitle".loc,
            isPresented: $askCancel,
            titleVisibility: .visible
        ) {
            Button("nc.install.cancelDownload".loc, role: .destructive) {
                if let onCancel { onCancel() } else { coordinator.cancelActiveDownload() }
            }
            Button("lc.common.cancel".loc, role: .cancel) {}
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("nc.home.updating".loc)
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
        .onAppear { if download.isDownloading { sawDownload = true } }
        .onChange(of: download.isDownloading) { _, downloading in
            if downloading { sawDownload = true }
        }
    }
}
