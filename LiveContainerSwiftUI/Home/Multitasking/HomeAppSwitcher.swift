//
//  HomeAppSwitcher.swift
//  LiveContainerSwiftUI
//
//  The app switcher, iOS's: a swipe up on the Home Screen (HomeSpringboard)
//  puts every running window up as a card — the one in front on the right,
//  the rest behind it to the left, most recently launched nearest — over the
//  desktop blurred dark. Swipe sideways through them, swipe a card up to
//  close its app, tap one to go to it, tap the ground to go back home.
//
//  Pure UIKit in a window of its own, one level over the desktop and never
//  made key: the windows themselves live in the host over the SwiftUI
//  desktop, their guest scenes take touches straight to another process, and
//  a SwiftUI cover would have to fight the one guest cover the zoom owns.
//  A plain window above everything is simply where the finger lands, and
//  taking it down leaves the desktop, the host and every window exactly as
//  they stood — which is also why a tapped card's window is only brought
//  forward once this window is gone whole, through the same
//  `bringMultitaskViewToFront` a dock icon tap takes, zoom, flyer, genie
//  and picture in picture included, rather than a second way back on stage
//  that could drift from it.
//
//  What a card shows is a still picture, never the live guest: a remote
//  scene cannot be scaled into a card without resizing the app itself, and
//  iOS's own switcher shows snapshots for the same reason. On stage the
//  picture is captured fresh; out of sight it is the window's one cached
//  picture, lent (DecoratedAppSceneViewController lc_switcherSnapshotView)
//  and given back untouched, or the app's icon when the window was never
//  pictured.
//
//  The first version's edges, said plainly: the cards do not grow out of
//  the windows they picture or back into them (a fade and a settle), every
//  card is the screen's shape whatever shape its window is, so a small or
//  split window's picture stands whole inside its card rather than filling
//  it, the order behind the front window is launch order — nothing here
//  records which window was last used — and there is no long-press menu,
//  no swipe down to dismiss, and no way in from inside an app: a guest's
//  touches never reach the host, so the Home Screen's swipe up is the one
//  door.
//

import UIKit

/// Puts the app switcher up and takes it down. One at a time, and nothing
/// at all while no window is running: a swipe up on an empty desktop is
/// just a swipe up.
enum HomeAppSwitcher {
    private static var window: UIWindow?
    private static var controller: HomeAppSwitcherViewController?

    static var isShown: Bool { window != nil }

    /// Shows a card for every running window, if there is one. The registry
    /// is the multitask dock's own list, the one every icon tap finds its
    /// window through, so the switcher can neither show a window the dock
    /// has lost nor miss one it holds; a window whose app is dead, or whose
    /// view answers to no window at all, gets no card — bringing a corpse
    /// back is the failure `lc_isDead` exists to stop.
    static func show() {
        guard window == nil else { return }
        let manager = MultitaskDockManager.shared
        var seen = Set<String>()
        var entries: [HomeAppSwitcherViewController.Entry] = []
        for app in manager.apps where seen.insert(app.appUUID).inserted {
            guard let decorated = app.view?._viewDelegate() as? DecoratedAppSceneViewController,
                  !decorated.lc_isDead else { continue }
            entries.append(.init(app: app, decorated: decorated))
        }
        guard !entries.isEmpty else { return }

        // The window in front, as the host stacks them — the frontmost
        // one showing. A full-screen window under the zoom cover is the
        // cover's child and in no host, but the desktop cannot be swiped
        // under a cover either, so what shows here is a small or split
        // window; with everything minimized there is no front, and the
        // last launched stands where iOS puts the current app. The rest
        // keep launch order to its left, which read from the front window
        // leftwards is most recently launched first, as iOS lays them.
        let front = manager.windowHostingView.subviews.reversed().lazy
            .filter { !$0.isHidden && $0.alpha >= 0.1 }
            .compactMap { $0._viewDelegate() as? DecoratedAppSceneViewController }
            .first { decorated in entries.contains { $0.decorated === decorated } }
        if let front, let index = entries.firstIndex(where: { $0.decorated === front }) {
            entries.append(entries.remove(at: index))
        }

        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return }

