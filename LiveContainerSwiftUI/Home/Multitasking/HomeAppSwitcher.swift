//
//  HomeAppSwitcher.swift
//  LiveContainerSwiftUI
//
//  The app switcher, iOS's: an edge swipe in a full-screen app that
//  pauses well in instead of letting go (the driver's dwell, in
//  HomeNativeZoomMirror) puts every running window up as a card — the
//  one in front on the right, the rest behind it to the left, most
//  recently launched nearest — sliding in from the left over the
//  screen blurred dark, as iOS's cards arrive. Swipe sideways through
//  them, swipe a card up to close its app, tap one to go to it, tap
//  the ground to go back home. The desktop has no door of its own any
//  more: the swipe up there used to be is gone, as it is on iOS, where
//  the switcher is reached from inside an app or not at all.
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
//  The edges, said plainly: the cards do not grow out of the windows
//  they picture or back into them (they slide in whole), the finger
//  that paused must lift before the cards are its to move, every
//  card is the screen's shape whatever shape its window is, so a small or
//  split window's picture stands whole inside its card rather than filling
//  it, the order behind the front window is launch order — nothing here
//  records which window was last used — and there is no long-press menu
//  and no swipe down to dismiss. Inside an app is the one way in, and
//  only a full-screen one: the strips that read the pause live in the
//  zoom cover, so a small or split window has no edge to pause on.
//

import UIKit

/// Puts the app switcher up and takes it down. One at a time, and
/// nothing at all while no window is running.
enum HomeAppSwitcher {
    private static var window: UIWindow?
    private static var controller: HomeAppSwitcherViewController?

    static var isShown: Bool { window != nil }

    /// A card for every running window. The registry is the multitask
    /// dock's own list, the one every icon tap finds its window
    /// through, so the switcher can neither show a window the dock
    /// has lost nor miss one it holds; a window whose app is dead, or
    /// whose view answers to no window at all, gets no card —
    /// bringing a corpse back is the failure `lc_isDead` exists to
    /// stop.
    private static func runningEntries() -> [HomeAppSwitcherViewController.Entry] {
        var seen = Set<String>()
        var entries: [HomeAppSwitcherViewController.Entry] = []
        for app in MultitaskDockManager.shared.apps where seen.insert(app.appUUID).inserted {
            guard let decorated = app.view?._viewDelegate() as? DecoratedAppSceneViewController,
                  !decorated.lc_isDead else { continue }
            entries.append(.init(app: app, decorated: decorated))
        }
        return entries
    }

    /// The cards from the stage as it stands, nobody named in front:
    /// the frontmost window showing stands last, or the last launched
    /// with everything minimized. No door reaches this today — the
    /// desktop swipe up is gone and the edge pause names its window —
    /// but the stage's own answer is kept whole rather than rebuilt
    /// the day a door from the desktop is wanted again.
    static func show() {
        guard window == nil else { return }
        var entries = runningEntries()
        guard !entries.isEmpty else { return }
        // The window in front, as the host stacks them — the frontmost
        // one showing. A full-screen window under the zoom cover is
        // the cover's child and in no host, so what shows here is a
        // small or split window. The rest keep launch order to its
        // left, which read from the front window leftwards is most
        // recently launched first, as iOS lays them.
        let hosted: [UIView] = Array(MultitaskDockManager.shared.windowHostingView.subviews.reversed())
        var front: DecoratedAppSceneViewController? = nil
        for subview in hosted where !subview.isHidden && subview.alpha >= 0.1 {
            guard let decorated = subview._viewDelegate() as? DecoratedAppSceneViewController
            else { continue }
            if entries.contains(where: { $0.decorated === decorated }) {
                front = decorated
                break
            }
        }
        if let front, let index = entries.firstIndex(where: { $0.decorated === front }) {
            let entry = entries.remove(at: index)
            entries.append(entry)
        }
        _ = present(entries: entries, frozenBackdrop: nil, locksInteraction: false)
    }

