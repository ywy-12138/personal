//
//  HomeAppSwitcher.swift
//  LiveContainerSwiftUI
//
//  The app switcher, iOS's, reached by one gesture and one edge
//  only: swipe in from the LEFT edge and pause well in instead of
//  letting go — inside a full-screen app (the driver's dwell, in
//  HomeNativeZoomMirror; at level 2+ the left edge stays the
//  guest's own back, so there is no door there) or on the desktop
//  itself (`HomeAppSwitcherDesktopEdge` below). The right edge
//  never opens it: in an app it only ever goes home. Every running
//  window stands as a card in iOS's overlapping stack — newest in
//  front, the rest peeking out behind it to the left — over the
//  screen blurred dark. Drag sideways through them, swipe a card
//  up to close its app, tap one to go to it, tap the ground to go
//  back home. Settings/Sources get no card and no door, and iPad
//  is untouched (the desktop door is phone-only; the in-app one
//  is whatever the strips already claimed).
//
//  The stack's mathematics are crafterm/swiftui-app-switcher's
//  (MIT), re-fitted to a 402-point phone: an exponential curve
//  per card, 50 points of drag per card cycled, older cards a
//  touch smaller behind. Around it, what that demo does not have:
//  rubber-banded ends, a spring snap on release, and only the
//  centred card's title showing. Cards are 0.70 of the screen's
//  width at the screen's own shape — iOS's size, after a first
//  version at 0.78 side by side read too big on device.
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
//  The entrance, said plainly: from inside an app the front card
//  shrinks from the geometry the cover reported at the pause
//  (its model transform converted to the window — if the system
//  was holding that swipe in the presentation layer alone, that
//  reads as the full screen, and the card shrinks from full
//  screen instead; either way there can be a one-frame jump
//  between the picture under the finger and the card, because
//  the system, not this, owns the picture's real geometry),
//  the cards behind slide in from the left, and the blur fades
//  in over the frozen screen. From the desktop there is no
//  current full screen, so the front card grows in from just
//  left of centre and the rest arrive from the left. The finger
//  that paused must lift before the cards are its to move, every
//  card is the screen's shape whatever shape its window is, so a
//  small or split window's picture stands whole inside its card
//  rather than filling it, the order behind the front window is
//  launch order — nothing here records which window was last
//  used — and there is no long-press menu and no swipe down to
//  dismiss. A card tapped does not grow back into its window
//  from the card; the ordinary entrance plays, as before.

import SwiftUI
import UIKit

/// Puts the app switcher up and takes it down. One at a time, and
/// nothing at all while no window is running.
enum HomeAppSwitcher {
    private static var window: UIWindow?
    private static var controller: HomeAppSwitcherViewController?

    static var isShown: Bool { window != nil }

    /// Whether a card could stand at all — the desktop edge asks
    /// before it claims a touch, so a desktop with nothing running
    /// keeps its left edge for paging whole.
    static var hasRunningCards: Bool { !runningEntries().isEmpty }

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