        let controller = HomeAppSwitcherViewController(entries: entries)
        let window = UIWindow(windowScene: scene)
        // One level over the desktop, the window host and the quick bar,
        // and under nothing the person is meant to reach; never key, so
        // the desktop keeps the keyboard, the status bar and its own
        // first responder, and this window only ever takes the touches
        // that land on it.
        window.windowLevel = UIWindow.Level(rawValue: UIWindow.Level.normal.rawValue + 1)
        window.backgroundColor = .clear
        window.rootViewController = controller
        self.controller = controller
        self.window = window
        window.isHidden = false
        controller.appear()
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    /// Takes the switcher down whole — every lent picture given back, every
    /// card already swiped away closed for good — and only then runs what
    /// follows, so a window being brought forward finds the stage exactly
    /// as its own entrance expects it, its genie picture included.
    static func dismiss(animated: Bool, then: (() -> Void)? = nil) {
        guard let window, let controller else {
            then?()
            return
        }
        self.window = nil
        self.controller = nil
        // Nothing lands on it while it fades: a card tapped mid-fade
        // would bring its window forward with the pictures still lent,
        // and the teardown a beat later would put the card's geometry
        // back on a genie already in flight.
        window.isUserInteractionEnabled = false
        let teardown = {
            controller.tearDown()
            window.isHidden = true
            window.rootViewController = nil
            then?()
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseIn, .beginFromCurrentState]) {
                controller.view.alpha = 0
                controller.settleTransform(0.97)
            } completion: { _ in
                teardown()
            }
        } else if animated {
            UIView.animate(withDuration: 0.18, animations: { controller.view.alpha = 0 }) { _ in
                teardown()
            }
        } else {
            teardown()
        }
    }
}