    /// The cards from inside `front`, whose edge swipe paused. That
    /// window is named, never looked for: it is the zoom cover's
    /// child, in no host, its scene hidden under the picture being
    /// swiped, so the stage cannot see it in front and its scene
    /// cannot be pictured — `picture`, a copy of the cover's own, is
    /// its card's. It stands last and centred, the rest in launch
    /// order to its left. `frozenBackdrop` is the screen as the pause
    /// found it, static under the blur: the cancelled dismissal
    /// springs back and the cover is torn down under these cards,
    /// and a live blur would show both moving. Touches are shielded
    /// until `enableInteraction`, which that teardown's completion
    /// calls — a card tapped over a cover still standing would
    /// bring its window forward into a presentation half gone.
    ///
    /// False, with nothing put up, when the cards are already up,
    /// when `front` has no card to stand in (dead, or lost by the
    /// dock), or when there is no scene to put a window in: the
    /// driver then unlocks and the swipe goes on as a swipe.
    static func show(front: DecoratedAppSceneViewController, picture: UIView?,
                     frozenBackdrop: UIView?) -> Bool {
        guard window == nil else {
            LCNavLog("[LCNav] switcher refused: already up")
            return false
        }
        var entries = runningEntries()
        guard let index = entries.firstIndex(where: { $0.decorated === front }) else {
            LCNavLog("[LCNav] switcher refused: front window has no card (%d running)", entries.count)
            return false
        }
        var entry = entries.remove(at: index)
        entry.injectedPicture = picture
        entries.append(entry)
        let shown = present(entries: entries, frozenBackdrop: frozenBackdrop,
                            locksInteraction: true)
        LCNavLog("[LCNav] switcher hold show: cards=%d shown=%@ shielded=yes",
                 entries.count, shown ? "yes" : "no")
        return shown
    }

    /// The cover under the cards is gone and the stage is as a tap
    /// expects it: the shield comes off. A switcher already down, or
    /// never shielded, makes this nothing.
    static func enableInteraction() {
        controller?.setInteractionLocked(false)
    }

    private static func present(entries: [HomeAppSwitcherViewController.Entry],
                                frozenBackdrop: UIView?, locksInteraction: Bool) -> Bool {
        guard window == nil, !entries.isEmpty,
              let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return false }

