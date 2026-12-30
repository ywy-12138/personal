//
//  HomeScreenModel+Opening.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Opening things from the Home Screen: apps, which zoom open from their icon
/// before Ncontainer turns into them, Settings and an app's settings, which
/// open over the Home Screen, and the actions in an app's long-press menu.
extension HomeScreenModel {
    /// Opens what an icon stands for, unless edit mode is on or search covers
    /// the icons: Settings, or the app, after Face ID when the app is locked.
    /// A folder opens in edit mode too, as on iOS. The return is
    /// whether the open was accepted at all: a grown built-in
    /// card's handoff fails on a false in the same breath,
    /// where a silent return used to leave it waiting for an
    /// appearance that was never coming (searching, editing or
    /// dragging standing over the desktop the cards rose from).
    @discardableResult
    func open(_ item: HomeItem) -> Bool {
        guard !isSearching, drag == nil else {
            LCNavLog("[LCNav] home open refused: searching=%@ dragging=%@",
                     isSearching ? "yes" : "no", drag != nil ? "yes" : "no")
            return false
        }
        if case .folder(let id) = item {
            openFolder(id)
            return true
        }
        // Folder and edit mode hide the status bar on the
        // desktop: the cover keeps it hidden until settled.
        if isEditing || isFolderShown {
            LCZoomCoverState.shared.noteNextCoverStatusBarHidden()
        }
        guard !isEditing else {
            LCNavLog("[LCNav] home open refused: editing")
            return false
        }
        switch item {
        case .settings:
            present(.settings)
            noteOpenedBehindScreen(item)
            return true
        case .sources:
            present(.sources)
            noteOpenedBehindScreen(item)
            return true
        case .addOn(let id):
            // An icon whose page no longer stands -- switched
            // off under a desktop that has not answered yet, or
            // a builder that was never registered -- opens
            // nothing rather than a screen with nobody in it.
            guard addOnPageIDs.contains(id), LCAddOnPages.page(id: id) != nil else {
                LCNavLog("[LCNav] home open refused: add-on page %@ not standing", id)
                return false
            }
            present(.addOn(id))
            noteOpenedBehindScreen(item)
            return true
        case .app(let key):
            guard let app = apps[key] else {
                LCNavLog("[LCNav] home open refused: no app for key")
                return false
            }
            launch(app, from: item)
            return true
        case .folder, .widget, .blank:
            return false
        }
    }

    /// Opens Settings standing on one of its pages, as the
    /// Settings icon's long-press menu asks: the cover is
    /// presented first and the page queued behind its arrival
    /// (SettingsNavigationStore.openPage), so the push slides
    /// in over the settled cover instead of being refused by
    /// the freeze the closed cover stands in. Refused whole
    /// where `open` is, editing and searching included, and
    /// then no page is queued for a later open either.
    func openSettings(page: SettingsPage) {
        guard open(.settings) else { return }
        SettingsNavigationStore.shared.openPage(page)
    }

    /// Refreshes every enabled source, as the Sources icon's
    /// long-press menu asks: the Sources page's own refresh,
    /// without opening it. A switched-off source is not
    /// fetched, as there.
    func refreshSources() {
        Task { await NCSourceStore.shared.refreshAll() }
    }

