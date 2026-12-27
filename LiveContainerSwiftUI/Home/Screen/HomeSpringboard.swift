//
//  HomeSpringboard.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Everything on the Home Screen itself, laid out on the whole screen: the
/// pages, the dock, the search pill (or the Home button in its place), the
/// open folder, edit mode's buttons over it, the icon being dragged over
/// everything, and the launch zoom. Positions come
/// from HomeMetrics, in the screen's coordinate space, which the drag gesture
/// uses too.
struct HomeSpringboard: View {
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// The namespace Settings and app settings zoom out of icons in.
    let zoomNamespace: Namespace.ID

    @Environment(HomeScreenModel.self) private var model
    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var system
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homeButtonEdge) private var homeButtonEdge
    @EnvironmentObject private var sceneDelegate: SceneDelegate
    /// Whether the iPad's dock shows recent apps, as Settings > Appearance says.
    @AppStorage(HomeDockRecents.settingKey) private var showsDockRecents = true

    var body: some View {
        ZStack(alignment: .topLeading) {
            Group {
                // On iPhone the pages sink back and blur as search comes in,
                // as far as a pull down has brought it. iPad's search leaves
                // them as they are.
                HomePagesView(metrics: metrics, zoomNamespace: zoomNamespace)
                    .scaleEffect(1 - (1 - HomeDesign.searchScale) * model.searchBackdropPresence)
                    .blur(radius: HomeDesign.searchBlur * model.searchBackdropPresence)

                // The dock only fades away as search comes in on iPhone, as on
                // iOS. Blurring or shrinking glass makes it redraw unevenly
                // every frame. On iPad it stays.
                HomeDock(metrics: metrics, zoomNamespace: zoomNamespace)
                    .opacity(1 - model.searchBackdropPresence)

                // The row above the dock fades away as search comes in, on
                // iPad too, where search shows the Home button there instead.
                Group {
                    // iPadOS and iPhones with a Home button have no search pill,
                    // only the page dots.
                    HomePillRow(
                        homeButtonScale: metrics.pillButtonScale,
                        isBare: metrics.isDockFlush || !SharedModel.isPhone,
                        isOnBrightBackdrop: isPillOnBrightBackdrop
                    )
                        .position(metrics.pillCenter)

                    // An iPad turned so its Home button is beside the screen,
                    // or above it, has Ncontainer's Home button there instead.
                    if homeButtonEdge != .bottom {
                        HomeEdgeButton(edge: homeButtonEdge, metrics: metrics)
                    }
                }
                .opacity(1 - model.searchPresence)
            }
            // An open folder shows the Home Screen blurred behind it. That
            // blurred backdrop lives under this view, in the window with the
            // wallpaper (HomeWallpaperLayer), so it follows the wallpaper's
            // slight zoom when a screen opens from inside the folder instead
            // of scaling with the Home Screen. The Home Screen itself steps
            // out of the way while the folder is open.
            // The desktop itself stays put (no opacity animation, which
            // flattened the whole layer and flashed); the open folder covers
            // it with its own blurred picture, which fades in and out.
            .accessibilityHidden(model.isFolderShown)

            HomeFolderView(metrics: metrics, zoomNamespace: zoomNamespace)

            if model.isEditing {
                HomeEditControls(metrics: metrics)
                    .transition(.opacity)
            }

            HomeLiftedIcon(metrics: metrics)

            HomeFolderFormationOverlay(metrics: metrics)

            if let zoom = model.launchZoom {
                HomeLaunchZoomView(zoom: zoom, metrics: metrics)
                    .id(zoom.id)
            }

            // The app switcher's desktop door: no view of its own,
            // a probe that puts a gated left screen-edge pan on the
            // window (HomeAppSwitcherDesktopEdge). Never hit: the
            // recognizer is on the window, this only says which.
            HomeAppSwitcherDesktopEdge(model: model)
                .frame(width: 0, height: 0)
                .allowsHitTesting(false)
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .coordinateSpace(.named(HomeDesign.coordinateSpace))
        // Measured in the Home Screen's coordinate space, as edit mode's drag is.
        .onDrop(of: [HomeIconDropDelegate.iconType], delegate: HomeIconDropDelegate(model: model))
        .onChange(of: metrics, initial: true, publishMetrics)
        .onChange(of: scenePhase) {
            if scenePhase == .active {
                publishMetrics()
            }
        }
        .onChange(of: showsDockRecents) {
            model.setShowsDockRecents(showsDockRecents)
        }
        .onAppear(perform: registerBuiltInCardOpener)
    }

    /// How a Settings or Sources card opens its screen, handed to
    /// the switcher every time the desktop stands — which is
    /// before any edge can pause on it, in an app or on the desktop
    /// alike, since no cover exists that this desktop did not put
    /// up. The ordinary icon path whole (`open`), so the screen
    /// zooms out of its real icon through the same presentation,
    /// notes itself opened, and cards itself again once it lands;
    /// no second way in to drift from it. What that costs, plainly:
    /// a card does not grow into the screen from the card, and an
    /// icon not on the page showing (or under an open folder)
    /// leaves the system zoom no source to grow from, which it
    /// answers with its own fallback rather than the icon's.
    /// Dropped, and logged, while another cover stands: presenting
    /// into a presentation is the failure the switcher's shields
    /// exist to prevent, and a silent second cover is worse than
    /// a tap that did nothing.
    private func registerBuiltInCardOpener() {
        let model = model
        // The cross-page close's question, answered by the one
        // owner of the layout and the page showing. Asked at an
        // edge release, on the main thread by construction.
        HomeCrossPageClose.iconIsOnShowingPage = { [weak model] id in
            MainActor.assumeIsolated { model?.iconIsOnShowingPage(id) }
        }
        // The switcher still's icon, from the same owner.
        HomeAppSwitcher.desktopIconFrame = { [weak model] id in
            MainActor.assumeIsolated { model?.desktopIconFrame(id) }
        }
        // Raised in the caller's own breath where the caller is
        // the main thread, which every switcher door is: the
        // Task hop this used to take cost a runloop or more of
        // a grown card's still standing frozen over nothing,
        // and since 2026-12-21 that mount is the whole of the
        // wait before the hand can scroll the screen it tapped
        // into (the handoff passes touches through the frame
        // the screen appears). The verdict is synchronous, so
        // off the main thread the open is refused outright
        // below rather than hopped: a handoff cannot wait on
        // an appearance nobody has promised yet.
        let openBuiltIn: @MainActor (String, Bool) -> Bool = { [weak model] id, unanimated in
            guard let model else {
                LCNavLog("[LCNav] built-in card open refused id=%@: no model", id)
                return false
            }
            // Every presentation this view owns, read before the
            // raise: SwiftUI presents one thing at a time from
            // this hierarchy, and a screen raised into an occupied
            // slot is dropped or queued behind a sheet the grown
            // card's still then covers whole -- no appearance, no
            // dismissal, no signal of any kind to wait on. Refused
            // here, in the open's own breath, the handoff puts
            // the cards back and the sheet/alert standing is the
            // person's to answer. (The guest cover and the
            // presented screen are the same slot's other tenants.)
            let presentationStanding = model.presentedScreen != nil
                || LCZoomCoverState.shared.cover != nil
                || model.pendingRemoval != nil
                || model.pendingWidgetRemoval != nil
                || model.pendingFolderRemoval != nil
                || model.isAddingWidget || model.isCustomizing
                || model.isChoosingIPA || model.isEnteringInstallURL
                || model.shortcutRequest != nil
                || model.isAddingMultitaskApp
            guard !presentationStanding else {
                LCNavLog("[LCNav] built-in card open refused id=%@: a cover/presentation stands", id)
                return false
            }
            LCNavLog("[LCNav] built-in card open id=%@ unanimated=%@",
                     id, unanimated ? "yes" : "no")
            // The same cover and the same kept screen the icon
            // opens; this only names the door in its log.
            HomeBuiltInScreenKeepAlive.noteEntry("card")
            var accepted = false
            let raise = {
                switch id {
                case "settings": accepted = model.open(.settings)
                case "sources": accepted = model.open(.sources)
                default:
                    LCNavLog("[LCNav] built-in card open refused id=%@: unknown id", id)
                }
            }
            if unanimated {
                // Under a card already grown to the full screen:
                // the icon zoom would be a second entrance
                // underneath the first, so the screen simply
                // stands, and the switcher's still goes once it
                // does. The same transaction the unanimated
                // close under the cards takes.
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { raise() }
            } else {
                raise()
            }
            return accepted
        }
        HomeAppSwitcher.builtInOpener = { id, unanimated in
            if Thread.isMainThread {
                return MainActor.assumeIsolated { openBuiltIn(id, unanimated) }
            }
            // Off the main thread there is no synchronous verdict
            // to give, and pretending acceptance would strand a
            // handoff on an appearance nobody promised: refused,
            // logged. Every switcher door is main-thread by
            // construction, so this is a door that does not exist
            // yet answering honestly.
            LCNavLog("[LCNav] built-in card open refused id=%@: off the main thread", id)
            return false
        }
    }

    /// Whether the wallpaper behind the search pill is bright, where its text
    /// and dots turn dark.
    private var isPillOnBrightBackdrop: Bool {
        let pill = CGRect(
            x: metrics.pillCenter.x - HomeDesign.pillBackdropWidth / 2,
            y: metrics.pillCenter.y - HomeDesign.pillHeight / 2,
            width: HomeDesign.pillBackdropWidth,
            height: HomeDesign.pillHeight
        )
        let brightness = wallpaper.brightness(behind: pill, onScreenOf: metrics.size, isDark: system.isDark) ?? 0
        return brightness > HomeDesign.brightBackdrop
    }

    /// Hands this screen's metrics to the model, for dragging, the launch zoom
    /// and search. Only the main window's Home Screen does: on iPad, a second
    /// window that opens only to close again would leave its own size behind.
    /// The main window hands them over again whenever it comes to the front,
    /// in case another window's size got there meanwhile. On iPad they also
    /// go to `padMetrics`, which search follows as the window changes size.
    private func publishMetrics() {
        guard MainWindow.isMain(sceneDelegate.window?.windowScene), model.metrics != metrics else {
            return
        }
        model.metrics = metrics
        if !SharedModel.isPhone {
            model.padMetrics = metrics
        }
    }
}


