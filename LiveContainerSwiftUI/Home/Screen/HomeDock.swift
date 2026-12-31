//
//  HomeDock.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The dock: icons without names on a glass panel at the bottom of the
/// screen, or on the trailing side on an iPhone in landscape, centered as on
/// iOS. An iPhone's dock holds up to four. An iPad's floats as iPadOS 26.5's
/// does, as HomePadDock lays it out: the person's icons, then a divider and
/// the apps opened most recently, on glass as wide as they need but never
/// narrower than four icons, all of it shrinking when it doesn't fit across
/// the screen. On iPhones with a Home button it runs the full width, flush
/// with the bottom. Not to be confused with MultitaskDockView, the dock of
/// multitasking windows.
struct HomeDock: View {
    /// Where things go on this screen.
    let metrics: HomeMetrics
    /// The namespace Settings and app settings zoom out of icons in.
    let zoomNamespace: Namespace.ID

    @Environment(HomeScreenModel.self) private var model
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    var body: some View {
        let contents = model.dockContents

        Group {
            if let dock = metrics.padDock(contents) {
                padDock(dock, contents: contents)
            } else {
                phoneDock(contents)
            }
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
        // Icon join/leave/reorder: glass and icons move on
        // this spring, not one-frame jumps. iPad transactions
        // reshape it; recents-only changes don't trigger it.
        .animation(HomeDesign.modeChange,
                   value: model.dockPlacements.map(\.dockIdentity))
    }

    // MARK: iPhone

    private func phoneDock(_ contents: HomeDockContents) -> some View {
        let glass = metrics.dockGlass(contents)
        let iconMetrics = metrics.dockIconMetrics(contents)

        return ZStack(alignment: .topLeading) {
            Group {
                if metrics.isDockFlush {
                    // A flat band with no rim, as iOS draws the dock of iPhones
                    // with a Home button: glass bigger than the dock, cut to it.
                    Color.clear
                        .frame(width: glass.width + Self.flushOverhang * 2, height: glass.height + Self.flushOverhang * 2)
                        .homeGlass(.edgeToEdge, style: .dock)
                        .frame(width: glass.width, height: glass.height)
                        .clipped()
                } else {
                    // SpringBoard's own radius for this screen, which is less
                    // than the screen's corners' less the inset on the newest
                    // iPhones.
                    Color.clear
                        .frame(width: glass.width, height: glass.height)
                        .homeGlass(.rounded(metrics.dockCornerRadius), style: .dock)
                }
            }
            .contentShape(.rect)
            // The glass between the icons is empty Home Screen,
            // as the wallpaper is: a long press there starts edit
            // mode and a tap ends it. Without this the glass,
            // lying over the wallpaper, swallowed both and a
            // long press on the bar did nothing. A press on an
            // icon is the icon's, above the glass, as on the pages.
            .onTapGesture(perform: model.wallpaperTapped)
            .onLongPressGesture(perform: model.beginEditingFromEmptyDesktop)
            .position(x: glass.midX, y: glass.midY)
            .accessibilityHidden(true)

            // The icons stand in one stack at the dock's pitch,
            // centered on the dock frame: each icon's layout
            // frame is its own slot and nothing more, so the
            // context-menu preview the system lifts and the
            // menu it anchors belong to the icon pressed. The
            // placement this replaces gave every icon a frame
            // twice its center in each axis -- huge frames, all
            // overlapping every other icon -- and with no
            // content shape of their own the press and the
            // preview were answered by whichever overlapping
            // frame the system picked, which is how one icon's
            // menu stood over another, and two menus stacked.
            // Each icon is identified by its dock-namespaced
            // identity, never the bare item id its page or
            // folder cell carries, so SwiftUI must not reuse
            // one icon's view -- or its context-menu
            // interaction -- for another, in the dock or across
            // to the pages; the identity also carries an icon
            // through an edit-mode reorder, which the stack
            // animates as the placements change. A lifted icon
            // keeps its place in the stack, invisible (the
            // cell's own opacity), so the others do not close
            // up around the drag.
            phoneIcons(iconMetrics: iconMetrics)
                .frame(width: metrics.dockFrame.width, height: metrics.dockFrame.height)
                .position(x: metrics.dockFrame.midX, y: metrics.dockFrame.midY)
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
    }

    /// How far a full-width dock's glass reaches past each of its edges
    /// before it's cut to the dock, which takes the glass's rim off.
    private static let flushOverhang = 8.0

    /// The iPhone dock's icons in a row -- a column where the
    /// dock stands on the side in landscape -- spaced so
    /// neighbouring centers stand one dock pitch apart, as
    /// `dockIconCenter` places them.
    @ViewBuilder
    private func phoneIcons(iconMetrics: HomeMetrics) -> some View {
        let spacing = metrics.dockPitch - iconMetrics.iconSize
        if metrics.isDockVertical {
            VStack(spacing: spacing) {
                ForEach(model.dockPlacements, id: \.dockIdentity) { placement in
                    cell(placement.item, isLifted: placement.isLifted, metrics: iconMetrics)
                        .id(placement.dockIdentity)
                }
            }
        } else {
            HStack(spacing: spacing) {
                ForEach(model.dockPlacements, id: \.dockIdentity) { placement in
                    cell(placement.item, isLifted: placement.isLifted, metrics: iconMetrics)
                        .id(placement.dockIdentity)
                }
            }
        }
    }

    // MARK: iPad

    /// The iPad's dock. As SpringBoard resizes its dock, the glass and
    /// the divider change over 0.3 seconds, easing in and out, while
    /// the icons move to their places in the one row below
    /// with its spring. Recent apps come and go from a hundredth of their
    /// size, fading, over half a second, the dock resizing along with them.
    /// When it can't take what's held over it, it bounces.
    private func padDock(_ dock: HomePadDock, contents: HomeDockContents) -> some View {
        let iconMetrics = metrics.dockIconMetrics(contents)
        let contentScale = dock.iconSize / max(metrics.iconSize, 1)
        let recents = model.dockRecents
        let center = UnitPoint(
            x: dock.platter.midX / max(metrics.size.width, 1),
            y: dock.platter.midY / max(metrics.size.height, 1)
        )

        return ZStack(alignment: .topLeading) {
            Color.clear
                .homeGlass(.rounded(dock.cornerRadius), style: .dock)
                .contentShape(.rect)
                // Empty glass reacts as the wallpaper does, as the
                // iPhone's dock glass does above.
                .onTapGesture(perform: model.wallpaperTapped)
                .onLongPressGesture(perform: model.beginEditingFromEmptyDesktop)
                .padDockResizing { glass in
                    glass
                        .frame(width: dock.platter.width, height: dock.platter.height)
                        .position(x: dock.platter.midX, y: dock.platter.midY)
                }
                .accessibilityHidden(true)

            // One row, as on the iPhone: the person's icons,
            // the divider, the recent apps, each icon's layout
            // frame its own slot alone, centered on the glass.
            // The absolute-center frames this replaces
            // overlapped every icon over every other and the
            // menu answered for the wrong one (see phoneDock).
            // Identities are namespaced as before -- a recent
            // app apart from its own icon in the dock proper
            // and on the pages -- and carry the icons through
            // a reorder or a resize, which the row animates
            // under the reflow spring; a lifted icon keeps
            // its place, invisible, as on the iPhone.
            HStack(spacing: dock.spacing) {
                ForEach(model.dockPlacements, id: \.dockIdentity) { placement in
                    cell(placement.item, isLifted: placement.isLifted, metrics: iconMetrics, contentScale: contentScale)
                        .id(placement.dockIdentity)
                }

                if dock.showsDivider {
                    Rectangle()
                        .fill(.white.opacity(HomeDesign.padDockDividerOpacity))
                        .padDockResizing { line in
                            line.frame(width: dock.divider.width, height: dock.divider.height)
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }

                ForEach(recents, id: \.dockRecentIdentity) { item in
                    cell(item, isLifted: false, metrics: iconMetrics, contentScale: contentScale, isRecent: true)
                        .id(item.dockRecentIdentity)
                        .transition(.scale(scale: HomeDesign.padDockRecentHiddenScale).combined(with: .opacity))
                }
            }
            .padDockReflowing { row in row }
            .frame(width: dock.platter.width, height: dock.platter.height)
            .position(x: dock.platter.midX, y: dock.platter.midY)
        }
        .frame(width: metrics.size.width, height: metrics.size.height, alignment: .topLeading)
        .modifier(HomeDockBounce(bounces: Double(model.dockBounces), anchor: center))
    }

    // MARK: Icons

    private func cell(_ item: HomeItem, isLifted: Bool, metrics: HomeMetrics, contentScale: Double = 1, isRecent: Bool = false) -> some View {
        HomeIconCell(
            item: item,
            app: app(for: item),
            metrics: metrics,
            showsLabel: false,
            isLifted: isLifted,
            isOnScreen: true,
            darkModeIcon: darkModeIcon,
            zoomNamespace: zoomNamespace,
            isRecent: isRecent,
            contentScale: contentScale,
            isDock: true
        )
    }

    private func app(for item: HomeItem) -> LCAppModel? {
        guard case .app(let key) = item else {
            return nil
        }
        return model.apps[key]
    }
}

private extension HomeItem {
    /// The icon's identity in the dock, namespaced apart from the
    /// bare item id its page or folder cell is identified by, so
    /// no view, context-menu interaction or menu is ever shared
    /// between them. It is put on the cell itself (`.id`)
    /// where it stands in the row, and nowhere inside it.
    var dockIdentity: String {
        "dock:\(id)"
    }

    /// The icon's identity among the iPad dock's recent apps,
    /// apart from its place in the dock proper as well: a recent
    /// app and the app's own icon are the same item twice over.
    var dockRecentIdentity: String {
        "dock-recent:\(id)"
    }
}

private extension HomePlacement {
    /// The placement's identity in the dock: its icon's.
    var dockIdentity: String {
        item.dockIdentity
    }
}

private extension View {
    /// Applies `body`'s modifiers as the iPad's dock resizes, as SpringBoard
    /// resizes its dock: what animates takes 0.3 seconds, easing in and out,
    /// unless a recent app coming or going sets the pace, as SpringBoard's
    /// dock resizes inside that animation.
    func padDockResizing(@ViewBuilder _ body: (PlaceholderContentView<Self>) -> some View) -> some View {
        transaction({ transaction in
            guard let animation = transaction.animation, animation != HomeDesign.padDockRecentsChange else {
                return
            }
            transaction.animation = HomeDesign.padDockResize
        }, body: body)
    }

    /// Applies `body`'s modifiers as icons move to their places in a row of
    /// the iPad's dock, with SpringBoard's spring for icons making room,
    /// unless a recent app coming or going sets the pace.
    func padDockReflowing(@ViewBuilder _ body: (PlaceholderContentView<Self>) -> some View) -> some View {
        transaction({ transaction in
            guard let animation = transaction.animation, animation != HomeDesign.padDockRecentsChange else {
                return
            }
            transaction.animation = HomeDesign.padDockReflow
        }, body: body)
    }
}
