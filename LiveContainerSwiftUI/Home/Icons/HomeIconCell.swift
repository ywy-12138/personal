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
    /// reports its press to the menu calibrator and is gated by
    /// a folder or search standing over the Home Screen; the
    /// menu mechanism itself is the pages' own either way.
    var isDock = false

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var installCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isHeld = false
    /// Keeps the system's own context-menu platter over this dock
    /// icon's slot, one press at a time; see
    /// HomeDockContextMenuCalibrator. Carried by every cell, started
    /// only by a dock cell's press.
    @State private var dockMenuCalibrator = HomeDockContextMenuCalibrator()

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
        // screen-sized frame. Even so the system lays the lifted
        // platter out inside the safe area, which pushes a dock
        // icon about 18 points up out of its slot; the calibrator
        // below undoes part of that clamp on the presented menu
        // itself, leaving the lift iOS's dock menu stands with.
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
        // A dock cell adds two things, neither drawn or touched,
        // and neither swapping the mechanism above: a button style
        // that darkens as HomeIconButtonStyle does and also says
        // when the finger lands, which is when the calibrator's
        // watch starts, and a clear probe view filling the slot,
        // which is how the calibrator knows where the slot is in
        // the window when the press begins. The probe sits outside
        // the `contextMenu`, so it stays in the slot while the
        // system lifts the icon out of it, and its frame is the
        // slot `dockPlaced` laid out, so its center is the slot's.
        // Which branch a cell takes never changes: `isDock` is
        // part of the cell's identity (`identity` is namespaced
        // by the place it stands in), so a dock cell is always
        // a dock cell and a page cell never gains either.
        //
        // The interaction shape is named here, at the level the
        // `contextMenu`, the menu drag and the edit gesture are
        // attached: exactly this cell's rect -- the icon in the
        // dock, the icon and its name on a page -- and nothing
        // larger or smaller. It was left to be derived, from the
        // artwork drawn inside the button and from the placement
        // frames around the cell (`dockPlaced` in the dock,
        // `position` on the pages and in folders, whose frames
        // overlap every neighbouring slot), so which icon a long
        // press belonged to was not decided by the cell that was
        // pressed alone, and a dock Settings or Sources press
        // could be answered with an installed app's menu. The
        // folder and widget cells already name their shape this
        // way; the icon cell now does too. The preview shape
        // beside it is the separate `.contextMenuPreview` kind
        // and is untouched.
        return button
            // The press is reported straight to the calibrator by
            // the button style, never through cell state: writing
            // state as the finger lands -- and again as the system
            // cancels the press to present the menu -- rebuilt this
            // cell and its `contextMenu` content in the very moments
            // the system was building the menu to present, so it
            // presented the menu it already had (the previous
            // icon's, checkmarks and all) and swapped this icon's
            // in late, with the icon jumping as the subtree was
            // rebuilt under the morph. Edit mode has no menu and
            // neither does a dock gated by a folder or search, so
            // no watch starts for a menu that cannot open.
            .modifier(HomeDockPressStyle(
                isDock: isDock,
                canOpenMenu: !model.isEditing && !isDockGated,
                calibrator: dockMenuCalibrator
            ))
            .contentShape(Rectangle())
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
            .background {
                if isDock {
                    HomeDockIconProbe(calibrator: dockMenuCalibrator)
                }
            }
            .onChange(of: isHeld) { wasHeld, isHeld in
                if wasHeld && !isHeld {
                    model.iconReleased(item)
                }
            }
            // Dragging the icon out of its menu hands the platter to
            // the finger: the calibrator stops holding it over the
            // slot at once, leaving the shift it had as it was -- the
            // menu is on its way out and the Home Screen's own lifted
            // icon takes over -- and only watches for the menu to
            // leave the window, to put its container back as it found
            // it. Edit mode arriving any other way (Edit Home Screen
            // in the menu) is left alone: the menu morphs back into
            // the slot, and the followed shift gives itself back as it does.
            .onChange(of: model.isMenuDragging) { _, dragging in
                if dragging, isDock { dockMenuCalibrator.freeze(reason: "menu drag") }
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
                dockMenuCalibrator.stop()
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

/// The clear, untouched view filling a dock icon's slot, so the
/// calibrator can ask UIKit where the slot is in the window. A
/// GeometryReader would answer in SwiftUI's global space, which is the
/// scene's, not necessarily this window's once multitasking windows are
/// about; a real view converts exactly.
private struct HomeDockIconProbe: UIViewRepresentable {
    let calibrator: HomeDockContextMenuCalibrator

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isOpaque = false
        calibrator.probeView = view
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        calibrator.probeView = view
    }
}

