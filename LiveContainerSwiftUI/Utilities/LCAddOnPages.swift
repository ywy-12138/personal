//
//  LCAddOnPages.swift
//  LiveContainerSwiftUI
//

import Foundation
import UIKit

/// The whole pages AddOns registered through `LCUITweakHelper`
/// (`registerAddOnPageWithID`), as the Home Screen reads them:
/// which of them stand on the desktop now, and what their
/// icons and cards say. Registration alone does not put an
/// icon up -- the page's AddOn and the master switch must
/// both be on, the same two answers the Sources icon follows,
/// so switching either off takes the icon, its card and its
/// kept screen away in the same breath (HomeScreenModel).
/// Main thread whole, like the desktop that asks and the
/// registry under it: every door here is the desktop's, a
/// card's or a switch's, all on the main thread by
/// construction.
enum LCAddOnPages {
    /// Posted by Settings > Add-Ons when an AddOn is switched,
    /// deleted or imported, or a page's icon is shown or hidden
    /// there, so the desktop behind it brings its icons in line
    /// at once rather than at the next launch. The master
    /// switch is followed where it stands too (HomeSpringboard);
    /// this covers the rest. It is the same post AddOns
    /// themselves hear (`LCUIAddOnEnabledStateDidChangeNotification`
    /// in LCUITweakHelper.h): one breath for the desktop's
    /// reconcile and for an AddOn standing its own overlay down.
    static let didChangeNotification = Notification.Name("LCUIAddOnEnabledStateDidChangeNotification")

    /// Says an AddOn's enabled state may have changed, to the
    /// desktop and to the AddOns alike (see above).
    static func postEnabledStateDidChange() {
        NotificationCenter.default.post(name: didChangeNotification, object: nil)
    }

    /// The defaults key of the pages whose icons the user hid
    /// in Settings > Add-Ons, by page id. Hiding is the user's
    /// own answer, kept apart from the AddOn's switch: the page
    /// stays registered and its AddOn stays on, only the icon
    /// (and with it the card and the kept screen, through the
    /// same reconcile a switch-off takes) leaves, and showing
    /// it again returns it to the place it left.
    private static let hiddenPageIDsKey = "NCAddOnPageHiddenIDs"

    private static var hiddenPageIDs: Set<String> {
        get {
            Set(UserDefaults.standard.stringArray(forKey: hiddenPageIDsKey) ?? [])
        }
        set {
            UserDefaults.standard.set(Array(newValue).sorted(), forKey: hiddenPageIDsKey)
        }
    }

    /// Whether the user wants this page's icon on the Home
    /// Screen, as Settings > Add-Ons says. Shown unless hidden
    /// there; the AddOn's and the master switch answer over it
    /// in `enabledPageIDs()`.
    static func isIconShown(id: String) -> Bool {
        !hiddenPageIDs.contains(id)
    }

    /// Shows or hides a page's icon, and says so in the same
    /// breath, so the desktop behind Settings reconciles at
    /// once: hidden, the icon is taken back through the layout
    /// (its place remembered); shown, it returns to that place.
    static func setIconShown(_ shown: Bool, id: String) {
        var hidden = hiddenPageIDs
        let changed = shown ? hidden.remove(id) != nil : hidden.insert(id).inserted
        // Already as asked: no defaults write, and no post for
        // the desktop to reconcile against an unchanged answer.
        guard changed else { return }
        hiddenPageIDs = hidden
        postEnabledStateDidChange()
    }

    /// Whether a page's owning AddOn is on now, for Settings to
    /// say beside the page: the master switch, and the owner's
    /// file present and enabled, as `enabledPageIDs()` reads
    /// them, without the icon's own shown-or-hidden answer.
    static func isOwnerEnabled(_ page: LCUIAddOnPage) -> Bool {
        guard NCSourceStore.isMasterEnabled else {
            return false
        }
        if page.ownerIdentifier.hasPrefix("builtin.") {
            return true
        }
        return ((try? LCAddOn.externalAddOns()) ?? [])
            .contains { $0.identifier == page.ownerIdentifier && $0.isEnabled }
    }

    /// The registered page with this id, whether it stands on
    /// the desktop now or not.
    static func page(id: String) -> LCUIAddOnPage? {
        LCUITweakHelper.addOnPage(forID: id)
    }

    /// The ids of the pages whose icons stand now, in
    /// registration order: the master switch on, the owning
    /// AddOn's file present and enabled, and the icon not
    /// hidden by the user in Settings. A page a
    /// built-in image registered has no file to switch and
    /// follows the master switch alone. Read from the folder
    /// each time it is asked -- the asks are a switch flipped,
    /// the app coming to the front, a launch -- never a frame.
    static func enabledPageIDs() -> [String] {
        guard NCSourceStore.isMasterEnabled else {
            return []
        }
        let enabledOwners = Set(((try? LCAddOn.externalAddOns()) ?? [])
            .filter(\.isEnabled)
            .map(\.identifier))
        let hidden = hiddenPageIDs
        return LCUITweakHelper.addOnPages()
            .filter { page in
                !hidden.contains(page.pageID)
                    && (page.ownerIdentifier.hasPrefix("builtin.")
                        || enabledOwners.contains(page.ownerIdentifier))
            }
            .map(\.pageID)
    }

    /// The standing page an official tab tag opens here, or
    /// nil where none stands: the tab's mapped page where it
    /// stands, else the explicit page of the AddOn that
    /// registered the tab (the mapping yields to it, and
    /// selecting the tab opens what stands in its place).
    /// Standing is `enabledPageIDs()`' answer whole -- master
    /// switch, owner switch and the icon's shown answer -- as
    /// official `selectTab:` refuses a hidden tab.
    static func standingPageID(forTabTag tag: String) -> String? {
        let standing = Set(enabledPageIDs())
        let mappedID = "tab." + tag
        if standing.contains(mappedID) {
            return mappedID
        }
        guard let owner = LCUITweakHelper.tabBarItems()
            .first(where: { $0.tag == tag })?.ownerIdentifier else {
            return nil
        }
        return LCUITweakHelper.addOnPages()
            .first { $0.tabTag == nil
                && $0.ownerIdentifier == owner
                && standing.contains($0.pageID) }?.pageID
    }

    /// The name under the icon and on the card, or the id
    /// itself where no page answers to it any more -- an icon
    /// on its way out still has to say something.
    static func title(id: String) -> String {
        page(id: id)?.title ?? id
    }

    nonisolated(unsafe) private static var icons: [String: UIImage] = [:]

    /// The icon's artwork, decoded once from the data the
    /// page registered with. Nil where the page registered
    /// none, or data no image reads: the icon stands its
    /// generic tile instead, and the card its picture alone.
    static func icon(id: String) -> UIImage? {
        if let kept = icons[id] {
            return kept
        }
        guard let data = page(id: id)?.iconData,
              let image = UIImage(data: data),
              image.size.width > 0, image.size.height > 0 else {
            return nil
        }
        icons[id] = image
        return image
    }
}
