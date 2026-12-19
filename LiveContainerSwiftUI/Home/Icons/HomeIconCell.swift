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

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var installCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isHeld = false
    /// Whether a finger is on a dock icon. The one moment its context
    /// menu can be about to open, so the calibrator below starts and
    /// ends its watch with this press.
    @State private var isDockPressed = false
    /// Keeps the system's own context-menu platter over this dock icon's
    /// slot, one press at a time; see HomeDockContextMenuCalibrator.
    @State private var dockMenuCalibrator = HomeDockContextMenuCalibrator()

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
        // The bounds the context menu lifts are exactly what is drawn: an
        // icon with its name on a page, the bare icon in the dock, as a
        // folder's and a widget's menus lift only their tile (their names
        // are overlays, outside the tile's bounds). Reserving an empty
        // label's height under a dock icon did the opposite of anchoring
        // it: the dock icon itself ends just inside the bottom safe area
        // (2.7 points inside it on a 402x874 screen), but the label-tall
        // cell reached 16.6 points past it, and the system clamps the
        // whole lifted preview back inside the safe area, so the icon
        // jumped that much further up. Even bare, the clamp still lifts
        // a dock icon about 18 points out of its slot -- the grown
        // platter and the padding the system keeps around it do not fit
        // in the 2.7 points left -- which HomeDockContextMenuCalibrator
        // undoes on the presented menu itself, below.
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
                    .buttonStyle(HomeIconButtonStyle())
                    .contentShape(.contextMenuPreview, previewShape)
                    .contextMenu { menuItems }
                    // Lets the icon be dragged out of its menu, which starts
                    // edit mode. UIKit draws nothing under the finger: the
                    // Home Screen's own lifted icon follows it, through
                    // HomeIconDropDelegate. Whether a recent app has this is
                    // fixed; edit mode no longer swaps the modifier out.
                    .modifier(HomeIconMenuDrag(isEnabled: !isRecent, provider: menuDragItem))
            } else {
                // The dock, the only place an icon shows no name. The menu
                // is the page icons' own, on the real icon, so the system
                // lifts, grows and shadows it exactly as it does there;
                // an invisible trigger with the icon grown by hand under
                // it was tried and never looked like the system's platter.
                // Only two things are added, neither of them drawn or
                // touched: a button style that darkens as
                // HomeIconButtonStyle does and also says when the finger
                // lands, and a clear probe view filling the slot, which
                // is how the calibrator knows where the slot is in the
                // window when the press begins. The clamp that pushes
                // the platter up out of the slot is undone on the
                // presented menu; see HomeDockContextMenuCalibrator.
                button
                    .buttonStyle(HomeDockIconButtonStyle(isPressed: $isDockPressed))
                    .background { HomeDockIconProbe(calibrator: dockMenuCalibrator) }
                    .contentShape(.contextMenuPreview, previewShape)
                    .contextMenu { menuItems }
                    .modifier(HomeIconMenuDrag(isEnabled: !isRecent, provider: menuDragItem))
            }
        }
        .highPriorityGesture(editGesture, including: model.isEditing && !isRecent ? .all : .subviews)
        .onChange(of: isHeld) { wasHeld, isHeld in
            if wasHeld && !isHeld {
                model.iconReleased(item)
            }
        }
        // A finger landing on a dock icon is the one moment its menu can
        // be about to open, so the calibrator's watch starts and ends
        // with that press. Edit mode has no menu -- its items are empty,
        // and its gesture above owns the finger anyway.
        .onChange(of: isDockPressed) { _, pressed in
            if pressed {
                guard !showsLabel, !model.isEditing else { return }
                dockMenuCalibrator.pressBegan()
            } else {
                dockMenuCalibrator.pressEnded()
            }
        }
        // Dragging the icon out of its menu hands the platter to the
        // finger: the calibrator stops holding it over the slot at once,
        // leaving the shift it had as it was -- the menu is on its way
        // out and the Home Screen's own lifted icon takes over -- and
        // only watches for the menu to leave the window, to put its
        // container back as it found it. Edit mode arriving any other
        // way (Edit Home Screen in the menu) is left alone: the menu
        // morphs back into the slot, and the shift walks itself back to
        // nothing as it does.
        .onChange(of: model.isMenuDragging) { _, dragging in
            if dragging { dockMenuCalibrator.freeze(reason: "menu drag") }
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
            dockMenuCalibrator.stop()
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
/// the safe-area clamp that lifts the platter out of the dock.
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
/// a guessed 18 points. From the press, a run-loop observer just ahead
/// of Core Animation's commit and a display link watch the windows for
/// the container the system presents the menu in and the platter
/// inside it. Per-frame feedback alone still hopped: the menu was
/// committed clamped before the first tick could see it, and each
/// correction then trailed the morph by the frame it had sampled. So
/// the platter's model moving -- the presentation or dismissal
/// beginning, caught before that commit -- is answered with a copy of
/// the system's own motion animation carrying the opposite shift, and
/// velocity-predicted feedback from the presentation layers holds the
/// slot whenever no animation can be copied and after one ends. The
/// menu, in the same
/// container, comes down with the platter and keeps its own spacing to
/// it; and on dismissal the shift walks itself back to nothing as the
/// platter morphs into the slot. The container is the view shifted
/// because it is the one view the system is not animating: a frame or
/// transform set on the platter or the menu mid-morph would sit in the
/// model under the system's animation and only land, as a jump, when
/// the animation ended. The full-screen backdrop in the container is
/// shifted back by the same amount, so the dimming and the tap-to-close
/// area still cover the whole screen and no undimmed strip opens at the
/// top. Both axes are held, which is the same clamp on a landscape
/// dock's trailing edge and on a dock's end icons, not only the bottom.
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
    private var isFrozen = false
    private var platterSeenAt: CFTimeInterval = 0
    private var didLogSettled = false
    private var didLogWildShift = false
    /// How many times a container left the window soon after appearing
    /// and was looked for again: the highlight's container being swapped
    /// for the menu's must not end the watch, but a dismissal must.
    private var containerLosses = 0
    /// Watches the end of each run-loop cycle, just before Core
    /// Animation commits it, so a menu the system has just built or
    /// re-laid out is calibrated before its first frame is ever drawn;
    /// see pressBegan.
    private var preCommitObserver: CFRunLoopObserver?
    private var isStepping = false
    /// The platter's unshifted model center at the last look, and when.
    /// The model is where the system is sending the platter, so this
    /// changing is the presentation (or dismissal) beginning, caught
    /// the cycle it begins rather than a frame into its animation.
    private var lastModelCenter: CGPoint?
    private var lastModelAt: CFTimeInterval = 0
    /// While a copied system animation is carrying the shift (see
    /// installFeedforward), when it began and when it ends: feedback
    /// stands off until then, since the animation overrides the model
    /// transform feedback would set.
    private var feedforwardStartedAt: CFTimeInterval = 0
    private var feedforwardEndsAt: CFTimeInterval = 0
    /// The last unshifted drawn center feedback sampled, for the
    /// velocity it predicts the next displayed frame with.
    private var lastDrawnSample: (center: CGPoint, at: CFTimeInterval)?
    private var didLogNoMotion = false
    private static let shiftAnimationKeys = ["lcDockMenuShift.x", "lcDockMenuShift.y", "lcDockMenuShift"]

    /// The most shift any safe-area clamp could ask for: the dock needs
    /// about 18 points, a landscape dock's edge or an end icon less.
    /// Asked for more, the platter is following the finger, not being
    /// clamped, and is let go.
    private static let maximumShift: CGFloat = 44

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
        pressedAt = CACurrentMediaTime()
        pressEndedAt = nil
        let link = CADisplayLink(target: self, selector: #selector(tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        // A display link alone is always late, which was the visible
        // hop up and back: the system builds and lays out the menu
        // inside a run-loop cycle and Core Animation commits it at the
        // end of that cycle, so by the next display-link tick the
        // platter has already been drawn clamped, and correcting the
        // frame after only pulls it back down in view. This observer
        // runs at the same before-waiting moment, ordered just ahead
        // of Core Animation's own commit observer (order 2,000,000)
        // and after UIKit's layout, so the container, the platter's
        // new model position and the animation the system attached to
        // it are all there to be read, and the shift -- animated by a
        // copy of that very animation -- is in place in the same
        // commit as the menu itself. If the order ever stops meaning
        // that, the look is merely an early one and the display link's
        // predicted feedback below still holds the slot.
        let observer = CFRunLoopObserverCreateWithHandler(
            kCFAllocatorDefault, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_999
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.step(preCommit: true, link: nil) }
        }
        if let observer {
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            preCommitObserver = observer
        }
        // Logged for every dock press, taps included: if a long press
        // leaves no such line, the button's pressed state never fired
        // and the watch never started, which no later line could show.
        log("dock menu: press, slot \(describe(slotCenter)) icon \(Int(iconSize))")
    }

    /// The finger left, or the system cancelled the press as it presented
    /// the menu. The watch goes on a little longer for the second.
    func pressEnded() {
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
        // A copied animation may be mid-flight; pin the shift where it
        // is drawn now rather than letting it carry on to its end
        // under the finger, or snapping to the model when removed.
        if let container {
            let drawn = presentationShift(of: container)
            removeShiftAnimations()
            apply(drawn)
        }
        feedforwardEndsAt = 0
        log("dock menu: frozen (\(reason)) at shift \(describe(appliedShift))")
    }

    /// Ends the watch now, restoring anything shifted: the icon is going
    /// away, or a new press is starting over.
    func stop() {
        if let preCommitObserver {
            CFRunLoopRemoveObserver(CFRunLoopGetMain(), preCommitObserver, .commonModes)
            CFRunLoopObserverInvalidate(preCommitObserver)
            self.preCommitObserver = nil
        }
        removeShiftAnimations()
        restore()
        displayLink?.invalidate()
        displayLink = nil
        container = nil
        platter = nil
        backdrops = []
        appliedShift = .zero
        peakShift = .zero
        isFrozen = false
        didDumpHierarchy = false
        didLogSettled = false
        didLogWildShift = false
        containerLosses = 0
        pressEndedAt = nil
        lastModelCenter = nil
        feedforwardStartedAt = 0
        feedforwardEndsAt = 0
        lastDrawnSample = nil
        didLogNoMotion = false
    }

    @objc private nonisolated func tick(_ link: CADisplayLink) {
        MainActor.assumeIsolated { step(preCommit: false, link: link) }
    }

    // MARK: Each frame

    /// One look, from either watch. The pre-commit look only finds the
    /// menu and catches the platter's model moving -- the presentation
    /// layers are still last frame's render tree there, so no feedback
    /// is taken from them -- and the display link's look does
    /// everything, feedback included.
    private func step(preCommit: Bool, link: CADisplayLink?) {
        guard !isStepping else { return }
        isStepping = true
        defer { isStepping = false }
        let now = CACurrentMediaTime()

        if container == nil {
            // The pre-commit look runs every run-loop cycle, so it only
            // checks the windows' own subviews, where the container is
            // added; the full tiered search stays on the display link.
            if let found = preCommit ? findContainerFast() : findContainer() {
                container = found
                containerBase = found.transform
                containerSeenAt = now
                log("dock menu: container \(name(of: found)) frame \(describe(found.frame)) "
                    + "in \(found.window === sourceWindow ? "source" : "other") window, "
                    + "slot \(describe(slotCenter)) icon \(Int(iconSize)) "
                    + "safeInsets t\(Int(found.safeAreaInsets.top)) b\(Int(found.safeAreaInsets.bottom)) "
                    + "l\(Int(found.safeAreaInsets.left)) r\(Int(found.safeAreaInsets.right)) "
                    + "\(preCommit ? "before first commit" : "on display link")")
                // No return here, as there used to be: returning spent
                // the very frame the container was found in drawing it
                // clamped, and the correction a frame later was the
                // hop back down.
            } else {
                if preCommit { return }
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
        }
        guard let container else { return }

        guard let window = container.window else {
            if preCommit { return }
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
                removeShiftAnimations()
                restore()
                self.container = nil
                platter = nil
                backdrops = []
                appliedShift = .zero
                didDumpHierarchy = false
                didLogSettled = false
                lastModelCenter = nil
                feedforwardEndsAt = 0
                lastDrawnSample = nil
                pressEndedAt = now
                return
            }
            log("dock menu: gone, peak shift \(describe(peakShift)), transforms restored")
            stop()
            return
        }
        if isFrozen { return }

        var justAdopted = false
        if platter == nil {
            adoptPlatter(in: container, window: window)
            justAdopted = platter != nil
            if platter == nil {
                if !preCommit, !didDumpHierarchy, now - containerSeenAt > 0.5 {
                    didDumpHierarchy = true
                    log("dock menu: no platter recognised; hierarchy: \(dump(container))")
                }
                return
            }
        }
        guard let platter, platter.window === window else {
            if preCommit { return }
            // The platter left without the container. That is the drag
            // taking it -- which HomeIconCell freezes through the model
            // -- or the system swapping the highlight's platter for the
            // menu's, and freezing here would leave the real menu
            // uncalibrated for good. Look again instead: a drag's
            // container is on its way out, and nothing found near the
            // slot means nothing is shifted.
            log("dock menu: platter left the container, looking again")
            self.platter = nil
            didLogSettled = false
            lastModelCenter = nil
            lastDrawnSample = nil
            return
        }

        let target = targetCenter(in: window)
        // Where the system is sending the platter, without our shift:
        // the model layers, less the model shift actually on the
        // container (read back, not the one last applied, so a system
        // reset is just an error to cancel again rather than a doubled
        // correction).
        guard let model = Self.center(of: platter, in: window, presentation: false) else { return }
        let modelShift = CGPoint(x: container.transform.tx - containerBase.tx,
                                 y: container.transform.ty - containerBase.ty)
        let modelCenter = CGPoint(x: model.x - modelShift.x, y: model.y - modelShift.y)
        let previousModel = lastModelCenter
        let previousModelAt = lastModelAt
        lastModelCenter = modelCenter
        lastModelAt = now

        // The platter's model moving is the presentation or the
        // dismissal beginning. Caught before the commit, the animation
        // the system attached has not drawn a frame yet, and a copy of
        // it carrying the opposite shift cancels the clamp at every
        // instant of the morph, springs and overshoot included, where
        // per-frame feedback can only ever correct the frame it
        // sampled and so trails the morph by its velocity -- the rest
        // of the hop. The start is where the platter is drawn right
        // now: before the commit the presentation layers still hold
        // exactly that, and on the display link the previous model is
        // the best record of it.
        if let previousModel, hypot(modelCenter.x - previousModel.x, modelCenter.y - previousModel.y) > 0.5 {
            var startCenter = previousModel
            if preCommit, let drawn = drawnUnshiftedCenter(of: platter, in: window, container: container) {
                startCenter = drawn
            }
            let startShift = CGPoint(x: target.x - startCenter.x, y: target.y - startCenter.y)
            let endShift = CGPoint(x: target.x - modelCenter.x, y: target.y - modelCenter.y)
            if abs(endShift.x) <= Self.maximumShift, abs(endShift.y) <= Self.maximumShift,
               installFeedforward(startShift: startShift, endShift: endShift,
                                  preCommit: preCommit, previousModelAt: previousModelAt, now: now) {
                lastDrawnSample = nil
                return
            }
            // No animation to copy, or a shift past any clamp: feedback
            // below (or its limit) deals with it, as before.
        } else if justAdopted {
            let endShift = CGPoint(x: target.x - modelCenter.x, y: target.y - modelCenter.y)
            let drawn = drawnUnshiftedCenter(of: platter, in: window, container: container)
            log("dock menu: first sight model \(describe(modelCenter)) "
                + "drawn \(drawn.map { describe($0) } ?? "uncommitted") slot \(describe(target)) "
                + "clamp \(describe(endShift)) \(preCommit ? "before commit" : "on display link")")
            if hypot(endShift.x, endShift.y) > 0.5,
               abs(endShift.x) <= Self.maximumShift, abs(endShift.y) <= Self.maximumShift {
                // First seen already clamped: the highlight's container
                // was never separate, and the morph the system attached
                // starts from the slot (or from wherever the render
                // tree still has it), so the copied shift starts there
                // too. With no motion animation at all the platter is
                // simply sitting clamped, and the whole shift belongs
                // in this same commit, not a frame later.
                let startCenter = drawn ?? target
                let startShift = CGPoint(x: target.x - startCenter.x, y: target.y - startCenter.y)
                if installFeedforward(startShift: startShift, endShift: endShift,
                                      preCommit: preCommit, previousModelAt: previousModelAt, now: now) {
                    lastDrawnSample = nil
                    return
                }
                if preCommit, motionAnimations().isEmpty { apply(endShift) }
            }
        }
        if preCommit { return }

        guard let drawn = Self.drawnCenter(of: platter, in: window) else { return }
        if now < feedforwardEndsAt {
            // The copied animation is carrying the shift and overrides
            // the model transform, so feedback could not move what is
            // drawn anyway. It is only checked: a copy that is plainly
            // not holding the slot -- a curve or a layer misread -- is
            // dropped for predicted feedback rather than ridden out.
            let error = hypot(target.x - drawn.x, target.y - drawn.y)
            if error > 4, now - feedforwardStartedAt > 0.032 {
                log("dock menu: copied animation off slot by \(String(format: "%.1f", error))pt, "
                    + "falling back to predicted feedback")
                removeShiftAnimations()
                feedforwardEndsAt = 0
                lastDrawnSample = nil
            } else {
                return
            }
        }

        // Feedback, for a morph with no animation to copy and for
        // everything after one ends. The presentation layers say where
        // the platter is drawn at the sampling instant, but a transform
        // set now is displayed at the link's target timestamp, a frame
        // of morph later; correcting the sample as it stands trails
        // the morph by that frame's travel and then settles back, which
        // is a small hop of its own. So the unshifted center is carried
        // forward at its sampled velocity to the frame the shift will
        // actually be seen in.
        let presShift = presentationShift(of: container)
        let unshifted = CGPoint(x: drawn.x - presShift.x, y: drawn.y - presShift.y)
        var predicted = unshifted
        if let sample = lastDrawnSample, let link {
            let elapsed = now - sample.at
            if elapsed > 0.003, elapsed < 0.05 {
                let horizon = min(max(link.targetTimestamp - now, 0), 0.025)
                func carry(_ delta: CGFloat) -> CGFloat {
                    min(max(delta / CGFloat(elapsed), -700), 700) * CGFloat(horizon)
                }
                predicted = CGPoint(x: unshifted.x + carry(unshifted.x - sample.center.x),
                                    y: unshifted.y + carry(unshifted.y - sample.center.y))
            }
        }
        lastDrawnSample = (unshifted, now)
        let shift = CGPoint(x: target.x - predicted.x, y: target.y - predicted.y)
        guard abs(shift.x) <= Self.maximumShift, abs(shift.y) <= Self.maximumShift else {
            // One wild frame -- the platter measured mid-swap, or a
            // neighbouring icon's menu -- must not freeze the watch;
            // the frame is skipped and the last good shift stays, which
            // is all freezing would have drawn anyway. A real drag out
            // is frozen through the model.
            if !didLogWildShift {
                didLogWildShift = true
                log("dock menu: shift \(describe(shift)) past any clamp, frame skipped "
                    + "drawn \(describe(drawn)) slot \(describe(target)) actual \(describe(modelShift))")
            }
            return
        }
        if !didLogSettled, now - platterSeenAt > 0.7 {
            didLogSettled = true
            log("dock menu: settled drawn \(describe(drawn)) slot \(describe(target)) "
                + "applied \(describe(appliedShift)) actual \(describe(modelShift)) "
                + "platter bounds \(describe(platter.bounds)) frame \(describe(platter.frame)) "
                + "container frame \(describe(container.frame))")
        }
        guard abs(shift.x - modelShift.x) > 0.01 || abs(shift.y - modelShift.y) > 0.01 else { return }
        apply(shift)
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
    /// transform and position, from the view up to the window. Sublayer
    /// transforms are not read; the menu's hierarchy has none worth the
    /// name, and one appearing would only bias the measurement, not
    /// break it.
    private static func drawnCenter(of view: UIView, in window: UIWindow) -> CGPoint? {
        center(of: view, in: window, presentation: true)
    }

    /// The same walk through the model layers (where the system is
    /// sending the view) or, with `requirePresentation`, only through a
    /// render tree that really exists: before a newly built menu's
    /// first commit there is none, and falling back to the model there
    /// would mistake the clamp's destination for what is drawn.
    private static func center(of view: UIView, in window: UIWindow,
                               presentation: Bool, requirePresentation: Bool = false) -> CGPoint? {
        func resolvedLayer(of view: UIView) -> CALayer? {
            guard presentation else { return view.layer }
            if let presented = view.layer.presentation() { return presented }
            return requirePresentation ? nil : view.layer
        }
        guard let first = resolvedLayer(of: view) else { return nil }
        var point = CGPoint(x: first.bounds.midX, y: first.bounds.midY)
        var current: UIView? = view
        while let step = current, step !== window {
            guard let layer = resolvedLayer(of: step) else { return nil }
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

    /// The shift the container is drawn with right now, a copied
    /// animation's mid-flight value included.
    private func presentationShift(of container: UIView) -> CGPoint {
        if let presented = container.layer.presentation() {
            return CGPoint(x: presented.transform.m41 - containerBase.tx,
                           y: presented.transform.m42 - containerBase.ty)
        }
        return CGPoint(x: container.transform.tx - containerBase.tx,
                       y: container.transform.ty - containerBase.ty)
    }

    /// Where the platter is drawn without our shift, or nil while it
    /// has never been committed.
    private func drawnUnshiftedCenter(of platter: UIView, in window: UIWindow,
                                      container: UIView) -> CGPoint? {
        guard let drawn = Self.center(of: platter, in: window, presentation: true,
                                      requirePresentation: true) else { return nil }
        let shift = presentationShift(of: container)
        return CGPoint(x: drawn.x - shift.x, y: drawn.y - shift.y)
    }

    private func removeShiftAnimations() {
        for key in Self.shiftAnimationKeys {
            container?.layer.removeAnimation(forKey: key)
            for backdrop in backdrops { backdrop.view.layer.removeAnimation(forKey: key) }
        }
    }

    // MARK: Copying the system's own animation

    private struct MotionAnimation {
        let layer: CALayer
        let animation: CAPropertyAnimation
        var keyPath: String { animation.keyPath ?? "" }
    }

    /// The animations that could be moving the platter's center, on it
    /// or on a wrapper between it and the container: position or
    /// translation, whole or by axis (a UIKit spring is per axis), and
    /// a whole transform only when its translation really changes, so
    /// the highlight's scale is never mistaken for the move.
    private func motionAnimations() -> [MotionAnimation] {
        guard let platter, let container else { return [] }
        let moving = ["position", "position.x", "position.y",
                      "transform.translation", "transform.translation.x", "transform.translation.y"]
        var result: [MotionAnimation] = []
        var current: UIView? = platter
        while let view = current, view !== container {
            for key in view.layer.animationKeys() ?? [] {
                guard let animation = view.layer.animation(forKey: key) as? CAPropertyAnimation,
                      let keyPath = animation.keyPath,
                      animation.duration > 0, animation.speed != 0 else { continue }
                if moving.contains(keyPath)
                    || (keyPath == "transform"
                        && Self.displacement(of: animation).map { hypot($0.x, $0.y) > 0.5 } == true) {
                    result.append(MotionAnimation(layer: view.layer, animation: animation))
                }
            }
            current = view.superview
        }
        return result
    }

    private func animationKeyDump() -> String {
        guard let platter, let container else { return "none" }
        var parts: [String] = []
        var current: UIView? = platter
        while let view = current, view !== container, parts.count < 12 {
            for key in view.layer.animationKeys() ?? [] {
                let animation = view.layer.animation(forKey: key)
                let keyPath = (animation as? CAPropertyAnimation)?.keyPath ?? "?"
                parts.append("\(name(of: view)):\(key)=\(keyPath)")
            }
            current = view.superview
        }
        return parts.isEmpty ? "none" : parts.joined(separator: ",")
    }

    /// Carries the shift from `startShift` to `endShift` on a copy of
    /// the animation the system is moving the platter with -- same
    /// begin time, duration, timing curve and spring, only the values
    /// turned around -- so the clamp is cancelled at every instant of
    /// the morph instead of a frame after each sample of it. The
    /// copied values are the slot's own shifts, not the platter's
    /// positions, so a scaled wrapper or a shadow's padding cannot
    /// bias them; a spring's initial velocity is relative to its own
    /// travel and is kept as copied. The model transform is set to the
    /// end shift first, so the animation ending lands exactly where
    /// feedback would hold it. False, with nothing touched, when no
    /// animation can be copied: the caller falls back to predicted
    /// feedback, and the menu is never left worse than the system's.
    private func installFeedforward(startShift: CGPoint, endShift: CGPoint, preCommit: Bool,
                                    previousModelAt: CFTimeInterval, now: CFTimeInterval) -> Bool {
        guard let container else { return false }
        let motions = motionAnimations()
        func best(_ keyPaths: [String]) -> MotionAnimation? {
            motions.filter { keyPaths.contains($0.keyPath) }.max { first, second in
                let a = Self.displacement(of: first.animation).map { hypot($0.x, $0.y) } ?? 0
                let b = Self.displacement(of: second.animation).map { hypot($0.x, $0.y) } ?? 0
                return a < b
            }
        }
        let xMotion = best(["position.x", "transform.translation.x"])
        let yMotion = best(["position.y", "transform.translation.y"])
        let whole = xMotion == nil && yMotion == nil
            ? best(["position", "transform.translation", "transform"]) : nil
        guard xMotion != nil || yMotion != nil || whole != nil else {
            if !didLogNoMotion {
                didLogNoMotion = true
                log("dock menu: clamp \(describe(endShift)) with no motion animation to copy "
                    + "(keys \(animationKeyDump())), predicted feedback holds it")
            }
            return false
        }

        // Built whole before anything is touched, so a copy that fails
        // halfway cannot leave the full shift applied at once.
        var planned: [(layer: CALayer, key: String, animation: CAPropertyAnimation)] = []
        var endsAt = now
        var used: [String] = []
        let targets: [(view: UIView, base: CGAffineTransform, sign: CGFloat)] =
            [(container, containerBase, 1)] + backdrops.map { ($0.view, $0.base, -1) }
        for target in targets {
            if let whole {
                guard let copied = copyMotion(whole, for: target.view.layer, preCommit: preCommit,
                                              previousModelAt: previousModelAt, now: now),
                      Self.setWhole(copied.animation, motion: whole, base: target.base,
                                    sign: target.sign, start: startShift, end: endShift)
                else { continue }
                planned.append((target.view.layer, Self.shiftAnimationKeys[2], copied.animation))
                endsAt = max(endsAt, copied.endsAt)
                if target.view === container {
                    used.append("\(whole.keyPath) \(String(format: "%.2f", whole.animation.duration))s")
                }
                continue
            }
            for (motion, isX) in [(xMotion, true), (yMotion, false)] {
                guard let motion,
                      let copied = copyMotion(motion, for: target.view.layer, preCommit: preCommit,
                                              previousModelAt: previousModelAt, now: now)
                else { continue }
                copied.animation.keyPath = isX ? "transform.translation.x" : "transform.translation.y"
                let base = isX ? target.base.tx : target.base.ty
                let start = base + target.sign * (isX ? startShift.x : startShift.y)
                let end = base + target.sign * (isX ? endShift.x : endShift.y)
                guard Self.setComponent(copied.animation, start: start, end: end) else { continue }
                planned.append((target.view.layer, Self.shiftAnimationKeys[isX ? 0 : 1], copied.animation))
                endsAt = max(endsAt, copied.endsAt)
                if target.view === container {
                    used.append("\(motion.keyPath) \(String(format: "%.2f", motion.animation.duration))s")
                }
            }
        }
        guard planned.contains(where: { $0.layer === container.layer }) else {
            log("dock menu: motion animation would not copy (keys \(animationKeyDump())), "
                + "predicted feedback holds it")
            return false
        }
        removeShiftAnimations()
        apply(endShift)
        for plan in planned { plan.layer.add(plan.animation, forKey: plan.key) }
        feedforwardStartedAt = now
        feedforwardEndsAt = endsAt
        log("dock menu: copied \(used.joined(separator: "+")) shift \(describe(startShift))->\(describe(endShift)) "
            + "\(preCommit ? "in the menu's own commit" : "on display link, begin backdated")")
        return true
    }

    /// A copy of a system animation with its timing intact. Before the
    /// commit a begin time of zero is left zero, so copy and original
    /// start in the same commit; caught on the display link instead,
    /// the copy is backdated to between the last look at the old model
    /// and now, so it is rendered at the original's phase rather than
    /// replayed from the start. An explicit begin time is carried
    /// across layer time spaces as it stands.
    private func copyMotion(_ motion: MotionAnimation, for layer: CALayer, preCommit: Bool,
                            previousModelAt: CFTimeInterval,
                            now: CFTimeInterval) -> (animation: CAPropertyAnimation, endsAt: CFTimeInterval)? {
        guard let copy = motion.animation.copy() as? CAPropertyAnimation else { return nil }
        copy.delegate = nil
        copy.isAdditive = false
        copy.isCumulative = false
        copy.fillMode = .both
        copy.isRemovedOnCompletion = true
        let begin: CFTimeInterval
        if motion.animation.beginTime != 0 {
            begin = motion.layer.convertTime(motion.animation.beginTime, to: nil)
            copy.beginTime = layer.convertTime(begin, from: nil)
        } else if preCommit {
            begin = now
            copy.beginTime = 0
        } else {
            begin = previousModelAt > 0 && previousModelAt < now ? (previousModelAt + now) / 2 : now
            copy.beginTime = layer.convertTime(begin, from: nil)
        }
        let speed = copy.speed == 0 ? 1.0 : Double(copy.speed)
        return (copy, begin + copy.duration / speed + 0.05)
    }

    /// Points a copied per-axis animation at the shift's own values. A
    /// keyframe curve is remapped by where each value sits between its
    /// first and last, so its shape survives the turn-around.
    private static func setComponent(_ copy: CAPropertyAnimation, start: CGFloat, end: CGFloat) -> Bool {
        if let keyframes = copy as? CAKeyframeAnimation {
            guard let values = keyframes.values, values.count > 1 else { return false }
            let numbers = values.compactMap { ($0 as? NSNumber).map { CGFloat($0.doubleValue) } }
            guard numbers.count == values.count, let first = numbers.first, let last = numbers.last
            else { return false }
            keyframes.values = numbers.map { value in
                NSNumber(value: Double(last == first ? end : start + (end - start) * (value - first) / (last - first)))
            }
            return true
        }
        if let basic = copy as? CABasicAnimation {
            basic.fromValue = NSNumber(value: Double(start))
            basic.toValue = NSNumber(value: Double(end))
            basic.byValue = nil
            return true
        }
        return false
    }

    /// The same for a whole-position animation, carried on the
    /// container's transform.
    private static func setWhole(_ copy: CAPropertyAnimation, motion: MotionAnimation,
                                 base: CGAffineTransform, sign: CGFloat,
                                 start: CGPoint, end: CGPoint) -> Bool {
        copy.keyPath = "transform"
        func value(_ shift: CGPoint) -> NSValue {
            NSValue(caTransform3D: CATransform3DMakeAffineTransform(
                base.concatenating(CGAffineTransform(translationX: sign * shift.x, y: sign * shift.y))))
        }
        if let keyframes = copy as? CAKeyframeAnimation {
            guard let values = keyframes.values, values.count > 1 else { return false }
            let points = values.compactMap { pointValue($0, keyPath: motion.keyPath) }
            guard points.count == values.count, let first = points.first, let last = points.last
            else { return false }
            func axis(_ value: CGFloat, _ from: CGFloat, _ to: CGFloat,
                      _ start: CGFloat, _ end: CGFloat) -> CGFloat {
                to == from ? end : start + (end - start) * (value - from) / (to - from)
            }
            keyframes.values = points.map { point in
                value(CGPoint(x: axis(point.x, first.x, last.x, start.x, end.x),
                              y: axis(point.y, first.y, last.y, start.y, end.y)))
            }
            return true
        }
        if let basic = copy as? CABasicAnimation {
            basic.fromValue = value(start)
            basic.toValue = value(end)
            basic.byValue = nil
            return true
        }
        return false
    }

    private static func pointValue(_ value: Any?, keyPath: String) -> CGPoint? {
        guard let value = value as? NSValue else { return nil }
        switch keyPath {
        case "position": return value.cgPointValue
        case "transform.translation":
            let size = value.cgSizeValue
            return CGPoint(x: size.width, y: size.height)
        case "transform":
            let transform = value.caTransform3DValue
            return CGPoint(x: transform.m41, y: transform.m42)
        default: return nil
        }
    }

    /// How far an animation travels, where its values can be read, so
    /// the layer really moving the platter wins over one idling beside
    /// it.
    private static func displacement(of animation: CAPropertyAnimation) -> CGPoint? {
        let keyPath = animation.keyPath ?? ""
        let ends: (Any?, Any?)?
        if let basic = animation as? CABasicAnimation {
            ends = (basic.fromValue, basic.toValue)
        } else if let keyframes = animation as? CAKeyframeAnimation,
                  let values = keyframes.values, let first = values.first, let last = values.last {
            ends = (first, last)
        } else {
            ends = nil
        }
        guard let ends else { return nil }
        if keyPath.hasSuffix(".x") || keyPath.hasSuffix(".y") {
            guard let from = (ends.0 as? NSNumber)?.doubleValue,
                  let to = (ends.1 as? NSNumber)?.doubleValue else { return nil }
            return keyPath.hasSuffix(".x") ? CGPoint(x: to - from, y: 0) : CGPoint(x: 0, y: to - from)
        }
        guard let from = pointValue(ends.0, keyPath: keyPath),
              let to = pointValue(ends.1, keyPath: keyPath) else { return nil }
        return CGPoint(x: to.x - from.x, y: to.y - from.y)
    }

    // MARK: Finding the system's menu

    /// The pre-commit look's search: only the windows' own subviews,
    /// where the system adds the container, cheap enough for every
    /// run-loop cycle of a press. The tiered search below stays on the
    /// display link for anything this misses.
    private func findContainerFast() -> UIView? {
        guard let sourceWindow else { return nil }
        let windows = [sourceWindow]
            + (sourceWindow.windowScene?.windows.filter { $0 !== sourceWindow } ?? [])
        for window in windows {
            if let found = window.subviews.first(where: { name(of: $0).contains("ContextMenuContainer") }) {
                return found
            }
        }
        return nil
    }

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
        let views = descendants(of: window, depth: 3, limit: 400)
        if let named = views.first(where: { name(of: $0.view).contains("ContextMenuContainer") }) {
            return named.view
        }
        if let large = views.first(where: {
            name(of: $0.view).contains("ContextMenu")
                && $0.view.bounds.width >= window.bounds.width / 2
                && $0.view.bounds.height >= window.bounds.height / 2
        }) {
            return large.view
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
    private func collectBackdrops(in view: UIView, depth: Int, window: UIWindow, platter: UIView) {
        guard depth > 0 else { return }
        for child in view.subviews where !child.isHidden {
            let childName = name(of: child)
            let isBackdrop = !platter.isDescendant(of: child)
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
        var result: [(view: UIView, depth: Int)] = []
        var queue = root.subviews.map { (view: $0, depth: 1) }
        while !queue.isEmpty, result.count < limit {
            let next = queue.removeFirst()
            result.append(next)
            if next.depth < depth {
                queue += next.view.subviews.map { (view: $0, depth: next.depth + 1) }
            }
        }
        return result
    }

    // MARK: The log

    private func log(_ message: String) {
        LCNavLog("[LCNav] %@", message)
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
/// same amount, and a report of whether the finger is on it, which is
/// when HomeDockContextMenuCalibrator starts and ends its watch.
private struct HomeDockIconButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.3 : 0)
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
