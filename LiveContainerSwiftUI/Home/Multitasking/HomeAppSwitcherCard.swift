//
//  HomeAppSwitcherCard.swift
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
//  What a card shows is a still picture by default, as iOS's
//  own switcher shows snapshots, and there is one standing
//  picture per window, the window's own
//  (DecoratedAppSceneViewController lc_takeSwitcherPicture):
//  a hidden guest's card -- from the desktop door and the
//  app-edge door alike, where no picture was handed in --
//  reads a copy of that one still, a bitmap the guest
//  captured of its own window at the leaving decision
//  (a host snapshot lent whole where the guest cannot
//  capture itself, never copied -- copying a remote
//  snapshot is the black trip). The still lands behind
//  the entrance and swaps into a standing card in place.
//  A guest still on stage in a small or split window is
//  pictured fresh, directly from its scene view, and that
//  snapshot stands in this card only: taken and used in
//  the same breath, stored nowhere, so no second card-side
//  copy can go stale, keep a wrong shape, or stand black
//  over the standing still it was never invalidated
//  against. That second storage was the desktop door's
//  black card where the app-edge door, handed its picture
//  whole, showed the interface.
//  Settings > Appearance can
//  instead ask for a live picture: a private _UIPortalView
//  mirroring the guest's hosting view into the card, scaled
//  by transform alone so the app itself is never resized.
//  Where the private class is missing or the mirror cannot
//  be stood, that card falls back to its still whole.
//  Built-in pages and a terminated guest's kept card have
//  no live guest to mirror and always stand their still.
//  Where memory has no picture -- shed, or never captured
//  -- the card stands its plain ground, and no icon stands
//  in the card's middle where no still exists. Pictures
//  live in memory only and die with the container, as the
//  cards themselves do.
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

/// A finger's release velocity as a spring's
/// `initialSpringVelocity`, in UIKit's own units: the whole
/// animation distance travelled per second, so the throw's
/// points-per-second over the signed distance still to travel.
/// A throw headed away from the target reads negative and is
/// fed as zero -- the spring starts from rest rather than
/// first running the wrong way -- and a hard flick over a
/// short remainder is clamped at twice the distance per
/// second, past which the spring only overshoots further
/// instead of leaving any faster. Under a point of travel
/// there is nothing to carry the velocity into.
func springVelocity(throw velocity: CGFloat, over distance: CGFloat) -> CGFloat {
    guard abs(distance) >= 1 else { return 0 }
    return min(max(velocity / distance, 0), 2)
}

/// One running window as a card: its icon and name over its picture, the
/// picture rounded as iOS rounds it, its shadow constant round it.
final class HomeAppSwitcherCard: UIView, UIGestureRecognizerDelegate {
    static let headerHeight: CGFloat = 30
    static let headerGap: CGFloat = 10

    /// What a guest card's face shows, from Settings >
    /// Appearance: "still", the standing picture it has
    /// always shown, or "live", a portal mirroring the
    /// guest's hosting view. Still until changed; read
    /// when a card's face is stood, so changing it takes
    /// effect the next time the cards open.
    static let pictureStyleKey = "LCCardPicture"
    static var wantsLivePicture: Bool {
        UserDefaults.standard.string(forKey: pictureStyleKey) == "live"
    }

