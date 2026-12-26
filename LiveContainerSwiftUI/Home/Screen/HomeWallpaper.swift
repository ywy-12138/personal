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
    @State private var longPressFired = false

    var body: some View {
        Color.clear
            .contentShape(.rect)
            // A tap anywhere on the wallpaper has no button to belong to.
            .onTapGesture(perform: model.wallpaperTapped)
            // The long press carries its touch point (the drag
            // sequenced after it, in window coordinates), so a
            // press standing on a visible window — which the
            // desktop reads by geometry under the window —
            // does not start edit mode, while a press on bare
            // wallpaper beside the window still does.
            .gesture(
                LongPressGesture(minimumDuration: 0.5, maximumDistance: 10)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                    .onChanged { value in
                        guard case .second(true, let drag?) = value, !longPressFired else { return }
                        longPressFired = true
                        guard !MultitaskDockManager.shared.isPointCoveredByVisibleWindow(drag.location) else { return }
                        model.beginEditing()
                    }
                    .onEnded { _ in longPressFired = false }
            )
            .accessibilityHidden(true)
    }
}