/// The switcher itself: the desktop blurred dark, and the cards in a row
/// that snaps one to the middle, as iOS's does.
private final class HomeAppSwitcherViewController: UIViewController, UIScrollViewDelegate,
    UIGestureRecognizerDelegate {
    struct Entry {
        let app: DockAppModel
        let decorated: DecoratedAppSceneViewController
    }

    /// Where the cards stand on this screen: one shape for all of them,
    /// the screen's own at 0.78 of its width, shortened whole rather than
    /// squashed when the height will not hold it (a phone on its side).
    private struct Metrics {
        var pictureSize: CGSize
        var cardHeight: CGFloat
        var top: CGFloat
        var step: CGFloat
        var inset: CGFloat
    }

    private static let spacing: CGFloat = 18

    private var cards: [HomeAppSwitcherCard]
    /// Cards swiped away and still flying: out of the row already, their
    /// apps closed when they land, or at once if the switcher goes first.
    private var departing: [HomeAppSwitcherCard] = []
    private let scrollView = UIScrollView()
    private var metrics: Metrics?
    private var laidOutSize: CGSize = .zero
    /// The card to stand in the middle at the first layout: the front
    /// window, last in the row, with the one behind it peeking in from
    /// the left as on iOS.
    private var openingIndex: Int?

    init(entries: [Entry]) {
        cards = entries.map(HomeAppSwitcherCard.init)
        openingIndex = entries.count - 1
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The desktop, blurred and darkened, as iOS leaves it behind the
        // cards. The blur is of whatever stands under this window, the
        // windows on stage included; where it takes nothing in, the dark
        // material and the dim over it still read as the switcher.
        let backdrop = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
        backdrop.frame = view.bounds
        backdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(backdrop)
        let dim = UIView(frame: view.bounds)
        dim.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        dim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dim.isUserInteractionEnabled = false
        view.addSubview(dim)

        scrollView.frame = view.bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        // Fast, with the stop chosen by hand below: paging would stop a
        // screen at a time, and a card is 0.78 of one.
        scrollView.decelerationRate = .fast
        scrollView.contentInsetAdjustmentBehavior = .never
        view.addSubview(scrollView)

        // A tap on the ground goes home. On the scroll view, which is the
        // whole ground, and only for touches that land on it itself: a
        // card's own tap is the card's.
        let ground = UITapGestureRecognizer(target: self, action: #selector(groundTapped))
        ground.delegate = self
        scrollView.addGestureRecognizer(ground)

        for card in cards {
            card.onTap = { [weak self] card in self?.open(card) }
            card.onSwipeAway = { [weak self] card in self?.swipeAway(card) }
            // A card's swipe up is read before the row's scroll: the pan
            // only begins for a mostly vertical finger (the card's own
            // gate), so a sideways one fails it at once and the row moves,
            // and a vertical one is never arbitrated away by the scroll
            // view having begun first.
            scrollView.panGestureRecognizer.require(toFail: card.swipeGesture)
            scrollView.addSubview(card)
        }
        view.alpha = 0
    }

    /// In, once the window shows and the row stands where it opens: the
    /// ground fades up and the cards settle from a touch small. Not the
    /// windows shrinking into their cards — that is a later version's,
    /// and a picture that pretended badly would read worse than this.
    func appear() {
        view.layoutIfNeeded()
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.18) { self.view.alpha = 1 }
            return
        }
        settleTransform(0.94)
        UIView.animate(withDuration: 0.34, delay: 0, usingSpringWithDamping: 0.86,
                       initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            self.view.alpha = 1
            self.settleTransform(1)
        }
    }

    /// The whole row a touch small or whole, around the screen's middle.
    /// The scroll view rather than each card, so the row keeps its shape
    /// and no card's own swipe transform is touched.
    func settleTransform(_ scale: CGFloat) {
        scrollView.transform = scale == 1 ? .identity : CGAffineTransform(scaleX: scale, y: scale)
    }

    /// Everything lent given back and everything swiped away closed, so
    /// no picture, card or half-closed app outlives the window.
    func tearDown() {
        for card in departing {
            card.releasePicture()
            card.decorated.closeWindow()
        }
        departing = []
        for card in cards {
            card.releasePicture()
        }
        cards = []
    }

    // MARK: Layout

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        // Only a screen that changed shape lays the row out again — a
        // rotation, a window resized. A layout landing mid-animation or
        // mid-swipe must not put the cards back where they were.
        guard view.bounds.size != laidOutSize, view.bounds.width > 0, view.bounds.height > 0 else { return }
        let centered = openingIndex ?? centeredIndex()
        openingIndex = nil
        laidOutSize = view.bounds.size
        metrics = makeMetrics()
        positionCards()
        if let centered, !cards.isEmpty {
            scrollView.contentOffset.x = offset(for: min(max(centered, 0), cards.count - 1))
        }
    }

    private func makeMetrics() -> Metrics {
        let size = view.bounds.size
        let safe = view.safeAreaInsets
        let header = HomeAppSwitcherCard.headerHeight + HomeAppSwitcherCard.headerGap
        // Room over and under the card for the ground to be tapped, and
        // for a card swiped up to have somewhere to go.
        let available = max(size.height - safe.top - safe.bottom - header - 56, 120)
        let aspect = size.width / size.height
        let width = min((size.width * 0.78).rounded(), available * aspect)
        let picture = CGSize(width: width, height: (width / aspect).rounded())
        let cardHeight = header + picture.height
        return Metrics(pictureSize: picture, cardHeight: cardHeight,
                       top: max(safe.top + 8, (size.height - cardHeight) / 2),
                       step: picture.width + Self.spacing,
                       inset: (size.width - picture.width) / 2)
    }

    /// The cards in their row and the row's extent, with an inset at each
    /// end so the first and the last can stand in the middle too.
    private func positionCards() {
        guard let metrics else { return }
        for (index, card) in cards.enumerated() {
            card.frame = CGRect(x: CGFloat(index) * metrics.step, y: metrics.top,
                                width: metrics.pictureSize.width, height: metrics.cardHeight)
        }
        scrollView.contentInset = UIEdgeInsets(top: 0, left: metrics.inset, bottom: 0, right: metrics.inset)
        scrollView.contentSize = CGSize(
            width: cards.isEmpty ? 0 : CGFloat(cards.count) * metrics.step - Self.spacing,
            height: view.bounds.height)
    }

    private func offset(for index: Int) -> CGFloat {
        guard let metrics else { return 0 }
        return CGFloat(index) * metrics.step - metrics.inset
    }

    private func centeredIndex() -> Int? {
        guard let metrics, metrics.step > 0, !cards.isEmpty else { return nil }
        let raw = (scrollView.contentOffset.x + metrics.inset) / metrics.step
        return min(max(Int(raw.rounded()), 0), cards.count - 1)
    }

    /// The row stops with a card in the middle, whichever the flick was
    /// headed for.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let metrics, metrics.step > 0, !cards.isEmpty else { return }
        let raw = (targetContentOffset.pointee.x + metrics.inset) / metrics.step
        let index = min(max(Int(raw.rounded()), 0), cards.count - 1)
        targetContentOffset.pointee.x = offset(for: index)
    }

    // MARK: What a finger does

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The ground tap alone asks: only a touch on the scroll view
        // itself, never one a card stands under.
        touch.view === scrollView
    }

    @objc private func groundTapped() {
        HomeAppSwitcher.dismiss(animated: true)
    }

    /// To the card's app: this window down whole first, unanimated — an
    /// entrance played under a fading switcher is an entrance half seen,
    /// and the genie back out of an icon needs its picture returned
    /// before it starts — then the one way back on stage every other tap
    /// takes. No icon rect goes with it: the card is not the icon, and a
    /// window grown out of a card's rectangle by a transition built for
    /// icons lands wrong; a small window keeps the icon rect it was last
    /// handed, a full-screen one its desktop icon by name, or the middle
    /// of the screen. An app that died while its card stood brings
    /// nothing back and launches nothing fresh: the desktop is simply
    /// there, its icon the way in, as after any dead window's tap here.
    private func open(_ card: HomeAppSwitcherCard) {
        let uuid = card.app.appUUID
        HomeAppSwitcher.dismiss(animated: false) {
            _ = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: uuid, from: nil)
        }
    }

    /// A card swiped up: out of the row at once, the rest sliding over as
    /// it flies, and its app closed — the red dot's own close, split
    /// partner promoted, zoom taken down, dock entry dropped by the exit
    /// report — when the card has gone, so a guest terminating under its
    /// own picture cannot blank the card mid-flight. The last card gone
    /// is the switcher gone, as on iOS.
    private func swipeAway(_ card: HomeAppSwitcherCard) {
        guard let index = cards.firstIndex(where: { $0 === card }) else { return }
        cards.remove(at: index)
        departing.append(card)
        card.isUserInteractionEnabled = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        // From where the finger left it, up off the screen: the swipe's
        // transform carried on, never reset, so the card does not jump
        // back to its place to leave from it. Read off the centre and
        // the bounds, which stand where the row put them — the frame of
        // a transformed view is nobody's promise.
        let flown = CGAffineTransform(translationX: 0,
                                      y: -(card.center.y + card.bounds.height / 2 + 48))
        UIView.animate(withDuration: reduceMotion ? 0.18 : 0.28, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState]) {
            if !reduceMotion { card.transform = flown }
            card.alpha = 0
            self.positionCards()
            // The card behind slides into the middle on its own when one
            // stands there; only a row whose last card went has to be
            // brought back to the one now last.
            if let metrics = self.metrics, !self.cards.isEmpty {
                let last = self.offset(for: self.cards.count - 1)
                let first = -metrics.inset
                self.scrollView.contentOffset.x = min(max(self.scrollView.contentOffset.x, first), last)
            }
        } completion: { [weak self] _ in
            guard let self, let gone = self.departing.firstIndex(where: { $0 === card }) else { return }
            self.departing.remove(at: gone)
            card.releasePicture()
            card.removeFromSuperview()
            card.decorated.closeWindow()
            if self.cards.isEmpty {
                HomeAppSwitcher.dismiss(animated: true)
            }
        }
    }
}

