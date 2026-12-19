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
    /// Whether this dock icon's long-press menu is on screen, which grows
    /// the real icon in its slot as the system's platter would have grown
    /// its lifted copy; see HomeDockContextMenuWatcher.
    @State private var isDockMenuLifted = false
    /// Watches for that menu coming and going, one press at a time.
    @State private var dockMenuWatcher = HomeDockContextMenuWatcher()

    /// How much a dock icon grows while its menu is open, about what the
    /// system's platter grew it by before the menu moved to the invisible
    /// trigger, and the spring it grows and shrinks with, timed to the
    /// menu's own morph.
    private static let dockMenuLiftScale = 1.15
    private static let dockMenuLift = Animation.spring(duration: 0.38, bounce: 0.22)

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
        // Only a dock icon grows itself for its menu: a page icon is the
        // system's own preview and its platter already grows it.
        let isDockLifted = !showsLabel && isDockMenuLifted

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
        // The growth the platter used to give a dock icon, given back to
        // the real icon around its own center, so it grows where it sits
        // and is never clamped up out of its slot: the system still lifts
        // only the clear trigger over it (attached later, so this scale
        // doesn't touch it), and HomeDockContextMenuWatcher says when the
        // menu is there. No shadow of our own: the icon is still in the
        // glass, not floating over the screen, and a shadow modifier on
        // every icon would cost the pages an offscreen pass for nothing.
        .scaleEffect(isDockLifted ? Self.dockMenuLiftScale : 1)
        .animation(reduceMotion ? nil : Self.dockMenuLift, value: isDockMenuLifted)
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
        // A finger landing on a dock icon's trigger is the one moment its
        // menu can be about to open, so the watching for it starts and
        // ends with that press. Edit mode has no menu to grow for -- its
        // items are empty -- and neither has an icon being updated, whose
        // trigger takes no touches at all.
        .onChange(of: isDockPressed) { _, pressed in
            if pressed {
                guard !showsLabel, !model.isEditing else { return }
                isDockMenuLifted = false
                dockMenuWatcher.pressBegan { lifted in
                    isDockMenuLifted = lifted
                }
            } else {
                dockMenuWatcher.pressEnded()
            }
        }
        // Dragging the icon out of its menu, or Edit Home Screen in it,
        // ends the menu's watch here rather than when the system finishes
        // taking the menu away: the lifted copy following the finger, or
        // the jiggling icon, is never left grown.
        .onChange(of: model.isEditing) { _, editing in
            if editing { endDockMenuLift() }
        }
        .onChange(of: isLifted) { _, lifted in
            if lifted { endDockMenuLift() }
        }
        // Grown, the icon draws over its neighbours and the glass.
        .zIndex(isDockLifted ? 1 : 0)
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
            endDockMenuLift()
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

    /// Stops watching for a dock icon's menu and puts the icon back to its
    /// own size, for the ways a menu can end other than being dismissed.
    private func endDockMenuLift() {
        dockMenuWatcher.stop()
        isDockMenuLifted = false
    }
}

