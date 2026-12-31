//
//  HomeScreenView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Ncontainer's main screen: a Home Screen like the iPhone's, on the halo
/// wallpaper it comes with or a photo chosen for it, under the real status
/// bar. It shows the apps inside Ncontainer on
/// pages of icons with a dock, opens them with a tap, and opens Settings, an
/// app's settings and search over itself. It is the main window's root, so it
/// also runs HomeRouter's launch checks and links.
struct HomeScreenView: View {
    @Environment(HomeScreenModel.self) private var model
    @Environment(HomeRouter.self) private var router
    @Environment(AppLaunchCoordinator.self) private var coordinator
    @Environment(WallpaperStore.self) private var wallpaper
    @Environment(SystemAppearance.self) private var system
    /// Customize's large-icons, no-labels switch: the names go and the
    /// icons, folders and widgets grow by 76/64 where they stand.
    @AppStorage(HomeIconStyleChoice.hideLabelsKey, store: LCUtils.appGroupUserDefault) private var hideIconLabels = false
    /// How the desktop blurs behind search, as Settings >
    /// Appearance picks; the system-material style stands its
    /// one material here, over the desktop and under search.
    @AppStorage(HomeSearchBackdropStyle.settingKey)
    private var searchBackdropStyle = HomeSearchBackdropStyle.pageBlur
    /// Whether the photo is up in the window under the Home Screen, which it
    /// is drawn here in full until.
    @State private var isBackdropUp = false
    @Namespace private var zoomNamespace
    var body: some View {
        // The wallpaper and its Dark Mode dimming are drawn at the bottom
        // of the window; the Home Screen draws only search's blur over
        // them (or the photo itself until the layer is up). A screen
        // opened over the Home Screen zooms with the system's zoom, which
        // scales this view, so keeping those effects out of it lets them
        // follow the wallpaper's own slight zoom instead.
        let isDimmed = wallpaper.isCustom && wallpaper.dimsInDarkMode && system.isDark
        homeScreen
            .background {
                HomeWallpaperOverlay(isBackdropUp: isBackdropUp)
                HomeWallpaperLayerHost(
                    image: wallpaper.image,
                    dimmed: isDimmed
                ) { isUp in
                    if isBackdropUp != isUp {
                        isBackdropUp = isUp
                    }
                }
            }
            .onChange(of: model.presentedScreen?.id) { _, screenID in
                // The wallpaper's slight enlargement is not driven from
                // here: it rides the cover transition itself
                // (HomeWallpaperLayer.driveScreenZoom), in step with
                // the icon zoom. Only a cover torn down under the
                // cards stands it back at rest here, unseen, so the
                // still's copy and the live layer meet at the swap.
                if screenID == nil, HomeAppSwitcher.isShown {
                    HomeWallpaperLayer.shared.setScreenZoom(progress: 0)
                }
                // The one live blurred layer under the zoom,
                // Settings, Sources and an app's settings alike:
                // stood before the state moved (the model's
                // present), here only re-placed over the root
                // wherever the system has it, and out as the
                // screen goes home — unless the cards stand over
                // it, whose ground it now is, teardown or not.
                if screenID != nil {
                    if HomeWallpaperLayer.zoomBlurEnabled {
                        HomeWallpaperLayer.shared.setDesktopBlur(true, duration: 0.38)
                    }
                } else if !HomeAppSwitcher.isShown {
                    // Off, no fade either: the desktop is sharp the
                    // whole way home and no backdrop pass runs.
                    HomeWallpaperLayer.shared.setDesktopBlur(
                        false, duration: HomeWallpaperLayer.zoomBlurEnabled ? 0.35 : 0)
                }
            }
            .onAppear {
                HomeWallpaperLayer.shared.setScreenZoom(progress: model.presentedScreen == nil ? 0 : 1)
            }
    }