    /// Launches an app through the coordinator. The classic zoom
    /// starts beside signing, growing from `startFrame`, or else from its
    /// icon, or from the middle of the screen when its icon isn't showing.
    /// The page showing is saved then, as Ncontainer quits on the way into
    /// the app and comes back to it. The iPad dock's recent apps note it
    /// once the zoom covers them, as iPadOS's change behind the app, or once
    /// it has opened without the zoom, with JIT or in a window.
    func launch(_ app: LCAppModel, from item: HomeItem? = nil, startingAt startFrame: CGRect? = nil) {
        let zoomItem = item ?? .app(app.homeKey ?? "")
        // The tapped icon on screen, when there is one: a full-screen
        // multitask window zooms open out of it and shrinks back into it.
        let iconRect = startFrame ?? item.flatMap(iconFrame(of:))
        // The real icon this app's SwiftUI zoom cover grows out of, noted
        // only when that icon is on screen to be the matched source.
        if iconRect != nil, let item {
            LCZoomCoverState.shared.noteSource(item.id, bundleId: app.bundleIdentifier, relativeBundlePath: app.appInfo.relativeBundlePath)
        }
        let frame = iconRect ?? centeredIconFrame()
        let returnPage = page ?? 0
        let opened = app.homeKey.map(HomeItem.app)
        // An app that needs JIT goes to it without the zoom, so its page is
        // saved now. Any other app saves it as Ncontainer quits into it.
        if app.appInfo.isJITNeeded || app.appInfo.is32bit {
            HomeLayoutStorage.saveReturnPage(returnPage)
        }
        let zoom = HomeLaunchZoom(item: zoomItem, app: app, iconFrame: frame)
        Task {
            let didOpen = await coordinator.open(app, sourceRect: iconRect, willLaunch: {
                HomeLayoutStorage.saveReturnPage(returnPage)
                if let opened {
                    self.noteOpened(opened)
                }
                await self.playLaunchZoom(zoom)
            }, cancelLaunchFeedback: {
                self.cancelLaunchZoom(id: zoom.id)
            })
            // The open returned, one way or the other: the
            // zoom ground's work is done and its watchdog
            // dies with it, instead of the ground standing
            // over the desktop (or the guest) until a 30
            // second clock nobody needed ran out.
            finishLaunchZoom(id: zoom.id)
            if didOpen, let opened {
                noteOpened(opened)
            }
        }
    }

    /// The launch zoom cleared whole -- ground down,
    /// watchdog cancelled -- where its open returned.
    /// Only this launch's zoom: a newer launch may already
    /// stand its own.
    private func finishLaunchZoom(id: UUID) {
        if launchZoomWatchdogID == id {
            launchZoomWatchdog?.cancel()
            launchZoomWatchdog = nil
            launchZoomWatchdogID = nil
        }
        if launchZoom?.id == id {
            launchZoom = nil
        }
    }

