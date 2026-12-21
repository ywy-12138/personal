//
//  HomeIconDots.swift
//  LiveContainerSwiftUI
//
//  The small dot iOS stands before an app's name: yellow while a
//  newly installed app has never been opened, blue while an updated
//  one has not been opened since the update, and — this container's
//  own — green the whole while the app stands open in a small
//  window, in use beside the desktop or put away minimized, so
//  the desktop says at a glance which icons hold a small window
//  still running. Opening the app takes the yellow or blue away
//  for good; the green follows the window and goes only when it
//  closes, or stops being a small window (full screen, a split
//  half — those carry no dot).
//
//  A folder says the same for what it holds. A 1x1 folder carries
//  one dot before its name, as an app does; a wide, tall or large
//  tile has no names to stand before, so each place carries a
//  small dot centred under its icon instead — and the cluster
//  place, the 2x2 of small icons a tile's last place turns into,
//  one dot under the whole cluster for everything gathered in
//  it, the icons past its four small ones included.
//

import SwiftUI

/// Which dot stands before an app's name, when one does.
enum HomeIconDot {
    /// Installed and never opened.
    case newApp
    /// Updated and not opened since.
    case updated
    /// It stands open in a small window right now, showing or
    /// minimized.
    case smallWindowOpen

    var color: Color {
        switch self {
        case .newApp:
            // iOS's yellow, bright enough to read over any wallpaper.
            Color(red: 1.0, green: 0.84, blue: 0.04)
        case .updated:
            // The light sky blue of the reference screenshot, not the
            // deeper system blue: over a wallpaper the deep one sinks.
            Color(red: 0.36, green: 0.80, blue: 0.99)
        case .smallWindowOpen:
            Color(red: 0.19, green: 0.82, blue: 0.35)
        }
    }

    /// The side of the small dot a folder tile stands under an
    /// icon: the shortcut bar's white open-window dot exactly
    /// (`MultitaskDockView`, 4 points), as asked — a name's 8
    /// would not fit the glass between a tile's rows.
    static let underIconSize = 4.0

    /// Which dot wins when one place speaks for several apps — a
    /// folder's name, a cluster. The green first: it is the state
    /// of this minute, and the one the folder dot was asked for.
    /// Then the yellow over the blue: an app never opened at all
    /// says more than one only not opened since its update.
    /// Nothing is lost for good either way — opening or closing
    /// what won uncovers the next dot still standing.
    var rank: Int {
        switch self {
        case .smallWindowOpen: 2
        case .newApp: 1
        case .updated: 0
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
/// is the set of containers standing open in a small window this
/// minute, handed over by `MultitaskDockManager` on the same
/// visibility refresh its dock already runs whenever a window
/// opens, is minimized, brought back, changes mode or closes.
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
    /// Containers (window uuids) open in a small window.
    private var smallWindowContainers: Set<String> = []

    private init() {
        let saved = defaults.dictionary(forKey: storageKey) as? [String: String] ?? [:]
        marks = saved.compactMapValues(Mark.init(rawValue:))
    }

    /// The dot for an app, or nil. An open small window wins:
    /// it is the state of this minute, and in practice the two
    /// never meet — opening the window already took the yellow or
    /// blue away, and a running app cannot be updated under it.
    /// Were they to meet anyway, closing the window would simply
    /// uncover the mark again.
    func dot(for app: LCAppModel) -> HomeIconDot? {
        if !smallWindowContainers.isEmpty,
           app.uiContainers.contains(where: { smallWindowContainers.contains($0.folderName) }) {
            return .smallWindowOpen
        }
        guard let key = app.homeKey, let mark = marks[key] else {
            return nil
        }
        return mark == .newApp ? .newApp : .updated
    }

    /// The one dot for a run of a folder's items — the whole
    /// folder before a 1x1 folder's name, one place's icon or
    /// everything in its cluster on a larger tile — or nil when
    /// none of them has anything to say. Settings and Sources
    /// carry no dot, and an app being signed is passed over, as
    /// its own icon passes its dot over while the pie is saying
    /// it. Reading the marks and the open windows here is what
    /// redraws the folder when a dot changes; the walk is the
    /// folder's own items, only on a redraw that was happening
    /// anyway — no polling, nothing kept per folder.
    func dot(among items: [HomeItem], apps: [String: LCAppModel]) -> HomeIconDot? {
        // Read both whatever the walk finds: a folder does not
        // observe the apps inside it, so were every one of them
        // passed over — all being signed — without the store being
        // read, nothing would redraw the folder when the mark the
        // install leaves arrives.
        _ = marks
        _ = smallWindowContainers
        var best: HomeIconDot? = nil
        for item in items {
            guard case .app(let key) = item, let app = apps[key],
                  !app.isSigningInProgress, let dot = dot(for: app) else {
                continue
            }
            if dot == .smallWindowOpen {
                return dot
            }
            if dot.rank > (best?.rank ?? -1) {
                best = dot
            }
        }
        return best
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

    // MARK: - Open small windows

    /// The window manager's latest reading of which apps stand
    /// open in a small window. Assigned only on a real change, so
    /// the icons reading it redraw for a dot appearing or going,
    /// never for a refresh that found everything as it was.
    func noteSmallWindowsOpen(_ containers: Set<String>) {
        guard containers != smallWindowContainers else { return }
        smallWindowContainers = containers
    }
}