    /// The cards from the desktop, nobody named in front: the
    /// frontmost window showing stands last in the entries (in
    /// front of the stack), or the last launched with everything
    /// minimized. No frozen backdrop and no shield — nothing is
    /// being torn down under the cards, and the blur takes the
    /// desktop itself. False with nothing put up when the cards
    /// are already up or nothing is running.
    @discardableResult
    static func show() -> Bool {
        guard window == nil else { return false }
        var entries = runningEntries()
        guard !entries.isEmpty else { return false }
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
        let shown = present(entries: entries, frozenBackdrop: nil,
                            locksInteraction: false, sourceRect: nil)
        LCNavLog("[LCNav] switcher desktop show: cards=%d shown=%@",
                 entries.count, shown ? "yes" : "no")
        return shown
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
                     frozenBackdrop: UIView?, sourceRect: CGRect? = nil) -> Bool {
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
                            locksInteraction: true, sourceRect: sourceRect)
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
                                frozenBackdrop: UIView?, locksInteraction: Bool,
                                sourceRect: CGRect?) -> Bool {
        guard window == nil, !entries.isEmpty,
              let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
            ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        else { return false }

        let controller = HomeAppSwitcherViewController(entries: entries,
                                                       frozenBackdrop: frozenBackdrop,
                                                       locksInteraction: locksInteraction,
                                                       sourceRect: sourceRect)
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

/// The switcher itself: the screen blurred dark, and the cards in
/// iOS's overlapping stack, moved by one hand-drawn pan — no scroll
/// view, because no scroll offset lays cards over each other on an
/// exponential curve, and the curve is the whole look.
private final class HomeAppSwitcherViewController: UIViewController, UIGestureRecognizerDelegate {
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

    /// Where the cards stand on this screen: one shape for all of
    /// them, the screen's own at 0.70 of its width (iOS's card;
    /// 0.78 read too big on device), shortened whole rather than
    /// squashed when the height will not hold it (a phone on its
    /// side). Every card's frame is this one, centred; the stack
    /// is transforms alone.
    private struct Metrics {
        var pictureSize: CGSize
        var cardHeight: CGFloat
        var top: CGFloat
    }

    /// Points of drag per card cycled, crafterm's own step: the
    /// curve below is written around it, so it is not a free knob.
    private static let dragPerCard: CGFloat = 50

    /// Newest first: index 0 is the front card, on top of the
    /// stack, and dragging right sends it away to the right and
    /// walks the older cards in behind it, as iOS's stack moves.
    private var cards: [HomeAppSwitcherCard]
    /// Cards swiped away and still flying: out of the stack already,
    /// their apps closed when they land, or at once if the switcher
    /// goes first.
    private var departing: [HomeAppSwitcherCard] = []
    private let stackView = UIView()
    private let stackPan = UIPanGestureRecognizer()
    private let groundTap = UITapGestureRecognizer()
    /// The screen as the pause found it, static under the blur, or
    /// nil from the desktop. Opaque and whole from the first frame:
    /// what moves under the cards — a spring-back, a teardown — is
    /// covered by it, not faded over.
    private let frozenBackdrop: UIView?
    /// Where the front app's picture stood at the pause, in window
    /// coordinates, as its cover reported it — or nil from the
    /// desktop, where no app stands full screen. The front card's
    /// entrance shrinks from here; see the file's head for the
    /// one-frame jump this cannot promise away.
    private let sourceRect: CGRect?
    /// The blur and the dim over it, kept by name because the
    /// entrance fades these and only these: the view itself stands
    /// at full alpha at once (the frozen picture is the cover), and
    /// the cards travel rather than fade, the front one above all.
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
    /// The stack's one number: 0 with the newest card centred,
    /// 50 per older card walked in, rubber-banded past either end
    /// while the finger holds it there and never outside
    /// [0, (count - 1) * 50] once it lets go.
    private var drag: CGFloat = 0
    private var dragAtPanStart: CGFloat = 0

    init(entries: [Entry], frozenBackdrop: UIView?, locksInteraction: Bool,
         sourceRect: CGRect?) {
        // Entries arrive launch order with the front window last;
        // the stack reads the other way, newest in front.
        let ordered: [Entry] = Array(entries.reversed())
        cards = ordered.map { entry in HomeAppSwitcherCard(entry) }
        self.frozenBackdrop = frozenBackdrop
        isInteractionLocked = locksInteraction
        self.sourceRect = sourceRect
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
        // through it, and the desktop itself from the desktop. No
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
        dimView.backgroundColor = UIColor.black.withAlphaComponent(0.25)
        dimView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        dimView.isUserInteractionEnabled = false
        dimView.alpha = 0
        view.addSubview(dimView)

        stackView.frame = view.bounds
        stackView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(stackView)

        // A tap on the ground goes home. On the stack view, which is
        // the whole ground, and only for touches that land on it
        // itself: a card's own tap is the card's.
        groundTap.addTarget(self, action: #selector(groundTapped))
        groundTap.delegate = self
        stackView.addGestureRecognizer(groundTap)

        // Sideways is the stack's, wherever the finger lands, ground
        // or card; mostly vertical on a card is that card's swipe
        // up. Each pan's own should-begin gate says which, so
        // whichever UIKit asks first, the wrong one fails and the
        // right one begins.
        stackPan.addTarget(self, action: #selector(stackPanned(_:)))
        stackPan.delegate = self
        stackPan.maximumNumberOfTouches = 1
        stackView.addGestureRecognizer(stackPan)

        // Oldest in first, so the newest stands on top of the stack
        // and each card covers the one behind it but for its
        // peeking strip, as iOS stacks them.
        let backToFront: [HomeAppSwitcherCard] = Array(cards.reversed())
        for card in backToFront {
            card.onTap = { [weak self] card in self?.open(card) }
            card.onSwipeAway = { [weak self] card in self?.swipeAway(card) }
            stackView.addSubview(card)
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

    // MARK: The stack's mathematics (crafterm/swiftui-app-switcher, MIT)

    /// The exponential the stack stands on: a card far behind
    /// barely moves, the one leaving accelerates away.
    private static func curveX(_ t: CGFloat) -> CGFloat {
        CGFloat(pow(1.8, Double(t) / 20))
    }

    /// Card `index`'s offset from centre at this drag. The demo's
    /// `curveX(drag + 200 - (i + 1) * 50) - 80`, with 80 refitted
    /// to 72 for a 402-point phone: at rest the newest card stands
    /// a touch right of centre, the one behind peeks out some 60
    /// points to its left, and the rest crowd to a rim behind it.
    /// Dragging right cycles one card per 50 points.
    private static func stackOffset(index: Int, drag: CGFloat) -> CGFloat {
        curveX(drag + 200 - CGFloat(index + 1) * dragPerCard) - 72
    }

    /// In front at full size, a touch smaller the further behind,
    /// never below 0.94.
    private static func stackScale(offset: CGFloat) -> CGFloat {
        offset > 0 ? 1 : max(0.94, 1 - abs(offset) / 2000)
    }

    private var maxDrag: CGFloat {
        CGFloat(max(cards.count - 1, 0)) * Self.dragPerCard
    }

    /// Past either end the stack gives, against a band: the excess
    /// through x / (1 + x / 120), so it always moves a little and
    /// never far, and the snap on release has somewhere to spring
    /// back from.
    private func rubberBanded(_ raw: CGFloat) -> CGFloat {
        if raw < 0 {
            let excess = -raw
            return -excess / (1 + excess / 120)
        }
        if raw > maxDrag {
            let excess = raw - maxDrag
            return maxDrag + excess / (1 + excess / 120)
        }
        return raw
    }

    /// One card where the stack puts it. The offset is clamped for
    /// display alone — the curve sends a card two cycles gone
    /// thousands of points right, and a shadowed card that far out
    /// is work nobody sees; a screen and a card past the edge is
    /// already nowhere. Only the centred card's title shows,
    /// cross-fading through nothing halfway between two cards, as
    /// iOS keeps one name over the stack.
    private func applyStack(to card: HomeAppSwitcherCard, index: Int) {
        let offset = Self.stackOffset(index: index, drag: drag)
        let limit = view.bounds.width + (metrics?.pictureSize.width ?? 0)
        card.stackOffsetX = min(max(offset, -limit), limit)
        card.stackScale = Self.stackScale(offset: offset)
        card.applyCardTransform()
        let fromCentre = abs(drag - CGFloat(index) * Self.dragPerCard)
        card.setHeaderAlpha(max(0, 1 - fromCentre / (Self.dragPerCard / 2)))
    }

    private func layoutStack() {
        for (index, card) in cards.enumerated() {
            applyStack(to: card, index: index)
        }
    }

    // MARK: Entrance and exit

    /// In, once the window shows and the stack stands where it
    /// opens. From inside an app the front card shrinks from the
    /// picture the finger paused on (or the full screen that
    /// geometry read as) into its place, its title fading in as it
    /// lands; from the desktop it grows in from just left of
    /// centre. The cards behind slide in from the left, a beat
    /// apart, and the ground blurs and darkens under all of it —
    /// the effect and the dim, over a frozen picture that never
    /// moved. Every card's frame is already the settled one; only
    /// transforms and alphas travel, so the stack underneath the
    /// entrance is the stack the finger gets.
    func appear() {
        view.layoutIfNeeded()
        let blur = UIBlurEffect(style: .systemUltraThinMaterialDark)
        if UIAccessibility.isReduceMotionEnabled {
            layoutStack()
            UIView.animate(withDuration: 0.18) {
                self.backdropView.effect = blur
                self.dimView.alpha = 1
            }
            return
        }
        UIView.animate(withDuration: 0.32, delay: 0, options: [.curveEaseOut]) {
            self.backdropView.effect = blur
            self.dimView.alpha = 1
        }
        for (index, card) in cards.enumerated() {
            // Settled first, so the entrance starts from known
            // numbers and the animation below can simply put the
            // card back where the stack has it.
            applyStack(to: card, index: index)
            let settledOffset = card.stackOffsetX
            if index == 0, let sourceRect, sourceRect.width > 8, card.bounds.width > 8 {
                // The picture, not the card, is what stood on the
                // screen: scale so the picture is the source's
                // width, then translate so the picture's centre is
                // the source's centre. The title stands above the
                // picture at that scale, so it starts invisible and
                // the stack's own header alpha fades it in.
                let scale = sourceRect.width / card.bounds.width
                let pictureCentreFromCardCentre =
                    HomeAppSwitcherCard.headerHeight + HomeAppSwitcherCard.headerGap
                    + (card.bounds.height - HomeAppSwitcherCard.headerHeight
                       - HomeAppSwitcherCard.headerGap) / 2
                    - card.bounds.height / 2
                card.transform = CGAffineTransform(scaleX: scale, y: scale)
                    .concatenating(CGAffineTransform(
                        translationX: sourceRect.midX - card.center.x,
                        y: sourceRect.midY - card.center.y
                            - scale * pictureCentreFromCardCentre))
                card.setHeaderAlpha(0)
                card.alpha = 1
            } else if index == 0 {
                // The desktop: no full screen to shrink from, so
                // the front card grows in from just left of centre.
                card.transform = CGAffineTransform(scaleX: 0.90, y: 0.90)
                    .concatenating(CGAffineTransform(translationX: settledOffset - 44, y: 0))
                card.alpha = 0
            } else {
                // Behind: in from the left, further out the further
                // back, so the stack assembles rather than arriving
                // as one slab.
                let out = view.bounds.width * 0.55 + CGFloat(min(index, 6)) * 28
                card.transform = CGAffineTransform(scaleX: card.stackScale, y: card.stackScale)
                    .concatenating(CGAffineTransform(translationX: settledOffset - out, y: 0))
                card.alpha = 0
            }
            UIView.animate(withDuration: 0.48, delay: Double(min(index, 6)) * 0.035,
                           usingSpringWithDamping: 0.88, initialSpringVelocity: 0,
                           options: [.allowUserInteraction]) {
                card.alpha = 1
                self.applyStack(to: card, index: index)
            }
        }
    }

    /// The whole stack a touch small, around the screen's middle,
    /// on the way out only. The stack view rather than each card,
    /// so the stack keeps its shape and no card's own transform is
    /// touched; the dismissal begins from the current state, so a
    /// ground tapped with the entrance still running is carried
    /// from where the cards are, never snapped to identity to
    /// leave from there.
    func settleTransform(_ scale: CGFloat) {
        stackView.transform = scale == 1 ? .identity : CGAffineTransform(scaleX: scale, y: scale)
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
        // Only a screen that changed shape lays the stack out again
        // — a rotation, a window resized. A layout landing
        // mid-animation or mid-drag must not put the cards back
        // where they were.
        guard view.bounds.size != laidOutSize, view.bounds.width > 0, view.bounds.height > 0 else { return }
        laidOutSize = view.bounds.size
        metrics = makeMetrics()
        drag = min(max(drag, 0), maxDrag)
        positionCards()
        layoutStack()
    }

    private func makeMetrics() -> Metrics {
        let size = view.bounds.size
        let safe = view.safeAreaInsets
        let header = HomeAppSwitcherCard.headerHeight + HomeAppSwitcherCard.headerGap
        // Room over and under the card for the ground to be tapped, and
        // for a card swiped up to have somewhere to go.
        let available = max(size.height - safe.top - safe.bottom - header - 56, 120)
        let aspect = size.width / size.height
        let width = min((size.width * 0.70).rounded(), available * aspect)
        let picture = CGSize(width: width, height: (width / aspect).rounded())
        let cardHeight = header + picture.height
        return Metrics(pictureSize: picture, cardHeight: cardHeight,
                       top: max(safe.top + 8, (size.height - cardHeight) / 2))
    }

    /// Every card the same centred frame; the stack is transforms.
    private func positionCards() {
        guard let metrics else { return }
        let frame = CGRect(x: (view.bounds.width - metrics.pictureSize.width) / 2,
                           y: metrics.top, width: metrics.pictureSize.width,
                           height: metrics.cardHeight)
        for card in cards { card.frame = frame }
        for card in departing { card.frame = frame }
    }

    // MARK: What a finger does

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        // The ground tap alone is choosy: only a touch on the stack
        // view itself, never one a card stands under. The pan takes
        // a finger anywhere and lets its direction decide.
        gestureRecognizer === groundTap ? touch.view === stackView : true
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard gestureRecognizer === stackPan else { return true }
        // Sideways only: a mostly vertical finger is a card's swipe
        // up (or nothing, on the ground), and failing here is what
        // lets the card's own pan begin. Velocity when the finger
        // has barely travelled, as the card's gate reads it.
        let translation = stackPan.translation(in: stackView)
        let velocity = stackPan.velocity(in: stackView)
        let motion = abs(translation.x) + abs(translation.y) > 1 ? translation : velocity
        return abs(motion.x) >= abs(motion.y)
    }

    /// The stack under the finger, one card per 50 points, the
    /// ends rubber-banded; let go and it springs to the card the
    /// throw was headed for — where it stands plus a slice of the
    /// release velocity, rounded to a card.
    @objc private func stackPanned(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // Less the travel recognition already spent, or the
            // curve — steep where a card leaves — would jump the
            // stack by that much on the first changed frame.
            dragAtPanStart = drag - gesture.translation(in: stackView).x
            // A snap or an entrance still running would keep the
            // presentation where it was headed while the finger
            // writes the model; the finger wins whole.
            for card in cards { card.layer.removeAllAnimations() }
            layoutStack()
        case .changed:
            drag = rubberBanded(dragAtPanStart + gesture.translation(in: stackView).x)
            layoutStack()
        case .ended:
            snap(velocity: gesture.velocity(in: stackView).x)
        case .cancelled, .failed:
            snap(velocity: 0)
        default:
            break
        }
    }

    private func snap(velocity: CGFloat) {
        guard !cards.isEmpty else { drag = 0; return }
        let raw = (drag + velocity * 0.12) / Self.dragPerCard
        let index = min(max(Int(raw.rounded()), 0), cards.count - 1)
        drag = CGFloat(index) * Self.dragPerCard
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.18) { self.layoutStack() }
            return
        }
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.85,
                       initialSpringVelocity: 0,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.layoutStack()
        }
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

    /// A card swiped up: out of the stack at once, the rest sliding
    /// over as it flies, and its app closed — the red dot's own
    /// close, split partner promoted, zoom taken down, dock entry
    /// dropped by the exit report — when the card has gone, so a
    /// guest terminating under its own picture cannot blank the
    /// card mid-flight. The last card gone is the switcher gone,
    /// as on iOS.
    private func swipeAway(_ card: HomeAppSwitcherCard) {
        guard let index = cards.firstIndex(where: { $0 === card }) else { return }
        let centred = min(max(Int((drag / Self.dragPerCard).rounded()), 0), cards.count - 1)
        cards.remove(at: index)
        departing.append(card)
        card.isUserInteractionEnabled = false
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        // The same card stays centred where one can: a card gone
        // from in front of the centre walks the drag back a step,
        // the centred card itself gone leaves the drag where it is
        // and the older card behind slides in, and the oldest gone
        // from the centre is clamped back to the one now oldest.
        if index < centred { drag -= Self.dragPerCard }
        drag = min(max(drag, 0), maxDrag)
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        // From where the finger left it, up off the screen: its
        // stack offset and scale kept, only the swipe carried on,
        // so the card does not jump to the centre to leave from
        // there. Read off the centre and the bounds, which stand
        // where the layout put them — the frame of a transformed
        // view is nobody's promise.
        let flownY = -(card.center.y + card.bounds.height / 2 + 48)
        UIView.animate(withDuration: reduceMotion ? 0.18 : 0.28, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState]) {
            if !reduceMotion {
                card.swipeY = flownY
                card.applyCardTransform()
            }
            card.alpha = 0
            self.layoutStack()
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
    static let headerHeight: CGFloat = 30
    static let headerGap: CGFloat = 10

    let app: DockAppModel
    let decorated: DecoratedAppSceneViewController
    var onTap: ((HomeAppSwitcherCard) -> Void)?
    var onSwipeAway: ((HomeAppSwitcherCard) -> Void)?
    /// The swipe up, gated to a mostly vertical finger so the
    /// stack's sideways pan and this never want the same touch.
    let swipeGesture = UIPanGestureRecognizer()
    /// Where the stack puts this card, and where its own swipe up
    /// has carried it: one transform written from all three, so a
    /// card swiped up out of the stack keeps its place in the
    /// stack while it flies, and the stack moving never resets a
    /// swipe in flight.
    var stackOffsetX: CGFloat = 0
    var stackScale: CGFloat = 1
    var swipeY: CGFloat = 0

    func applyCardTransform() {
        transform = CGAffineTransform(scaleX: stackScale, y: stackScale)
            .concatenating(CGAffineTransform(translationX: stackOffsetX, y: swipeY))
    }

    /// The title alone: only the centred card's shows (the stack
    /// says how much), and the entrance fades the front card's in
    /// as it shrinks off the full screen, where a title at that
    /// scale would stand huge over the picture.
    func setHeaderAlpha(_ alpha: CGFloat) {
        iconView.alpha = alpha
        nameLabel.alpha = alpha
    }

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
        nameLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.layer.shadowColor = UIColor.black.cgColor
        nameLabel.layer.shadowOpacity = 0.35
        nameLabel.layer.shadowRadius = 6
        nameLabel.layer.shadowOffset = CGSize(width: 0, height: 1)

        shadowView.backgroundColor = .black
        shadowView.layer.shadowColor = UIColor.black.cgColor
        shadowView.layer.shadowOpacity = 0.35
        shadowView.layer.shadowRadius = 18
        shadowView.layer.shadowOffset = CGSize(width: 0, height: 8)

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
        let icon = Self.headerHeight - 1
        iconView.frame = CGRect(x: 2, y: (Self.headerHeight - icon) / 2, width: icon, height: icon)
        nameLabel.frame = CGRect(x: iconView.frame.maxX + 9, y: 0,
                                 width: max(bounds.width - iconView.frame.maxX - 11, 0),
                                 height: Self.headerHeight)
        let picture = CGRect(x: 0, y: Self.headerHeight + Self.headerGap, width: bounds.width,
                             height: max(bounds.height - Self.headerHeight - Self.headerGap, 0))
        // iOS's card corners: 42 continuous on a 402-point phone
        // (a 281-point card), scaled by the card's own width so
        // another screen rounds in proportion, never past what a
        // card that size can carry.
        let radius = min(max(picture.width * (42 / 281), 16), 48)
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

    /// Only a mostly vertical finger is the card's; a sideways one
    /// is the stack's, and failing here is what lets its pan begin.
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
            swipeY = translation.y < 0 ? translation.y : min(translation.y * 0.28, 56)
            applyCardTransform()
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
        swipeY = 0
        if UIAccessibility.isReduceMotionEnabled {
            applyCardTransform()
            alpha = 1
            return
        }
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.82,
                       initialSpringVelocity: 0, options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.applyCardTransform()
            self.alpha = 1
        }
    }
}

