//
//  HomeWallpaper.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The empty space behind the icons, which reacts as the iOS wallpaper does:
/// a long press starts edit mode and a tap ends it. Pulling down to open
/// search belongs to HomePagesView, so it works on the icons too. VoiceOver
/// reaches the same things through the icons' menus, Done and the search
/// pill, so this space stays out of its way.
struct HomeWallpaper: View {
    @Environment(HomeScreenModel.self) private var model

    var body: some View {
        Color.clear
            .contentShape(.rect)
            // A tap anywhere on the wallpaper has no button to belong to.
            .onTapGesture(perform: model.wallpaperTapped)
            // Plain long press, the shape paging worked with:
            // any drag gesture sequenced after it — exclusive
            // or simultaneous — stands in the paging scroll
            // view's touch arbitration on bare wallpaper, so
            // a swipe starting between icons never paged.
            // The touch point comes from the window host's
            // observer, which records where the finger landed
            // without claiming it: a press standing on a
            // visible window — which the desktop reads by
            // geometry under the window — does not start edit
            // mode, while a press on bare wallpaper beside
            // the window still does. With no window on stage
            // nothing is covered, wherever the point stands.
            .onLongPressGesture(minimumDuration: 0.5, maximumDistance: 10) {
                let point = MultitaskDockManager.shared.windowHostingView.lastTouchPoint
                let covered = MultitaskDockManager.shared.isPointCoveredByVisibleWindow(point)
                LCNavLog("[LCNav] wallpaper long press at %.0f,%.0f covered=%d", point.x, point.y, covered ? 1 : 0)
                guard !covered else { return }
                model.beginEditing()
            }
            .accessibilityHidden(true)
    }
}
