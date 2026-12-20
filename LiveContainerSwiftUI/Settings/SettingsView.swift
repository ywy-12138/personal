//
//  SettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Where Settings stands on a phone, held OUTSIDE the screen's
/// SwiftUI hierarchy — the one place the cover cannot take down.
///
/// This is the fix for the second level never surviving a close,
/// and the reason the kept hosting controller alone could not
/// give it (device, 2026-12-20, two rounds): every Settings page
/// was pushed with NavigationLink's destination form, so where
/// the screen stood existed only as internal state of the
/// hosting controller's SwiftUI graph. Closing the cover takes
/// that controller out of the window and out of its parent chain
/// (parked in no window on purpose, HomeBuiltInScreenKeepAlive),
/// and SwiftUI promises a graph in that state nothing — on device
/// it stands the navigation back at its root. Standing the old
/// UIKit controllers back with `setViewControllers` could not
/// answer it either: the UINavigationController is only SwiftUI's
/// mirror, its internal state still said root, and the next
/// SwiftUI update reconciled the mirror back to root. A stack
/// only survives if it is data SwiftUI is handed, not state
/// SwiftUI happens to be holding.
///
/// So the second level is data: the typed path below, written by
/// SwiftUI itself through the stack's binding whenever the person
/// pushes or backs out, read back whole whenever the hierarchy is
/// (re)built — same controller or a fresh graph, icon, dock,
/// folder or card, it makes no difference, the path is already
/// standing before the cover is seen, so level 1 never flashes on
/// the way. Only the card swiped away clears it
/// (`HomeBuiltInScreenKeepAlive.forget`).
///
/// Frozen from the instant the cover starts to leave until it has
/// fully arrived again: nobody can navigate a screen that is
/// going or still zooming in, so any path write in that window is
/// SwiftUI tearing its graph down or standing it back up, never
/// the hand — and a teardown that helpfully emptied the binding
/// must not be the thing that decides where Settings reopens.
/// The log names every write, accepted or refused.
///
/// What this does not claim: pages past the second level (an app's
/// settings under Apps, Tweaks' folders, the LiveContainer pages'
/// own links) still push with the destination form, because those
/// pages are reused whole and their links are theirs. They do not
/// appear in this path, so a screen left at level 3 reopens at
/// its level-2 page, not at level 1 and not at level 3. Typed
/// routes for those pages are the way further, page by page.
///
/// Memory only, no timer, no observer standing: a few enum values
/// for the run of the app, gone with it, like the cards.
@Observable
final class SettingsNavigationStore {
    static let shared = SettingsNavigationStore()

    /// The pages pushed over Settings' root, in order. At most
    /// one today — every row of the root list pushes exactly its
    /// page — but the stack's own shape, so nothing here changes
    /// if a typed route is ever added deeper.
    private(set) var path: [SettingsPage] = []

    /// The cover is leaving, gone, or not yet fully arrived:
    /// path writes are SwiftUI's housekeeping, not the hand's.
    @ObservationIgnored private var isFrozen = false

    var describedPath: String {
        path.isEmpty ? "root"
            : path.map { String(describing: $0) }.joined(separator: " > ")
    }

    /// The stack's binding, writing here. An unchanged path is
    /// nothing; a frozen one is refused and logged, because that
    /// log line is the proof of which side tried to empty it.
    func setPath(_ newPath: [SettingsPage]) {
        guard newPath != path else { return }
        guard !isFrozen else {
            LCNavLog("[LCNav] settings path write REFUSED while frozen: wanted=%@ kept=%@",
                     newPath.isEmpty ? "root"
                        : newPath.map { String(describing: $0) }.joined(separator: " > "),
                     describedPath)
            return
        }
        path = newPath
        LCNavLog("[LCNav] settings path = %@", describedPath)
        // Bounded diagnostic, once per screen birth: whether the
        // first page's slide is actually running 80ms after this
        // write (HomeBuiltInScreenKeepAlive.noteFirstPush).
        if !newPath.isEmpty { HomeBuiltInScreenKeepAlive.noteFirstPush(id: "settings") }
    }

    /// The cover started to leave (`viewWillDisappear`, before
    /// anything else answers the leaving).
    func freeze() {
        isFrozen = true
        LCNavLog("[LCNav] settings path frozen at %@", describedPath)
    }

    /// The cover has fully arrived (`viewDidAppear`): the hand
    /// owns the path again.
    func unfreeze() {
        guard isFrozen else { return }
        isFrozen = false
        LCNavLog("[LCNav] settings path live again at %@", describedPath)
    }

    /// The card swiped away in the switcher, the one thing that
    /// starts Settings over: level 1 next open, frozen or not.
    func reset() {
        isFrozen = false
        path = []
        LCNavLog("[LCNav] settings path reset to root: card swiped away")
    }
}

/// zContainer's Settings, opened from the Settings icon on the Home Screen
/// and laid out like the Settings app: a large "Settings" title over a
/// grouped list, with Zeus at the top where the Apple Account sits. On iPad
/// the list is a sidebar with the page picked in it beside it, as in the
/// iPad's Settings app (SettingsSplitView).
///
/// On a phone the root's pages are pushed by value onto
/// `SettingsNavigationStore`'s path, held outside this hierarchy so the
/// page left is the page reopened (see the store). The pages themselves
/// still push theirs with NavigationLink's destination form — the
/// LiveContainer pages reused here do — which SwiftUI carries over a
/// path-bound stack without entering the path.
struct SettingsView: View {
    /// The certificate and setup state the pages share.
    @State private var connection = ZeusConnection()

    var body: some View {
        Group {
            // SharedModel.isPhone never changes while zContainer runs, so
            // Settings never switches between the two layouts.
            if SharedModel.isPhone {
                phoneStack
            } else {
                SettingsSplitView()
            }
        }
        .environment(connection)
        // Native green switches across every Settings page (pushed views
        // inherit it), scoped here so Home context menus are unaffected.
        .nativeGreenSwitches()
    }

    /// Settings on a phone, standing wherever the store's path
    /// says — read here in the body, so observation stands this
    /// stack back up the moment the path is written, and a graph
    /// rebuilt after a close is handed the page it was left on
    /// before its first frame.
    private var phoneStack: some View {
        let navigation = SettingsNavigationStore.shared
        _ = navigation.path
        return NavigationStack(path: Binding(
            get: { navigation.path },
            set: { navigation.setPath($0) }
        )) {
            SettingsRootList()
                .navigationTitle("lc.tabView.settings".loc)
                .navigationDestination(for: SettingsPage.self) { page in
                    SettingsPageView(page: page)
                }
        }
    }
}