/// Holds the system's own context menu over a dock icon's slot, undoing
/// nearly all of the safe-area clamp that lifts the platter out of the
/// dock: the icon stands in its slot and the menu just clears the dock's
/// glass, as iOS's dock menu does.
///
/// The menu is entirely the system's -- the real icon carries the same
/// `contextMenu` a page icon does -- so the platter's growth, glass,
/// shadow and morph are the system's own. What the system also does,
/// with no public opt-out in SwiftUI's menu or UIKit's
/// `UIContextMenuInteraction` (no margins, anchor or clamp switch; a
/// targeted preview is laid out by the same platter, and padding inside
/// the preview is clamped with it), is lay the lifted copy out inside
/// the safe area with padding of its own around it. A dock icon ends
/// 2.7 points inside the bottom safe area on a 402x874 screen, so the
/// grown platter is always pushed about 18 points up out of its slot,
/// and the menu with it. Moving the dock's layout to suit was ruled
/// out, an invisible trigger with the icon grown by hand under it never
/// looked like the platter, and a `Menu` lost the icon to the drag
/// interaction beside it.
///
/// So the presented menu is shifted back, by measurement rather than by
/// a guessed 18 points, and the shift follows the morph instead of
/// standing at its final value from the first frame. That final value
/// -- the bound -- is measured from the platter's model-layer center:
/// the model already stands where the morph is going, clamped about 18
/// points out of the slot, so the measured shift is the slot's center
/// recorded when the finger landed less that destination, and the bound
/// is that shift less `lift` on the clamp's own axis. Undoing the whole
/// clamp stood the icon back in its slot with the menu's bottom on the
/// dock glass's top edge -- on a 402x874 screen the platter's top 14.7
/// points below the glass's top and the menu ending where the glass
/// begins. `lift` was 9 for a while, half the clamp, because the
/// followed shift then saturated half-way through the morph and the
/// settle was the system's own spring alone; on device that still
/// stood the icon plainly raised out of the dock with a visible gap
/// between menu and glass. What actually kept the full undo jittering
/// was not the small bound but the feedback staying live through the
/// settle: every frame the spring fell back from its overshoot, the
/// shift gave some of itself back to pin the drawn center in the slot,
/// and the prediction error in that loop is the bounce. So the shift
/// now latches at the bound the first frame it saturates on the locked
/// bound and stands constant until dismissal, whatever `lift` is, and
/// `lift` itself is down to 2: the icon rises only that much at the
/// morph's end and the menu stands that much clear of the glass.
/// The icon's size is not touched -- the preview shape and the platter's growth are the pages' own, measured
/// the same as iOS's -- only where the platter stands. A clamp no
/// larger than `lift` is left whole: the bound is nothing, nothing is
/// shifted, and the menu is exactly the system's, which is a dock the
/// clamp barely reaches (an iPad's) standing as iPadOS leaves it.
/// A shift locked by an earlier press of this icon in the same geometry is preset as the
/// bound's first candidate the moment the container is found, and the
/// first measured candidate is taken provisionally in that same
/// display-link callback, which runs before the frame renders, so no
/// drawn frame stands clamped while a second frame confirms it.
///
/// What is applied on any frame is not the bound but the part of it the
/// morph has earned: `followShift` measures where the platter is
/// actually drawn (its presentation layers), asks for the shift that
/// would put that drawn center in the slot, and bounds the answer
/// between nothing and the bound on each axis. At the morph's start
/// the platter still stands in the slot, so the shift is nothing; as
/// the system carries it up to the clamped destination the shift grows
/// to the bound and latches there, so the drawn center first stays
/// in the slot and then rises the last `lift` into its raised place
/// with the morph itself, instead of starting a bound's width below
/// the slot and rising into place -- which, with the full shift applied
/// from the first frame, was the jitter. Dismissal is the same walk
/// backwards once the model is seen back at the slot and the latch
/// releases: the shift stands at the bound while the drawn center
/// falls the first `lift`, then gives itself back to nothing as the
/// center returns to the slot, landing in the slot instead of a
/// clamp's width past it.
/// One mechanism both ways, so there is no separate release to start,
/// call off or get out of step with the presentation.
///
/// Following the drawn center is a feedback loop, and a frame late it
/// would jitter on its own, so the measurement is extrapolated: the
/// unshifted drawn center (the drawn center less the shift actually
/// on the container, so our own last shift is never mistaken for the
/// morph's motion) is sampled each frame, its velocity smoothed over
/// the last two samples, and the shift is aimed at where that center will be
/// when this frame renders (`targetTimestamp`), not where it was when
/// the link fired. The bound is what makes the extrapolation safe: a
/// spring overshooting its destination, a velocity spike from a
/// swapped platter, or a hitch between samples can only ever ask for
/// a shift between nothing and the bound, never past either end, and
/// a sample older than a few frames extrapolates nothing at all. The
/// container is the view shifted because it is the one view the
/// system is not animating: a frame or transform set on the platter
/// or the menu mid-morph would sit in the model under the system's
/// animation and only land, as a jump, when the animation ended. The
/// full-screen backdrop in the container is shifted back by the same
/// amount, so the dimming and the tap-to-close area still cover the
/// whole screen and no undimmed strip opens at the top. Both axes are
/// held, which is the same clamp on a landscape dock's trailing edge
/// and on a dock's end icons, not only the bottom.
///
/// The private hierarchy is found by name where it can be and by shape
/// where it cannot, in tiers, so a rename degrades rather than breaks:
/// a presented controller or container view named for the context menu,
/// then any large context-menu view; a platter-named view of about the
/// icon's size near the slot, then a preview-named one, then any
/// shallow icon-sized square near the slot that is not inside the menu's
/// list. If nothing is found, or the slot cannot be measured, nothing
/// is touched at all and the menu is exactly the system's, clamp and
/// all. Every outcome is written to the [LCNav] log -- what was found,
/// the shift it settled at, or the hierarchy that defeated the search
/// -- since none of this can be seen from anywhere but the device.
///
/// The platter is handed back the moment it is no longer the menu's:
/// dragging the icon out of its menu freezes the shift where it is
/// (HomeIconCell says so, and a shift asked to grow past what any clamp
/// could need freezes itself, for a drag the model has not heard of
/// yet), after which the link only waits for the container to leave the
/// window and then restores every transform it set, in case the system
/// presents the next menu in the same container. A tap, a hold slid off
/// the icon and edit mode never get as far as a container, and the watch
/// gives up soon after the finger leaves. Nothing here takes a touch,
/// so the tap, the menu's own items, the drag out of it and edit mode's
/// gesture are untouched whatever the search finds.
@MainActor
private final class HomeDockContextMenuCalibrator: NSObject {
    /// The clear view in the slot; see HomeDockIconProbe.
    weak var probeView: UIView?

    private var displayLink: CADisplayLink?
    private weak var sourceWindow: UIWindow?
    /// The slot's center in the source window, as the finger landed --
    /// fixed for the press, so jiggle or a reflow behind the menu cannot
    /// move the target.
    private var slotCenter = CGPoint.zero
    private var iconSize: CGFloat = 0
    private var pressedAt: CFTimeInterval = 0
    private var pressEndedAt: CFTimeInterval?

