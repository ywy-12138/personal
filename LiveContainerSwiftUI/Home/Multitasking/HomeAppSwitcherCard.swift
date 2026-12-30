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
//  -- memory's can be a black decoder frame, a masked
//  recapture on disk the frame that must stand -- or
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
import notify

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
        // Closing for good: no disk still may land in this
        // card after this, whatever load is still out.
        stillLoadGeneration += 1
        if let decorated {
            decorated.closeWindow()
            // Swiped away is closed for good, so the still
            // persisted for its card goes with it -- after
            // the close, whose own synchronous work may
            // capture (and persist) one last time. The cap
            // never comes through here: it records its
            // tombstone and closes the window itself, and
            // that still is the tombstone card's to keep.
            if let uuid = app?.appUUID ?? decorated.dataUUID, !uuid.isEmpty {
                LCSwitcherStillStore.lc_deleteStill(forDataUUID: uuid)
            }
        } else if let builtInID {
            HomeAppSwitcher.forgetBuiltIn(id: builtInID)
        } else if let terminatedUUID {
            // Already terminated by the cap: swiping the card
            // up is saying the kept place is done, record and
            // picture with it, the persisted still included.
            // The deletion is here and not in
            // `forgetTerminatedGuest`: that is also the
            // relaunch/reopen door, where the still must
            // stand until the next capture overwrites it.
            HomeAppSwitcher.forgetTerminatedGuest(uuid: terminatedUUID)
            LCSwitcherStillStore.lc_deleteStill(forDataUUID: terminatedUUID)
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
        bodyDim = min(max(dim, 0), 0.6)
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
        guard let picture, picture.bounds.width >= 8, picture.bounds.height >= 8,
              screenSize.width > 0, screenSize.height > 0 else { return nil }
        let pictureAspect = picture.bounds.width / picture.bounds.height
        let screenAspect = screenSize.width / screenSize.height
        guard abs(pictureAspect - screenAspect) / screenAspect < 0.10
        else { return nil }
        let copy: UIView
        if picture.subviews.isEmpty,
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
        copy.layer.removeAllAnimations()
        copy.transform = .identity
        copy.layer.transform = CATransform3DIdentity
        copy.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        copy.bounds.origin = .zero
        copy.alpha = 1
        copy.isHidden = false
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
    /// The privacy blur, over the picture whole while the
    /// guest stands masked (its own cover on resigning):
    /// the host recaptures or blurs its stills on that word,
    /// and this stands over whatever picture this card
    /// already holds -- clear copy included -- for as long
    /// as the mask does, so no card ever shows the
    /// interface the mask was stood to cover.
    let privacyBlurView = UIVisualEffectView(
        effect: UIBlurEffect(style: .systemMaterial))
    /// The card's thin bright rim, iOS's glass edge on the
    /// picture's own corners.
    let edgeView = UIView()
    /// The card's own still, however it arrived -- handed in,
    /// taken from the window, a built-in's noted image, or
    /// the persisted still loaded off disk. Owned whole
    /// and dropped whole
    /// (`dropPicture`); nothing is ever given back, so no
    /// geometry is kept to restore.
    var picture: UIView?
    /// Which disk-still load may still land in this card.
    /// Bumped by `dropPicture` and `closeCard`, so a load
    /// that finishes after the teardown (or after the card
    /// was swiped away) finds its generation gone and
    /// installs nothing into a dead card.
    private var stillLoadGeneration = 0
    /// Where the standing picture came from, for the one
    /// log line that names it: injected, fresh/clone, disk,
    /// or none where no picture stands at all -- the card
    /// face is its plain dark ground then, never the app
    /// icon large in the middle (the header carries the
    /// icon, as iOS's cards do).
    private var pictureSource = "none"
    /// When the standing picture was captured, epoch
    /// seconds, or 0 where nobody said (a terminated
    /// guest's lent still, a built-in's noted image). The
    /// disk still replaces a standing picture only where
    /// its file is newer than this -- a memory picture can
    /// be the decoder's black frame while a later capture
    /// on disk is the real interface, and the old order
    /// (disk only where memory had nothing) let that black
    /// frame stand.
    private var pictureCaptureTime: TimeInterval = 0
    /// The mtime of the disk still already installed, so
    /// a later ask cannot reinstall the same
    /// file over itself.
    private var diskStillMTime: TimeInterval = 0
    /// One disk load out at a time per card.
    private var diskLoadInFlight = false
    /// The guest's privacy-masked Darwin notification
    /// token, registered once in init for a running
    /// guest's card and cancelled in deinit: the guest
    /// posts when it covers itself on resigning, and the
    /// handler stands this card's blur in that breath and
    /// asks the disk again for the host's masked recapture
    /// through the same load and mtime arbitration as the
    /// opening ask. The standing state is read at init
    /// beside it (the window's flag), so a mask already
    /// standing when the card raises blurs from its first
    /// frame. No timer stands behind either.
    private var privacyMaskedToken: Int32 = Int32(NOTIFY_TOKEN_INVALID)
    /// The running guest's container folder, resolved once
    /// from its window at the first disk ask (never in
    /// `init`, under the finger): the card names that folder
    /// to the store instead of probing by uuid alone, so
    /// card and window resolve one folder. Nil resolved is
    /// a bookmark container or a terminated guest, and the
    /// ask probes by uuid as before.
    private var diskContainerFolder: String?
    private var diskContainerFolderResolved = false

    init(_ entry: HomeAppSwitcherViewController.Entry) {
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
        case .terminated(let guest):
            icon = guest.icon
                ?? MultitaskDockManager.shared.cachedIconImage(forAppUUID: guest.uuid, appName: guest.title)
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

        dimView.backgroundColor = .black
        dimView.alpha = 0
        dimView.isUserInteractionEnabled = false
        privacyBlurView.isUserInteractionEnabled = false
        privacyBlurView.isHidden = true
        edgeView.backgroundColor = .clear
        edgeView.layer.borderColor = UIColor.white.withAlphaComponent(0.32).cgColor
        edgeView.layer.borderWidth = 1 / max(UIScreen.main.scale, 1)
        edgeView.layer.cornerCurve = .continuous
        edgeView.isUserInteractionEnabled = false

        for subview in [shadowView, pictureView, iconView, nameLabel] {
            subview.isUserInteractionEnabled = false
            addSubview(subview)
        }
        // Handed in first: the front window's scene is hidden under
        // its cover and its cached picture stands in that cover's
        // hierarchy, so asking the window would get nothing (or a
        // genie picture of some earlier screen). Every other
        // guest's is copied from its window -- this card's own
        // copy from here, the standing clone left for whoever
        // asks next. A built-in's is the image it
        // was noted with, at that image's own size, so the
        // layout below stands it whole inside the card by
        // transform like any guest's; no picture noted leaves
        // the card's plain dark ground.
        var picture: UIView? = entry.injectedPicture
        if picture != nil { pictureSource = "injected" }
        switch entry.kind {
        case .guest(_, let decorated):
            if picture == nil {
                picture = decorated.lc_takeSwitcherPicture()
                if picture != nil { pictureSource = "fresh/clone" }
            }
            // When the window's memory picture was taken,
            // injected or cloned alike: the yardstick the
            // disk still's mtime is read against below.
            pictureCaptureTime = decorated.lc_memoryPictureCaptureTime()
        case .terminated(let guest):
            // The record's still, lent to this card: teardown
            // unparents it and the record keeps its hold, so
            // the next raise stands the same picture again --
            // as a running guest's card holds a copy of the
            // standing clone its window keeps.
            if picture == nil { picture = guest.picture }
        case .builtIn(let builtIn):
            if picture == nil, let image = builtIn.picture,
               image.size.width > 0, image.size.height > 0 {
                let imageView = UIImageView(image: image)
                imageView.contentMode = .scaleToFill
                imageView.clipsToBounds = true
                picture = imageView
            }
        }
        if let picture {
            // A terminated guest's lent still or a built-in's
            // noted image: memory's picture, like a clone.
            if pictureSource == "none" { pictureSource = "fresh/clone" }
            // Whole and showing, whatever trip left it as it stands: the
            // genie's picture lands in its icon at no opacity under a
            // perspective transform, the zoom's under its cover's size.
            // Only the transform is ever the card's to change, never the
            // bounds -- the layout stands it whole by transform alone.
            // Geometry normalised whole before it stands: a
            // reused picture carrying another trip's transform,
            // anchor or bounds origin stood shrunk into the
            // card's top-left corner on device.
            picture.layer.removeAllAnimations()
            picture.transform = .identity
            picture.layer.transform = CATransform3DIdentity
            picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            picture.bounds.origin = .zero
            picture.alpha = 1
            // No rim of the picture's own either: a genie flyer
            // taken for a card carries the window's shadow on its
            // layer, and a border would stand the same way. The
            // card's clip already cut most of it; none of it is
            // the card's to show, and nothing restores either --
            // the picture is the card's to drop, not to return.
            picture.layer.shadowOpacity = 0
            picture.layer.borderWidth = 0
            picture.isHidden = false
            picture.autoresizingMask = []
            picture.isUserInteractionEnabled = false
            pictureView.addSubview(picture)
            self.picture = picture
        }

        // Over the picture whole, dim under the privacy
        // blur under edge, whichever picture arrived above.
        // A guest already masked when this card raises
        // blurs from the first frame.
        pictureView.addSubview(dimView)
        pictureView.addSubview(privacyBlurView)
        pictureView.addSubview(edgeView)
        if decorated?.lc_guestPrivacyMasked() == true {
            privacyBlurView.isHidden = false
        }

        // The disk still is asked for whether memory had a
        // picture or not. Memory's can be the decoder's
        // black frame -- captured on the way out, cloned
        // whole into this card -- while a later capture on
        // disk is the real interface; asked only where
        // memory had nothing, the black frame stood and
        // the good picture never landed (the black card,
        // and the black card with its icon, on device).
        // Freshness decides at install: no picture, or a
        // file newer than the standing picture's capture,
        // installs; anything older leaves memory standing.
        // A built-in has no container and no file to ask
        // for. Kicked a runloop out, never in the raise's
        // own turn: the entrance's first frame stands
        // before any of this, the standing picture or icon
        // is the placeholder meanwhile, and the decode is
        // the store's background queue -- the main thread
        // only installs.
        LCNavLog("[LCNav] switcher card picture: source=%@ id=%@ dataUUID=%@ captureAge=%.2fs",
                 pictureSource,
                 builtInID ?? app?.appUUID ?? terminatedUUID ?? "-",
                 decorated?.dataUUID ?? "-",
                 pictureCaptureTime > 0
                     ? Date().timeIntervalSince1970 - pictureCaptureTime : -1)
        if let uuid = app?.appUUID ?? terminatedUUID, !uuid.isEmpty {
            let generation = stillLoadGeneration
            DispatchQueue.main.async { [weak self] in
                self?.requestDiskStill(uuid: uuid, generation: generation)
            }
            if app != nil {
                // A running guest only: a terminated guest
                // masks nothing, and a built-in has no
                // container to mask from. The name is the
                // prefix the guest posts under, suffixed
                // with its container folder -- this uuid.
                var token: Int32 = Int32(NOTIFY_TOKEN_INVALID)
                let name = "com.kdt.ncontainer.guestPrivacyMasked." + uuid
                let status = notify_register_dispatch(name, &token, .main) {
                    [weak self] receivedToken in
                    guard let self else { return }
                    var state: UInt64 = 0
                    guard notify_get_state(receivedToken, &state)
                            == NOTIFY_STATUS_OK else { return }
                    let masked = state != 0
                    LCNavLog("[LCNav] guest privacy masked heard uuid=%@ masked=%@",
                             uuid, masked ? "yes" : "no")
                    self.privacyBlurView.isHidden = !masked
                    if masked {
                        // The host's masked recapture is
                        // landing on disk in this same
                        // breath; ask for it through the
                        // ordinary load. The blur above
                        // covers the card meanwhile, and
                        // stands however the load answers.
                        self.requestDiskStill(
                            uuid: uuid,
                            generation: self.stillLoadGeneration)
                    }
                }
                if status == NOTIFY_STATUS_OK {
                    privacyMaskedToken = token
                } else {
                    LCNavLog("[LCNav] guest privacy masked observer failed uuid=%@ status=%u",
                             uuid, status)
                }
            }
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(tap)
        swipeGesture.addTarget(self, action: #selector(swiped(_:)))
        swipeGesture.delegate = self
        addGestureRecognizer(swipeGesture)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    deinit {
        if privacyMaskedToken != Int32(NOTIFY_TOKEN_INVALID) {
            notify_cancel(privacyMaskedToken)
        }
    }

    /// One disk-still ask. A running guest's card names its
    /// window's own container folder, resolved once here --
    /// the first ask runs a runloop past the raise, so the
    /// probe never stands under the finger -- and the store
    /// reads that folder whole. Only where the window names
    /// none (a bookmark container) or no window stands (a
    /// terminated guest) does the ask fall back to probing
    /// by uuid alone. The completion carries the file's
    /// mtime beside the image, which is what freshness is
    /// read from at install.
    private func requestDiskStill(uuid: String, generation: Int) {
        guard stillLoadGeneration == generation else { return }
        if diskLoadInFlight { return }
        if !diskContainerFolderResolved {
            diskContainerFolderResolved = true
            diskContainerFolder =
                decorated?.lc_switcherStillContainerFolderPath()
            LCNavLog("[LCNav] switcher card disk ask: uuid=%@ folder=%@",
                     uuid,
                     diskContainerFolder != nil ? "known" : "probe")
        }
        diskLoadInFlight = true
        LCSwitcherStillStore.lc_loadStillImage(
            forDataUUID: uuid,
            containerFolderPath: diskContainerFolder,
            containerState: diskContainerFolder != nil
                ? .known : .legacyProbe,
            expectedAppIdentifier: nil) { [weak self] image, mtime in
            guard let self else { return }
            self.diskLoadInFlight = false
            self.installDiskStill(image, mtime: mtime, uuid: uuid,
                                  generation: generation)
        }
    }

    /// The persisted still landing, on the main queue:
    /// installed under the dim and the edge like any
    /// picture that arrived in `init`, at the image's own
    /// size -- points are pixels over scale, the scene's
    /// shape whole, as a built-in's noted image stands --
    /// so the layout scales it by transform alone and a
    /// small window's still letterboxes exactly as its
    /// clone would. It installs where no picture stands,
    /// and replaces a standing one only where the file is
    /// newer than that picture's capture by a breath
    /// (0.05s, so the same capture persisted and cloned
    /// in one breath never swaps for itself): memory's
    /// black decoder frame gives way to a later capture,
    /// and a fresh memory picture is never
    /// displaced by an older file. Refused where the card
    /// is no longer this load's to fill: torn down or
    /// closed since the ask (the generation moved), or
    /// the hand already committed -- a card growing into
    /// its app, or the stack already leaving, must not
    /// change its picture under the growth that read it.
    /// No image is the store's to log; the standing
    /// picture or icon simply stands.
    private func installDiskStill(_ image: UIImage?, mtime: Date?,
                                  uuid: String, generation: Int) {
        guard let image, image.size.width >= 8, image.size.height >= 8 else { return }
        let mtimeValue = mtime?.timeIntervalSince1970 ?? 0
        let mtimeAge = mtimeValue > 0
            ? Date().timeIntervalSince1970 - mtimeValue : -1
        guard stillLoadGeneration == generation else {
            LCNavLog("[LCNav] switcher disk still skipped: uuid=%@ reason=card gone source=%@ mtimeAge=%.2fs",
                     uuid, pictureSource, mtimeAge)
            return
        }
        let standingTime = max(pictureCaptureTime, diskStillMTime)
        guard picture == nil || mtimeValue > standingTime + 0.05 else {
            LCNavLog("[LCNav] switcher disk still skipped: uuid=%@ reason=not newer source=%@ mtimeAge=%.2fs captureAge=%.2fs",
                     uuid, pictureSource, mtimeAge,
                     standingTime > 0
                         ? Date().timeIntervalSince1970 - standingTime : -1)
            return
        }
        guard let controller = HomeAppSwitcher.controller,
              !controller.isOpeningCard, !controller.handCommitted else {
            LCNavLog("[LCNav] switcher disk still skipped: uuid=%@ reason=opening or leaving source=%@ mtimeAge=%.2fs",
                     uuid, pictureSource, mtimeAge)
            return
        }
        let replaced = picture
        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleToFill
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = false
        // Over the picture it replaces, under the dim and
        // the edge: the cross-fade below has the old one
        // to fade from, and nothing pops through the card's
        // dark ground between them.
        pictureView.insertSubview(imageView, belowSubview: dimView)
        picture = imageView
        pictureSource = "disk"
        pictureCaptureTime = mtimeValue
        diskStillMTime = mtimeValue
        // The window adopts the same still into its clone
        // and zoom picture in this breath, so no clear
        // pre-resign frame standing in memory can cover a
        // masked still again at the next card or cover.
        // The window arbitrates freshness against
        // its own tiers and refuses a wiped or stale
        // adoption whole.
        decorated?.lc_adoptCardDiskStill(image,
                                        capturedAt: NSNumber(value: mtimeValue))
        setNeedsLayout()
        layoutIfNeeded()
        LCNavLog("[LCNav] switcher disk still installed: uuid=%@ source=disk mtimeAge=%.2fs replaced=%@ size=%.0fx%.0f",
                 uuid, mtimeAge, replaced != nil ? "yes" : "no",
                 image.size.width, image.size.height)
        if UIAccessibility.isReduceMotionEnabled {
            replaced?.removeFromSuperview()
            return
        }
        // A short cross-fade, the old picture out as the
        // still comes in: a back card popping
        // whole under its dim is the one new visual disk
        // backing adds, and this is all of it. The replaced
        // picture leaves only as the fade lands; dropped
        // meanwhile, it is already out and this is a no-op.
        imageView.alpha = 0
        UIView.animate(withDuration: 0.15) {
            imageView.alpha = 1
        } completion: { _ in
            if let replaced, replaced !== self.picture {
                replaced.removeFromSuperview()
            }
        }
    }

    /// The picture dropped whole, in no hierarchy. A
    /// running guest's was taken, never lent, and the
    /// window's next capture clones afresh for its next
    /// card; a terminated guest's is the record's, lent
    /// to this card and kept for the next raise, so its
    /// geometry is handed back normalised -- the layout's
    /// scale transform and centre are this card's, and
    /// left standing they shrank the next card's picture
    /// into its top-left corner. A disk still still
    /// loading is disowned with it.
    func dropPicture() {
        stillLoadGeneration += 1
        if let picture {
            picture.layer.removeAllAnimations()
            picture.transform = .identity
            picture.layer.transform = CATransform3DIdentity
            picture.layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            picture.bounds.origin = .zero
            picture.alpha = 1
            picture.isHidden = false
            picture.removeFromSuperview()
        }
        picture = nil
        pictureSource = "none"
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
        shadowView.frame = picture
        shadowView.layer.cornerRadius = radius
        shadowView.layer.cornerCurve = .continuous
        shadowView.layer.shadowPath = UIBezierPath(roundedRect: shadowView.bounds,
                                                   cornerRadius: radius).cgPath
        pictureView.frame = picture
        pictureView.layer.cornerRadius = radius
        pictureView.layer.cornerCurve = .continuous
        dimView.frame = pictureView.bounds
        privacyBlurView.frame = pictureView.bounds
        edgeView.frame = pictureView.bounds
        edgeView.layer.cornerRadius = radius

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