/// One running window as a card: its icon and name over its picture, the
/// picture rounded and shadowed as iOS rounds it.
private final class HomeAppSwitcherCard: UIView, UIGestureRecognizerDelegate {
    static let headerHeight: CGFloat = 34
    static let headerGap: CGFloat = 12

    let app: DockAppModel
    let decorated: DecoratedAppSceneViewController
    var onTap: ((HomeAppSwitcherCard) -> Void)?
    var onSwipeAway: ((HomeAppSwitcherCard) -> Void)?
    /// The swipe up, which the row's scroll is told to wait for.
    let swipeGesture = UIPanGestureRecognizer()

    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let shadowView = UIView()
    private let pictureView = UIView()
    /// What stands in the picture's place when the window was never
    /// pictured: the app's icon, large, in the middle of the card.
    private let standingIcon = UIImageView()
    private var picture: UIView?
    /// The lent picture as it was lent, to give it back that way.
    private var lent: (transform: CATransform3D, position: CGPoint, bounds: CGRect, anchor: CGPoint,
                       opacity: Float, hidden: Bool, autoresizing: UIView.AutoresizingMask, interactive: Bool)?

    init(_ entry: HomeAppSwitcherViewController.Entry) {
        app = entry.app
        decorated = entry.decorated
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = app.appName
        accessibilityTraits = .button

        // The icon already drawn for the Home Screen, never one drawn
        // here: the switcher opens under a finger, and a disk search or
        // a draw per card is a hitch before the first frame. None to
        // hand leaves the tile the name stands beside.
        let icon = MultitaskDockManager.shared.cachedIconImage(forAppUUID: app.appUUID, appName: app.appName)
            ?? app.appInfo?.cachedHomeScreenIconIsDarkIcon(LCAppearance.isDarkIcon)
        iconView.image = icon
        iconView.backgroundColor = icon == nil ? UIColor.white.withAlphaComponent(0.22) : .clear
        iconView.contentMode = .scaleAspectFill
        iconView.layer.cornerRadius = 8
        iconView.layer.cornerCurve = .continuous
        iconView.clipsToBounds = true

        nameLabel.text = app.appName
        nameLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.layer.shadowColor = UIColor.black.cgColor
        nameLabel.layer.shadowOpacity = 0.35
        nameLabel.layer.shadowRadius = 6
        nameLabel.layer.shadowOffset = CGSize(width: 0, height: 1)

        shadowView.backgroundColor = .black
        shadowView.layer.shadowColor = UIColor.black.cgColor
        shadowView.layer.shadowOpacity = 0.38
        shadowView.layer.shadowRadius = 24
        shadowView.layer.shadowOffset = CGSize(width: 0, height: 10)

        // Dark under the picture: a small or split window's picture
        // stands whole inside a screen-shaped card, and the ground
        // around it should read as the card's, not as a missing app.
        pictureView.backgroundColor = UIColor(white: 0.13, alpha: 1)
        pictureView.clipsToBounds = true

        standingIcon.image = icon
        standingIcon.backgroundColor = icon == nil ? UIColor.white.withAlphaComponent(0.22) : .clear
        standingIcon.contentMode = .scaleAspectFill
        standingIcon.layer.cornerCurve = .continuous
        standingIcon.clipsToBounds = true

        for subview in [shadowView, pictureView, iconView, nameLabel] {
            subview.isUserInteractionEnabled = false
            addSubview(subview)
        }
        standingIcon.isUserInteractionEnabled = false
        pictureView.addSubview(standingIcon)

        if let picture = decorated.lc_switcherSnapshotView() {
            lent = (picture.layer.transform, picture.layer.position, picture.bounds,
                    picture.layer.anchorPoint, picture.layer.opacity, picture.isHidden,
                    picture.autoresizingMask, picture.isUserInteractionEnabled)
            // Whole and showing, whatever trip left it as it stands: the
            // genie's picture lands in its icon at no opacity under a
            // perspective transform, the zoom's under its cover's size.
            // Only the transform is ever the card's to change, never the
            // bounds — the genie reads the picture's natural size off
            // them on the way back out, and its own snapshot stands at a
            // fixed frame inside.
            picture.layer.removeAllAnimations()
            picture.layer.transform = CATransform3DIdentity
            picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            picture.alpha = 1
            picture.isHidden = false
            picture.autoresizingMask = []
            picture.isUserInteractionEnabled = false
            pictureView.addSubview(picture)
            self.picture = picture
            standingIcon.isHidden = true
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        swipeGesture.addTarget(self, action: #selector(swiped(_:)))
        swipeGesture.delegate = self
        addGestureRecognizer(swipeGesture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The picture back exactly as it was lent, in no hierarchy: the
    /// zoom's install sets its frame afresh, but the genie's trip reads
    /// its bounds and stands its model where the last trip landed, and
    /// neither should find the card's geometry on it. A picture captured
    /// fresh for the card is simply dropped with it.
    func releasePicture() {
        guard let picture else { return }
        self.picture = nil
        picture.removeFromSuperview()
        guard let lent else { return }
        self.lent = nil
        picture.bounds = lent.bounds
        picture.layer.anchorPoint = lent.anchor
        picture.layer.position = lent.position
        picture.layer.transform = lent.transform
        picture.layer.opacity = lent.opacity
        picture.isHidden = lent.hidden
        picture.autoresizingMask = lent.autoresizing
        picture.isUserInteractionEnabled = lent.interactive
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let icon = Self.headerHeight - 2
        iconView.frame = CGRect(x: 2, y: (Self.headerHeight - icon) / 2, width: icon, height: icon)
        nameLabel.frame = CGRect(x: iconView.frame.maxX + 9, y: 0,
                                 width: max(bounds.width - iconView.frame.maxX - 11, 0),
                                 height: Self.headerHeight)
        let picture = CGRect(x: 0, y: Self.headerHeight + Self.headerGap, width: bounds.width,
                             height: max(bounds.height - Self.headerHeight - Self.headerGap, 0))
        // The screen's own corners at the card's scale, near enough: a
        // card 0.78 of a phone screen rounds as the screen does shrunk.
        let radius = min(max(picture.width * 0.11, 18), 44)
        shadowView.frame = picture
        shadowView.layer.cornerRadius = radius
        shadowView.layer.cornerCurve = .continuous
        shadowView.layer.shadowPath = UIBezierPath(roundedRect: shadowView.bounds,
                                                   cornerRadius: radius).cgPath
        pictureView.frame = picture
        pictureView.layer.cornerRadius = radius
        pictureView.layer.cornerCurve = .continuous

        let standing = min(picture.width * 0.26, 96)
        standingIcon.frame = CGRect(x: (picture.width - standing) / 2, y: (picture.height - standing) / 2,
                                    width: standing, height: standing)
        standingIcon.layer.cornerRadius = standing * 0.225

        // The picture whole inside the card, by transform alone: a
        // full-screen window's is the card's shape and fills it, a small
        // or split one's stands at its own, never cropped to pretend it
        // was full screen and never resized at the bounds.
        if let view = self.picture, picture.width > 0, picture.height > 0,
           view.bounds.width > 0, view.bounds.height > 0 {
            let scale = min(picture.width / view.bounds.width, picture.height / view.bounds.height)
            view.transform = CGAffineTransform(scaleX: scale, y: scale)
            view.center = CGPoint(x: picture.width / 2, y: picture.height / 2)
        }
    }

    // MARK: What a finger does to a card

    /// Only a mostly vertical finger is the card's; a sideways one is
    /// the row's, and failing here is what lets the scroll begin.
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === swipeGesture else { return true }
        let velocity = swipeGesture.velocity(in: self)
        let translation = swipeGesture.translation(in: self)
        let motion = abs(translation.x) + abs(translation.y) > 1 ? translation : velocity
        return abs(motion.y) > abs(motion.x)
    }

    @objc private func tapped() {
        onTap?(self)
    }

    /// Up with the finger, down only against a rubber band, as iOS's
    /// cards move; let go far enough up, or flicked, and the app closes,
    /// let go anywhere else and the card springs back to its place.
    @objc private func swiped(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        switch gesture.state {
        case .changed:
            let y = translation.y < 0 ? translation.y : min(translation.y * 0.28, 56)
            transform = CGAffineTransform(translationX: 0, y: y)
            alpha = translation.y < 0 ? max(1 + translation.y / 620, 0.45) : 1
        case .ended:
            let velocity = gesture.velocity(in: self).y
            if translation.y < -110 || (velocity < -800 && translation.y < -24) {
                onSwipeAway?(self)
            } else {
                settle()
            }
        case .cancelled, .failed:
            settle()
        default:
            break
        }
    }

    private func settle() {
        if UIAccessibility.isReduceMotionEnabled {
            transform = .identity
            alpha = 1
            return
        }
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.82,
                       initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.transform = .identity
            self.alpha = 1
        }
    }
}
