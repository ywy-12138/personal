//
//  HomeScreenPresentation.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Built-in card open diagnostics, in one place on purpose:
/// every line this investigation adds goes through here
/// under the one [LCCard] prefix, and this one switch
/// silences the whole set -- the card tap, the opener, the
/// cover, the session's appearance reports, the settle
/// polls, the waiter and the handoff alike, so one device
/// log read top to bottom names the exact door a tapped
/// card left by. Once the card open is proven on device,
/// flip `enabled` off here -- or delete this enum and its
/// call sites, which the prefix finds in one search.
/// Nothing else in the app may log through it.
enum LCCardLog {
    static let enabled = false

    static func log(_ message: String) {
        guard enabled else { return }
        LCNavLog("[LCCard] %@", message)
    }
}

/// The same log under its earlier name: the call sites that
/// already said `LC35CDebugLog` are this investigation's,
/// and the alias keeps them on the one switch and prefix
/// above instead of a second set beside it.
typealias LC35CDebugLog = LCCardLog

/// Opens Settings or an app's settings over the Home Screen. On iOS 18 and
/// later the screen zooms out of its icon and covers the Home Screen, the way
/// an app opens, and swiping down closes it again. iOS 17 opens it as a sheet
/// on iPhone. On an iPad, iOS 17's sheet would be a narrow card too small for
/// Settings' sidebar, so there it covers the Home Screen too, without the zoom.
struct HomeScreenPresentation: ViewModifier {
    @Bindable var model: HomeScreenModel
    /// The namespace the icons are marked in as zoom sources.
    let zoomNamespace: Namespace.ID
    /// The guest app cover, when one is up (see LCZoomCoverState).
    @ObservedObject private var guestCover = LCZoomCoverState.shared

    /// The one cover every built-in door raises: the icon's
    /// tap and the switcher card alike (the #46/#97 road).
    /// The card's entrance is its own growth, and the cover
    /// arrives unanimated under it; the zoom transition's
    /// source is the real desktop icon either way, so the
    /// way home is the system's dismissal whole -- no UIKit
    /// presenter, no stand-in tile standing in for the icon.
    /// The binding only logs: a nil landing here after a card
    /// tap is a whole road back to the desktop, and the log
    /// must say it arrived and was taken.
    private var coverScreen: Binding<HomePresentedScreen?> {
        Binding(
            get: { model.presentedScreen },
            set: { newValue in
                LCCardLog.log("cover binding write: write=\(newValue?.id ?? "nil") state=\(model.presentedScreen?.id ?? "nil")")
                model.presentedScreen = newValue
            })
    }

    func body(content: Content) -> some View {
        Group {
        if #available(iOS 18.0, *) {
            // The zoom transition scales the Home Screen view it leaves
            // behind. The wallpaper and its Dark Mode dimming live below
            // that view in the window (HomeWallpaperLayer), so this zoom
            // moves only the icons and the dock, while the wallpaper
            // follows with its own slight zoom.
            content.fullScreenCover(item: coverScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
                    .navigationTransition(.zoom(sourceID: screen.id, in: zoomNamespace))
                    // Clear behind the screen so a trailing-edge swipe that
                    // shrinks it toward its icon shows the Home Screen, not a
                    // black cover, as the leading-edge zoom dismissal does.
                    .presentationBackground(.clear)
            }
            // A guest app, through this very presentation: the same
            // namespace, the real icon as source, the snapshot-and-live-
            // window controller as content. Not a UIKit zoom from a
            // stand-in view — that left the real icon on the desktop.
            .fullScreenCover(item: $guestCover.cover, onDismiss: {
                // onDismiss carries no item; the state claims it for the
                // controller that actually left, oldest first — a late
                // report can never tear down the cover now up.
                LCZoomCoverState.shared.handleCoverOnDismiss()
            }) { cover in
                LCZoomCoverView(controller: cover.controller)
                    .preferredColorScheme(LCZoomSnapshotViewController.hostColorScheme)
                    .ignoresSafeArea()
                    .navigationTransition(.zoom(sourceID: cover.sourceID, in: zoomNamespace))
                    .presentationBackground(.clear)
            }
            // A guest's zoom over the same one live blurred layer
            // a built-in screen gets (HomeScreenView): stood as
            // the cover opens, out as it leaves, kept where the
            // cards stand on it. Small and split windows raise no
            // cover and keep the plain desktop.
            .onChange(of: guestCover.cover?.id) { _, coverID in
                // Stood before the cover state moved
                // (LCZoomCoverState.present); re-placed only.
                // A live swap's blur is not stood here either:
                // the live window is still in the root this
                // layer stands over until the finish adopts
                // it, and the blur rises then, behind the
                // settled cover (see LCZoomCoverState.present).
                if coverID != nil {
                    if HomeWallpaperLayer.zoomBlurEnabled,
                       guestCover.cover?.controller.entranceWasLiveSwap != true {
                        HomeWallpaperLayer.shared.setDesktopBlur(true, duration: 0.38)
                    }
                } else if !HomeAppSwitcher.isShown {
                    HomeWallpaperLayer.shared.setDesktopBlur(false, duration: 0.35)
                }
            }
        } else if SharedModel.isPhone {
            content.sheet(item: coverScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
            }
        } else {
            content.fullScreenCover(item: coverScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
            }
        }
        }
    }

    /// Whether a screen opened over the Home Screen covers it completely,
    /// which it does from iOS 18, and on iPad on iOS 17. The status bar then
    /// follows the screen while it's open.
    static var coversHomeScreen: Bool {
        if #available(iOS 18.0, *) {
            true
        } else {
            !SharedModel.isPhone
        }
    }
}
