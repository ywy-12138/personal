//
//  HomeAddOnPageView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// An AddOn's whole page in the cover its icon opens, the way
/// its settings page stands in Settings (`LCAddOnSettingsPage`):
/// the builder is called once, when this view is made, and the
/// controller it returns is the page for as long as the cover
/// -- or, on a phone, the kept screen holding this view --
/// stands. A page that no longer answers (its AddOn switched
/// off under a cover already standing, a builder that was
/// never there) stands a plain named screen instead of
/// crashing the desktop that opened it.
struct HomeAddOnPageView: View {
    /// The registered page's id.
    let pageID: String

    var body: some View {
        HomeAddOnPageRepresentable(pageID: pageID)
            // Whole, edge to edge, as the kept screen stands in
            // its cover: a representable laid out inside the
            // safe area would leave the page's own bar under
            // the status bar with no inset of its own to fold
            // into. Full size, the page answers the cover's
            // insets exactly as a built-in screen does.
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .ignoresSafeArea()
    }
}

private struct HomeAddOnPageRepresentable: UIViewControllerRepresentable {
    let pageID: String

    func makeUIViewController(context: Context) -> UIViewController {
        guard let page = LCAddOnPages.page(id: pageID),
              let built = page.pageViewController() else {
            LCNavLog("[LCNav] add-on page %@ opened with no builder standing", pageID)
            return HomeAddOnMissingPageViewController(
                title: LCAddOnPages.title(id: pageID))
        }
        return HomeAddOnPageContainerViewController(page: built)
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {}
}

/// The page's own controller held whole, edge to edge, so
/// appearance, safe area and rotation answers are the page's
/// and not the cover's. Rotation needs no host policy beyond
/// this: the host's Info.plist already allows landscape and
/// nothing in the host narrows it (no app-delegate mask, no
/// root lock -- a maximized guest already turns the host
/// window landscape through a geometry request), so a page
/// whose controller allows landscape, or asks the scene for
/// it, turns with the device or the ask, and one that locks
/// itself to portrait is heard here.
private final class HomeAddOnPageContainerViewController: UIViewController {
    private let page: UIViewController

    init(page: UIViewController) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        addChild(page)
        page.view.frame = view.bounds
        page.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page.view)
        page.didMove(toParent: self)
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        page.supportedInterfaceOrientations
    }

    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        page.preferredInterfaceOrientationForPresentation
    }

    override var shouldAutorotate: Bool {
        page.shouldAutorotate
    }
}

/// What stands where a page's builder does not: the page's
/// name on the system ground, so the way home -- the same
/// edges every screen over the desktop closes with -- is
/// still the way out.
private final class HomeAddOnMissingPageViewController: UIViewController {
    private let pageTitle: String

    init(title: String) {
        pageTitle = title
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let label = UILabel()
        label.text = pageTitle
        label.font = .preferredFont(forTextStyle: .headline)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            label.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor, constant: 24),
            label.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -24),
        ])
    }
}