    private weak var container: UIView?
    private weak var platter: UIView?
    private var containerSeenAt: CFTimeInterval = 0
    private var didDumpHierarchy = false
    private var containerBase = CGAffineTransform.identity
    /// The container's full-screen backdrop views and the transforms
    /// they were found with, held strongly only until cleanup.
    private var backdrops: [(view: UIView, base: CGAffineTransform)] = []
    private var appliedShift = CGPoint.zero
    private var peakShift = CGPoint.zero
    /// The bound this press positioned on its first frames (see
    /// above), or nil while it is still being positioned. Once set it
    /// never changes for this platter: frames follow the morph
    /// between nothing and it, they do not re-aim it.
    private var lockedShift: CGPoint?
    /// A candidate bound -- preset from an earlier press, or seen on
    /// one frame and already bounding the followed shift
    /// provisionally -- waiting to be confirmed unchanged by a
    /// measurement before it locks.
    private var pendingShift: CGPoint?
    /// The bound an earlier press of this icon locked, and the
    /// geometry it was locked in: slot, icon size, window size and
    /// safe-area insets. Kept across presses (this calibrator is the
    /// cell's own, for the cell's life) so the next press can preset
    /// it as the first candidate the moment the container is found,
    /// before the menu's first frame; the measurement then confirms or
    /// corrects it in that same tick. A different geometry -- the
    /// icon moved, the window resized or rotated, the insets changed
    /// -- presets nothing and is measured from nothing, as before.
    private var rememberedShift: CGPoint?
    private var rememberedGeometry: Geometry?
    /// This press's geometry, recorded as the finger landed.
    private var pressGeometry: Geometry?
    /// The remembered shift is preset as the bound's first candidate
    /// and not yet confirmed by a measurement. Nothing is applied for
    /// it yet: at the morph's start the shift that follows the
    /// platter is nothing, and the first measurement applies the
    /// followed part of the bound in the same tick.
    private var didPresetShift = false
    /// The platter's unshifted drawn center at the last followed
    /// frame and when it was sampled, for the velocity the next
    /// frame's shift is extrapolated by (see above). Cleared whenever
    /// the platter or container is swapped, so a new platter's first
    /// frame extrapolates from nothing rather than from the old
    /// platter's last place.
    private var previousUnshiftedCenter: CGPoint?
    private var previousSampleAt: CFTimeInterval = 0
    /// The followed shift has saturated on the locked bound and is
    /// latched there for the rest of the presentation: the morph's
    /// overshoot and settle then run on the system's spring alone,
    /// with no feedback giving shift back frame by frame -- the loop
    /// whose prediction error read as jitter when nearly the whole
    /// clamp is undone. Released only where dismissal is seen (the
    /// model back at the slot), so the walk back down is followed
    /// exactly as the walk up was, and cleared wherever the bound
    /// itself is dropped.
    private var shiftLatched = false
    /// The morph's velocity as last smoothed, for the extrapolation
    /// in `followShift`: a raw two-sample velocity carries each
    /// frame's presentation-layer noise whole into the shift, so it
    /// is averaged with the frame before. Reset with the samples.
    private var smoothedVelocity: CGPoint?
    /// Consecutive frames whose measured candidate was nothing while
    /// a preset bound stood: two of them withdraw the preset, so a
    /// container found during the highlight, before any clamp, is
    /// not held to a bound waiting for a menu that may not come.
    private var zeroCandidateFrames = 0

    /// Where a press stood, for telling whether a remembered shift
    /// was locked in the same geometry this press is in.
    private struct Geometry {
        var slot: CGPoint
        var iconSize: CGFloat
        var windowSize: CGSize
        var insets: UIEdgeInsets

        func matches(_ other: Geometry) -> Bool {
            abs(slot.x - other.slot.x) <= 0.5 && abs(slot.y - other.slot.y) <= 0.5
                && abs(iconSize - other.iconSize) <= 0.5
                && abs(windowSize.width - other.windowSize.width) <= 0.5
                && abs(windowSize.height - other.windowSize.height) <= 0.5
                && abs(insets.top - other.insets.top) <= 0.5
                && abs(insets.bottom - other.insets.bottom) <= 0.5
                && abs(insets.left - other.insets.left) <= 0.5
                && abs(insets.right - other.insets.right) <= 0.5
        }
    }
    /// The model destination has returned to the slot: the menu is
    /// dismissing and the followed shift is walking back to nothing
    /// with it. Logged once; the following itself needs no switch.
    private var isReleasing = false
    /// How many frames found the container's transform reset away
    /// from the shift last applied, for the settled log line.
    private var reasserts = 0
    private var isFrozen = false
    private var platterSeenAt: CFTimeInterval = 0
    private var didLogSettled = false
    private var didLogWildShift = false
    /// How many times a container left the window soon after appearing
    /// and was looked for again: the highlight's container being swapped
    /// for the menu's must not end the watch, but a dismissal must.
    private var containerLosses = 0

    /// The most shift any safe-area clamp could ask for: the dock needs
    /// about 18 points, a landscape dock's edge or an end icon less.
    /// Asked for more, the platter is following the finger, not being
    /// clamped, and is let go.
    private static let maximumShift: CGFloat = 44

    /// How much of the clamp is left in, on the clamp's own axis: the
    /// icon stands this much raised out of its slot and the menu this
    /// much clear of the dock's glass (see above). 2 points, not the
    /// 9 this stood at: the saturation latch in `followShift`, not a
    /// large retained lift, is what keeps the settle from jittering,
    /// so nearly the whole 18-point clamp on a 402x874 screen is
    /// undone and the platter's top stands some 13 points below the
    /// glass's top edge, inside the dock as iOS leaves it. The same
    /// on a landscape dock's trailing edge, whose glass leaves the
    /// same margin around the grown platter.
    private static let lift: CGFloat = 2

    /// The bound for a measured shift: the shift with `lift` taken off
    /// its larger axis, towards nothing and never past it. Only the
    /// clamp's own axis is reduced -- an end icon's sideways correction
    /// is not the lift, and stands whole -- and a shift no larger than
    /// `lift` on either axis bounds to nothing on that axis, leaving
    /// the system's placement as it is.
    private static func bound(for measured: CGPoint) -> CGPoint {
        func reduced(_ value: CGFloat) -> CGFloat {
            value - min(max(value, -lift), lift)
        }
        return abs(measured.y) >= abs(measured.x)
            ? CGPoint(x: measured.x, y: reduced(measured.y))
            : CGPoint(x: reduced(measured.x), y: measured.y)
    }

    // MARK: The press

    func pressBegan() {
        stop()
        guard let probe = probeView, let window = probe.window, probe.bounds.width > 1 else {
            log("dock menu: no probe in a window, leaving the system menu alone")
            return
        }
        sourceWindow = window
        slotCenter = probe.convert(CGPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: window)
        iconSize = probe.bounds.width
        pressGeometry = Geometry(slot: slotCenter, iconSize: iconSize,
                                 windowSize: window.bounds.size,
                                 insets: window.safeAreaInsets)
        pressedAt = CACurrentMediaTime()
        pressEndedAt = nil
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        // Logged for every dock press, taps included: if a long press
        // leaves no such line, the button's pressed state never fired
        // and the watch never started, which no later line could show.
        log("dock menu: press, slot \(describe(slotCenter)) icon \(Int(iconSize))")
    }