    /// Plays the launch zoom and returns when it has filled the screen. The
    /// zoom view calls `launchZoomDidFinish()` at the end of its animation.
    private func playLaunchZoom(_ zoom: HomeLaunchZoom) async {
        await withCheckedContinuation { continuation in
            launchZoomContinuation?.resume()
            launchZoomContinuation = continuation
            launchZoomContinuationID = zoom.id
            launchZoom = zoom
        }
        // Ncontainer quits as the app opens. The zoom now runs
        // beside signing, which can take longer than the old
        // post-signing wait; only a launch that plainly never
        // happened brings the Home Screen back on this clock.
        // A signing failure cancels it at once instead.
        launchZoomWatchdog?.cancel()
        launchZoomWatchdogID = zoom.id
        launchZoomWatchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            guard !Task.isCancelled else { return }
            self?.finishLaunchZoom(id: zoom.id)
        }
    }

    /// Signing failed under the zoom: the desktop comes back
    /// at once and the launch waiting on the zoom is released
    /// (it then throws the signing error, launching nothing).
    func cancelLaunchZoom(id: UUID) {
        // Only this launch's zoom: a newer launch may already
        // stand its own, and this failure must not take it down.
        finishLaunchZoom(id: id)
        if launchZoomContinuationID == id {
            launchZoomContinuation?.resume()
            launchZoomContinuation = nil
            launchZoomContinuationID = nil
        }
    }

    /// Lets the launch go ahead once the zoom has filled the screen.
    func launchZoomDidFinish(id: UUID) {
        guard launchZoomContinuationID == id else { return }
        launchZoomContinuation?.resume()
        launchZoomContinuation = nil
        launchZoomContinuationID = nil
    }

    /// An icon's frame on screen, when it shows on the page in view -- a
    /// closed large folder's direct icon among them -- in the dock, or on
    /// the open folder's page showing.
    func iconFrame(of item: HomeItem) -> CGRect? {
        guard let metrics else {
            return nil
        }
        switch layout.slot(of: item) {
        case .page(let page, let index)?:
            guard page == (self.page ?? 0) else {
                return nil
            }
            // A large folder zooms out of the four places it takes.
            if let frame = layout.itemFrame(ofPage: page, index: index, on: metrics) {
                return frame
            }
            return metrics.iconFrame(around: layout.center(ofPage: page, index: index, on: metrics))
        case .dock(let index)?:
            // At the size the dock draws it, which an iPad dock holding more
            // than fit across it shrinks. Elsewhere it is the pages' icon size.
            let contents = dockContents(of: layout)
            let size = metrics.dockIconSize(contents)
            let center = metrics.dockIconCenter(at: index, in: contents)
            return CGRect(x: center.x - size / 2, y: center.y - size / 2, width: size, height: size)
        case .folder(let id, let index)?:
            // The open folder's panel owns its icons, on the page
            // of it showing, exactly as before.
            if id == openFolderID {
                guard isFolderShown, index / HomeFolder.iconsPerPage == (folderPage ?? 0) else {
                    return nil
                }
                return metrics.iconFrame(around: folderIconCenter(at: index, metrics: metrics))
            }
            // Closed, a large tile's direct icon stands on the
            // desktop in its own right: the place its full-screen
            // zoom is noted from and its small window's genie
            // pours out of and back into, as a plain icon's frame
            // is. Without it the tap noted no source at all, so
            // full screen got no cover and no edge swipes, and a
            // small window faded up where it stood. A cluster's
            // small icons and a 1x1 folder answer nil here, as
            // they always did: tapping them opens the folder.
            guard let direct = directTileIcon(folderID: id, index: index),
                  direct.page == (self.page ?? 0) else {
                return nil
            }
            return direct.frame
        case nil:
            return nil
        }
    }

    /// Where a closed large, wide or tall folder's direct icon
    /// stands: its page, and its frame on that page. The places
    /// are the tile's own table (`HomeFolderPlaces`, the very
    /// one the tile draws from, over the icons it draws), so
    /// the rule needs no second telling: a nine of nine is nine
    /// direct icons, a tenth turns the ninth place into a
    /// cluster that only opens the folder, and a wide, tall or
    /// four tile is direct exactly where its table says. Nil
    /// for a cluster place, an icon the tile has no place for,
    /// an icon-sized folder, or a folder on no page. The tile
    /// is the layout's resting frame, the one the page draws it
    /// at; a resize in hand is never asked, since its taps are
    /// refused while the corner is held. Cost: a few rects of
    /// arithmetic when asked -- a tap, a close, a card still --
    /// nothing standing, no snapshot, no timer.
    func directTileIcon(folderID: String, index: Int) -> (page: Int, frame: CGRect)? {
        guard let metrics,
              let folder = layout.folders[folderID],
              folder.resolvedShape != .icon,
              case .page(let page, let place)? = layout.slot(of: .folder(folderID)),
              let tile = layout.itemFrame(ofPage: page, index: place, on: metrics) else {
            return nil
        }
        let table = HomeFolderPlaces(shape: folder.resolvedShape, style: folder.layoutStyle, tileSize: tile.size)
        let places = table.places(count: min(folder.items.count, HomeFolder.tileIcons))
        guard places.indices.contains(index), !places[index].opensFolder else {
            return nil
        }
        let rect = places[index].rect
        let frame = CGRect(x: tile.minX + rect.minX, y: tile.minY + rect.minY,
                           width: rect.width, height: rect.height)
        return (page: page, frame: frame)
    }

    private func centeredIconFrame() -> CGRect {
        guard let metrics else {
            return .zero
        }
        return metrics.iconFrame(around: CGPoint(x: metrics.size.width / 2, y: metrics.size.height / 2))
    }

    // MARK: Screens over the Home Screen

    /// Opens a screen over the Home Screen. From iOS 18 it zooms out of its
    /// icon and covers the screen, and so it does on iPad on iOS 17, so the
    /// status bar follows it from then on.
    func present(_ screen: HomePresentedScreen) {
        // The icon door's ask, said before the state moves:
        // a built-in's presentation generation advances here,
        // at the ask, so a settle poll armed by its previous
        // presentation can never close this one, and the
        // session this cover creates is born under the new
        // generation. Appearance reports advance nothing
        // (`HomeBuiltInCardSession.screenDidAppear`); the
        // card door advances at its own ask
        // (`presentFromCard`).
        switch screen {
        case .settings, .sources, .addOn:
            HomeBuiltInCardSession.advancePresentationGeneration(
                id: screen.id, reason: "icon present asked")
        case .appSettings:
            break
        }
        // The one live blur layer stood before the state moves,
        // while the desktop is on the glass (HomeWallpaperLayer).
        HomeWallpaperLayer.shared.prepareDesktopBlurForCover()
        if HomeScreenPresentation.coversHomeScreen {
            isCoveredByScreen = true
        }
        presentedScreen = screen
    }

    /// A built-in raised from its switcher card: the same
    /// SwiftUI cover the icon raises, the #46/#97 road whole
    /// -- the card's growth is the entrance and the cover
    /// arrives unanimated under it, or, with no picture to
    /// grow, the system's zoom out of the real icon. The
    /// kept screen inside is the one hierarchy either door
    /// borrows, so where it was left is where it stands.
    ///
    /// Refused whole, synchronously, while another screen or
    /// a guest cover stands: setting the cover's item into an
    /// occupied presentation slot is swallowed with no
    /// callback, and a card tap that did nothing -- cards
    /// still standing, failure reported in this breath -- is
    /// better than a silent second cover. That refusal is
    /// the verdict the grown card's handoff fails on.
    ///
    /// Accepted, the appearance is the settled signal
    /// (`waitForBuiltInOpen`). A raise the system still
    /// swallows -- a sheet standing over the desktop is the
    /// known case -- reports itself: past a bound with no
    /// appearance, the state is rolled back and the waiter
    /// told NO, so a grown still never stands frozen over a
    /// screen that never came. The bound only ever reports
    /// failure; it never re-asks.
    @discardableResult
    func presentFromCard(_ screen: HomePresentedScreen, item: HomeItem,
                         unanimated: Bool) -> Bool {
        guard presentedScreen == nil,
              LCZoomCoverState.shared.cover == nil else {
            LCNavLog("[LCNav] built-in card open refused id=%@: a cover stands state=%@ guestCover=%@",
                     screen.id, presentedScreen?.id ?? "nil",
                     LCZoomCoverState.shared.cover != nil ? "yes" : "no")
            return false
        }
        HomeBuiltInCardSession.advancePresentationGeneration(
            id: screen.id, reason: "card present asked")
        let generation = HomeBuiltInCardSession.currentGeneration(id: screen.id)
        HomeWallpaperLayer.shared.prepareDesktopBlurForCover()
        if HomeScreenPresentation.coversHomeScreen {
            isCoveredByScreen = true
        }
        if unanimated {
            // Under a card already grown to the full screen:
            // the icon zoom would be a second entrance
            // underneath the first, so the screen simply
            // stands, and the switcher's still goes once it
            // does.
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { presentedScreen = screen }
        } else {
            presentedScreen = screen
        }
        noteOpenedBehindScreen(item)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
            guard let self,
                  HomeBuiltInCardSession.currentGeneration(id: screen.id) == generation,
                  presentedScreen?.id == screen.id,
                  !HomeAppSwitcher.builtInOnScreen.contains(screen.id)
            else { return }
            LCNavLog("[LCNav] built-in card open id=%@ never appeared: rolling the state back", screen.id)
            LCCardLog.log("card open never appeared id=\(screen.id) generation=\(generation): state rolled back, waiter told NO")
            presentedScreen = nil
            presentedScreenDidClose()
            HomeAppSwitcher.noteBuiltInOffScreen(
                id: screen.id, source: "card open never appeared")
        }
        return true
    }

    /// Hands the status bar back to the Home Screen once the screen over it
    /// has closed, and opens Files or the link question if the screen asked
    /// to add an app.
    func presentedScreenDidClose() {
        // Make sure the presented screen's single-finger zoom-dismiss driver
        // is gone before the Home Screen takes touches again.
        HomeNativeZoomMirror.tearDownActive()
        isCoveredByScreen = false
        zoomsFromRecent = nil
        // Settings and app settings cover the Home Screen full screen, which
        // takes it off the window until now.
        if #available(iOS 16.0, *), MultitaskDockManager.hasWindows {
            MultitaskDockManager.shared.keepWindowsAboveHomeScreen()
        }
        guard let addition = pendingAddition else {
            return
        }
        pendingAddition = nil
        switch addition {
        case .ipaFile:
            chooseIPA()
        case .link:
            askForInstallURL()
        }
    }

    /// Opens an app's settings, zooming out of its icon, or out of its place
    /// among the iPad dock's recent apps when they were opened from there.
    func showSettings(for app: LCAppModel, fromRecent: Bool = false) {
        if fromRecent, let key = app.homeKey {
            zoomsFromRecent = .app(key)
        }
        present(.appSettings(app))
    }

    /// Closes an app's settings, as the app asks before it hides itself.
    func closeAppSettings() {
        if case .appSettings = presentedScreen {
            presentedScreen = nil
        }
    }

    // MARK: Long-press actions

    /// Opens Add to Home Screen's sheet for an app, as its long-press menu
    /// does, once the menu has closed, so the sheet can open over the Home
    /// Screen. `style` is its icon's.
    func addToHomeScreen(_ app: LCAppModel, style: GeneratedIconStyle) {
        Task { [weak self] in
            try? await Task.sleep(for: HomeDesign.menuCloseDuration)
            self?.shortcutRequest = AppShortcutRequest(app: app, style: style)
        }
    }

    /// Opens an app with JIT, as Open with JIT in its long-press menu
    /// does: asks the JIT tool set in Settings to give it JIT, then turns
    /// into the app.
    func openWithJIT(_ app: LCAppModel) {
        HomeLayoutStorage.saveReturnPage(page ?? 0)
        Task {
            if await coordinator.open(app, forceJIT: true), let key = app.homeKey {
                noteOpened(.app(key))
            }
        }
    }

    /// Makes a new container for an app and opens the app in it. A locked app
    /// asks for Face ID before the container is made, so cancelling leaves the
    /// app as it was. Search closes first when the app was found there, so its
    /// zoom shows.
    func openInNewContainer(_ app: LCAppModel) {
        guard app.appInfo.isLocked && !sharedModel.isHiddenAppUnlocked else {
            makeContainerAndLaunch(app)
            return
        }
        Task {
            do {
                guard try await LCUtils.authenticateUser() else {
                    return
                }
            } catch {
                coordinator.errorMessage = error.localizedDescription
                return
            }
            makeContainerAndLaunch(app)
        }
    }

    /// Makes the new container and opens the app in it, once a locked app has
    /// passed Face ID.
    private func makeContainerAndLaunch(_ app: LCAppModel) {
        do {
            try app.makeNewContainer(sharedModel: sharedModel)
        } catch {
            coordinator.errorMessage = error.localizedDescription
            return
        }
        if isSearching {
            closeSearch()
        }
        launch(app, from: app.homeKey.map(HomeItem.app))
    }

    /// Locks an app behind Face ID, Touch ID or the passcode, after asking for
    /// it once, as iOS does. `hiding` also takes the app off the Home Screen;
    /// it then shows only in search's Hidden section.
    func requireAuthentication(for app: LCAppModel, hiding: Bool) {
        Task {
            do {
                guard try await LCUtils.authenticateUser() else {
                    return
                }
            } catch {
                coordinator.errorMessage = error.localizedDescription
                return
            }
            app.uiIsLocked = true
            await app.setLocked(newLockState: true)
            if hiding && !app.appInfo.isHidden {
                await app.toggleHidden()
            }
        }
    }

    /// Unlocks an app, after Face ID. A hidden app comes back to the Home Screen.
    func stopRequiringAuthentication(for app: LCAppModel) {
        Task {
            app.uiIsLocked = false
            await app.setLocked(newLockState: false)
        }
    }

    // MARK: Adding apps

    /// Adds an app from the screen open over the Home Screen, as Settings'
    /// Add App row does: the screen closes, then Files or the link question
    /// open over the Home Screen, where the new app shows as it installs.
    func addApp(_ addition: HomeAddition) {
        pendingAddition = addition
        presentedScreen = nil
    }

    /// Opens Files to pick an IPA, from the add button in edit mode.
    func chooseIPA() {
        isChoosingIPA = true
    }

    /// Notes that Files closed.
    func filePickerDidClose() {
        isChoosingIPA = false
    }

    /// Installs the IPA picked in Files.
    func installPickedFiles(_ urls: [URL]) {
        guard let url = urls.first else {
            return
        }
        Task {
            await coordinator.startInstallApp(url)
        }
    }

    /// Asks for a link to install an app from.
    func askForInstallURL() {
        installURL = ""
        isEnteringInstallURL = true
    }

    /// Installs from the link typed in.
    func installFromEnteredURL() {
        let address = installURL.trimmingCharacters(in: .whitespacesAndNewlines)
        installURL = ""
        guard !address.isEmpty else {
            return
        }
        Task {
            await coordinator.install(fromAddress: address)
        }
    }
}
