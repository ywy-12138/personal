//
//  HomeFolderZoom.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The icons of an open folder's page showing, while the folder zooms out of
/// its icon or back into it, as on iOS: each grows from its small place on
/// the folder's icon to its place on the panel, or shrinks back, and its name
/// fades in or out. It draws icons only, without their buttons and gestures;
/// the panel's own icons take over in the same places once the folder is
/// out, and hand back to these as it closes.
struct HomeFolderZoom: View {
    /// The icons of the folder's page showing, at most nine.
    let items: [HomeItem]
    /// Everything the folder holds, for the dots under its tile's
    /// places: the cluster's speaks for the icons past the page
    /// showing too, so the page alone cannot say it.
    let folderItems: [HomeItem]
    /// The folder's icon on screen, where the icons come from and go back to.
    let iconFrame: CGRect
    /// Whether the icons are out on the panel, rather than small on the icon.
    let isOut: Bool
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// Where things go in the open folder.
    let folderMetrics: HomeFolderMetrics
    /// The shape the folder's tile has, which its icons start from: an icon's
    /// three by three grid, a wide or tall tile's three places, or a large
    /// tile's quadrants and cluster.
    var shape: HomeFolderShape = .icon
    /// Which layout the large tile shows, so its icons start from the places
    /// they leave: a four's quadrants and cluster, or a nine's grid.
    var style: HomeFolderStyle = .four
    /// How many icons the folder holds in total. The tile only shows its
    /// first page, and its last place becomes a cluster as soon as the total
    /// passes the grid's capacity; counting just the visible page's icons
    /// kept the ninth place a full cell on the way back and the folder
    /// appeared to shrink into nine large icons. Nil off the first page,
    /// where the tile's places don't describe this page's icons.
    var totalCount: Int?