    /// The Home Screen itself: its pages, its dock, and the search over it.
    private var homeScreen: some View {
        let presence = model.searchPresence

        return ZStack {
            // The Home Screen is laid out from the screen's top left corner,
            // as on iOS. A reader that covers the whole screen reads its safe
            // area as empty, so the outer reader stays in the safe area and
            // the insets are where the whole screen sits around it.
            GeometryReader { safeArea in
                GeometryReader { screen in
                    HomeSpringboard(
                        metrics: HomeMetrics(
                            size: screen.size,
                            safeArea: Self.insets(of: safeArea.size, within: screen.frame(in: .named(Self.safeAreaSpace))),
                            isPhone: SharedModel.isPhone,
                            largeIcons: hideIconLabels
                        ),
                        zoomNamespace: zoomNamespace
                    )
                }
                .ignoresSafeArea()
            }
            .coordinateSpace(.named(Self.safeAreaSpace))
            // Search's keyboard leaves the Home Screen where it is.
            .ignoresSafeArea(.keyboard)
            // Search covers the Home Screen for touches and for VoiceOver alike.
            .allowsHitTesting(!model.isSearching)
            .accessibilityHidden(model.isSearching)

            // Search's backdrop in the system-material style: the
            // one material over the desktop, its fraction walked
            // by the pull, standing here between the desktop and
            // search's dimming. It stands between searches too,
            // effect nil, so opening and closing fade the same
            // layer the pull walks. On iPad its presence is
            // always nothing, as search leaves the desktop sharp.
            if searchBackdropStyle == .systemMaterial {
                HomeSearchMaterialBackdrop(presence: model.searchBackdropPresence)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }

            // Search's dimming covers the whole screen and only fades, so
            // it has no edge as search slides in. iPad has none.
            Color.black
                .opacity(HomeDesign.searchDimming * model.searchBackdropPresence)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            if model.isSearching || model.searchPull > 0 {
                // Search slides down and fades in with the pull, and only
                // takes touches and the keyboard once it is open.
                HomeSearchView()
                    .opacity(presence)
                    .offset(y: -HomeDesign.searchPullOffset * (1 - presence))
                    .allowsHitTesting(model.isSearching)
                    .transition(.opacity)
            }

            // On iPhone, while the split screen waits for its second app, the
            // apps to open there, in its second half, over black. The picker
            // stands mounted at alpha 0 between splits, laid out with its
            // glass and its icons already drawn, so picking only fades a
            // finished panel in: inserting it at the pick built the glass
            // material and the icon grid in the fade's first frames, and
            // both popped in after the panel did.
            if SharedModel.isPhone {
                GeometryReader { safeArea in
                    GeometryReader { screen in
                        HomeSplitScreenPicker(
                            size: screen.size,
                            safeArea: Self.insets(of: safeArea.size, within: screen.frame(in: .named(Self.pickerSafeAreaSpace))),
                            metrics: model.metrics ?? .reference
                        )
                    }
                    .ignoresSafeArea()
                }
                .coordinateSpace(.named(Self.pickerSafeAreaSpace))
                .ignoresSafeArea(.keyboard)
                .opacity(model.isPickingSplitApp ? 1 : 0)
                .allowsHitTesting(model.isPickingSplitApp)
                .accessibilityHidden(!model.isPickingSplitApp)
            }
        }
        .animation(HomeDesign.modeChange, value: model.isPickingSplitApp)
        // Growing into large icons and back is one movement of every icon,
        // folder and widget around its own centre, as on iOS.
        .animation(.snappy, value: hideIconLabels)
        // The Home Screen is drawn for a dark wallpaper, whatever the
        // appearance setting. Screens opened over it keep the setting.
        .environment(\.colorScheme, .dark)
        // Edit mode's buttons take the status bar's place, and an open folder
        // blurs it away with the rest of the Home Screen, as on iOS.
        .homeStatusBarHidden(model.isEditing || model.isFolderShown)
        // No override on the window at all: it stood dark here until
        // 2026-12-21 for a white status bar over the wallpaper, and a
        // window's override outranks the scene trait SystemAppearance
        // gives the chosen appearance to, so every system menu presented
        // in this window -- an icon's long-press menu, the window
        // controls' -- and the split screen's dynamic colours stayed dark
        // in Light. The scene's trait answers for the whole window now,
        // the sheets that used to be handed it back included, and nothing
        // flips mid-transition either: the override that re-rendered the
        // zoom's source icon and flashed the window black when it changed
        // is gone whole, not merely held still. Only the SwiftUI
        // environment above stays dark, for the desktop's own drawing
        // over the wallpaper; menus and the split panel step out of it
        // with `homeChosenColorScheme()`. The status bar is the one thing
        // the window's darkness also bought: SwiftUI still reads this
        // view's dark environment, and the device test says whether that
        // alone keeps it white in Light.
        .homePresentations(zoomNamespace: zoomNamespace)
        .homeRouting(router, onRoute: model.handle)
        .onReceive(model.appsPublisher, perform: model.syncApps)
        // A download starting or ending reserves (or frees) its Home Screen
        // place at once, so its pie sits where its icon will land.
        .onChange(of: coordinator.downloadJobs.map(\.id)) { _, _ in
            model.syncInstallReservations()
        }
        .onReceive(NotificationCenter.default.publisher(for: .LCPhoneSplitDidChange)) { _ in
            model.phoneSplitDidChange()
        }
        .onReceive(NotificationCenter.default.publisher(for: .multitaskDockAddApp)) { _ in
            model.isAddingMultitaskApp = true
        }
        // An add-on selecting an official tab (`selectTab:`)
        // presents what the tab stands for on this desktop:
        // home for "apps", Settings and its Tweaks page for
        // theirs, and the tab's mapped page for an add-on's.
        // The selection was already validated where it was
        // made; a page that stopped standing since opens
        // nothing, through `open`'s own refusal.
        .onReceive(NotificationCenter.default.publisher(for: .LCUITabSelectionDidChange)) { notification in
            guard let tag = notification.object as? String else { return }
            switch tag {
            case "apps":
                model.goHome()
            case "settings":
                model.open(.settings)
            case "tweaks":
                model.openSettings(page: .tweaks)
            case "sources":
                model.open(.sources)
            default:
                if let pageID = LCAddOnPages.standingPageID(forTabTag: tag) {
                    model.open(.addOn(pageID))
                }
            }
        }
        .onChange(of: coordinator.appSettingsCloseRequests) {
            model.closeAppSettings()
        }
    }

    /// The coordinate space of the safe area, which the whole screen is
    /// measured in to find the insets.
    private static let safeAreaSpace = "HomeSafeArea"
    /// The same, for the split screen's apps on offer.
    private static let pickerSafeAreaSpace = "HomeSplitPickerSafeArea"

    /// The safe area's insets, from its size and the whole screen's frame in
    /// its coordinates, which starts above and before it by the top and
    /// leading insets.
    private static func insets(of safeArea: CGSize, within screen: CGRect) -> EdgeInsets {
        EdgeInsets(
            top: max(-screen.minY, 0),
            leading: max(-screen.minX, 0),
            bottom: max(screen.maxY - safeArea.height, 0),
            trailing: max(screen.maxX - safeArea.width, 0)
        )
    }
}
