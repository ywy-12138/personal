//
//  HomeAppSwitcherViewController.swift
//  LiveContainerSwiftUI
//
//  The app switcher, iOS's, reached by one gesture: swipe in
//  from an edge and pause well in instead of letting go — inside
//  a full-screen app from the left (the driver's dwell, in
//  HomeNativeZoomMirror; at level 2+ the left edge stays the
//  guest's own back, so there is no door there, and in an app the
//  right edge only ever goes home) or on the desktop itself from
//  EITHER edge (`HomeAppSwitcherDesktopEdge` below, a 0.25-second
//  pause). Every running
//  window stands as a card in iOS's overlapping stack — newest in
//  front, the rest peeking out behind it to the left — over the
//  screen blurred dark. Drag sideways through them, swipe a card
//  up to close its app, tap one to go to it, tap the ground to go
//  back home. Settings/Sources stand as built-in cards once
//  noted (`noteBuiltIn`), and iPad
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
//  version at 0.78 side by side read too big on device — and
//  the stack's anchor travels with the drag: the newest card
//  settled (drag 0) stands centred, its left margin 60 points
//  on a 402-point phone, and one card walked in (drag one
//  step) the settled card stands at the tuning's left margin,
//  42 points there, the anchor interpolating between the two
//  across that first step and holding the margin from there
//  on, so an older card settled keeps the peeking strip
//  beside it and the newest alone is centred. The card behind
//  peeks out by a 30-point offset, back cards a touch smaller
//  and dimmer the further back they stand. Margin, peeking and card
//  size are the Adjust System Animation sliders' to move
//  (`HomeZoomAnimationSettings`), read once as the cards
//  are raised.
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
//  iOS's own switcher shows snapshots for the same reason. The
//  picture is the standing still from the last slow slide into
//  the cards -- the only capture any leaving makes -- copied
//  for the card
//  (DecoratedAppSceneViewController lc_takeSwitcherPicture --
//  the copy is the card's own, the clone stays with the
//  window for the next raise). Where memory has no picture
//  -- shed, or never captured -- the card stands its plain
//  ground, and no icon stands in the card's middle where
//  no still exists. Pictures live in memory only and die
//  with the container, as the cards themselves do.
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
//  in over the frozen screen. No card ever fades in from
//  nothing: the first frame is stood whole while the window is
//  still hidden — frozen screen, front card over the paused
//  picture, the rest wholly off the left edge — shown, and only
//  then moved, so there is no frame to flash. From the desktop
//  there is no current full screen, so every card, the front one
//  first, travels in from off the left edge rather than popping
//  into being over the icons. The finger
//  that paused must lift before the cards are its to move, every
//  card is the screen's shape whatever shape its window is, so a
//  small or split window's picture stands whole inside its card
//  rather than filling it, the order is when each app was last
//  opened (`lastOpened`), newest in front — and where the stack
//  comes to rest is the door's: from inside an app one card on,
//  that app's card carried to the right by the entrance itself
//  and the app before it centred, since a hand that paused in
//  an app is likeliest leaving it; from the desktop the newest
//  card centred and on top. There is no long-press menu and no
//  swipe down to dismiss. A card tapped does not grow back into its window
//  from the card; the ordinary entrance plays, as before.

import SwiftUI
import UIKit

/// The switcher's window, plain but for one moment: a grown
/// card's real app proven live underneath its still. From that
/// frame the still is a picture only -- it stands until the
/// growth lands and dissolves over the live app, never so the
/// hand waits it out -- so hit testing answers nil
/// and every touch lands on the live app in the window below,
/// scroll, tap and edge strip alike, while the still stands
/// and dissolves over it exactly as it did. The one touch that
/// arrives first is also said (`onLiveAppTouch`), so the still
/// can start dissolving at once instead of being scrolled
/// under, frozen, for the growth's remainder. Nil from a
/// window's hit test is UIKit's own door to the window below;
/// interaction off would pass the touch just as well but say
/// nothing, and a recognizer here would never see a guest's
/// touch at all (its scene takes them in another process).
/// Nothing resident: two fields, set for the length of one
/// handoff and cleared as the window goes down.

/// A passive touch witness on the main window for one
/// handoff: the grown card's still, transferred into the
/// main hierarchy at settled (see `handOffGrownCard`),
/// dissolves at the hand's first touch exactly as the
/// switcher window's hit test used to say it -- but the
/// switcher window is already down by then, so nothing
/// of its teardown can race the first edge dismissal.
/// Claims nothing: touches not cancelled, simultaneous
/// with everything, failed at the touch it reports.
private final class HomeHandoffTouchObserver: UIGestureRecognizer {
    var onTouch: (() -> Void)?
    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        onTouch?()
        state = .failed
    }
}

/// One noted built-in: Settings or Sources as a card can know it
/// — an id its opener answers to, a name, an icon, and a picture
/// of it as it was left where one was handed over.
struct HomeAppSwitcherBuiltIn {
    let id: String
    let title: String
    let icon: UIImage?
    let picture: UIImage?
}

/// The stack's ground, hit-tested where the cards stand on the
/// glass rather than where their model frames already are.
/// UIKit hit-tests the model: during the entrance (and a snap)
/// every card's model already stands at its settled place while
/// its picture is still travelling there, so a quick tap on the
/// card the eye sees landed on the ground the model had already
/// vacated -- the ground tap took it and the whole switcher
/// went home, the tapped card simply disappearing -- and a tap
/// on empty-looking ground where a model card already stood
/// opened an app nobody had touched. While any card is
/// travelling, the presentation rects decide, topmost first
/// (the cards arrive newest first, which is the stacking
/// order); at rest the model and the glass agree and the plain
/// hit test stands untouched, so nothing here runs per touch
/// in the settled stack.
final class HomeAppSwitcherStackView: UIView {
    var cardsProvider: (() -> [HomeAppSwitcherCard])?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let cards = cardsProvider?() ?? []
        guard isUserInteractionEnabled, !isHidden, alpha >= 0.01,
              let window,
              cards.contains(where: {
                  !($0.layer.animationKeys()?.isEmpty ?? true)
              })
        else { return super.hitTest(point, with: event) }
        let windowPoint = convert(point, to: window)
        for card in cards
        where !card.isHidden && card.alpha >= 0.01
            && card.isUserInteractionEnabled {
            if let rect = HomeAppSwitcher.presentationRect(of: card,
                                                           in: window),
               rect.contains(windowPoint) {
                return card
            }
        }
        // No card stands under this finger on the glass: the
        // ground, even where a model card already stands.
        return super.point(inside: point, with: event) ? self : nil
    }
}

/// The switcher itself: the screen blurred dark, and the cards in
/// iOS's overlapping stack, moved by one hand-drawn pan — no scroll
/// view, because no scroll offset lays cards over each other on an
/// exponential curve, and the curve is the whole look.
final class HomeAppSwitcherViewController: UIViewController, UIGestureRecognizerDelegate {
    struct Entry {
        /// A running guest window, or a built-in with no window at
        /// all. One entry either way, so the stack, the drag and
        /// the swipe up never ask which they hold; only opening and
        /// closing a card do.
        enum Kind {
            case guest(app: DockAppModel, decorated: DecoratedAppSceneViewController)
            case builtIn(HomeAppSwitcherBuiltIn)
            /// A guest the background cap terminated, kept as
            /// data (HomeAppSwitcher.TerminatedGuest): no
            /// window stands behind this card, a tap relaunches
            /// the app fresh, a swipe up forgets the record.
            case terminated(HomeAppSwitcher.TerminatedGuest)
        }

        let kind: Kind
        /// The front window's picture, handed in by the cover that
        /// was swiped: its scene is hidden and its cached picture is
        /// in the cover's hierarchy, so taking the window's
        /// picture would get neither. The card's own, dropped
        /// with the card. Guests only; a
        /// built-in carries its picture in its record.
        var injectedPicture: UIView? = nil
        /// The guest-still generation `injectedPicture` was
        /// taken at. The still this leaving asked for lands
        /// behind the cards' entrance; a card whose picture
        /// generation is behind the window's swaps it in
        /// place when the installed word arrives, and one
        /// materialising after it landed reads the standing
        /// still instead of the handed-in copy.
        var injectedGeneration: UInt64 = 0

        var decorated: DecoratedAppSceneViewController? {
            if case .guest(_, let decorated) = kind { return decorated }
            return nil
        }

        var builtInID: String? {
            if case .builtIn(let builtIn) = kind { return builtIn.id }
            return nil
        }

        var guestUUID: String? {
            switch kind {
            case .guest(let app, _): return app.appUUID
            case .terminated(let guest): return guest.uuid
            case .builtIn: return nil
            }
        }

        var terminatedGuest: HomeAppSwitcher.TerminatedGuest? {
            if case .terminated(let guest) = kind { return guest }
            return nil
        }
    }

    /// Where the cards stand on this screen: one shape for all of
    /// them, the screen's own at the tuning's share of its
    /// width (0.70, iOS's card; 0.78 read too big on device),
    /// shortened whole rather than squashed when the height
    /// will not hold it (a phone on its side). Every card's
    /// frame is this one, stood at the stack's anchor (see
    /// `positionCards`); the stack is transforms alone.
    struct Metrics {
        var pictureSize: CGSize
        var cardHeight: CGFloat
        var top: CGFloat
    }

    /// Points of drag per card cycled. crafterm's own step was
    /// 50, and on device a card swiped right left the finger
    /// behind whole — the exponential's slope where a card
    /// leaves is over twice the finger at the centre and ten
    /// times it a card later. 160, with the curve kept only
    /// behind the centre (see `stackOffset`), puts the leaving
    /// card under the finger at the centre and lets it gather
    /// only gently after; a slow hand advances a card in half
    /// of it, a flick in the snap's velocity as before.
    static let dragPerCard: CGFloat = 160

    /// Newest first: index 0 is the front card, on top of the
    /// stack, and dragging right sends it away to the right and
    /// walks the older cards in behind it, as iOS's stack moves.
    var cards: [HomeAppSwitcherCard]
    /// The guest-still installed word's ear, for this
    /// raising's life alone.
    private var stillInstalledObserver: NSObjectProtocol?
    /// Cards swiped away and still flying: out of the stack already,
    /// their apps closed when they land, or at once if the switcher
    /// goes first.
    var departing: [HomeAppSwitcherCard] = []
    let stackView = HomeAppSwitcherStackView()
    /// Card style from Settings > Appearance: the overlapping
    /// stack it has always stood, or tiled cards in a system
    /// scroll view, equal spacing, to compare smoothness.
    /// Read once when the cards are raised; changing it takes
    /// effect the next time they open.
    static let cardStyleKey = "LCCardStyle"
    let tiled = UserDefaults.standard.string(forKey: cardStyleKey) == "tiled"
    let tileScrollView = UIScrollView()
    /// The tiled entrance's own shell round the scroll view:
    /// its alpha and transform are the entrance's alone, so
    /// the exit sliding the scroll view itself off the left
    /// edge never fights an entrance still running, and the
    /// scroll view's offset stays the finger's the whole way.
    let tileEntranceView = UIView()
    let stackPan = UIPanGestureRecognizer()
    let groundTap = UITapGestureRecognizer()
    /// Where the front app's picture stood at the pause, in window
    /// coordinates, as its cover reported it — or nil from the
    /// desktop, where no app stands full screen. The front card's
    /// entrance shrinks from here; see the file's head for the
    /// one-frame jump this cannot promise away.
    let sourceRect: CGRect?
    // No blur or dim of this window's own: the ground is the one
    // live layer in the main window (HomeWallpaperLayer), raised
    // at the pause haptic and pinned there for the cards — the
    // same instance, material and dim the whole way, so nothing
    // here can swap it, stack on it or change its tone. This
    // window stays clear over it, as run #47's did.
    /// A hidden cover is still springing back / being torn down
    /// under the cards. The cards themselves — the stack pan, a
    /// card under the finger, its flight up, a tapped card's
    /// growth — never wait on it; only work that touches the
    /// stage does (`whenStageReady`), because the front window
    /// is still the cover's child and a fresh presentation over
    /// it is dropped or lands half gone.
    var coverStillStanding: Bool
    /// Stage work the hand asked for while the cover stood, in
    /// the order asked — a killed card's close before the open
    /// tapped after it. Drained whole by `noteStageReady` the
    /// frame the cover leaves, and bounded: the quarantine
    /// link rechecks while any waiter stands and releases
    /// them past a deadline even over a cover that never
    /// left, so no ask waits for good.
    var stageWaiters: [() -> Void] = []
    /// When the first standing waiter queued, for that bound.
    var stageWaitersQueuedAt: Date?
    /// The ground tapped, or an open with no growth to show:
    /// committed, possibly queued, and no further hand answers.
    var handCommitted = false
    /// When these cards were raised, for the log line that says
    /// how long the stage actually took.
    let raisedAt = Date()
    var metrics: Metrics?
    var laidOutSize: CGSize = .zero
    /// The stack's one number: 0 with the newest card centred,
    /// a step per older card walked in, rubber-banded past either end
    /// while the finger holds it there and never outside
    /// its ends once it lets go.
    var drag: CGFloat = 0
    var dragAtPanStart: CGFloat = 0
    /// The stack's numbers from Adjust System Animation,
    /// read once as the cards are raised — never per frame,
    /// and a slider moved under standing cards waits for
    /// the next raising, as the edge driver's do.
    let tuning = HomeZoomAnimationSettings.tuning
    /// A card is growing into its app: no second tap, drag or
    /// ground tap may answer meanwhile.
    var isOpeningCard = false
    /// The opening card's growth, beside the live app it no
    /// longer waits for (see `grow`): landed, fast-forwarded
    /// by the hand's first touch on that app, and the one
    /// thing waiting on the landing (an untouched dissolve
    /// whose settled signal landed first). Reset at every tap.
    var openingGrowthDone = false
    var openingFastForwarded = false
    var openingGrowthDoneWork: (() -> Void)?
    /// The grown still and ground now stand in the main
    /// window and this switcher is already down: teardown
    /// must not take the transferred ground with it, and
    /// this controller is held whole until the dissolve
    /// lands (`handoffRetain`).
    var handoffTransferredToMainWindow = false
    fileprivate var handoffTouchObserver: HomeHandoffTouchObserver?
    /// Held by controller identity: a second switcher's
    /// transfer must not drop the first one's retain
    /// while its still stands in the main window.
    private static var handoffRetain: [ObjectIdentifier: HomeAppSwitcherViewController] = [:]
    /// The handoff's own views, named here so
    /// every terminal path -- dissolve, failure, and
    /// `tearDown` alike -- can take them down whole
    /// instead of only the path that made them.
    var handoffOverlay: UIView?
    var handoffGrowthShadow: UIView?
    var handoffDissolveStarted = false
    /// The dismiss that takes this switcher down at the
    /// transfer itself: its `tearDown` is mid-handoff,
    /// not terminal, and must not clean the handoff up.
    var handoffTransferDismissInFlight = false
    /// Stood off the left edge under a desktop drag, not yet the
    /// switcher: no blur, no touches, the desktop unmoved.
    var isPeeking = false
    /// The last travel the peek was drawn at, so a
    /// repeated changed event at the same place does
    /// not redraw every card and re-scrub the blur.
    var lastPeekTravel: CGFloat?
    /// The brief, light share of the system's dimming this
    /// window holds over the blur (never over the cards),
    /// stood in the quarantine before the cards show and
    /// travelled alongside their entrance, or nil. Its
    /// alpha has one writer at a time: that fade, handed
    /// to the exit's progress whole if the ground is
    /// tapped inside it. See `standDimmingShare`.
    var dimmingShare: UIView?

    // MARK: Cover quarantine (one copy of the app on the glass)