    /// The finger left, or the system cancelled the press as it presented
    /// the menu. The watch goes on a little longer for the second.
    func pressEnded() {
        // A press that never started a watch -- edit mode, or a
        // gated dock -- ends nothing.
        guard displayLink != nil else { return }
        if pressEndedAt == nil { pressEndedAt = CACurrentMediaTime() }
    }

    /// Stops holding the platter over the slot, leaving the shift as it
    /// is until the container leaves the window and is restored.
    func freeze(reason: String) {
        guard displayLink != nil, !isFrozen else { return }
        guard container != nil else {
            stop()
            return
        }
        isFrozen = true
        log("dock menu: frozen (\(reason)) at shift \(describe(appliedShift))")
    }

    /// Ends the watch now, restoring anything shifted: the icon is going
    /// away, or a new press is starting over.
    func stop() {
        restore()
        displayLink?.invalidate()
        displayLink = nil
        container = nil
        platter = nil
        backdrops = []
        appliedShift = .zero
        peakShift = .zero
        lockedShift = nil
        pendingShift = nil
        shiftLatched = false
        smoothedVelocity = nil
        // The remembered shift and its geometry are deliberately not
        // cleared: they are what the next press presets from.
        pressGeometry = nil
        didPresetShift = false
        previousUnshiftedCenter = nil
        zeroCandidateFrames = 0
        isReleasing = false
        reasserts = 0
        isFrozen = false
        didDumpHierarchy = false
        didLogSettled = false
        didLogWildShift = false
        containerLosses = 0
        pressEndedAt = nil
    }

    @objc private nonisolated func tick(_ link: CADisplayLink) {
        // How far ahead of the measurement this frame renders, which
        // is how far the followed shift extrapolates the morph.
        let horizon = min(max(link.targetTimestamp - link.timestamp, 0), 1.0 / 30.0)
        MainActor.assumeIsolated { step(horizon: horizon) }
    }

    // MARK: Each frame

    private func step(horizon: CFTimeInterval) {
        let now = CACurrentMediaTime()

        if container == nil {
            guard let found = findContainer() else {
                if let ended = pressEndedAt, now - ended > 1.2 {
                    // Always logged, with how long the button said it was
                    // pressed: a hold whose pressed state the system cancelled
                    // early, before the menu appeared, is exactly the case a
                    // duration threshold here would have hidden.
                    log("dock menu: no context-menu container found "
                        + "(pressed \(Int((ended - pressedAt) * 1000))ms), system menu left alone")
                    stop()
                } else if now - pressedAt > 15 {
                    stop()
                }
                return
            }
            container = found
            containerBase = found.transform
            containerSeenAt = now
            log("dock menu: container \(name(of: found)) frame \(describe(found.frame)) "
                + "in \(found.window === sourceWindow ? "source" : "other") window, "
                + "slot \(describe(slotCenter)) icon \(Int(iconSize)) "
                + "safeInsets t\(Int(found.safeAreaInsets.top)) b\(Int(found.safeAreaInsets.bottom)) "
                + "l\(Int(found.safeAreaInsets.left)) r\(Int(found.safeAreaInsets.right))")
            // No return here: this tick goes on below to find the
            // platter and position the shift in the same display-link
            // callback, which runs before the frame renders, so the
            // menu's first drawn frame already stands shifted back
            // over the slot instead of clamped up out of it for the
            // frames a find-then-measure-then-confirm pipeline took.
            presetRememberedShift(on: found, now: now)
        }
        guard let container else { return }

        guard let window = container.window else {
            // A container that leaves soon after appearing may be the
            // highlight's, swapped for the menu's own; ending the watch
            // there would leave the real menu uncalibrated with nothing
            // in the log but this line. Look again a couple of times --
            // the press-ended grace above bounds each look, and the
            // platter still has to be found near this slot -- and only
            // a container that lived a while is taken for a dismissal.
            if !isFrozen, containerLosses < 2, now - containerSeenAt < 2 {
                containerLosses += 1
                log("dock menu: container left after \(Int((now - containerSeenAt) * 1000))ms, looking again")
                restore()
                self.container = nil
                platter = nil
                backdrops = []
                appliedShift = .zero
                lockedShift = nil
                pendingShift = nil
                shiftLatched = false
                smoothedVelocity = nil
                didPresetShift = false
                previousUnshiftedCenter = nil
                zeroCandidateFrames = 0
                isReleasing = false
                didDumpHierarchy = false
                didLogSettled = false
                pressEndedAt = now
                return
            }
            log("dock menu: gone, peak shift \(describe(peakShift)), transforms restored")
            stop()
            return
        }
        if isFrozen { return }

        if platter == nil {
            adoptPlatter(in: container, window: window)
            if platter == nil {
                // Nothing is shifted before a platter is recognised:
                // the shift follows the platter's drawn center, and
                // without one there is nothing to follow -- the morph
                // is at its start, where the followed shift is
                // nothing anyway. Adopting the platter collects the
                // backdrops the shift is then held against.
                if !didDumpHierarchy, now - containerSeenAt > 0.5 {
                    didDumpHierarchy = true
                    log("dock menu: no platter recognised; hierarchy: \(dump(container))")
                }
                return
            }
        }
        guard let platter, platter.window === window else {
            // The platter left without the container. That is the drag
            // taking it -- which HomeIconCell freezes through the model
            // -- or the system swapping the highlight's platter for the
            // menu's, and freezing here would leave the real menu
            // uncalibrated for good. Look again instead: a drag's
            // container is on its way out, and nothing found near the
            // slot means nothing is shifted. The next platter positions
            // its own shift on its first frames, measured clear of the
            // shift already on the container, so a swap to the same
            // clamp locks the same value and nothing jumps.
            log("dock menu: platter left the container, looking again")
            self.platter = nil
            lockedShift = nil
            pendingShift = nil
            shiftLatched = false
            smoothedVelocity = nil
            previousUnshiftedCenter = nil
            zeroCandidateFrames = 0
            isReleasing = false
            didLogSettled = false
            return
        }

        let target = targetCenter(in: window)
        // Feedback from the transform the container actually has, not
        // the one last applied: if the system's layout or animation
        // resets it, the shift already on the container is not the one
        // remembered, and every measurement below is taken clear of
        // the actual one.
        let actual = CGPoint(x: container.transform.tx - containerBase.tx,
                             y: container.transform.ty - containerBase.ty)
        // Where the platter's model stands: the destination the morph
        // is going to, clamped out of the slot while the menu stands
        // and the slot itself once it dismisses, clear of our shift.
        let model = platter.convert(CGPoint(x: platter.bounds.midX, y: platter.bounds.midY),
                                    to: window)
        let candidate = CGPoint(x: target.x - (model.x - actual.x),
                                y: target.y - (model.y - actual.y))

        guard let locked = lockedShift else {
            position(candidate: candidate, actual: actual, target: target,
                     platter: platter, window: window, now: now, horizon: horizon)
            return
        }

        if !didLogSettled, now - platterSeenAt > 0.7 {
            didLogSettled = true
            log("dock menu: settled bound \(describe(locked)) followed \(describe(appliedShift)) "
                + "actual \(describe(actual)) reasserts \(reasserts) "
                + "platter bounds \(describe(platter.bounds)) frame \(describe(platter.frame)) "
                + "container frame \(describe(container.frame))")
        }

        // Dismissal is only logged, not switched to: the followed
        // shift below walks back to nothing as the drawn center
        // returns to the slot, the same following that carried it
        // out. The model destination back at the slot is how the
        // dismissal is recognised, and its bound back at the locked
        // bound -- the measured shift less `lift`, as `position`
        // locked it -- is how a menu that stayed after all is
        // recognised.
        let candidateBound = Self.bound(for: candidate)
        if !isReleasing, hypot(candidate.x, candidate.y) < 1,
           hypot(locked.x, locked.y) >= 1 {
            isReleasing = true
            shiftLatched = false
            smoothedVelocity = nil
            log("dock menu: dismissing, followed shift giving back bound "
                + "\(describe(locked)), model back at the slot")
        } else if isReleasing,
                  hypot(candidateBound.x - locked.x, candidateBound.y - locked.y) < 1 {
            isReleasing = false
            log("dock menu: dismissal called off, clamp back at \(describe(candidate)), "
                + "bound \(describe(candidateBound))")
        }

        // Standing, presenting and dismissing are the one following:
        // the shift the morph has earned, bounded between nothing
        // and the bound, extrapolated to when this frame renders. A
        // transform the system reset is counted, then simply
        // overwritten by the followed value, which is measured clear
        // of whatever shift is actually on the container.
        if abs(actual.x - appliedShift.x) > 0.5 || abs(actual.y - appliedShift.y) > 0.5 {
            reasserts += 1
        }
        followShift(bound: locked, actual: actual, target: target,
                    platter: platter, window: window, now: now, horizon: horizon)
    }

