//
//  HomeIconMenu.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The menu a long press on an icon opens, as on the iOS Home Screen. An app's
/// menu has its own actions first, then Face ID, Edit Home Screen and Remove
/// App; a folder's has Rename, Edit Home Screen and, last, Dissolve
/// Folder with Remove App's own symbol in red; Settings' names its
/// pages worth reaching in one press -- Add-Ons, Source Management
/// and Advanced, each opening Settings standing on it -- and
/// Sources' opens it and refreshes every enabled source, both
/// ending in Edit Home Screen as every icon's menu does. In edit
/// mode the menu is empty, so a long press picks the
/// icon up instead. A drag out of the menu starts edit mode while the menu is
/// still closing, and changing a closing menu crashes UIKit, so the menus keep
/// their actions until that drag ends. Every item's symbol takes its
/// title's color -- the primary tint, following Light and Dark Mode as
/// the menu does, and red for the destructive ones -- as the app menu's
/// does, so no entry shows a tinted symbol beside plain text. Every
/// icon offers these actions the same way, dock, pages and folders
/// alike: HomeIconCell carries this menu in its SwiftUI
/// `contextMenu`, under the icon's own identity -- dock-namespaced
/// in the dock -- so the menu presented is the pressed icon's and
/// can never be another's.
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
                    Button("nc.home.styleFour".loc, systemImage: "square.grid.2x2") {
                        model.setFolderStyle(.four, for: item)
                    }
                    .tint(.primary)
                    Button("nc.home.styleNine".loc, systemImage: "square.grid.3x3") {
                        model.setFolderStyle(.nine, for: item)
                    }
                    .tint(.primary)
                }
                Button("nc.home.renameFolder".loc, systemImage: "pencil") {
                    model.renameFolderFromMenu(id)
                }
                .tint(.primary)
                Button("nc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
                .tint(.primary)
                Button("nc.home.dissolveFolder".loc, systemImage: "minus.circle", role: .destructive) {
                    model.requestRemoval(of: item)
                }
                .tint(.red)
            case .settings:
                Section {
                    Button(SettingsPage.addOns.title, systemImage: "puzzlepiece.extension.fill") {
                        model.openSettings(page: .addOns)
                    }
                    .tint(.primary)
                    Button(SettingsPage.sourceManagement.title, systemImage: "sparkles") {
                        model.openSettings(page: .sourceManagement)
                    }
                    .tint(.primary)
                    Button(SettingsPage.advanced.title, systemImage: "hammer.fill") {
                        model.openSettings(page: .advanced)
                    }
                    .tint(.primary)
                }
                Button("nc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
                .tint(.primary)
            case .sources:
                Section {
                    Button("nc.sources.title".loc, systemImage: "sparkles") {
                        _ = model.open(.sources)
                    }
                    .tint(.primary)
                    Button("lc.sources.refreshAll".loc, systemImage: "arrow.clockwise") {
                        model.refreshSources()
                    }
                    .disabled(!NCSourceStore.shared.entries.contains(where: \.isEnabled))
                    .tint(.primary)
                }
                Button("nc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
                .tint(.primary)
            case .addOn(let id):
                Section {
                    Button(LCAddOnPages.title(id: id), systemImage: "puzzlepiece.extension.fill") {
                        _ = model.open(.addOn(id))
                    }
                    .tint(.primary)
                }
                Button("nc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
                .tint(.primary)
            case .blank:
                EmptyView()
            case .widget:
                Button("nc.home.editHomeScreen".loc, systemImage: .homeScreenSymbol) {
                    model.beginEditingAfterMenu(item: item, isRecent: isRecent)
                }
                .tint(.primary)
                Button("nc.widget.remove".loc, systemImage: "minus.circle", role: .destructive) {
                    model.requestRemoval(of: item)
                }
                .tint(.red)
            }
        }
    }
}