/// Says when a dock icon's system context menu is on screen, so the real
/// icon can grow in its slot while it is, the growth the platter gave the
/// icon back when the menu hung on the icon itself (and pushed it up out
/// of the dock; see HomeIconCell.dockMenuTrigger).
///
/// SwiftUI's `contextMenu` reports none of this. Its items are turned into
/// a `UIMenu`, so an `onDisappear` on them never runs when the menu is
/// dismissed by a tap outside it. A custom preview would appear and
/// disappear with the menu, but a preview is laid out by the platter as
/// content of its own -- moved and sized by the system, and given a
/// background where ours is clear -- which is the very layout the
/// invisible trigger exists to keep away from the icon, and it would move
/// the menu besides. UIKit's `UIContextMenuInteraction` delegate does
/// report it (`contextMenuInteractionWillPresent` and
/// `contextMenuInteractionDidEnd`), but only for a menu built as a
/// `UIMenu`: there is no way to hand it the SwiftUI one, so the dock's
/// menu would become a second copy of HomeAppMenu -- the container
/// picker, the toggles, the More Options and lock submenus -- drifting
/// from the page icons', and its drag would have to be rebuilt as a
/// `UIDragInteraction` beside it. A long-press gesture of our own running
/// alongside could say when the hold lands, but nothing about the menu
/// going away, and it would compete with the menu's and the drag's own
/// recognizers for the same finger.
///
/// What is left, and what this does, is watch the windows for the menu the
/// system itself puts there, starting from the one moment this icon's
/// menu can be about to open: a finger landing on its trigger. Only one
/// context menu is ever on screen, and while one is, no icon under it
/// takes a press, so a menu appearing during this press -- or in the
/// moment after it, since the system cancels the button's press as it
/// presents -- is this icon's. The menu is recognised by name only, the
/// container view the system adds to the window or the controller it
/// presents with a context-menu presentation controller, and nothing is
/// ever read from either but whether it is there and whether it is being
/// dismissed, which is what lets the icon start shrinking with the menu's
/// own morph back instead of after it. If a future system names them
/// something else, this simply never sees a menu: the icon stays its own
/// size, exactly as it did before this existed, and the menu, the tap,
/// the drag out of it and edit mode are untouched either way, since
/// nothing here touches the interaction at all.
///
/// The watching is short and bounded: it runs only from a press on a dock
/// icon, gives up soon after the finger leaves without a menu (a tap, a
/// hold slid off the icon), and ends when the menu does. Checking is a
/// walk of each window's top two levels of subviews and its presented
/// controllers, a few dozen views, not the Home Screen under them.
private final class HomeDockContextMenuWatcher {
    private var task: Task<Void, Never>?
    private var isPressed = false
    private var onLiftChange: ((Bool) -> Void)?

    /// A finger landed on the trigger: watch for this press's menu, and
    /// report it arriving and going through `onLiftChange`.
    func pressBegan(onLiftChange: @escaping (Bool) -> Void) {
        stop()
        self.onLiftChange = onLiftChange
        isPressed = true
        task = Task { @MainActor [weak self] in
            await self?.watch()
        }
    }

    /// The finger left the trigger, or the system cancelled the press as
    /// it presented the menu. The watch goes on a little longer for the
    /// second of those, then gives up.
    func pressEnded() {
        isPressed = false
    }

    /// Ends the watch without reporting anything: whoever stopped it puts
    /// the icon back to its own size itself.
    func stop() {
        task?.cancel()
        task = nil
        isPressed = false
    }

    @MainActor
    private func watch() async {
        // How often the windows are checked, and the bounds on the wait:
        // a menu follows a cancelled press within a frame or two, so
        // most of a second is generous, and no hold, however long an
        // accessibility setting stretches it, is watched for ever.
        let interval = 0.02
        var waited = 0.0
        var sinceRelease = 0.0

        while Self.menuState() != .present {
            try? await Task.sleep(for: .milliseconds(20))
            if Task.isCancelled { return }
            waited += interval
            if !isPressed { sinceRelease += interval }
            if waited > 10 || sinceRelease > 0.7 { return }
        }
        onLiftChange?(true)

        while Self.menuState() == .present {
            try? await Task.sleep(for: .milliseconds(20))
            if Task.isCancelled { return }
        }
        onLiftChange?(false)
    }

    private enum MenuState {
        case absent, present, dismissing
    }

    /// Whether the system's context menu is in any window: the controller
    /// it presents, which also says when it is being dismissed, or the
    /// container view it adds to the window itself. All of the app's
    /// windows are asked, since multitasking has several and the desktop
    /// is not always the key one.
    @MainActor
    private static func menuState() -> MenuState {
        var sawContainer = false
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            for window in scene.windows {
                var controller = window.rootViewController?.presentedViewController
                while let presented = controller {
                    let presentation = presented.presentationController
                        .map { NSStringFromClass(type(of: $0)) } ?? ""
                    if NSStringFromClass(type(of: presented)).contains("ContextMenu")
                        || presentation.contains("ContextMenu") {
                        return presented.isBeingDismissed ? .dismissing : .present
                    }
                    controller = presented.presentedViewController
                }
                for subview in window.subviews {
                    if isMenuContainer(subview) || subview.subviews.contains(where: isMenuContainer) {
                        sawContainer = true
                    }
                }
            }
        }
        return sawContainer ? .present : .absent
    }

    private static func isMenuContainer(_ view: UIView) -> Bool {
        NSStringFromClass(type(of: view)).contains("ContextMenuContainer")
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
