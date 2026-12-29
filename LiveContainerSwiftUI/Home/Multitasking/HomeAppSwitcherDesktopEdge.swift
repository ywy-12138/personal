//
//  HomeAppSwitcherDesktopEdge.swift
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
//  picture is captured fresh; out of sight it is the window's
//  switcher clone, copied for the card
//  (DecoratedAppSceneViewController lc_takeSwitcherPicture --
//  the copy is the card's own, the clone stays with the
//  window for the next raise). The still persisted on disk
//  (`LCSwitcherStillStore`) is asked for either way and
//  cross-faded in where it is newer than memory's picture
//  -- memory's can be a black decoder frame, the guest's
//  later self-capture on disk the real interface -- or
//  where memory has shed its clone altogether; the icon
//  alone stands only where no still exists anywhere.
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

/// The desktop's door: a window-level screen-edge pan on EACH
/// edge, answering only to a pause — a little way in (16 points) and still inside 12 points
/// for 0.25 seconds,
/// either hand. A quick swipe from either edge opens nothing
/// here, and it is not stolen either: these pans recognise
/// alongside the pages' own pan rather than instead of it, so the
/// desktop turns under a travelling finger exactly as it always
/// did, edge or not, and only a hand that actually stopped well
/// in is ever answered — with the cards where a card can stand,
/// and where none can, two light taps in the hand and the desktop
/// left exactly as it stands, the finger still the pages' to
/// finish with. That is also why nothing here asks whether a card
/// exists before the pause: an empty desktop has to be able to
/// say so, and asking early was what used to take its edge away.
///
/// What is still gated, at touch-down and again at the pause, is
/// the desktop being the plain desktop: phone, no edit mode,
/// search, open folder, presented screen, launch zoom or guest
/// cover. In any of those the edges belong to what is standing
/// there, whole.
///
/// What this costs, plainly. The quick bar's right-edge swipe
/// (MultitaskDockView) is required to fail by the right pan here,
/// so on the plain desktop one hand is never answered twice —
/// the bar out at 30 points and the cards up at the pause — and
/// the bar keeps its ear, tapped or pulled, and its edge wherever
/// this door is gated off. A page dragged well in and paused on
/// has travelled under the finger, so the cards rise over a
/// desktop mid-turn; the pages' pan is cancelled as they do, and
/// a paging desktop let go at no speed settles back to the page
/// it left, under the blur. And a small or split guest scene
/// standing over an edge takes its touches to the guest process,
/// where no host window gesture can see them.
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
        /// Our own pan, not `UIScreenEdgePanGestureRecognizer`.
        /// The system edge pan was why the desktop still turned
        /// under an edge hand *sometimes*: it only recognises
        /// inside its own (narrower, private) rim and on its own
        /// direction terms, so a finger landing in the outer part
        /// of our 24 points, or travelling with enough vertical
        /// in it, failed it — and a paging pan required to fail
        /// by a recognizer that just failed is free to page. A
        /// plain pan gated by `shouldReceive` to the 24 points
        /// begins on any real movement from that rim, any
        /// direction, fast or slow, and never fails a drag it
        /// received; a tap still never begins it, so edge icons
        /// keep their taps, and a still long press begins before
        /// it, so edit mode keeps its door.
        final class EdgePan: UIPanGestureRecognizer {
            var isLeft = false
        }
        var edgePans: [EdgePan] = []
        /// Pans already told to wait for the edges, weak: the
        /// paging scroll view's above all. Explicit
        /// `require(toFail:)`, not the delegate question alone —
        /// whether UIKit asks `shouldBeRequiredToFailBy` about a
        /// scroll view's own pan, and when, is its business; a
        /// requirement standing on the recognizer is not.
        let boundPans = NSHashTable<UIGestureRecognizer>.weakObjects()
        var lastBindAt: TimeInterval = 0
        /// The one edge this hand came in from. A second hand on
        /// the other edge mid-pause is nobody's gesture here.
        weak var activePan: EdgePan?
        var dwellWork: DispatchWorkItem?
        var dwellGeneration = 0
        var dwellAnchor: CGPoint?
        /// This pan's pause length, read where it begins from
        /// the same tuning the in-app edge driver reads where
        /// its touch lands, so both doors dwell alike.
        var dwellDuration = HomeZoomAnimationSettings.defaults.holdDuration
        /// How far in this hand must travel before the pause
        /// arms, read with the dwell where the pan begins
        /// from the same tuning (Adjust System Animation's
        /// edge trigger distance; 16 points by default).
        var edgeTriggerDistance = HomeZoomAnimationSettings.defaults.edgeTriggerDistance
        /// This finger already asked — the cards are up, refused,
        /// or answered with two taps — and is not asked again
        /// under the same hand.
        var firedThisTouch = false
        /// The pause happened over cards that can stand, tapped
        /// once in the hand, and nothing has moved: the cards
        /// are for this finger's release, if it lets go still
        /// armed. Pulled back to the rim first, the pause is
        /// taken back.
        var holdArmed = false
        /// This drag's peek: cards exist (asked once, at the
        /// drag's start), and they stand off the left edge
        /// following the finger. `isEligible` lets this door's
        /// own peek through, nobody else's switcher.
        var peekHasCards = false
        var peekUp = false

        func install(on window: UIWindow) {
            if let pan = edgePans.first, pan.view === window {
                // The desktop under the window changes shape
                // (pages rebuilt, the quick bar raised): pans that
                // arrived since the last walk get their requirement
                // here, at most once a second, never per update.
                if CFAbsoluteTimeGetCurrent() - lastBindAt > 1 {
                    bindRequirements(in: window)
                }
                return
            }
            remove()
            for isLeft in [true, false] {
                let pan = EdgePan(target: self, action: #selector(edgePanned(_:)))
                pan.isLeft = isLeft
                pan.maximumNumberOfTouches = 1
                pan.delegate = self
                window.addGestureRecognizer(pan)
                edgePans.append(pan)
            }
            bindRequirements(in: window)
        }

        /// Every other pan in the window waits for both edges to
        /// fail — the paging scroll view's first, the quick bar's
        /// edge swipe and SwiftUI's drags with it. Harmless away
        /// from the rim: an edge pan that never received the touch
        /// (`shouldReceive` below) has failed it by construction,
        /// so ordinary paging, pull-to-search and icon drags wait
        /// on nothing. At the rim of the plain desktop the edge
        /// pan begins on any movement and the rest fail whole, so
        /// the desktop cannot move a point under that hand —
        /// quick swipe, pause and pull-back alike. What that
        /// costs, plainly: a drag begun in the outer 24 points of
        /// the plain desktop is this door's, pull-to-search from
        /// the rim and an icon dragged straight off it included
        /// (a long press first still enters edit mode, where this
        /// door is gated off and dragging is untouched).
        func bindRequirements(in window: UIWindow) {
            lastBindAt = CFAbsoluteTimeGetCurrent()
            func walk(_ view: UIView) {
                // A hidden subtree arbitrates no touch; walking
                // it at every edge touch-down (the desktop keeps
                // whole pages and covers parked hidden) was the
                // bulk of this scan. Shown again, it is bound by
                // the next throttled install walk.
                if view.isHidden || view.alpha == 0 { return }
                for recognizer in view.gestureRecognizers ?? []
                where recognizer is UIPanGestureRecognizer
                    && !edgePans.contains(where: { $0 === recognizer })
                    && !boundPans.contains(recognizer) {
                    boundPans.add(recognizer)
                    for pan in edgePans { recognizer.require(toFail: pan) }
                }
                for subview in view.subviews { walk(subview) }
            }
            walk(window)
        }

        func remove() {
            cancelDwell()
            for pan in edgePans {
                pan.view?.removeGestureRecognizer(pan)
            }
            edgePans = []
            boundPans.removeAllObjects()
            activePan = nil
            // Whole state, not just the pans: a coordinator
            // removed mid-peek and reinstalled carried peekUp /
            // holdArmed into the next life, and peekUp alone
            // makes `isEligible` true under the cards.
            holdArmed = false
            firedThisTouch = false
            peekUp = false
            peekHasCards = false
        }

        /// The plain desktop, asked at touch-down and again at the
        /// pause: a desktop that changed under the finger (a folder
        /// opened by the other hand, a search raised) gets neither
        /// cards nor taps. Whether a card can stand is deliberately
        /// no part of it — see the door's head.
        var isEligible: Bool {
            guard let model, SharedModel.isPhone, !HomeAppSwitcher.isShown || peekUp,
                  !MultitaskDockManager.shared.isZoomPresented,
                  LCZoomCoverState.shared.cover == nil,
                  !model.isEditing, !model.isSearching, model.searchPresence == 0,
                  !model.isFolderShown, model.presentedScreen == nil,
                  model.launchZoom == nil, model.drag == nil
            else { return false }
            return true
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldReceive touch: UITouch) -> Bool {
            // A window recognizer is offered every touch, so the
            // cheap question first: nowhere near its own edge is
            // never this recognizer's, and no eligibility — the
            // dock manager above all — is touched for an ordinary
            // tap. The strip is narrower than the recognizer's own
            // reach, so a finger that plainly meant a page or an
            // icon near the edge is never even watched. Ineligible
            // at the edge, whatever stands there keeps it whole.
            guard let pan = gestureRecognizer as? EdgePan,
                  let view = pan.view else { return false }
            let x = touch.location(in: view).x
            let atEdge = pan.isLeft ? x <= 24 : x >= view.bounds.width - 24
            guard atEdge, isEligible else { return false }
            // No binding walk on the touch's own path. The
            // throttled walk here still ran at nearly every
            // edge touch-down -- a second is nothing between
            // swipes -- walking the whole visible window
            // tree inside the first frames of the swipe it
            // arbitrates, to re-find pans already bound:
            // the edge that stutters as the finger lands.
            // A pan rebuilt since install's walk is covered
            // for this touch by the delegate's live
            // `shouldBeRequiredToFailBy` answer below, which
            // needs no list, and gets its standing
            // requirement at the next install walk -- the
            // SwiftUI update that rebuilt it asks install
            // again, off the touch's path.
            return true
        }

        /// Never alongside anything. A touch this door received
        /// at all landed within 24 points of an edge of the plain
        /// desktop, and that hand is this door's whole: the pages
        /// do not turn under it, not on the way to a pause, not
        /// on a quick swipe either — the desktop standing still
        /// while an edge is pulled is the point, and a page
        /// dragged in under the cards was the failure. A finger
        /// anywhere else was never received here (`shouldReceive`
        /// above), so ordinary paging is untouched whole.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }

        /// Every other pan waits for this edge to fail — the
        /// paging scroll view's above all, and the quick bar's
        /// right edge with it. An inward pull from the rim is
        /// this door's, so those fail; a hand that turns out not
        /// to be an edge pull at all (straight up the glass, say)
        /// fails this recognizer and gives the touch on. Gated
        /// off, this door never receives the touch and nobody
        /// waits on it.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            otherGestureRecognizer is UIPanGestureRecognizer
                && !edgePans.contains(where: { $0 === otherGestureRecognizer })
        }

        @objc func edgePanned(_ gesture: EdgePan) {
            guard let window = gesture.view else { return }
            switch gesture.state {
            case .began:
                guard activePan == nil || activePan === gesture else { return }
                activePan = gesture
                let tuning = HomeZoomAnimationSettings.tuning
                dwellDuration = tuning.holdDuration
                edgeTriggerDistance = tuning.edgeTriggerDistance
                firedThisTouch = false
                holdArmed = false
                peekUp = false
                peekHasCards = HomeAppSwitcher.hasRunningCards
                cancelDwell()
                updateDwell(gesture, in: window)
                updatePeek(gesture, in: window)
            case .changed:
                guard activePan === gesture else { return }
                updateDwell(gesture, in: window)
                updatePeek(gesture, in: window)
            case .ended:
                guard activePan === gesture else { return }
                cancelDwell()
                let armed = holdArmed
                holdArmed = false
                firedThisTouch = false
                activePan = nil
                // Let go still armed: now the cards, over a
                // desktop that never moved. There is no held
                // picture here to spring from, so the stack
                // travels in from the left as it always has from
                // the desktop, and nothing spreads under a finger
                // still down.
                let releaseTravel = gesture.isLeft
                    ? gesture.translation(in: window).x
                    : -gesture.translation(in: window).x
                // Distance alone commits, as on the cover's
                // door: past the commit line the cards commit at
                // whatever speed the hand let go; short of it
                // they retreat, however fast the swipe was. A
                // pause still armed commits from wherever it
                // armed, as before. The line rides the
                // edge-trigger slider -- 90 at its 16-point
                // default, 2.5 points per point of trigger -- so
                // asking the trigger for a longer pull asks this
                // door for one too, instead of the fixed 90
                // committing under a slider set to 40.
                let commitTravel = 50 + edgeTriggerDistance * 2.5
                if peekUp, armed || releaseTravel >= commitTravel {
                    // The cards the finger was already holding a
                    // little way in, carried from there to the
                    // centre — no second entrance.
                    peekUp = false
                    let shown = HomeAppSwitcher.commitPeek()
                    if !shown {
                        HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                        // No cards took the pause: its warmed window
                        // and its faded bar go with it (a switcher
                        // somehow standing keeps both).
                        HomeAppSwitcher.cancelPrewarmedWindow()
                    }
                    LCNavLog("[LCNav] switcher desktop peek committed edge=%@ shown=%@",
                             gesture.isLeft ? "left" : "right", shown ? "yes" : "no")
                } else if peekUp {
                    peekUp = false
                    HomeAppSwitcher.cancelPeek()
                } else if armed || releaseTravel >= commitTravel, isEligible, HomeAppSwitcher.hasRunningCards {
                    let shown = HomeAppSwitcher.show()
                    if !shown {
                        HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                        HomeAppSwitcher.cancelPrewarmedWindow()
                    }
                    LCNavLog("[LCNav] switcher desktop hold released edge=%@ shown=%@",
                             gesture.isLeft ? "left" : "right",
                             shown ? "yes" : "no")
                } else {
                    // Armed once but no longer eligible, or nothing
                    // left to card: the pause ends whole here, its
                    // warmed window and faded bar included, never
                    // left standing over a plain desktop.
                    HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                    HomeAppSwitcher.cancelPrewarmedWindow()
                }
            case .cancelled, .failed:
                guard activePan === gesture else { return }
                cancelDwell()
                if peekUp { peekUp = false; HomeAppSwitcher.cancelPeek() }
                HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                HomeAppSwitcher.cancelPrewarmedWindow()
                holdArmed = false
                firedThisTouch = false
                activePan = nil
            default:
                break
            }
        }

        /// Cards behind the desktop, drawn in from the left
        /// with the finger from its first points — either
        /// edge, the stack always lives on the left — the
        /// desktop itself unmoved; the pause only locks
        /// them, and letting go armed carries them on to
        /// the centre. Nothing behind, nothing peeks; the
        /// pause's two taps still say so.
        func updatePeek(_ gesture: EdgePan, in window: UIView) {
            guard peekHasCards else { return }
            let translation = gesture.translation(in: window)
            let travel = gesture.isLeft ? translation.x : -translation.x
            // The cards slide in with the finger from its
            // first points, small and growing; the pause
            // only locks them. A quick swipe shows them
            // travelling and takes them back at the lift.
            // The peek shows at the edge trigger's proportion of
            // its default (6 points at 16), so a longer trigger
            // does not show the cards on a pull it would not arm on.
            if !peekUp, travel > edgeTriggerDistance * 6 / 16 {
                peekUp = HomeAppSwitcher.showPeek()
            }
            guard peekUp else { return }
            HomeAppSwitcher.updatePeek(travel: travel)
        }

        /// The pause's numbers, read off this finger whichever edge
        /// it came in from: armed well in, disarmed pulled back
        /// inside the line or wandered far up or down the glass,
        /// re-anchored and re-timed whenever the hand leaves a
        /// 12-point radius, so a slow drag across never fires
        /// mid-travel and only a hand that actually stopped does.
        /// Stopped for the dwell is the pause: long enough
        /// that a page being turned, however slowly it is let go,
        /// is not one, short enough that the cards answer the hand
        /// that meant them without being waited for.
        func updateDwell(_ gesture: EdgePan, in window: UIView) {
            guard !firedThisTouch else { return }
            let translation = gesture.translation(in: window)
            let travel = gesture.isLeft ? translation.x : -translation.x
            let point = gesture.location(in: window)
            // A little way in is enough (the user asked for a
            // short pull and a pause, not a haul well across):
            // the tuning's trigger distance arms (16 points
            // by default), half of it disarms, so the trigger
            // never arms and disarms on the same line and the
            // hysteresis gap scales with the slider -- the cap
            // at the old 8 left the gap fixed however long a
            // trigger was asked for. A fast page swipe is
            // never stolen — it either keeps travelling (every
            // 12 points re-anchors and re-times the dwell) or
            // lifts well inside the dwell, which cancels
            // it whole; only a hand that actually stopped fires.
            let armingTravel = edgeTriggerDistance
            let disarmingTravel = armingTravel / 2
            if holdArmed {
                // Armed and still down: the desktop stands still
                // however far the hand travels, and only pulling
                // back to the rim (or far up or down the glass)
                // takes the pause back.
                if travel < disarmingTravel || abs(translation.y) > 120 {
                    holdArmed = false
                    // The pause taken back takes its cards back
                    // with it: they showed for the haptic, and
                    // nothing armed is left for them to show for.
                    if peekUp { peekUp = false; HomeAppSwitcher.cancelPeek() }
                    HomeWallpaperLayer.setDesktopBlur(false, duration: 0.24)
                    HomeAppSwitcher.cancelPrewarmedWindow()
                    LCNavLog("[LCNav] switcher desktop hold disarmed")
                }
                return
            }
            if travel < disarmingTravel || abs(translation.y) > 120 {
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
                DispatchQueue.main.asyncAfter(deadline: .now() + dwellDuration, execute: work)
            }
        }

        func fireHold() {
            dwellWork = nil
            dwellAnchor = nil
            dwellGeneration += 1
            guard let edgePan = activePan,
                  edgePan.state == .began || edgePan.state == .changed,
                  !firedThisTouch else { return }
            firedThisTouch = true
            guard isEligible else {
                LCNavLog("[LCNav] switcher desktop hold dropped: no longer eligible")
                return
            }
            // The pause happened and there is nothing behind it:
            // two light taps say so, and nothing else is touched.
            // The desktop stays the desktop, and the hand finishes
            // what it was doing.
            guard HomeAppSwitcher.hasRunningCards else {
                LCNavLog("[LCNav] switcher desktop hold: no cards, two taps")
                HomeAppSwitcher.nothingBehindHaptic()
                if let window = edgePan.view as? UIWindow {
                    HomeAppSwitcher.flashBlur(in: window)
                }
                return
            }
            // Cards can stand, but not yet: one light tap says the
            // pause was read, the desktop has not moved and does
            // not, and the release is where the cards rise.
            firedThisTouch = false
            holdArmed = true
            HomeAppSwitcher.pauseArmedHaptic()
            // The cards' first showing is this haptic: stood off
            // the left edge whole, then drawn in the little way
            // this hand's travel has always shown — the same
            // share under the same cap, only the moment moved,
            // from the drag's first points to the pause itself.
            // The blur follows in the same breath, under them.
            // A refusal (Reduce Motion above all) leaves the
            // release to raise them plain, as it always has.
            if peekHasCards, let window = edgePan.view {
                if !peekUp { peekUp = HomeAppSwitcher.showPeek() }
                if peekUp {
                    let translation = edgePan.translation(in: window)
                    let travel = edgePan.isLeft ? translation.x : -translation.x
                    HomeAppSwitcher.updatePeek(travel: travel)
                }
            }
            // The blur is the scrub's, already travelled with
            // the finger to here; asking it whole at the
            // haptic snapped it.
            LCNavLog("[LCNav] switcher desktop hold armed edge=%@",
                     edgePan.isLeft ? "left" : "right")
        }

        func cancelDwell() {
            dwellGeneration += 1
            dwellWork?.cancel()
            dwellWork = nil
            dwellAnchor = nil
        }
    }
}

