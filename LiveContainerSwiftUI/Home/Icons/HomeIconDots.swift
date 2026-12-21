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

    /// The one fade every dot comes and goes on — a name's, a
    /// tile place's — so no dot anywhere pops while another
    /// eases. The dots a folder's zoom carries are the one
    /// exception: they ride the zoom itself, out as the panel
    /// grows and back in as it shrinks (`HomeFolderZoom`).
    static let fade = Animation.easeInOut(duration: 0.25)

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

/// One place of a larger folder tile and the dot standing under
/// it, when one does: an icon's own, or the cluster's for
/// everything gathered in it. A place with nothing to say keeps
/// its slot with no dot in it, rather than no slot at all, so the
/// dot's view is already standing there when a dot arrives and
/// can fade it in — a view born in the same update as its dot,
/// above all in a transaction with its animations disabled (the
/// one that lets a settled resize go), has no fade to ride and
/// simply pops, which is what these dots did.
struct HomeFolderTileDot: Identifiable {
    /// The icon's item id, or the cluster's one name, so a slot
    /// keeps its identity while its place moves.
    let id: String
    let dot: HomeIconDot?
    /// Its centre on the tile, under its place's middle.
    let center: CGPoint
}

/// The dot slots of a wide, tall or large tile, in one place so
/// the tile itself and the zoom that opens the folder draw the
/// very same dots in the very same places: the zoom takes them
/// over the frame the tile hides, fades them out as the panel
/// grows, back in as it shrinks, and hands them back standing
/// exactly where the tile's own are, so neither hand-over shows.
@MainActor
enum HomeFolderTileDots {
    /// The slots for `items` on a tile of `tileSize`, from the
    /// same places table and the same count the icons are drawn
    /// from — the places the folder will hold once icons flying
    /// into it land included, when the caller counts them — so a
    /// dot is always under the place its icon is showing in, and
    /// an icon whose place turns into the cluster hands its dot
    /// to the cluster's as the drop lands, rather than leaving
    /// one under a place that is no longer its own. Each icon
    /// drawn large carries its own; the cluster carries one for
    /// everything from its first icon to the folder's last, the
    /// icons past its four small ones and past the tile's twelve
    /// included, since a small window running in there is still
    /// in there. Settings and Sources carry none.
    ///
    /// `areDotsShown` is false while the tile's corner is dragged
    /// or settling: the icons are then between their places, and
    /// dots pinned to either shape's places would stand under the
    /// wrong icons or on them. The slots stand anyway, empty, so
    /// the dots fade out as the drag starts and back in once the
    /// tile is at rest — and no dot is even looked up on the
    /// frames the finger is moving.
    static func slots(
        items: [HomeItem],
        apps: [String: LCAppModel],
        shape: HomeFolderShape,
        style: HomeFolderStyle,
        tileSize: CGSize,
        placeCount: Int,
        areDotsShown: Bool
    ) -> [HomeFolderTileDot] {
        guard shape != .icon, !items.isEmpty else {
            return []
        }
        let table = HomeFolderPlaces(shape: shape, style: style, tileSize: tileSize)
        let places: [HomeFolderPlaces.Place] = table.places(count: placeCount)
        // The places entire, in order: the icons drawn large, then
        // the cluster as the one place it is.
        var cells: [CGRect] = places.filter { !$0.opensFolder }.map(\.cell)
        let clusterStart: Int? = places.firstIndex { $0.opensFolder }
        if let clusterStart {
            cells.append(places[clusterStart].cell)
        }
        guard !cells.isEmpty else {
            return []
        }
        // How far below its place a dot's centre stands, one
        // distance for the whole tile so its rows agree: the
        // shortcut bar's own — its 4-point white dot hangs 3 clear
        // of the icon, centre 5 below — wherever the glass has the
        // room, and half the tightest glass below any place where
        // it has not. A tall tile's rows stand barely 4 apart and
        // a nine's about 8, so there the dot centres itself in the
        // gap instead of covering the icon below; the tile's own
        // bottom counts as a floor too, so no dot is ever clipped
        // away by the glass's edge.
        let tightest: Double = cells.map { room(below: $0, among: cells, tileHeight: tileSize.height) }.min() ?? 0
        let drop: Double = min(5.0, tightest / 2)
        let store = HomeIconDotStore.shared

        var slots: [HomeFolderTileDot] = []
        for (index, place) in places.enumerated() where !place.opensFolder {
            // A place an icon still flying in will take has no icon
            // of the folder's yet; its slot arrives with the drop.
            guard items.indices.contains(index) else {
                continue
            }
            slots.append(HomeFolderTileDot(
                id: items[index].id,
                dot: areDotsShown ? store.dot(among: [items[index]], apps: apps) : nil,
                center: CGPoint(x: place.cell.midX, y: place.cell.maxY + drop)
            ))
        }
        if let clusterStart, items.indices.contains(clusterStart) {
            let cell: CGRect = places[clusterStart].cell
            slots.append(HomeFolderTileDot(
                id: "folder-cluster",
                dot: areDotsShown ? store.dot(among: Array(items[clusterStart...]), apps: apps) : nil,
                center: CGPoint(x: cell.midX, y: cell.maxY + drop)
            ))
        }
        return slots
    }