    /// Presets the bound an earlier press of this icon locked, as
    /// the first candidate, the moment the container is found and
    /// before the platter is looked for. Only in the geometry that
    /// bound was locked in, only in the source window it was measured
    /// in, and only once the press has lasted long enough for the
    /// menu to be presenting (or the system has already cancelled the
    /// press to present it): a container found during the highlight,
    /// while the platter still stands in the slot unclamped, is not
    /// shifted under the finger. Nothing is applied here -- the
    /// followed shift at the morph's start is nothing, and applying
    /// the whole bound before the first frame was the dip below the
    /// slot the platter then rose out of. The measurement in this
    /// same tick confirms the preset -- a candidate matching the
    /// preset locks at once and the followed part of it is applied
    /// before the frame renders -- or corrects it, and a preset the
    /// measurement keeps contradicting with a candidate of nothing is
    /// withdrawn in `position`.
    private func presetRememberedShift(on container: UIView, now: CFTimeInterval) {
        guard let rememberedShift, hypot(rememberedShift.x, rememberedShift.y) >= 1,
              abs(rememberedShift.x) <= Self.maximumShift,
              abs(rememberedShift.y) <= Self.maximumShift,
              let rememberedGeometry, let pressGeometry,
              rememberedGeometry.matches(pressGeometry),
              container.window === sourceWindow,
              pressEndedAt != nil || now - pressedAt > 0.45 else { return }
        didPresetShift = true
        pendingShift = rememberedShift
        log("dock menu: preset bound \(describe(rememberedShift)) on container found "
            + "(\(Int((now - pressedAt) * 1000))ms after press), shift follows the morph")
    }

