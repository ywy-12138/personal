//
//  HomeIconDots.swift
//  LiveContainerSwiftUI
//
//  The small dot iOS stands before an app's name: yellow while a
//  newly installed app has never been opened, blue while an updated
//  one has not been opened since the update, and — this container's
//  own — green while the app's small window sits minimized, so the
//  desktop says at a glance which icons hold a window put away.
//  Opening the app takes the yellow or blue away for good; the
//  green follows the window and goes when it comes back or closes.
//

import SwiftUI

/// Which dot stands before an app's name, when one does.
enum HomeIconDot {
    /// Installed and never opened.
    case newApp
    /// Updated and not opened since.
    case updated
    /// Its small window is minimized right now.
    case minimizedSmallWindow

    var color: Color {
        switch self {
        case .newApp:
            // iOS's yellow, bright enough to read over any wallpaper.
            Color(red: 1.0, green: 0.84, blue: 0.04)
        case .updated:
            // The light sky blue of the reference screenshot, not the
            // deeper system blue: over a wallpaper the deep one sinks.
            Color(red: 0.36, green: 0.80, blue: 0.99)
        case .minimizedSmallWindow:
            Color(red: 0.19, green: 0.82, blue: 0.35)
        }
    }
}

/// Every icon dot in one place, so an icon reads one small store and
/// redraws only when a dot actually changes — no polling, no window
/// manager's whole published state under every icon.
///
/// The yellow and blue are marks kept on disk, by the app's home key
/// (`bundleId:relativeBundlePath`, the key the layout itself uses,
/// so two copies of one bundle id keep their own dots), and survive
/// a restart until the app is opened. The green is never saved: it
/// is the set of containers whose small window is minimized this
/// minute, handed over by `MultitaskDockManager` on the same
/// visibility refresh its dock already runs whenever a window is
/// minimized, brought back or closed.
@MainActor
@Observable
final class HomeIconDotStore {
    static let shared = HomeIconDotStore()

    /// A mark that outlives the process, as it is saved.
    private enum Mark: String {
        case newApp
        case updated
    }

    /// This copy's own defaults, not the app group's: the dots name
    /// this copy's desktop, and a second copy sharing the group must
    /// not inherit or clear them.
    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private let storageKey = "LCHomeIconDots"

    private var marks: [String: Mark]
    /// Containers (window uuids) whose small window is minimized.
    private var minimizedSmallWindowContainers: Set<String> = []

    private init() {
        let saved = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        marks = saved.compactMapValues(Mark.init(rawValue:))
    }

    /// The dot for an app, or nil. A minimized small window wins:
    /// it is the state of this minute, and in practice the two
    /// never meet — opening the window already took the yellow or
    /// blue away, and a running app cannot be updated under it.
    /// Were they to meet anyway, closing the window would simply
    /// uncover the mark again.
    func dot(for app: LCAppModel) -> HomeIconDot? {
        if !minimizedSmallWindowContainers.isEmpty,
           app.uiContainers.contains(where: { minimizedSmallWindowContainers.contains($0.folderName) }) {
            return .minimizedSmallWindow
        }
        guard let key = app.homeKey, let mark = marks[key] else {
            return nil
        }
        return mark == .newApp ? .newApp : .updated
    }

    // MARK: - Marks

    /// Notes an install's outcome, from the one install funnel
    /// (`installIpaFile`): a copy that took a running copy's place
    /// is an update, anything that landed in a folder of its own —
    /// a first install, or another copy beside one already there —
    /// is a new app, as iOS dots each.
    func noteInstalled(_ app: LCAppModel, isUpdate: Bool) {
        guard let key = app.homeKey else { return }
        let mark: Mark = isUpdate ? .updated : .newApp
        guard marks[key] != mark else { return }
        marks[key] = mark
        save()
    }

    /// The app was opened, or is gone: its mark goes, for good.
    /// Called from the launch funnel itself (`LCAppModel.runApp`,
    /// once signing has succeeded and before the classic path can
    /// quit this process into the guest) and from the window
    /// manager when an already-running window is brought forward,
    /// so desktop, dock, folder, search, cards, small window,
    /// split and launch links all clear it the same way.
    func clearMark(for app: LCAppModel) {
        guard let key = app.homeKey, marks[key] != nil else { return }
        marks[key] = nil
        save()
    }

    /// The same, for a window being brought forward, which knows
    /// only its container. In practice such an app was opened to
    /// get its window and carries no mark; this keeps the rule
    /// "opening clears it" true on that path too, at the cost of
    /// one walk of the app list on a tap that is already opening
    /// a window.
    func clearMark(forContainer folderName: String) {
        guard !marks.isEmpty else { return }
        let model = DataManager.shared.model
        guard let app = (model.apps + model.hiddenApps).first(where: {
            $0.uiContainers.contains { $0.folderName == folderName }
        }) else { return }
        clearMark(for: app)
    }

    private func save() {
        if marks.isEmpty {
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(marks.mapValues(\.rawValue), forKey: storageKey)
        }
    }

    // MARK: - Minimized small windows

    /// The window manager's latest reading of which small windows
    /// sit minimized. Assigned only on a real change, so the icons
    /// reading it redraw for a dot appearing or going, never for
    /// a refresh that found everything as it was.
    func noteMinimizedSmallWindows(_ containers: Set<String>) {
        guard containers != minimizedSmallWindowContainers else { return }
        minimizedSmallWindowContainers = containers
    }
}