/// The desktop's way home, walked by hand for its 0.46s and
/// then gone: one display link, no resident work, no second
/// blur or snapshot. Retained by itself while it runs so the
/// switcher's teardown (0.38s, before this lands) cannot drop
/// the still mid-return -- that drop was the one-frame pop.
/// Critically-damped spring shape, normalised to land exactly
/// at identity, synced with the cards leaving and the blur
/// clearing on their own clocks.
final class HomeDesktopReturn: NSObject {
    static var active: HomeDesktopReturn?
    weak var root: UIView?
    let still: UIView?
    weak var stillRoot: UIView?
    let from: CGAffineTransform
    let duration: TimeInterval
    let began = CACurrentMediaTime()
    var link: CADisplayLink?
    let done: () -> Void
    init(root: UIView?, still: UIView?, stillRoot: UIView?,
                 from: CGAffineTransform, duration: TimeInterval,
                 done: @escaping () -> Void) {
        self.root = root; self.still = still; self.stillRoot = stillRoot
        self.from = from; self.duration = duration; self.done = done
    }
    static func run(root: UIView?, still: UIView?, stillRoot: UIView?,
                    from: CGAffineTransform, duration: TimeInterval,
                    done: @escaping () -> Void) {
        active?.finish()
        let made = HomeDesktopReturn(root: root, still: still, stillRoot: stillRoot,
                                     from: from, duration: duration, done: done)
        active = made
        let link = CADisplayLink(target: made, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        made.link = link
    }
    @objc func tick() {
        let t = min(max((CACurrentMediaTime() - began) / duration, 0), 1)
        if t >= 1 { finish(); return }
        // Ease in and out, the blur's formula: the old spring
        // was 82% home halfway, which read as the desktop
        // enlarging at once (run #62). No overshoot.
        let p = CGFloat(t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2)
        let m = CGAffineTransform(
            a: from.a + (1 - from.a) * p, b: 0, c: 0,
            d: from.d + (1 - from.d) * p,
            tx: from.tx * (1 - p), ty: from.ty * (1 - p))
        root?.transform = m
        stillRoot?.transform = m
    }
    func finish() {
        link?.invalidate(); link = nil
        root?.transform = .identity
        stillRoot?.transform = .identity
        still?.removeFromSuperview()
        if Self.active === self { Self.active = nil }
        done()
    }
}