/// The desktop's door: a window-level left screen-edge pan that
/// claims a touch only when the switcher could actually stand —
/// phone, something running, no edit mode, search, open folder,
/// presented screen, launch zoom or guest cover — and then only
/// opens the cards for the in-app gesture's own pause: well in
/// (18% of the width, clamped 64...120), still inside 12 points
/// for 0.45 seconds. A quick left-edge swipe opens nothing here,
/// and the quick bar no longer installs a left-edge swipe of its
/// own (MultitaskDockView), so the left edge can never answer
/// twice: it is the switcher's, the bar keeps its ear and the
/// right edge. What that costs, plainly: with something running,
/// a swipe from the extreme left edge no longer turns a desktop
/// page either — the recognizer claimed it — and a small or split
/// guest scene standing over the left edge takes its touches to
/// the guest process, where no host window gesture can see them.
@MainActor
struct HomeAppSwitcherDesktopEdge: UIViewRepresentable {
    let model: HomeScreenModel

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ProbeView {
        let view = ProbeView()
        view.coordinator = context.coordinator
        context.coordinator.model = model
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: ProbeView, context: Context) {
        context.coordinator.model = model
        view.attachIfNeeded()
    }

    static func dismantleUIView(_ view: ProbeView, coordinator: Coordinator) {
        coordinator.remove()
    }