    /// Positions and locks this platter's bound on its first frames,
    /// from the model destination: `candidate` is the measured shift
    /// that would undo the whole clamp, and the bound positioned here
    /// is that shift less `lift` (`bound(for:)`), which is also what
    /// is remembered and preset next press, so the lift is taken off
    /// once, at measurement, never again. The first plausible
    /// bound bounds the followed shift at once, provisionally --
    /// in the tick the container was found, that is before the menu's
    /// first frame renders -- and locks only once it stands unchanged
    /// on a second frame, so a destination the system is still laying
    /// out is never locked half-way, yet no drawn frame stands
    /// clamped while the confirmation is waited for: what is applied
    /// meanwhile is the part of the bound the morph has earned
    /// (`followShift`), never the whole bound ahead of it. A
    /// bound that changes before locking re-bounds the following
    /// the frame it changes. A bound of
    /// nothing is the highlight before the menu, a dock the clamp
    /// does not reach, or a clamp no larger than `lift`, which is
    /// left whole: it locks only once the press has been over a
    /// while, by when a real menu's clamp would have shown itself,
    /// and until then nothing is applied -- and a preset bound it
    /// contradicts twice running is withdrawn.
    private func position(candidate: CGPoint, actual: CGPoint, target: CGPoint,
                          platter: UIView, window: UIWindow,
                          now: CFTimeInterval, horizon: CFTimeInterval) {
        guard abs(candidate.x) <= Self.maximumShift, abs(candidate.y) <= Self.maximumShift else {
            // One wild frame -- the platter measured mid-swap, or a
            // neighbouring icon's menu -- must not lock or freeze the
            // watch; the frame is skipped and positioning tries again
            // on the next. A real drag out is frozen through the model.
            if !didLogWildShift {
                didLogWildShift = true
                log("dock menu: candidate shift \(describe(candidate)) past any clamp, frame skipped "
                    + "slot \(describe(target)) actual \(describe(actual))")
            }
            pendingShift = nil
            return
        }
        let bound = Self.bound(for: candidate)
        if hypot(bound.x, bound.y) < 1 {
            pendingShift = nil
            // A preset the measurement contradicts -- the container
            // was the highlight's after all, or the clamp has gone
            // from this geometry -- is withdrawn after two such
            // frames rather than held until the zero lock below, so
            // the platter is not kept shifted out of its slot. The
            // remembered shift is kept: if the menu's clamp follows
            // the highlight, the provisional candidate positions it
            // the tick it appears.
            if didPresetShift {
                zeroCandidateFrames += 1
                if zeroCandidateFrames >= 2 {
                    zeroCandidateFrames = 0
                    didPresetShift = false
                    if appliedShift != .zero { apply(.zero) }
                    log("dock menu: preset bound withdrawn, measured shift "
                        + "\(describe(candidate)) bounds to nothing")
                }
            }
            guard let ended = pressEndedAt, now - ended > 0.8 else { return }
            lockedShift = .zero
            rememberedShift = .zero
            rememberedGeometry = pressGeometry
            previousUnshiftedCenter = nil
            if actual != .zero { apply(.zero) }
            log("dock menu: locked bound (0.0,0.0), measured shift \(describe(candidate)) "
                + "is no clamp worth undoing, system menu left alone")
            return
        }
        zeroCandidateFrames = 0
        guard let pending = pendingShift,
              abs(pending.x - bound.x) <= 0.1, abs(pending.y - bound.y) <= 0.1 else {
            // First sight, or the destination still settling: follow
            // the morph bounded by the measured bound from this
            // frame, before it renders, and let the next frame
            // confirm the bound.
            pendingShift = bound
            let followed = followShift(bound: bound, actual: actual, target: target,
                                       platter: platter, window: window,
                                       now: now, horizon: horizon)
            log("dock menu: provisional bound \(describe(bound)) "
                + "(measured shift \(describe(candidate))), "
                + "followed shift \(describe(followed)) applied before lock "
                + "(\(Int((now - platterSeenAt) * 1000))ms after platter, "
                + "\(Int((now - pressedAt) * 1000))ms after press)")
            return
        }
        lockedShift = bound
        pendingShift = nil
        rememberedShift = bound
        rememberedGeometry = pressGeometry
        followShift(bound: bound, actual: actual, target: target,
                    platter: platter, window: window, now: now, horizon: horizon)
        log("dock menu: locked bound \(describe(bound)) "
            + "(measured shift \(describe(candidate))), shift follows the morph, on first frames "
            + "(\(Int((now - platterSeenAt) * 1000))ms after platter, "
            + "\(Int((now - pressedAt) * 1000))ms after press), slot \(describe(target))"
            + (didPresetShift ? ", preset" : ", provisional"))
    }

    /// The shift the morph has earned this frame, applied: the shift
    /// that would put the platter's drawn center in the slot when
    /// this frame renders, bounded between nothing and `bound` on
    /// each axis. The drawn center is measured through the
    /// presentation layers and taken clear of the shift actually on
    /// the container, so the sample is the system's morph alone,
    /// never our own last shift fed back into itself. Its velocity
    /// from the previous sample extrapolates it by `horizon` -- the
    /// time until this frame renders -- so the shift is aimed at
    /// where the center is going, not where it was a frame ago; the
    /// bound caps what any overshoot, spike or hitch can ask for,
    /// and a stale sample (a swapped platter, a long hitch)
    /// extrapolates nothing. Returns the shift now applied, which
    /// at the morph's start is nothing, reaches the bound as the
    /// morph nears the clamped destination and latches there through
    /// the settle -- the drawn center rising the last `lift` with
    /// the morph alone -- and on dismissal, once the latch releases,
    /// stands at the bound for the first `lift` of the fall, then
    /// walks back to nothing as the drawn center returns to the slot.
    @discardableResult
    private func followShift(bound: CGPoint, actual: CGPoint, target: CGPoint,
                             platter: UIView, window: UIWindow,
                             now: CFTimeInterval, horizon: CFTimeInterval) -> CGPoint {
        // Latched on the locked bound: the morph has earned the whole
        // shift, and its overshoot and settle are the system's spring
        // alone. Following them would give shift back as the spring
        // falls from its overshoot and re-earn it as it returns, and
        // that loop's prediction error is the jitter a small retained
        // lift used to be bought off with. Dismissal unlatches where
        // the model is seen back at the slot, and the walk down is
        // followed from there.
        if shiftLatched, !isReleasing, lockedShift == bound {
            if abs(bound.x - actual.x) > 0.01 || abs(bound.y - actual.y) > 0.01 {
                apply(bound)
            } else {
                appliedShift = bound
            }
            return bound
        }
        guard let drawn = Self.drawnCenter(of: platter, in: window) else {
            return appliedShift
        }
        let unshifted = CGPoint(x: drawn.x - actual.x, y: drawn.y - actual.y)
        var predicted = unshifted
        if let previous = previousUnshiftedCenter {
            let elapsed = now - previousSampleAt
            if elapsed > 0.001, elapsed < 0.05, horizon > 0 {
                // Faster than any clamp morph travels is a swap or a
                // spike, not the morph, and is not extrapolated.
                let fastest = Self.maximumShift * 8
                func velocity(_ travelled: CGFloat) -> CGFloat {
                    min(max(travelled / CGFloat(elapsed), -fastest), fastest)
                }
                let raw = CGPoint(x: velocity(unshifted.x - previous.x),
                                  y: velocity(unshifted.y - previous.y))
                // Half the frame before: the approach is monotonic,
                // so averaging costs a fraction of a point of lag
                // and halves the per-frame noise the shift would
                // otherwise carry into the drawn center.
                let smoothed = smoothedVelocity.map {
                    CGPoint(x: ($0.x + raw.x) / 2, y: ($0.y + raw.y) / 2)
                } ?? raw
                smoothedVelocity = smoothed
                predicted = CGPoint(
                    x: unshifted.x + smoothed.x * CGFloat(horizon),
                    y: unshifted.y + smoothed.y * CGFloat(horizon))
            }
        } else {
            smoothedVelocity = nil
        }
        previousUnshiftedCenter = unshifted
        previousSampleAt = now
        func bounded(_ value: CGFloat, by limit: CGFloat) -> CGFloat {
            min(max(value, min(0, limit)), max(0, limit))
        }
        let shift = CGPoint(x: bounded(target.x - predicted.x, by: bound.x),
                            y: bounded(target.y - predicted.y, by: bound.y))
        // Saturated on the locked bound (never a provisional or
        // preset candidate, which a measurement may still correct):
        // latch, so the settle that follows is not followed.
        if !isReleasing, lockedShift == bound,
           abs(shift.x - bound.x) <= 0.01, abs(shift.y - bound.y) <= 0.01,
           hypot(bound.x, bound.y) >= 1 {
            shiftLatched = true
        }
        if abs(shift.x - actual.x) > 0.01 || abs(shift.y - actual.y) > 0.01 {
            apply(shift)
        } else {
            appliedShift = shift
        }
        return shift
    }

