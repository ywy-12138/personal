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

/// One running window as a card: its icon and name over its picture, the
/// picture rounded as iOS rounds it, its shadow constant round it.
final class HomeAppSwitcherCard: UIView, UIGestureRecognizerDelegate {
    static let headerHeight: CGFloat = 30
    static let headerGap: CGFloat = 10

    /// A guest card's app and window, both nil on a built-in's;
    /// a built-in card's id, nil on a guest's. Exactly one side
    /// stands, set once from the entry's kind.
    let app: DockAppModel?
    let decorated: DecoratedAppSceneViewController?
    let builtInID: String?

    /// This card closed for good: a guest's window through the
    /// red dot's own close, a built-in simply forgotten — there
    /// is no window and no process behind Settings' card, only
    /// the note that it was left, and swiping it away is saying
    /// the note is done.
    func closeCard() {
        if let decorated {
            decorated.closeWindow()
        } else if let builtInID {
            HomeAppSwitcher.forgetBuiltIn(id: builtInID)
        }
    }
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
    /// Out of the stack sideways while a chosen card grows
    /// into its app (see `grow`): its own number, never the
    /// stack's, so the stack's place for this card is untouched
    /// underneath and a failed open returns it there whole.
    var exitOffsetX: CGFloat = 0

    func applyCardTransform() {
        transform = CGAffineTransform(scaleX: stackScale, y: stackScale)
            .concatenating(CGAffineTransform(translationX: stackOffsetX + exitOffsetX, y: swipeY))
    }

    /// The title alone: only the centred card's shows (the stack
    /// says how much), and the entrance fades the front card's in
    /// as it shrinks off the full screen, where a title at that
    /// scale would stand huge over the picture.
    func setHeaderAlpha(_ alpha: CGFloat, icon: CGFloat) {
        iconView.alpha = icon
        nameLabel.alpha = alpha
    }

    /// The picture and its shadow softened by the stack
    /// together, the header untouched: the icon's own fade is
    /// the stack's number exactly, never multiplied by this
    /// one. The shadow is the one the cards always had --
    /// black, 0.35, radius 18, eight points down -- and it is
    /// constant: stood whole in the entrance's first frame,
    /// never withheld, never faded in inside a spring or
    /// after landing, its opacity and radius never animated
    /// on their own. Those fades were the ring spreading
    /// round the app (a gaussian's visible edge walks outward
    /// as its opacity rises); a constant shadow only ever
    /// travels and scales with the card's own transform, as
    /// iOS's does, and at the takeover it continues the soft
    /// halo the system already had round the held screen
    /// instead of that halo vanishing in one frame. The one
    /// alpha it shares is the body's own, which the entrance
    /// never moves (every card is stood at its settled share
    /// before it travels) and a drag moves only with the card
    /// itself, picture and shadow as one body.
    func setBodyAlpha(_ alpha: CGFloat) {
        pictureView.alpha = alpha
        shadowView.alpha = alpha
    }

    /// How much of the picture the stack is showing -- whole at
    /// the centre, softened behind it -- so a picture grown
    /// from a card behind starts exactly as bright as the card
    /// stood instead of stepping up to opaque at the tap.
    var pictureAlpha: CGFloat { pictureView.alpha }

    /// The icon the card already holds, for the still to
    /// fade back into the desktop slot the zoom emptied.
    var headerIcon: UIImage? { iconView.image }

    /// The picture and its shadow aside while a copy of them
    /// grows (see `grow`): the header is not theirs to take.
    func hidePictureForGrowth() {
        pictureView.isHidden = true
        shadowView.isHidden = true
    }

    func restorePictureAfterGrowth() {
        pictureView.isHidden = false
        shadowView.isHidden = false
    }

    /// A copy of this card's picture to grow into the app, or
    /// nil where there is none or it is not the screen's shape
    /// (a small window letterboxed in its card). A copy, never
    /// the picture itself: the lent one goes back whole before
    /// the real window opens, and its cover may install that
    /// very view.
    func growthPictureCopy(screenSize: CGSize) -> UIView? {
        guard let picture, picture.bounds.width >= 8, picture.bounds.height >= 8,
              screenSize.width > 0, screenSize.height > 0 else { return nil }
        let pictureAspect = picture.bounds.width / picture.bounds.height
        let screenAspect = screenSize.width / screenSize.height
        guard abs(pictureAspect - screenAspect) / screenAspect < 0.10,
              let copy = picture.snapshotView(afterScreenUpdates: false) else { return nil }
        // Whatever scale the card held it at is the card's, not
        // the copy's: it stands at the full screen inside the
        // growing overlay, which carries the one transform.
        copy.layer.removeAllAnimations()
        copy.transform = .identity
        copy.alpha = 1
        copy.isHidden = false
        copy.isUserInteractionEnabled = false
        return copy
    }

    /// Where the picture stands in `view` this instant,
    /// presentation layers first — a card tapped mid-spring or
    /// mid-entrance is met where the glass has it, not where
    /// the model is headed.
    func pictureRect(in view: UIView) -> CGRect {
        if let window = view.window, pictureView.window === window,
           let rect = HomeAppSwitcher.presentationRect(of: pictureView, in: window),
           rect.width > 8, rect.height > 8 {
            return view.convert(rect, from: window)
        }
        return convert(pictureView.frame, to: view)
    }

