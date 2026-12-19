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
                    // or above it, has zContainer's Home button there instead.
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
        }
        .frame(width: metrics.size.width, height: metrics.size.height)
        .coordinateSpace(.named(HomeDesign.coordinateSpace))
        // A swipe up anywhere on the desktop — on an icon, the dock too —
        // puts the app switcher up, the pull down to search
        // (HomePagesView) read the other way. Anywhere, because the
        // screen's own bottom edge is iOS's and leaves the app whole;
        // nothing else on the desktop moves vertically, so the finger
        // is free. Edit mode leaves the desktop to dragging icons, as it
        // leaves the pages, and the gate below leaves it to everything
        // else that can stand over it. No window running, nothing comes
        // up (HomeAppSwitcher).
        .simultaneousGesture(swipeUpToSwitcher, including: model.isEditing ? .subviews : .all)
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
    }

    /// The swipe up to the app switcher: mostly straight up, as the pull
    /// down to search must start mostly straight down, so a page swipe
    /// with an upward drift brings nothing in. It opens under the finger
    /// once the swipe has gone far enough rather than on the let-go —
    /// the switcher is where the finger was headed, and waiting for it
    /// to lift reads as the desktop thinking — or on a short flick let
    /// go before it got there. Measured on the screen, as the pull is.
    /// Opening again under the same finger is nothing: the switcher
    /// already up stands, and the rest of that finger lands on the
    /// desktop it started on, under the cards.
    private var swipeUpToSwitcher: some Gesture {
        DragGesture(minimumDistance: 24, coordinateSpace: .global)
            .onChanged { value in
                guard value.translation.height < -64, Self.isMostlyUp(value.translation) else { return }
                showAppSwitcher()
            }
            .onEnded { value in
                guard value.translation.height < -32,
                      value.predictedEndTranslation.height < -180,
                      Self.isMostlyUp(value.translation) else { return }
                showAppSwitcher()
            }
    }

    /// Up, and not far sideways on the way: the pull down's own measure,
    /// turned over.
    private static func isMostlyUp(_ translation: CGSize) -> Bool {
        translation.height < 0 && abs(translation.width) < -translation.height * 0.6
    }

    /// The switcher, only from the desktop standing plain: not out of
    /// edit mode or an icon being dragged or resized, not over search, a
    /// folder, a screen such as Settings, a launch zoom, a picker or a
    /// sheet — every one of those has the finger already, or a way out of
    /// its own. Read as the finger moves rather than as it lands, so a
    /// long press that turns into edit mode under the same finger is
    /// edit mode's drag, never a swipe up. A window on stage needs no
    /// gate: its guest takes its own touches, so only the desktop around
    /// it can be swiped, which is exactly where the switcher should
    /// come from.
    private func showAppSwitcher() {
        guard !model.isEditing, model.drag == nil, !model.isDropping, !model.isMenuDragging,
              model.widgetResize == nil, model.folderResize == nil,
              !model.isSearching, model.searchPull == 0,
              !model.isFolderShown, model.openFolderID == nil,
              model.presentedScreen == nil, !model.isCoveredByScreen,
              model.launchZoom == nil,
              !model.isPickingSplitApp, !model.isAddingMultitaskApp,
              !model.isAddingWidget, !model.isCustomizing,
              !model.isChoosingIPA, !model.isEnteringInstallURL,
              !HomeAppSwitcher.isShown else { return }
        HomeAppSwitcher.show()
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