    private func apply(_ shift: CGPoint) {
        guard let container else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.transform = containerBase.concatenating(
            CGAffineTransform(translationX: shift.x, y: shift.y))
        for backdrop in backdrops {
            backdrop.view.transform = backdrop.base.concatenating(
                CGAffineTransform(translationX: -shift.x, y: -shift.y))
        }
        CATransaction.commit()
        appliedShift = shift
        if hypot(shift.x, shift.y) > hypot(peakShift.x, peakShift.y) { peakShift = shift }
    }

    private func restore() {
        guard container != nil || !backdrops.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container?.transform = containerBase
        for backdrop in backdrops { backdrop.view.transform = backdrop.base }
        CATransaction.commit()
    }

    private func targetCenter(in window: UIWindow) -> CGPoint {
        guard let sourceWindow, sourceWindow !== window else { return slotCenter }
        return sourceWindow.convert(slotCenter, to: window)
    }

    /// Where a view's center is drawn this frame, through the
    /// presentation layers: each layer's animated bounds, anchor,
    /// transform and position, from the view up to the window. This
    /// is what `followShift` follows, extrapolated and bounded so
    /// the frame-late feedback cannot jitter. Sublayer transforms
    /// are not read; the
    /// menu's hierarchy has none worth the name, and one appearing would
    /// only bias the measurement, not break it.
    private static func drawnCenter(of view: UIView, in window: UIWindow) -> CGPoint? {
        let first = view.layer.presentation() ?? view.layer
        var point = CGPoint(x: first.bounds.midX, y: first.bounds.midY)
        var current: UIView? = view
        while let step = current, step !== window {
            let layer = step.layer.presentation() ?? step.layer
            let bounds = layer.bounds
            let anchor = CGPoint(x: bounds.minX + layer.anchorPoint.x * bounds.width,
                                 y: bounds.minY + layer.anchorPoint.y * bounds.height)
            let turned = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
                .applying(CATransform3DGetAffineTransform(layer.transform))
            point = CGPoint(x: turned.x + layer.position.x, y: turned.y + layer.position.y)
            current = step.superview
        }
        return current === window ? point : nil
    }

    // MARK: Finding the system's menu

    /// The container the menu is presented in, in the icon's window
    /// first, then its scene's, then any other: multitasking has several
    /// windows and the desktop is not always the key one. Only one
    /// context menu is ever on screen, and this watch runs only from a
    /// press on this icon, so a menu found now is this icon's.
    private func findContainer() -> UIView? {
        var windows: [UIWindow] = []
        if let sourceWindow {
            windows.append(sourceWindow)
            windows += sourceWindow.windowScene?.windows.filter { $0 !== sourceWindow } ?? []
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            windows += scene.windows.filter { window in !windows.contains { $0 === window } }
        }
        for window in windows {
            if let found = findContainer(in: window) { return found }
        }
        return nil
    }

    private func findContainer(in window: UIWindow) -> UIView? {
        // The container the system adds to the window itself
        // (_UIContextMenuContainerView, still so named on iOS 27) is
        // asked for first. A presented controller named for the context
        // menu may also exist, but its view need not be that container
        // -- it can be the actions' or the preview's own, with no
        // platter inside it -- and taking it first locked the watch
        // onto a view the platter search could never succeed in, with
        // no second look. Large, below, so a hold's highlight is never
        // taken for the menu.
        // One pass, each view's class named once: this search runs
        // on the display link from the finger landing until the
        // container stands, in the frames the menu is presenting
        // in. The named container still wins over a large one
        // found earlier in the walk, as before.
        var large: UIView?
        for entry in descendants(of: window, depth: 3, limit: 400) {
            let viewName = name(of: entry.view)
            if viewName.contains("ContextMenuContainer") {
                return entry.view
            }
            if large == nil, viewName.contains("ContextMenu"),
               entry.view.bounds.width >= window.bounds.width / 2,
               entry.view.bounds.height >= window.bounds.height / 2 {
                large = entry.view
            }
        }
        if let large {
            return large
        }
        var controller = window.rootViewController?.presentedViewController
        while let presented = controller {
            let presentation = presented.presentationController.map { name(of: $0) } ?? ""
            if name(of: presented).contains("ContextMenu") || presentation.contains("ContextMenu"),
               presented.view.window === window,
               presented.view.bounds.width >= window.bounds.width / 2,
               presented.view.bounds.height >= window.bounds.height / 2 {
                return presented.view
            }
            controller = presented.presentedViewController
        }
        return nil
    }

    private func adoptPlatter(in container: UIView, window: UIWindow) {
        let target = targetCenter(in: window)
        let views = descendants(of: container, depth: 8, limit: 500).filter { !$0.view.isHidden }

        func center(of view: UIView) -> CGPoint {
            view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
        }
        /// About the icon's size -- the platter's own bounds may carry its
        /// glass and shadow padding, and its growth is a transform over
        /// them -- roughly square, and near the slot it was clamped from.
        func isIconSized(_ view: UIView, reach: CGFloat, most: CGFloat = 2.2) -> Bool {
            let size = view.bounds.size
            guard size.width >= iconSize * 0.7, size.width <= iconSize * most,
                  size.height >= iconSize * 0.7, size.height <= iconSize * most,
                  size.width / max(size.height, 1) > 0.65,
                  size.width / max(size.height, 1) < 1.5 else { return false }
            let middle = center(of: view)
            return hypot(middle.x - target.x, middle.y - target.y) <= reach
        }

        // Breadth first throughout, so the shallowest match wins: the
        // platter itself, not the snapshot inside it.
        var found: (view: UIView, tier: String)?
        // A platter by name is allowed to be larger: its bounds may
        // carry a wide soft shadow around a 68-point icon, and its
        // center is the icon's however much padding is symmetric
        // around it. The shift limit still refuses anything whose
        // center is not really the slot's.
        if let match = views.first(where: { name(of: $0.view).contains("Platter") && isIconSized($0.view, reach: 200, most: 3.2) }) {
            found = (match.view, "platter name")
        } else if let match = views.first(where: {
            name(of: $0.view).contains("ContextMenu") && name(of: $0.view).contains("Preview")
                && isIconSized($0.view, reach: 160)
        }) {
            found = (match.view, "preview name")
        } else if let match = views.first(where: {
            isIconSized($0.view, reach: 90) && !isInsideMenuList($0.view, container: container)
        }) {
            found = (match.view, "icon-sized square")
        }
        guard let found else { return }

        platter = found.view
        platterSeenAt = CACurrentMediaTime()
        previousUnshiftedCenter = nil
        // On a second adoption the old backdrops still carry the
        // inverse shift; put them back before their transforms are
        // read as bases again, then re-apply the shift in force so the
        // new set is held against it from this frame.
        for backdrop in backdrops { backdrop.view.transform = backdrop.base }
        backdrops = []
        collectBackdrops(in: container, depth: 3, window: window, platter: found.view)
        if appliedShift != .zero { apply(appliedShift) }
        log("dock menu: platter \(name(of: found.view)) (\(found.tier)) "
            + "bounds \(describe(found.view.bounds)) center \(describe(center(of: found.view))) "
            + "slot \(describe(target)), backdrops "
            + (backdrops.isEmpty ? "none" : backdrops.map { name(of: $0.view) }.joined(separator: ",")))
    }