/// Draws the icons that shrink from full size into the first places of a
/// newly forming folder, while the drop that forms it is finishing.
struct HomeFolderFormationOverlay: View {
    let metrics: HomeMetrics

    @Environment(HomeScreenModel.self) private var model
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.folderFormationGhosts) { ghost in
                HomeFolderFormationGhostView(ghost: ghost, metrics: metrics,
                                             app: app(for: ghost.item), darkModeIcon: darkModeIcon)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func app(for item: HomeItem) -> LCAppModel? {
        guard case .app(let key) = item else { return nil }
        return model.apps[key]
    }
}

private struct HomeFolderFormationGhostView: View {
    let ghost: HomeFolderFormationGhost
    let metrics: HomeMetrics
    let app: LCAppModel?
    let darkModeIcon: Bool

    @State private var settled = false

    var body: some View {
        ZStack(alignment: .topLeading) {
            // The glass folder the drop opened around the target icon
            // shrinks onto the tile the finished folder takes, so the folder
            // that appears is this one, settled — instead of the glass
            // vanishing and a new folder appearing in its place.
            if ghost.showsGlass {
                Color.clear
                    .frame(width: metrics.iconSize, height: metrics.iconSize)
                    .homeFolderGlass(cornerRadius: metrics.iconCornerRadius)
                    .scaleEffect(settled ? ghost.glassEndScale : ghost.glassStartScale)
                    // Stays on the tile the folder takes: only its size
                    // shrinks, so the folder never slides about while it forms.
                    .position(ghost.startCenter)
            }
            HomeIconContent(item: ghost.item, app: app, metrics: metrics, showsLabel: false, darkModeIcon: darkModeIcon)
                .frame(width: metrics.iconSize, height: metrics.iconSize)
                .scaleEffect(settled ? ghost.endScale : ghost.startScale)
                .position(settled ? ghost.endCenter : ghost.startCenter)
                .shadow(color: .black.opacity(settled ? 0 : 0.16), radius: 10, y: 5)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear {
            withAnimation(HomeDesign.drop) {
                settled = true
            }
        }
    }
}