    @Environment(HomeScreenModel.self) private var model
    @Environment(AppLaunchCoordinator.self) private var installCoordinator
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    /// The status dots (HomeIconDots), read in the body so the
    /// copies here say what the tile and the panel say.
    private let dotStore = HomeIconDotStore.shared

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                // Each icon comes from its own place on the tile: a quadrant's
                // large icon, or one of the cluster's small ones, which start
                // smaller still. `gathers` marks an icon with no place of its
                // own, flying into the last cluster under its icons.
                let startPlace = startPlace(at: index)
                let start = startPlace.rect
                let miniScale = start.width / metrics.iconSize
                let center = isOut ? folderMetrics.iconCenter(at: index) : CGPoint(
                    x: iconFrame.minX + start.midX,
                    y: iconFrame.minY + start.midY
                )
                VStack(spacing: HomeDesign.labelSpacing) {
                    HomeIconContent(item: item, app: app(for: item), metrics: metrics, showsLabel: false, darkModeIcon: darkModeIcon)
                    // The name's dot with it, the panel's very own
                    // (`labelDot`): left off here, the dot was the
                    // one thing on the panel with no copy zooming,
                    // so it popped into being the frame the settled
                    // panel took over — and popped away again as
                    // the folder closed. Carried here it fades in
                    // and out with the name it stands before, on
                    // the zoom itself, and the hand-over either
                    // way has nothing left to show. A long name
                    // keeps the dot's room through the zoom too,
                    // so its truncation no longer jumps at rest.
                    HomeIconLabel(title: model.title(of: item), dot: labelDot(for: item))
                        .opacity(isOut ? 1 : 0)
                }
                .frame(width: metrics.cellWidth, height: metrics.cellHeight, alignment: .top)
                .scaleEffect(isOut ? 1 : miniScale, anchor: iconAnchor)
                // The icon being dragged keeps its place, empty: its copy is
                // under the finger.
                // Icons the tile cannot show while closed return to the
                // bottom-right cluster and fade away there instead of
                // stopping at full opacity where a sliver could peek out
                // beside the tile.
                .opacity(item == model.drag?.item ? 0
                          : (startPlace.gathers && !isOut ? 0 : 1))
                // Extra icons gather into the last cluster UNDER the icons
                // already in it, rather than covering them as they disappear.
                .zIndex(startPlace.gathers ? -1 : 0)
                // Laid out like an icon with its name, so its center sits below
                // the icon's, as the panel's icons do.
                .position(x: center.x, y: center.y - metrics.iconSize / 2 + metrics.cellHeight / 2)
            }

            // The dots under a larger tile's places, the tile's
            // own slots in the tile's own places
            // (`HomeFolderTileDots`): the tile hides the frame
            // this appears and comes back the frame this goes,
            // neither with an animation, so dots drawn only on
            // the tile vanished at the tap and popped back as
            // the panel landed in it. Standing here instead they
            // are taken over exactly as they stood, fade out on
            // the zoom as the panel grows — the names' dots
            // fading in above them say it from there — fade back
            // in as it shrinks, and are handed back standing
            // where the tile's own already are. Plain circles,
            // not the tile's fading slots: their opacity is the
            // zoom's to turn, and a fade of their own on top
            // would dim the very frame they are taken over.
            // Over the icons, as on the tile, where they stand
            // in the glass below each place and cover none.
            ForEach(tileDots) { slot in
                if let dot = slot.dot {
                    HomeUnderIconDotCircle(dot: dot)
                        .position(x: iconFrame.minX + slot.center.x,
                                  y: iconFrame.minY + slot.center.y)
                        .opacity(isOut ? 0 : 1)
                }
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The icon's center in its view, which it grows and shrinks around.
    private var iconAnchor: UnitPoint {
        UnitPoint(x: 0.5, y: metrics.iconSize / 2 / metrics.cellHeight)
    }

    /// Where an icon starts on the folder's tile, in its own coordinates: the
    /// place the tile shows it in, from the same table the tile draws itself
    /// from, so it grows out of the place it was showing in and goes back into
    /// it, and an icon the tile has no place for comes out of the cluster it
    /// faded into.
    private func startPlace(at index: Int) -> (rect: CGRect, gathers: Bool) {
        let table = HomeFolderPlaces(shape: shape, style: style, tileSize: iconFrame.size)
        // The tile lays out the folder's total count on its first page; off
        // that page the caller passes nil and the page's own count is used.
        let count = totalCount ?? items.count
        let places = table.places(count: count)
        if places.indices.contains(index) {
            return (places[index].rect, false)
        }
        let rect = table.overflowRect(at: index - places.count, among: places)
            ?? places.last?.rect
            ?? CGRect(origin: .zero, size: iconFrame.size)
        return (rect, true)
    }

    /// The dot slots of the tile this folder zooms out of, at the
    /// tile's own size and count, or none for an icon's folder,
    /// whose one dot stands before its name on the desktop and
    /// stays there under the backdrop. Counted as the resting
    /// tile counts them: no icon is flying into a folder being
    /// opened, and one dragged out of it hides this whole view.
    private var tileDots: [HomeFolderTileDot] {
        HomeFolderTileDots.slots(
            items: folderItems,
            apps: model.apps,
            shape: shape,
            style: style,
            tileSize: iconFrame.size,
            placeCount: min(folderItems.count, HomeFolder.tileIcons),
            areDotsShown: true
        )
    }

    /// The dot the panel stands before this icon's name, or nil —
    /// the panel's rule entire (`HomeAppIcon`, and the updating
    /// rename `HomeIconCell` gives an app for the whole job), so
    /// the copy zooming and the icon it hands over to never
    /// disagree: none for Settings or Sources, none while the
    /// app is being signed, and none while an update is being
    /// done to it, whose panel name is "Updating..." and carries
    /// no dot. The coordinator is asked only of an app that has
    /// a dot to lose, so an ordinary folder reads nothing of the
    /// install queue at all.
    private func labelDot(for item: HomeItem) -> HomeIconDot? {
        guard let app = app(for: item), let dot = dotStore.dot(for: app),
              !app.isSigningInProgress else {
            return nil
        }
        if let job = installCoordinator.downloadJob(for: app.bundleIdentifier), job.isUpdate {
            return nil
        }
        if installCoordinator.isInstalling,
           installCoordinator.activeSourceBundleID == app.bundleIdentifier {
            return nil
        }
        return dot
    }

    private func app(for item: HomeItem) -> LCAppModel? {
        guard case .app(let key) = item else {
            return nil
        }
        return model.apps[key]
    }
}