    final class ProbeView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.remove()
            } else {
                attachIfNeeded()
            }
        }

        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window)
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        weak var model: HomeScreenModel?
        private var edgePan: UIScreenEdgePanGestureRecognizer?
        private var dwellWork: DispatchWorkItem?
        private var dwellGeneration = 0
        private var dwellAnchor: CGPoint?
        /// This finger already asked — the cards are up, or refused
        /// — and is not asked again under the same hand.
        private var firedThisTouch = false

        func install(on window: UIWindow) {
            if let edgePan, edgePan.view === window { return }
            remove()
            let pan = UIScreenEdgePanGestureRecognizer(target: self,
                                                       action: #selector(edgePanned(_:)))
            pan.edges = .left
            pan.maximumNumberOfTouches = 1
            pan.delegate = self
            window.addGestureRecognizer(pan)
            edgePan = pan
        }

        func remove() {
            cancelDwell()
            if let edgePan {
                edgePan.view?.removeGestureRecognizer(edgePan)
                self.edgePan = nil
            }
        }

        /// The whole gate, asked at touch-down and again at the
        /// pause: a desktop that changed under the finger (a folder
        /// opened by the other hand, the last window closed) gets
        /// no cards.
        private var isEligible: Bool {
            guard let model, SharedModel.isPhone, !HomeAppSwitcher.isShown,
                  !MultitaskDockManager.shared.isZoomPresented,
                  LCZoomCoverState.shared.cover == nil,
                  !model.isEditing, !model.isSearching, model.searchPresence == 0,
                  !model.isFolderShown, model.presentedScreen == nil,
                  model.launchZoom == nil, model.drag == nil
            else { return false }
            return HomeAppSwitcher.hasRunningCards
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            // A window recognizer is offered every touch, so the
            // cheap question first: nowhere near the left edge is
            // never this recognizer's, and no eligibility — the
            // dock manager above all — is touched for an ordinary
            // tap. Ineligible at the edge, the pages, the folder,
            // whatever stands there keeps the left edge whole.
            guard let view = gestureRecognizer.view,
                  touch.location(in: view).x <= 30 else { return false }
            return isEligible
        }

        @objc private func edgePanned(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard let window = gesture.view else { return }
            switch gesture.state {
            case .began:
                firedThisTouch = false
                cancelDwell()
                updateDwell(gesture, in: window)
            case .changed:
                updateDwell(gesture, in: window)
            case .ended, .cancelled, .failed:
                cancelDwell()
                firedThisTouch = false
            default:
                break
            }
        }

        /// The in-app dwell's numbers, read off this finger: armed
        /// well in, disarmed pulled back inside the line, re-anchored
        /// and re-timed whenever the hand leaves a 12-point radius,
        /// so a slow drag across never fires mid-travel and only a
        /// hand that actually stopped does.
        private func updateDwell(_ gesture: UIScreenEdgePanGestureRecognizer, in window: UIView) {
            guard !firedThisTouch else { return }
            let travel = gesture.translation(in: window).x
            let point = gesture.location(in: window)
            let armingTravel = min(max(window.bounds.width * 0.18, 64), 120)
            if travel < armingTravel - 12 {
                cancelDwell()
                return
            }
            if let anchor = dwellAnchor {
                let dx = point.x - anchor.x
                let dy = point.y - anchor.y
                guard (dx * dx + dy * dy).squareRoot() > 12 else { return }
                guard travel >= armingTravel else {
                    cancelDwell()
                    return
                }
            } else {
                guard travel >= armingTravel else { return }
            }
            dwellGeneration += 1
            let generation = dwellGeneration
            dwellWork?.cancel()
            dwellAnchor = point
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self] in
                guard let self, self.dwellGeneration == generation else { return }
                self.fireHold()
                _ = work
            }
            dwellWork = work
            if let work {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: work)
            }
        }

        private func fireHold() {
            dwellWork = nil
            dwellAnchor = nil
            dwellGeneration += 1
            guard let edgePan, edgePan.state == .began || edgePan.state == .changed,
                  !firedThisTouch else { return }
            firedThisTouch = true
            guard isEligible else {
                LCNavLog("[LCNav] switcher desktop hold dropped: no longer eligible")
                return
            }
            let shown = HomeAppSwitcher.show()
            LCNavLog("[LCNav] switcher desktop hold fired shown=%@", shown ? "yes" : "no")
            if shown {
                // The cards own the screen; this finger, still down
                // on the desktop's window, must not go on panning
                // anything under them. Toggling cancels the
                // recognizer whole and leaves it ready for the next
                // touch; the hand has to lift before the cards
                // answer, exactly as in an app.
                edgePan.isEnabled = false
                edgePan.isEnabled = true
            }
        }

        private func cancelDwell() {
            dwellGeneration += 1
            dwellWork?.cancel()
            dwellWork = nil
            dwellAnchor = nil
        }
    }
}
