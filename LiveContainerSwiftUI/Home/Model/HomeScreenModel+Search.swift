//
//  HomeScreenModel+Search.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// How the desktop blurs behind search on iPhone, as Settings >
/// Appearance picks: the whole pages blurred by SwiftUI, as they
/// always were, or one system material standing over the desktop
/// (`HomeSearchMaterialBackdrop`), so no frame of a pull redraws
/// the page blur. Page blur until changed.
enum HomeSearchBackdropStyle: String {
    case pageBlur
    case systemMaterial

    static let settingKey = "LCSearchBackdropStyle"
}

/// Search over the Home Screen, which finds apps by name the way Spotlight does.
extension HomeScreenModel {
    /// The most apps search suggests before anything is typed: two rows of
    /// them after Show More, of six on the widest iPad.
    private static let suggestionCount = 12

    /// Opens search, as tapping "Search" or pulling the Home Screen down do.
    func openSearch() {
        guard !isEditing else {
            return
        }
        searchText = ""
        withAnimation(HomeDesign.modeChange) {
            isSearching = true
        }
    }

    /// How much of search shows, from 0 to 1: all of it while it is open,
    /// otherwise as much as a pull down on the pages has brought in.
    var searchPresence: Double {
        isSearching ? 1 : searchPull
    }

    /// How far search has blurred, dimmed and shrunk the Home Screen behind
    /// it and faded its dock: as far as it has come in on iPhone. On iPad
    /// none, as Spotlight's panel leaves the Home Screen as it is.
    var searchBackdropPresence: Double {
        SharedModel.isPhone ? searchPresence : 0
    }

    /// Follows a pull down on the pages, bringing search in as far as it went.
    func searchPullChanged(_ progress: Double) {
        guard !isEditing, !isSearching, progress != searchPull else {
            return
        }
        searchPull = progress
    }

    /// Ends a pull down on the pages: search opens from where the pull left
    /// it, or goes back away.
    func searchPullEnded(opens: Bool) {
        guard searchPull > 0 else {
            return
        }
        if opens && !isEditing {
            searchText = ""
        }
        withAnimation(HomeDesign.modeChange) {
            if opens && !isEditing {
                isSearching = true
            }
            searchPull = 0
        }
    }

    /// Closes search and forgets what was typed, in the same
    /// animation: cleared after it, the results snapped back
    /// to the suggestions in the first frame of the fade out,
    /// under a search field already empty.
    func closeSearch() {
        withAnimation(HomeDesign.modeChange) {
            isSearching = false
            searchText = ""
        }
    }

