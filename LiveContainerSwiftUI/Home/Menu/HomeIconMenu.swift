//
//  HomeIconMenu.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The menu a long press on an icon opens, as on the iOS Home Screen. An app's
/// menu has its own actions first, then Face ID, Edit Home Screen and Remove
/// App; a folder's has Rename and Edit Home Screen; Settings' has only Edit
/// Home Screen. In edit mode the menu is empty, so a long press picks the
/// icon up instead. A drag out of the menu starts edit mode while the menu is
/// still closing, and changing a closing menu crashes UIKit, so the menus keep
/// their actions until that drag ends.
struct HomeIconMenu: View {
    /// The icon the menu belongs to.
    let item: HomeItem
    /// The app behind the icon, or nil for Settings.
    let app: LCAppModel?
    /// Whether the icon is a recent app in the iPad's dock.
    var isRecent = false

    @Environment(HomeScreenModel.self) private var model

    var body: some View {
        if !model.isEditing || model.isMenuDragging || model.keepsClosingMenuActions {
            switch item {
            case .app:
                if let app {
                    HomeAppMenu(app: app, showsEditHomeScreen: true, isRecent: isRecent, homeItem: item)
                }
            case .folder(let id):
                if model.isFourPlaceFolder(item) {
                    // A four-place folder's two layouts, offered above the
                    // rest: the wide and tall ones keep the cluster they show.
                    Button("zc.home.styleFour".loc, systemImage: "square.grid.2x2") {
                        model.setFolderStyle(.four, for: item)
                    }
                    Button("zc.home.styleNine".loc, systemImage: "square.grid.3x3") {
                        model.setFolderStyle(.nine, for: item)
                    }
                }
                Button("zc.home.renameFolder".loc, systemImage: "pencil") {
                    model.renameFolderFromMenu(id)
                }
                Button("zc.home.dissolveFolder".loc, systemImage: "rectangle.split.2x2") {
                    model.requestRemoval(of: item)
                }
                Button("zc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
            case .settings, .sources:
                Button("zc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
            case .blank:
                EmptyView()
            case .widget:
                Button("zc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
                Button("zc.widget.remove".loc, systemImage: "minus.circle", role: .destructive) {
                    model.requestRemoval(of: item)
                }
            }
        }
    }
}
