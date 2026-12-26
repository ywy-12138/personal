//
//  HomeAppSwitcher.swift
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
/// frame the still is a picture only -- grace and dissolve are
/// there so a guest's black decoder frame is never shown, not
/// so the hand waits them out -- so hit testing answers nil
/// and every touch lands on the live app in the window below,
/// scroll, tap and edge strip alike, while the still stands
/// and dissolves over it exactly as it did. The one touch that
/// arrives first is also said (`onLiveAppTouch`), so the still
/// can start dissolving at once instead of being scrolled
/// under, frozen, for the rest of its grace. Nil from a
/// window's hit test is UIKit's own door to the window below;
/// interaction off would pass the touch just as well but say
/// nothing, and a recognizer here would never see a guest's
/// touch at all (its scene takes them in another process).
/// Nothing resident: two fields, set for the length of one
/// handoff and cleared as the window goes down.

/// One noted built-in: Settings or Sources as a card can know it
/// — an id its opener answers to, a name, an icon, and a picture
/// of it as it was left where one was handed over.
struct HomeAppSwitcherBuiltIn {
    let id: String
    let title: String
    let icon: UIImage?
    let picture: UIImage?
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
        }

        let kind: Kind
        /// The front window's picture, handed in by the cover that
        /// was swiped: its scene is hidden and its cached picture is
        /// in the cover's hierarchy, so `lc_switcherSnapshotView`
        /// can lend neither. The card's own, never lent — dropped
        /// with the card, no geometry to give back. Guests only; a
        /// built-in carries its picture in its record.
        var injectedPicture: UIView? = nil

        var decorated: DecoratedAppSceneViewController? {
            if case .guest(_, let decorated) = kind { return decorated }
            return nil
        }

        var builtInID: String? {
            if case .builtIn(let builtIn) = kind { return builtIn.id }
            return nil
        }

        var guestUUID: String? {
            if case .guest(let app, _) = kind { return app.appUUID }
            return nil
        }
    }

    /// Where the cards stand on this screen: one shape for all of
    /// them, the screen's own at 0.70 of its width (iOS's card;
    /// 0.78 read too big on device), shortened whole rather than
    /// squashed when the height will not hold it (a phone on its
    /// side). Every card's frame is this one, centred; the stack
    /// is transforms alone.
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
    /// Cards swiped away and still flying: out of the stack already,
    /// their apps closed when they land, or at once if the switcher
    /// goes first.
    var departing: [HomeAppSwitcherCard] = []
    let stackView = UIView()
    let stackPan = UIPanGestureRecognizer()
    let groundTap = UITapGestureRecognizer()
    /// The screen as the pause found it, static under the blur, or
    /// nil from the desktop. Opaque and whole from the first frame:
    /// what moves under the cards — a spring-back, a teardown — is
    /// covered by it, not faded over.
    let frozenBackdrop: UIView?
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
    /// tapped after it. Bounded by the teardown polls' own
    /// deadlines, drained whole by `noteStageReady`; no timer,
    /// no link, nothing resident past the cards.
    var stageWaiters: [() -> Void] = []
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
    /// A card is growing into its app: no second tap, drag or
    /// ground tap may answer meanwhile.
    var isOpeningCard = false
    /// The opening card's growth, beside the live app it no
    /// longer waits for (see `grow`): landed, fast-forwarded
    /// by the hand's first touch on that app, and the one
    /// thing waiting on the landing (an untouched dissolve
    /// whose grace ran out first). Reset at every tap.
    var openingGrowthDone = false
    var openingFastForwarded = false
    var openingGrowthDoneWork: (() -> Void)?
    /// Stood off the left edge under a desktop drag, not yet the
    /// switcher: no blur, no touches, the desktop unmoved.
    var isPeeking = false
    /// The brief, light share of the system's dimming this
    /// window holds over the blur (never over the cards) while
    /// a cover is torn down under them, or nil. See
    /// `softenCoverTeardown`.
    var teardownSoftener: UIView?

    // MARK: Cover cover hiding (one copy of the app on the glass)

    /// Views the cover hiding hid, with the hidden state they had,
    /// so nothing of ours stays hidden past it. Weak: the
    /// system's own views are gone with the teardown.
    var hiddenCoverSiblings: [(view: WeakView, wasHidden: Bool, isCoverBranch: Bool)] = []
    final class WeakView { weak var view: UIView?; init(_ v: UIView) { view = v } }
    weak var coverContainer: UIView?
    weak var coverUnderCards: UIView?
    /// The dimming was taken away with the cover hiding and its
    /// share is already being travelled (below), so the
    /// teardown must not soften a step that no longer exists.
    var dimmingAlreadyTravelled = false
    /// The cover hiding looked for the system's dimming and
    /// what it found is the whole truth there is: found, its
    /// measured share travels; not found, no guessed black
    /// is stood at the teardown either (see
    /// `softenCoverTeardown`).
    var dimmingSearched = false
    /// The dimming view itself where it stood somewhere the
    /// cover hiding's container pass does not hide (inside the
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
    /// the cover hiding's own short-lived link, already running
    /// until the teardown, is what notices the cover gone
    /// before that frame renders. It leaves on a spring when
    /// the ground is tapped or the last card goes, and in the
    /// same unanimated transaction as the cards when an app
    /// takes the glass (the desktop is under it either way).
    /// The desktop's own door never cover hidings a cover, so a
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
    var coverHidingEnded = false
    var shrinkReassertLogged = false
    var shrinkRefusalLogged = false
    /// The system dimming's own alpha, read off its view the
    /// breath before the cover hiding hides it, or nil.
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
    /// `endCover hiding` invalidated the link whether or not
    /// the cover had actually left, and the hold's own guard
    /// (`coverUnderCards?.window == nil`, root in window)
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
        let transform = CGAffineTransform(scaleX: held, y: held)
        desktopShrinkTransform = transform
        root.transform = transform
        desktopShrinkHeld = true
        LCNavLog("[LCNav] shrink-arm: scale=%.3f source=%@ rootInWindow=%@ coverInWindow=%@",
                 transform.a, source,
                 root.window != nil ? "yes" : "no",
                 coverUnderCards?.window != nil ? "yes" : "no")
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
        let start = desktopShrinkTransform ?? desktopRoot?.transform ?? .identity
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        guard let duration, duration > 0, desktopRoot != nil,
              abs(start.a - 1) > 0.001 || abs(start.tx) > 0.5 || abs(start.ty) > 0.5 else {
            desktopRoot?.transform = .identity
            return
        }
        desktopShrinkReleasing = true
        desktopRoot?.transform = start
        HomeDesktopReturn.run(root: desktopRoot, from: start,
                              duration: duration) { [weak self] in
            self?.desktopShrinkReleasing = false
        }
    }

    /// The teardown is starting, in the caller's breath: the
    /// shrink's last reading taken while the system still has
    /// it, the dimming softened as before, and the link told
    /// to take the shrink over the frame the cover leaves.
    func noteCoverTeardownStarting() {
        noteDesktopShrink()
        coverTeardownStarted = true
        // Before the caller tears anything down: the desktop
        // is already shrunk by us when the system lets go,
        // and its still stands under the blur so the frame
        // UIKit resets the root in is never the frame shown.
        armDesktopShrink()
        softenCoverTeardown()
    }

    /// Hides, in the caller's transaction, every subview of the
    /// lowest container the cover and the desktop share except
    /// the desktop's own branch, the wallpaper and the one blur
    /// layer -- the cover, any zoom clone/snapshot the system
    /// is animating instead of it, and its dimming view, known
    /// or not -- and re-hides on every display frame until
    /// `endCover hiding`, so a copy the cancelled dismissal adds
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
    /// in one frame any more. Only where a sibling besides the
    /// cover branch was actually hidden -- with no dimming view
    /// found, the old teardown softener stays the fallback.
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
        // search AND to its cover hiding pass, so a guessed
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

    func hideCoverUnderCards(_ coverView: UIView) {
        coverView.isHidden = true
        guard isViewLoaded, let window = coverView.window,
              let root = window.rootViewController?.view else { return }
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
        coverUnderCards = coverView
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
        // not exempt from the cover hiding pass below, whose
        // link hides every non-exempt sibling in the shared
        // container on every display frame until the
        // teardown ends -- where that container is the
        // window, the link hid the shield itself the frame
        // after it stood -- and by then a settled full-screen
        // cover may hold the presenter off the glass, whose
        // snapshot has no visible content at all. At the
        // release the root is rendered, at the geometry the
        // hand left, and the cards are already up over it:
        // the one blur pinned first (the entrance's own pin,
        // a runloop early; already wanted from the pause, so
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
        let rootChain = ancestors(of: root)
        guard let container = ancestors(of: coverView).first(where: { c in
            rootChain.contains(where: { $0 === c })
        }) else {
            LCNavLog("[LCNav] switcher cover hiding: no shared container (rootInWindow=%@); shrink guard link only",
                     root.window != nil ? "yes" : "no")
            // The still already stands undimmed here too: the
            // dimming's share travels the same way, or this door
            // keeps the one-frame step the other lost.
            standDimmingShare(captured: nil, hidSibling: false)
            return
        }
        coverContainer = container
        dimmingSearched = true
        let foundDimming = Self.dimming(in: container, root: root, cover: coverView)
        capturedDimmingAlpha = foundDimming?.alpha
        let hidSibling = hideCoverSiblings()
        // The dimming by name, where the container pass could
        // not reach it: hidden in this same transaction as
        // its share below, so the ground neither doubles it
        // nor loses it for a frame.
        if let foundDimming, !foundDimming.view.isHidden {
            hiddenDimming = (WeakView(foundDimming.view), foundDimming.view.isHidden)
            foundDimming.view.isHidden = true
        }
        LCNavLog("[LCNav] switcher cover hiding: container=%@ hid=%d sibling=%@ views=%@",
                 NSStringFromClass(type(of: container)), hiddenCoverSiblings.count,
                 hidSibling ? "yes" : "no",
                 hiddenCoverSiblings.compactMap { $0.view.view.map { NSStringFromClass(type(of: $0)) } }
                     .joined(separator: ","))
        // The share ONLY where a dimming was actually found
        // and taken away, at its measured alpha. Run #59
        // stood it wherever any sibling was hidden -- a zoom
        // clone was enough -- at a guessed 0.17 where nothing
        // was measured: black dropped on in one frame over a
        // ground that may have lost no dimming at all, which
        // is a flash of our own making. Eased both ways over
        // the entrance's own travel, not eased out: ease-out
        // gave most of the brightness back in the first
        // stretch, while the cards had barely moved.
        standDimmingShare(captured: capturedDimmingAlpha, hidSibling: hidSibling)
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
        guard teardownSoftener == nil else { return }
        guard let alpha = captured else {
            LCNavLog("[LCNav] switcher dimming: captured=none still=no hidSibling=%@; no share",
                     hidSibling ? "yes" : "no")
            return
        }
        dimmingAlreadyTravelled = true
        let share = UIView(frame: view.bounds)
        share.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        share.backgroundColor = .black
        share.alpha = min(max(alpha, 0.03), 0.45)
        share.isUserInteractionEnabled = false
        view.insertSubview(share, belowSubview: stackView)
        teardownSoftener = share
        LCNavLog("[LCNav] switcher dimming: share=%.3f source=%@ still=%@ hidSibling=%@ fade=0.70 easeInOut",
                 share.alpha, captured != nil ? "measured-view" : "frame-measured",
                 "no", hidSibling ? "yes" : "no")
        UIView.animate(withDuration: 0.70, delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction]) {
            share.alpha = 0
        } completion: { [weak self] _ in
            share.removeFromSuperview()
            if self?.teardownSoftener === share { self?.teardownSoftener = nil }
        }
    }

    func restoreCoverSiblings() {
        guard let container = coverContainer, container is UIWindow else { return }
        for entry in hiddenCoverSiblings where !entry.isCoverBranch {
            entry.view.view?.isHidden = entry.wasHidden
        }
        hiddenCoverSiblings.removeAll { !$0.isCoverBranch }
    }

    /// One pass: hide every non-exempt subview of the container
    /// not already recorded. True where a sibling besides the
    /// cover's own branch was hidden this pass or an earlier one.
    @discardableResult
    func hideCoverSiblings() -> Bool {
        guard let container = coverContainer, let cover = coverUnderCards,
              let window = container as? UIWindow ?? container.window,
              let root = window.rootViewController?.view else {
            return hiddenCoverSiblings.contains { !$0.isCoverBranch }
        }
        let exempt = HomeWallpaperLayer.coverHidingExemptViews
        for sub in container.subviews {
            if sub === root || root.isDescendant(of: sub) { continue }
            // Our own shield, never the system's copy: hiding
            // it here was the one-frame full-size desktop.
            if exempt.contains(where: { $0 === sub || $0.isDescendant(of: sub) }) { continue }
            if !hiddenCoverSiblings.contains(where: { $0.view.view === sub }) {
                hiddenCoverSiblings.append((WeakView(sub), sub.isHidden,
                                    sub === cover || cover.isDescendant(of: sub)))
            }
            sub.isHidden = true
        }
        cover.isHidden = true
        return hiddenCoverSiblings.contains { !$0.isCoverBranch }
    }

    /// The teardown is done: the link stops first -- a card
    /// tapped next presents a fresh cover in that window, and
    /// nothing here may hide it -- and every view of ours that
    /// is still standing gets its own hidden state back. The
    /// system's transition views are gone with their container
    /// by now; a cover branch or a container sibling somehow
    /// still in place stays hidden rather than reappearing over
    /// the cards, and is given back only when the switcher
    /// itself is torn down (`tearDown`).
    func endCoverHiding() {
        coverHidingEnded = true
        holdDesktopShrink()
        restoreCoverSiblings()
    }

    /// Every hiddenCoverSiblings view still alive back as it stood --
    /// the switcher is going, so a cover that somehow survived
    /// its teardown is the stage's again, never left hidden.
    func restoreCoverSiblingsAll() {
        for entry in hiddenCoverSiblings { entry.view.view?.isHidden = entry.wasHidden }
        hiddenCoverSiblings = []
        if let hiddenDimming { hiddenDimming.view.view?.isHidden = hiddenDimming.wasHidden }
        hiddenDimming = nil
        coverContainer = nil
        coverUnderCards = nil
    }

    /// The deep-then-light step, lessened and nothing more.
    /// Frame-measured on device (2026-12-20): the ground held
    /// steady through the cards' travel and settling, then
    /// jumped a sixth to a third lighter in the single frame
    /// the unanimated teardown gave the system's dimming of
    /// the presenting desktop back -- some 0.3s after the
    /// cards had landed, at rest, which is why it read as a
    /// flash. A black share cannot subtract that dimming
    /// while the cover stands, and holding the whole of it
    /// afterwards and letting it go slowly was tried and read
    /// as a darkened ground. So only about half of it is held
    /// -- 0.08, stood in the teardown's own breath, before
    /// it, so no frame shows the whole step -- and it is gone
    /// in 0.32s: half the step at once, the rest travelled
    /// quickly, the ground never darker than the system had
    /// it a frame earlier but for the instant the two overlap
    /// if a teardown takes a turn (a built-in's SwiftUI close
    /// may). Only an entrance over a standing cover ever had one over
    /// the desktop; the desktop's own door darkens nothing,
    /// and a peek, a refusal or a swipe home never reaches
    /// here. Under the stack, so no card is dimmed.
    func softenCoverTeardown() {
        // Where the cover hiding searched, its answer stands:
        // a dimming found is already travelling above, and
        // none found means this guessed black -- dropped on
        // whole, flushed to the glass before a teardown
        // SwiftUI may land a runloop or more later -- was
        // itself a dark frame with nothing to soften. Only a
        // door that never hiddenCoverSiblings keeps the old share,
        // and even there nothing is flushed ahead of the
        // teardown it belongs to.
        guard coverStillStanding, teardownSoftener == nil, !dimmingAlreadyTravelled,
              !dimmingSearched, isViewLoaded else { return }
        let softener = UIView(frame: view.bounds)
        softener.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        softener.backgroundColor = .black
        softener.alpha = 0.16
        softener.isUserInteractionEnabled = false
        view.insertSubview(softener, belowSubview: stackView)
        teardownSoftener = softener
        // Same transaction as the teardown the caller runs
        // next, never flushed ahead of it: a share committed
        // first is a dark frame standing alone.
        UIView.animate(withDuration: 0.32, delay: 0.05,
                       options: [.curveEaseOut, .allowUserInteraction]) {
            softener.alpha = 0
        } completion: { [weak self] _ in
            softener.removeFromSuperview()
            if self?.teardownSoftener === softener { self?.teardownSoftener = nil }
        }
    }

    /// The stack drawn in under the finger: the front card's
    /// edge follows at three quarters of the travel past the
    /// first few points, never more than 92 points of it
    /// showing, the cards behind keeping their off-edge order.
    /// Let go armed and `beginEntrance` carries it from exactly
    /// here to the centre; let go any other way and it retreats.
    func updatePeek(travel: CGFloat) {
        guard isPeeking, !entranceBegun else { return }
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

    init(entries: [Entry], frozenBackdrop: UIView?, coverStanding: Bool,
         sourceRect: CGRect?, centredIndex: Int = 0) {
        // Entries arrive last-opened last; the stack reads the
        // other way, newest in front.
        let ordered: [Entry] = Array(entries.reversed())
        cards = ordered.map { entry in HomeAppSwitcherCard(entry) }
        self.frozenBackdrop = frozenBackdrop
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
    }

    /// The stack answers touches only while the hand is free:
    /// once committed — a card growing into its app, or the
    /// ground tapped for home — the stack stops answering and
    /// the switcher's own root view takes the touch, so no
    /// second answer lands on a switcher already leaving and
    /// nothing falls through to the app underneath. Never
    /// while a cover merely stands under the cards.
    func updateStackInteraction() {
        if isViewLoaded { stackView.isUserInteractionEnabled = !(isOpeningCard || handCommitted) }
    }

    /// Work that touches the stage, now where no cover stands,
    /// else queued behind its teardown — the gesture that asked
    /// for it has already been answered on the glass either way.
    func whenStageReady(_ label: String, _ work: @escaping () -> Void) {
        guard coverStillStanding else { work(); return }
        stageWaiters.append(work)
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
        let wasStanding = coverStillStanding
        coverStillStanding = false
        let waiting = stageWaiters
        stageWaiters = []
        LCNavLog("[LCNav] switcher stage ready: cover was %@, %.2fs after cards raised, %d queued action(s) running",
                 wasStanding ? "standing" : "never standing",
                 Date().timeIntervalSince(raisedAt), waiting.count)
        for work in waiting { work() }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

    override func viewDidLoad() {
        super.viewDidLoad()
        // The screen frozen as the pause found it, first and whole,
        // where there is one. The blurred ground is not here at
        // all: it is the one live layer in the main window under
        // this clear one, already standing from the haptic.
        if let frozenBackdrop {
            frozenBackdrop.frame = view.bounds
            frozenBackdrop.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            frozenBackdrop.isUserInteractionEnabled = false
            view.addSubview(frozenBackdrop)
        }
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
    static func curveX(_ t: CGFloat) -> CGFloat {
        CGFloat(pow(1.8, Double(t) / 20))
    }

    /// Card `index`'s offset from centre at this drag, in card
    /// units first: 0 centred, negative behind, positive
    /// leaving to the right. Behind the centre it is the demo's
    /// exponential whole, refitted to a 402-point phone and read
    /// in its own 50-point step whatever the finger's step is —
    /// at rest the centred card exactly on the screen's centre
    /// (its frame is already centred; this offset is 0 there),
    /// the one behind peeking out some 60 points to its left,
    /// the rest crowded to a rim. The demo's own constant put
    /// the centred card 10.1 points right of centre — a single
    /// card no less — so the curve is read from its value at
    /// the centre instead: every card, at every drag, stands
    /// that same 10.1 points left of where it stood, the
    /// stack's shape, spacing and finger travel untouched,
    /// only its middle now the screen's. Leaving, the
    /// exponential is what threw the card off the finger, so
    /// there the card travels with the finger one to one at
    /// the centre plus a gentle square that lands it, one
    /// card on, 275 points right of the centred card, reached
    /// at under two and a half times the finger at the very
    /// end instead of ten. Coming back from the right rides
    /// the same line in reverse, so it settles onto the
    /// finger instead of arriving ahead of it.
    static func stackOffset(index: Int, drag: CGFloat) -> CGFloat {
        let place = drag / dragPerCard - CGFloat(index)
        if place <= 0 {
            return curveX(150 + place * 50) - curveX(150)
        }
        return dragPerCard * place + 115 * place * place
    }

    /// In front at full size, a touch smaller the further behind,
    /// never below 0.94.
    static func stackScale(offset: CGFloat) -> CGFloat {
        offset > 0 ? 1 : max(0.94, 1 - abs(offset) / 2000)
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

    /// One card where the stack puts it. The offset is clamped for
    /// display alone — the curve sends a card two cycles gone
    /// thousands of points right, and a shadowed card that far out
    /// is work nobody sees; a screen and a card past the edge is
    /// already nowhere. Only the centred card's title shows,
    /// cross-fading through nothing halfway between two cards, as
    /// iOS keeps one name over the stack.
    func applyStack(to card: HomeAppSwitcherCard, index: Int) {
        let offset = Self.stackOffset(index: index, drag: drag)
        let limit = view.bounds.width + (metrics?.pictureSize.width ?? 0)
        card.stackOffsetX = min(max(offset, -limit), limit)
        card.stackScale = Self.stackScale(offset: offset)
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
        // The card itself softens leftwards too, well less than
        // its icon: 0.88 a card back, 0.76 two, never under 0.72
        // against the icon's 0.35. Picture and shadow only, so
        // the icon and name keep exactly the alphas above.
        card.setBodyAlpha(max(0.72, 1 - 0.12 * behind))
    }

    func layoutStack() {
        for (index, card) in cards.enumerated() {
            applyStack(to: card, index: index)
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
    /// still hidden (`HomeAppSwitcher.present`). No card fades in
    /// from nothing — a fade over a frozen screen is the flash
    /// this entrance is built to not have. From inside an app the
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
        frozenBackdrop?.frame = view.bounds
        entrancePrepared = true
        standAtEntranceStart()
    }

    func standAtEntranceStart() {
        if UIAccessibility.isReduceMotionEnabled {
            layoutStack()
            return
        }
        for (index, card) in cards.enumerated() {
            // Settled first, so the entrance starts from known
            // numbers and its animation can simply put the card
            // back where the stack has it.
            applyStack(to: card, index: index)
            card.alpha = 1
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

    /// The motion, one runloop after the first frame was shown:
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
        if UIAccessibility.isReduceMotionEnabled { return }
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

    // MARK: The ground tap, one progress

    var exitLink: CADisplayLink?
    var exitBegan: CFTimeInterval = 0
    var exitDuration: TimeInterval = 0.46
    var exitStackFrom: CGAffineTransform = .identity
    var exitStackToX: CGFloat = 0
    /// One desktop layer the exit walks home, from the rect it
    /// measurably stood at on the glass when the ground was
    /// tapped -- never from a record of where it was supposed
    /// to stand. Its own bounds are kept whole and reasserted
    /// every tick, so a window layout pass re-framing the root
    /// view under a transform (frame set to the window's
    /// bounds, bounds inflated to match, the shrink visually
    /// gone in one frame) cannot reach the glass either.
    struct ExitLayer {
        weak var view: UIView?
        let name: String
        let bounds: CGRect
        let fromRect: CGRect
        let toRect: CGRect
    }
    var exitLayers: [ExitLayer] = []
    var exitBlurFrom: CGFloat = 0
    var exitFrozenFrom: CGFloat = 0
    var exitShareFrom: CGFloat = 0
    var exitDone: (() -> Void)?

    /// Cards left, blur out, desktop home: the same eased
    /// progress in the same tick, so none can run ahead of the
    /// others (see dismiss). Bounded by its own duration; the
    /// still is held here and removed only at identity, the
    /// blur cleared in that same final transaction, teardown
    /// after. A desktop never shrunk interpolates identity to
    /// identity -- the desktop door neither shrinks nor darkens.
    func beginUnifiedExit(duration: TimeInterval, completion: @escaping () -> Void) {
        exitLink?.invalidate()
        // No guard link may answer this exit: it could hide the
        // still (no longer the still below), reassert a
        // shrink, or restand anything mid-travel.
        exitDuration = duration
        exitStackFrom = stackView.transform
        exitStackToX = leaveLeftTargetX()
        // Frame-proven on device under ff13322 (2026-12-20
        // recording, measured): the cards had moved one pixel
        // and the blurred dock was already at its full-size
        // place (icon centre y639 of 720 at rest, y663 the
        // first exit frame, flat after), the blur still whole.
        // The link was running -- the cards ride the same tick
        // -- so the jump was in this breath itself, and every
        // candidate was a way the exit could disagree with the
        // glass: a recorded transform written over the wrapper
        // that stood there, a still restood above the root (or
        // made fresh) swapping the visible desktop for another
        // geometry, an insert into the main window provoking
        // the layout pass that re-frames the root view under
        // its transform and unshrinks it visually. Three
        // versions guessed which; this one makes all three
        // impossible instead of picking. Nothing is inserted,
        // moved, made or swapped here, and no record is read:
        // every desktop layer actually standing in the main
        // window -- the still's wrapper and the live root,
        // whichever of them the eye has, in whichever order
        // the teardown left them -- is measured where it
        // stands (presentation layers, bounds inflation and
        // all) and walked from exactly that rect to the
        // window's, its own bounds reasserted each tick after
        // any layout the tap provoked has run. A layer already
        // full size interpolates full to full; the shrunk one
        // the eye is looking at can only arrive gradually,
        // on the cards' and the blur's own progress. The log
        // names each layer's measured rect, so one device log
        // says outright which layer had been lying.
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
        exitLayers = []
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
                exitLayers.append(ExitLayer(view: view, name: name,
                                            bounds: view.bounds,
                                            fromRect: fromOverride ?? rect,
                                            toRect: toRect))
                layerLog.append(String(
                    format: "%@ rect=%.0f,%.0f %.0fx%.0f scale=%.3f bounds=%.0fx%.0f tf=%.3f to=%.0f,%.0f %.0fx%.0f",
                    name, rect.origin.x, rect.origin.y, rect.width, rect.height,
                    scale, view.bounds.width, view.bounds.height, view.transform.a,
                    toRect.origin.x, toRect.origin.y, toRect.width, toRect.height))
            }
            measure(desktopRoot, "root", to: window.bounds)
        }
        desktopShrinkHeld = false
        desktopShrinkTransform = nil
        desktopShrinkReleasing = true
        exitBlurFrom = HomeWallpaperLayer.takeDesktopBlurForExit()
        exitFrozenFrom = frozenBackdrop?.alpha ?? 0
        exitShareFrom = 0
        // A dimming share still travelling (ground tapped inside
        // its 0.70s) joins this progress too, from the alpha on
        // the glass -- never cut off at the teardown as a step.
        if let share = teardownSoftener {
            exitShareFrom = CGFloat(share.layer.presentation()?.opacity ?? Float(share.alpha))
            share.layer.removeAllAnimations()
            share.alpha = exitShareFrom
        }
        exitDone = completion
        exitBegan = CACurrentMediaTime()
        LCNavLog("[LCNav] switcher exit: measured layers %.2fs blur=%.3f cardsTo=%.0f crossfade=%@ baked=%@ %@",
                 duration, exitBlurFrom, exitStackToX,
                 "none", "none",
                 layerLog.joined(separator: " | "))
        // Progress nought on the glass first, in this breath:
        // the frame the tap commits is the frame the hand was
        // looking at, whatever the link's first tick timing.
        applyExitProgress(0, raw: 0)
        let link = CADisplayLink(target: self, selector: #selector(unifiedExitTick))
        link.add(to: .main, forMode: .common)
        exitLink = link
    }

    /// One eased progress, every part in the same call: cards
    /// left, the still's desktop home, the blur's fraction,
    /// any share. None can be a frame ahead of another.
    func applyExitProgress(_ p: CGFloat, raw: CGFloat) {
        func mix(_ f: CGAffineTransform, _ t: CGAffineTransform) -> CGAffineTransform {
            CGAffineTransform(a: f.a + (t.a - f.a) * p, b: f.b + (t.b - f.b) * p,
                              c: f.c + (t.c - f.c) * p, d: f.d + (t.d - f.d) * p,
                              tx: f.tx + (t.tx - f.tx) * p, ty: f.ty + (t.ty - f.ty) * p)
        }
        stackView.transform = mix(exitStackFrom,
                                  CGAffineTransform(translationX: exitStackToX, y: 0))
        // Any layout the tap (or the last tick) provoked runs
        // first, so the geometry written next is the last
        // word this frame: a window re-framing its root view
        // under a transform is answered in the same breath,
        // before anything renders.
        desktopWindow?.layoutIfNeeded()
        if let window = desktopWindow {
            for layer in exitLayers {
                guard let view = layer.view, view.window === window else { continue }
                let from = layer.fromRect
                let to = layer.toRect
                let rect = CGRect(
                    x: from.origin.x + (to.origin.x - from.origin.x) * p,
                    y: from.origin.y + (to.origin.y - from.origin.y) * p,
                    width: from.width + (to.width - from.width) * p,
                    height: from.height + (to.height - from.height) * p)
                // Bounds whole, centre and scale from the rect:
                // at p nought this is the measured glass exactly,
                // whatever transform or frame produced it.
                view.bounds = layer.bounds
                let mid = CGPoint(x: rect.midX, y: rect.midY)
                view.center = view.superview?.convert(mid, from: window) ?? mid
                view.transform = CGAffineTransform(
                    scaleX: rect.width / layer.bounds.width,
                    y: rect.height / layer.bounds.height)
            }
        }
        HomeWallpaperLayer.showDesktopBlurExitFraction(exitBlurFrom * (1 - p))
        frozenBackdrop?.alpha = exitFrozenFrom * (1 - p)
        teardownSoftener?.alpha = exitShareFrom * (1 - p)
    }

    @objc func unifiedExitTick() {
        let raw = min(max((CACurrentMediaTime() - exitBegan) / exitDuration, 0), 1)
        // Ease in and out, literally shared by all parts.
        let p = CGFloat(raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2)
        applyExitProgress(p, raw: CGFloat(raw))
        guard raw >= 1 else { return }
        exitLink?.invalidate(); exitLink = nil
        // The final transaction whole: the live root, untouched
        // under the opaque still for the whole travel, takes
        // identity (and its window's frame, if UIKit re-framed
        // it under a transform meanwhile) in the same breath
        // the still leaves and the blur is already nothing.
        if let root = desktopRoot {
            root.transform = .identity
            if let window = desktopWindow, root.superview === window {
                root.frame = window.bounds
            }
        }
        exitLayers = []
        HomeWallpaperLayer.showDesktopBlurExitFraction(0)
        desktopShrinkReleasing = false
        LCNavLog("[LCNav] switcher exit: landed, desktop identity, blur gone, teardown now")
        let done = exitDone; exitDone = nil; done?()
    }

    /// Everything lent given back and everything swiped away closed, so
    /// no picture, card or half-closed app outlives the window.
    func tearDown() {
        // Unanimated exits (an app whole on the glass, a peek
        // retreated) give the desktop back in this same
        // transaction; a spring already carrying it home is
        // left to land -- its model is identity already.
        if desktopShrinkHeld { releaseDesktopShrink(duration: nil) }
        restoreCoverSiblingsAll()
        for card in departing {
            card.releasePicture()
            card.closeCard()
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
        // A screen that changed shape: a shrink measured on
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
            frozenBackdrop?.frame = view.bounds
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
        let width = min((size.width * 0.70).rounded(), available * aspect)
        let picture = CGSize(width: width, height: (width / aspect).rounded())
        let cardHeight = header + picture.height
        return Metrics(pictureSize: picture, cardHeight: cardHeight,
                       // A header icon's height above centre, icon,
                       // name and card together: one frame moves.
                       top: max(safe.top + 8, (size.height - cardHeight) / 2
                                - (HomeAppSwitcherCard.headerHeight - 1)))
    }

    /// Every card the same centred frame; the stack is transforms.
    func positionCards() {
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

    func snap(velocity: CGFloat) {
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
    @objc func groundTapped() {
        guard !isOpeningCard, !handCommitted else { return }
        // Read at execution, never at the tap: queued behind a
        // cover's teardown, the zoom window standing at the tap
        // is that very cover, home and gone by the time this runs.
        commitToStage("ground tap home") {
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
        // Opened by this tap, so the newest card from here: the
        // desktop's cards centre it, and a pause inside it
        // centres the app this one was chosen over.
        HomeAppSwitcher.noteCardOpened(guestUUID: card.app?.appUUID,
                                       builtInID: card.builtInID)
        if let id = card.builtInID {
            LCNavLog("[LCNav] switcher built-in card tapped: %@ opener=%@",
                     id, HomeAppSwitcher.builtInOpener != nil ? "set" : "MISSING")
            // Grown from the card where a picture can grow; the
            // screen itself arrives unanimated under the full
            // screen picture, never by way of the desktop or its
            // icon. No picture (or Reduce Motion) keeps the
            // ordinary icon zoom whole.
            if grow(card, contentGrace: 0.12,
                    then: { HomeAppSwitcher.builtInOpener?(id, true) },
                    settled: { HomeAppSwitcher.builtInOnScreen.contains(id) }) {
                return
            }
            commitToStage("built-in card open, no growth") {
                HomeAppSwitcher.dismiss(animated: false) {
                    HomeAppSwitcher.builtInOpener?(id, false)
                }
            }
            return
        }
        guard let uuid = card.app?.appUUID else { return }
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
        if let decorated = card.decorated, decorated.isMaximized,
           grow(card, contentGrace: 0.38, then: {
               decorated.lc_nextZoomOpenUnanimated = true
               _ = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: uuid, from: nil)
           }, settled: {
               decorated.view.window != nil && !decorated.view.isHidden
                   && decorated.view.alpha >= 0.1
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
        // No still shield: the one live blur stays in the main
        // window over the live desktop, and the live app mounts
        // only once the grown picture is the screen (old order).
        return false
    }

    /// The card into its app, iOS's way, with what this can
    /// honestly reach: a copy of the card's own picture, stood
    /// exactly where the card stands on the glass this instant
    /// (presentation layers, so a card tapped mid-spring is met
    /// where it is), grown to the full screen while the rest of
    /// the stack and the card's name go, its corners squaring as
    /// it grows, the real app mounting under the opaque
    /// ground in parallel (`standGroundForCardOpen`). The lent
    /// pictures are given back only at the teardown — the guest's cached picture
    /// is the very one its cover is about to install, and taking
    /// it back out of that cover afterwards is the flash this
    /// ordering exists to not have — and the real thing raised
    /// unanimated underneath. The picture stands until the real
    /// window is up and showing (`settled`, asked every 50ms; a
    /// built-in has nothing here to ask, so it gets a fixed beat
    /// for SwiftUI to put its screen up), or the deadline, and
    /// only then does this window go, unanimated, live picture
    /// where the still one stood. Said plainly: the still can
    /// stand a beat at the full screen while the guest resumes,
    /// and a guest whose screen changed while it was away swaps
    /// pictures at that one frame, as iOS's own snapshot does.
    /// False, nothing touched, with no picture to grow, a
    /// picture not the screen's shape, or Reduce Motion.
    func grow(_ card: HomeAppSwitcherCard, contentGrace: TimeInterval,
                      then openReal: @escaping () -> Void,
                      settled: (() -> Bool)?) -> Bool {
        guard !UIAccessibility.isReduceMotionEnabled,
              view.bounds.width > 8, view.bounds.height > 8,
              let copy = card.growthPictureCopy(screenSize: view.bounds.size)
        else { return false }
        let start = card.pictureRect(in: view)
        guard start.width > 24, start.height > 24 else { return false }
        isOpeningCard = true
        openingGrowthDone = false
        openingFastForwarded = false
        openingGrowthDoneWork = nil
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
        // under one opaque picture the eye already had.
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
        let cardRadius = min(max(start.width * (42 / 281), 16), 48)
        overlay.layer.cornerRadius = cardRadius / max(scale, 0.1)
        overlay.transform = CGAffineTransform(scaleX: scale, y: start.height / view.bounds.height)
            .concatenating(CGAffineTransform(translationX: start.midX - view.bounds.midX,
                                             y: start.midY - view.bounds.midY))
        overlay.alpha = card.pictureAlpha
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
        growthShadow.alpha = card.pictureAlpha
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
        // Stage work either way -- a cover still being torn
        // down under the cards queues the mount behind it,
        // the growth never waiting.
        var handoffAsked = false
        func askHandoff() {
            guard !handoffAsked else { return }
            handoffAsked = true
            whenStageReady("grown card open") { [weak self] in
                guard let self, self.isOpeningCard else { return }
                self.handOffGrownCard(card, overlay: overlay,
                                      growthShadow: growthShadow,
                                      contentGrace: contentGrace, tappedAt: tappedAt,
                                      then: openReal, settled: settled)
            }
        }
        UIView.animate(withDuration: 0.46, delay: 0,
                       usingSpringWithDamping: 1.0, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState]) {
            overlay.transform = .identity
            overlay.alpha = 1
            growthShadow.transform = .identity
            growthShadow.alpha = 1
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
                                  growthShadow: UIView, contentGrace: TimeInterval,
                                  tappedAt: Date,
                                  then openReal: @escaping () -> Void,
                                  settled: (() -> Bool)?) {
        // The picture is the screen, and the cards stand
        // whole behind it until the real thing is proven up.
        // Tearing them down first and dropping the still at a
        // deadline was the failure on device: a presentation
        // SwiftUI delayed or dropped (a cover still settling
        // under the cards, a fixed 0.38s for a built-in)
        // left nothing but the desktop. Now the open is
        // retried twice, the still goes only once the real
        // window or screen is on the glass (plus a beat for
        // its first frame), and a real failure puts the
        // switcher back exactly as it stood.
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
                 "NONE (old order)")
        let began = Date()
        var retries = 0
        var dissolveStarted = false
        // No guard stands over the ground any more: it is at
        // the back of this window, a level above the cover
        // being presented (see `standGroundForCardOpen`), so
        // the mount below is unseen whatever clock SwiftUI
        // and UIKit insert it on. Where no ground could stand
        // this only runs at the landing, the picture already
        // the screen, as it always did.
        openReal()
        // The still let go over the live app, once, whichever
        // asks first: its grace running out untouched, or the
        // hand's first touch on the app under it. Never a
        // recheck, a retry or the cards restored from here --
        // the app was proven live before either could be
        // asked, and by now the hand may already be scrolling
        // it or swiping it home, so a `settled` gone false is
        // the person using their app, not an open failing.
        // (The old recheck after the grace could only ever
        // have seen that, touches having been shielded until
        // the window went down; it is gone with the shield's
        // wait.) Blur off while the still is still the whole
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
        // later than the grace still cut through). Asked by
        // a touch it is 0.16: the hand is already moving the
        // app under the still, and a frozen ghost cross-faded
        // over scrolling content for the whole 0.22 reads as
        // the app lagging the finger it is in fact following.
        // The ceiling stands either way: no host signal
        // reports a remote video layer's first real frame, so
        // a hand that touches a guest inside its decoder's
        // black stretch can be shown that black -- its own
        // ask for the live app now, where an untouched open
        // still waits the whole grace out unseen.
        func dissolveStill(_ reason: String, duration: TimeInterval) {
            guard !dissolveStarted, self.isOpeningCard else { return }
            dissolveStarted = true
            self.openingGrowthDoneWork = nil
            (self.view.window as? HomeAppSwitcherWindow)?.onLiveAppTouch = nil
            // The ground out whole in this same breath, while
            // the picture is still the opaque screen: left
            // standing it would be the desktop between still
            // and app, and the dissolve would reveal IT.
            // Only ever reached with the picture full screen
            // (landed, or fast-forwarded there by the touch).
            HomeWallpaperLayer.setDesktopBlur(false, duration: 0)
            growthShadow.removeFromSuperview()
            self.teardownSoftener?.removeFromSuperview()
            self.teardownSoftener = nil
            self.frozenBackdrop?.isHidden = true
            LCNavLog("[LCNav] card-handoff: grace=%.2fs elapsed=%.2fs reason=%@, dissolving still over live app",
                     contentGrace, Date().timeIntervalSince(began), reason)
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState]) {
                overlay.alpha = 0
            } completion: { _ in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                HomeAppSwitcher.dismiss(animated: false, liveAppAlreadyInHand: true)
                CATransaction.commit()
            }
        }
        func poll(after delay: TimeInterval) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                guard let self, self.isOpeningCard else { return }
                let elapsed = Date().timeIntervalSince(began)
                if settled?() == true {
                    // In a window is NOT rendered. Frame-proven
                    // 2026-12-20 (the recording abe78f2 was
                    // built from, re-read): the handoff frame
                    // itself cut to a guest whose UI stood but
                    // whose video layer was BLACK, for three
                    // recorded frames, then the picture came
                    // back -- the decoder re-presenting after
                    // the foreground diff. abe78f2 polished
                    // corners and REMOVED 0.12s of wait, so it
                    // handed over earlier into that same black
                    // stretch: the flash could not change. So
                    // the still still stands over the whole
                    // resume, `contentGrace` past the live
                    // window standing (0.38s guest -- the black
                    // stretch measured ~0.25s from the window
                    // showing; 0.12s built-in, no remote
                    // decoder), and dissolves on the clock it
                    // always did -- untouched.
                    //
                    // Touches from this frame, growth running or
                    // not: the live app proven standing under
                    // the ground -- a guest unhidden with its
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
                    func firstTouch() {
                        guard self.isOpeningCard, !dissolveStarted else { return }
                        LCNavLog("[LCNav] card-handoff: first touch %.2fs after tap, growth %@",
                                 Date().timeIntervalSince(tappedAt),
                                 self.openingGrowthDone ? "landed" : "running, fast-forwarding")
                        if self.openingGrowthDone {
                            dissolveStill("first touch", duration: 0.16)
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
                                       options: [.curveEaseOut, .beginFromCurrentState]) {
                            overlay.transform = .identity
                            overlay.alpha = 1
                            growthShadow.transform = .identity
                            growthShadow.alpha = 1
                            for other in self.cards where other !== card {
                                other.applyCardTransform()
                            }
                            card.setHeaderAlpha(0, icon: 0)
                        } completion: { _ in
                            self.openingGrowthDone = true
                            dissolveStill("first touch mid-growth", duration: 0.12)
                        }
                    }
                    if let window = self.view.window as? HomeAppSwitcherWindow {
                        window.onLiveAppTouch = {
                            // A runloop on, never inside the hit
                            // test routing this very touch.
                            DispatchQueue.main.async { firstTouch() }
                        }
                        window.passesTouchesToLiveApp = true
                    }
                    LCNavLog("[LCNav] card-handoff: touches live %.2fs after tap (mount %.2fs, growth %@), still stands its grace unless touched",
                             Date().timeIntervalSince(tappedAt), elapsed,
                             self.openingGrowthDone ? "landed" : "running")
                    // Untouched: the OLD visual clock, whole --
                    // a grace after the landing, never the
                    // landing itself. #87 overlapped mount and
                    // growth and dissolved at the landing, so
                    // the still-to-live swap (a guest un-dimming
                    // its paused video, traffic lights arriving
                    // under the still, text sharpening) landed
                    // in the very frames the eye was still
                    // following the card home: frame-measured
                    // 2026-12-21, the video region travelling
                    // 20 to 50 in the four recorded frames after
                    // the corners squared, where the old order
                    // made that same swap a grace later, on a
                    // screen long settled, and was never called
                    // a flash. The hand loses nothing by it:
                    // touches went live above, at the mount, and
                    // a first touch dissolves at once whenever
                    // it lands -- only an untouched picture
                    // stands its grace, exactly as it did before
                    // the parallel mount. Settled after the
                    // landing (a slow mount), the grace runs
                    // from here, as it always did.
                    func dissolveAfterGrace(_ reason: String) {
                        DispatchQueue.main.asyncAfter(deadline: .now() + contentGrace) {
                            guard self.isOpeningCard, !dissolveStarted else { return }
                            dissolveStill(reason, duration: 0.22)
                        }
                    }
                    if self.openingGrowthDone {
                        dissolveAfterGrace("grace")
                    } else if !self.openingFastForwarded {
                        self.openingGrowthDoneWork = {
                            dissolveAfterGrace("grace after the landing")
                        }
                    }
                } else if (elapsed > 0.45 && retries < 1) || (elapsed > 1.0 && retries < 2) {
                    retries += 1
                    LCNavLog("[LCNav] switcher card growth: not up yet, retry %d", retries)
                    openReal()
                    poll(after: 0.016)
                } else if elapsed > 1.7 {
                    LCNavLog("[LCNav] switcher card growth: open failed, cards restored")
                    // The cards stand again, so the bar the
                    // growth brought back goes again, on the
                    // stack's return below.
                    HomeAppSwitcher.setStatusBarHidden(true, duration: 0.30)
                    overlay.removeFromSuperview()
                    growthShadow.removeFromSuperview()
                    // The ground back to the main window first:
                    // the cards stand again over it there, and
                    // every exit below reads it where it lives.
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
                } else {
                    poll(after: 0.016)
                }
            }
        }
        // No beat before asking, and a frame between asks
        // after that, not 0.04: the first check used to land
        // 0.04 in whatever SwiftUI had already done, and a
        // built-in proven at 0.07 was only heard of at 0.12
        // (the log's grace=0.12 elapsed=0.23) -- that slack
        // was the hand's now that touches go live the frame
        // this hears it. Bounded by the deadline above, a
        // few dozen main-thread reads of a window and a set
        // at worst, nothing resident past the handoff. The
        // still standing frozen at the full screen is itself
        // what the eye catches (a paused video, then life);
        // the real window proven standing under it before a
        // touch or a dissolve is the part that matters.
        poll(after: 0)
    }

    /// A card swiped up: out of the stack at once, the rest sliding
    /// over as it flies, and its app closed — the red dot's own
    /// close, split partner promoted, zoom taken down, dock entry
    /// dropped by the exit report — when the card has gone, so a
    /// guest terminating under its own picture cannot blank the
    /// card mid-flight. The last card gone is the switcher gone,
    /// as on iOS.
    func swipeAway(_ card: HomeAppSwitcherCard) {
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
                // Off the top at full strength, never faded out
                // on the way; only Reduce Motion, which flies
                // nothing anywhere, takes the card down by alpha.
                card.swipeY = flownY
                card.applyCardTransform()
            } else {
                card.alpha = 0
            }
            self.layoutStack()
        } completion: { [weak self] _ in
            guard let self, let gone = self.departing.firstIndex(where: { $0 === card }) else { return }
            self.departing.remove(at: gone)
            card.releasePicture()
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
    }
}
