//
//  HomeFolderCell.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Where a large folder's icons sit on its 2x2 tile, as the old app and zc 2.0
/// lay one out: the first three icons large in the top left, top right and
/// bottom left quadrants, and the rest small in a 2x2 cluster in the bottom
/// right. A folder of four icons or fewer fills all four quadrants instead,
/// its fourth icon where the cluster would be.
struct HomeFolderTileGeometry {
    let width: Double
    let height: Double
    /// How far in from the edges the quadrants start.
    let insetX: Double
    let insetY: Double
    /// How far apart the quadrants are.
    let spacing: Double
    /// One quadrant's side.
    let quadrant: Double
    /// Where the square quadrant layout starts in a tile that is not square,
    /// while it is being stretched between two shapes.
    let originX: Double
    let originY: Double

    init(size: CGSize) {
        width = size.width
        height = size.height
        // Lay the quadrants out in the tile's shorter side and keep that
        // square centered in the live frame. While a large folder is dragged
        // into a wide one, its height shrinks before its shape changes: taking
        // the size from the width alone left the quadrants taller than the
        // glass and sticking out of its bottom, instead of shrinking and
        // moving with it.
        let side = min(size.width, size.height)
        originX = (size.width - side) / 2
        originY = (size.height - side) / 2
        insetX = side * 0.115
        insetY = side * 0.115
        spacing = side * 0.1
        quadrant = max((side - insetX * 2 - spacing) / 2, 0)
    }

    /// The rect of the quadrant at `index`, in the tile's coordinates.
    func quadrant(_ index: Int) -> CGRect {
        CGRect(
            x: originX + insetX + Double(index % 2) * (quadrant + spacing),
            y: originY + insetY + Double(index / 2) * (quadrant + spacing),
            width: quadrant,
            height: quadrant
        )
    }

}

/// A folder drawn large, over four icons' places, as the old app draws its 2x2
/// folder: glass with its first three icons large in their quadrants and the
/// rest small in a 2x2 cluster in the bottom right, or all four quadrants
/// filled when it holds four icons or fewer. Tapping an icon in a quadrant
/// opens that app, as the App Library does; tapping the cluster, the glass or
/// the name opens the folder. In edit mode it jiggles, shows its minus badge
/// and can be dragged to a new place, or resized back to an icon by the handle
/// on its corner, the whole tile blurred while the corner follows the finger.
///
/// One view draws both sizes, so a folder's handle keeps its finger while the
/// folder shrinks back into its icon.
struct HomeFolderCell: View {
    /// The folder's item on the page.
    let item: HomeItem
    /// The folder, or nil while it's going away.
    let folder: HomeFolder?
    /// Whether it's drawn large, or is on its way there or back.
    let isLarge: Bool
    /// The tile's size on the page at its size: an icon's, or the four
    /// places' a large folder takes.
    let size: CGSize
    /// Its frame on the page as its handle drags it, or nil when it isn't
    /// being resized.
    var liveFrame: CGRect?
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// Whether this folder is being dragged. Its view stays put and hidden
    /// while a copy follows the finger, so the drag gesture on it keeps going.
    let isLifted: Bool
    /// Whether the folder is on the page showing. Only those jiggle in edit mode.
    let isOnScreen: Bool
    /// Whether the icons show in their dark versions.
    let darkModeIcon: Bool
    /// The namespace a direct icon is the source of its screen's
    /// zoom in, the pages' own, so a large tile's icon opens
    /// and closes through the very cover a plain icon does.
    let zoomNamespace: Namespace.ID