    /// Views the quarantine hid, with the hidden state they had,
    /// so nothing of ours stays hidden past it. Weak: the
    /// system's own views are gone with the teardown.
    var quarantined: [(view: WeakView, wasHidden: Bool, isCoverBranch: Bool)] = []
    final class WeakView { weak var view: UIView?; init(_ v: UIView) { view = v } }
    weak var quarantineContainer: UIView?
    weak var quarantineCover: UIView?
    /// The container's subviews as the last quarantine pass left
    /// them, so the display link's per-frame pass can tell
    /// "nothing arrived since" from a new sibling in one
    /// identity compare instead of re-sweeping (exempt walks,
    /// descendant checks, linear held lookups) every frame the
    /// cards stand -- main-thread work the card entrance and
    /// the hand on the stack share their frames with.
    var quarantineSignature: [ObjectIdentifier] = []
    var quarantineHidSibling = false
    var quarantineLink: CADisplayLink?
    /// The cover leaving its window, reported from inside it
    /// (`didMoveToWindow`): the event that releases stage
    /// waiters and ends the shrink guard, a runloop on so a
    /// transient reparent cannot fire it. The link above
    /// stays only as the fallback re-hide/guard -- a system
    /// clone's arrival has no callback to trust (see
    /// `HomeCrossPageCloneIsolation`), so it is not deleted,
    /// but an unchanged frame already costs it only the
    /// signature compare in `applyQuarantine`.
    final class QuarantineCoverProbe: UIView {
        var onWindow: ((UIWindow?) -> Void)?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            onWindow?(window)
        }
    }
    var quarantineCoverProbe: QuarantineCoverProbe?
    /// The dimming view itself where it stood somewhere the
    /// quarantine's container pass does not hide (inside the
    /// presenting wrapper, above all), hidden by name and
    /// given back only when the switcher goes -- never by
    /// the siblings' restore, which would stand it back over
    /// the cards mid-entrance.
    var hiddenDimming: (view: WeakView, wasHidden: Bool)?

    // MARK: The shrunk desktop, held

    /// Frame-measured on device (2026-12-20, every entry in
    /// the recording): the dock's blurred icons stood some
    /// 16 of 720 pixels nearer the middle while the cover
    /// stood -- the system zoom's own shrink of the
    /// presenting desktop, a scale of about 0.95 about the
    /// centre -- and snapped back to full size in the single
    /// frame the unanimated teardown gave the root back, at
    /// rest under settled cards. That snap is the background
    /// flash: not brightness (the ground's tone already
    /// travelled), geometry. The desktop should simply stay
    /// as the app left it until the person goes back to it.
    ///
    /// So the shrink is taken over, once, in the frame the
    /// system lets it go: one transform on the root view
    /// (icons, dock and search capsule together, as the
    /// system had them; the wallpaper and the one blur layer
    /// stand outside the root and are not touched), no
    /// screenshot, no second blur, no standing work at all --
    /// the quarantine's own short-lived link, already running
    /// until the teardown, is what notices the cover gone
    /// before that frame renders. It leaves on a spring when
    /// the ground is tapped or the last card goes, and in the
    /// same unanimated transaction as the cards when an app
    /// takes the glass (the desktop is under it either way).
    /// The desktop's own door never quarantines a cover, so a
    /// desktop that was never shrunk is never shrunk here.
    /// Touches need nothing: the cards' window takes them
    /// while it stands, and UIKit hit-tests a transformed
    /// root through its transform on the way back.
    weak var desktopRoot: UIView?
    weak var desktopWindow: UIWindow?
    /// Where the root really stood under the system, last
    /// sane reading before the teardown, where its
    /// presentation layers will swear to one. They may not --
    /// the zoom's transform has answered full-screen here
    /// before -- and then the measured 0.95 about the centre
    /// stands in, said plainly as a measurement of this
    /// system, not a promise about every one.
    var desktopShrunkRect: CGRect?
    var desktopShrinkHeld = false
    var desktopShrinkReleasing = false
    var coverTeardownStarted = false
    /// The transform armed BEFORE the cover teardown (below),
    /// kept so the short-lived link can put it straight back
    /// if UIKit resets the root while giving it back.
    var desktopShrinkTransform: CGAffineTransform?
    var shrinkGuardFrames = 0
    var quarantineEnded = false
    var shrinkReassertLogged = false
    var shrinkRefusalLogged = false
    var shrinkGuardTicks = 0
    /// A still of the desktop root under the one live blur,
    /// stood the breath before the cover teardown. Frame-
    /// proven 2026-12-20, both entries, at rest under settled
    /// cards: the blurred dock jumped some 22 of 720 pixels
    /// out to full size for exactly one recorded frame, then
    /// 15 back -- UIKit resets the root's transform while
    /// giving it back, that frame commits before any display
    /// link can answer, and the link then reasserts a shrink
    /// that was not quite the system's either. No transform
    /// on a view UIKit owns can promise that frame away, so
    /// the desktop the blur samples through the teardown is
    /// this still, at the scale the system had it, and the
    /// root changes geometry unseen under it. Content under
    /// the live effect, never a blurred picture and never a
    /// second effect; one server snapshot for the cards'
    /// life, no per-frame work, gone on every exit.
    var desktopStill: UIView?
    /// The root's still inside that opaque composite, the
    /// one part that carries the shrink and springs home on
    /// the ground tap; the wallpaper in it never moves.
    var desktopStillRoot: UIView?
    /// The wallpaper inside that composite, at whatever
    /// transform the live layer stood at when the still was
    /// made -- a built-in cover's screen zoom above all.
    /// The exit walks it home with everything else.
    var desktopStillWallpaper: UIView?
    /// The system shrink baked into a cover-sourced still's
    /// content, frame-measured (see `beginUnifiedExit`) --
    /// and measured again per door, because the doors
    /// disagree. A guest's still, 2026-12-20 recording with
    /// the faded-back icon in it: the exit stood still for
    /// its last frames and the swap to the live desktop
    /// moved the baked neighbours alone, the top row some
    /// 3 recorded pixels low and the dock some 4 high --
    /// landed about 1.2% small at 0.925, so a guest cover
    /// bakes about 0.914. A built-in's (Settings/Sources)
    /// landed within a pixel at 0.925 in the run #66 frames,
    /// so that door keeps its own number untouched. Which
    /// one a still was stood under is stored with the still
    /// (`desktopStillBakedShrink`): the exit enlarges the
    /// wrapper by that number's inverse and the faded-back
    /// icon stands inside the wrapper at that same shrink,
    /// so the two readers can never disagree about where an
    /// icon is, even if the front card is swiped away
    /// before the ground is tapped.
    static let bakedGuestDesktopShrink: CGFloat = 0.914
    static let bakedBuiltInDesktopShrink: CGFloat = 0.925
    var desktopStillBakedShrink: CGFloat?
    /// The exact geometry the still was stood at -- the
    /// desktop as the hand left it at the release. The live
    /// root is armed to THIS transform at the teardown, never
    /// to a second reading of its own: two readings of a
    /// system shrink disagreed by a few points on device
    /// (2026-12-20: the blurred dock at y640 of 720 under
    /// the cover, y644 after), and any frame the still failed
    /// to cover showed the difference.
    var desktopStillTransform: CGAffineTransform?
    var desktopStillReassertLogged = false
    /// The system dimming's own alpha, read off its view the
    /// breath before the quarantine hides it, or nil.
    var capturedDimmingAlpha: CGFloat?

    func noteDesktopShrink() {
        guard let root = desktopRoot, let window = desktopWindow,
              root.window === window, window.bounds.width > 8,
              let rect = HomeAppSwitcher.presentationRect(of: root, in: window)
        else { return }
        let scale = rect.width / window.bounds.width
        guard scale >= 0.88, scale <= 1.001,
              abs(rect.midX - window.bounds.midX) <= 40,
              abs(rect.midY - window.bounds.midY) <= 40 else { return }
        desktopShrunkRect = rect
    }

    /// Armed BEFORE the teardown, in the caller's breath --
    /// the abe78f2 lesson, read off the code: that version
    /// waited for the cover to leave the window, then tried
    /// to shrink the root from a display link. But the
    /// unanimated dismissal reports completion one runloop
    /// later (`dismissZoom`), `enableInteraction` ->
    /// `endQuarantine` invalidated the link whether or not
    /// the cover had actually left, and the hold's own guard
    /// (`quarantineCover?.window == nil`, root in window)
    /// refused in exactly that race -- so on device it
    /// commonly never ran at all, and when the link did see
    /// the cover gone the full-size frame had already been
    /// committed. A repair after the flash cannot unflash it.
    ///
    /// So the shrink stands first and the teardown happens
    /// under it. The settle poll has already proven the
    /// cancelled dismissal landed (no coordinator), so the
    /// system's shrink, wherever it lives, is a model
    /// transform by now: walk the root and its ancestors,
    /// take a sane 0.85..<0.995 scale over as ours, and
    /// neutralise a wrapper's copy in the same breath so
    /// nothing is shrunk twice. No model copy found (the
    /// presenter detached by the full-screen cover, or the
    /// zoom keeping it private) falls back to the last
    /// presentation reading, then the measured 0.95 -- still
    /// armed before the root is given back, so it re-enters
    /// the window already shrunk. The link then only guards:
    /// if UIKit resets the root's transform during the
    /// teardown, the armed one goes straight back, for a
    /// few frames past the cover leaving, then the link dies.
    func armDesktopShrink() {
        guard coverTeardownStarted, !desktopShrinkHeld, !desktopShrinkReleasing,
              let root = desktopRoot, let window = desktopWindow,
              window.bounds.width > 8 else {
            if !shrinkRefusalLogged { shrinkRefusalLogged = true
            LCNavLog("[LCNav] shrink-arm refused: teardown=%@ held=%@ root=%@ window=%@",
                     coverTeardownStarted ? "yes" : "no",
                     desktopShrinkHeld ? "yes" : "no",
                     desktopRoot != nil ? "yes" : "MISSING",
                     desktopWindow != nil ? "yes" : "MISSING") }
            return
        }
        // What stood on the glass first: the presentation
        // reading. A wrapper's model and the old 0.95 both
        // read larger than the system had it (2026-12-20
        // frames: the dock at 0.92-0.93 under the cover,
        // 0.95 after the reassert -- a permanent step even
        // where the one-frame jump is hidden).
        var scale: CGFloat?
        var source = "measured"
        if let rect = desktopShrunkRect {
            scale = min(max(rect.width / window.bounds.width, 0.88), 1.0)
            source = "presentation"
        }
        var cursor: UIView? = root
        while let view = cursor, !(view is UIWindow) {
            let a = view.transform.a, d = view.transform.d
            if a >= 0.85, a < 0.995, abs(a - d) < 0.02 {
                if scale == nil {
                    scale = a
                    source = view === root ? "root-model" : "wrapper-model"
                }
                if view !== root { view.transform = .identity }
                break
            }
            cursor = view.superview
        }
        let held = scale ?? 1.0
        // The still the release stood is what the eye has had
        // since the hand let go; the root takes its geometry
        // whole, translation included, so the two can never
        // disagree by the few points a fresh reading cost.
        let transform = desktopStillTransform
            ?? CGAffineTransform(scaleX: held, y: held)
        if desktopStillTransform != nil { source = "still" }
        desktopShrinkTransform = transform
        root.transform = transform
        desktopShrinkHeld = true
        shrinkGuardFrames = 0
        LCNavLog("[LCNav] shrink-arm: scale=%.3f source=%@ rootInWindow=%@ coverInWindow=%@",
                 transform.a, source,
                 root.window != nil ? "yes" : "no",
                 quarantineCover?.window != nil ? "yes" : "no")
    }

    /// The armed shrink, put back if the teardown reset it;
    /// arms it first where a path reached here unarmed (a
    /// failed card open restoring the cards, say).
    func holdDesktopShrink() {
        if !desktopShrinkHeld { armDesktopShrink(); return }
        guard let root = desktopRoot, let transform = desktopShrinkTransform,
              abs(root.transform.a - transform.a) > 0.001 else { return }
        root.transform = transform
        if !shrinkReassertLogged {
            shrinkReassertLogged = true
            LCNavLog("[LCNav] shrink-arm: root was reset by the teardown, armed transform reasserted")
        }
    }

    /// Back to full size. With a duration it springs there
    /// while the cards leave (damping under 1 a touch, as the
    /// system's own return settles; the model is identity
    /// from the first frame, so nothing can be left shrunk by
    /// a teardown landing mid-spring). Without one it is
    /// identity in the caller's transaction.
    func releaseDesktopShrink(duration: TimeInterval?) {
        // Keyed off what is ON the glass, not the held flag:
        // run #61 frames show the shrunk icons perfectly
        // still for the whole 0.38s exit (dock y634 every
        // frame) then full size in the teardown frame
        // (y660) -- the 0.46s UIView spring either never
        // ran (flag/race) or was swallowed, and teardown
        // dropping the still was the pop. Now: if a still
        // or an armed shrink stands, a bounded display
        // link walks BOTH still-root and live root home
        // itself (no animation system to swallow it), and
        // the still is removed only by that link, at
        // identity, past the cards' teardown.
        let still = desktopStill
        let stillRoot = desktopStillRoot
        let start = stillRoot?.transform ?? desktopStillTransform
            ?? desktopShrinkTransform ?? desktopRoot?.transform ?? .identity
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        guard let duration, duration > 0, still != nil || desktopRoot != nil,
              abs(start.a - 1) > 0.001 || abs(start.tx) > 0.5 || abs(start.ty) > 0.5 else {
            still?.removeFromSuperview()
            desktopStill = nil; desktopStillRoot = nil; desktopStillWallpaper = nil; desktopStillTransform = nil; desktopStillBakedShrink = nil
            desktopRoot?.transform = .identity
            return
        }
        desktopShrinkReleasing = true
        desktopStill = nil; desktopStillRoot = nil; desktopStillWallpaper = nil; desktopStillTransform = nil; desktopStillBakedShrink = nil
        desktopRoot?.transform = start
        LCNavLog("[LCNav] desktop-return: animator from scale=%.3f over %.2fs still=%@",
                 start.a, duration, still != nil ? "yes" : "no")
        HomeDesktopReturn.run(root: desktopRoot, still: still,
                              stillRoot: stillRoot, from: start,
                              duration: duration) { [weak self] in
            self?.desktopShrinkReleasing = false
        }
    }

    /// The opaque still directly under the one blur, above the
    /// live root, visible -- wherever the teardown left things.
    func restandStillUnderBlur() {
        guard let still = desktopStill, let window = desktopWindow else { return }
        still.isHidden = false
        if HomeWallpaperLayer.reassertStillUnderDesktopBlur(still, in: window) {
            LCNavLog("[LCNav] desktop-still: restood under the blur, above the root")
        }
    }

    /// The teardown is starting, in the caller's breath: the
    /// shrink's last reading taken while the system still has
    /// it, and the link told to take the shrink over the
    /// frame the cover leaves. Nothing for the dimming is
    /// registered here, late: its share was stood in the
    /// quarantine, alongside the entrance, before the cards
    /// showed -- a guessed black dropped on at the teardown
    /// was itself a dark frame with nothing to soften.
    func noteCoverTeardownStarting() {
        noteDesktopShrink()
        coverTeardownStarted = true
        // Before the caller tears anything down: the desktop
        // is already shrunk by us when the system lets go,
        // and its still stands under the blur so the frame
        // UIKit resets the root in is never the frame shown.
        armDesktopShrink()
        standDesktopStill()
    }

    /// The root as the render server has it (materials and
    /// glass included, which a drawn copy would lose), at
    /// the armed shrink, directly under the pinned live
    /// blur. Only where the blur really stands in the main
    /// window -- the cards' entrance pinned it there -- so
    /// the still can never land over a cover or the cards,
    /// which are a window above either way.
    /// `sourceIconHidden` false is the desktop's own door at a
    /// card's tap: no zoom hid any icon there, so no copy is
    /// faded over one already in the picture.
    func standDesktopStill(sourceIconHidden: Bool = true) {
        guard desktopStill == nil,
              let root = desktopRoot, let window = desktopWindow,
              root.bounds.width > 8, window.bounds.width > 8 else {
            if desktopStill == nil {
                LCNavLog("[LCNav] desktop-still refused: root=%@ window=%@",
                         desktopRoot != nil ? "yes" : "MISSING",
                         desktopWindow != nil ? "yes" : "MISSING")
            }
            return
        }
        // The geometry the hand was looking at, read now --
        // at the release the root is certainly rendered and
        // certainly where the system shrink has it, which
        // was true of neither by the teardown (a settled
        // full-screen cover can hold the presenter off the
        // glass whole, and a snapshot of an unrendered view
        // has no visible content). The armed transform where
        // a teardown path got here first, else the last sane
        // presentation reading whole (scale AND centre, so
        // an off-centre shrink is not re-centred under the
        // eye), else the measured 0.93 about the centre.
        let transform: CGAffineTransform
        var source = "measured"
        if let armed = desktopShrinkTransform ?? desktopStillTransform {
            transform = armed
            source = "armed"
        } else if let rect = desktopShrunkRect {
            let scale = min(max(rect.width / window.bounds.width, 0.88), 1.0)
            transform = CGAffineTransform(
                a: scale, b: 0, c: 0, d: scale,
                tx: min(max(rect.midX - window.bounds.midX, -40), 40),
                ty: min(max(rect.midY - window.bounds.midY, -40), 40))
            source = "presentation"
        } else {
            // No exact reading: full size, never an invented
            // shrink. Run #61 frames: the still stood ~0.915
            // (dock centre y634/720 vs 660 full) and the eye
            // saw the blurred desktop shrink another ring the
            // frame the hand let go -- a guessed 0.93/clamp
            // below where the live desktop stood. Identity can
            // at worst match a desktop the swipe had already
            // brought nearly home; it cannot shrink it.
            transform = .identity
            source = "identity-no-reading"
        }
        guard let made = HomeWallpaperLayer.makeDesktopStill(
                  root: root, rootTransform: transform, in: window)
        else {
            LCNavLog("[LCNav] desktop-still refused: no snapshot of the root")
            return
        }
        // Opaque whole (wallpaper and shrunk root on black,
        // see the layer): run #59's still was the clear-backed
        // root alone, and the teardown's full-size frame
        // showed straight through its clear parts -- a shield
        // with the flash still in it.
        guard HomeWallpaperLayer.standStillUnderDesktopBlur(made.still, in: window) else {
            LCNavLog("[LCNav] desktop-still refused: blur not in the main window")
            return
        }
        desktopStill = made.still
        desktopStillRoot = made.root
        desktopStillWallpaper = made.wallpaper
        desktopStillTransform = transform
        // The front card names the door this still came
        // through, now, while it is certainly the front one.
        desktopStillBakedShrink = cards.first?.builtInID != nil
            ? Self.bakedBuiltInDesktopShrink : Self.bakedGuestDesktopShrink
        if sourceIconHidden { fadeSourceIconIntoStill(wrapper: made.root, in: window) }
        LCNavLog("[LCNav] desktop-still: opaque, stood under the live blur at scale=%.3f baked=%.3f source=%@ teardown=%@",
                 transform.a, desktopStillBakedShrink ?? Self.bakedGuestDesktopShrink,
                 source, coverTeardownStarted ? "yes" : "release")
    }

    /// Who a card is, as a desktop item id: a built-in's id
    /// already is one; a guest is the icon its standing cover
    /// zoomed out of, checked against the window's own folder
    /// where that is known, else the app's home key in so
    /// many words. One telling for the still's faded-back
    /// icon and for a tapped card noting its zoom source --
    /// two constructions of the same id could only drift.
    func desktopItemID(for card: HomeAppSwitcherCard) -> String? {
        if let builtInID = card.builtInID {
            return builtInID
        }
        guard let app = card.app else { return nil }
        let relative = app.appInfo?.relativeBundlePath
        if let source = LCZoomCoverState.shared.cover?.sourceID,
           relative.map({ source.hasSuffix(":" + $0) }) ?? true {
            return source
        }
        guard let bundle = app.appInfo?.bundleIdentifier(), let relative else {
            return nil
        }
        return "app:\(bundle):\(relative)"
    }

    /// The front app's icon, faded back into its place in
    /// the still, under the one live blur -- iOS 27's own
    /// answer, asked for on device, and the ground tap's
    /// last frame says why. The presentation hides the source
    /// icon while its cover stands, so the still holds an
    /// empty slot; run #66 frames, Settings out of the
    /// cards: the desktop travelled home whole and landed
    /// within a pixel, and the gear was simply not there one
    /// recorded frame and whole the next, the teardown swap
    /// itself. No exit timing can soften an icon that only
    /// exists on one side of the swap; it has to be in the
    /// still before the exit starts.
    ///
    /// So, the breath the still stands -- the hand has let
    /// go, the card is travelling, the blur is up -- the
    /// card's own icon image fades in over the empty slot,
    /// INSIDE the still's wrapper and at the baked shrink
    /// about the window's centre: it stands where the baked
    /// icons round it stand, blurred by the same one layer,
    /// and the exit's wrapper walk then carries it home to
    /// exactly the live icon's rect with no clock of its
    /// own, gone with the still in the swap it no longer
    /// shows in. Only where the desktop swears to the place
    /// (the page showing or the dock): across pages, in a
    /// folder, or with no icon image to hand, nothing is
    /// stood and the slot stays empty as before. The cover
    /// door only, by construction -- the desktop's own door
    /// stands no still, and its icons were never hidden.
    /// Said plainly: a badge the zoom also hid (Sources'
    /// count) is not drawn here and may still arrive with
    /// the live desktop, small; the icon was the flash.
    /// Cost: one image view of an image the card already
    /// holds, one 0.35s alpha fade the render server runs,
    /// no snapshot, no second blur, nothing resident past
    /// the still.
    func fadeSourceIconIntoStill(wrapper: UIView, in window: UIWindow) {
        guard let card = cards.first, let image = card.headerIcon else {
            LCNavLog("[LCNav] still-icon: no front card icon, slot left empty")
            return
        }
        let id = desktopItemID(for: card)
        guard let id, let frame = HomeAppSwitcher.desktopIconFrame?(id),
              frame.width > 8, frame.height > 8,
              window.bounds.contains(CGPoint(x: frame.midX, y: frame.midY)) else {
            LCNavLog("[LCNav] still-icon: no sworn place for %@, slot left empty",
                     id ?? "unknown")
            return
        }
        let shrink = desktopStillBakedShrink
            ?? (card.builtInID != nil ? Self.bakedBuiltInDesktopShrink
                                      : Self.bakedGuestDesktopShrink)
        let centre = CGPoint(
            x: window.bounds.midX + (frame.midX - window.bounds.midX) * shrink,
            y: window.bounds.midY + (frame.midY - window.bounds.midY) * shrink)
        let icon = UIImageView(image: image)
        icon.frame = CGRect(x: centre.x - frame.width * shrink / 2,
                            y: centre.y - frame.height * shrink / 2,
                            width: frame.width * shrink,
                            height: frame.height * shrink)
        icon.contentMode = .scaleAspectFill
        // The desktop's own corner, at the size it stands:
        // the exit scales the wrapper, corner and all, to
        // the live icon's exact shape.
        icon.layer.cornerRadius = frame.width * shrink * CGFloat(HomeDesign.iconCornerFraction)
        icon.layer.cornerCurve = .continuous
        icon.clipsToBounds = true
        icon.isUserInteractionEnabled = false
        icon.alpha = 0
        wrapper.addSubview(icon)
        LCNavLog("[LCNav] still-icon: %@ fading in at %.0f,%.0f %.0fx%.0f (live %.0f,%.0f %.0fx%.0f) under the blur",
                 id, icon.frame.origin.x, icon.frame.origin.y,
                 icon.frame.width, icon.frame.height,
                 frame.origin.x, frame.origin.y, frame.width, frame.height)
        UIView.animate(withDuration: UIAccessibility.isReduceMotionEnabled ? 0 : 0.35,
                       delay: 0, options: [.curveEaseOut]) {
            icon.alpha = 1
        }
    }

    /// Hides, in the caller's transaction, every subview of the
    /// lowest container the cover and the desktop share except
    /// the desktop's own branch, the wallpaper and the one blur
    /// layer -- the cover, any zoom clone/snapshot the system
    /// is animating instead of it, and its dimming view, known
    /// or not -- and re-hides on every display frame until
    /// `endQuarantine`, so a copy the cancelled dismissal adds
    /// or unhides mid-spring never reaches the glass (the link
    /// runs before the frame renders). Exactly one copy of the
    /// app is then visible: the front card, stood at the
    /// driver's held geometry before this is called.
    ///
    /// The ground, same breath: taking the dimming away here
    /// instead of at the teardown would move the measured step
    /// (ground some 0.79-0.87 of its settled brightness while
    /// the cover stood, 2026-12-20 frames) to the release
    /// frame whole. Its share -- 0.17 black, under the stack,
    /// never over a card -- is stood in the very transaction
    /// that hides the dimming, so the release frame keeps the
    /// brightness the hand was looking at, and travelled to
    /// nothing over the entrance's own 0.46s, while the cards
    /// are moving: no standing dim, no pause dark, nothing
    /// left to jump when the teardown lands at rest. Said
    /// plainly: 0.17 is the measured middle of a dimming that
    /// is not uniform over the screen, so a few percent may
    /// still travel visibly on some wallpapers; it cannot step
    /// in one frame any more. Stood here, before the cards
    /// show, or not at all: no share is registered late at
    /// the teardown.
    /// The system's dimming, measured off its own view
    /// instead of guessed: a dark, near-black sibling of
    /// the desktop and the cover (or one level inside it),
    /// its presentation opacity -- an interactive transition
    /// holds the current share there, the model may already
    /// read the end -- times its colour's alpha. The fixed
    /// 0.17 this replaces was the middle of a share that
    /// moves with how far the hand shrank the screen:
    /// 2026-12-20 frames, the ground jumped some 17 percent
    /// lighter in the one release frame from Settings
    /// (dimming near 0.29, share 0.17) and barely moved
    /// from the guest (near 0.15). Nil where no such view
    /// stands, and the old middle then stands in, logged.
    static func dimming(in container: UIView, root: UIView,
                                cover: UIView) -> (view: UIView, alpha: CGFloat)? {
        let exempt = HomeWallpaperLayer.coverHidingExemptViews
        var best: (view: UIView, alpha: CGFloat)?
        var seen = Set<ObjectIdentifier>()
        func read(_ view: UIView) {
            guard seen.insert(ObjectIdentifier(view)).inserted,
                  !view.isHidden, let colour = view.backgroundColor else { return }
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            guard colour.getRed(&red, green: &green, blue: &blue, alpha: &alpha),
                  red < 0.15, green < 0.15, blue < 0.15, alpha > 0.02,
                  view.bounds.width > container.bounds.width * 0.8,
                  view.bounds.height > container.bounds.height * 0.8 else { return }
            let opacity = CGFloat(view.layer.presentation()?.opacity ?? Float(view.alpha))
            let effective = alpha * opacity
            if effective > 0.02, effective < 0.6, effective > (best?.alpha ?? 0) {
                best = (view, effective)
            }
        }
        // Every host on the root's way up to the container,
        // not the container alone: a dimming stood inside the
        // presenting wrapper was invisible to run #59's
        // search AND to its quarantine pass, so a guessed
        // 0.17 share was stood over a dimming still standing
        // (darker in the release frame), travelled away, and
        // the real dimming then left unsoftened at the
        // teardown -- two steps where the hand asked for
        // none. The desktop's own content is never searched:
        // a dark full-size view in there is the person's.
        var hosts: [UIView] = []
        var cursor: UIView? = root.superview
        while let host = cursor {
            hosts.append(host)
            if host === container { break }
            cursor = host.superview
        }
        if !hosts.contains(where: { $0 === container }) { hosts.append(container) }
        for host in hosts {
            for sub in host.subviews {
                if sub === root || root.isDescendant(of: sub) { continue }
                if sub === cover { continue }
                if cover.isDescendant(of: sub) {
                    // A dimming can stand in the cover's own wrapper,
                    // beside it: skipping the wrapper whole (run #62)
                    // searched everywhere but where it stood, so no
                    // share ever stood and the ground jumped lighter
                    // in the release frame. Its children, never the
                    // cover branch itself.
                    for child in sub.subviews
                    where child !== cover && !cover.isDescendant(of: child) {
                        read(child)
                        for grandchild in child.subviews { read(grandchild) }
                    }
                    continue
                }
                if exempt.contains(where: { $0 === sub || $0.isDescendant(of: sub) }) { continue }
                read(sub)
                for child in sub.subviews { read(child) }
            }
        }
        return best
    }

    /// One view hidden by the quarantine, its hidden
    /// state as it stood recorded first so the restore
    /// gives back exactly that. The one step that hides
    /// the cover branch and its siblings alike -- no
    /// pre-hide before the measurements (which recorded
    /// the cover as already hidden and left it so past
    /// the restore), no second hide after the pass.
    func quarantineHide(_ view: UIView, isCoverBranch: Bool) {
        if !quarantined.contains(where: { $0.view.view === view }) {
            quarantined.append((WeakView(view), view.isHidden, isCoverBranch))
        }
        view.isHidden = true
    }

    func quarantine(_ coverView: UIView) {
        guard isViewLoaded, let window = coverView.window,
              let root = window.rootViewController?.view else {
            // Nothing else can be quarantined, but the
            // cover itself still hides -- recorded, so
            // the teardown gives it back as it stood.
            quarantineHide(coverView, isCoverBranch: true)
            return
        }
        func ancestors(of v: UIView) -> [UIView] {
            var out: [UIView] = []; var cur: UIView? = v
            while let c = cur { out.append(c); cur = c.superview }
            return out
        }
        // The shrink's references FIRST, unconditionally: a
        // full-screen cover can take the presenter out of the
        // window, leaving no shared container -- and the old
        // early return then left no root, no cover and no link
        // for the shrink to ever be armed from.
        quarantineCover = coverView
        quarantineCoverProbe?.onWindow = nil
        quarantineCoverProbe?.removeFromSuperview()
        let probe = QuarantineCoverProbe(frame: .zero)
        probe.isHidden = true
        probe.isUserInteractionEnabled = false
        probe.onWindow = { [weak self] window in
            guard window == nil else { return }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.quarantineCover?.window == nil,
                      self.quarantineLink != nil else { return }
                self.quarantineTick()
            }
        }
        coverView.addSubview(probe)
        quarantineCoverProbe = probe
        desktopRoot = root
        desktopWindow = window
        noteDesktopShrink()
        // The ground frozen HERE, in the release's own
        // transaction, not at the teardown half a second
        // later. Frame-measured 2026-12-20 (run #60): the
        // hand held a steady shrunk desktop, the cards
        // travelled over it steady, and some 0.54s after the
        // release the blurred dock jumped 24 of 720 pixels
        // out to full size for exactly one recorded frame,
        // then 20 back -- the teardown frame, still blurred,
        // wallpaper unmoved, only the root's geometry reset
        // by UIKit and reasserted a frame later. The still
        // stood at the teardown did not cover it, and read
        // off the code it could not be trusted to: it was
        // not exempt from the quarantine pass below, whose
        // link hides every non-exempt sibling in the shared
        // container on every display frame until the
        // teardown ends -- where that container is the
        // window, the link hid the shield itself the frame
        // after it stood -- and by then a settled full-screen
        // cover may hold the presenter off the glass, whose
        // snapshot has no visible content at all. At the
        // release the root is rendered, at the geometry the
        // hand left, and the cards stand staged over it,
        // window still hidden until this quarantine whole
        // reveals them in its own transaction: the one blur
        // pinned first (already wanted from the pause, so
        // placement only, its fraction untouched), the opaque
        // still directly under it, exempt below and reasserted
        // by the same bounded link. The cancelled dismissal's
        // spring-back, the teardown's reset and the root's
        // return all happen unseen under one unmoving
        // picture, and the root is armed to that picture's
        // exact transform, so nothing the eye can reach ever
        // changes geometry until the ground tap springs it
        // home. One server snapshot, as before, just earlier.
        HomeWallpaperLayer.pinDesktopBlurForSwitcher(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.42)
        standDesktopStill()
        let rootChain = ancestors(of: root)
        guard let container = ancestors(of: coverView).first(where: { c in
            rootChain.contains(where: { $0 === c })
        }) else {
            LCNavLog("[LCNav] switcher quarantine: no shared container (rootInWindow=%@); shrink guard link only",
                     root.window != nil ? "yes" : "no")
            // No container pass to hide it: the cover
            // branch hides by name, recorded as above.
            quarantineHide(coverView, isCoverBranch: true)
            // The still already stands undimmed here too: the
            // dimming's share travels the same way, or this door
            // keeps the one-frame step the other lost.
            standDimmingShare(captured: nil, hidSibling: false)
            startQuarantineLink()
            return
        }
        quarantineContainer = container
        let foundDimming = Self.dimming(in: container, root: root, cover: coverView)
        capturedDimmingAlpha = foundDimming?.alpha
        let hidSibling = applyQuarantine()
        // The dimming by name, where the container pass could
        // not reach it: hidden in this same transaction as
        // its share below, so the ground neither doubles it
        // nor loses it for a frame.
        if let foundDimming, !foundDimming.view.isHidden {
            hiddenDimming = (WeakView(foundDimming.view), foundDimming.view.isHidden)
            foundDimming.view.isHidden = true
        }
        LCNavLog("[LCNav] switcher quarantine: container=%@ hid=%d sibling=%@ views=%@",
                 NSStringFromClass(type(of: container)), quarantined.count,
                 hidSibling ? "yes" : "no",
                 quarantined.compactMap { $0.view.view.map { NSStringFromClass(type(of: $0)) } }
                     .joined(separator: ","))
        // The share where a dimming was found and taken away,
        // at its measured alpha, or over the opaque still at
        // the frame-measured fallback (`standDimmingShare`).
        // Run #59
        // stood it wherever any sibling was hidden -- a zoom
        // clone was enough -- at a guessed 0.17 where nothing
        // was measured: black dropped on in one frame over a
        // ground that may have lost no dimming at all, which
        // is a flash of our own making. Eased both ways over
        // the entrance's own travel, not eased out: ease-out
        // gave most of the brightness back in the first
        // stretch, while the cards had barely moved.
        standDimmingShare(captured: capturedDimmingAlpha, hidSibling: hidSibling)
        startQuarantineLink()
    }

    /// The system's dimming, let go gradually. Run #62 frames,
    /// native rate: ground 96.1 the frame the hand held, 117.4
    /// the next recorded frame, flat after -- no share stood at
    /// all, because the search found no dimming view (it may
    /// stand in the cover's wrapper, or not be a plain black
    /// view at all) and the old code then refused any share.
    /// But the opaque still under the blur is proof enough: it
    /// is the UNDIMMED desktop (wallpaper plus root), so
    /// whatever the system dimmed is gone the frame it stands.
    /// Measured view where one is found, else the frame-measured
    /// share of that step (96.1/118.1 = 0.186 black; 0.18, never
    /// darker than the hand was looking at), only over a still
    /// -- the desktop's own door stands neither still nor share.
    /// 0.70s ease-in-out from the release frame itself: the
    /// ground lightens continuously to its settled tone while
    /// the cards travel, no one-frame step, no added dark first.
    func standDimmingShare(captured: CGFloat?, hidSibling: Bool) {
        guard dimmingShare == nil else { return }
        guard let alpha = captured ?? (desktopStill != nil ? CGFloat(0.18) : nil) else {
            LCNavLog("[LCNav] switcher dimming: captured=none still=no hidSibling=%@; no share",
                     hidSibling ? "yes" : "no")
            return
        }
        let share = UIView(frame: view.bounds)
        share.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        share.backgroundColor = .black
        share.alpha = min(max(alpha, 0.03), 0.45)
        share.isUserInteractionEnabled = false
        view.insertSubview(share, belowSubview: stackView)
        dimmingShare = share
        LCNavLog("[LCNav] switcher dimming: share=%.3f source=%@ still=%@ hidSibling=%@ fade=0.70 easeInOut",
                 share.alpha, captured != nil ? "measured-view" : "frame-measured",
                 desktopStill != nil ? "yes" : "no", hidSibling ? "yes" : "no")
        UIView.animate(withDuration: 0.70, delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction]) {
            share.alpha = 0
        } completion: { [weak self] _ in
            share.removeFromSuperview()
            if self?.dimmingShare === share { self?.dimmingShare = nil }
        }
    }

    func startQuarantineLink() {
        guard quarantineLink == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(quarantineTick))
        link.add(to: .main, forMode: .common)
        quarantineLink = link
    }

    @objc func quarantineTick() {
        if !quarantineEnded { _ = applyQuarantine() }
        // The shield still standing, visible, directly under
        // the one blur -- checked only while this bounded
        // link already runs, moved only where something
        // (UIKit giving the root back over it, say) actually
        // displaced it. No new link, no per-frame work past
        // the teardown.
        if let still = desktopStill, let window = desktopWindow,
           HomeWallpaperLayer.reassertStillUnderDesktopBlur(still, in: window)
            || still.isHidden {
            still.isHidden = false
            if !desktopStillReassertLogged {
                desktopStillReassertLogged = true
                LCNavLog("[LCNav] desktop-still: displaced or hidden, put back under the live blur")
            }
        }
        // Stage waiters first, whatever else this link
        // guards: the cover out of every window is the
        // release, said by the window fact itself -- not
        // only where `quarantineEnded` also landed, whose
        // absence left waiters queued behind a cover
        // already gone while this link died under them.
        // And bounded: a cover that never leaves releases
        // its waiters past the deadline instead of
        // stranding the ask (and this controller, where a
        // waiter's closure holds it) for good.
        if !stageWaiters.isEmpty {
            if quarantineCover?.window == nil {
                if quarantineEnded { restoreQuarantineSiblings() }
                noteStageReady()
            } else if let queuedAt = stageWaitersQueuedAt,
                      Date().timeIntervalSince(queuedAt) > 3 {
                releaseStageWaitersPastDeadline()
            }
        }
        // The still already standing is the shrink's
        // ground, read whole when it stood; re-measuring
        // the presentation tree every frame for a rect
        // the armed shrink never consults while the still
        // stands was per-frame work for nothing. Only a
        // still that failed to stand leaves the live rect
        // as the fallback, and only then is it re-read.
        guard coverTeardownStarted else {
            if desktopStill == nil { noteDesktopShrink() }
            return
        }
        // Guard only, never the repair: the shrink was armed
        // before the teardown; this puts it back in the same
        // frame if UIKit reset the root, and dies a few
        // frames after the cover is really gone -- bounded,
        // never resident.
        // Never fight a release or a card opening, and never
        // outlive ~3s even if a cover refuses to leave. A card
        // tapped while the cover still stands is not that fight,
        // though (2026-12-21, gestures live from the entrance):
        // its growth is pictures in this window alone, the real
        // open queued behind the teardown, and killing the link
        // for it would stop the quarantine pass mid-teardown —
        // the cover or the system's copy free to show under a
        // card not yet full screen. The link yields to an opening
        // only once the stage is the opening's.
        // One exception whole: while stage waiters stand
        // and the cover is still in a window, this link
        // does not die -- it is their only recheck, and
        // killing it for a release or the tick bound was
        // the stuck open. It only watches then: no shrink
        // held against a release already walking home.
        shrinkGuardTicks += 1
        let waitersHeld = !stageWaiters.isEmpty
            && quarantineCover?.window != nil
        if desktopShrinkReleasing || (isOpeningCard && !coverStillStanding)
            || shrinkGuardTicks > 180 {
            if waitersHeld {
                if !desktopShrinkReleasing { holdDesktopShrink() }
                return
            }
            quarantineLink?.invalidate(); quarantineLink = nil; return
        }
        holdDesktopShrink()
        if quarantineCover?.window == nil {
            shrinkGuardFrames += 1
            if quarantineEnded {
                restoreQuarantineSiblings()
                // The old cover truly out: stage work held
                // at `noteStageReady` runs now, in order.
                if coverStillStanding { noteStageReady() }
            }
            if shrinkGuardFrames >= 4, stageWaiters.isEmpty {
                quarantineLink?.invalidate()
                quarantineLink = nil
                LCNavLog("[LCNav] shrink-arm: cover gone, guard link stopped, held=%@",
                         desktopShrinkHeld ? "yes" : "no")
            }
        }
    }

    func restoreQuarantineSiblings() {
        quarantineSignature = []
        guard let container = quarantineContainer, container is UIWindow else { return }
        // One no-animation commit: siblings back in the
        // same transaction that takes the blur off where
        // the caller does both, never a frame of restored
        // desktop under blur still standing (or the
        // reverse) -- the repeated-open desktop flash.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in quarantined where !entry.isCoverBranch {
            entry.view.view?.isHidden = entry.wasHidden
        }
        CATransaction.commit()
        quarantined.removeAll { !$0.isCoverBranch }
    }

    /// One pass: hide every non-exempt subview of the container
    /// not already recorded. True where a sibling besides the
    /// cover's own branch was hidden this pass or an earlier one.
    @discardableResult
    func applyQuarantine() -> Bool {
        guard let container = quarantineContainer, let cover = quarantineCover,
              let window = container as? UIWindow ?? container.window,
              let root = window.rootViewController?.view else {
            return quarantined.contains { !$0.isCoverBranch }
        }
        let unchanged = container.subviews.count == quarantineSignature.count
            && zip(container.subviews, quarantineSignature)
                .allSatisfy { ObjectIdentifier($0.0) == $0.1 }
        // The recorded branches standing hidden is the
        // whole test: the cover inside its hidden branch
        // needs no hidden state of its own, and asking
        // for one re-swept every frame.
        if unchanged,
           quarantined.allSatisfy({ $0.view.view?.isHidden != false }) {
            return quarantineHidSibling
        }
        let exempt = HomeWallpaperLayer.coverHidingExemptViews
        for sub in container.subviews {
            if sub === root || root.isDescendant(of: sub) { continue }
            // Our own shield, never the system's copy: hiding
            // it here was the one-frame full-size desktop.
            if sub === desktopStill { continue }
            if exempt.contains(where: { $0 === sub || $0.isDescendant(of: sub) }) { continue }
            quarantineHide(sub,
                           isCoverBranch: sub === cover || cover.isDescendant(of: sub))
        }
        quarantineSignature = container.subviews.map(ObjectIdentifier.init)
        quarantineHidSibling = quarantined.contains { !$0.isCoverBranch }
        return quarantineHidSibling
    }

    /// The teardown is done: the link stops hiding first
    /// (`quarantineEnded`) -- a card tapped next presents a
    /// fresh cover in that window, and nothing here may hide
    /// it -- while it guards the shrink a few frames past the
    /// cover really leaving, and every view of ours that
    /// is still standing gets its own hidden state back. The
    /// system's transition views are gone with their container
    /// by now; a cover branch or a container sibling somehow
    /// still in place stays hidden rather than reappearing over
    /// the cards, and is given back only when the switcher
    /// itself is torn down (`tearDown`).
    func endQuarantine() {
        quarantineEnded = true
        guard coverTeardownStarted else {
            quarantineLink?.invalidate(); quarantineLink = nil
            restoreQuarantineSiblings()
            if !stageWaiters.isEmpty { noteStageReady() }
            return
        }
        holdDesktopShrink()
        // The abe78f2 race, closed: completion can report
        // while SwiftUI still has the cover in the window.
        // The link is NOT killed here then -- it stops itself
        // a few frames after the cover really leaves, and
        // restores the siblings only then. Nothing here hides
        // anything any more (`quarantineEnded`), so a fresh
        // cover a tapped card presents is never touched.
        if quarantineCover?.window == nil {
            restoreQuarantineSiblings()
            if !stageWaiters.isEmpty { noteStageReady() }
            if quarantineLink == nil { return }
        } else {
            LCNavLog("[LCNav] shrink-arm: teardown reported with cover still in window; guard link kept")
            startQuarantineLink()
        }
    }

    /// Every quarantined view still alive back as it stood --
    /// the switcher is going, so a cover that somehow survived
    /// its teardown is the stage's again, never left hidden.
    func restoreQuarantine() {
        quarantineSignature = []
        quarantineLink?.invalidate()
        quarantineLink = nil
        quarantineCoverProbe?.onWindow = nil
        quarantineCoverProbe?.removeFromSuperview()
        quarantineCoverProbe = nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in quarantined { entry.view.view?.isHidden = entry.wasHidden }
        if let hiddenDimming { hiddenDimming.view.view?.isHidden = hiddenDimming.wasHidden }
        CATransaction.commit()
        quarantined = []
        hiddenDimming = nil
        quarantineContainer = nil
        quarantineCover = nil
        // The switcher is going and the cover with it:
        // queued stage work is answered here, never left
        // behind a link this teardown just killed.
        if !stageWaiters.isEmpty { noteStageReady() }
    }

    /// The stack drawn in under the finger: the front card's
    /// edge follows at three quarters of the travel past the
    /// first few points, never more than 92 points of it
    /// showing, the cards behind keeping their off-edge order.
    /// Let go armed and `beginEntrance` carries it from exactly
    /// here to the centre; let go any other way and it retreats.
    func updatePeek(travel: CGFloat) {
        guard isPeeking, !entranceBegun else { return }
        if let lastPeekTravel, abs(travel - lastPeekTravel) < 0.01 {
            return
        }
        lastPeekTravel = travel
        // Continuous from the finger's first points: travel
        // maps to how far the stack has slid in from the
        // left, how large the cards stand (a little over stack
        // size at first, shrinking to it as the hand reaches in), and how soft
        // the ground is, all on the one progress. The pause
        // haptic only locks what the hand already holds;
        // nothing stands whole at it.
        let progress = min(max((travel - 4) / 150, 0), 1)
        let eased = progress * progress * (3 - 2 * progress)
        // Past the first stretch the stack keeps following the
        // finger toward the centre instead of stopping a third
        // of the way in; the entrance takes it from wherever
        // the hand lets go.
        let follow = max(travel - 154, 0) * 0.75
        materializeNearCards()
        applyPeek(shift: eased * 170 + follow, scale: 1.18 - 0.18 * eased)
        HomeWallpaperLayer.scrubDesktopBlur(progress: eased)
    }

    func applyPeek(shift: CGFloat, scale: CGFloat) {
        for (index, card) in cards.enumerated() {
            let cardScale = card.stackScale * scale
            card.transform = CGAffineTransform(scaleX: cardScale, y: cardScale)
                .concatenating(CGAffineTransform(
                    translationX: offLeftOffset(for: card, index: index) + shift, y: 0))
        }
    }

    func retreatPeek(then: @escaping () -> Void) {
        isPeeking = false
        UIView.animate(withDuration: 0.24, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState]) {
            self.applyPeek(shift: 0, scale: 1.18)
        } completion: { _ in then() }
    }

    init(entries: [Entry], coverStanding: Bool,
         sourceRect: CGRect?, centredIndex: Int = 0) {
        // Entries arrive last-opened last; the stack reads the
        // other way, newest in front.
        let ordered: [Entry] = Array(entries.reversed())
        cards = ordered.map { entry in HomeAppSwitcherCard(entry) }
        coverStillStanding = coverStanding
        self.sourceRect = sourceRect
        // Where the stack comes to rest, in the stack's own one
        // number and on a card exactly -- never between two, so
        // the name, the snap and the swipe up all read the state
        // a drag of that many cards would have left, because it
        // is that state. Set before the entrance's first frame
        // is stood, so the entrance simply travels to it: from
        // inside an app the front card shrinks from the picture
        // the hand held straight to its place at the right in
        // the one spring it always took, the card before it in
        // from the left to the centre, no second motion laid
        // over the first and nothing standing centred only to
        // be moved again. Clamped to the cards there are: the
        // one card is centred whichever door raised it.
        drag = CGFloat(min(max(centredIndex, 0), max(cards.count - 1, 0)))
            * Self.dragPerCard
        super.init(nibName: nil, bundle: nil)
        // The guest still this leaving asked for lands
        // behind the entrance: heard here, before any face
        // materialises, so no arrival falls between the
        // handed-in copy and the observer.
        stillInstalledObserver = NotificationCenter.default
            .addObserver(forName: Notification.Name("LCGuestStillInstalled"),
                         object: nil, queue: .main) { [weak self] note in
                guard let self,
                      let uuid = note.userInfo?["dataUUID"] as? String,
                      let generation = (note.userInfo?["generation"]
                          as? NSNumber)?.uint64Value
                else { return }
                self.guestStillInstalled(dataUUID: uuid,
                                         generation: generation)
            }
        materializeNearCards()
    }

    deinit {
        if let stillInstalledObserver {
            NotificationCenter.default
                .removeObserver(stillInstalledObserver)
        }
    }

    /// A guest still landed while the cards stand: the
    /// matching card swaps its previous leaving's copy for
    /// this leaving's bitmap in place -- the front card
    /// first of all, whose handed-in picture is the frame
    /// the hand held, a leaving behind the one it just
    /// made. A card showing a fresh or live picture of a
    /// window still on stage keeps it whole; the still is
    /// for the hidden card that window becomes.
    private func guestStillInstalled(dataUUID: String,
                                     generation: UInt64) {
        for (index, card) in cards.enumerated()
        where card.decorated?.dataUUID == dataUUID {
            if card.swapGuestStill(generation: generation) {
                LCNavLog("[LCNav] switcher %@ card still swapped dataUUID=%@ gen=%llu",
                         index == 0 ? "front" : "back",
                         dataUUID, generation)
            }
            return
        }
    }

    /// Faces for the cards the glass can show, and no
    /// others: the settled card, the two peeking strips
    /// behind it (the third back shows a point or two of
    /// edge, under the card in front of it), the one
    /// leaving to the right, and the front card always --
    /// it shrinks off the full screen at the entrance and
    /// its icon fades back into the desktop still, wherever
    /// the stack comes to rest. Two cards of reach either
    /// way, read off the drag, so a card walking in has its
    /// face a whole step before its strip widens. Asked on
    /// the drag's own clock -- the raising, the peek, the
    /// pan, the snap's target, a swipe-away's new centre --
    /// never inside an animation block, where a picture
    /// added would have its layout animated in; a card
    /// already faced answers with one flag read.
    func materializeNearCards() {
        if tiled {
            for card in cards { card.materializeFace() }
            return
        }
        let centre = drag / Self.dragPerCard
        for (index, card) in cards.enumerated()
        where index == 0 || abs(CGFloat(index) - centre) <= 2 {
            card.materializeFace()
        }
    }

    /// The stack answers touches only while the hand is free:
    /// once committed — a card growing into its app, or the
    /// ground tapped for home — the stack stops answering and
    /// the switcher's own root view takes the touch, so no
    /// second answer lands on a switcher already leaving and
    /// nothing falls through to the app underneath. Never
    /// while a cover merely stands under the cards.
    func updateStackInteraction() {
        if isViewLoaded { stackView.isUserInteractionEnabled = !(isOpeningCard || handCommitted); tileScrollView.isUserInteractionEnabled = !(isOpeningCard || handCommitted) }
    }

    /// Work that touches the stage, now where no cover stands,
    /// else queued behind its teardown — the gesture that asked
    /// for it has already been answered on the glass either way.
    func whenStageReady(_ label: String, _ work: @escaping () -> Void) {
        guard coverStillStanding else { work(); return }
        if stageWaiters.isEmpty { stageWaitersQueuedAt = Date() }
        stageWaiters.append(work)
        // The recheck that releases these the frame the
        // cover leaves -- and bounds the wait if it never
        // does. Never queued behind a link already dead.
        startQuarantineLink()
        LCNavLog("[LCNav] switcher stage-wait: %@ queued behind cover teardown (%.2fs in, %d waiting)",
                 label, Date().timeIntervalSince(raisedAt), stageWaiters.count)
    }

    /// A committed hand with no growth to show — the ground
    /// tapped, a small window's restore: committed from here so
    /// nothing answers twice, its stage work now or queued.
    /// Said plainly: queued, the cards stand still for the
    /// teardown's remainder rather than leaving over a cover
    /// still springing back (the unified exit walks a desktop
    /// shrink and still that only exist once it is gone, and
    /// starting it early is the entrance flash returning) —
    /// but the tap is honoured without being asked for again,
    /// where it used to be swallowed whole.
    func commitToStage(_ label: String, _ work: @escaping () -> Void) {
        handCommitted = true
        updateStackInteraction()
        whenStageReady(label, work)
    }

    /// The cover is gone (`HomeAppSwitcher.enableInteraction`):
    /// the queued stage work runs in the order the hand asked
    /// for it. The gestures were never waiting — this only
    /// releases what they committed.
    func noteStageReady() {
        // True exit, not a report of one: the teardown
        // completion can land while SwiftUI still has the
        // old cover in the window (the quarantine link
        // already knows this race), and stage work run
        // then raised the next presentation over a cover
        // still leaving -- its dismissal the new cover's
        // scan then found. Queued work waits until the
        // quarantined cover is out of every window; the
        // quarantine tick says so the frame it leaves.
        if coverStillStanding, quarantineCover?.window != nil {
            LCNavLog("[LCNav] switcher stage-ready held: old cover still in window")
            startQuarantineLink()
            return
        }
        let wasStanding = coverStillStanding
        coverStillStanding = false
        let waiting = stageWaiters
        stageWaiters = []
        stageWaitersQueuedAt = nil
        LCNavLog("[LCNav] switcher stage ready: cover was %@, %.2fs after cards raised, %d queued action(s) running",
                 wasStanding ? "standing" : "never standing",
                 Date().timeIntervalSince(raisedAt), waiting.count)
        for work in waiting { work() }
    }

    /// The bounded end of a stage wait: the cover never
    /// left, so the queued work runs anyway -- each open
    /// re-reads its chain and dismisses a doomed suffix
    /// itself, and a stuck ask is worse than that read.
    /// Only past the deadline, said in the log.
    func releaseStageWaitersPastDeadline() {
        guard !stageWaiters.isEmpty else { return }
        LCNavLog("[LCNav] switcher stage-wait: deadline, %d queued action(s) released over a cover still in window",
                 stageWaiters.count)
        coverStillStanding = false
        let waiting = stageWaiters
        stageWaiters = []
        stageWaitersQueuedAt = nil
        for work in waiting { work() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The blurred ground is not here at all: it is the one
        // live layer in the main window under this clear one,
        // already standing from the haptic. No frozen backdrop
        // either -- every producer handed nil (a window snapshot
        // is the model tree at full screen), so the chain is gone.
        stackView.frame = view.bounds
        stackView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // The travelling cards, for the ground's presentation
        // hit test (see HomeAppSwitcherStackView).
        stackView.cardsProvider = { [weak self] in self?.cards ?? [] }
        view.addSubview(stackView)
        if tiled {
            tileEntranceView.frame = view.bounds
            tileEntranceView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(tileEntranceView)
            tileScrollView.frame = tileEntranceView.bounds
            tileScrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            tileScrollView.showsHorizontalScrollIndicator = false
            tileScrollView.decelerationRate = .fast
            tileScrollView.alwaysBounceHorizontal = true
            tileEntranceView.addSubview(tileScrollView)
        }

        // A tap on the ground goes home. On the stack view, which is
        // the whole ground, and only for touches that land on it
        // itself: a card's own tap is the card's.
        groundTap.addTarget(self, action: #selector(groundTapped))
        groundTap.delegate = self
        stackView.addGestureRecognizer(groundTap)
        if tiled { tileScrollView.addGestureRecognizer(groundTap) }

        // Sideways is the stack's, wherever the finger lands, ground
        // or card; mostly vertical on a card is that card's swipe
        // up. Each pan's own should-begin gate says which, so
        // whichever UIKit asks first, the wrong one fails and the
        // right one begins.
        if !tiled {
            stackPan.addTarget(self, action: #selector(stackPanned(_:)))
            stackPan.delegate = self
            stackPan.maximumNumberOfTouches = 1
            stackView.addGestureRecognizer(stackPan)
        }

        // Oldest in first, so the newest stands on top of the stack
        // and each card covers the one behind it but for its
        // peeking strip, as iOS stacks them.
        let backToFront: [HomeAppSwitcherCard] = Array(cards.reversed())
        for card in backToFront {
            card.onTap = { [weak self] card in self?.open(card) }
            card.onSwipeAway = { [weak self] card, velocity in
                self?.swipeAway(card, velocity: velocity)
            }
            if tiled { tileScrollView.addSubview(card) } else { stackView.addSubview(card) }
        }
        // Whole at once, never faded up: from an edge pause the
        // frozen picture has to cover the spring-back from the
        // first frame, and a view fading in would show it through
        // the whole fade. The blur, the dim and the cards are the
        // entrance; this view's alpha is the dismiss fade's
        // alone, and a fresh controller stands whole.
    }

    // MARK: The stack's mathematics (crafterm/swiftui-app-switcher, MIT)

    /// The exponential the stack stands on: a card far behind
    /// barely moves, the one leaving accelerates away.
    static func curveX(_ t: CGFloat) -> CGFloat {
        CGFloat(pow(1.8, Double(t) / 20))
    }

    /// Card `index`'s offset from the stack's anchor at this
    /// drag, in card units first: 0 settled at the anchor,
    /// negative behind, positive leaving to the right. The
    /// anchor itself travels with the drag (see `anchorShift`):
    /// centred under the newest card settled, the tuning's
    /// left margin under any older card settled, interpolated
    /// across the first step between them. Behind
    /// the anchor it is the demo's exponential whole, refitted
    /// to a 402-point phone and read in its own 50-point step
    /// whatever the finger's step is, then scaled whole so
    /// the card one behind stands the tuning's peeking offset
    /// from the settled card — 30 points by default, where
    /// the unscaled curve put it 63 back and the settled
    /// card's whole 60-point margin was peeking strip. The
    /// rest crowd to a rim behind it, each strip narrower
    /// than the one in front, as iOS stacks them. Leaving,
    /// the exponential is what threw the card off the finger,
    /// so there the card travels with the finger one to one
    /// at the anchor plus a gentle square that lands it, one
    /// card on, 275 points right of the settled card, reached
    /// at under two and a half times the finger at the very
    /// end instead of ten. Coming back from the right rides
    /// the same line in reverse, so it settles onto the
    /// finger instead of arriving ahead of it.
    func stackOffset(index: Int, drag: CGFloat) -> CGFloat {
        let place = drag / Self.dragPerCard - CGFloat(index)
        if place <= 0 {
            // The unscaled curve's one-behind offset, the
            // scale's denominator: curveX(100) - curveX(150).
            let peekScale = tuning.switcherPeekWidth / 63.24
            return (Self.curveX(150 + place * 50) - Self.curveX(150)) * peekScale
        }
        return Self.dragPerCard * place + 115 * place * place
    }

    /// In front at full size, a touch smaller the further
    /// behind — three hundredths a card back, never below
    /// 0.94 — read off how far behind the anchor the card
    /// stands in card units, not off its points of offset:
    /// the peeking offset is the tuning's to narrow, and the
    /// scale gradient must not narrow with it.
    static func stackScale(behind: CGFloat) -> CGFloat {
        max(0.94, 1 - 0.03 * max(behind, 0))
    }

    var maxDrag: CGFloat {
        CGFloat(max(cards.count - 1, 0)) * Self.dragPerCard
    }

    /// Past either end the stack gives, against a band: the excess
    /// through x / (1 + x / 120), so it always moves a little and
    /// never far, and the snap on release has somewhere to spring
    /// back from.
    func rubberBanded(_ raw: CGFloat) -> CGFloat {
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

    /// The settled card's left margin where an older card
    /// stands settled — the tuning's `switcherLeftMargin`
    /// slider, named 42 points on a 402-point phone and scaled
    /// by the screen's width, clamped inside the room the
    /// card leaves so no screen or slider stands it off either
    /// edge. This is also every card's base frame x
    /// (`positionCards`): the frame never travels, the anchor
    /// does, in the transform beside the stack offset.
    var settledLeftMargin: CGFloat {
        guard let metrics else { return 0 }
        let room = max(view.bounds.width - metrics.pictureSize.width, 0)
        // Scaled by the screen against the 402-point phone the
        // slider is named on, not by the card's width: through
        // the card, the card-width slider quietly moved this
        // margin too, and the two sliders could not be set
        // apart. At the defaults the two scalings agree to a
        // fraction of a point (42 either way on a 402 phone).
        return min(max(tuning.switcherLeftMargin
                       * view.bounds.width / 402, 0), room)
    }

    /// How far right of its base frame the whole stack stands
    /// at this drag, so the anchor interpolates with the drag
    /// instead of standing at the margin under every card:
    /// drag 0, the newest card settled, the anchor is the
    /// screen's centre — settled x (screen width − card
    /// width) / 2, a shift of that less the margin; drag one
    /// step or more, an older card settled, the shift is
    /// nothing and the settled card stands at the slider's
    /// margin whole; between, the shift lets go linearly
    /// across the first step, on the drag's own clock, so a
    /// finger walking the second card in walks the anchor
    /// left with it and the snap springs both together.
    /// Rubber-banded below 0 the newest card is still the
    /// settled one and the anchor stays centred under it.
    /// Read in `applyStack` alone, so every `layoutStack` —
    /// pan frame, snap, entrance, swipe-away, a failed open's
    /// restore — moves anchor and cards in the one transform
    /// write, and the peeking offset, scale and dim, all read
    /// off the card's place behind the anchor, keep their
    /// distances from the settled card exactly. A departing
    /// card is not laid out again and keeps the shift it
    /// flew with, where the finger left it.
    var anchorShift: CGFloat {
        guard let metrics else { return 0 }
        let room = max(view.bounds.width - metrics.pictureSize.width, 0)
        let centred = room / 2
        let walked = min(max(drag / Self.dragPerCard, 0), 1)
        return (centred - settledLeftMargin) * (1 - walked)
    }

    /// One card where the stack puts it. The offset is clamped for
    /// display alone — the curve sends a card two cycles gone
    /// thousands of points right, and a shadowed card that far out
    /// is work nobody sees; a screen and a card past the edge is
    /// already nowhere. Only the centred card's title shows,
    /// cross-fading through nothing halfway between two cards, as
    /// iOS keeps one name over the stack.
    func applyStack(to card: HomeAppSwitcherCard, index: Int,
                    anchor: CGFloat? = nil) {
        let offset = stackOffset(index: index, drag: drag)
            + (anchor ?? anchorShift)
        let limit = view.bounds.width + (metrics?.pictureSize.width ?? 0)
        card.stackOffsetX = min(max(offset, -limit), limit)
        card.stackScale = Self.stackScale(
            behind: CGFloat(index) - drag / Self.dragPerCard)
        card.applyCardTransform()
        let fromCentre = abs(drag - CGFloat(index) * Self.dragPerCard)
        // The name cross-fades as it always has; the icon never
        // goes. A card at or right of the centre keeps its icon
        // whole, one behind fades the further left it stands —
        // seven tenths a card back, four two back — and never
        // under 0.35, so the stack's rim still says whose it is.
        let behind = max(0, CGFloat(index) - drag / Self.dragPerCard)
        card.setHeaderAlpha(max(0, 1 - fromCentre / (Self.dragPerCard / 2)),
                            icon: max(0.35, 1 - 0.30 * behind))
        // The card itself dims leftwards too, a black share
        // over the picture as iOS dims its back cards: 0.16 a
        // card back, 0.32 two, never over 0.38. The picture
        // stays opaque and the shadow constant, so the icon
        // and name keep exactly the alphas above.
        card.setBodyDim(min(0.38, 0.16 * behind))
    }

    func layoutStack() {
        if tiled { return }
        // One anchor for the whole stack: it reads the
        // margin and the drag, the same for every card,
        // and a pan frame re-asked it per card.
        let anchor = anchorShift
        for (index, card) in cards.enumerated() {
            applyStack(to: card, index: index, anchor: anchor)
        }
    }

    // MARK: Entrance and exit

    /// Stood at the entrance's first frame, and the entrance
    /// moving: a layout landing between the two (the window sized
    /// as it is shown) must stand the cards back at that first
    /// frame, never at their settled places for one visible beat.
    var entrancePrepared = false
    var entranceBegun = false

    /// The entrance's first frame, stood while the window is
    /// still hidden (`HomeAppSwitcher.present`). No stacked card
    /// fades in from nothing — a fade over a frozen screen is
    /// the flash this entrance is built to not have; the tiled
    /// cards are the one exception, fading in whole as one
    /// layer (`standAtEntranceStart`). From inside an app the
    /// front card stands whole and opaque exactly over the picture
    /// the finger paused on, its title the only thing
    /// withheld (a title at that scale would stand huge; its
    /// shadow stands constant, continuing the system's own
    /// halo round the held screen), and the
    /// frozen picture under it is that same screen, unmoved and
    /// unblurred: the first frame on the glass is the screen as
    /// the pause left it. Every other card, and every card from
    /// the desktop — where no app stands full screen to shrink
    /// from, so nothing may pop into being over the icons either —
    /// stands wholly off the left edge, further out the further
    /// back, to travel in as iOS's stack assembles. Every card's
    /// frame is already the settled one; only transforms travel.
    func prepareEntrance() {
        view.layoutIfNeeded()
        entrancePrepared = true
        standAtEntranceStart()
    }

    func standAtEntranceStart() {
        if tiled {
            for card in cards {
                card.stackOffsetX = 0
                card.stackScale = 1
                card.setHeaderAlpha(1, icon: 1)
                card.setBodyDim(0)
                card.applyCardTransform()
            }
            // The whole row as one layer, a touch small and
            // not yet there: `beginEntrance` fades and grows
            // it the rest of the way in one short ease, no
            // card travelling on its own clock. Reduce Motion
            // stands it settled, as the stack does.
            if UIAccessibility.isReduceMotionEnabled {
                tileEntranceView.alpha = 1
                tileEntranceView.transform = .identity
            } else {
                tileEntranceView.alpha = 0
                tileEntranceView.transform =
                    CGAffineTransform(scaleX: 0.96, y: 0.96)
            }
            return
        }
        if UIAccessibility.isReduceMotionEnabled {
            layoutStack()
            return
        }
        let anchor = anchorShift
        for (index, card) in cards.enumerated() {
            // Settled first, so the entrance starts from known
            // numbers and its animation can simply put the card
            // back where the stack has it.
            applyStack(to: card, index: index, anchor: anchor)
            if index == 0, let sourceRect, sourceRect.width > 8, card.bounds.width > 8 {
                // The picture, not the card, is what stood on the
                // screen: scale so the picture is the source's
                // width, then translate so the picture's centre is
                // the source's centre.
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
                card.setHeaderAlpha(0, icon: 0)
            } else {
                card.transform = CGAffineTransform(scaleX: card.stackScale, y: card.stackScale)
                    .concatenating(CGAffineTransform(
                        translationX: offLeftOffset(for: card, index: index), y: 0))
            }
        }
    }

    /// A translation that puts the card wholly past the left edge,
    /// shadow and all, further out the further back it stands, so
    /// the stack arrives in order rather than as one slab. Read
    /// off the centre and the bounds the layout just set, never a
    /// fraction of the screen guessed against them: a card a
    /// sliver on the glass at the first frame is a sliver that
    /// was not on the frozen screen.
    func offLeftOffset(for card: HomeAppSwitcherCard, index: Int) -> CGFloat {
        let half = card.bounds.width / 2 * max(card.stackScale, 0.5)
        return -(card.center.x + half + 40) - CGFloat(min(index, 6)) * 36
    }

    /// The motion, in the transaction that shows the first
    /// frame (`HomeAppSwitcher.revealCards` flushes, then
    /// this):
    /// the front card shrinks continuously from the paused picture
    /// (or travels in from the left, from the desktop) into its
    /// place, the cards behind come in from the left a beat apart,
    /// and the ground blurs and darkens under all of it on the
    /// same clock — the blur's effect animated, never the effect
    /// view's alpha, over a frozen picture that never moved, so
    /// the ground is the screen going soft as the cards leave it,
    /// not a second picture faded over the first.
    func beginEntrance() {
        guard entrancePrepared, !entranceBegun else { return }
        entranceBegun = true
        LCNavLog("[LCNav] switcher gestures live: entrance begun, cover %@, stack/swipe/tap answer now",
                 coverStillStanding ? "still standing (stage work queues)" : "none")
        // The ground, taken over without a seam: the very layer
        // the pause haptic raised, pinned to the front of the
        // main window so the cover's teardown under the cards
        // cannot carry it off — same instance, material, dim and
        // fade, nothing swapped or stacked, so no deep-then-light
        // of ours. Only a door that never paused fades it in
        // here, on the entrance's clock. What remains the
        // system's: it dims the presenting desktop under a
        // cancelled dismissal and gives it back at the teardown,
        // and a live blur samples that share too.
        HomeWallpaperLayer.pinDesktopBlurForSwitcher(
            duration: UIAccessibility.isReduceMotionEnabled ? 0.18 : 0.42)
        if tiled {
            // One light fade-and-grow for the whole row, over
            // well before the blur settles: entering the
            // background is a soft arrival, never the cards
            // popping in whole over a ground still travelling.
            // Interaction stays live through it — the scroll,
            // a card tap and the ground tap all answer from
            // the first frame, and the exit slides the scroll
            // view inside this shell, so leaving mid-entrance
            // composes with the fade instead of cutting it.
            if UIAccessibility.isReduceMotionEnabled {
                tileEntranceView.alpha = 1
                tileEntranceView.transform = .identity
            } else {
                UIView.animate(withDuration: 0.26, delay: 0,
                               options: [.curveEaseOut,
                                         .allowUserInteraction,
                                         .beginFromCurrentState]) {
                    self.tileEntranceView.alpha = 1
                    self.tileEntranceView.transform = .identity
                }
            }
            return
        }
        if UIAccessibility.isReduceMotionEnabled { return }
        let anchor = anchorShift
        for (index, card) in cards.enumerated() {
            // Damping 1.0, one segment: from where the hand held
            // it straight to its card, monotone, no overshoot to
            // settle back from. 0.90 overshot a little on its
            // own, on top of the spring-back the freeze now hides.
            // Every card's shadow stands constant from its first
            // frame (see the card itself) and travels with the
            // card's own transform: nothing here animates a
            // shadow's opacity or radius, so no ring can spread
            // -- a gaussian shadow's visible edge walks outward
            // only while its opacity rises, which is what fading
            // one in, in this spring or after landing, did on
            // device. Deleting the shadow whole was not asked
            // for and left its own ring: frame-measured, the
            // held screen carries the system's soft dark halo,
            // and a shadowless card taking over in one frame
            // took that whole halo away at once. Constant from
            // the takeover frame, the card's shadow simply
            // continues it.
            // No delay on the front two cards -- the one the
            // finger held and the centred one it settles
            // beside: a beat of stillness there is the whole
            // entrance reading late. The stagger is only for
            // the stack assembling behind them.
            UIView.animate(withDuration: index == 0 ? 0.52 : 0.50,
                           delay: Double(min(max(index - 1, 0), 6)) * 0.03,
                           usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) {
                self.applyStack(to: card, index: index, anchor: anchor)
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
    /// The ground tapped: the stack whole off the left edge —
    /// a screen and a margin, so a stack dragged right leaves
    /// wholly too — with the blur's effect and the dim taken
    /// down in the same animation, the desktop coming back
    /// sharp as the cards go. The stack view alone moves, so
    /// every card keeps its place in the stack on the way out.
    func leaveLeftTargetX() -> CGFloat {
        // A fixed screen-and-a-margin was the four-card flash:
        // dragged to the oldest card, the cards gone to the right
        // stand clamped in one pile a screen out, and sliding
        // the stack left by a fixed amount carried that pile
        // back onto the glass — then the teardown cut a card
        // still half on it. Cards already wholly past the right
        // edge stay gone, and the travel is read off the
        // rightmost card actually showing, shadow and all, so
        // everything seen leaves whole and nothing unseen
        // returns.
        var rightmost = view.bounds.width
        for card in cards {
            let half = card.bounds.width / 2 * card.stackScale
            let left = card.center.x + card.stackOffsetX - half
            if left >= view.bounds.width {
                card.isHidden = true
            } else {
                rightmost = max(rightmost, card.center.x + card.stackOffsetX + half)
            }
        }
        return -(rightmost + 56)
    }

    // MARK: The ground tap, one animator

    /// The exit's one animator, held only while it runs: it
    /// carries the cards, the desktop layers, the dimming
    /// share and the still's crossfade on the system's own
    /// clock, so no display link scrubs a progress of ours
    /// and no frame forces a layout to defend geometry the
    /// animator already owns. Its completion is the
    /// teardown's door, exactly where the link's last tick
    /// stood.
    var exitAnimator: UIViewPropertyAnimator?

    /// One desktop layer the exit walks home, from the rect it
    /// measurably stood at on the glass when the ground was
    /// tapped -- never from a record of where it was supposed
    /// to stand. Its own bounds are stood whole once, before
    /// the animator starts; centre and scale then travel as
    /// the animator's own animatable properties, which a
    /// layout pass has no per-frame chance to re-frame under.
    struct ExitLayer {
        weak var view: UIView?
        let name: String
        let bounds: CGRect
        let fromRect: CGRect
        let toRect: CGRect
    }

    /// Cards left, desktop home, still crossfaded, share
    /// gone: one `UIViewPropertyAnimator`, one duration, one
    /// ease-in-out, so none can run ahead of the others (see
    /// dismiss). The blur is not scrubbed here at all: it is
    /// handed back to its owner (`HomeWallpaperLayer`) to
    /// travel down on this same duration and curve, the door
    /// every other exit already uses -- the fraction, the
    /// folder's returning share and the final clear are that
    /// layer's own truth, never a number this exit walks by
    /// hand. Teardown only in the animator's completion, at
    /// identity. A desktop never shrunk interpolates identity
    /// to identity -- the desktop door neither shrinks nor
    /// darkens.
    func beginUnifiedExit(duration: TimeInterval, completion: @escaping () -> Void) {
        // One exit per controller: dismiss nils its hold and
        // disables the window's interaction in the breath
        // that asks for this, so a second ask has no door;
        // refused rather than stopping an animator whose
        // completion is the teardown.
        guard exitAnimator == nil else { return }
        // No guard link may answer this exit: it could hide the
        // still (no longer `desktopStill` below), reassert a
        // shrink, or restand anything mid-travel. Stage
        // waiters are the exception: their link only watches
        // for the cover leaving (and its deadline) while
        // they stand, and killing it stranded their ask.
        if stageWaiters.isEmpty || quarantineCover?.window == nil {
            quarantineLink?.invalidate(); quarantineLink = nil
        }
        let stackToX = leaveLeftTargetX()
        // Frame-proven on device under ff13322 (2026-12-20
        // recording, measured): the cards had moved one pixel
        // and the blurred dock was already at its full-size
        // place (icon centre y639 of 720 at rest, y663 the
        // first exit frame, flat after), the blur still whole.
        // Every candidate was a way the exit could disagree
        // with the glass: a recorded transform written over
        // the wrapper that stood there, a still restood above
        // the root (or made fresh) swapping the visible
        // desktop for another geometry, an insert into the
        // main window provoking the layout pass that re-frames
        // the root view under its transform and unshrinks it
        // visually. Nothing is inserted, moved, made or
        // swapped here, and no record is read: every desktop
        // layer actually standing in the main window -- the
        // still's wrapper and the live root, whichever of them
        // the eye has, in whichever order the teardown left
        // them -- is measured where it stands (presentation
        // layers, bounds inflation and all) and walked from
        // exactly that rect to the window's. A layer already
        // full size interpolates full to full; the shrunk one
        // the eye is looking at can only arrive gradually, on
        // the cards' own progress. The log names each layer's
        // measured rect, so one device log says outright which
        // layer had been lying.
        // Log-convicted 2026-12-20, under the measured-layers
        // exit above: desktop-still scale=1.000, and at the tap
        // still and root both 402x874 at scale 1.0 -- yet the
        // icons under the cards stood shrunk and jumped big in
        // the teardown frame. The shrink is in the still's
        // CONTENT: snapshotView of a root the system zoom was
        // holding shrunk baked that shrink into the picture,
        // so no view geometry ever showed it and 1-to-1 was an
        // exit that never moved. Frame-measured: dock centre
        // y639 of 720 under the cards against y663 full size,
        // centre 360 -- (639-360)/(663-360) = 0.921, other
        // frames to 0.93; 0.925 stands for it, said plainly as
        // a measurement of this system. So a cover-sourced
        // still's wrapper (the icons alone; the wallpaper in
        // the composite never moves) walks to the window
        // enlarged by 1/0.925 about its centre, on this same
        // progress: at the last frame the baked icons stand
        // exactly where the live desktop's do, and removing
        // the still changes nothing. The desktop's own door
        // stands no still and is never enlarged; the live root
        // still walks to the window plain.
        // The number this still was stood under (guest 0.914,
        // built-in 0.925; see the constants), never re-read
        // off a stack the hand may have changed since.
        let bakedShrink = desktopStillBakedShrink
            ?? (cards.first?.builtInID != nil ? Self.bakedBuiltInDesktopShrink
                                              : Self.bakedGuestDesktopShrink)
        let coverStill = desktopStill != nil
            && (coverTeardownStarted || quarantineCover != nil || sourceRect != nil)
        var layers: [ExitLayer] = []
        var stillAligned = false
        var layerLog: [String] = []
        if let window = desktopWindow {
            func measure(_ view: UIView?, _ name: String, to toRect: CGRect,
                         fromOverride: CGRect? = nil) {
                guard let view, view.window === window, !view.isHidden,
                      view.bounds.width > 8, view.bounds.height > 8,
                      let rect = HomeAppSwitcher.presentationRect(of: view, in: window)
                else {
                    layerLog.append("\(name)=absent")
                    return
                }
                let scale = rect.width / window.bounds.width
                guard scale >= 0.70, scale <= 1.05, rect.height > 8 else {
                    layerLog.append(String(format: "%@=refused %.3f", name, scale))
                    return
                }
                layers.append(ExitLayer(view: view, name: name,
                                        bounds: view.bounds,
                                        fromRect: fromOverride ?? rect,
                                        toRect: toRect))
                layerLog.append(String(
                    format: "%@ rect=%.0f,%.0f %.0fx%.0f scale=%.3f bounds=%.0fx%.0f tf=%.3f to=%.0f,%.0f %.0fx%.0f",
                    name, rect.origin.x, rect.origin.y, rect.width, rect.height,
                    scale, view.bounds.width, view.bounds.height, view.transform.a,
                    toRect.origin.x, toRect.origin.y, toRect.width, toRect.height))
            }
            // The still only where it really stands visible in
            // the window; a hidden or displaced one is nobody's
            // desktop and is left exactly where it is until the
            // final transaction takes it away.
            let stillTo: CGRect
            if coverStill {
                let width = window.bounds.width / bakedShrink
                let height = window.bounds.height / bakedShrink
                stillTo = CGRect(x: window.bounds.midX - width / 2,
                                 y: window.bounds.midY - height / 2,
                                 width: width, height: height)
            } else {
                stillTo = window.bounds
            }
            measure(desktopStill?.isHidden == false ? desktopStillRoot : nil,
                    "still", to: stillTo)
            // The still's wallpaper home on this same progress.
            // Run #66 frames, Settings: icons landed within a
            // pixel and the ground still flashed, because the
            // still's wallpaper stood at the built-in cover's
            // screen zoom -- measured exactly 1.04 of the live
            // wallpaper the frame before the swap (the live
            // layer had come back to 1.0 under the cards at
            // the teardown), a four-percent shrink of the
            // whole picture in the one teardown frame. A guest
            // cover zooms the wallpaper the same way now, and the
            // live layer stands back at rest under the cards at
            // its teardown too, so its copy walks home from the
            // same 1.04; the desktop door stands no still at all.
            measure(desktopStill?.isHidden == false ? desktopStillWallpaper : nil,
                    "wallpaper", to: window.bounds)
            // The live root walked from where the still's
            // CONTENT stands, not where the root itself was
            // measured. Under the cards the root stands full
            // size (log-proven #66: root scale 1.0) while the
            // still's baked icons stand shrunk, so the old
            // exit could only crossfade in its last 0.14s,
            // when the two docks finally met -- stacking the
            // whole snapshot-glass-to-live-glass change onto
            // the same frames as the blur's last sharpening
            // (#68 frames: dock gradient 1.86 to 5.87 over
            // the final five recorded frames, cards already
            // gone -- the dock flash, no frame stepping and
            // no geometry left wrong). The root is under an
            // opaque still here, so standing it at the baked
            // rect in this breath shows nothing; both then
            // travel the same rect on the same animator, icons
            // and dock aligned the whole way, and the still
            // can become the live desktop from the exit's
            // middle on, under blur still whole enough to
            // hide the material.
            var rootFrom: CGRect?
            if coverStill, let still = layers.first(where: { $0.name == "still" }) {
                let r = still.fromRect
                let w = r.width * bakedShrink, h = r.height * bakedShrink
                rootFrom = CGRect(x: r.midX - w / 2, y: r.midY - h / 2,
                                  width: w, height: h)
            }
            stillAligned = rootFrom != nil
            measure(desktopRoot, "root", to: window.bounds, fromOverride: rootFrom)
        }
        let still = desktopStill
        still?.alpha = 1
        // Whether this exit's still may crossfade into the
        // live desktop: only where both the still and the
        // live root really stood in the window and are being
        // walked home together. The desktop's own door stands
        // no still, so it never fades anything.
        let stillCrossfades = still != nil
            && layers.contains(where: { $0.name == "still" })
            && layers.contains(where: { $0.name == "root" })
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        desktopShrinkReleasing = true
        desktopStill = nil; desktopStillRoot = nil; desktopStillWallpaper = nil; desktopStillTransform = nil; desktopStillBakedShrink = nil
        // A dimming share still travelling (ground tapped
        // inside its 0.70s) joins this animator too, from the
        // alpha on the glass -- never cut off at the teardown
        // as a step.
        let share = dimmingShare
        if let share {
            share.alpha = CGFloat(share.layer.presentation()?.opacity ?? Float(share.alpha))
            share.layer.removeAllAnimations()
        }
        LCNavLog("[LCNav] switcher exit: measured layers %.2fs cardsTo=%.0f crossfade=%@ baked=%@ %@",
                 duration, stackToX,
                 stillCrossfades ? "still-to-live" : "none",
                 coverStill && layers.contains(where: { $0.name == "still" })
                     ? String(format: "%.3f", bakedShrink) : "none",
                 layerLog.joined(separator: " | "))
        // Any layout the tap provoked runs once, here, before
        // the measured geometry is stood: a window re-framing
        // its root view under a transform is answered in this
        // breath, before anything renders, and the stand below
        // is then the last word. No frame after this forces a
        // layout or rewrites a bound -- centre and transform
        // are the animator's properties from here, and nothing
        // in the exit dirties the desktop window's layout
        // again (no insert, no resize, no bounds written).
        desktopWindow?.layoutIfNeeded()
        // The first frame on the glass, stood whole in this
        // breath: every layer at its measured rect -- bounds
        // whole, centre and scale from the rect -- whatever
        // transform or frame produced it, so the animator
        // starts from exactly the frame the hand was looking
        // at. The stack stands where it stands (identity;
        // only this exit ever transforms it).
        if let window = desktopWindow {
            for layer in layers {
                guard let view = layer.view, view.window === window else { continue }
                if view.bounds != layer.bounds {
                    view.bounds = layer.bounds
                }
                let mid = CGPoint(x: layer.fromRect.midX, y: layer.fromRect.midY)
                if let superview = view.superview, superview !== window {
                    view.center = superview.convert(mid, from: window)
                } else {
                    view.center = mid
                }
                view.transform = CGAffineTransform(
                    scaleX: layer.fromRect.width / layer.bounds.width,
                    y: layer.fromRect.height / layer.bounds.height)
            }
        }
        // The one animator. Centre and scale interpolating
        // under its ease is the old rect interpolation whole:
        // a rect's centre and size both travelled linearly in
        // the eased progress, which is centre and transform
        // travelling in that same progress. The stack whole
        // off the left edge, the share to nothing, on the
        // same clock.
        let animator = UIViewPropertyAnimator(duration: duration, curve: .easeInOut) {
            [weak self] in
            guard let self else { return }
            stackView.transform = CGAffineTransform(translationX: stackToX, y: 0)
            if tiled { tileScrollView.transform = stackView.transform }
            if let window = desktopWindow {
                for layer in layers {
                    guard let view = layer.view, view.window === window else { continue }
                    let mid = CGPoint(x: layer.toRect.midX, y: layer.toRect.midY)
                    if let superview = view.superview, superview !== window {
                        view.center = superview.convert(mid, from: window)
                    } else {
                        view.center = mid
                    }
                    view.transform = CGAffineTransform(
                        scaleX: layer.toRect.width / layer.bounds.width,
                        y: layer.toRect.height / layer.bounds.height)
                }
            }
            share?.alpha = 0
        }
        // The material, which no geometry can land. The
        // 2026-12-20 guest recording, frame-measured: the
        // exit stood settled, then the still swapped for the
        // live desktop in one frame, and aligning the baked
        // icons on the live ones did not lower the dock's
        // difference at all -- an enlarged snapshot's glass
        // is not the live glass refracting the wallpaper
        // under it, and that pop stands on its own. So the
        // still crossfades into the live desktop standing
        // under it ALIGNED with it (the root walked from the
        // baked rect, above), starting where the scrubbed
        // exit started it -- raw 0.30 aligned, the last
        // 0.14s unaligned -- as this same animator's delayed
        // block: one alpha on a view already standing, no
        // snapshot, no second blur, nothing resident. A
        // delayed block ends with the animator, so the
        // aligned fade now lands at the teardown instead of
        // raw 0.78; it is a fade the whole way, never a swap,
        // and the still it removes at the end is already at
        // nothing. Only where both layers were measured home
        // together; a still with no live root under it keeps
        // the old hard swap, which at least never fades to a
        // hole.
        if stillCrossfades, let still {
            let fadeStart: CGFloat = stillAligned
                ? 0.30
                : (duration > 0 ? CGFloat(max(0, 1 - 0.14 / duration)) : 0)
            animator.addAnimations({ still.alpha = 0 }, delayFactor: fadeStart)
        }
        animator.addCompletion { [weak self] _ in
            guard let self else { completion(); return }
            exitAnimator = nil
            // The final transaction whole: the live root,
            // untouched under the still for the whole travel,
            // takes identity (and its window's frame, if UIKit
            // re-framed it under a transform meanwhile) in the
            // same breath the still leaves. The blur is its
            // owner's to clear at its travel's end, on this
            // same duration; nothing here writes its fraction.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            if let root = desktopRoot {
                root.transform = .identity
                if let window = desktopWindow, root.superview === window {
                    root.frame = window.bounds
                }
            }
            still?.removeFromSuperview()
            CATransaction.commit()
            desktopShrinkReleasing = false
            LCNavLog("[LCNav] switcher exit: landed, desktop identity, teardown now")
            completion()
        }
        exitAnimator = animator
        animator.startAnimation()
        // The blur down on the exit's own duration and curve,
        // by its owner's door: the pinned layer travels to
        // nothing and clears whole there, a standing folder's
        // share returning on the same travel, exactly as the
        // Reduce Motion exit already asks. Asked in the same
        // breath the animator starts, so cards, desktop and
        // blur leave together; no fraction is read or written
        // here.
        HomeWallpaperLayer.setDesktopBlur(false, duration: duration)
    }

    /// The handoff's own remains, taken down whole:
    /// touch observer off its window, overlay and
    /// growth shadow out of whichever hierarchy they
    /// stand in, retain let go. Idempotent; every
    /// terminal path runs it.
    func cleanupHandoff() {
        if let observer = handoffTouchObserver {
            observer.view?.removeGestureRecognizer(observer)
            observer.onTouch = nil
            handoffTouchObserver = nil
        }
        openingGrowthDoneWork = nil
        handoffOverlay?.removeFromSuperview()
        handoffOverlay = nil
        handoffGrowthShadow?.removeFromSuperview()
        handoffGrowthShadow = nil
        Self.handoffRetain[ObjectIdentifier(self)] = nil
        handoffTransferredToMainWindow = false
        handoffDissolveStarted = false
        isOpeningCard = false
    }

    /// Every card's picture dropped and everything swiped away
    /// closed, so no picture, card or half-closed app outlives
    /// the window.
    func tearDown() {
        // Mid-handoff at the transfer's own dismiss, the
        // overlay, shadow, observer and retain are the
        // handoff still standing in the main window --
        // cleaning them here would take the still down
        // in the breath it was transferred to survive.
        // Every other tearDown is terminal for the
        // handoff too, and cleans it whole.
        if handoffTransferDismissInFlight {
            handoffTransferDismissInFlight = false
        } else {
            cleanupHandoff()
        }
        // Unanimated exits (an app whole on the glass, a peek
        // retreated) give the desktop back in this same
        // transaction; a spring already carrying it home is
        // left to land -- its model is identity already.
        if desktopShrinkHeld { releaseDesktopShrink(duration: nil) }
        if !handoffTransferredToMainWindow {
            desktopStill?.removeFromSuperview()
            desktopStill = nil
        }
        desktopStillRoot = nil
        desktopStillWallpaper = nil
        desktopStillTransform = nil
        desktopStillBakedShrink = nil
        restoreQuarantine()
        for card in departing {
            card.dropPicture()
            card.closeCard()
        }
        departing = []
        for card in cards {
            card.dropPicture()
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
        // A screen that changed shape: a shrink (and the still
        // stood at it, taken down by the release) measured on
        // the old one is nobody's geometry any more.
        if laidOutSize != .zero, desktopShrinkHeld { releaseDesktopShrink(duration: nil) }
        laidOutSize = view.bounds.size
        metrics = makeMetrics()
        drag = min(max(drag, 0), maxDrag)
        positionCards()
        layoutStack()
        // A screen that changed shape after the entrance was stood
        // but before it moved — the window sized as it is shown,
        // above all — gets that first frame stood again at the new
        // size, not the settled stack for one visible beat.
        if entrancePrepared, !entranceBegun {
            standAtEntranceStart()
        }
    }

    func makeMetrics() -> Metrics {
        let size = view.bounds.size
        let safe = view.safeAreaInsets
        let header = HomeAppSwitcherCard.headerHeight + HomeAppSwitcherCard.headerGap
        // Room over and under the card for the ground to be tapped, and
        // for a card swiped up to have somewhere to go.
        let available = max(size.height - safe.top - safe.bottom - header - 56, 120)
        let aspect = size.width / size.height
        let width = min((size.width * tuning.switcherCardShare).rounded(), available * aspect)
        let picture = CGSize(width: width, height: (width / aspect).rounded())
        let cardHeight = header + picture.height
        return Metrics(pictureSize: picture, cardHeight: cardHeight,
                       // A header icon's height above centre, icon,
                       // name and card together: one frame moves.
                       top: max(safe.top + 8, (size.height - cardHeight) / 2
                                - (HomeAppSwitcherCard.headerHeight - 1)))
    }

    /// Every card the same base frame, at the older settled
    /// card's left margin (`settledLeftMargin` — the tuning's
    /// 42 points on a 402-point phone, scaled by the card's
    /// own width and clamped inside the room it leaves); the
    /// stack is transforms, and the anchor's travel toward
    /// the centre under the newest card is the transform's
    /// `anchorShift`, written by `layoutStack` on the drag's
    /// clock rather than by re-framing transformed cards
    /// here. This runs where the screen changed shape alone,
    /// and the `layoutStack` beside it restands the shift at
    /// the new size in the same breath.
    func positionCards() {
        guard let metrics else { return }
        if tiled {
            let spacing: CGFloat = 16
            let width = metrics.pictureSize.width
            let inset = max((view.bounds.width - width) / 2, 16)
            for (index, card) in cards.enumerated() {
                card.frame = CGRect(x: inset + CGFloat(index) * (width + spacing),
                                    y: metrics.top, width: width,
                                    height: metrics.cardHeight)
                card.stackOffsetX = 0
                card.stackScale = 1
                card.setHeaderAlpha(1, icon: 1)
                card.setBodyDim(0)
                card.applyCardTransform()
            }
            tileScrollView.contentSize = CGSize(
                width: inset * 2 + CGFloat(cards.count) * width
                    + CGFloat(max(cards.count - 1, 0)) * spacing,
                height: view.bounds.height)
            let centred = min(max(Int((drag / Self.dragPerCard).rounded()), 0),
                              max(cards.count - 1, 0))
            tileScrollView.contentOffset = CGPoint(
                x: CGFloat(centred) * (width + spacing), y: 0)
            return
        }
        let frame = CGRect(x: settledLeftMargin,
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
        gestureRecognizer === groundTap ? (touch.view === stackView || touch.view === tileScrollView) : true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is HomeHandoffTouchObserver
            || other is HomeHandoffTouchObserver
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
    @objc func stackPanned(_ gesture: UIPanGestureRecognizer) {
        switch gesture.state {
        case .began:
            // A committed hand is shielded at touch-down; a pan
            // somehow already recognised answers nothing more.
            guard !isOpeningCard, !handCommitted else { return }
            // Less the travel recognition already spent, or the
            // curve — steep where a card leaves — would jump the
            // stack by that much on the first changed frame.
            dragAtPanStart = drag - gesture.translation(in: stackView).x
            // A snap or an entrance still running would keep the
            // presentation where it was headed while the finger
            // writes the model; the finger wins whole.
            for card in cards { card.layer.removeAllAnimations() }
            materializeNearCards()
            layoutStack()
        case .changed:
            drag = rubberBanded(dragAtPanStart + gesture.translation(in: stackView).x)
            materializeNearCards()
            layoutStack()
        case .ended:
            snap(velocity: gesture.velocity(in: stackView).x)
        case .cancelled, .failed:
            snap(velocity: 0)
        default:
            break
        }
    }

    func snap(velocity: CGFloat) {
        guard !cards.isEmpty else { drag = 0; return }
        let raw = (drag + velocity * 0.12) / Self.dragPerCard
        let index = min(max(Int(raw.rounded()), 0), cards.count - 1)
        // The spring leaves at the throw's own speed, read in
        // drag points, the space the finger was moving the
        // stack through -- less the rubber band's share where
        // the drag stands past either end, where the stack
        // itself was already moving slower than the finger.
        let excess = drag < 0 ? -drag : max(drag - maxDrag, 0)
        let band = 1 + excess / 120
        let stackVelocity = velocity / (band * band)
        let throwVelocity = springVelocity(
            throw: stackVelocity, over: CGFloat(index) * Self.dragPerCard - drag)
        drag = CGFloat(index) * Self.dragPerCard
        materializeNearCards()
        if UIAccessibility.isReduceMotionEnabled {
            UIView.animate(withDuration: 0.18) { self.layoutStack() }
            return
        }
        UIView.animate(withDuration: 0.45, delay: 0, usingSpringWithDamping: 0.85,
                       initialSpringVelocity: throwVelocity,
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
    @objc func groundTapped() {
        guard !isOpeningCard, !handCommitted else { return }
        // Read at execution, never at the tap: queued behind a
        // cover's teardown, the zoom window standing at the tap
        // is that very cover, home and gone by the time this runs.
        commitToStage("ground tap home") { [weak self] in
            let zoomWindow = DecoratedAppSceneViewController.lc_zoomPresentedWindow()
            LCNavLog("[LCNav] switcher ground tapped: zoom window behind=%@",
                     zoomWindow != nil ? "yes, closing it home" : "no, desktop already")
            HomeAppSwitcher.dismiss(animated: true) {
                zoomWindow?.lc_closeFullScreenWithZoom(animated: true, completion: {})
            }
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
    func open(_ card: HomeAppSwitcherCard) {
        guard !isOpeningCard, !handCommitted else { return }
        card.materializeFace()
        // One line per card tap, naming the door it then takes
        // (the grow, no-growth and small-restore lines below):
        // a tap whose cards simply vanished reads here as the
        // path that took them, not as a guess.
        LCNavLog("[LCNav] switcher card tapped: builtIn=%@ terminated=%@ maximized=%@ coverStanding=%@ entrance=%@",
                 card.builtInID ?? "no",
                 card.terminatedUUID ?? "no",
                 card.decorated?.isMaximized == true ? "yes" : "no",
                 coverStillStanding ? "yes" : "no",
                 entranceBegun ? "begun" : "not begun")
        // Opened by this tap, so the newest card from here: the
        // desktop's cards centre it, and a pause inside it
        // centres the app this one was chosen over.
        HomeAppSwitcher.noteCardOpened(guestUUID: card.app?.appUUID ?? card.terminatedUUID,
                                       builtInID: card.builtInID)
        if let id = card.builtInID {
            LCNavLog("[LCNav] switcher built-in card tapped: %@ opener=%@",
                     id, HomeAppSwitcher.builtInOpener != nil ? "set" : "MISSING")
            // Before any waiter registers inside the growth:
            // a previous session's on-screen entry must not
            // answer this tap standing at registration.
            HomeAppSwitcher.beginBuiltInOpen(id: id)
            // Grown from the card where a picture can grow; the
            // screen itself arrives unanimated under the full
            // screen picture, never by way of the desktop or its
            // icon. No picture (or Reduce Motion) keeps the
            // ordinary icon zoom whole.
            if grow(card,
                    then: { HomeAppSwitcher.builtInOpener?(id, true) ?? false },
                    registerSettled: { onOutcome in
                        HomeAppSwitcher.waitForBuiltInOpen(id: id, onOutcome)
                    }) {
                return
            }
            // No picture to grow is not a reason to take the
            // cards down on a promise: the screen is asked
            // for first, under the cards exactly as a grown
            // card asks, and only an accepted open takes the
            // switcher down. A refused one leaves the cards
            // standing and answering -- dismissing first and
            // asking after was the road where a refusal (no
            // window, a chain that could not present) left
            // nothing but the desktop, with no card to tap
            // again and no failure ever shown.
            commitToStage("built-in card open, no growth") { [weak self] in
                let accepted = HomeAppSwitcher.builtInOpener?(id, false) ?? false
                if accepted {
                    HomeAppSwitcher.dismiss(animated: false)
                } else {
                    self?.handCommitted = false
                    self?.updateStackInteraction()
                }
            }
            return
        }
        if let terminatedUUID = card.terminatedUUID {
            // A cap-terminated guest: no window stands to grow
            // into or bring forward, and a fresh launch has no
            // settled signal to hand a grown still to, so no
            // growth -- the cards down whole first, then the
            // ordinary icon-zoom launch through
            // AppLaunchCoordinator, forgotten where it lands
            // (HomeAppSwitcher.relaunchTerminatedGuest).
            LCNavLog("[LCNav] switcher terminated card tapped: uuid=%@ relaunch=no-grow", terminatedUUID)
            commitToStage("terminated card relaunch") {
                HomeAppSwitcher.dismiss(animated: false) {
                    HomeAppSwitcher.relaunchTerminatedGuest(uuid: terminatedUUID)
                }
            }
            return
        }
        guard let uuid = card.app?.appUUID else { return }
        // The launch-form setting decides before the growth
        // does: a background window re-formed small by a newer
        // setting must not grow its card to the glass, and one
        // re-formed maximized must. The bring funnel asks
        // again and finds the same decision standing.
        card.decorated?.lc_applyLaunchFormSettingForReopen(from: "card")
        // A full-screen window grows from its card the same way:
        // the one way back on stage still runs whole — dead
        // check, return to stage, cover, strips — only its cover
        // arrives unanimated under the grown picture instead of
        // zooming out of the desktop icon. The system's zoom
        // cannot be handed the card as its source (its source is
        // the real SwiftUI icon, in another window), so the card
        // is the entrance and the system keeps everything after
        // it, edge swipes home included. A small or split window
        // keeps its own restore: its place is a window on the
        // desktop, not the full screen, and growing its card to
        // the glass would promise a full screen it is not.
        // The icon this window's cover zooms from and shrinks
        // back into, noted afresh at the tap where the desktop
        // can swear to its place -- the page showing, another
        // page whole, or the dock (`iconIsOnShowingPage`
        // answers a plain Bool for exactly those, nil for a
        // folder's or an unknown icon, whose zoom source
        // nobody can name). The tap-time note this replaces
        // was the icon door's alone: an app first raised from
        // its card, a banner or a small window had no source
        // noted, so its cover was refused, it showed plain
        // with no edge swipe, and there was no icon for an
        // edge swipe home to shrink into. A nil answer keeps
        // whatever the icon door last noted, untouched.
        if let decorated = card.decorated, decorated.isMaximized,
           let app = card.app,
           let bundle = app.appInfo?.bundleIdentifier() {
            // The landing modelled at the tap: on the page
            // showing or plainly another page, the source
            // is this icon and the cover records which
            // landing it owes. A folder's or unknown icon
            // (nil) clears whatever source an earlier tap
            // noted -- stale, it zoomed this cover from
            // another place whole.
            if let itemID = desktopItemID(for: card),
               HomeCrossPageClose.iconIsOnShowingPage?(itemID) != nil {
                LCZoomCoverState.shared.noteSource(
                    itemID, bundleId: bundle,
                    relativeBundlePath: app.appInfo?.relativeBundlePath)
            } else {
                LCZoomCoverState.shared.clearSource(
                    bundleId: bundle,
                    relativeBundlePath: app.appInfo?.relativeBundlePath)
            }
        }
        if let decorated = card.decorated, decorated.isMaximized,
           grow(card, then: {
               decorated.lc_nextZoomOpenUnanimated = true
               decorated.lc_nextZoomOpenFromCard = true
               // The bring's own verdict is the open's synchronous
               // signal: false (dead, gone, no scene) fails the
               // handoff in this breath instead of at a deadline.
               return MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: uuid, from: nil)
           }, registerSettled: { onOutcome in
               // Set before `openReal` runs (the handoff registers
               // first): the settled report can land inside that
               // call, from any terminal open path (zoom finish,
               // plain restore, dismissal, exit -- see
               // `lc_onOpenSettled`).
               decorated.setOpenSettledHandler(onOutcome)
               return { decorated.setOpenSettledHandler(nil) }
           }) {
            return
        }
        commitToStage("small/split card restore") {
            HomeAppSwitcher.dismiss(animated: false) {
                _ = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: uuid, from: nil)
            }
        }
    }

    /// The opaque ground a card's live app can mount under at
    /// the tap itself: the desktop still directly under the
    /// one pinned live blur, both in the main window above
    /// the root and its transition container, neither taking
    /// a touch. A cover door stood that still at the release
    /// already (it is what hid the teardown); the desktop's
    /// door stands it now, one server snapshot of the desktop
    /// exactly as the blur was sampling it, icons whole, so
    /// the ground's pixels do not change -- only what can
    /// change unseen under it does. False where no still can
    /// stand: the open then keeps the old order whole, the
    /// app raised only once the picture is the screen,
    /// rather than a sharp app round a growing card.
    func standGroundForCardOpen() -> Bool {
        if desktopStill == nil {
            if desktopWindow == nil, let scene = view.window?.windowScene,
               let main = scene.windows.first(where: {
                   $0 !== view.window && $0.rootViewController != nil
                       && $0.windowLevel == .normal && !$0.isHidden
               }) {
                desktopWindow = main
                desktopRoot = main.rootViewController?.view
            }
            standDesktopStill(sourceIconHidden: coverTeardownStarted
                              || quarantineCover != nil || sourceRect != nil)
        }
        guard let still = desktopStill, let window = desktopWindow else {
            LCNavLog("[LCNav] card-handoff: NO opaque ground, live app waits for the growth (old order)")
            return false
        }
        still.isHidden = false
        HomeWallpaperLayer.reassertDesktopBlur()
        _ = HomeWallpaperLayer.reassertStillUnderDesktopBlur(still, in: window)
        guard still.superview === window else { return false }
        // And the whole ground into THIS window, at its back,
        // before the app is asked for -- the tap flash taken
        // out by construction (see `moveDesktopGround`): a
        // level above the window the cover is presented into,
        // no insertion order, display link or commit of the
        // system's can put the live app round the growing
        // card, and no guard of ours races it any more (#87's
        // clock and #88's runloop observer are both gone).
        // Where the move refuses, the old order whole: the
        // app waits for the picture to be the screen.
        return HomeWallpaperLayer.moveDesktopGround(still: still, toBackOf: view)
    }

    /// The card into its app, iOS's way, with what this can
    /// honestly reach: a copy of the card's own picture, stood
    /// exactly where the card stands on the glass this instant
    /// (presentation layers, so a card tapped mid-spring is met
    /// where it is), grown to the full screen while the rest of
    /// the stack and the card's name go, its corners squaring as
    /// it grows, the real app mounting under the opaque
    /// ground in parallel (`standGroundForCardOpen`). The
    /// picture stands until the real window or screen reports
    /// how its open settled (`registerSettled`: standing, from
    /// the guest's zoom finish or plain restore or a built-in's
    /// screen appearing; or ended without standing, from a
    /// dismissal, a close, an exit, a disappearance -- every
    /// terminal path reports at its source, and `openReal`'s
    /// own false is the synchronous refusal beside them), and
    /// only then, growth landed too, does this window go,
    /// unanimated, live picture where the still one stood. No
    /// deadline retries the open and no fixed grace holds the
    /// still past those two signals: a path that cannot report
    /// is fixed at that path, not papered over here. Said
    /// plainly: the still can stand a beat at the full screen
    /// while the guest resumes, and a guest whose screen
    /// changed while it was away swaps pictures at that one
    /// frame, as iOS's own snapshot does.
    /// False, nothing touched, with no picture to grow, a
    /// picture not the screen's shape, or Reduce Motion -- and
    /// where no ground can stand, the old order whole: the app
    /// raised only once the picture is the screen.
    func grow(_ card: HomeAppSwitcherCard,
                      then openReal: @escaping () -> Bool,
                      registerSettled: @escaping (@escaping (Bool, String) -> Void) -> () -> Void) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled,
              view.bounds.width > 8, view.bounds.height > 8,
              let copy = card.growthPictureCopy(screenSize: view.bounds.size)
        else {
            // No growth to show: the caller dismisses unanimated
            // and opens by the ordinary door, which on the glass
            // is the cards simply disappearing. Said out loud,
            // with the reason, so that path is never mistaken
            // for a tap the stack misrouted.
            LCNavLog("[LCNav] switcher card grow refused: reduceMotion=%@ picture=%@",
                     UIAccessibility.isReduceMotionEnabled ? "yes" : "no",
                     card.picture == nil ? "none" : "wrong shape")
            return false
        }
        let start = card.pictureRect(in: view)
        guard start.width > 24, start.height > 24 else {
            LCNavLog("[LCNav] switcher card grow refused: start rect %.0f,%.0f %.0fx%.0f too small",
                     start.origin.x, start.origin.y,
                     start.width, start.height)
            return false
        }
        isOpeningCard = true
        openingGrowthDone = false
        openingFastForwarded = false
        openingGrowthDoneWork = nil
        handoffOverlay = nil
        handoffGrowthShadow = nil
        handoffDissolveStarted = false
        handoffTransferredToMainWindow = false
        let tappedAt = Date()
        // The opaque ground first, before anything moves: the
        // live app mounts under it in parallel with the growth
        // below (2026-12-21, run #86 on device: card tapped,
        // app on the glass, swiped and nothing answered for a
        // beat, Sources named). Read off the code that was not
        // the passthrough failing -- the blur and still take no
        // touches, the window's nil hit test is UIKit's door
        // below -- it was the ORDER: the app was not even asked
        // for until the 0.46 growth's completion, then the
        // mount and its poll, so a hand landing in that whole
        // stretch (the spring reads full screen well before
        // its completion) was routed to this window's shield,
        // and a touch is its first window's for its whole life:
        // held and swiped, it could never reach the app, at
        // any later clock. No grace or dissolve tuning can fix
        // a touch that landed before the app existed; the app
        // has to exist, hit-testable under the picture, from
        // the tap. The still+blur ground is what makes that
        // invisible -- cover, host and decoder all change
        // under one opaque picture the eye already had. Where
        // no ground stands, `askHandoff` below waits for the
        // growth's landing, the old order whole.
        let groundStood = standGroundForCardOpen()
        // The bar back while the card grows, on the growth's own
        // 0.46, as iOS brings it in over the app arriving -- not
        // at the handoff, where it would land whole on a screen
        // already live. An open that fails and puts the cards back
        // fades it away again there.
        HomeAppSwitcher.setStatusBarHidden(false, duration: 0.46)
        // The stack stops answering for the committed growth
        // alone (`updateStackInteraction`); the root view takes
        // the touch, and the teardown landing mid-growth cannot
        // re-enable it — `noteStageReady` never touches it.
        updateStackInteraction()

        // The full screen, scaled down onto the card: one
        // transform to animate to identity, the picture at its
        // natural size inside, so nothing is resized at the
        // bounds on the way.
        let overlay = UIView(frame: view.bounds)
        overlay.clipsToBounds = true
        overlay.isUserInteractionEnabled = false
        overlay.backgroundColor = UIColor(white: 0.13, alpha: 1)
        copy.frame = overlay.bounds
        copy.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        overlay.addSubview(copy)
        let scale = start.width / view.bounds.width
        overlay.layer.cornerCurve = .continuous
        // The card's own radius on the glass at the tap, in
        // layer units divided by the scale. Where it ends is
        // the fix, frame-measured 2026-12-20: kept at the
        // card's radius at the full screen, the still stood
        // exact in geometry (edges identical to the live app
        // to the pixel) but with the light blurred desktop
        // showing in its four corners, and the handoff cut
        // those corners to the app in one frame -- corner
        // brightness 23 to 9 in the recording, every tap, the
        // whole of the flash that was left. The live app fills
        // the rectangle and the hardware rounds it, so the
        // still must arrive filling it too: the radius
        // travels to nothing, eased in so nearly all of the
        // squaring happens in the last stretch, where the
        // picture is already the screen's shape.
        let cardRadius = HomeAppSwitcherCard.cardCornerRadius(pictureWidth: start.width)
        overlay.layer.cornerRadius = cardRadius / max(scale, 0.1)
        overlay.transform = CGAffineTransform(scaleX: scale, y: start.height / view.bounds.height)
            .concatenating(CGAffineTransform(translationX: start.midX - view.bounds.midX,
                                             y: start.midY - view.bounds.midY))
        // The card's dim, carried over its copy and let go
        // on the growth's clock below: a card tapped from
        // behind starts exactly as dark as it stood, the
        // picture itself opaque whole as the card's was.
        let growthDim = UIView(frame: overlay.bounds)
        growthDim.backgroundColor = .black
        growthDim.alpha = card.bodyDim
        growthDim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        growthDim.isUserInteractionEnabled = false
        overlay.addSubview(growthDim)
        // The card's shadow, carried with the picture rather
        // than dropped at the tap: the same shape, transform
        // and constant parameters (radius and offset divided
        // by the starting scale, so on the glass they are the
        // card's own), under the clipped overlay, which could
        // carry no shadow itself. Grown to the glass it stands
        // wholly off it; nothing of it is ever faded in.
        let growthShadow = UIView(frame: view.bounds)
        growthShadow.isUserInteractionEnabled = false
        growthShadow.backgroundColor = .black
        growthShadow.layer.cornerCurve = .continuous
        growthShadow.layer.cornerRadius = overlay.layer.cornerRadius
        growthShadow.layer.shadowColor = UIColor.black.cgColor
        growthShadow.layer.shadowOpacity = 0.35
        growthShadow.layer.shadowRadius = 18 / max(scale, 0.1)
        growthShadow.layer.shadowOffset = CGSize(width: 0, height: 8 / max(scale, 0.1))
        growthShadow.transform = overlay.transform
        view.addSubview(growthShadow)
        view.addSubview(overlay)
        // The picture alone steps aside for its copy, never
        // the card whole: hiding the card took its icon and
        // name off the glass in the tap's own frame, a pop
        // plain in the recording before anything had moved.
        // The header stands where it stood and fades in the
        // growing spring below, as iOS lets the name go.
        card.hidePictureForGrowth()
        LCNavLog("[LCNav] switcher card growing from %.0f,%.0f %.0fx%.0f",
                 start.origin.x, start.origin.y, start.width, start.height)

        let corners = CABasicAnimation(keyPath: "cornerRadius")
        corners.fromValue = overlay.layer.cornerRadius
        corners.toValue = 0
        corners.duration = 0.46
        corners.timingFunction = CAMediaTimingFunction(name: .easeIn)
        overlay.layer.cornerRadius = 0
        overlay.layer.add(corners, forKey: "lcCardCorners")
        let shadowCorners = CABasicAnimation(keyPath: "cornerRadius")
        shadowCorners.fromValue = growthShadow.layer.cornerRadius
        shadowCorners.toValue = 0
        shadowCorners.duration = 0.46
        shadowCorners.timingFunction = CAMediaTimingFunction(name: .easeIn)
        growthShadow.layer.cornerRadius = 0
        growthShadow.layer.add(shadowCorners, forKey: "lcCardCorners")
        // The rest of the stack leaves the way it stands, in
        // the growing picture's own spring below -- never faded
        // out where it stood. Index 0 is the newest card, on
        // top of the stack, so the cards above the chosen one
        // (lower indices, the side a drag sends away to the
        // right) go out to the right and the cards below it
        // (higher indices, older, in from the left) go back
        // out to the left, each wholly past its edge, shadow
        // and all. A chosen front or oldest card simply has
        // the one side to send. The offset is the card's own,
        // beside its stack place, so a failed open can put
        // every card back exactly where the stack had it. The
        // blur holds whole under all of it; it goes with this
        // window once the real app is up.
        let chosen = cards.firstIndex(where: { $0 === card }) ?? 0
        for (index, other) in cards.enumerated() where other !== card {
            let half = other.bounds.width / 2 * max(other.stackScale, 0.5)
            let centre = other.center.x + other.stackOffsetX
            other.exitOffsetX = index < chosen
                ? view.bounds.width + half + 64 - centre
                : -half - 64 - centre
        }
        // The real app, asked for once: now, under the ground,
        // where a ground stood; at the growth's landing where
        // none could (the old order, flash-free and slow).
        // Stage work either way -- a cover still being torn down under the
        // cards queues the mount behind it, the growth
        // never waiting.
        var handoffAsked = false
        func askHandoff() {
            guard !handoffAsked else { return }
            handoffAsked = true
            whenStageReady("grown card open") { [weak self] in
                guard let self, self.isOpeningCard else { return }
                self.handOffGrownCard(card, overlay: overlay,
                                      growthShadow: growthShadow,
                                      tappedAt: tappedAt,
                                      then: openReal, registerSettled: registerSettled)
            }
        }
        UIView.animate(withDuration: 0.46, delay: 0,
                       usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState]) {
            overlay.transform = .identity
            growthDim.alpha = 0
            growthShadow.transform = .identity
            for other in self.cards where other !== card {
                other.applyCardTransform()
            }
            card.setHeaderAlpha(0, icon: 0)
        } completion: { [weak self] _ in
            // Interrupted by the hand's first touch, this
            // completion is the fast-forward's to answer, not
            // a landing: the picture is not the screen yet.
            guard let self, self.isOpeningCard, !self.openingFastForwarded else { return }
            self.openingGrowthDone = true
            let work = self.openingGrowthDoneWork
            self.openingGrowthDoneWork = nil
            work?()
            askHandoff()
        }
        if groundStood { askHandoff() }
        return true
    }

    /// A grown card's still handed over to the real app, run
    /// only once the stage is ready (`whenStageReady`): no cover
    /// standing under the cards, so the presentation this raises
    /// is never the dropped or half-gone one the old shield
    /// existed to prevent.
    func handOffGrownCard(_ card: HomeAppSwitcherCard, overlay: UIView,
                                  growthShadow: UIView,
                                  tappedAt: Date,
                                  then openReal: @escaping () -> Bool,
                                  registerSettled: @escaping (@escaping (Bool, String) -> Void) -> () -> Void) {
        // The picture is the screen, and the cards stand
        // whole behind it until the real thing is proven up.
        // Tearing them down first and dropping the still at a
        // deadline was the failure on device: a presentation
        // SwiftUI delayed or dropped (a cover still settling
        // under the cards, a fixed 0.38s for a built-in)
        // left nothing but the desktop. The retry deadlines
        // that answered that are gone in their turn: every
        // terminal open path now reports how it settled at
        // its source (standing, or ended without standing,
        // with the reason logged there), `openReal`'s false
        // is the synchronous refusal, and this handoff simply
        // waits for that one signal -- the still goes once
        // the real window or screen is on the glass and the
        // growth has landed, and a reported failure puts the
        // switcher back exactly as it stood, in the breath
        // the failure is known rather than at 1.7s.
        // The live root back to full size unseen, under the
        // opaque still (whose picture keeps the shrink the
        // eye has): no cover is ever raised over a root we
        // transformed, and its icon geometry is the ordinary
        // one. NOT `releaseDesktopShrink` any more -- that
        // took the still down with it, right when the still
        // became the shield the app mounts behind. A failed
        // open re-arms the shrink from the still's own
        // transform below, exactly as it did.
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        desktopRoot?.transform = .identity
        LCNavLog("[LCNav] card-handoff: mounting live app %.2fs after tap, growth %@, ground %@",
                 Date().timeIntervalSince(tappedAt),
                 openingGrowthDone ? "landed" : "running",
                 desktopStill != nil ? "opaque still+blur" : "NONE (old order)")
        let began = Date()
        handoffOverlay = overlay
        handoffGrowthShadow = growthShadow
        handoffDissolveStarted = false
        var dissolveStarted = false
        // The settled signal, once: registered before
        // `openReal` below (a report can land inside it),
        // cancelled when it fires, so no stale waiter
        // outlives this handoff. A signal that lands before
        // `openReal` has returned is held, not acted on --
        // touches go live over an app that exists, and a
        // failure restores the cards outside the open's own
        // call stack, never inside the bring/opener that
        // reported it.
        var outcomeHandled = false
        var openRealReturned = false
        var pendingOutcome: (standing: Bool, reason: String)?
        var cancelSettled: (() -> Void)?
        // The still let go over the live app, once, whichever
        // asks first: settled-and-landed untouched, or the
        // hand's first touch on the app under it. Never a
        // recheck or the cards restored from here -- the app
        // was proven live before either could be asked, and
        // by now the hand may already be scrolling it or
        // swiping it home, so a standing read gone false is
        // the person using their app, not an open failing.
        // Blur off while the still is still the whole
        // opaque screen, so the dissolve can only reveal the
        // sharp live app, wherever the pinned layer stood.
        // The black shadow view OUT, whole, while the still
        // is still opaque over it -- never dissolved with it.
        // That was the tap flash, exact in the frames: a still
        // at alpha a over a full-screen black at alpha a over
        // the live app composes to 1-a+a*a of the picture
        // where still and app agree, 0.75 at the middle, and
        // the recording dips to 0.749 from the guest and
        // 0.752 from Settings for two or three frames, whole
        // screen, no black video layer anywhere in it. With
        // nothing between still and app the dissolve is a
        // plain cross-fade: where they agree nothing moves at
        // all, and what changed while the app was away fades.
        // Untouched it keeps its 0.22 eased both ways, not
        // 0.12 eased out (2026-12-20, run #59: better, still
        // an occasional flash -- ease-out spent most of the
        // still in its first frames, so a decoder a beat
        // behind the landing still cut through). Asked by
        // a touch it is 0.16: the hand is already moving the
        // app under the still, and a frozen ghost cross-faded
        // over scrolling content for the whole 0.22 reads as
        // the app lagging the finger it is in fact following.
        // No content check stands between the landing and
        // this dissolve: official LiveContainer and
        // ZContainer hand straight to the guest's own frame,
        // and sampling the scene here held the still for up
        // to the old gate's ceiling whenever the guest's
        // first screen stood plain or could not be sampled.
        // The still covers the mount and the growth; once
        // both have landed the guest, blank stretch and
        // all, is the honest screen, exactly as a first
        // touch always found it.
        // Weak self whole: the observer and the growth
        // work hold this closure, and a
        // strong capture made each of them a retain
        // cycle standing until the dissolve happened.
        var dissolveStill: (String, TimeInterval) -> Void = { _, _ in }
        dissolveStill = { [weak self] reason, duration in
            guard let self else { return }
            guard !dissolveStarted, self.isOpeningCard else { return }
            dissolveStarted = true
            self.handoffDissolveStarted = true
            self.openingGrowthDoneWork = nil
            if let observer = self.handoffTouchObserver {
                observer.view?.removeGestureRecognizer(observer)
                self.handoffTouchObserver = nil
            }
            (self.view.window as? HomeAppSwitcherWindow)?.onLiveAppTouch = nil
            // The ground out whole in this same breath, while
            // the picture is still the opaque screen: left
            // standing it would be the desktop between still
            // and app, and the dissolve would reveal IT.
            // Only ever reached with the picture full screen
            // (landed, or fast-forwarded there by the touch).
            // Ground, blur and shadow in one no-animation
            // commit: split across transactions, a frame
            // of unblurred desktop (or blurred app) stood
            // between still and live app.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.desktopStill?.removeFromSuperview()
            self.desktopStill = nil
            self.desktopStillRoot = nil
            self.desktopStillWallpaper = nil
            self.desktopStillTransform = nil
            self.desktopStillBakedShrink = nil
            HomeWallpaperLayer.setDesktopBlur(false, duration: 0)
            growthShadow.removeFromSuperview()
            CATransaction.commit()
            self.dimmingShare?.removeFromSuperview()
            self.dimmingShare = nil
            LCNavLog("[LCNav] card-handoff: elapsed=%.2fs reason=%@, dissolving still over live app",
                     Date().timeIntervalSince(began), reason)
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState]) {
                overlay.alpha = 0
            } completion: { [weak self] _ in
                // The transferred overlay out whole: left
                // at alpha nought in the main window it
                // stood over the live app for good, a
                // full-screen view nothing owned. Cleanup
                // takes shadow, observer, gate and retain
                // with it, whichever hierarchy they stand in.
                overlay.removeFromSuperview()
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                HomeAppSwitcher.dismiss(animated: false, liveAppAlreadyInHand: true)
                CATransaction.commit()
                self?.cleanupHandoff()
                self?.isOpeningCard = false
            }
        }
        // The untouched dissolve: settled and landed is
        // the whole condition. No sampling of the guest's
        // picture, no deadline -- the still did its work
        // covering the mount and the growth, and the live
        // app under it is the screen now.
        var requestDissolve: (String, TimeInterval) -> Void = { _, _ in }
        requestDissolve = { [weak self] reason, duration in
            guard let self else { return }
            guard !dissolveStarted, self.isOpeningCard else { return }
            dissolveStill(reason, duration)
        }
        // The real app proven up, said by its own settled
        // signal (`registerSettled`, standing YES with the
        // reporting path as the reason). Once.
        func onSettled(_ reason: String) {
            guard !outcomeHandled, self.isOpeningCard else { return }
            outcomeHandled = true
            cancelSettled?()
            cancelSettled = nil
            LCNavLog("[LCNav] card-handoff: settled standing %.2fs after tap, reason=%@",
                     Date().timeIntervalSince(tappedAt), reason)
            let elapsed = Date().timeIntervalSince(began)
            // The still stands until BOTH signals have
            // landed (this settled report and the growth's
            // own 0.46 landing, the mount having started at
            // the tap), and then dissolves over the live app
            // as it stands -- no sampling of its picture
            // and no grace clock, as official LiveContainer
            // and ZContainer hand straight to the guest.
            //
            // Touches from this frame, growth running or
            // not: the live app proven standing under
            // the still -- a guest unhidden with its
            // strips in, a built-in appeared -- so this
            // window passes every touch through to it
            // (`HomeAppSwitcherWindow`; still, blur and
            // picture take none). Run #86 had this same
            // passthrough and the hand still waited,
            // because the mount it waited on started
            // only at the growth's completion; mounted
            // at the tap, the dead stretch is the mount
            // alone (logged below), and a finger landing
            // after it is the app's for its whole life,
            // scroll and edge strip alike. The ceiling,
            // plainly: a touch begun inside that mount
            // stretch itself (or behind a cover teardown
            // still queued) is still this window's --
            // UIKit never re-routes a touch, and no code
            // here can hand it on. It is now the mount's
            // length, not the animation's.
            //
            // The first touch mid-growth fast-forwards
            // the picture to the screen (0.14s, from the
            // glass as it stands, neighbours and shadow
            // on the same clock, corners' model already
            // square) and only then dissolves: the touch
            // is already scrolling the app, so the eye
            // is brought to it at once instead of being
            // held on a frozen card for the spring's
            // remainder, and the ground never goes from
            // round a card not yet whole. Landed, it
            // dissolves straight away, as before.
            var firstTouch: () -> Void = {}
            firstTouch = { [weak self] in
                guard let self, self.isOpeningCard, !dissolveStarted else { return }
                LCNavLog("[LCNav] card-handoff: first touch %.2fs after tap, growth %@",
                         Date().timeIntervalSince(tappedAt),
                         self.openingGrowthDone ? "landed" : "running, fast-forwarding")
                if self.openingGrowthDone {
                    dissolveStill("first touch", 0.16)
                    return
                }
                guard !self.openingFastForwarded else { return }
                self.openingFastForwarded = true
                // The corners carried from the glass as
                // they stand, on the fast-forward's own
                // 0.14 -- never simply removed: their
                // model is already square, so #87's
                // removal squared a card still well
                // rounded in one frame, a pop of its own
                // on any touch mid-growth.
                for layer in [overlay.layer, growthShadow.layer] {
                    let standing = layer.presentation()?.cornerRadius ?? 0
                    layer.removeAnimation(forKey: "lcCardCorners")
                    let corners = CABasicAnimation(keyPath: "cornerRadius")
                    corners.fromValue = standing
                    corners.toValue = 0
                    corners.duration = 0.14
                    corners.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    layer.cornerRadius = 0
                    layer.add(corners, forKey: "lcCardCorners")
                }
                UIView.animate(withDuration: 0.14, delay: 0,
                               options: [.curveEaseOut, .beginFromCurrentState]) { [weak self] in
                    overlay.transform = .identity
                    overlay.alpha = 1
                    growthShadow.transform = .identity
                    growthShadow.alpha = 1
                    for other in self?.cards ?? [] where other !== card {
                        other.applyCardTransform()
                    }
                    card.setHeaderAlpha(0, icon: 0)
                } completion: { [weak self] _ in
                    self?.openingGrowthDone = true
                    dissolveStill("first touch mid-growth", 0.12)
                }
            }
            // The still into the main hierarchy at the
            // growth's landing, and this switcher window
            // down in the same breath: the first edge
            // swipe then drives the cover in the window
            // it stands in, with no overlay window left
            // to tear down mid-gesture -- that teardown,
            // landing inside the first dismissal,
            // distorted its touch readings and hierarchy
            // under the hand. Only at the landing:
            // transferred mid-growth, reparenting killed
            // the growth animation whole and the still
            // jumped to the full screen its model already
            // named. Settled before the landing, touches
            // go live through this window's passthrough
            // at once and the transfer queues into the
            // growth completion; a first touch there
            // fast-forwards and dissolves in this window,
            // and no transfer follows it. The ground
            // returns to the main window first, shadow
            // and still over it, and a passive observer
            // on that window says the first touch the hit
            // test used to say, immediately -- its
            // touchesBegan is no hit test, and a runloop
            // of delay was a frame of frozen still over
            // an app already scrolling. Where no main
            // window can be named, the old passthrough
            // stands whole.
            var transferToMainWindow: () -> Bool = { false }
            transferToMainWindow = { [weak self] in
                guard let self, !dissolveStarted, self.isOpeningCard,
                      let mainWindow = self.desktopWindow,
                      mainWindow !== self.view.window else { return false }
                if let still = self.desktopStill {
                    HomeWallpaperLayer.returnDesktopGround(still: still, to: mainWindow)
                }
                mainWindow.addSubview(growthShadow)
                mainWindow.addSubview(overlay)
                self.handoffTransferredToMainWindow = true
                Self.handoffRetain[ObjectIdentifier(self)] = self
                let observer = HomeHandoffTouchObserver(target: nil, action: nil)
                observer.delegate = self
                observer.onTouch = { firstTouch() }
                mainWindow.addGestureRecognizer(observer)
                self.handoffTouchObserver = observer
                self.handoffTransferDismissInFlight = true
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                HomeAppSwitcher.dismiss(animated: false, liveAppAlreadyInHand: true)
                CATransaction.commit()
                LCNavLog("[LCNav] card-handoff: still transferred to main window, switcher down at landing")
                return true
            }
            func standPassthrough() {
                guard let window = self.view.window as? HomeAppSwitcherWindow else { return }
                window.onLiveAppTouch = {
                    // A runloop on, never inside the hit
                    // test routing this very touch.
                    DispatchQueue.main.async { firstTouch() }
                }
                window.passesTouchesToLiveApp = true
            }
            LCNavLog("[LCNav] card-handoff: touches live %.2fs after tap (mount %.2fs, growth %@), still stands until the landing unless touched",
                     Date().timeIntervalSince(tappedAt), elapsed,
                     self.openingGrowthDone ? "landed" : "running")
            // Untouched: transfer and dissolve wait on
            // the second of the two signals, never a
            // clock. Settled after the landing (a slow
            // mount), both run from here; settled before
            // it, the landing runs them. The hand loses
            // nothing either way: touches went live
            // above, at the mount, and a first touch
            // fast-forwards at once whenever it lands.
            if self.openingGrowthDone {
                if !transferToMainWindow() { standPassthrough() }
                requestDissolve("settled and landed", 0.22)
            } else if !self.openingFastForwarded {
                standPassthrough()
                self.openingGrowthDoneWork = { [weak self] in
                    guard let self, !dissolveStarted,
                          !self.openingFastForwarded else { return }
                    _ = transferToMainWindow()
                    requestDissolve("settled, then landed", 0.22)
                }
            }
        }
        // The open ended without the app standing, said by
        // its own signal (standing NO, reason logged at the
        // reporting path) or by `openReal` refusing in its
        // own breath: the switcher back exactly as it stood,
        // now -- not at a deadline that also retried an open
        // whose refusal was already known. Once.
        func onFailed(_ reason: String) {
            guard !outcomeHandled, self.isOpeningCard else { return }
            outcomeHandled = true
            cancelSettled?()
            cancelSettled = nil
            (self.view.window as? HomeAppSwitcherWindow)?.onLiveAppTouch = nil
            // Observer, overlay, shadow and retain
            // whole, as every terminal path owes them.
            self.cleanupHandoff()
            LCNavLog("[LCNav] switcher card growth: open failed %.2fs after tap, reason=%@, cards restored",
                     Date().timeIntervalSince(tappedAt), reason)
            // The cards stand again, so the bar the
            // growth brought back goes again, on the
            // stack's return below.
            HomeAppSwitcher.setStatusBarHidden(true, duration: 0.30)
            overlay.removeFromSuperview()
            growthShadow.removeFromSuperview()
            // The ground back to the main window first:
            // the cards stand again over it there, and
            // every exit below reads it where it lives.
            if let window = self.desktopWindow {
                HomeWallpaperLayer.returnDesktopGround(still: self.desktopStill, to: window)
            }
            card.restorePictureAfterGrowth()
            // The cards stand again, so the desktop
            // under them stands as the app left it.
            self.holdDesktopShrink()
            self.isOpeningCard = false
            self.updateStackInteraction()
            // The neighbours back in from whichever
            // edge they left by: only their exit
            // offset ever moved, so the stack they
            // return to is the stack as it stood.
            for other in self.cards { other.exitOffsetX = 0 }
            UIView.animate(withDuration: 0.30, delay: 0,
                           usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                           options: [.beginFromCurrentState]) {
                for other in self.cards { other.alpha = 1 }
                // The stack whole, so the chosen card's
                // header comes back at exactly the
                // alphas the stack had it at.
                self.layoutStack()
            }
        }
        // The one outcome, whichever terminal path reports
        // it. Held while `openReal` is still on the stack (a
        // report inside the bring/opener, or a built-in
        // already on the glass at registration), acted on
        // the moment it returns.
        func onOutcome(standing: Bool, reason: String) {
            guard !outcomeHandled else {
                LCNavLog("[LCNav] card-handoff: late settled signal ignored standing=%@ reason=%@",
                         standing ? "yes" : "NO", reason)
                return
            }
            if !openRealReturned {
                if pendingOutcome == nil {
                    pendingOutcome = (standing, reason)
                } else {
                    LCNavLog("[LCNav] card-handoff: second settled signal before open returned ignored standing=%@ reason=%@",
                             standing ? "yes" : "NO", reason)
                }
                return
            }
            if standing {
                onSettled(reason)
            } else {
                onFailed(reason)
            }
        }
        cancelSettled = registerSettled { standing, reason in
            onOutcome(standing: standing, reason: reason)
        }
        let accepted = openReal()
        openRealReturned = true
        if let pending = pendingOutcome {
            pendingOutcome = nil
            // A standing report already in hand outranks a
            // synchronous refusal beside it: the built-in
            // already on the glass is refused by its opener
            // precisely because it stands. A failure report
            // in hand is the ending either way.
            if !accepted && pending.standing {
                LCNavLog("[LCNav] card-handoff: open refused beside a standing signal (%@); standing wins",
                         pending.reason)
            }
            onOutcome(standing: pending.standing, reason: pending.reason)
        } else if !accepted {
            onFailed("open refused synchronously")
        } else {
            // Accepted, nothing reported yet: the still
            // stands on the signal alone. Every terminal
            // path reports (zoom finish/dismissal/watchdog,
            // plain restore landing, PiP unminimize, close,
            // exit, hide-in-dock; built-in appearance or
            // disappearance) -- if this log is ever the last
            // handoff line on device, the path that ended
            // the open is the one missing its report, and
            // the fix belongs there, not in a deadline here.
            LCNavLog("[LCNav] card-handoff: open accepted %.2fs after tap, waiting on settled signal",
                     Date().timeIntervalSince(tappedAt))
        }
    }

    /// A card swiped up: out of the stack at once, the rest sliding
    /// over as it flies, and its app closed — the red dot's own
    /// close, split partner promoted, zoom taken down, dock entry
    /// dropped by the exit report — when the card has gone, so a
    /// guest terminating under its own picture cannot blank the
    /// card mid-flight. The last card gone is the switcher gone,
    /// as on iOS.
    func swipeAway(_ card: HomeAppSwitcherCard, velocity: CGFloat) {
        guard !isOpeningCard, !handCommitted,
              let index = cards.firstIndex(where: { $0 === card }) else { return }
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
        materializeNearCards()
        let reduceMotion = UIAccessibility.isReduceMotionEnabled
        // From where the finger left it, up off the screen: its
        // stack offset and scale kept, only the swipe carried on,
        // so the card does not jump to the centre to leave from
        // there. Read off the centre and the bounds, which stand
        // where the layout put them — the frame of a transformed
        // view is nobody's promise.
        let flownY = -(card.center.y + card.bounds.height / 2 + 48)
        let flown: (Bool) -> Void = { [weak self] _ in
            guard let self, let gone = self.departing.firstIndex(where: { $0 === card }) else { return }
            self.departing.remove(at: gone)
            card.dropPicture()
            card.removeFromSuperview()
            // The card flew the instant the hand threw it,
            // entrance or not; only the close waits where a
            // cover still stands — the front app killed there
            // is still that cover's child, and the red dot's
            // close over its spring-back would fight the
            // teardown already on its way home. Queued in
            // order, so a card tapped next opens after this
            // one has closed. The last card gone leaves the
            // blur standing the teardown's remainder, then
            // goes, rather than exiting over the cover.
            let last = self.cards.isEmpty
            self.whenStageReady(last ? "last card close + home" : "killed card close") {
                card.closeCard()
                if last { HomeAppSwitcher.dismiss(animated: true) }
            }
        }
        if reduceMotion {
            // Reduce Motion flies nothing anywhere: the card
            // goes down by alpha, the stack settles beside it.
            UIView.animate(withDuration: 0.18, delay: 0,
                           options: [.curveEaseIn, .beginFromCurrentState],
                           animations: {
                card.alpha = 0
                if self.tiled {
                    self.positionCards()
                } else {
                    self.layoutStack()
                }
            }, completion: flown)
            return
        }
        // The neighbours settle as they always have; the
        // thrown card alone carries the finger's speed, on a
        // spring of the same length -- one animation for both
        // would feed the throw's velocity to cards the finger
        // never moved. Damping whole, so the flight off the
        // top never overshoots back into sight.
        UIView.animate(withDuration: 0.28, delay: 0,
                       options: [.curveEaseIn, .beginFromCurrentState]) {
            if self.tiled {
                self.positionCards()
            } else {
                self.layoutStack()
            }
        }
        UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 1.0,
                       initialSpringVelocity: springVelocity(
                           throw: velocity, over: flownY - card.swipeY),
                       options: [.beginFromCurrentState],
                       animations: {
            // Off the top at full strength, never faded out
            // on the way.
            card.swipeY = flownY
            card.applyCardTransform()
        }, completion: flown)
    }
}
