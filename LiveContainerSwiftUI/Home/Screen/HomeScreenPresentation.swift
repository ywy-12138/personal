//
//  HomeScreenPresentation.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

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
    /// tap and the switcher card alike (the #46/#97 road),
    /// bound straight to the model's presented screen. The
    /// card's entrance is its own growth, and the cover
    /// arrives unanimated under it; the zoom transition's
    /// source is the real desktop icon either way, so the
    /// way home is the system's dismissal whole -- no UIKit
    /// presenter, no stand-in tile standing in for the icon.
    func body(content: Content) -> some View {
        // A door that had the bar hidden -- a folder open or
        // edit mode, read straight off the model -- hands that
        // to the built-in cover as it rises: the cover keeps
        // the bar hidden until it settles instead of flashing
        // it back over the folder the moment the zoom begins.
        // Read here, in the update that raises the cover, not
        // inside its content. (A guest cover takes no such
        // note: a folder icon's guest opens as a desktop
        // icon's does, `LCZoomCoverState.present`.)
        let startsWithStatusBarHidden = model.isEditing || model.isFolderShown
        Group {
        if #available(iOS 18.0, *) {
            // The zoom transition scales the Home Screen view it leaves
            // behind. The wallpaper and its Dark Mode dimming live below
            // that view in the window (HomeWallpaperLayer), so this zoom
            // moves only the icons and the dock, while the wallpaper
            // follows with its own slight zoom.
            content.fullScreenCover(item: $model.presentedScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen,
                                        startsWithStatusBarHidden: startsWithStatusBarHidden)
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
                    // The bottom system gesture deferred to
                    // this cover, only where the experimental
                    // bottom swipe is on (see
                    // `LCBottomSwipeHome`): declared here, on
                    // the SwiftUI cover content itself,
                    // because the cover controller is a child
                    // of this presentation's hosting
                    // controller and UIKit asks the presented
                    // controller, never forwarding the
                    // question to that child -- the child's
                    // own declaration was never read and the
                    // first swipe stayed the system's. A
                    // guest cover is a maximized guest by
                    // construction, so the deferral stands
                    // exactly while one does and nowhere
                    // else; off, the empty set, and going
                    // home stays the single system swipe.
                    // Read as the cover is presented, so a
                    // changed switch lands on the next
                    // maximized open. On, the first swipe up
                    // from the bottom rim is this cover's
                    // (its bottom sensor claims it and the
                    // driver reads it), as a game's first
                    // swipe is the game's.
                    .defersSystemGestures(on: LCBottomSwipeHome.isEnabled ? .bottom : [])
                    .navigationTransition(.zoom(sourceID: cover.sourceID, in: zoomNamespace))
                    .presentationBackground(.clear)
            }
            // A guest's zoom over the same one live blurred layer
            // a built-in screen gets (HomeScreenView): stood as
            // the cover opens, out as it leaves, kept where the
            // cards stand on it. Small and split windows raise no
            // cover and keep the plain desktop. The wallpaper's
            // enlargement rides the cover transition itself, as a
            // built-in's does; only a cover torn down under the
            // cards stands it back at rest here, unseen.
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
                } else if HomeAppSwitcher.isShown {
                    HomeWallpaperLayer.shared.setScreenZoom(progress: 0)
                } else {
                    // Off, no fade either: sharp the whole way home.
                    HomeWallpaperLayer.shared.setDesktopBlur(
                        false, duration: HomeWallpaperLayer.zoomBlurEnabled ? 0.35 : 0)
                }
            }
        } else if SharedModel.isPhone {
            // A sheet leaves the bar to the screen presenting it,
            // which already has it as the door left it; the note
            // is still consumed in the view's init, so it cannot
            // stand over to the next guest.
            content.sheet(item: $model.presentedScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen)
            }
        } else {
            content.fullScreenCover(item: $model.presentedScreen, onDismiss: model.presentedScreenDidClose) { screen in
                HomePresentedScreenView(screen: screen,
                                        startsWithStatusBarHidden: startsWithStatusBarHidden)
            }
        }
        }
    }

}