    /// The glass below `cell` before the next place under it, or
    /// the tile's own bottom edge.
    private static func room(below cell: CGRect, among cells: [CGRect], tileHeight: Double) -> Double {
        var floor: Double = tileHeight
        for other in cells
        where other.minY >= cell.maxY - 0.5 && other.minX < cell.maxX && other.maxX > cell.minX {
            floor = min(floor, other.minY)
        }
        return max(floor - cell.maxY, 0)
    }
}

/// The small circle itself, as a tile place carries it and as the
/// folder's zoom carries the same one, so the two never differ.
struct HomeUnderIconDotCircle: View {
    let dot: HomeIconDot

    var body: some View {
        Circle()
            .fill(dot.color)
            .frame(width: HomeIconDot.underIconSize, height: HomeIconDot.underIconSize)
            // A hair of shade, as the shortcut bar's dot gets from
            // its icon's shadow, so the yellow still reads on pale
            // glass.
            .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            .accessibilityHidden(true)
    }
}

/// A tile place's dot, fading in, out and from one colour to the
/// next on the name dots' own fade (`HomeIconDot.fade`).
///
/// The fade is this view's own state, turned with `withAnimation`
/// when the dot arrives, goes or changes, not a transition or an
/// `.animation(value:)` on the update that brought the change:
/// those ride that update's transaction, and the updates that
/// matter here carry none — a settled resize is let go with its
/// animations disabled outright, so the dots coming back at rest
/// popped, and a slot born with its dot already standing (a page
/// first built, a shape first taken) has no change to animate at
/// all. State turned after the update, in a transaction of its
/// own, fades the same way however the change arrived. One
/// 4-point circle's opacity for a quarter of a second, on the
/// change only: no timer, nothing running between, and a slot
/// with no dot draws a clear 4 points and costs its place only.
struct HomeFadingUnderIconDot: View {
    /// The dot this place carries now, or nil.
    let dot: HomeIconDot?

    /// The dot whose colour is drawn: kept after the dot goes, so
    /// it fades out in its own colour rather than snapping to
    /// clear or to whatever comes next.
    @State private var drawn: HomeIconDot?
    @State private var opacity = 0.0

    var body: some View {
        Group {
            if let drawn {
                HomeUnderIconDotCircle(dot: drawn)
            } else {
                Color.clear
                    .frame(width: HomeIconDot.underIconSize, height: HomeIconDot.underIconSize)
            }
        }
        .opacity(opacity)
        // Standing already when the slot is born — the desktop
        // first drawn, a page first built — it fades in just the
        // same, from the nothing this view starts as.
        .onAppear { follow(dot) }
        .onChange(of: dot) { _, new in follow(new) }
    }

    /// Brings the drawn dot to `new` on the one fade: in from
    /// nothing, out in the colour it stands in, or across from
    /// one colour to the next — a small window closing over a
    /// mark still standing uncovers the yellow or blue, and the
    /// green eases into it rather than trading places in a frame.
    private func follow(_ new: HomeIconDot?) {
        guard let new else {
            withAnimation(HomeIconDot.fade) { opacity = 0 }
            return
        }
        // Nothing drawn yet: take the colour first, unanimated,
        // so only the opacity has anywhere to travel.
        if drawn == nil {
            drawn = new
        }
        withAnimation(HomeIconDot.fade) {
            drawn = new
            opacity = 1
        }
    }
}