        let controller = HomeAppSwitcherViewController(entries: entries,
                                                       frozenBackdrop: frozenBackdrop,
                                                       locksInteraction: locksInteraction)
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
        return true
    }

    /// Takes the switcher down whole — every lent picture given back, every
    /// card already swiped away closed for good — and only then runs what
    /// follows, so a window being brought forward finds the stage exactly
    /// as its own entrance expects it, its genie picture included.
    static func dismiss(animated: Bool, then: (() -> Void)? = nil) {
        guard let window = self.window, let controller = self.controller else {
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
        /// The front window's picture, handed in by the cover that
        /// was swiped: its scene is hidden and its cached picture is
        /// in the cover's hierarchy, so `lc_switcherSnapshotView`
        /// can lend neither. The card's own, never lent — dropped
        /// with the card, no geometry to give back.
        var injectedPicture: UIView? = nil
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
    /// The screen as the pause found it, static under the blur, or
    /// nil from the stage. Opaque and whole from the first frame:
    /// what moves under the cards — a spring-back, a teardown — is
    /// covered by it, not faded over.
    private let frozenBackdrop: UIView?
    /// The blur and the dim over it, kept by name because the
    /// entrance fades these and only these: the view itself stands
    /// at full alpha at once (the frozen picture is the cover), and
    /// the cards slide rather than fade.
    private let backdropView = UIVisualEffectView(effect: nil)
    private let dimView = UIView()
    /// Every touch, swallowed, while a cover is being torn down
    /// under the cards. A shield rather than interaction switched
    /// off: a disabled window hands its touches to whatever stands
    /// under it, which here is a cover mid-spring-back with live
    /// edge strips in it. The finger that paused is not stolen by
    /// it — that touch was routed to its strip long before — it
    /// simply has to lift before the cards answer.
    private let touchShield = UIView()
    private var isInteractionLocked: Bool
    private var metrics: Metrics?
    private var laidOutSize: CGSize = .zero
    /// The card to stand in the middle at the first layout: the front
    /// window, last in the row, with the one behind it peeking in from
    /// the left as on iOS.
    private var openingIndex: Int?

    init(entries: [Entry], frozenBackdrop: UIView?, locksInteraction: Bool) {
        cards = entries.map { entry in HomeAppSwitcherCard(entry) }
        openingIndex = entries.count - 1
        self.frozenBackdrop = frozenBackdrop
        isInteractionLocked = locksInteraction
        super.init(nibName: nil, bundle: nil)
    }

    func setInteractionLocked(_ locked: Bool) {
        isInteractionLocked = locked
        if isViewLoaded { touchShield.isHidden = !locked }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The screen frozen as the pause found it, first and whole,
        // where there is one; then it blurred and darkened, as iOS
        // leaves it behind the cards. The blur takes in whatever
        // stands under it in this window — the frozen picture when
        // there is one, so nothing moving underneath ever shows
        // through it, and the stage itself from the desktop. No
        // effect yet and no dim: the entrance brings both in, the
        // effect animated rather than the effect view's alpha,
        // which is the one way a blur fades without popping.
        if let frozenBackdrop {
            frozenBackdrop.frame = view.bounds
            frozenBackdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            frozenBackdrop.isUserInteractionEnabled = false
            view.addSubview(frozenBackdrop)
        }
        backdropView.frame = view.bounds
        backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        backdropView.isUserInteractionEnabled = false
        view.addSubview(backdropView)
        dimView.frame = view.bounds
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.18)
        dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimView.isUserInteractionEnabled = false
        dimView.alpha = 0
        view.addSubview(dimView)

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
        touchShield.frame = view.bounds
        touchShield.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        touchShield.backgroundColor = .clear
        touchShield.isHidden = !isInteractionLocked
        view.addSubview(touchShield)
        // Whole at once, never faded up: from an edge pause the
        // frozen picture has to cover the spring-back from the
        // first frame, and a view fading in would show it through
        // the whole fade. The blur, the dim and the cards are the
        // entrance.
        view.alpha = 1
    }

    /// In, once the window shows and the row stands where it opens:
    /// the cards slide in from the left to the middle, the front one
    /// landing centred with the one behind it peeking in, as iOS's
    /// arrive whichever edge was swiped — the row is laid out whole
    /// first and only its transform travels, so the scroll, the
    /// snap and every card's place are already the settled ones
    /// underneath the slide. The ground alone fades: the blur's
    /// effect and the dim, over a frozen picture that never moved.
    /// Not the window shrinking into its card — the picture the
    /// finger was holding is springing back under the frozen
    /// backdrop, and a card that pretended to be it would have to
    /// start from geometry the system, not this, owns.
    func appear() {
        view.layoutIfNeeded()
        let blur = UIBlurEffect(style: .systemUltraThinMaterialDark)
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.18) {
                self.backdropView.effect = blur
                self.dimView.alpha = 1
            }
            return
        }
        // 0.85 of the width, not a whole screen: the front card's
        // trailing edge is just in frame as the slide starts, so
        // the row reads as arriving rather than as a blurred screen
        // waiting for something.
        scrollView.transform = CGAffineTransform(translationX: -view.bounds.width * 0.85, y: 0)
        UIView.animate(withDuration: 0.30, delay: 0, options: [.curveEaseOut]) {
            self.backdropView.effect = blur
            self.dimView.alpha = 1
        }
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.88,
                       initialSpringVelocity: 0, options: [.allowUserInteraction]) {
            self.scrollView.transform = .identity
        }
    }

    /// The whole row a touch small, around the screen's middle, on
    /// the way out only. The scroll view rather than each card, so
    /// the row keeps its shape and no card's own swipe transform is
    /// touched; the dismissal begins from the current state, so a
    /// ground tapped with the entrance slide still running is
    /// carried from where the row is, never snapped to identity to
    /// leave from there.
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

    /// The ground is home, both ways the cards can be standing.
    /// From an edge pause the cover was already torn down under
    /// them and the app is home, so taking the cards down is the
    /// desktop and nothing else may be closed. A zoom window still
    /// up behind them — cards raised over a cover by some other
    /// door — is closed through its own zoom once the cards are
    /// gone whole, animated, so the picture shrinks into its icon
    /// in the open rather than under a fading switcher.
    @objc private func groundTapped() {
        let zoomWindow = DecoratedAppSceneViewController.lc_zoomPresentedWindow()
        LCNavLog("[LCNav] switcher ground tapped: zoom window behind=%@",
                 zoomWindow != nil ? "yes, closing it home" : "no, desktop already")
        HomeAppSwitcher.dismiss(animated: true) {
            zoomWindow?.lc_closeFullScreenWithZoom(animated: true, completion: {})
        }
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

        // Handed in first: the front window's scene is hidden under
        // its cover and its cached picture stands in that cover's
        // hierarchy, so asking the window would get nothing (or a
        // genie picture of some earlier screen). An injected picture
        // is this card's own — no `lent`, nothing to give back.
        let handed = entry.injectedPicture
        if let picture = handed ?? decorated.lc_switcherSnapshotView() {
            if handed == nil {
                lent = (picture.layer.transform, picture.layer.position, picture.bounds,
                        picture.layer.anchorPoint, picture.layer.opacity, picture.isHidden,
                        picture.autoresizingMask, picture.isUserInteractionEnabled)
            }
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
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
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
