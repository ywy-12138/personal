//
//  HomeIconCell.swift
//  LiveContainerSwiftUI
//

import SwiftUI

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

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var installCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isHeld = false
    /// Whether a finger is on a dock icon's invisible menu trigger, which
    /// darkens the icon under it as the icon's own button would.
    @State private var isDockPressed = false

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

        let button = Button(action: open) {
            HomeIconContent(
                item: item,
                app: app,
                metrics: metrics,
                showsLabel: showsLabel,
                darkModeIcon: darkModeIcon,
                zoomNamespace: zoomSourceNamespace,
                hidesFolderTile: isOpenFolder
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
                        onCancel: { installCoordinator.cancelJob(job.bundleID) }
                    )
                    .frame(width: metrics.iconSize, height: metrics.iconSize)
                } else if isUpdatingHere {
                    HomeIconUpdateProgress(metrics: metrics,
                                           download: installCoordinator.downloadHelper)
                        .frame(width: metrics.iconSize, height: metrics.iconSize)
                }
            }
        }
        .buttonStyle(HomeIconButtonStyle())
        // A dock icon's touches land on its invisible menu trigger below,
        // never on this button, so the trigger's press darkens it here by
        // the same amount HomeIconButtonStyle darkens a page icon.
        .brightness(isDockPressed ? -0.3 : 0)
        // The bounds the context menu lifts are exactly what is drawn: an
        // icon with its name on a page, the bare icon in the dock, as a
        // folder's and a widget's menus lift only their tile (their names
        // are overlays, outside the tile's bounds). Reserving an empty
        // label's height under a dock icon did the opposite of anchoring
        // it: the dock icon itself ends just inside the bottom safe area
        // (2.7 points inside it on a 402x874 screen), but the label-tall
        // cell reached 16.6 points past it, and the system clamps the
        // whole lifted preview back inside the safe area, so the icon
        // visibly jumped up out of its slot when its menu opened.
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
        // first move. Which branch an icon takes never changes either: a
        // dock icon has no name wherever it sits in the dock, and a page
        // icon always has one.
        return Group {
            if showsLabel {
                button
                    .contentShape(.contextMenuPreview, previewShape)
                    .contextMenu { menuItems }
                    // Lets the icon be dragged out of its menu, which starts
                    // edit mode. UIKit draws nothing under the finger: the
                    // Home Screen's own lifted icon follows it, through
                    // HomeIconDropDelegate. Whether a recent app has this is
                    // fixed; edit mode no longer swaps the modifier out.
                    .modifier(HomeIconMenuDrag(isEnabled: !isRecent, provider: menuDragItem))
            } else {
                // The dock, the only place an icon shows no name. Its menu
                // hangs on an invisible trigger over the icon, never on
                // the icon itself; see dockMenuTrigger.
                button.overlay { dockMenuTrigger }
            }
        }
        .highPriorityGesture(editGesture, including: model.isEditing && !isRecent ? .all : .subviews)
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
                .transition(HomeWidgetResizeHandle.transition(size: CGSize(width: side, height: side),
                                                              cornerRadius: metrics.iconCornerRadius))
            }
        }
        .overlay(alignment: .topLeading) {
            if model.isEditing && model.isRemovable(item) && !isLifted {
                HomeMinusBadge(title: title, action: requestRemoval)
                    .scaleEffect(contentScale)
                    .position(x: iconLeft + HomeDesign.minusBadgeInset * contentScale, y: HomeDesign.minusBadgeInset * contentScale)
            }
        }
        .homeJiggle(isActive: model.isEditing && isOnScreen && !reduceMotion && !isLifted, seed: jiggleSeed, anchor: iconAnchor)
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
            isDockPressed = false
            if isHeld { model.iconReleased(item) }
        }
        .accessibilityHidden(isLifted || isFormingGhost)
    }

    /// This icon's long-press menu, empty while editing unless the icon is
    /// being dragged out of its menu, for the reason where it is attached.
    @ViewBuilder
    private var menuItems: some View {
        if !model.isEditing || model.isMenuDragging {
            HomeIconMenu(item: item, app: app, isRecent: isRecent)
                .environment(model)
                .environment(\.prefersDarkAppIcons, darkModeIcon)
        }
    }

    /// The invisible button a dock icon's touches land on, carrying the
    /// very same system context menu and drag out of it that a page icon
    /// carries on itself.
    ///
    /// On the icon itself the menu cannot leave it where it is. The system
    /// hides the pressed view and shows a lifted copy of it, laid out
    /// inside the safe area with padding of its own around it, and a dock
    /// icon ends 2.7 points inside the bottom safe area on a 402x874
    /// screen, so the copy is always pushed up out of the slot. Nothing
    /// public opts out of that layout: SwiftUI's context menu and UIKit's
    /// UIContextMenuInteraction alike expose no margins, anchor or clamp
    /// switch, a targeted preview is laid out by the same platter, and
    /// padding inside the preview is clamped with it -- padding under the
    /// icon only raises the icon by that much more, and a preview cropped
    /// shorter than the icon clips the icon to the crop. A `Menu` with a
    /// primary action was tried on device and the icon vanished on a hold:
    /// unlike a context menu, a button menu does not own the drag
    /// interaction beside it, so the drag's own lift hid the icon and drew
    /// its clear one-point preview in its place. Drawing the menu by hand
    /// would mean a second copy of every item -- the container picker, the
    /// toggles, the More Options and lock submenus -- that drifts from the
    /// page icons' menu and never quite looks like the system's.
    ///
    /// So the system is given nothing to move. What it hides, lifts and
    /// clamps here is a clear button the icon's exact size and shape, and
    /// the icon under it is not part of the interaction at all: it stays
    /// drawn in its slot, unmoved, while the same menu opens above it --
    /// the clamped clear copy only puts the menu a little higher than the
    /// slot, as it did when the copy was the icon. A tap opens the app and
    /// darkens the icon while the finger is down, the drag out of the menu
    /// is on the same view as the menu, as it is on a page, so the system
    /// still hands the hold from the menu to the drag, and edit mode's
    /// gesture, attached outside all of this, is untouched. No custom
    /// preview: the default one is the trigger itself, clear corners and
    /// all, where a preview view of our own may be given a platter
    /// background. What the system draws around a clear preview -- any
    /// shadow of its shape, any dimming of what is behind the menu -- is
    /// its own business and wants the device; the icon cannot move or
    /// vanish either way, since nothing here ever hides it.
    private var dockMenuTrigger: some View {
        Button(action: open) {
            Color.clear
                .frame(width: metrics.iconSize, height: metrics.iconSize)
                .contentShape(.rect)
        }
        .buttonStyle(HomeDockIconButtonStyle(isPressed: $isDockPressed))
        .contentShape(.contextMenuPreview, previewShape)
        .contextMenu { menuItems }
        .modifier(HomeIconMenuDrag(isEnabled: !isRecent, provider: menuDragItem))
        // An app being updated keeps its own touches: its progress pie
        // pauses on a tap and offers cancellation on a hold, and it has
        // no menu worth opening over a half-replaced app.
        .allowsHitTesting(!isUpdatingHere)
        // The icon under it is the button VoiceOver reads and opens.
        .accessibilityHidden(true)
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
        let badgeCount = item == .sources ? NCSourceUpdateMonitor.shared.badgeCount : 0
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
        model.menuDragProvider(for: item)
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

/// A dock icon trigger's button style: it draws nothing of its own and
/// only reports whether the finger is on it, so the icon under it can
/// darken as a page icon's own button darkens it.
private struct HomeDockIconButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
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

    @Environment(AppLaunchCoordinator.self) private var coordinator
    @State private var askCancel = false

    private var progress: Double {
        if download.isDownloading {
            return Double(download.downloadProgress)
        }
        if isWaiting { return 0 }
        return installProgressOverride ?? Double(coordinator.installProgress)
    }

    var body: some View {
        ZStack {
            HomeProgressPie(progress: progress, cornerRadius: metrics.iconCornerRadius)

            if download.isDownloading {
                Image(systemName: download.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: metrics.iconSize * 0.2, weight: .heavy))
                    .foregroundStyle(.white.opacity(0.92))
                    .shadow(radius: 2)
            } else {
                ProgressView().controlSize(.small).tint(.white)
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
        .accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
    }
}