    /// A live mirror of `source` -- the guest's hosting
    /// view -- through the private _UIPortalView, or nil
    /// where the class is missing or the mirror cannot be
    /// verified standing, and the caller falls back to the
    /// still whole. The portal stands at the source's own
    /// bounds and the card scales it by transform, exactly
    /// as it scales a still, so the guest is never resized
    /// for its card. It must not follow the source's
    /// position, transform or alpha (the card's layout owns
    /// where the face stands, and a minimized guest's
    /// hidden window must not blank its card), must not
    /// hide the source (the window is the app's own, to
    /// show and hide as it already does), and takes no
    /// touches (the card's gestures are the face's).
    static func makeLivePicture(source: UIView) -> UIView? {
        guard source.bounds.width >= 8, source.bounds.height >= 8 else {
            LCNavLog("[LCNav] switcher card portal refused: source %.0fx%.0f",
                     source.bounds.width, source.bounds.height)
            return nil
        }
        guard let portalClass = NSClassFromString("_UIPortalView") as? NSObject.Type else {
            LCNavLog("[LCNav] switcher card portal refused: no _UIPortalView")
            return nil
        }
        let portal: UIView?
        if portalClass.instancesRespond(to: NSSelectorFromString("initWithSourceView:")),
           let allocated = portalClass.perform(NSSelectorFromString("alloc"))?
               .takeUnretainedValue() as? NSObject {
            // Retained, not unretained: alloc/init hands over
            // its one ownership, and this reference is the
            // one that will give it back when the card drops
            // its picture -- unretained would leak a portal
            // (and the guest view it holds) per card raised.
            portal = allocated
                .perform(NSSelectorFromString("initWithSourceView:"), with: source)?
                .takeRetainedValue() as? UIView
        } else if let made = (portalClass as? UIView.Type)?.init(),
                  made.responds(to: NSSelectorFromString("setSourceView:")) {
            made.setValue(source, forKey: "sourceView")
            portal = made
        } else {
            portal = nil
        }
        // Asked before read: KVC on a key the class does not
        // carry raises instead of answering nil.
        guard let portal,
              portal.responds(to: NSSelectorFromString("sourceView")),
              portal.value(forKey: "sourceView") as? UIView === source else {
            LCNavLog("[LCNav] switcher card portal refused: mirror did not stand")
            return nil
        }
        for key in ["hidesSourceView", "matchesPosition", "matchesTransform",
                    "matchesAlpha", "allowsHitTesting"] {
            let setter = NSSelectorFromString("set\(key.prefix(1).uppercased())\(key.dropFirst()):")
            if portal.responds(to: setter) {
                portal.setValue(false, forKey: key)
            }
        }
        portal.frame = CGRect(origin: .zero, size: source.bounds.size)
        portal.isUserInteractionEnabled = false
        return portal
    }

    /// A fresh picture of a guest on stage, #97's capture
    /// whole: the scene view alone, snapshotted directly
    /// while it stands in its window drawing, and the
    /// snapshot view itself returned -- never a bitmap
    /// extracted or re-rendered from a standing snapshot,
    /// which is the trip a remote scene's picture came
    /// back black from. Nil where the scene cannot be
    /// pictured this instant: off-window, or any ancestor
    /// hidden or faded out (a minimized shell, a
    /// quarantined cover) -- a snapshot of a hidden remote
    /// scene can come back blank, so the standing still
    /// answers instead, whole. A maximized guest is never
    /// pictured fresh here either: its card reads the
    /// standing still (or the picture handed in at the
    /// app edge), so both doors show the one picture.
    static func freshScenePicture(
        _ decorated: DecoratedAppSceneViewController
    ) -> UIView? {
        guard !decorated.isMaximized,
              let scene = decorated.appSceneVC?.view,
              scene.window != nil,
              scene.bounds.width >= 8, scene.bounds.height >= 8
        else { return nil }
        var ancestor: UIView? = scene
        while let view = ancestor {
            if view.isHidden || view.alpha < 0.1 { return nil }
            ancestor = view.superview
        }
        guard let snapshot = scene.snapshotView(afterScreenUpdates: false),
              snapshot.bounds.width >= 8, snapshot.bounds.height >= 8
        else { return nil }
        snapshot.autoresizingMask = []
        return snapshot
    }

    /// The display's corner radius as iOS gives it, read
    /// once the way `HomeMetrics` reads it for the dock, or
    /// nil where it doesn't.
    private static let displayCornerRadius: CGFloat? = {
        let screen = UIScreen.main
        let key = "_displayCornerRadius"
        guard screen.responds(to: NSSelectorFromString(key)) else {
            return nil
        }
        return (screen.value(forKey: key) as? NSNumber).map { CGFloat($0.doubleValue) }
    }()