    @Environment(HomeScreenModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var isHeld = false

    /// The status dots (HomeIconDots): before a 1x1 folder's name,
    /// and centred under each place of a larger tile. Read in the
    /// body, so the folder redraws when a dot changes and at no
    /// other time.
    private let dotStore = HomeIconDotStore.shared

    /// An icon the tile draws: the item, where it sits on the tile, and
    /// whether touching it opens the folder rather than the app.
    private struct DrawnIcon: Identifiable {
        let item: HomeItem
        let rect: CGRect
        let opensFolder: Bool
        /// How solid it shows: the icons a large folder has no place for fade
        /// out as it grows.
        var opacity: Double = 1
        /// Whether this icon has no place on the tile and is fading away, so
        /// it shows under the ones that do.
        var isLeaving = false
        var id: String {
            item.id
        }
    }

    /// A status dot standing under one place of a larger tile: an
    /// icon's own, or the cluster's for everything gathered in it.
    private struct TileDot: Identifiable {
        /// The icon's item id, or the cluster's one name, so a dot
        /// keeps its identity while its place moves.
        let id: String
        let dot: HomeIconDot
        /// Its centre on the tile, under its place's middle.
        let center: CGPoint
    }

    var body: some View {
        let shown = tileSize
        let radius = cornerRadius(of: shown)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        content(shown: shown, radius: radius)
            // An open folder's tile steps aside for its panel, while the name
            // stays where it is under it.
            .opacity(isOpenFolder ? 0 : 1)
            .contentShape(shape)
            .contentShape(.contextMenuPreview, shape)
            // Attach the menu and drag interactions unconditionally so the
            // view tree doesn't change when edit mode starts. A conditional
            // wrapper rebuilt the folder's glass on entering edit mode and
            // made its edges flash. Menu items are empty while editing.
            .contextMenu {
                if !model.isEditing || model.isMenuDragging || model.keepsClosingMenuActions {
                    HomeIconMenu(item: item, app: nil)
                }
            }
            // A folder can be carried straight out of its long-press menu, as
            // an app icon can; the Home Screen's drop delegate drives the
            // lifted folder copy.
            .onDrag {
                model.menuDragProvider(for: item)
            } preview: {
                Color.clear.frame(width: 1, height: 1)
            }
            .highPriorityGesture(editDrag, including: model.isEditing ? .all : .subviews)
            .onChange(of: isHeld) { wasHeld, isHeld in
                if wasHeld && !isHeld {
                    model.iconReleased(item)
                }
            }
            // The badge and the resize handle sit over the folder, outside the
            // drag gesture, so touching them isn't taken for a drag.
            .overlay(alignment: .topLeading) {
                if model.isEditing && !isLifted {
                    HomeWidgetResizeHandle(size: shown, cornerRadius: radius) { finger, _ in
                        model.folderResizeChanged(item, finger: finger)
                    } onEnd: {
                        model.folderResizeEnded(item)
                    }
                    .transition(HomeWidgetResizeHandle.transition(size: shown, cornerRadius: radius))
                    // A folder's badge takes it apart, so it's always there
                    // in edit mode, as a small folder's is.
                    HomeMinusBadge(title: model.title(of: item), action: requestRemoval)
                        .position(x: badgeInset, y: badgeInset)
                }
            }
            // Past the largest shape the stretch deforms the whole tile with
            // its corner handle and minus badge, pinned to the top leading
            // corner, so the handle travels with the pulled corner instead of
            // staying at the unstretched size.
            .scaleEffect(x: 1 + stretch.width, y: 1 + stretch.height, anchor: .topLeading)
            // Under the tile, as far below it as an icon's name is, without
            // making the tile taller than its frame: the page centres a large
            // folder on the four places it takes. The name shifts with the
            // stretched tile's bottom edge and center but its text keeps its
            // normal size.
            .overlay(alignment: .top) {
                HomeIconLabel(title: folder?.name ?? "", dot: nameDot)
                    .frame(width: shown.width, height: HomeDesign.labelLineHeight)
                    .offset(
                        x: shown.width * stretch.width / 2,
                        y: shown.height * (1 + stretch.height) + HomeDesign.labelSpacing
                    )
                    .accessibilityHidden(true)
            }
            // Always jiggle with the page in edit mode, including while the
            // corner is dragged or settling: stopping and restarting the
            // deterministic jiggle here made it jump in phase at the hand-off
            // to the small icon cell (the top-left badge twitched upward).
            .homeJiggle(
                isActive: model.isEditing && isOnScreen && !reduceMotion && !isLifted,
                seed: jiggleSeed,
                ramp: model.jiggleRamp(for: item)
            )
            .opacity(isLifted ? 0 : 1)
            .animation(nil, value: isLifted)
            .onDisappear {
                if isHeld { model.iconReleased(item) }
            }
            // A folder being opened zooms out of its tile and back into it, so
            // the tile hides and comes back at once, with no fade.
            .animation(nil, value: isOpenFolder)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(model.title(of: item))
            .accessibilityHidden(isLifted)
    }

    /// The size the tile shows at: the frame following its handle while it's
    /// resized, or its size on the page.
    /// The badge's inset from the corner. A large tile keeps the larger
    /// widget inset; as it shrinks back to an icon the inset eases to the
    /// small icon's, so the badge doesn't jump toward the corner at the end.
    private var badgeInset: Double {
        let large = HomeWidgetDesign.minusBadgeInset
        let small = HomeDesign.minusBadgeInset
        return small + (large - small) * min(max(largeProgress, 0), 1)
    }

    /// How far the tile is stretched past its size while the corner is
    /// pulled further.
    private var stretch: CGSize {
        model.folderStretch(item)
    }

    private var tileSize: CGSize {
        if let liveFrame {
            return CGSize(
                width: max(liveFrame.width, metrics.iconSize),
                height: max(liveFrame.height, metrics.iconSize)
            )
        }
        return size
    }

    /// Whether this folder's handle is being dragged, rather than the tile
    /// settling into the size it was let go at.
    private var isResizing: Bool {
        guard let resize = model.folderResize, resize.item == item else {
            return false
        }
        return !resize.isSettling
    }

    /// Whether the folder is open over the Home Screen, or zooming back into
    /// its tile, which hides meanwhile.
    private var isOpenFolder: Bool {
        guard case .folder(let id) = item, id == model.openFolderID else {
            return false
        }
        return model.isFolderShown || model.drag == nil
    }

    /// The corner radius of a tile `size`: an icon's for an icon-sized one, and
    /// the old app's 0.17 of the side once it's large.
    private func cornerRadius(of size: CGSize) -> Double {
        // Shared with the lifted drag copy, so a moving wide/tall folder
        // keeps the same corners it has at rest.
        HomeFolderCorner.radius(size: size, progress: largeProgress)
    }

    /// How far the tile is from an icon to the shape it takes: 0 at the icon,
    /// 1 once it has grown into that shape, and the share between while its
    /// corner is dragged.
    private var largeProgress: Double {
        let shown = model.folderShapeProgress(item)
        return shown.shape == .icon ? 0 : shown.progress
    }

    /// The tile at `shown`: at rest the one tile, and while its corner is
    /// dragged the morph of the two sizes, as the old app draws it.
    @ViewBuilder
    private func content(shown: CGSize, radius: Double) -> some View {
        // One tile drawn at the size the corner has it, so its icons and its
        // glass grow and shrink with it as the finger drags, as the folder in
        // the reference video does, rather than trading two fixed faces.
        tile(shown: shown, radius: radius)
            .frame(width: shown.width, height: shown.height)
    }

    /// The glass with its icons on it. Each icon opens its own app; the glass
    /// behind them, and the cluster, open the folder.
    private func tile(shown: CGSize, radius: Double) -> some View {
        let drawn = drawnItems
        let dots: [TileDot] = tileDots

        return ZStack(alignment: .topLeading) {
            // The glass itself takes the taps no icon covers, and opens the
            // folder.
            Color.clear
                .contentShape(.rect)
                .onTapGesture(perform: openFolder)
                .frame(width: shown.width, height: shown.height)

            ForEach(drawn) { icon in
                artwork(icon.item, size: icon.rect.width)
                    .frame(width: icon.rect.width, height: icon.rect.height)
                    .modifier(zoomSource(for: icon))
                    .contentShape(.rect)
                    .onTapGesture {
                        if icon.opensFolder {
                            openFolder()
                        } else {
                            openApp(icon.item)
                        }
                    }
                    .opacity(icon.opacity)
                    // An icon on its way into the last place passes under the
                    // icons that place shows, rather than over them.
                    .zIndex(icon.isLeaving ? -1 : 0)
                    .offset(x: icon.rect.minX, y: icon.rect.minY)
                    // Rect changes ride the same transaction as the tile
                    // frame (the finger-tracking spring while dragging and
                    // the settle spring on release), so the icons always
                    // travel with the tile and never lag in an old shape.
            }

            // The status dots, over the glass and under nothing they
            // could cover: each stands in the glass below its place,
            // never on an icon, and takes no touches, so the icons
            // and the glass keep every tap they had. Inside the tile,
            // so they jiggle with it, hide with it while the folder is
            // open, and are clipped by its corners like the rest.
            // Only a dot arriving, going or changing colour animates
            // here, on the name dots' own fade; a dot that stays
            // itself while its place moves rides that change's own
            // transaction with the icons instead.
            ZStack(alignment: .topLeading) {
                ForEach(dots) { standing in
                    Circle()
                        .fill(standing.dot.color)
                        .frame(width: HomeIconDot.underIconSize, height: HomeIconDot.underIconSize)
                        // A hair of shade, as the shortcut bar's dot
                        // gets from its icon's shadow, so the yellow
                        // still reads on pale glass.
                        .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
                        .position(standing.center)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .frame(width: shown.width, height: shown.height, alignment: .topLeading)
            .animation(.easeInOut(duration: 0.25), value: dots.map { "\($0.id):\($0.dot.rank)" })
            .allowsHitTesting(false)
        }
        .frame(width: shown.width, height: shown.height, alignment: .topLeading)
        .homeFolderGlass(cornerRadius: radius)
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .accessibilityHidden(true)
    }

    /// How many icons are on their way into this folder right now: the
    /// dragged ones let go over it and still flying to their places on its
    /// tile, or none at any other time -- while they are only held over it,
    /// while a new folder is forming elsewhere, and once the drop has been
    /// committed and the folder holds them itself. Icons the folder already
    /// holds don't count, as `folderDropPlaces` counts the places those
    /// same icons land in, so the tile and the flight agree on the count.
    private var droppingInCount: Int {
        guard model.isDroppingIntoFolder, let drag: HomeDrag = model.drag,
              drag.mergeTarget == item else {
            return 0
        }
        let held: [HomeItem] = folder?.items ?? []
        let incoming: [HomeItem] = drag.items
        return incoming.count(where: { (candidate: HomeItem) -> Bool in !held.contains(candidate) })
    }

    /// The icons the tile draws, with the places they take at the shape it's
    /// at: an icon's three by three grid while it's small, as its icon shows
    /// them, and the places of a wide, tall or large tile once it has grown.
    /// In between each icon moves from its place in the icon to its place on
    /// the tile as the corner is dragged, so the folder's icons rearrange as
    /// it grows and shrinks.
    private var drawnItems: [DrawnIcon] {
        let items = Array((folder?.items ?? []).prefix(HomeFolder.tileIcons))
        guard !items.isEmpty else {
            return []
        }
        let shown = model.folderShapeProgress(item)
        let progress = shown.shape == .icon ? 0 : shown.progress
        let side = min(tileSize.width, tileSize.height)
        let small = smallRects(in: side)
        // The places the tile holds at the shape it is, from the same table
        // the zoom that opens it uses, so its icons leave and come back to
        // the places they were showing in. While icons are flying into this
        // folder the places are the ones the folder will hold once they land,
        // not the ones it holds yet: only the icons already here are drawn
        // below (the lifted copies draw the ones on their way in), so an
        // icon whose place turns into a cluster -- a wide or tall tile's
        // third as a fourth icon lands beside it, a large nine's ninth as a
        // tenth does, a large four's fourth as a fifth does -- shrinks into
        // that cluster's first slot at the same time, rather than staying
        // large under the incoming icon and jumping small when the drop is
        // committed. `isDroppingIntoFolder` is set inside the drop's own
        // `withAnimation(HomeDesign.drop)`, so the rect change rides that
        // very transaction: no second animation, timer or state, and the
        // incoming icons' flight and landing are untouched. A count that
        // crosses no such threshold leaves every place here exactly as it
        // was, so an ordinary drop into a folder changes nothing.
        let table = HomeFolderPlaces(shape: shown.shape, style: folder?.layoutStyle ?? .four, tileSize: tileSize)
        let placeCount: Int = items.count + droppingInCount
        let places: [HomeFolderPlaces.Place] = table.places(count: placeCount)
        var drawn: [DrawnIcon] = []

        for (index, item) in items.enumerated() {
            let from = small.indices.contains(index) ? small[index] : (places.last?.rect ?? .zero)
            if places.indices.contains(index) {
                let place = places[index]
                drawn.append(DrawnIcon(
                    item: item,
                    rect: mix(from, place.rect, progress),
                    // At 1x1 the mini icons are just part of the folder icon;
                    // tapping anywhere on it opens the folder, as before.
                    opensFolder: shown.shape == .icon ? true : place.opensFolder,
                    opacity: 1
                ))
            } else if small.indices.contains(index) {
                // An icon the tile has no place for moves into the last place
                // as the tile grows, and fades out there rather than where it
                // started, so it reads as joining the cluster; shrinking, it
                // comes back out of it into its small-grid cell.
                let target = table.overflowRect(at: index, among: places) ?? from
                drawn.append(DrawnIcon(
                    item: item,
                    rect: mix(from, target, progress),
                    opensFolder: true,
                    opacity: max(1 - progress * 1.6, 0),
                    isLeaving: true
                ))
            } else {
                // A small folder only shows its first nine icons: icons past
                // the grid must stay hidden at the icon size instead of
                // piling up in its last cell while the large tile shrinks.
                let target = table.overflowRect(at: index, among: places)
                    ?? small.last ?? places.last?.rect ?? .zero
                drawn.append(DrawnIcon(
                    item: item,
                    rect: mix(small.last ?? from, target, progress),
                    opensFolder: true,
                    opacity: 0,
                    isLeaving: true
                ))
            }
        }
        return drawn
    }

    /// The dot before the folder's name, at 1x1 only: one dot for
    /// everything inside — green while any of it stands open in a
    /// small window, showing or minimized, else the yellow or
    /// blue still standing in there (`HomeIconDot.rank`). A larger
    /// tile says it place by place instead, under the icons, and
    /// its name carries none, so nothing is said twice. While the
    /// corner is dragged the shape has already changed, so the
    /// name's dot fades out as the tile grows and back in as it
    /// comes home to an icon.
    private var nameDot: HomeIconDot? {
        guard model.folderShapeProgress(item).shape == .icon, let folder else {
            return nil
        }
        return dotStore.dot(among: folder.items, apps: model.apps)
    }

    /// The status dots under a wide, tall or large tile's places,
    /// from the same places table and the same count `drawnItems`
    /// draws the icons from — the places the folder will hold once
    /// icons flying into it land included — so a dot is always
    /// under the place its icon is showing in, and an icon whose
    /// place turns into the cluster hands its dot to the cluster's
    /// as the drop lands, rather than leaving one under a place
    /// that is no longer its own. Each icon drawn
    /// large carries its own; the cluster carries one for
    /// everything from its first icon to the folder's last, the
    /// icons past its four small ones and past the tile's twelve
    /// included, since a small window running in there is still
    /// in there. Settings and Sources carry none.
    ///
    /// None while the corner is dragged or the tile is settling:
    /// the icons are then between their places, and dots pinned to
    /// either shape's places would stand under the wrong icons or
    /// on them. They come back, faded in, once the tile is at rest
    /// — the one change that brings them, no timer.
    private var tileDots: [TileDot] {
        let shown = model.folderShapeProgress(item)
        guard shown.shape != .icon, shown.progress >= 1,
              model.folderResize?.item != item,
              let folder, !folder.items.isEmpty else {
            return []
        }
        let items: [HomeItem] = folder.items
        let table = HomeFolderPlaces(shape: shown.shape, style: folder.layoutStyle, tileSize: tileSize)
        let placeCount: Int = min(items.count, HomeFolder.tileIcons) + droppingInCount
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
        let tightest: Double = cells.map { room(below: $0, among: cells) }.min() ?? 0
        let drop: Double = min(5.0, tightest / 2)

        var dots: [TileDot] = []
        for (index, place) in places.enumerated() where !place.opensFolder {
            // A place an icon still flying in will take has no icon
            // of the folder's yet; its dot arrives with the drop.
            guard items.indices.contains(index),
                  let dot = dotStore.dot(among: [items[index]], apps: model.apps) else {
                continue
            }
            dots.append(TileDot(
                id: items[index].id,
                dot: dot,
                center: CGPoint(x: place.cell.midX, y: place.cell.maxY + drop)
            ))
        }
        if let clusterStart, items.indices.contains(clusterStart),
           let dot = dotStore.dot(among: Array(items[clusterStart...]), apps: model.apps) {
            let cell: CGRect = places[clusterStart].cell
            dots.append(TileDot(
                id: "folder-cluster",
                dot: dot,
                center: CGPoint(x: cell.midX, y: cell.maxY + drop)
            ))
        }
        return dots
    }

    /// The glass below `cell` before the next place under it, or
    /// the tile's own bottom edge.
    private func room(below cell: CGRect, among cells: [CGRect]) -> Double {
        var floor: Double = tileSize.height
        for other in cells
        where other.minY >= cell.maxY - 0.5 && other.minX < cell.maxX && other.maxX > cell.minX {
            floor = min(floor, other.minY)
        }
        return max(floor - cell.maxY, 0)
    }

    private func smallRects(in side: Double) -> [CGRect] {
        let (mini68, gap68) = HomeDesign.folderMini(iconSize: 68)
        let mini = side * (mini68 / 68)
        let gap = side * (gap68 / 68)
        let columns = max(HomeFolderMetrics.columns, 1)
        let total = mini * Double(columns) + gap * Double(columns - 1)
        let originX = (tileSize.width - total) / 2
        let originY = (tileSize.height - total) / 2
        var rects: [CGRect] = []
        for index in 0..<(columns * columns) {
            let column = Double(index % columns)
            let row = Double(index / columns)
            rects.append(CGRect(
                x: originX + column * (mini + gap),
                y: originY + row * (mini + gap),
                width: mini,
                height: mini
            ))
        }
        return rects
    }

    /// Where an icon sits on its way from `from` to `to`, `progress` of the
    /// way along.
    private func mix(_ from: CGRect, _ to: CGRect, _ progress: Double) -> CGRect {
        CGRect(
            x: from.minX + (to.minX - from.minX) * progress,
            y: from.minY + (to.minY - from.minY) * progress,
            width: from.width + (to.width - from.width) * progress,
            height: from.height + (to.height - from.height) * progress
        )
    }
    /// The zoom source a drawn icon carries, under its own item
    /// id -- the id a tap notes for the guest cover and the id
    /// Settings' screen names, so the cover grows out of this
    /// very artwork and the system hides it while the cover
    /// stands, glass and neighbours left where they are. Only a
    /// direct place carries one: a cluster's small icons, an
    /// icon fading into the last place and a 1x1 folder's minis
    /// all open the folder and zoom from nowhere. The tile
    /// steps aside whole while its folder is open in any state,
    /// since the panel's own icons are in the hierarchy from
    /// the moment `openFolderID` is set until it clears, and
    /// two sources under one id is the system's to guess at;
    /// the dock's recents take it the same way a plain icon
    /// yields to them (`HomeIconCell.zoomSourceNamespace`).
    /// Corner at the artwork's own share, as the mini icon
    /// clips itself, so the zoom's snapshot comes back with
    /// this icon's corners and not a page icon's.
    private func zoomSource(for icon: DrawnIcon) -> HomeZoomSource {
        var folderID: String? = nil
        if case .folder(let id) = item {
            folderID = id
        }
        let isDirect: Bool = !icon.opensFolder && !icon.isLeaving && icon.opacity > 0.99
        let owns: Bool = isDirect && folderID != nil
            && model.openFolderID != folderID
            && model.zoomsFromRecent != icon.item
        let namespace: Namespace.ID? = owns ? zoomNamespace : nil
        let radius: Double = icon.rect.width * HomeDesign.iconCornerFraction
        return HomeZoomSource(id: icon.item.id, namespace: namespace, cornerRadius: radius)
    }

    @ViewBuilder
    private func artwork(_ item: HomeItem, size: Double) -> some View {
        HomeFolderMiniIcon(item: item, size: size, darkModeIcon: darkModeIcon)
    }

    /// A number that stays the same for this folder, so it always jiggles its
    /// own way.
    private var jiggleSeed: Int {
        item.id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    }

    /// In edit mode a folder is picked up as soon as the finger moves past
    /// the tap slop: no extra hold delay that could fail mid-drag and leave
    /// the folder stuck. A still tap falls through to open the folder.
    private var editDrag: some Gesture {
        DragGesture(minimumDistance: HomeDesign.tapSlop,
                    coordinateSpace: .named(HomeDesign.coordinateSpace))
            .updating($isHeld) { _, isHeld, _ in
                isHeld = true
            }
            .onChanged { value in
                model.dragChanged(item, finger: value.location, start: value.startLocation)
            }
            // Also end on the gesture's own end, so a release isn't lost if
            // the gesture state resets without reporting it, which left the
            // folder stuck in hand and edit mode unable to finish.
            .onEnded { _ in
                model.iconReleased(item)
            }
    }

    /// Opens the app behind one of the folder's icons, as the App Library opens
    /// one from a category.
    private func openApp(_ item: HomeItem) {
        guard model.drag == nil, !isResizing else {
            return
        }
        model.open(item)
    }

    private func openFolder() {
        guard model.drag == nil, !isResizing else {
            return
        }
        if case .folder(let id) = item {
            model.openFolder(id)
        }
    }

    private func requestRemoval() {
        model.requestRemoval(of: item)
    }
}