    private func isInsideMenuList(_ view: UIView, container: UIView) -> Bool {
        var current: UIView? = view
        while let step = current, step !== container {
            let stepName = name(of: step)
            if stepName.contains("Actions") || stepName.contains("MenuList") || stepName.contains("ListView")
                || step is UICollectionView || step is UITableView {
                return true
            }
            current = step.superview
        }
        return false
    }

    /// The container's full-screen backdrop views, shallowest only, so a
    /// wrapper and the blur inside it are never both shifted back. A
    /// backdrop is named for one, is an effect view, or draws nothing
    /// but itself -- a full-screen wrapper holding the menu must not be
    /// taken for one, or the menu would stay where the clamp put it.
    /// With no platter recognised yet, only a backdrop that cannot
    /// hold the menu -- an
    /// effect view, or a view with nothing in it -- is taken, since
    /// there is no platter to exclude a wrapper by; adopting the
    /// platter re-collects the full set.
    private func collectBackdrops(in view: UIView, depth: Int, window: UIWindow, platter: UIView?) {
        guard depth > 0 else { return }
        for child in view.subviews where !child.isHidden {
            let childName = name(of: child)
            let cannotHoldMenu = platter.map { !$0.isDescendant(of: child) }
                ?? (child is UIVisualEffectView || child.subviews.isEmpty)
            let isBackdrop = cannotHoldMenu
                && child.bounds.width >= window.bounds.width * 0.9
                && child.bounds.height >= window.bounds.height * 0.9
                && (child is UIVisualEffectView || child.subviews.isEmpty
                    || childName.contains("Background") || childName.contains("Backdrop")
                    || childName.contains("Blur") || childName.contains("Dim") || childName.contains("Effect"))
            if isBackdrop {
                backdrops.append((child, child.transform))
            } else {
                collectBackdrops(in: child, depth: depth - 1, window: window, platter: platter)
            }
        }
    }

    private func descendants(of root: UIView, depth: Int, limit: Int = 200) -> [(view: UIView, depth: Int)] {
        // Breadth first by index, not by removing from the front:
        // this runs on the display link while the menu is being
        // presented, and shifting the whole queue on every view
        // made the search quadratic in the hierarchy it walked --
        // main-thread work in the very frames the morph and the
        // menu's own update needed, which read as delay and jitter.
        var result: [(view: UIView, depth: Int)] = []
        result.reserveCapacity(limit)
        var queue = root.subviews.map { (view: $0, depth: 1) }
        var head = 0
        while head < queue.count, result.count < limit {
            let next = queue[head]
            head += 1
            result.append(next)
            if next.depth < depth {
                queue += next.view.subviews.map { (view: $0, depth: next.depth + 1) }
            }
        }
        return result
    }

    // MARK: The log

    private func log(_ message: String) {
        HomeDockMenuLog.log(message)
    }

    private func name(of object: AnyObject) -> String {
        NSStringFromClass(type(of: object))
    }

    private func describe(_ point: CGPoint) -> String {
        String(format: "(%.1f,%.1f)", point.x, point.y)
    }

    private func describe(_ rect: CGRect) -> String {
        String(format: "(%.0f,%.0f %.0fx%.0f)", rect.minX, rect.minY, rect.width, rect.height)
    }

    private func dump(_ root: UIView) -> String {
        ([(view: root, depth: 0)] + descendants(of: root, depth: 4, limit: 50))
            .map { "\(String(repeating: ".", count: $0.depth))\(name(of: $0.view))\(describe($0.view.frame))" }
            .joined(separator: " | ")
    }
}

/// A dock icon's button style: HomeIconButtonStyle's darkening, by the
/// same amount, and a report of the finger landing and leaving, which
/// is when HomeDockContextMenuCalibrator starts and ends its watch.
/// The report goes straight to the calibrator, never through the
/// cell's state: a state write as the finger lands, and again as the
/// system cancels the press to present the menu, rebuilt the cell
/// and its `contextMenu` content while the system was building the
/// menu to present, so the previous icon's menu stood first and this
/// icon's -- checkmarks included -- swapped in late. Only a dock
/// cell (`isDock`) carries it; a page or folder cell keeps
/// HomeIconButtonStyle itself, so the pages' press is untouched.
private struct HomeDockPressStyle: ViewModifier {
    let isDock: Bool
    /// Whether this press can open a menu at all: not in edit mode,
    /// and not while a folder or search gates the dock.
    let canOpenMenu: Bool
    let calibrator: HomeDockContextMenuCalibrator

    func body(content: Content) -> some View {
        if isDock {
            content.buttonStyle(HomeDockIconButtonStyle(canOpenMenu: canOpenMenu,
                                                        calibrator: calibrator))
        } else {
            content.buttonStyle(HomeIconButtonStyle())
        }
    }
}

/// The reporting half of HomeDockPressStyle.
private struct HomeDockIconButtonStyle: ButtonStyle {
    let canOpenMenu: Bool
    let calibrator: HomeDockContextMenuCalibrator

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.3 : 0)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed {
                    if canOpenMenu { calibrator.pressBegan() }
                } else {
                    calibrator.pressEnded()
                }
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