    /// A card picture's corner radius, concentric with the
    /// screen: the display radius scaled by the picture's
    /// share of the screen's short side, so the card is the
    /// screen shrunk whole, corners and all. Where iOS
    /// won't say, the old measured proportion stands (42 on
    /// a 281-point card). Clamped to what a card that size
    /// can carry either way. The grown picture reads this
    /// same number, so card and growth never round apart.
    static func cardCornerRadius(pictureWidth: CGFloat) -> CGFloat {
        let screen = UIScreen.main.bounds.size
        let shortSide = min(screen.width, screen.height)
        let radius: CGFloat
        if let displayCornerRadius, displayCornerRadius > 0, shortSide > 0 {
            radius = displayCornerRadius * pictureWidth / shortSide
        } else {
            radius = pictureWidth * (42 / 281)
        }
        return min(max(radius, 16), 48)
    }

    /// A guest card's app and window, both nil on a built-in's;
    /// a built-in card's id, nil on a guest's. Exactly one side
    /// stands, set once from the entry's kind.
    let app: DockAppModel?
    let decorated: DecoratedAppSceneViewController?
    let builtInID: String?
    /// A cap-terminated guest's container, nil on a running
    /// guest's or a built-in's card: no window stands behind
    /// it, only the record in HomeAppSwitcher.terminatedGuests.
    let terminatedUUID: String?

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
        } else if let terminatedUUID {
            // Already terminated by the cap: swiping the card
            // up is saying the kept place is done, record and
            // picture with it.
            HomeAppSwitcher.forgetTerminatedGuest(uuid: terminatedUUID)
        }
    }
    var onTap: ((HomeAppSwitcherCard) -> Void)?
    /// Swiped up past closing, with the finger's release
    /// velocity (points per second, up negative) so the
    /// flight off screen starts at the throw's own speed.
    var onSwipeAway: ((HomeAppSwitcherCard, CGFloat) -> Void)?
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
    /// The size the card's chrome was last laid out at:
    /// a layout at the same size (a picture landing, a
    /// window resizing under the stack) re-wrote every
    /// frame and rebuilt the shadow path for numbers
    /// that cannot have moved.
    var laidOutSize: CGSize = .zero

    func applyCardTransform() {
        // The same transform restated is no write: `layoutStack`
        // re-stands every card on layout passes and entrance frames
        // where most cards have not moved, and a transform write is a
        // layer commit each.
        let stood = CGAffineTransform(scaleX: stackScale, y: stackScale)
            .concatenating(CGAffineTransform(translationX: stackOffsetX + exitOffsetX, y: swipeY))
        if transform != stood {
            transform = stood
        }
    }

    /// The title alone: only the centred card's shows (the stack
    /// says how much), and the entrance fades the front card's in
    /// as it shrinks off the full screen, where a title at that
    /// scale would stand huge over the picture.
    func setHeaderAlpha(_ alpha: CGFloat, icon: CGFloat) {
        if iconView.alpha != icon { iconView.alpha = icon }
        if nameLabel.alpha != alpha { nameLabel.alpha = alpha }
    }

    /// The picture dimmed by the stack, the further behind
    /// the darker, as iOS dims its back cards: a black share
    /// over the picture alone, never the picture's own alpha
    /// (a translucent card lets the blurred ground through
    /// and reads washed out, not dimmed) and never the
    /// shadow's, which stands constant as it always has --
    /// stood whole in the entrance's first frame, never
    /// withheld, never faded in inside a spring or after
    /// landing, its opacity and radius never animated on
    /// their own. Those fades were the ring spreading round
    /// the app (a gaussian's visible edge walks outward as
    /// its opacity rises); a constant shadow only ever
    /// travels and scales with the card's own transform, as
    /// iOS's does, and at the takeover it continues the soft
    /// halo the system already had round the held screen
    /// instead of that halo vanishing in one frame. The dim
    /// is stood at its settled share before the card travels
    /// and a drag moves it only with the card itself; the
    /// header is untouched, the icon's own fade the stack's
    /// number exactly, never multiplied by this one. The
    /// bright edge rides over the dim, softened by it, so a
    /// back card keeps its rim without glowing through.
    func setBodyDim(_ dim: CGFloat) {
        let clamped = min(max(dim, 0), 0.6)
        guard clamped != bodyDim else { return }
        bodyDim = clamped
        dimView.alpha = bodyDim
        edgeView.alpha = 1 - bodyDim * 0.6
    }

    /// How dark the stack has this card, so a picture grown
    /// from a card behind starts exactly as dark as the card
    /// stood and brightens on the growth's own clock instead
    /// of stepping up to whole at the tap.
    private(set) var bodyDim: CGFloat = 0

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
    /// the picture itself: the card's own is dropped at the
    /// teardown, and the grown still must survive that drop
    /// dissolving over the live app. Where the picture
    /// carries a bitmap -- an image view's image, a raw
    /// snapshot's layer contents -- the copy is a fresh image
    /// view over that same shared bitmap, no redraw and no
    /// second full-screen image: a snapshot of the picture
    /// re-rendered it at the tap, softened it, and paid a
    /// server round trip in the growth's first frame. Only a
    /// picture with no bitmap to share (a composed view)
    /// snapshots, as before.
    func growthPictureCopy(screenSize: CGSize) -> UIView? {
        // A host-lent snapshot is never copied, growth
        // included: extracting its bitmap is the black
        // trip, so that card opens by the ordinary door.
        guard pictureSource != "standing-lent",
              let picture, picture.bounds.width >= 8, picture.bounds.height >= 8,
              screenSize.width > 0, screenSize.height > 0 else { return nil }
        let pictureAspect = picture.bounds.width / picture.bounds.height
        let screenAspect = screenSize.width / screenSize.height
        guard abs(pictureAspect - screenAspect) / screenAspect < 0.10
        else { return nil }
        let copy: UIView
        if let liveSourceView {
            // A live face grows live: a second portal of the
            // same guest, never a snapshot of the first. If
            // the mirror cannot be stood again there is no
            // growth to show and the ordinary door opens.
            guard let portal = Self.makeLivePicture(source: liveSourceView)
            else { return nil }
            copy = portal
        } else if picture.subviews.isEmpty,
           let bitmap = Self.sharedBitmap(of: picture) {
            let imageView = UIImageView(frame: picture.bounds)
            imageView.image = bitmap
            imageView.contentMode = .scaleToFill
            imageView.backgroundColor = picture.backgroundColor
            imageView.isOpaque = picture.isOpaque
            copy = imageView
        } else if let snapshot = picture.snapshotView(afterScreenUpdates: false) {
            copy = snapshot
        } else {
            return nil
        }
        // Whatever scale the card held it at is the card's, not
        // the copy's: it stands at the full screen inside the
        // growing overlay, which carries the one transform.
        Self.normalizePicture(copy)
        copy.isUserInteractionEnabled = false
        return copy
    }

    /// The picture's own bitmap, shared not copied: an image
    /// view's image whole, or a raw snapshot's layer contents
    /// wrapped at the scale its pixels stand at over the
    /// bounds. Nil where neither shape answers.
    private static func sharedBitmap(of picture: UIView) -> UIImage? {
        if let imageView = picture as? UIImageView,
           let image = imageView.image {
            return image
        }
        guard let contents = picture.layer.contents,
              CFGetTypeID(contents as CFTypeRef) == CGImage.typeID
        else { return nil }
        let cgImage = contents as! CGImage
        let boundsWidth = picture.bounds.width
        var scale = boundsWidth > 0
            ? CGFloat(cgImage.width) / boundsWidth : 1
        if !(scale > 0) || !scale.isFinite { scale = 1 }
        return UIImage(cgImage: cgImage, scale: scale,
                       orientation: .up)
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
    /// The black share that dims a back card, over the
    /// picture and under its bright edge.
    let dimView = UIView()
    /// The card's thin bright rim, iOS's glass edge on the
    /// picture's own corners.
    let edgeView = UIView()
    /// The card's own still, however it arrived -- handed in,
    /// taken from the window, or a built-in's noted image.
    /// Owned whole
    /// and dropped whole
    /// (`dropPicture`); nothing is ever given back, so no
    /// geometry is kept to restore.
    var picture: UIView?
    /// The guest hosting view the standing picture mirrors,
    /// where the picture is a live portal; nil on a still.
    /// Weak: the window owns its guest view, and this card
    /// already holds the window. Kept so a tapped card can
    /// grow a second portal of the same guest instead of
    /// snapshotting the first, which a portal does not
    /// promise to render into.
    private weak var liveSourceView: UIView?
    /// Where the standing picture came from, for the one
    /// log line that names it: portal, fresh, injected,
    /// standing-copy, standing-lent (a host snapshot lent
    /// whole, never copied), guest-still (swapped in when
    /// the leaving's bitmap landed), noted, or none where no
    /// picture stands at
    /// all -- the card
    /// face is its plain dark ground then, never the app
    /// icon large in the middle (the header carries the
    /// icon, as iOS's cards do).
    private var pictureSource = "none"
    /// The guest-still generation the standing picture
    /// answers, so a still landing behind the entrance
    /// swaps exactly the cards a leaving behind.
    private var pictureGeneration: UInt64 = 0
    /// The picture was dropped at the teardown: a still
    /// landing behind the exit swaps nothing back in.
    private var pictureDropped = false
    /// The entry this card was raised from, kept so the face
    /// (icon and picture, below) can be stood when the stack
    /// brings the card near the centre instead of for every
    /// card at the raising: behind the settled card only the
    /// first two strips and their icons show at all, so a
    /// card further back than that was paying its icon lookup
    /// and its picture copy -- a snapshot or a full-screen
    /// render where the standing picture carries no bitmap
    /// to share -- for a face nobody could see, in the
    /// entrance's first breath. The shell (frame, shadow,
    /// name, gestures) is every card's from the start, so
    /// the stack's mathematics never asks which cards have
    /// faces yet.
    private var entry: HomeAppSwitcherViewController.Entry
    private var faceMaterialized = false

    init(_ entry: HomeAppSwitcherViewController.Entry) {
        self.entry = entry
        let title: String
        switch entry.kind {
        case .guest(let app, let decorated):
            self.app = app
            self.decorated = decorated
            builtInID = nil
            terminatedUUID = nil
            title = app.appName
        case .builtIn(let builtIn):
            app = nil
            decorated = nil
            builtInID = builtIn.id
            terminatedUUID = nil
            title = builtIn.title
        case .terminated(let guest):
            app = nil
            decorated = nil
            builtInID = nil
            terminatedUUID = guest.uuid
            title = guest.title
        }
        super.init(frame: .zero)
        isAccessibilityElement = true
        accessibilityLabel = title
        accessibilityTraits = .button

        // The icon itself is the face's, stood in
        // `materializeFace`; the tile it stands in is the
        // shell's, shaped here and clear until then, so a
        // card still waiting for its face shows no tile
        // nobody has earned yet.
        iconView.backgroundColor = .clear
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

        dimView.backgroundColor = .black
        dimView.alpha = 0
        dimView.isUserInteractionEnabled = false
        edgeView.backgroundColor = .clear
        edgeView.layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
        edgeView.layer.borderWidth = 1 / max(UIScreen.main.scale, 1)
        edgeView.layer.cornerCurve = .continuous
        edgeView.isUserInteractionEnabled = false

        for subview in [shadowView, pictureView, iconView, nameLabel] {
            subview.isUserInteractionEnabled = false
            addSubview(subview)
        }
        // Over the picture whole, dim under edge, whichever
        // picture the face stands under them. The picture
        // stands as captured -- the app's own blur cover
        // included -- with nothing blurred or covered over
        // it here.
        pictureView.addSubview(dimView)
        pictureView.addSubview(edgeView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        swipeGesture.addTarget(self, action: #selector(swiped(_:)))
        swipeGesture.delegate = self
        addGestureRecognizer(swipeGesture)
    }

    /// The face stood whole -- icon and picture -- the
    /// first time the stack brings this card near the
    /// centre (the controller asks, on the drag's own
    /// clock, never inside an animation block: a picture
    /// added there would have its layout animated in).
    /// Once only: a face dropped at the teardown or a
    /// swipe-away is never stood again on this card.
    func materializeFace() {
        guard !faceMaterialized else { return }
        faceMaterialized = true

        // The icon already drawn for the Home Screen, never
        // one drawn here: the switcher opens under a finger,
        // and a disk search or a draw per card is a hitch
        // before the first frame. A guest's own app info
        // answers first -- it is this app, by identity, so
        // scanning every installed app for its container
        // only to land on the same info was the whole cost
        // -- and the scan stands only where the window was
        // registered with no info to hand. A built-in's is
        // the one it was noted with; a terminated guest's
        // the one its record kept. None to hand leaves the
        // tile the name stands beside.
        let icon: UIImage?
        switch entry.kind {
        case .guest(let app, _):
            if let appInfo = app.appInfo {
                let isDark = LCAppearance.isDarkIcon
                icon = appInfo.cachedHomeScreenIconIsDarkIcon(isDark)
                    ?? appInfo.cachedHomeScreenIconIsDarkIcon(!isDark)
            } else {
                icon = MultitaskDockManager.shared.cachedIconImage(forAppUUID: app.appUUID, appName: app.appName)
            }
        case .builtIn(let builtIn):
            icon = builtIn.icon
        case .terminated(let guest):
            icon = guest.icon
                ?? MultitaskDockManager.shared.cachedIconImage(forAppUUID: guest.uuid, appName: guest.title)
        }
        iconView.image = icon
        iconView.backgroundColor = icon == nil ? UIColor.white.withAlphaComponent(0.22) : .clear

        // The handed-in picture first, whole: it is a copy
        // of the cover's own, the very picture the hand was
        // holding at the pause, and nothing re-pictures over
        // it -- no fresh capture of a scene hidden under
        // that cover (the trip that came back black), no
        // portal mirror of a guest the cover still owns.
        // Only where none was handed in does the card go
        // looking: live first where Settings asks for it, a
        // portal mirroring the guest's hosting view, and
        // where the mirror cannot be stood the still below
        // stands exactly as it always has. Built-in and
        // terminated cards never reach the portal: no live
        // guest stands behind them.
        //
        // Otherwise fresh first: a guest on stage in a
        // small or split window is pictured directly from
        // its scene view and the snapshot itself stands in
        // this card, stored nowhere. Hidden or maximized,
        // the guest is not pictured again: a copy of the
        // window's one standing still answers, the same
        // picture both doors read.
        // A built-in's is the image it was noted with, at
        // that image's own size, so the layout below stands
        // it whole inside the card by transform like any
        // guest's; no picture noted leaves the card's plain
        // dark ground.
        var picture: UIView? = entry.injectedPicture
        if picture != nil {
            pictureSource = "injected"
            pictureGeneration = entry.injectedGeneration
        }
        // The still this leaving asked for may already have
        // landed behind the entrance, before this face
        // materialised: the handed-in copy is then a leaving
        // behind, and the standing still answers instead.
        if picture != nil, let decorated,
           decorated.lc_guestStillGeneration != 0,
           decorated.lc_guestStillGeneration != pictureGeneration,
           let standing = decorated.lc_takeSwitcherPicture() {
            picture = standing
            pictureSource = "standing-copy"
            pictureGeneration = decorated.lc_guestStillGeneration
        }
        switch entry.kind {
        case .guest(_, let decorated) where picture == nil:
            if Self.wantsLivePicture,
               let sceneVC = decorated.appSceneVC,
               let source = sceneVC.contentView,
               let portal = Self.makeLivePicture(source: source) {
                picture = portal
                liveSourceView = source
                pictureSource = "portal"
            } else if let fresh = Self.freshScenePicture(decorated) {
                picture = fresh
                pictureSource = "fresh"
            } else {
                picture = decorated.lc_takeSwitcherPicture()
                if picture != nil {
                    pictureSource = decorated.lc_switcherPictureIsHostLent
                        ? "standing-lent" : "standing-copy"
                    pictureGeneration = decorated.lc_guestStillGeneration
                }
            }
        case .terminated(let guest):
            // The record's still, lent to this card: teardown
            // unparents it and the record keeps its hold, so
            // the next raise stands the same picture again --
            // as a running guest's card holds a copy of the
            // standing still its window keeps.
            if picture == nil { picture = guest.picture }
        case .builtIn(let builtIn):
            if picture == nil, let image = builtIn.picture,
               image.size.width > 0, image.size.height > 0 {
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleToFill
                imageView.clipsToBounds = true
                picture = imageView
            }
        default:
            // A guest with a handed-in picture: it stands
            // as handed in, nothing looked for over it.
            break
        }
        if let picture {
            // A terminated guest's lent still or a built-in's
            // noted image: memory's picture.
            if pictureSource == "none" { pictureSource = "noted" }
            Self.normalizePicture(picture)
            // No rim of the picture's own either: a genie flyer
            // taken for a card carries the window's shadow on its
            // layer, and a border would stand the same way. The
            // card's clip already cut most of it; none of it is
            // the card's to show, and nothing restores either --
            // the picture is the card's to drop, not to return.
            picture.layer.shadowOpacity = 0
            picture.layer.borderWidth = 0
            picture.autoresizingMask = []
            picture.isUserInteractionEnabled = false
            pictureView.insertSubview(picture, at: 0)
            self.picture = picture
        }

        LCNavLog("[LCNav] switcher card picture: source=%@ id=%@ dataUUID=%@",
                 pictureSource,
                 builtInID ?? app?.appUUID ?? terminatedUUID ?? "-",
                 decorated?.dataUUID ?? "-")
        // The picture stands by transform in the layout, and
        // adding it flags only its superview: ask for this
        // card's own layout in this same breath, or the
        // picture renders one frame at full size in the
        // card's corner.
        if bounds.width > 0 {
            setNeedsLayout()
            layoutIfNeeded()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Whole and showing, whatever trip left it as it
    /// stands: the genie's picture lands in its icon at
    /// no opacity under a perspective transform, the
    /// zoom's under its cover's size. Only the transform
    /// is ever the card's to change, never the bounds --
    /// the layout stands it whole by transform alone. A
    /// reused picture carrying another trip's transform,
    /// anchor or bounds origin stood shrunk into the
    /// card's top-left corner on device. The one writer
    /// of a card picture's alpha and hidden state, at
    /// its standing and at its dropping alike.
    static func normalizePicture(_ picture: UIView) {
        picture.layer.removeAllAnimations()
        picture.transform = .identity
        picture.layer.transform = CATransform3DIdentity
        picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        picture.bounds.origin = .zero
        picture.alpha = 1
        picture.isHidden = false
    }

    /// The picture dropped whole, in no hierarchy, and
    /// stored nowhere: a fresh picture was this card's
    /// alone, and a hidden guest's next card reads the
    /// window's standing still afresh. A terminated
    /// guest's is the record's, lent to this card and kept
    /// for the next raise, so its geometry is handed back
    /// normalised -- the layout's scale transform and
    /// centre are this card's, and left standing they
    /// shrank the next card's picture into its top-left
    /// corner.
    func dropPicture() {
        if let picture {
            Self.normalizePicture(picture)
            picture.removeFromSuperview()
        }
        picture = nil
        liveSourceView = nil
        pictureSource = "none"
        pictureGeneration = 0
        pictureDropped = true
    }

    /// The guest still this leaving asked for, landed
    /// behind the entrance: swapped in place over the
    /// previous leaving's copy, normalised and laid out
    /// in this same breath so no frame stands it at full
    /// size in the card's corner. A face not yet
    /// materialised keeps it as its handed-in picture for
    /// when the stack brings it near. A fresh or live
    /// picture of a window still on stage is never swapped
    /// over -- that window's card is its live self, and
    /// the still waits for the hidden card it becomes.
    /// False where this card already answers the
    /// generation, or no bitmap stands to swap in.
    func swapGuestStill(generation: UInt64) -> Bool {
        guard let decorated,
              !pictureDropped,
              generation != 0,
              generation != pictureGeneration,
              pictureSource != "fresh",
              pictureSource != "portal",
              let copy = decorated.lc_takeSwitcherPicture(),
              copy.bounds.width >= 8, copy.bounds.height >= 8
        else { return false }
        pictureGeneration = generation
        guard faceMaterialized else {
            entry.injectedPicture = copy
            entry.injectedGeneration = generation
            return true
        }
        if let picture {
            Self.normalizePicture(picture)
            picture.removeFromSuperview()
        }
        Self.normalizePicture(copy)
        copy.layer.shadowOpacity = 0
        copy.layer.borderWidth = 0
        copy.autoresizingMask = []
        copy.isUserInteractionEnabled = false
        pictureView.insertSubview(copy, at: 0)
        picture = copy
        pictureSource = "guest-still"
        if bounds.width > 0 {
            setNeedsLayout()
            layoutIfNeeded()
        }
        return true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Same size as the last layout: the chrome's
        // frames, radii and shadow path stand as laid
        // out; only a picture that landed since needs
        // placing, below.
        let sizeChanged = bounds.size != laidOutSize
        if sizeChanged { laidOutSize = bounds.size }
        let icon = Self.headerHeight - 1
        if sizeChanged {
            iconView.frame = CGRect(x: 21, y: (Self.headerHeight - icon) / 2, width: icon, height: icon)
            nameLabel.frame = CGRect(x: iconView.frame.maxX + 9, y: 0,
                                     width: max(bounds.width - iconView.frame.maxX - 11, 0),
                                     height: Self.headerHeight)
        }
        let picture = CGRect(x: 0, y: Self.headerHeight + Self.headerGap, width: bounds.width,
                             height: max(bounds.height - Self.headerHeight - Self.headerGap, 0))
        // iOS's card corners, concentric with the screen's:
        // the display's own corner radius scaled by the
        // card's share of the screen, so a 0.70 card on a
        // 55-point-corner phone rounds at 38.5 continuous,
        // never past what a card that size can carry.
        let radius = Self.cardCornerRadius(pictureWidth: picture.width)
        // Exactly the picture's shape and corners, its path
        // restated with them: a shadow of any other shape is a
        // rim standing out from the card, and a path left at an
        // old size is one that stops matching it.
        if sizeChanged {
            shadowView.frame = picture
            shadowView.layer.cornerRadius = radius
            shadowView.layer.cornerCurve = .continuous
            shadowView.layer.shadowPath = UIBezierPath(roundedRect: shadowView.bounds,
                                                       cornerRadius: radius).cgPath
            pictureView.frame = picture
            pictureView.layer.cornerRadius = radius
            pictureView.layer.cornerCurve = .continuous
            dimView.frame = pictureView.bounds
            edgeView.frame = pictureView.bounds
            edgeView.layer.cornerRadius = radius
        }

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
            let stood = CGAffineTransform(scaleX: scale, y: scale)
            if view.transform != stood {
                view.transform = stood
            }
            let center = CGPoint(x: picture.width / 2, y: picture.height / 2)
            if view.center != center {
                view.center = center
            }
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
                onSwipeAway?(self, velocity)
            } else {
                settle(velocity: velocity)
            }
        case .cancelled, .failed:
            settle(velocity: 0)
        default:
            break
        }
    }

    func settle(velocity: CGFloat) {
        // The spring starts at the speed the card itself was
        // moving: whole above its place, the rubber band's
        // share below it, where the finger outran the card.
        let throwVelocity = springVelocity(
            throw: swipeY > 0 ? velocity * 0.28 : velocity, over: -swipeY)
        swipeY = 0
        if UIAccessibility.isReduceMotionEnabled {
            applyCardTransform()
            alpha = 1
            return
        }
        UIView.animate(withDuration: 0.38, delay: 0, usingSpringWithDamping: 0.82,
                       initialSpringVelocity: throwVelocity,
                       options: [.allowUserInteraction, .beginFromCurrentState]) {
            self.applyCardTransform()
            self.alpha = 1
        }
    }
}