    /// The text searched for, without spaces at either end.
    var searchQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The apps search shows. Before anything is typed, the apps opened most
    /// recently. Otherwise the apps whose names contain the text, those whose
    /// names start with it first, then by name.
    var searchResults: [LCAppModel] {
        let query = searchQuery
        guard !query.isEmpty else {
            let opened = apps.values.compactMap { app in
                app.appInfo.lastLaunched.map { (app, $0) }
            }
            return opened
                .sorted { $0.1 > $1.1 }
                .prefix(Self.suggestionCount)
                .map(\.0)
        }
        // Whether a name starts with the query is worked out once an
        // app, not twice a comparison: the comparator re-ran both
        // anchored, diacritic-insensitive searches on every compare,
        // and search's body re-asks for the results on changes that
        // have nothing to do with the text (the keyboard, the panel's
        // height), so typing paid the sort's whole search bill again
        // each time.
        return apps.values
            .filter { $0.displayName.localizedStandardContains(query) }
            .map { app in
                (app: app,
                 isPrefix: app.displayName.range(of: query, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil)
            }
            .sorted { first, second in
                if first.isPrefix != second.isPrefix {
                    return first.isPrefix
                }
                return first.app.displayName.localizedStandardCompare(second.app.displayName) == .orderedAscending
            }
            .map(\.app)
    }

    /// Opens an app found by search, closing search first.
    func openSearchResult(_ app: LCAppModel) {
        closeSearch()
        launch(app)
    }

    /// Opens the best match, as the keyboard's Go key does.
    func openFirstSearchResult() {
        guard !searchQuery.isEmpty, let first = searchResults.first else {
            return
        }
        openSearchResult(first)
    }
}

/// Search's backdrop in the system-material style: one live
/// material over the whole desktop, under search itself, in
/// place of the pages' own SwiftUI blur. The folder backdrop's
/// routine (`HomeFolderBackdrop`): dark in either appearance,
/// the ultra-thin material held at the same share the folder
/// and desktop blurs hold, shown by a paused animator whose
/// fraction is the truth. A pull walks that fraction with the
/// finger, so the blur deepens as search comes in and no page
/// redraws; search opening or closing on its own clock fades
/// the whole material's alpha instead, from whatever share the
/// pull left, on the mode change's own length. At rest the
/// effect is nil, so no backdrop pass stands over the desktop,
/// and the view can simply stand there between searches.
@MainActor
struct HomeSearchMaterialBackdrop: UIViewRepresentable {
    /// How far search has come in, 0 to 1, as
    /// `searchBackdropPresence` reads: the pull's share while
    /// pulling, whole while search stands open.
    let presence: Double

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: nil)
        view.overrideUserInterfaceStyle = .dark
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        context.coordinator.show(presence, on: view,
                                 animated: context.transaction.animation != nil)
    }

    static func dismantleUIView(_ view: UIVisualEffectView, coordinator: Coordinator) {
        coordinator.teardown(view)
    }

    @MainActor
    final class Coordinator {
        /// The share of the material search holds open, the
        /// same held share as the folder and desktop blurs.
        private static let heldFraction: CGFloat = 0.78

        /// The paused animator showing the material at a
        /// fraction, built from a clear effect as the folder
        /// backdrop's is; nil while search is away.
        private var animator: UIViewPropertyAnimator?
        /// The presence last shown, so an opening or closing
        /// fade starts from the share already on screen, and a
        /// repeated update at the same presence changes nothing.
        private var lastPresence: Double = 0
        /// The material fraction standing on the view: the
        /// pull's share of the held fraction, or the whole
        /// held fraction while an opening or closing fade
        /// carries the share in alpha instead. With the alpha
        /// actually on the glass it says what share is showing
        /// this instant, which is where a fade taken over
        /// mid-flight has to start from.
        private var materialFraction: CGFloat = 0

        func show(_ presence: Double, on view: UIVisualEffectView, animated: Bool) {
            let presence = min(max(presence, 0), 1)
            guard presence != lastPresence else { return }
            lastPresence = presence
            if animated, presence == 0, animator == nil {
                // Closing, but the material never stood (the
                // style was picked while search was away):
                // nothing to fade.
                return
            }
            if animated {
                // Opening or closing on search's own clock: the
                // whole material at its held fraction, faded by
                // alpha from the share actually on the glass --
                // the alpha the presentation layer shows, scaled
                // by the fraction standing under it. Starting
                // from the last presence asked for snapped the
                // alpha whole whenever a fade was taken over
                // mid-flight (closing, then reopened: alpha set
                // to nothing, then faded back), and deepened
                // the material under a pull's share in the same
                // write. Over the mode change's length.
                let onGlass = view.layer.presentation()
                    .map { CGFloat($0.opacity) } ?? view.alpha
                view.alpha = onGlass * materialFraction / Self.heldFraction
                ensureAnimator(on: view)
                animator?.fractionComplete = Self.heldFraction
                materialFraction = Self.heldFraction
                UIView.animate(withDuration: 0.3, delay: 0,
                               usingSpringWithDamping: 1, initialSpringVelocity: 0,
                               options: [.beginFromCurrentState]) {
                    view.alpha = CGFloat(presence)
                } completion: { [weak self, weak view] _ in
                    guard let self, let view, lastPresence == 0 else { return }
                    teardown(view)
                }
            } else if presence > 0 {
                // The finger is pulling: the fraction follows it
                // directly, alpha whole. Any fade still running
                // is the closing search's, and the pull takes
                // over from where the material stands.
                view.layer.removeAllAnimations()
                if view.alpha != 1 { view.alpha = 1 }
                ensureAnimator(on: view)
                materialFraction = Self.heldFraction * CGFloat(presence)
                animator?.fractionComplete = materialFraction
            } else {
                teardown(view)
            }
        }

        /// The material gone whole: no effect, no animator, no
        /// backdrop pass left standing over the desktop.
        func teardown(_ view: UIVisualEffectView) {
            animator?.stopAnimation(true)
            animator = nil
            materialFraction = 0
            view.effect = nil
            if view.alpha != 1 { view.alpha = 1 }
        }

        /// The paused animator, built fresh from a clear effect
        /// the way the folder backdrop builds its own: the one
        /// public way to hold a material short of whole.
        private func ensureAnimator(on view: UIVisualEffectView) {
            guard animator == nil else { return }
            view.effect = nil
            let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak view] in
                view?.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            }
            animator.pausesOnCompletion = true
            animator.pauseAnimation()
            self.animator = animator
        }
    }
}
