//
//  HomeScreenModel+Pages.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Moving between pages: the page dots that show while the pages move, the
/// pages whose icons are built, and scrubbing along the dots.
extension HomeScreenModel {
    // MARK: Turning pages

    /// Shows another page. The icons of every page the scroll passes on the
    /// way are built first, so none vanish while the pages fly by.
    func showPage(_ newPage: Int, animation: Animation? = HomeDesign.reflow) {
        includeInBuiltPages(page ?? 0, newPage)
        withAnimation(animation) {
            page = newPage
        }
    }

    /// Notes a new page from the paging scroll view, building the icons of
    /// the page it left and the page it reached until the pages stop.
    func pageChanged(from oldPage: Int?, to newPage: Int?) {
        includeInBuiltPages(oldPage ?? 0, newPage ?? 0)
    }

    /// Keeps the page showing within the pages there are, after pages went
    /// away: the last page shows instead of one that is gone.
    func clampPage() {
        let lastPage = max(pageCount - 1, 0)
        if let current = page, current > lastPage {
            withAnimation(HomeDesign.reflow) {
                page = lastPage
            }
        }
    }

    /// Widens the built pages to cover `pages` and their neighbors.
    private func includeInBuiltPages(_ pages: Int...) {
        let lower = min(builtPages.lowerBound, (pages.min() ?? 0) - 1)
        let upper = max(builtPages.upperBound, (pages.max() ?? 0) + 1)
        if lower != builtPages.lowerBound || upper != builtPages.upperBound {
            builtPages = lower...upper
        }
    }

    /// Whether an icon, by its item id, stands on the page
    /// showing — the cross-page close's one question (see
    /// `HomeCrossPageClose`). The dock and its recents count:
    /// they show on every page. A closed large folder's direct
    /// icon answers by its tile's page, as a plain icon does --
    /// it is a real zoom source on that page now, so a close
    /// from another page takes the upper-third shrink (and a
    /// small window's genie the same landing, through the
    /// bridge) instead of the system flying it into a tile
    /// nobody can see. Nil for the open folder's icons (the
    /// panel is the folder's business, not a page's), a
    /// cluster's or a 1x1 folder's, an id no page holds, or
    /// text that names no item: only a plain false — on another
    /// page, whole — takes a close away from the system zoom.
    func iconIsOnShowingPage(_ id: String) -> Bool? {
        guard let item = HomeItem(id: id) else { return nil }
        if layout.dock.contains(item) || dockRecents.contains(item) {
            return true
        }
        if case .folder(let folderID, let index)? = layout.slot(of: item) {
            guard folderID != openFolderID,
                  let direct = directTileIcon(folderID: folderID, index: index) else {
                return nil
            }
            return direct.page == (page ?? 0)
        }
        guard let holding = layout.pages.firstIndex(where: { $0.contains(item) })
        else { return nil }
        return holding == (page ?? 0)
    }

    /// An icon's real frame on the glass, by its item id, for
    /// the switcher's still to fade that icon back into its
    /// place under the blur. Only a place that can be sworn
    /// to: the page showing or the dock, through the same
    /// `iconFrame(of:)` an opening zooms out of. A closed
    /// large folder's direct icon on the page showing is one
    /// of those places now -- the system hid it under its
    /// cover, so the still has its hole in the tile to fade
    /// it back into. Nil across pages, for the open folder's
    /// icons (the still may hold no folder panel to put one
    /// in), a cluster's or a 1x1 folder's, in the dock's
    /// recents, or for an id no item answers to, and nil
    /// means no icon is stood anywhere rather than one
    /// guessed at.
    func desktopIconFrame(_ id: String) -> CGRect? {
        guard let item = HomeItem(id: id) else { return nil }
        if case .folder(let folderID, let index)? = layout.slot(of: item) {
            guard folderID != openFolderID,
                  let direct = directTileIcon(folderID: folderID, index: index),
                  direct.page == (page ?? 0) else {
                return nil
            }
            return direct.frame
        }
        return iconFrame(of: item)
    }

    // MARK: Page dots

    /// Shows the page dots while the pages move, and "Search" again shortly
    /// after they stop, unless a finger is still scrubbing along them. iOS 18
    /// and later report the scrolling directly.
    func scrollPhaseChanged(isScrolling: Bool) {
        guard pageCount > 1, isScrolling || !isScrubbingPages else {
            return
        }
        if isScrolling {
            pageDotsTask?.cancel()
            if !showsPageDots {
                withAnimation(HomeDesign.modeChange) {
                    showsPageDots = true
                }
            }
        } else {
            hidePageDotsSoon()
        }
    }

    /// Shows the page dots for a moment after the page changes. iOS 17 can't
    /// report scrolling, so it shows them only once a new page has settled.
    func pageDidChange() {
        scrollPhaseChanged(isScrolling: true)
        scrollPhaseChanged(isScrolling: false)
    }

    /// Hides the dots once the pages have been still for a moment, and lets
    /// go of the pages the scroll passed. Waiting covers a jump of several
    /// pages too, which iOS 17 reports as soon as it starts.
    private func hidePageDotsSoon() {
        pageDotsTask?.cancel()
        pageDotsTask = Task { [weak self] in
            try? await Task.sleep(for: HomeDesign.pageDotsLinger)
            guard !Task.isCancelled, let self else {
                return
            }
            withAnimation(HomeDesign.modeChange) {
                self.showsPageDots = false
            }
            // Let go of the pages the scroll passed, as this wait was
            // always meant to: `builtPages` only ever widened, so once
            // every page had been visited every icon on every page
            // stayed built for the session, and each later state
            // change -- a drag crossing a cell, a dot, search's pull
            // -- re-evaluated all of them. The page showing and its
            // neighbours stay, so nothing on or beside the glass
            // unmounts; a drag in hand keeps what it stands on.
            if drag == nil, !isScrubbingPages {
                let current = page ?? 0
                let resting = (current - 1)...(current + 1)
                if builtPages != resting {
                    builtPages = resting
                }
            }
        }
    }

    // MARK: Scrubbing

    /// Follows a finger dragged along the row above the dock: the dots show,
    /// and the page under the finger, counting the dots from the middle of
    /// the row, comes up.
    func scrubPages(atX x: Double) {
        guard pageCount > 1, let metrics else {
            return
        }
        isScrubbingPages = true
        pageDotsTask?.cancel()
        if !showsPageDots {
            withAnimation(HomeDesign.modeChange) {
                showsPageDots = true
            }
        }
        let step = HomeDesign.pageScrubStep
        let firstDot = metrics.pillCenter.x - Double(pageCount - 1) / 2 * step
        let target = min(max(Int(((x - firstDot) / step).rounded()), 0), pageCount - 1)
        if target != (page ?? 0) {
            showPage(target)
        }
    }

    /// Ends scrubbing: the dots go away shortly, as after a swipe.
    func scrubEnded() {
        isScrubbingPages = false
        scrollPhaseChanged(isScrolling: false)
    }
}