    let iconView = UIImageView()
    let nameLabel = UILabel()
    let pictureView = UIView()
    /// The picture's shadow, on a view of its own under it:
    /// the picture is clipped to its corners, and a clipped
    /// layer casts nothing.
    let shadowView = UIView()
    /// What stands in the picture's place when the window was never
    /// pictured: the app's icon, large, in the middle of the card.
    let standingIcon = UIImageView()
    var picture: UIView?
    /// The lent picture as it was lent, to give it back that way.
    var lent: (transform: CATransform3D, position: CGPoint, bounds: CGRect, anchor: CGPoint,
                       opacity: Float, hidden: Bool, autoresizing: UIView.AutoresizingMask, interactive: Bool,
                       shadowOpacity: Float, borderWidth: CGFloat)?

    init(_ entry: HomeAppSwitcherViewController.Entry) {
        let title: String
        switch entry.kind {
        case .guest(let app, let decorated):
            self.app = app
            self.decorated = decorated
            builtInID = nil
            title = app.appName
        case .builtIn(let builtIn):
            app = nil
            decorated = nil
            builtInID = builtIn.id
            title = builtIn.title
        }
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button

        // The icon already drawn for the Home Screen, never one drawn
        // here: the switcher opens under a finger, and a disk search or
        // a draw per card is a hitch before the first frame. A
        // built-in's is the one it was noted with. None to hand
        // leaves the tile the name stands beside.
        let icon: UIImage?
        switch entry.kind {
        case .guest(let app, _):
            icon = MultitaskDockManager.shared.cachedIconImage(forAppUUID: app.appUUID, appName: app.appName)
                ?? app.appInfo?.cachedHomeScreenIconIsDarkIcon(LCAppearance.isDarkIcon)
        case .builtIn(let builtIn):
            icon = builtIn.icon
        }
        iconView.image = icon
        iconView.backgroundColor = icon == nil ? UIColor.white.withAlphaComponent(0.22) : .clear
        iconView.contentMode = .scaleAspectFill
        iconView.layer.cornerRadius = 8
        iconView.layer.cornerCurve = .continuous
        iconView.clipsToBounds = true

        nameLabel.text = title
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
        // is this card's own — no `lent`, nothing to give back. A
        // built-in's picture is its own the same way, the image it
        // was noted with at that image's own size, so the layout
        // below stands it whole inside the card by transform like
        // any guest's; no picture noted leaves the standing icon.
        var own: UIView? = entry.injectedPicture
        var borrowed: UIView? = nil
        switch entry.kind {
        case .guest(_, let decorated):
            if own == nil { borrowed = decorated.lc_switcherSnapshotView() }
        case .builtIn(let builtIn):
            if own == nil, let image = builtIn.picture,
               image.size.width > 0, image.size.height > 0 {
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleToFill
                imageView.clipsToBounds = true
                own = imageView
            }
        }
        if let picture = own ?? borrowed {
            if own == nil {
                lent = (picture.layer.transform, picture.layer.position, picture.bounds,
                        picture.layer.anchorPoint, picture.layer.opacity, picture.isHidden,
                        picture.autoresizingMask, picture.isUserInteractionEnabled,
                       picture.layer.shadowOpacity, picture.layer.borderWidth)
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
            // No rim of the picture's own either: a genie flyer
            // lent to a card carries the window's shadow on its
            // layer, and a border would stand the same way. The
            // card's clip already cut most of it; none of it is
            // the card's to show, and a lent picture gets both
            // back exactly as lent (`releasePicture`).
            picture.layer.shadowOpacity = 0
            picture.layer.borderWidth = 0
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
        picture.layer.shadowOpacity = lent.shadowOpacity
        picture.layer.borderWidth = lent.borderWidth
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let icon = Self.headerHeight - 1
        iconView.frame = CGRect(x: 21, y: (Self.headerHeight - icon) / 2, width: icon, height: icon)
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
        // Exactly the picture's shape and corners, its path
        // restated with them: a shadow of any other shape is a
        // rim standing out from the card, and a path left at an
        // old size is one that stops matching it.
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
            // A picture of the card's own shape, rounding apart,
            // fills it whole: the smaller share left a hair of
            // the dark ground showing at one edge, a rim that
            // scaled with the entrance. A small or split window,
            // plainly another shape, still stands whole inside.
            let across = picture.width / view.bounds.width
            let down = picture.height / view.bounds.height
            let scale = abs(across - down) / max(across, down) < 0.03
                ? max(across, down) : min(across, down)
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

    @objc func tapped() {
        onTap?(self)
    }

    /// Up with the finger, down only against a rubber band, as iOS's
    /// cards move; let go far enough up, or flicked, and the app closes,
    /// let go anywhere else and the card springs back to its place.
    @objc func swiped(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            // The finger wins whole, as the stack pan's does: an
            // entrance or snap still running would keep the
            // presentation headed where it was going while the
            // finger writes the model, and the card would not
            // move under the hand until that spring landed —
            // the dead beat again, one layer down. The model is
            // the settled stack place, so a card grabbed early
            // in its entrance steps there first; by the time a
            // hand can reach it the spring is most of the way.
            layer.removeAllAnimations()
            applyCardTransform()
        case .changed:
            swipeY = translation.y < 0 ? translation.y : min(translation.y * 0.28, 56)
            applyCardTransform()
            // Whole the whole way up: a card being killed does
            // not fade as it goes, it simply leaves.
            alpha = 1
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

    func settle() {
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
