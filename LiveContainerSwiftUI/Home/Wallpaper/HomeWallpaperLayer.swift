//
//  HomeWallpaperLayer.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The Home Screen's wallpaper and its backdrop effects, in a view of their
/// own at the bottom of the window, under everything the app draws.
///
/// A screen opened over the Home Screen zooms out of its icon with the
/// system's zoom, and that zoom scales the Home Screen's own view. Keeping
/// the wallpaper and its Dark Mode dimming here means neither is scaled by
/// the icon zoom: they get their own slight zoom with the transition
/// instead, all together, as the wallpaper does on iOS. An open folder's
/// blurred backdrop is coordinated here too, but drawn by the folder in
/// the Home Screen's view, between the desktop icons and the folder's
/// panel: that is the one place a single live material can blur the
/// desktop and still shrink with the root when a screen zooms out of an
/// icon inside the folder.
@MainActor
final class HomeWallpaperLayer {
    static let shared = HomeWallpaperLayer()

    private let container = UIView()
    /// Holds everything drawn for the wallpaper.
    private let flipHost = UIView()
    private let imageView = UIImageView()
    private let dimmingView = UIView()
    /// The open folder's own live blur, standing inside the root
    /// between the desktop and the folder's panel (see
    /// `HomeFolderBackdrop`). It is the same material at the same
    /// held fraction as the desktop blur below, overscanned past
    /// every edge of the root, so when the system's zoom shrinks
    /// the root as a screen opens out of an icon in the folder,
    /// this one layer shrinks with the desktop it blurs and its
    /// overscan still covers the whole screen: the shrunken
    /// desktop and the wallpaper showing round it are blurred by
    /// the one material, at the one radius, with no rectangle
    /// where a second blur or a picture's edge begins. The
    /// wallpaper itself is never scaled to fill that gap; the
    /// material simply stands over it too. Weak: the folder's
    /// view owns it, this layer only walks its fraction.
    private weak var folderBlurView: UIVisualEffectView?
    /// The folder's dimming share, inside the folder blur's
    /// content view so it travels with that blur's fraction and
    /// leaves with it when the cards' ground takes over.
    private weak var folderBlurDimView: UIView?
    /// Whether the folder stands open over the desktop, as its
    /// backdrop view reports it. While it stands, the desktop
    /// behind a zoom is already blurred -- by the folder's layer,
    /// inside the root the zoom shrinks -- so a zoom door asking
    /// for the desktop blur is already answered and the layer
    /// over the root stays down: raising it would blur the
    /// shrunken desktop a second time while the wallpaper round
    /// it, outside the root, was blurred only once. The cards'
    /// pinned ground is the one surface that stands over the
    /// folder whole, panel included, so pinning (and the peek
    /// scrub on its way there) raises the over-root layer and
    /// walks the folder's fraction down by exactly the share
    /// the over-root layer gains: over the desktop the two
    /// fractions always sum to the held share, so its blur
    /// never deepens or lightens, and only the panel -- sharp
    /// until then -- takes the blur on. Coming back, the same
    /// sum walks the folder's share back up as the over-root
    /// layer leaves. One blur over the desktop at every
    /// instant, in whichever of the two places the surface
    /// above it needs it to stand.
    private var folderBlurShown = false
    private var folderBlurFraction: CGFloat = 0
    private var folderBlurAnimator: UIViewPropertyAnimator?
    private var folderBlurTravel: (from: CGFloat, to: CGFloat,
                                   began: CFTimeInterval, duration: TimeInterval)?
    private weak var window: UIWindow?
    private var image: UIImage?
    private var isDimmed = false
    /// 0 is at rest, 1 is the slight enlargement while a screen is open over
    /// the Home Screen. The target the glass is travelling to, set when a
    /// cover transition is noted; the transform itself is animated by
    /// that transition (see `driveScreenZoom`), never by a clock of ours.
    private var screenZoom: CGFloat = 0
    /// The transition coordinator already driving the wallpaper, so a
    /// spring-back's reappearance on that same coordinator does not
    /// register a second alongside animation against the reversal the
    /// system is already flying. Weak: the transition owns it.
    private weak var screenZoomCoordinator: AnyObject?
    /// Which drive a coordinator completion belongs to, so a completion
    /// from a transition a newer one took over from resets nothing.
    private var screenZoomGeneration = 0
    /// The cover that most recently arrived, by identity: a dismissal
    /// noted by an older cover still springing out under a newer one
    /// standing must not settle the wallpaper under the new cover.
    private weak var screenZoomCover: AnyObject?
    /// A cover drove the wallpaper to its enlargement and no
    /// dismissal has driven it back: the standing truth a
    /// seeding call (`setScreenZoom`) must not override. The
    /// Home Screen's appearance seed knows only the built-in
    /// screen it can see, so under a guest cover it seeds
    /// rest -- and a seed landing mid-zoom removed the
    /// alongside animation whole, which is why a guest open
    /// never enlarged the wallpaper while a built-in page,
    /// whose seed agrees with the enlargement, synced.
    private var screenZoomCoverStanding = false
    /// Which cover note a deferred coordinator resolution
    /// belongs to, so a stale one drives nothing.
    private var coverNoteGeneration = 0
    /// The one live blur over the desktop, shared by every
    /// surface that stands over it: a zoom cover opening or going
    /// home (where the setting allows), an edge pause the instant
    /// its haptic fires, the desktop peek, the nothing-behind
    /// flash, and the app switcher's ground. One instance, one
    /// material and no dim of ours, the whole way through —
    /// the layer the pause haptic raises is the very layer the cards stand on,
    /// never swapped, never stacked under a second one, its
    /// effect faded in once and then held, so there is no
    /// deep-then-light of our own making. The still gaussian
    /// picture this replaces never stood on device at all, in
    /// either of its versions; the live ultra-thin material is
    /// what run #47 plainly showed. What no live layer can
    /// promise away: while the system itself dims the presenting
    /// desktop under a dismissal and gives it back at the
    /// teardown, the blur samples that dimming too — standing
    /// the layer before the transition and never touching its
    /// own numbers keeps that to the system's share alone.
    private let desktopBlurView = UIVisualEffectView(effect: nil)
    private var desktopBlurWanted = false
    /// The cards are up: the layer stands pinned at the front of
    /// the main window (their window is over it), where a cover
    /// torn down under them cannot take it away with its
    /// transition container. Cleared when the blur goes.
    private var desktopBlurPinned = false
    /// The switcher's own view, while a tapped card's ground
    /// (opaque still + this one blur) stands at its back for
    /// the length of one card open.
    /// While it stands, placement moves nothing: the ground
    /// is a window above every presentation the main window
    /// can raise, and no follow-up clock may carry it back
    /// into the race it was taken out of. Weak, and cleared
    /// with the blur itself.
    private weak var desktopBlurForeignHost: UIView?
    /// Stood clear (no effect) over the root from an edge
    /// swipe's first move, so the pause haptic animates an
    /// effect on a view already in the hierarchy a frame and
    /// more. Frame-proven 2026-12-20: inserted and animated
    /// in the haptic's own breath, the effect did not travel
    /// at all -- sharp desktop one recorded frame, the whole
    /// blur and its darkening the next (bottom gradient
    /// 3.40 to 0.19 in one frame, both entries). A clear
    /// effect view costs no backdrop pass.
    private var desktopBlurWarmed = false
    /// Slept under a settled cover: the effect and its animator
    /// stand whole but hidden, so no backdrop pass runs under
    /// the cover and the edge swipe's first move only unhides
    /// a blur already made -- destroying the effect here made
    /// that first move rebuild it in the reveal's own frame,
    /// and the desktop showed sharp for a frame before the
    /// new backdrop sampled. Cleared by every door that means
    /// to show the blur; `renderDesktopBlur` keeps it hidden
    /// while it stands, so a power-state re-render under the
    /// cover cannot wake it.
    private var desktopBlurSlept = false
    private var desktopBlurGeneration = 0
    /// The blur's own progress, owned here and nowhere else --
    /// the fix for the gradual fade that never travelled on
    /// device (2026-12-20, run #59: switch off, the pause's
    /// 0.40s `UIView.animate` on the effect read as a layer
    /// dropped on whole). Read off the code, the animation
    /// was never cancelled by name: it was killed by
    /// REPARENTING. The pause raised it in the system's
    /// transition container; a runloop after the release
    /// `pinDesktopBlurForSwitcher` moved the view into the
    /// main window, and taking a view out of its superview
    /// takes its layer animations with it -- the effect's
    /// model already stood at the full material, so the
    /// first frame in the window was the whole blur, however
    /// little of the 0.40s the hand had let run. The bounded
    /// placement follow (60/200/500ms) could do the same
    /// mid-fade whenever the system moved the root, and with
    /// the zoom setting ON the same move recreated the
    /// backdrop of a blur already standing, which is a flash
    /// of its own. So no Core Animation fade is ever trusted
    /// to survive a move again: this fraction is the truth,
    /// a paused property animator is only how it is shown,
    /// a bounded display link walks it in step with the
    /// desktop's own zoom, and any reparent rebuilds the
    /// animator at this exact fraction in the same
    /// transaction as the move. Pinning, re-placing and
    /// asking again only ever take the travel over; nothing
    /// resets it.
    ///
    /// Held short of the whole material, at the person's ask
    /// for a clearer ground (2026-12-20): ultra-thin is
    /// already the thinnest system material, so the one way
    /// clearer is not travelling it whole. 0.78 of the
    /// transition, one number for zoom open and close, the
    /// pause, the peek, the flash and the cards -- the fade
    /// in simply ends here, never a second animator or a
    /// second layer. Said plainly: a material's fraction is
    /// not linear to the eye (radius, tint and saturation
    /// travel together, and most of the radius arrives
    /// early), so 0.78 reads a little clearer and lighter,
    /// not a fifth less blurred; it is the conservative end
    /// on purpose, one constant to move after a device look.
    private static let desktopBlurHeldFraction: CGFloat = 0.78
    private var desktopBlurFraction: CGFloat = 0
    private var desktopBlurAnimator: UIViewPropertyAnimator?
    private var blurLink: CADisplayLink?
    private var blurLinkTarget: DesktopBlurLinkTarget?
    /// A travel in flight, walked by the bounded link
    /// below; nil standing still. The fraction variable is
    /// the truth the whole way, so a reparent rebuild, a
    /// scrub or a takeover reads it directly and nothing
    /// has to be read back off a running animator.
    private var desktopBlurTravel: (from: CGFloat, to: CGFloat,
                                    began: CFTimeInterval, duration: TimeInterval)?
    private var blurLastTick: CFTimeInterval?
    /// Which system-fade travel a completion belongs to, so a
    /// fade taken over mid-flight never clears the layer its
    /// successor is standing.
    private var desktopBlurFadeGeneration = 0
    /// System-fade / radius style, a cover asked for and its
    /// transition not yet driving the blur: the layer stands
    /// placed and clear (alpha nothing, radius nothing) and
    /// only the cover's alongside block raises it, on the
    /// zoom's own progress. Before this, the prepare door
    /// started a plain-clock fade at the tap and the cover
    /// state's re-ask then rendered the fraction -- already
    /// set to its target at the travel's start -- whole, so
    /// the desktop stood deep-blurred before the guest's
    /// picture had even begun to grow, whenever its launch
    /// took a beat. Cleared by the alongside drive, by any
    /// explicit travel, pin, scrub, sleep or clear.
    private var desktopBlurCoverArmed = false
    /// The coordinator driving a system-fade / radius blur
    /// alongside a cover transition, and where it is taking
    /// it: a placement move mid-transition takes the layer
    /// animations with it, so the fade is re-registered on
    /// this same coordinator from the value on the glass
    /// instead of standing at its model target whole.
    private weak var desktopBlurFadeCoordinator: AnyObject?
    private var desktopBlurFadeTarget: CGFloat = 0
    var desktopBlurIsShown: Bool { desktopBlurWanted }

    /// Low Power Mode: no live backdrop pass stands at all --
    /// the fraction stays the truth (the exit, the folder sum
    /// and a toggle back all read it), the effect is nil and
    /// no travel link walks it. The folder's dim share stays,
    /// so its ground is still darkened and readable.
    static var isLowPower: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled
    }
    private var powerStateObserver: NSObjectProtocol?

    /// Settings > Appearance: the desktop blurred while a screen
    /// zooms out of its icon and back. On until turned off. The
    /// switcher's own ground and the pause's blur are not this
    /// setting's to take away.
    nonisolated static let zoomBlurKey = "LCZoomBackdropBlur"
    nonisolated static var zoomBlurEnabled: Bool {
        UserDefaults.standard.object(forKey: zoomBlurKey) as? Bool ?? true
    }

    /// Settings > Appearance, beside the switch above: how the
    /// desktop blur arrives. Gradual (the default, as it always
    /// stood) walks the material's own fraction on our bounded
    /// link, sampling the desktop every frame of the travel.
    /// System fade stands the whole material and fades only its
    /// alpha -- on the transition's own alongside progress for a
    /// zoom open or dismissal, a plain system animation at the
    /// other doors -- so no frame of ours samples anything. The
    /// folder's blur and the cards' own backgrounds are not this
    /// setting's; only this one desktop layer changes how it is
    /// shown, and the switch above still takes both styles away.
    nonisolated static let desktopBlurStyleKey = "LCDesktopBlurStyle"
    nonisolated static var desktopBlurSystemFade: Bool {
        UserDefaults.standard.string(forKey: desktopBlurStyleKey) == "systemFade"
    }

    /// The third style, for comparison: the material's fixed
    /// filters taken off its backdrop layer and one private
    /// gaussian-blur filter put in their place, whose radius is
    /// an ordinary animatable property -- written inside a zoom
    /// transition's alongside block it travels on the system's
    /// own progress and reverses whole on a spring-back, with
    /// no link of ours walking it (the VisualEffectBlurView
    /// route). The tint the material stands over the backdrop
    /// stays, so the ground reads as the same ground. Private
    /// names throughout: where any of them is missing the style
    /// falls back to gradual for the session, below, and the
    /// setting simply behaves as gradual until it is changed.
    nonisolated static var desktopBlurRadiusStyle: Bool {
        UserDefaults.standard.string(forKey: desktopBlurStyleKey) == "radiusBlur"
    }

    /// The radius the held fraction stands at, chosen to read
    /// as the ultra-thin material held at that fraction does;
    /// one number to move after a device look.
    private static let desktopBlurHeldRadius: CGFloat = 24

    private var desktopBlurRadiusActive: Bool {
        Self.desktopBlurRadiusStyle
    }

    /// Settings > Appearance: the wallpaper growing slightly while a
    /// screen zooms out of its icon and settling back on the way home.
    /// On until turned off; off, the wallpaper does not move at all.
    nonisolated static let wallpaperZoomKey = "LCWallpaperZoom"
    nonisolated static var wallpaperZoomEnabled: Bool {
        UserDefaults.standard.object(forKey: wallpaperZoomKey) as? Bool ?? true
    }

    private init() {
        container.clipsToBounds = true
        // Until the wallpaper image arrives this ground is the first frame
        // the launch screen hands over to, so it follows the appearance
        // (white in Light, black in Dark, Settings > Appearance first via
        // the scene's trait) instead of standing black in both; `show`
        // puts black back under the image itself, where it always was.
        container.backgroundColor = .systemBackground
        container.alpha = 0
        container.isUserInteractionEnabled = false
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.accessibilityElementsHidden = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .systemBackground
        imageView.isUserInteractionEnabled = false
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        dimmingView.backgroundColor = .black
        dimmingView.alpha = 0
        dimmingView.isUserInteractionEnabled = false
        dimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        // Dark in either appearance, exactly as it stood while the main
        // window was forced dark: that window follows Settings >
        // Appearance now (for the system menus and the split screen), and
        // an ultra-thin material left to the window would turn light in
        // Light and change the one blur the zoom, the pause and the cards
        // were tuned against, which nobody asked to move.
        desktopBlurView.overrideUserInterfaceStyle = .dark
        desktopBlurView.isUserInteractionEnabled = false
        desktopBlurView.accessibilityElementsHidden = true
        desktopBlurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // No black of ours over the ultra-thin material at all:
        // a standing 0.04, a 0.05 share at the pause and a 0.12
        // handover at the cover's teardown were all tried, and on
        // device every one read as the ground darkened to be
        // lightened again, however long the fade. The material
        // alone is the ground now, as light as the desktop under
        // it. Said plainly, the trade the person chose: while a
        // cover stands the system dims the presenting desktop
        // under it and the live blur samples that share, and the
        // unanimated teardown under the cards can give it back
        // in one frame -- a step lighter, nothing of ours moving.
        // No layer here masks that any more, because masking it
        // was the dark they asked to be rid of.

        flipHost.backgroundColor = .clear
        flipHost.isUserInteractionEnabled = false
        flipHost.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.addSubview(flipHost)
        flipHost.addSubview(imageView)
        flipHost.addSubview(dimmingView)
        powerStateObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name.NSProcessInfoPowerStateDidChange,
            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Self.isLowPower {
                    self.desktopBlurTravel = nil
                    self.folderBlurTravel = nil
                    self.stopBlurLinkIfIdle()
                }
                self.renderDesktopBlur()
                self.applyFolderBlurFraction()
            }
        }
    }

    /// Puts the wallpaper at the bottom of `window`, under its root view.
    @discardableResult
    func show(on window: UIWindow, image: UIImage?) -> Bool {
        let isNewWindow = container.superview !== window || self.window !== window
        if isNewWindow {
            // Stop any animation left from a previous screen before laying
            // the layer out again.
            container.layer.removeAllAnimations()
            container.transform = .identity
            container.frame = window.bounds
            window.insertSubview(container, at: 0)
            self.window = window
            layoutContents()
        } else if container.bounds.size != window.bounds.size, screenZoom == 0 {
            container.frame = window.bounds
            layoutContents()
        }
        self.image = image
        if imageView.image !== image {
            imageView.image = image
        }
        // The ground under the wallpaper: the appearance's own colour only
        // while there is no image yet (the launch hand-over, see init), and
        // black under the image as before, so nothing about the zoom, the
        // flip or an exposed edge changes once the wallpaper is up. The
        // image covers the whole container the frame it arrives, so the
        // swap itself is never seen.
        let ground: UIColor = image == nil ? .systemBackground : .black
        if container.backgroundColor != ground {
            container.backgroundColor = ground
        }
        if imageView.backgroundColor != ground {
            imageView.backgroundColor = ground
        }
        if imageView.alpha != 1 { imageView.alpha = 1 }
        // Alphas are only forced here when the layer first arrives; later
        // updates animate them through setDimmed.
        if isNewWindow || container.alpha == 0 {
            container.alpha = 1
            dimmingView.alpha = isDimmed ? HomeDesign.wallpaperDimming : 0
        }
        // Never write the transform on ordinary SwiftUI updates: doing so
        // would replace the in-flight animation and make the wallpaper snap.
        // It is only seeded here when the layer first arrives.
        if isNewWindow {
            applyScreenZoom()
        }
        return true
    }

    /// Whether the wallpaper fills `window` now, which it only does once the
    /// window has space to lay it out in.
    func isUp(in window: UIWindow) -> Bool {
        guard container.superview === window, container.bounds.width > 0 else {
            return false
        }
        return imageView.image != nil || image == nil
    }

    /// Dark Mode's dimming over a photo wallpaper. It lives here rather than
    /// over the Home Screen, so it scales with the wallpaper during the icon
    /// zoom instead of with the Home Screen view.
    func setDimmed(_ dimmed: Bool, animated: Bool) {
        isDimmed = dimmed
        let alpha: CGFloat = dimmed ? HomeDesign.wallpaperDimming : 0
        guard abs(dimmingView.alpha - alpha) > 0.001 || !animated else { return }
        guard animated else {
            dimmingView.alpha = alpha
            return
        }
        UIView.animate(withDuration: 0.25, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.dimmingView.alpha = alpha
        }
    }

    // MARK: The blurred desktop, one live layer for zoom, pause and cards

    /// The radius share on the glass this instant, read off
    /// the backdrop layer's presentation, for a move that is
    /// about to take its animation with it.
    private func desktopBlurRadiusOnGlass() -> CGFloat? {
        guard let backdropView = desktopBlurView.subviews.first(where: {
            NSStringFromClass(type(of: $0)).contains("Backdrop")
        }), let presentation = backdropView.layer.presentation(),
              let radius = presentation
                .value(forKeyPath: "filters.gaussianBlur.inputRadius")
                as? NSNumber else { return nil }
        return CGFloat(radius.doubleValue) / Self.desktopBlurHeldRadius
    }

    /// The blur view's frame in a host of `bounds`: whole,
    /// except in the radius style, where the view itself
    /// stands overscanned past every edge. Overscanning the
    /// backdrop subview inside the effect view (the old
    /// shape) never survived: UIKit owns that subview's
    /// frame and the effect view clips to its own bounds,
    /// so the gaussian kernel ran out of picture at the rim
    /// and left a ring of sharp, darkened desktop round the
    /// screen. Overscanned whole, the rim is off the glass
    /// and the kernel samples real desktop to the edge.
    private func desktopBlurFrame(in bounds: CGRect) -> CGRect {
        desktopBlurRadiusActive ? bounds.insetBy(dx: -80, dy: -80) : bounds
    }

    /// Where the layer stands, and the whole of why it can be
    /// seen. Never inside the root hosting view — a foreign
    /// subview there is SwiftUI's to drop, which is where the
    /// still picture went — and never in a window of its own,
    /// which would blur the cover with the desktop. It stands
    /// immediately over the root view in whatever superview the
    /// root is in this instant: the window at rest, the system's
    /// transition container while a zoom or an edge dismissal
    /// has moved the root into one, always under the cover that
    /// stands over the root there. With the root off the glass
    /// whole (a cover settled) it keeps its place, or takes the
    /// one over the wallpaper, under the cover's container.
    /// Pinned, for the cards, it stands at the front of the main
    /// window instead. Moving is placement only: the effect is
    /// never touched here.
    private func placeDesktopBlur() {
        // The fade value actually on the glass, read before
        // any move below takes its animation with it.
        let fadeOnGlass: CGFloat? = desktopBlurFadeCoordinator == nil ? nil
            : desktopBlurRadiusActive ? desktopBlurRadiusOnGlass()
            : desktopBlurView.layer.presentation().map { CGFloat($0.opacity) }
        // A foreign host whose window has gone (the switcher
        // taken down by some door this layer never heard of)
        // holds nothing: the ground is placeable again rather
        // than stranded in a dead view for the next ask.
        if let host = desktopBlurForeignHost, host.window == nil || host.window?.isHidden == true {
            desktopBlurForeignHost = nil
        }
        // While a tapped card's ground stands at the back of
        // the switcher's window, placement moves nothing --
        // `noteCoverTransition` and the peek scrub included:
        // the still stays directly under this blur there, and
        // no event may carry either back into the main window
        // (or the blur to its front over the root) mid-open.
        guard desktopBlurForeignHost == nil,
              desktopBlurWanted || desktopBlurWarmed, let window else { return }
        let root = window.rootViewController?.view
        var moved = false
        if desktopBlurPinned {
            if desktopBlurView.superview !== window {
                window.addSubview(desktopBlurView)
                moved = true
            } else if window.subviews.last !== desktopBlurView {
                window.bringSubviewToFront(desktopBlurView)
            }
            let frame = desktopBlurFrame(in: window.bounds)
            if desktopBlurView.frame != frame {
                desktopBlurView.frame = frame
            }
        } else if let root, let host = root.superview {
            let placed = desktopBlurView.superview === host
                && (host.subviews.firstIndex(where: { $0 === desktopBlurView }) ?? -1)
                    > (host.subviews.firstIndex(where: { $0 === root }) ?? -1)
            if !placed {
                host.insertSubview(desktopBlurView, aboveSubview: root)
                moved = true
            }
            let frame = desktopBlurFrame(in: host.bounds)
            if desktopBlurView.frame != frame {
                desktopBlurView.frame = frame
            }
        } else if desktopBlurView.window !== window {
            window.insertSubview(desktopBlurView, aboveSubview: container)
            desktopBlurView.frame = desktopBlurFrame(in: window.bounds)
            moved = true
        }
        // A move takes the view's layer animations with it
        // (see the fraction above): the animator showing the
        // blur is rebuilt at the fraction the hand was
        // looking at, in this same transaction, so the first
        // frame in the new host is that fraction and the
        // travel in flight simply goes on from it. A clear
        // warmed layer has no animator and nothing to rebuild.
        if moved, desktopBlurAnimator != nil {
            rebuildDesktopBlurAnimator()
        } else if moved {
            // Radius style: a move may have had the backdrop
            // remade with the material's fixed filters; the
            // radius filter goes back, its standing radius
            // untouched where it survived.
            ensureDesktopBlurRadiusFilter()
            resumeDesktopBlurFadeAfterMove(onGlass: fadeOnGlass)
        }
    }

    private var desktopBlurPlacement: Task<Void, Never>?

    /// The system moves the presenting root a beat after a cover
    /// is asked for, and again as a dismissal begins; the same
    /// layer is re-placed over it a few times on that clock, so
    /// it is standing where the desktop actually is rather than
    /// where it was, while the wallpaper and desktop are still
    /// scaling -- not after they have landed. Placement only,
    /// never the effect. A coordinator's alongside block runs
    /// in the breath it is registered, before that move, and
    /// its completion runs after the zoom is over, so neither
    /// event can put the blur over the root mid-transition;
    /// this bounded follow is the mechanism that can, and it
    /// dies with the last placement. The first check is a
    /// frame on, not 60ms: the root usually relocates in the
    /// presentation's first transaction, and waiting 60ms to
    /// follow it left the desktop sharp under the growing
    /// cover and then reparents the effect view mid-zoom,
    /// resampling the backdrop for a frame; a check that finds
    /// the layer already placed moves nothing. While the
    /// cards' ground stands in the switcher's window every
    /// placement here moves nothing at all
    /// (`placeDesktopBlur`'s foreign-host guard), so the follow
    /// cannot carry the ground back mid-open.
    private func followDesktopBlurPlacement() {
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = Task { @MainActor in
            // Cumulative sleeps: placements at 16/60/200/500ms.
            for delay in [16, 44, 140, 300] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, desktopBlurWanted || desktopBlurWarmed else { return }
                placeDesktopBlur()
            }
            desktopBlurPlacement = nil
        }
    }

    /// A placement move took a system-fade / radius blur's
    /// alongside animation with it (a reparent removes the
    /// layer animations; the model already stands at the
    /// target, so the first frame in the new host was the
    /// whole deep blur mid-zoom -- the other half of the
    /// deep-blur-before-the-app report). The value that was
    /// on the glass is put back and the same coordinator
    /// drives the rest, so the fade simply goes on from
    /// where the hand was looking at it. Radius travels on
    /// the backdrop layer, whose presentation value is read
    /// the same way.
    private func resumeDesktopBlurFadeAfterMove(onGlass: CGFloat?) {
        guard let coordinator = desktopBlurFadeCoordinator
                as? UIViewControllerTransitionCoordinator,
              coordinator.isAnimated, !desktopBlurCoverArmed else { return }
        let target = desktopBlurFadeTarget
        if desktopBlurRadiusActive {
            guard let backdrop = ensureDesktopBlurRadiusFilter() else { return }
            let radius = Self.desktopBlurHeldRadius * target
            if let onGlass {
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backdrop.setValue(Self.desktopBlurHeldRadius * onGlass,
                                  forKeyPath: "filters.gaussianBlur.inputRadius")
                CATransaction.commit()
            }
            let registered = coordinator.animate(alongsideTransition: { _ in
                backdrop.setValue(radius,
                                  forKeyPath: "filters.gaussianBlur.inputRadius")
            })
            if !registered {
                backdrop.setValue(radius,
                                  forKeyPath: "filters.gaussianBlur.inputRadius")
            }
            return
        }
        guard Self.desktopBlurSystemFade else { return }
        if let onGlass { desktopBlurView.alpha = onGlass }
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.desktopBlurView.alpha = target
        })
        if !registered { desktopBlurView.alpha = target }
    }

    /// The transition coordinator for a cover note: the one
    /// handed in, or the first standing on the cover's own
    /// ancestor chain. A built-in page's probe sits deep in
    /// the presented hierarchy and finds its coordinator by
    /// the time it appears; a guest cover is the presented
    /// content itself, and at its `viewWillAppear` the
    /// chain above it may not be complete yet, so the
    /// coordinator it handed in was nil and the wallpaper
    /// snapped (or was seeded back) instead of riding the
    /// zoom alongside. Resolving here, from the cover
    /// itself, is the one door both kinds share.
    private func resolveCoverCoordinator(
        _ coordinator: UIViewControllerTransitionCoordinator?,
        cover: AnyObject?
    ) -> UIViewControllerTransitionCoordinator? {
        if let coordinator { return coordinator }
        var current = cover as? UIViewController
        while let controller = current {
            if let found = controller.transitionCoordinator { return found }
            current = controller.parent ?? controller.presentingViewController
        }
        // The cover's own chain may not be complete at its
        // `viewWillAppear` while the presentation that carries
        // it already stands in the window: the presented chain
        // from the root reaches that coordinator in this same
        // breath, so the alongside registration is not a
        // runloop late (a late registration starts the fade,
        // the radius and the wallpaper's enlargement partway
        // into the zoom, compressed or jumped to its progress).
        // Only a presented screen the cover actually stands in
        // answers, never an unrelated sheet over it.
        guard let coverView = (cover as? UIViewController)?.viewIfLoaded else {
            return nil
        }
        var presented = window?.rootViewController?.presentedViewController
        while let controller = presented {
            if let host = controller.viewIfLoaded, coverView.isDescendant(of: host),
               let found = controller.transitionCoordinator
                   ?? controller.presentingViewController?.transitionCoordinator {
                return found
            }
            presented = controller.presentedViewController
        }
        return nil
    }

    /// A cover transition is starting (its viewWillAppear):
    /// place now, then follow the root on the bounded clock
    /// above as the system moves it into the transition
    /// container, so the blur travels with the scaling
    /// desktop instead of arriving over it at completion.
    func noteCoverTransition(_ coordinator: UIViewControllerTransitionCoordinator?,
                             cover: AnyObject? = nil,
                             screenID: String? = nil) {
        if let cover { screenZoomCover = cover }
        coverNoteGeneration += 1
        let note = coverNoteGeneration
        placeDesktopBlur()
        followDesktopBlurPlacement()
        let resolved = resolveCoverCoordinator(coordinator, cover: cover)
        if let resolved, resolved.isAnimated {
            driveDesktopBlurFade(opening: true, coordinator: resolved)
            driveScreenZoom(opening: true, coordinator: resolved)
            if let screenID {
                HomeIconBadgeRegistry.drive(screenID: screenID, opening: true,
                                            coordinator: resolved)
            }
            flushPendingCoverCompletion(resolved)
            return
        }
        // No animated coordinator standing yet -- the guest
        // cover appearing before SwiftUI has finished
        // putting its zoom transition over it. Snapping the
        // wallpaper and blur to their targets in this breath
        // is what left the guest open with no enlargement
        // travelling with the icon. One runloop on, the
        // chain is complete and the same alongside
        // registration joins the transition still in flight;
        // a cover that truly arrives unanimated (a card
        // gate) takes its values then, unseen under the
        // grown card. No clock of ours animates anything:
        // the transition drives, or nothing does.
        Task { @MainActor [weak self, weak cover] in
            guard let self, note == coverNoteGeneration,
                  screenZoomCover === cover else { return }
            // A runloop on the root may already stand in the
            // transition container: place over it now, before
            // the alongside drive, rather than at the follow's
            // next timed check mid-zoom.
            placeDesktopBlur()
            let late = resolveCoverCoordinator(nil, cover: cover)
            driveDesktopBlurFade(opening: true, coordinator: late)
            if desktopBlurCoverArmed, late?.isAnimated != true {
                // Nothing will drive the armed blur alongside:
                // it stands whole under the settled cover,
                // ready for the way home, never clear over a
                // desktop a dismissal is about to reveal.
                desktopBlurCoverArmed = false
                renderDesktopBlur()
            }
            driveScreenZoom(opening: true, coordinator: late)
            if let screenID {
                HomeIconBadgeRegistry.drive(screenID: screenID, opening: true,
                                            coordinator: late)
            }
            flushPendingCoverCompletion(late)
        }
    }

    /// Work waiting for this cover to finish opening -- the
    /// iPad dock's recent apps changing behind the screen, as
    /// they change behind an app opening on iPadOS. It rides
    /// the transition's completion instead of a sleep: a quick
    /// open and swipe home inside the old 500ms changed the
    /// recents on the visible desktop, mid-gesture.
    private var pendingCoverCompletion: (() -> Void)?

    func notePendingCoverCompletion(_ work: @escaping () -> Void) {
        pendingCoverCompletion = work
    }

    private func flushPendingCoverCompletion(
        _ coordinator: UIViewControllerTransitionCoordinator?
    ) {
        guard let work = pendingCoverCompletion else { return }
        pendingCoverCompletion = nil
        guard let coordinator, coordinator.isAnimated else {
            work()
            return
        }
        let registered = coordinator.animate(alongsideTransition: nil) { context in
            guard !context.isCancelled else { return }
            MainActor.assumeIsolated { work() }
        }
        if !registered { work() }
    }

    /// A cover leaving (its viewWillDisappear, only where it is really
    /// being dismissed): the wallpaper settles back on that dismissal's
    /// own progress, the same shrink that lands the picture in its
    /// icon. The blur is not re-placed here -- the edge driver's began
    /// already stood it over the root, and a placement follow landing
    /// mid-shrink would reparent the effect view round the returning
    /// picture and resample the backdrop for a frame.
    func noteCoverDismissal(_ coordinator: UIViewControllerTransitionCoordinator?,
                            cover: AnyObject? = nil,
                            screenID: String? = nil) {
        if let cover, let current = screenZoomCover, current !== cover {
            return
        }
        coverNoteGeneration += 1
        let resolved = resolveCoverCoordinator(coordinator, cover: cover)
        driveDesktopBlurFade(opening: false, coordinator: resolved)
        driveScreenZoom(opening: false, coordinator: resolved)
        if let screenID {
            HomeIconBadgeRegistry.drive(screenID: screenID, opening: false,
                                        coordinator: resolved)
        }
    }

    /// The wallpaper's slight enlargement, driven by the cover
    /// transition itself: the transform's final value is set inside
    /// the coordinator's alongside block, so the system animates it
    /// with the zoom's own duration, curve and -- on an edge swipe --
    /// the finger's own progress, reversing it whole on a spring-back.
    /// This replaces a spring of our own (0.42s, damping 0.92) started
    /// from a SwiftUI state change: it began a beat after the icon
    /// zoom and travelled on a different curve, so the wallpaper
    /// lagged the shrinking desktop and then caught up, which is the
    /// unsynced, stuttering enlargement that was reported. No clock,
    /// no display link and no per-frame work of ours stands behind
    /// this now; one transform, composited by the GPU, and the blur
    /// over it is neither re-placed nor re-walked for the wallpaper's
    /// sake. An unanimated cover (a card gate, a teardown under the
    /// cards) takes the value at once, unseen under the ground that
    /// stands over it. The setting off, the target is rest in both
    /// directions and the wallpaper never moves.
    private func driveScreenZoom(opening: Bool,
                                 coordinator: UIViewControllerTransitionCoordinator?) {
        screenZoomCoverStanding = opening
        // The same coordinator already driving it -- a spring-back's
        // reappearance -- is the system's reversal of the alongside
        // animation registered at the dismissal; a second registration
        // would fight that reversal.
        if let coordinator, let driving = screenZoomCoordinator,
           driving === coordinator as AnyObject {
            return
        }
        let target: CGFloat = opening && Self.wallpaperZoomEnabled ? 1 : 0
        guard target != screenZoom else { return }
        screenZoom = target
        screenZoomGeneration += 1
        let generation = screenZoomGeneration
        guard let coordinator, coordinator.isAnimated else {
            screenZoomCoordinator = nil
            container.layer.removeAnimation(forKey: "transform")
            applyScreenZoom()
            return
        }
        screenZoomCoordinator = coordinator as AnyObject
        // Registered partway into the transition (the cover's
        // coordinator resolved a runloop late): the glass is
        // seeded at the share the zoom has already travelled,
        // so the alongside animation joins at that progress
        // instead of jumping to it or lagging compressed
        // behind the icon.
        let travelled = coordinator.percentComplete
        if travelled > 0.001, travelled < 0.999 {
            let start: CGFloat = opening ? 0
                : (Self.wallpaperZoomEnabled ? 1 : 0)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyScreenZoom(progress: start + (target - start) * travelled)
            CATransaction.commit()
        }
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.applyScreenZoom()
        }) { [weak self] context in
            guard let self, generation == screenZoomGeneration else { return }
            screenZoomCoordinator = nil
            guard context.isCancelled else { return }
            // The system reversed the alongside animation with the
            // transition, so the glass already stands where it
            // started; the model value is put back to match, with
            // actions disabled so nothing snaps.
            screenZoom = opening ? 0 : (Self.wallpaperZoomEnabled ? 1 : 0)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            applyScreenZoom()
            CATransaction.commit()
        }
        if !registered {
            screenZoomCoordinator = nil
            applyScreenZoom()
        }
    }

    /// The system-fade style on a cover transition: the whole
    /// material stands and only its alpha travels, written
    /// inside the coordinator's alongside block so the system
    /// fades it on the zoom's own duration, curve and finger
    /// progress, reversing whole on a spring-back -- the same
    /// shape as the wallpaper's enlargement, and no frame of
    /// ours behind it. Opening fades in, dismissal fades
    /// clear -- wanted stands through both (it is the cover's
    /// blur), so the direction alone decides the target; the
    /// switch off, or nothing wanted, stands no layer at all.
    /// The gradual style never comes here.
    private func driveDesktopBlurFade(
        opening: Bool,
        coordinator: UIViewControllerTransitionCoordinator?
    ) {
        guard !Self.isLowPower, Self.zoomBlurEnabled,
              Self.desktopBlurSystemFade || desktopBlurRadiusActive,
              desktopBlurWanted,
              desktopBlurView.superview != nil,
              let coordinator, coordinator.isAnimated else { return }
        desktopBlurFadeGeneration += 1
        let generation = desktopBlurFadeGeneration
        // A dismissal revealing a slept blur wakes it in this
        // breath, before the alongside block is registered.
        desktopBlurSlept = false
        desktopBlurView.isHidden = false
        let armed = desktopBlurCoverArmed
        desktopBlurCoverArmed = false
        desktopBlurFadeCoordinator = coordinator as AnyObject
        if desktopBlurFraction <= 0 { desktopBlurFraction = Self.desktopBlurHeldFraction }
        // Registered partway into the transition, the value on
        // the glass is seeded at the share already travelled
        // (below), so the fade or radius joins the zoom at its
        // progress instead of jumping to it a frame in.
        let travelled = coordinator.percentComplete
        if desktopBlurRadiusActive {
            desktopBlurTravel = nil
            stopBlurLinkIfIdle()
            guard let backdrop = ensureDesktopBlurRadiusFilter() else {
                renderDesktopBlur()
                return
            }
            if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
            // Opening blurs in, dismissal clears: wanted still
            // stands on the way home (nothing has asked it down
            // yet), so reading it here drove the blur up first
            // and cleared it after -- the reversed fade.
            let radius = opening ? Self.desktopBlurHeldRadius : 0
            desktopBlurFadeTarget = radius / Self.desktopBlurHeldRadius
            if travelled > 0.001, travelled < 0.999 {
                let start = desktopBlurRadiusOnGlass()
                    ?? (armed ? 0 : desktopBlurFadeTarget)
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                backdrop.setValue(
                    Self.desktopBlurHeldRadius
                        * (start + (desktopBlurFadeTarget - start) * travelled),
                    forKeyPath: "filters.gaussianBlur.inputRadius")
                CATransaction.commit()
            }
            let registered = coordinator.animate(alongsideTransition: { _ in
                backdrop.setValue(radius,
                                  forKeyPath: "filters.gaussianBlur.inputRadius")
            }) { [weak self] context in
                guard let self, generation == desktopBlurFadeGeneration,
                      context.isCancelled else { return }
                renderDesktopBlur()
            }
            if !registered { renderDesktopBlur() }
            return
        }
        if desktopBlurView.effect == nil {
            desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        let target: CGFloat = opening ? 1 : 0
        desktopBlurFadeTarget = target
        if travelled > 0.001, travelled < 0.999 {
            let start = desktopBlurView.layer.presentation()
                .map { CGFloat($0.opacity) } ?? desktopBlurView.alpha
            desktopBlurView.alpha = start + (target - start) * travelled
        }
        let registered = coordinator.animate(alongsideTransition: { [weak self] _ in
            self?.desktopBlurView.alpha = target
        }) { [weak self] context in
            guard let self, generation == desktopBlurFadeGeneration,
                  context.isCancelled else { return }
            renderDesktopBlur()
        }
        if !registered { renderDesktopBlur() }
    }

    /// The backdrop layer carrying the radius style's one
    /// private gaussian-blur filter, installed where it does
    /// not already stand: the material is stood whole first
    /// (its tint stays), then the backdrop's fixed filters are
    /// replaced by the single radius filter, the backdrop
    /// overscanned 40pt past every edge so the blur has
    /// picture to sample at the rim instead of darkening
    /// there. Nil, with the style marked unavailable for the
    /// session, where the private class, filter name, radius
    /// key or backdrop subview is missing -- the caller then
    /// renders gradual, and no door ever stands a broken
    /// layer. An already-standing filter is left exactly as
    /// it is, radius included, so a reparent mid-alongside
    /// never resets the travel the system is driving.
    @discardableResult
    private func ensureDesktopBlurRadiusFilter() -> CALayer? {
        // Never for the clear warmed layer alone: standing the
        // material there would show its tint over a sharp
        // desktop nobody asked to blur.
        guard desktopBlurRadiusActive,
              desktopBlurWanted || desktopBlurFraction > 0 else { return nil }
        if desktopBlurView.effect == nil {
            desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        guard let backdropView = desktopBlurView.subviews.first(where: {
            NSStringFromClass(type(of: $0)).contains("Backdrop")
        }) else {
            return nil
        }
        // The effect view itself stands overscanned (see
        // `desktopBlurFrame`); the backdrop subview is
        // UIKit's to lay out inside it, at its bounds.
        if let host = desktopBlurView.superview {
            let frame = desktopBlurFrame(in: host.bounds)
            if desktopBlurView.frame != frame {
                desktopBlurView.frame = frame
            }
        }
        if backdropView.frame != desktopBlurView.bounds {
            backdropView.frame = desktopBlurView.bounds
            backdropView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        let backdrop = backdropView.layer
        if let filters = backdrop.filters, filters.count == 1,
           (filters[0] as AnyObject).value(forKey: "name") as? String
               == "gaussianBlur" {
            normalizeDesktopBlurRadiusEdges(backdrop)
            return backdrop
        }
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type,
              filterClass.responds(to: NSSelectorFromString("filterWithName:")),
              let filter = filterClass
                .perform(NSSelectorFromString("filterWithName:"),
                         with: "gaussianBlur")?
                .takeUnretainedValue() as? NSObject,
              filter.value(forKey: "name") as? String == "gaussianBlur"
        else {
            return nil
        }
        let radius = desktopBlurCoverArmed ? 0 : Self.desktopBlurHeldRadius
            * min(desktopBlurFraction / Self.desktopBlurHeldFraction, 1)
        filter.setValue(radius, forKey: "inputRadius")
        backdrop.filters = [filter]
        // Edge normalisation is set after mounting, on the
        // standing filter, and read back: set before mounting
        // it was dropped with the mount, which left the rim
        // sharp round the screen.
        normalizeDesktopBlurRadiusEdges(backdrop)
        guard (backdrop.value(forKeyPath: "filters.gaussianBlur.inputRadius")
                as? NSNumber)?.doubleValue == Double(radius) else {
            desktopBlurView.effect = nil
            return nil
        }
        return backdrop
    }

    /// The gaussian kernel at the backdrop's rim: without
    /// edge normalisation it samples the nothing past the
    /// layer and the rim stands sharp and dark against the
    /// blurred desktop inside it -- the unblurred ring
    /// round the screen in the radius style. Normalised,
    /// the edge picture is extended into the kernel, as
    /// the system's own materials do; with the view
    /// overscanned past the glass the two together leave
    /// no rim on screen at all. Asked of the filter's own
    /// input keys first, so a system without the input
    /// simply keeps the overscan alone.
    private func normalizeDesktopBlurRadiusEdges(_ backdrop: CALayer) {
        guard let filter = backdrop.filters?.first as? NSObject,
              filter.responds(to: NSSelectorFromString("inputKeys")),
              (filter.value(forKey: "inputKeys") as? [String])?
                .contains("inputNormalizeEdges") == true else { return }
        // Unconditional, every ensure: a value read back true
        // on the model filter does not prove the mounted
        // backdrop kept it, and the set is one KVC write on
        // a layer already being rendered this breath.
        filter.setValue(true, forKey: "inputNormalizeEdges")
        _ = (filter.value(forKey: "inputNormalizeEdges") as? NSNumber)?
            .boolValue
    }

    /// `desktopBlurFraction` shown, in whichever style stands:
    /// gradual, the paused animator's fraction at alpha whole;
    /// system fade, the whole material at that share of alpha
    /// and no animator at all. Every door that writes the
    /// fraction shows it through here, so the style is read in
    /// one place and switching it in Settings is answered by
    /// the next door that stands the layer up.
    private func renderDesktopBlur() {
        // Slept under a settled cover it stays hidden whatever
        // re-renders it; the doors that show it clear the sleep
        // first (see `desktopBlurSlept`).
        desktopBlurView.isHidden = desktopBlurSlept
        if Self.isLowPower {
            desktopBlurAnimator?.stopAnimation(true)
            desktopBlurAnimator = nil
            desktopBlurView.effect = nil
            if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
            return
        }
        if desktopBlurRadiusActive {
            desktopBlurAnimator?.stopAnimation(true)
            desktopBlurAnimator = nil
            if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
            guard desktopBlurFraction > 0 else {
                desktopBlurView.effect = nil
                return
            }
            guard let backdrop = ensureDesktopBlurRadiusFilter() else {
                // The private route is missing here; the radius
                // style stands no blur rather than falling back
                // to another style the user did not pick -- the
                // fade style is its own Settings option.
                desktopBlurView.effect = nil
                return
            }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            backdrop.setValue(desktopBlurCoverArmed ? 0 : Self.desktopBlurHeldRadius
                                * min(desktopBlurFraction
                                        / Self.desktopBlurHeldFraction, 1),
                              forKeyPath: "filters.gaussianBlur.inputRadius")
            CATransaction.commit()
            return
        }
        if Self.desktopBlurSystemFade {
            desktopBlurAnimator?.stopAnimation(true)
            desktopBlurAnimator = nil
            if desktopBlurFraction > 0 {
                // A fresh effect object every render (the exit's
                // ticks included) remade the backdrop each time;
                // the standing material is left whole.
                if desktopBlurView.effect == nil {
                    desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
                }
                desktopBlurView.alpha = desktopBlurCoverArmed ? 0
                    : min(desktopBlurFraction / Self.desktopBlurHeldFraction, 1)
            } else {
                desktopBlurView.effect = nil
                if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
            }
            return
        }
        if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
        if desktopBlurFraction > 0 || desktopBlurTravel != nil {
            if desktopBlurAnimator == nil { rebuildDesktopBlurAnimator() }
            if let animator = desktopBlurAnimator,
               abs(animator.fractionComplete - desktopBlurFraction) > 0.0001 {
                animator.fractionComplete = desktopBlurFraction
            }
        }
    }

    /// The spring-back's door: the bounded follow from
    /// began is called off before the system gives the
    /// root back, so no placement lands mid-spring and
    /// reparents the effect view round the returning
    /// picture (a move rebuilds the animator and
    /// resamples the backdrop for a frame). The layer
    /// itself stands exactly where and as it is; the
    /// next began re-places it before anything shrinks.
    func cancelDesktopBlurPlacementFollow() {
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = nil
    }

    /// The blur in or out, once. Asked for where it already
    /// stands — the pause haptic over a zoom blur, the cards
    /// over the pause's — it is only re-placed: the fade in
    /// flight or finished is never restarted, no second layer
    /// rises, and the material never changes, so the
    /// ground can only go soft once and then hold. The effect
    /// itself is animated, never the effect view's alpha, which
    /// is the one way a blur fades without popping.
    /// The clear layer stood over the root ahead of any need
    /// (an edge swipe's first move, blur setting off), and
    /// followed into the transition container on the same
    /// bounded clock, so a pause haptic a beat later finds it
    /// in place and its effect can actually travel.
    func warmDesktopBlur() {
        // The zoom-blur setting off, a cover blur slept under the
        // settled cover is not stood back up on the way home: it is
        // dropped whole in this breath and only the clear layer is
        // warmed, so opening and going home run no backdrop pass at
        // all and the desktop stays sharp. The cards' pinned ground
        // is not this setting's to take away and is left whole; a
        // pause from here still pins it as before.
        if !Self.zoomBlurEnabled, !desktopBlurPinned,
           desktopBlurForeignHost == nil, desktopBlurWanted {
            setDesktopBlur(false, duration: 0)
        }
        // An edge swipe's first move: the root is about to
        // show round the shrinking cover. A blur slept under
        // a settled cover stands back up in this breath,
        // before anything shrinks -- placed first, then woken,
        // so the reveal's first frame already carries the
        // standing effect instead of one built (or inserted)
        // after it; a blur already standing is left whole.
        if desktopBlurWanted {
            placeDesktopBlur()
            desktopBlurSlept = false
            if desktopBlurFraction > 0 {
                renderDesktopBlur()
            } else {
                desktopBlurView.isHidden = false
            }
            return
        }
        desktopBlurWarmed = true
        placeDesktopBlur()
        followDesktopBlurPlacement()
    }

    /// A still of the desktop itself, stood directly under
    /// this one live blur in the main window (the switcher's
    /// teardown shield). The blur stays the only effect and
    /// goes on sampling live; the still is content, not a
    /// blurred picture. False where the blur stands in some
    /// other host, so nothing is ever stood over the cover.
    @discardableResult
    func standStillUnderDesktopBlur(_ still: UIView, in window: UIWindow) -> Bool {
        guard desktopBlurView.superview === window else { return false }
        window.insertSubview(still, belowSubview: desktopBlurView)
        return true
    }

    /// The still put back directly under the blur, only where
    /// something actually displaced it -- UIKit giving the
    /// root back over it at a teardown, say. True where it
    /// had to move, so the caller can log it once; a still
    /// already in place costs two index reads and no move,
    /// so the backdrop is never made to resample for nothing.
    @discardableResult
    func reassertStillUnderDesktopBlur(_ still: UIView, in window: UIWindow) -> Bool {
        guard desktopBlurView.superview === window,
              let blurIndex = window.subviews.firstIndex(where: { $0 === desktopBlurView })
        else { return false }
        if still.superview === window,
           window.subviews.firstIndex(where: { $0 === still }) == blurIndex - 1 {
            return false
        }
        window.insertSubview(still, belowSubview: desktopBlurView)
        return true
    }

    /// The whole ground -- the opaque still and this one
    /// live blur directly over it -- moved to the BACK of
    /// the switcher's own view, for one tapped card's open.
    /// This is the card-tap flash's fix by construction,
    /// not by timing (2026-12-21, runs #87/#88 on device:
    /// the app's picture flashed round the growing card;
    /// the 30fps recording holds no whole frame of it --
    /// corners and video travel monotonically in all three
    /// taps, the dissolve itself flat in the two whose still
    /// was bright -- so the exposure lives between recorded
    /// frames, at the glass's own rate). The ground used to
    /// stand in the MAIN window, the very window SwiftUI
    /// presents the cover into: its transition container is
    /// inserted over still and blur both, on SwiftUI's and
    /// UIKit's clocks, and no guard of ours can promise to
    /// run between that insertion and the frame that
    /// composites it -- #87's 16ms clock could not, and
    /// #88's before-waiting observer ordered just ahead of
    /// Core Animation's commit could not either, because a
    /// presentation driven from a display link or from
    /// inside the commit itself lands after any observer
    /// ordered before it. The switcher's window stands a
    /// level above the main one, so a ground at its back is
    /// over the cover, the guest's remote scene, the traffic
    /// lights and the root whatever order the system puts
    /// them in, and under everything the switcher itself
    /// shows (dimming share, cards) exactly
    /// as it stood a window below -- same views, same
    /// geometry, same effect fraction, so the move itself
    /// changes no pixel. The animator is rebuilt at the
    /// standing fraction in the same transaction, as every
    /// reparent here already does; the blur goes on sampling
    /// the still directly under it, now in its own window.
    /// No new layer, no snapshot, no standing work: two
    /// reparents at the tap, and the blur's ordinary exit
    /// (or `returnDesktopGround` on a failed open) ends it.
    /// False, nothing moved, where the blur stands nowhere.
    @discardableResult
    func moveDesktopGround(still: UIView, toBackOf host: UIView) -> Bool {
        guard desktopBlurView.superview != nil else { return false }
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = nil
        desktopBlurForeignHost = host
        still.frame = host.bounds
        desktopBlurView.frame = desktopBlurFrame(in: host.bounds)
        host.insertSubview(desktopBlurView, at: 0)
        host.insertSubview(still, at: 0)
        if desktopBlurAnimator != nil { rebuildDesktopBlurAnimator() }
        return still.superview === host && desktopBlurView.superview === host
    }

    /// A failed card open puts the cards back, so the ground
    /// goes back where the switcher keeps it: the blur
    /// pinned at the main window's front, the still directly
    /// under it. The one door out of the foreign host beside
    /// the blur's own exit.
    func returnDesktopGround(still: UIView?, to window: UIWindow) {
        guard desktopBlurForeignHost != nil else { return }
        desktopBlurForeignHost = nil
        // Placement rebuilds the animator itself where it
        // actually moved the view; rebuilding again here tore
        // the effect down a second time in the same breath.
        placeDesktopBlur()
        if let still { _ = reassertStillUnderDesktopBlur(still, in: window) }
    }

    /// The desktop whole and OPAQUE, for the switcher's
    /// teardown shield: the wallpaper as it stands (its
    /// dimming and slight zoom included) with the root's
    /// still shrunk over it, on black. The root alone was
    /// run #59's shield, and read off the code it could not
    /// shield: the root's background is clear by design
    /// (the wallpaper is this layer, under it), so its
    /// snapshot is icons on transparency -- the frame UIKit
    /// reset the live root to full size, the blurred
    /// full-size desktop showed straight through every clear
    /// part of the still, dock glass and all, and the still
    /// only doubled the icons. Opaque, the teardown changes
    /// geometry genuinely unseen. The composite itself is
    /// never transformed (a shrunk wallpaper would show
    /// black at the edges); the root's still inside carries
    /// the shrink, and is handed back so the ground tap can
    /// spring that one home. Content under the one live
    /// blur, never a blurred picture, never a second effect.
    func makeDesktopStill(root: UIView, rootTransform: CGAffineTransform,
                          in window: UIWindow) -> (still: UIView, root: UIView, wallpaper: UIView?)? {
        guard let rootStill = root.snapshotView(afterScreenUpdates: false) else { return nil }
        let still = UIView(frame: window.bounds)
        still.backgroundColor = .black
        still.isOpaque = true
        still.isUserInteractionEnabled = false
        still.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // The wallpaper half is composed, not snapshotted:
        // this layer already holds the picture, its ground
        // and its dimming share, so a second full-screen
        // snapshot of them bought nothing the held image
        // does not say -- the root's snapshot above is the
        // one picture this still has to take. Same geometry
        // the snapshot stood at: the container's bounds
        // centred in the window, at the container's own
        // transform (a built-in cover's screen zoom above
        // all), the exit walking it home from there. The
        // dimming read off the presentation layer, so a
        // share mid-travel stands where the glass has it.
        let wallpaper = UIView()
        wallpaper.backgroundColor = container.backgroundColor
        wallpaper.isUserInteractionEnabled = false
        let wallpaperImage = UIImageView(image: image)
        wallpaperImage.contentMode = .scaleAspectFill
        wallpaperImage.clipsToBounds = true
        wallpaperImage.backgroundColor = imageView.backgroundColor
        wallpaperImage.frame = CGRect(origin: .zero, size: container.bounds.size)
        wallpaper.addSubview(wallpaperImage)
        let wallpaperDimming = UIView(frame: wallpaperImage.frame)
        wallpaperDimming.backgroundColor = .black
        wallpaperDimming.alpha = CGFloat(
            dimmingView.layer.presentation()?.opacity ?? Float(dimmingView.alpha))
        wallpaper.addSubview(wallpaperDimming)
        wallpaper.bounds = CGRect(origin: .zero, size: container.bounds.size)
        wallpaper.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        wallpaper.transform = container.transform
        still.addSubview(wallpaper)
        let wallpaperStill: UIView? = wallpaper
        rootStill.transform = .identity
        rootStill.bounds = CGRect(origin: .zero, size: window.bounds.size)
        rootStill.center = CGPoint(x: window.bounds.midX, y: window.bounds.midY)
        rootStill.isUserInteractionEnabled = false
        // A PLAIN wrapper carries the shrink, never the snapshot
        // view itself, and neither autoresizes (2026-12-20, the
        // ground tap still enlarging at once under one progress):
        // a _UISnapshotView is the system's view, flexible
        // autoresizing under a non-identity transform is
        // undefined, and any layout pass the tap provoked could
        // re-frame it full size before the exit's first tick.
        // A plain UIView at a fixed size is only ever where its
        // transform puts it.
        let wrapper = UIView(frame: window.bounds)
        wrapper.isUserInteractionEnabled = false
        wrapper.addSubview(rootStill)
        wrapper.transform = rootTransform
        still.addSubview(wrapper)
        // The wallpaper handed back too: it stands at the
        // container's own transform, and a built-in cover
        // holds that at the screen zoom (1.04) while the live
        // layer comes back to 1.0 under the cards -- the
        // switcher's exit walks this copy home on its one
        // progress, or the swap at the end shrinks the whole
        // wallpaper four percent in a single frame.
        return (still, wrapper, wallpaperStill)
    }

    // MARK: The open folder's blur, inside the root

    /// The folder's backdrop view standing in the root, handed
    /// over as it is made so this layer can walk its fraction
    /// beside the desktop blur's. A view replacing another (the
    /// folder's content rebuilt under it) takes the standing
    /// fraction over whole, so the swap changes no pixel.
    func registerFolderBlur(_ view: UIVisualEffectView, dim: UIView) {
        if folderBlurView !== view {
            folderBlurAnimator?.stopAnimation(true)
            folderBlurAnimator = nil
        }
        folderBlurView = view
        folderBlurDimView = dim
        applyFolderBlurFraction()
    }

    /// The folder's view gone: its blur and any travel of its
    /// own go with it, and nothing here remembers a folder
    /// standing that no longer does.
    func unregisterFolderBlur(_ view: UIVisualEffectView) {
        guard folderBlurView === view else { return }
        folderBlurAnimator?.stopAnimation(true)
        folderBlurAnimator = nil
        folderBlurView = nil
        folderBlurDimView = nil
        folderBlurShown = false
        folderBlurTravel = nil
        folderBlurFraction = 0
        stopBlurLinkIfIdle()
    }

    /// The folder opening or closing, as its backdrop reports
    /// it: the blur travels in or out on the folder zoom's own
    /// clock (0.42s, `HomeDesign.folderZoom`), from whatever
    /// share stands -- a folder reopened mid-close takes its
    /// blur back up from there, never from nothing. Where the
    /// over-root layer already stands (the cards over a folder
    /// that opens behind them), the folder's share is whatever
    /// that layer has not taken, by the sum at `folderBlurShown`.
    func setFolderBlur(shown: Bool) {
        guard shown != folderBlurShown else { return }
        folderBlurShown = shown
        if shown, desktopBlurFraction > 0 || desktopBlurPinned {
            syncFolderBlurWithDesktopBlur()
        } else {
            travelFolderBlur(to: shown ? Self.desktopBlurHeldFraction : 0,
                             duration: 0.42)
        }
    }

    /// A cover stands settled full-screen over the desktop
    /// -- a maximized guest's, or a kept built-in/plugin
    /// screen's at its settling: the over-root blur sleeps
    /// hidden, effect and animator standing whole at the
    /// held fraction, so no backdrop pass runs under a
    /// screen nobody can see through and the edge swipe's
    /// first move (`warmDesktopBlur` or
    /// `setDesktopBlur(true)`), a code dismissal's warm and
    /// the cards' pin/scrub only unhide it in their own
    /// first breath, before the root shows again --
    /// destroying the effect here made that breath rebuild
    /// it in the reveal's frame, sharp desktop first, blur
    /// the frame after. The folder's own material is not
    /// slept: it stands inside the root the zoom shrinks,
    /// and sleeping it left the folder sharp when a swipe
    /// slid back into it.
    func sleepDesktopBlurForCover() {
        guard desktopBlurWanted, !desktopBlurPinned,
              desktopBlurForeignHost == nil else { return }
        // Turned off while the cover stood (in Settings itself, say):
        // nothing is remembered to stand back up on the way home.
        guard Self.zoomBlurEnabled else {
            setDesktopBlur(false, duration: 0)
            return
        }
        desktopBlurTravel = nil
        desktopBlurCoverArmed = false
        desktopBlurFadeCoordinator = nil
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = nil
        desktopBlurFraction = Self.desktopBlurHeldFraction
        // Shown at the held fraction first, then hidden in
        // the same transaction: what wakes is already right.
        renderDesktopBlur()
        desktopBlurSlept = true
        desktopBlurView.isHidden = true
        syncFolderBlurWithDesktopBlur()
        stopBlurLinkIfIdle()
    }

    /// The folder's share walked to `target`, the same way the
    /// desktop blur's is: the fraction is the truth, a paused
    /// animator only shows it, the shared bounded link walks
    /// it, and an interrupted travel is taken over where it
    /// stands.
    private func travelFolderBlur(to target: CGFloat, duration: TimeInterval) {
        if Self.isLowPower {
            folderBlurTravel = nil
            folderBlurFraction = target
            applyFolderBlurFraction()
            stopBlurLinkIfIdle()
            return
        }
        let distance = abs(target - folderBlurFraction)
        guard distance > 0.001 else {
            folderBlurTravel = nil
            folderBlurFraction = target
            applyFolderBlurFraction()
            stopBlurLinkIfIdle()
            return
        }
        let scaled = max(duration * Double(distance / Self.desktopBlurHeldFraction), 0.08)
        folderBlurTravel = (folderBlurFraction, target, CACurrentMediaTime(), scaled)
        blurLastTick = nil
        applyFolderBlurFraction()
        ensureBlurLink()
    }

    /// The folder's share set to whatever the over-root layer
    /// has not taken, so the two always sum to the held share
    /// over the desktop (see `folderBlurShown`). Called on
    /// every change of the over-root fraction while a folder
    /// stands: its travel's ticks, the peek scrub, the cards'
    /// exit and its clearing. No travel of the folder's own
    /// runs beside it.
    private func syncFolderBlurWithDesktopBlur() {
        guard folderBlurShown else { return }
        folderBlurTravel = nil
        folderBlurFraction = min(max(Self.desktopBlurHeldFraction - desktopBlurFraction, 0),
                                 Self.desktopBlurHeldFraction)
        applyFolderBlurFraction()
    }

    /// `folderBlurFraction` shown on the folder's view: the
    /// same paused-animator material as the desktop blur's, at
    /// the folder's share, and the dimming share in step with
    /// it. Nothing at a fraction of nothing -- effect nil, dim
    /// clear, no backdrop pass standing over the desktop.
    private func applyFolderBlurFraction() {
        guard let view = folderBlurView else { return }
        folderBlurDimView?.alpha = HomeDesign.folderDim
            * min(folderBlurFraction / Self.desktopBlurHeldFraction, 1)
        if Self.isLowPower {
            folderBlurAnimator?.stopAnimation(true)
            folderBlurAnimator = nil
            view.effect = nil
            return
        }
        guard folderBlurFraction > 0 else {
            folderBlurAnimator?.stopAnimation(true)
            folderBlurAnimator = nil
            view.effect = nil
            return
        }
        if folderBlurAnimator == nil {
            view.effect = nil
            let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak view] in
                view?.effect = UIBlurEffect(style: .systemUltraThinMaterial)
            }
            animator.pausesOnCompletion = true
            animator.pauseAnimation()
            folderBlurAnimator = animator
        }
        folderBlurAnimator?.fractionComplete = folderBlurFraction
    }

    /// The paused animator that shows `desktopBlurFraction`,
    /// built fresh from a clear effect every time: the one
    /// public way to hold a material short of whole, and to
    /// show an exact fraction again after a reparent took
    /// the old animations. Linear, because the easing is in
    /// the travel that walks the fraction, never in two
    /// places. `pauseAnimation` on the fresh animator runs
    /// its block and stands it paused, so the fraction set
    /// next is what the glass gets. It never runs the travel
    /// itself: a running animator's clock is not the
    /// desktop zoom's, its fraction would have to be read
    /// back at every takeover, and rebuilding it mid-travel
    /// would restart the backdrop pass the eye is watching.
    private func rebuildDesktopBlurAnimator() {
        if Self.desktopBlurSystemFade || desktopBlurRadiusActive {
            renderDesktopBlur(); return
        }
        if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
        desktopBlurAnimator?.stopAnimation(true)
        desktopBlurAnimator = nil
        desktopBlurView.effect = nil
        guard desktopBlurFraction > 0 || desktopBlurTravel != nil else { return }
        let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { [weak self] in
            self?.desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        animator.pausesOnCompletion = true
        animator.pauseAnimation()
        animator.fractionComplete = desktopBlurFraction
        desktopBlurAnimator = animator
    }

    /// The fraction walked to `target`, from wherever it
    /// stands this instant -- a travel interrupted (the
    /// pause taken back, the flash's own clock, a close over
    /// a fade in) is taken over at its current share, never
    /// restarted and never snapped. The duration asked for
    /// is the whole clear-to-held travel's, scaled to the
    /// share actually left, so a short remainder is not
    /// stretched slow. Eased both ways as the desktop zoom
    /// and the search pull read, so the blur and the
    /// wallpaper under it enlarge on the same curve instead
    /// of the blur arriving on a straight line of its own.
    /// The link is bounded by the travel itself: it dies
    /// the frame the fraction lands, and a held blur costs
    /// the one backdrop pass it always cost and a paused
    /// animator, nothing per frame of ours. An animator
    /// already standing is kept -- only a travel from
    /// nothing builds one -- so starting a travel never
    /// tears the backdrop down and rebuilds it first.
    private func travelDesktopBlur(to target: CGFloat, duration: TimeInterval) {
        if Self.isLowPower {
            desktopBlurTravel = nil
            desktopBlurFadeGeneration += 1
            if target == 0 {
                clearDesktopBlur()
            } else {
                desktopBlurFraction = target
                renderDesktopBlur()
                syncFolderBlurWithDesktopBlur()
                stopBlurLinkIfIdle()
            }
            return
        }
        if Self.desktopBlurSystemFade {
            travelDesktopBlurFade(to: target, duration: duration)
            return
        }
        if desktopBlurRadiusActive {
            travelDesktopBlurRadius(to: target, duration: duration)
            return
        }
        if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
        let distance = abs(target - desktopBlurFraction)
        guard distance > 0.001 else {
            desktopBlurTravel = nil
            if target == 0 {
                clearDesktopBlur()
            } else {
                desktopBlurFraction = target
                if desktopBlurAnimator == nil { rebuildDesktopBlurAnimator() }
                desktopBlurAnimator?.fractionComplete = target
                syncFolderBlurWithDesktopBlur()
            }
            stopBlurLinkIfIdle()
            return
        }
        let scaled = max(duration * Double(distance / Self.desktopBlurHeldFraction), 0.08)
        desktopBlurTravel = (desktopBlurFraction, target, CACurrentMediaTime(), scaled)
        blurLastTick = nil
        if desktopBlurAnimator == nil { rebuildDesktopBlurAnimator() }
        ensureBlurLink()
    }

    /// The radius travel, at the doors with no transition to
    /// ride (the pause, the cards, the flash): the radius
    /// animated by a plain system animation from wherever the
    /// glass has it, the fraction set to its target in this
    /// breath as the fade's is, a folder behind walking to
    /// the complement on the same clock. Where the private
    /// route is missing the gradual travel takes the same
    /// door instead.
    private func travelDesktopBlurRadius(to target: CGFloat,
                                         duration: TimeInterval) {
        desktopBlurCoverArmed = false
        desktopBlurTravel = nil
        stopBlurLinkIfIdle()
        desktopBlurFadeGeneration += 1
        let generation = desktopBlurFadeGeneration
        if target == 0, desktopBlurFraction <= 0 {
            clearDesktopBlur()
            return
        }
        guard let backdrop = ensureDesktopBlurRadiusFilter() else {
            travelDesktopBlur(to: target, duration: duration)
            return
        }
        desktopBlurFraction = target
        desktopBlurAnimator?.stopAnimation(true)
        desktopBlurAnimator = nil
        if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
        if folderBlurShown {
            travelFolderBlur(
                to: min(max(Self.desktopBlurHeldFraction - target, 0),
                        Self.desktopBlurHeldFraction),
                duration: duration)
        }
        let radius = Self.desktopBlurHeldRadius
            * min(target / Self.desktopBlurHeldFraction, 1)
        UIView.animate(withDuration: max(duration, 0.08), delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction,
                                 .curveEaseInOut]) {
            backdrop.setValue(radius,
                              forKeyPath: "filters.gaussianBlur.inputRadius")
        } completion: { [weak self] _ in
            guard let self, generation == desktopBlurFadeGeneration,
                  target == 0, !desktopBlurWanted else { return }
            clearDesktopBlur()
        }
    }

    /// The system-fade travel: the whole material stands and a
    /// plain system animation fades its alpha, composited by
    /// the GPU with no link and no sampling of ours. The
    /// fraction is set to its target in this breath -- it is
    /// the share the layer is travelling to, which is what a
    /// takeover, a pin or the exit reads -- and a folder
    /// standing behind walks its own share to the complement
    /// on the same clock, so the desktop's sum holds. A fade
    /// to nothing clears whole on completion, unless a newer
    /// travel took the layer over meanwhile.
    private func travelDesktopBlurFade(to target: CGFloat, duration: TimeInterval) {
        desktopBlurCoverArmed = false
        desktopBlurTravel = nil
        stopBlurLinkIfIdle()
        desktopBlurFadeGeneration += 1
        let generation = desktopBlurFadeGeneration
        let from: CGFloat = desktopBlurView.layer.presentation()
            .map { CGFloat($0.opacity) } ?? desktopBlurView.alpha
        desktopBlurFraction = target
        desktopBlurAnimator?.stopAnimation(true)
        desktopBlurAnimator = nil
        if folderBlurShown {
            travelFolderBlur(
                to: min(max(Self.desktopBlurHeldFraction - target, 0),
                        Self.desktopBlurHeldFraction),
                duration: duration)
        }
        guard target > 0 || desktopBlurView.superview != nil else {
            clearDesktopBlur()
            return
        }
        if desktopBlurView.effect == nil {
            desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        desktopBlurView.alpha = from
        let scaled = max(duration, 0.08)
        UIView.animate(withDuration: scaled, delay: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction,
                                 .curveEaseInOut]) { [weak self] in
            self?.desktopBlurView.alpha =
                target > 0 ? min(target / Self.desktopBlurHeldFraction, 1) : 0
        } completion: { [weak self] _ in
            guard let self, generation == desktopBlurFadeGeneration,
                  target == 0, !desktopBlurWanted else { return }
            clearDesktopBlur()
        }
    }

    /// The one bounded link both blur travels walk on -- the
    /// desktop blur's and the folder's, which never need two
    /// clocks: where they move together the folder's share is
    /// set from the desktop's on the same tick, and where only
    /// one moves the other simply has no travel standing.
    private func ensureBlurLink() {
        guard blurLink == nil else { return }
        let linkTarget = DesktopBlurLinkTarget()
        linkTarget.tick = { [weak self] in MainActor.assumeIsolated { self?.blurTick() } }
        let link = CADisplayLink(target: linkTarget, selector: #selector(DesktopBlurLinkTarget.fire))
        link.add(to: .main, forMode: .common)
        blurLinkTarget = linkTarget
        blurLink = link
    }

    /// The link dies the frame no travel stands on it, and
    /// only then: clearing the desktop blur must not strand a
    /// folder blur still travelling out under it.
    private func stopBlurLinkIfIdle() {
        guard desktopBlurTravel == nil, folderBlurTravel == nil else { return }
        blurLink?.invalidate()
        blurLink = nil
        blurLinkTarget = nil
    }

    /// One frame of either travel. At the end of both the
    /// link dies; a desktop blur travelled to nothing leaves
    /// the hierarchy whole (animator stopped, effect nil), and
    /// one travelled to the held share stands paused there
    /// until it is asked down -- no resident link, no timer,
    /// no polling.
    private func blurTick() {
        // A main-thread stall is never repaid in one frame:
        // the release captures the screen and builds the
        // cards on this thread while the clock runs (#68
        // frames: one recorded frame repeated whole, then
        // the dock's gradient halved at once, 2.02 to 1.04
        // -- the blur snapping soft on the release). Any
        // gap past 25ms moves each travel's start forward by
        // the excess, so the ramps resume from the fractions
        // last shown and end that much later. The fractions
        // alone; no geometry, no card, no new link.
        let now = CACurrentMediaTime()
        if let last = blurLastTick, now - last > 0.025 {
            let excess = (now - last) - 0.025
            if var travel = desktopBlurTravel {
                travel.began += excess
                desktopBlurTravel = travel
            }
            if var travel = folderBlurTravel {
                travel.began += excess
                folderBlurTravel = travel
            }
        }
        blurLastTick = now
        // Ease in and out, the search pull's own feel: slow
        // off the sharp desktop, slow onto the ground, so
        // neither end has an edge to catch the eye.
        func easedFraction(from: CGFloat, to: CGFloat,
                           began: CFTimeInterval, duration: TimeInterval)
            -> (fraction: CGFloat, done: Bool) {
            let raw = min(max((now - began) / duration, 0), 1)
            let eased = raw < 0.5 ? 2 * raw * raw : 1 - pow(-2 * raw + 2, 2) / 2
            return (from + (to - from) * CGFloat(eased), raw >= 1)
        }
        if let travel = desktopBlurTravel {
            let step = easedFraction(from: travel.from, to: travel.to,
                                     began: travel.began, duration: travel.duration)
            desktopBlurFraction = step.fraction
            renderDesktopBlur()
            // The folder's share follows on this same tick, so
            // the desktop under both places never carries more
            // or less than the held share between frames.
            syncFolderBlurWithDesktopBlur()
            if step.done {
                desktopBlurTravel = nil
                desktopBlurFraction = travel.to
                if travel.to == 0 {
                    clearDesktopBlur()
                } else {
                    renderDesktopBlur()
                    syncFolderBlurWithDesktopBlur()
                }
            }
        }
        if let travel = folderBlurTravel {
            let step = easedFraction(from: travel.from, to: travel.to,
                                     began: travel.began, duration: travel.duration)
            folderBlurFraction = step.fraction
            if step.done {
                folderBlurTravel = nil
                folderBlurFraction = travel.to
            }
            applyFolderBlurFraction()
        }
        stopBlurLinkIfIdle()
    }

    /// No over-root blur at all: animator stopped and let go,
    /// effect nil, view out. The only exit, so no paused
    /// animator or backdrop pass outlives the ground it was
    /// for. A folder standing behind it takes its whole share
    /// back in the same breath, by the sum at `folderBlurShown`.
    private func clearDesktopBlur() {
        desktopBlurCoverArmed = false
        desktopBlurFadeCoordinator = nil
        desktopBlurFadeGeneration += 1
        desktopBlurTravel = nil
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = nil
        desktopBlurAnimator?.stopAnimation(true)
        desktopBlurAnimator = nil
        desktopBlurFraction = 0
        desktopBlurForeignHost = nil
        desktopBlurSlept = false
        desktopBlurView.isHidden = false
        desktopBlurView.effect = nil
        if desktopBlurView.alpha != 1 { desktopBlurView.alpha = 1 }
        desktopBlurView.removeFromSuperview()
        syncFolderBlurWithDesktopBlur()
        stopBlurLinkIfIdle()
    }

    /// The peek scrub's share of the one blur layer: the
    /// finger's progress, written straight to the paused
    /// animator's fraction. No travel, no link, no second
    /// material; the commit pins this same layer and fades
    /// the remainder, a cancel asks it down as before.
    func scrubDesktopBlur(progress: CGFloat) {
        // The peek stands over the folder whole, panel
        // included, so unlike a zoom door it raises this layer
        // over a standing folder too; the folder's share
        // follows the scrub down by the same amount, and a
        // cancel asks this layer down and walks it back up.
        let clamped = min(max(progress, 0), 1)
        if !desktopBlurWanted { desktopBlurGeneration += 1 }
        desktopBlurWanted = true
        desktopBlurSlept = false
        desktopBlurCoverArmed = false
        desktopBlurTravel = nil
        stopBlurLinkIfIdle()
        placeDesktopBlur()
        guard desktopBlurView.superview != nil else { return }
        desktopBlurFadeGeneration += 1
        desktopBlurFraction = clamped * Self.desktopBlurHeldFraction
        renderDesktopBlur()
        syncFolderBlurWithDesktopBlur()
        stopBlurLinkIfIdle()
    }

    func setDesktopBlur(_ shown: Bool, duration: TimeInterval = 0.32,
                        followPlacement: Bool = true) {
        if shown, folderBlurShown, !desktopBlurPinned {
            // Already answered: the folder's own layer blurs
            // the desktop the zoom is shrinking, inside the
            // root, overscan and all. Raising this layer over
            // it would blur that shrunken block a second time
            // against the wallpaper round it once. The cards
            // pin first and still raise, their ground standing
            // over the folder whole. A blur slept under the
            // cover over that folder is the exception: the
            // folder's share was synced to nothing against its
            // held fraction, so it wakes where it stands or
            // the returning desktop is sharp under both.
            if desktopBlurSlept {
                placeDesktopBlur()
                desktopBlurSlept = false
                renderDesktopBlur()
            }
            return
        }
        if shown {
            let already = desktopBlurWanted
            desktopBlurWanted = true
            desktopBlurSlept = false
            if !already { desktopBlurGeneration += 1 }
            placeDesktopBlur()
            if followPlacement { followDesktopBlurPlacement() }
            guard desktopBlurView.superview != nil else { return }
            // Asked for where it already stands or is already
            // travelling -- the pause over a zoom blur, the
            // cards pinning the pause's own fade -- the travel
            // is left exactly as it is: pinning takes it over,
            // it does not finish it, restart it or snap it.
            // That snap, by reparent, was run #59's sudden
            // layer; the fraction is logged so one device log
            // says what the pin found.
            if already {
                // Armed for a cover whose alongside has not
                // driven it yet: the cover state's re-ask
                // places it and nothing more. Rendering the
                // fraction here -- set to its target when the
                // arm was laid -- stood the whole deep blur
                // over the desktop before the app opened.
                if desktopBlurCoverArmed { return }
                // Slept under a settled cover, the effect
                // stands back up at the remembered fraction
                // in this breath; standing or travelling, it
                // is left exactly as it is.
                if desktopBlurTravel == nil, desktopBlurFraction > 0 {
                    renderDesktopBlur()
                }
                return
            }
            if duration <= 0 {
                desktopBlurFadeGeneration += 1
                desktopBlurTravel = nil
                desktopBlurFraction = Self.desktopBlurHeldFraction
                renderDesktopBlur()
                syncFolderBlurWithDesktopBlur()
                stopBlurLinkIfIdle()
                return
            }
            // From the fraction standing (nothing, from the
            // clear warmed layer; a share, where a fade out
            // is taken back) to the held share, on the
            // caller's clock. No runloop of grace needed any
            // more: the animator stands paused at the current
            // fraction in this transaction, inserted this
            // breath or not, and the link walks it from there.
            travelDesktopBlur(to: Self.desktopBlurHeldFraction, duration: duration)
            return
        }
        let was = desktopBlurWanted
        let wasWarmed = desktopBlurWarmed && !was
        desktopBlurWanted = false
        desktopBlurWarmed = false
        desktopBlurPinned = false
        desktopBlurGeneration += 1
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = nil
        guard desktopBlurView.superview != nil else { clearDesktopBlur(); return }
        // Asked down where it is already going down (the cover's
        // state after the driver's own close): the fade in flight
        // finishes, never cut short by the second ask.
        if !was, duration > 0 {
            // Only the clear warmed layer can be standing here,
            // or a fade out already travelling, which the link
            // is walking to nothing on its own.
            if wasWarmed, desktopBlurTravel == nil { clearDesktopBlur() }
            return
        }
        if duration <= 0 {
            clearDesktopBlur()
            return
        }
        travelDesktopBlur(to: 0, duration: duration)
    }

    /// The cards' ground, taken over without a seam: the layer
    /// the haptic raised, pinned to the front of the main window
    /// so the cover's teardown under the cards cannot carry it
    /// off, its effect exactly as it stood. Only where no blur
    /// stands at all (a door that never paused) does it fade in
    /// here, on the entrance's own clock.
    func pinDesktopBlurForSwitcher(duration: TimeInterval) {
        let wasWanted = desktopBlurWanted
        // The cards' ground stands now, not at a cover's
        // alongside: an armed clear layer is raised by the
        // pin's own travel below, never left clear under
        // the cards.
        if desktopBlurCoverArmed {
            // Clear on the glass: the pin's travel starts
            // from nothing, as a door that never paused.
            desktopBlurCoverArmed = false
            desktopBlurWanted = false
            desktopBlurFraction = 0
        }
        desktopBlurPinned = true
        setDesktopBlur(true, duration: duration)
        // A peek scrub may have left the layer at the
        // finger's share with no travel running; the cards'
        // ground is the held share, travelled on the
        // entrance's clock. A travel already in flight --
        // including the one `setDesktopBlur` just began for
        // a door that never paused -- is left exactly as it
        // is, never restarted in the same breath.
        if wasWanted, desktopBlurTravel == nil,
           desktopBlurFraction < Self.desktopBlurHeldFraction - 0.01 {
            travelDesktopBlur(to: Self.desktopBlurHeldFraction, duration: duration)
        }
        // No second placement: `setDesktopBlur` above already
        // placed it pinned at the window's front, and placing
        // again in the same breath only re-read the hierarchy.
    }

    /// A cover gone under the cards, the root given back to the
    /// window wherever the system put it: the same layer put
    /// back over it, its effect exactly as it stood.
    func reassertDesktopBlur() {
        placeDesktopBlur()
    }

    /// The switcher's unified exit takes the blur over: no
    /// travel or link of this layer's runs beside it, and the
    /// fraction standing is handed back so cards, blur and
    /// desktop can share one progress (HomeAppSwitcher).
    func takeDesktopBlurForExit() -> CGFloat {
        desktopBlurWanted = false
        desktopBlurWarmed = false
        desktopBlurPinned = false
        desktopBlurGeneration += 1
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = nil
        desktopBlurTravel = nil
        stopBlurLinkIfIdle()
        return desktopBlurView.superview != nil ? desktopBlurFraction : 0
    }

    /// One tick of that exit; nothing clears the layer whole,
    /// the same only exit as every other door.
    func showDesktopBlurExitFraction(_ fraction: CGFloat) {
        guard fraction > 0.001 else { clearDesktopBlur(); return }
        desktopBlurSlept = false
        desktopBlurFadeGeneration += 1
        desktopBlurFraction = fraction
        renderDesktopBlur()
        // Back to a standing folder, its share returns on the
        // exit's own progress: the desktop stays at the held
        // share the whole way home, only the panel sharpens.
        syncFolderBlurWithDesktopBlur()
    }

    /// Nothing behind the desktop: the same layer flashed once
    /// with the two taps and gone — no window of its own, no
    /// second material. A blur already standing, the folder's
    /// included, is left whole,
    /// and one raised for real in between is never taken down
    /// by the flash's own clock.
    func flashDesktopBlur() {
        guard !Self.isLowPower, !desktopBlurWanted, !folderBlurShown else { return }
        setDesktopBlur(true, duration: 0.14)
        let generation = desktopBlurGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard desktopBlurGeneration == generation else { return }
            setDesktopBlur(false, duration: 0.18)
        }
    }

    /// A rebound settled, the cover standing again: the
    /// ground returns to whatever that cover asks for --
    /// blurred where the setting allows, the plain desktop
    /// where not. No placement follow: the root is already
    /// back where the system put it, and the bounded
    /// follow this used to re-arm (60/200/500ms after the
    /// landing) only reparented the effect view round a
    /// settled cover, rebuilding its animator for a frame.
    /// The next swipe's began places and follows it again
    /// before anything shrinks.
    func restoreDesktopBlurForCover() {
        // Off, the cover stands full-screen again and the blur goes
        // at once behind it: no fade, no backdrop pass on the way.
        setDesktopBlur(Self.zoomBlurEnabled,
                       duration: Self.zoomBlurEnabled ? 0.24 : 0,
                       followPlacement: false)
    }

    /// Before the state that raises a cover, never after it: the
    /// layer stood over the desktop in the same breath, so the
    /// zoom opens over a ground already going soft, and the
    /// placement checks that follow carry it into whatever
    /// container the system moves the root to. Said plainly:
    /// while a cover stands settled the desktop is off the glass
    /// and the layer shows nothing, which is right; an edge
    /// dismissal gives the root back and the driver's first move
    /// re-places the layer over it.
    func prepareDesktopBlurForCover() {
        guard Self.zoomBlurEnabled else { return }
        // System fade and radius: placed and clear, raised
        // only by the cover transition's alongside block
        // (`desktopBlurCoverArmed`). A plain-clock travel
        // started here ran ahead of a guest whose launch
        // took a beat, and the desktop stood deep-blurred
        // before its picture grew. Gradual keeps its travel:
        // its fraction is the truth a re-ask renders, so it
        // cannot snap whole the way the fade's alpha did.
        // A folder standing, or a blur already standing for
        // the pause or the cards, is left exactly as it is,
        // as `setDesktopBlur` leaves both.
        guard Self.desktopBlurSystemFade || desktopBlurRadiusActive,
              !desktopBlurWanted, !folderBlurShown,
              !desktopBlurPinned, desktopBlurForeignHost == nil,
              !Self.isLowPower else {
            setDesktopBlur(true, duration: 0.38)
            return
        }
        desktopBlurWanted = true
        desktopBlurSlept = false
        desktopBlurGeneration += 1
        desktopBlurCoverArmed = true
        desktopBlurFraction = Self.desktopBlurHeldFraction
        placeDesktopBlur()
        followDesktopBlurPlacement()
        renderDesktopBlur()
        syncFolderBlurWithDesktopBlur()
    }

    /// The same doors, for callers the compiler cannot prove are
    /// on the main actor — the switcher's plain enum above all,
    /// whose direct reach for this @MainActor layer's `shared`
    /// is what run #48 failed to compile on. Every one of them
    /// runs on the main thread by construction (a gesture, a
    /// view controller, the desktop's edge), so the isolation
    /// is assumed, never hopped: a blur that arrived a runloop
    /// later would miss the haptic it belongs to.
    nonisolated static var desktopBlurIsShown: Bool {
        MainActor.assumeIsolated { shared.desktopBlurIsShown }
    }

    nonisolated static func setDesktopBlur(_ shown: Bool, duration: TimeInterval) {
        MainActor.assumeIsolated { shared.setDesktopBlur(shown, duration: duration) }
    }

    nonisolated static func scrubDesktopBlur(progress: CGFloat) {
        MainActor.assumeIsolated { shared.scrubDesktopBlur(progress: progress) }
    }

    nonisolated static func pinDesktopBlurForSwitcher(duration: TimeInterval) {
        MainActor.assumeIsolated { shared.pinDesktopBlurForSwitcher(duration: duration) }
    }

    /// The wallpaper and the one blur layer: the only views of
    /// ours a cover quarantine (HomeAppSwitcher) must never hide.
    /// (The still is exempted by name there; it is the
    /// switcher's own view, not this layer's.)
    nonisolated static var coverHidingExemptViews: [UIView] {
        MainActor.assumeIsolated { [shared.container, shared.desktopBlurView] }
    }

    nonisolated static func sleepDesktopBlurForCover() {
        MainActor.assumeIsolated { shared.sleepDesktopBlurForCover() }
    }

    nonisolated static func warmDesktopBlur() {
        MainActor.assumeIsolated { shared.warmDesktopBlur() }
    }

    @discardableResult
    nonisolated static func standStillUnderDesktopBlur(_ still: UIView, in window: UIWindow) -> Bool {
        MainActor.assumeIsolated { shared.standStillUnderDesktopBlur(still, in: window) }
    }

    @discardableResult
    nonisolated static func reassertStillUnderDesktopBlur(_ still: UIView, in window: UIWindow) -> Bool {
        MainActor.assumeIsolated { shared.reassertStillUnderDesktopBlur(still, in: window) }
    }

    @discardableResult
    nonisolated static func moveDesktopGround(still: UIView, toBackOf host: UIView) -> Bool {
        MainActor.assumeIsolated { shared.moveDesktopGround(still: still, toBackOf: host) }
    }

    nonisolated static func returnDesktopGround(still: UIView?, to window: UIWindow) {
        MainActor.assumeIsolated { shared.returnDesktopGround(still: still, to: window) }
    }

    nonisolated static func makeDesktopStill(root: UIView, rootTransform: CGAffineTransform,
                                              in window: UIWindow) -> (still: UIView, root: UIView, wallpaper: UIView?)? {
        MainActor.assumeIsolated {
            shared.makeDesktopStill(root: root, rootTransform: rootTransform, in: window)
        }
    }

    nonisolated static func cancelDesktopBlurPlacementFollow() {
        MainActor.assumeIsolated { shared.cancelDesktopBlurPlacementFollow() }
    }

    nonisolated static func noteCoverTransition(
        _ coordinator: UIViewControllerTransitionCoordinator?,
        cover: AnyObject? = nil,
        screenID: String? = nil
    ) {
        MainActor.assumeIsolated {
            shared.noteCoverTransition(coordinator, cover: cover, screenID: screenID)
        }
    }

    nonisolated static func noteCoverDismissal(
        _ coordinator: UIViewControllerTransitionCoordinator?,
        cover: AnyObject? = nil,
        screenID: String? = nil
    ) {
        MainActor.assumeIsolated {
            shared.noteCoverDismissal(coordinator, cover: cover, screenID: screenID)
        }
    }

    nonisolated static func notePendingCoverCompletion(_ work: @escaping @MainActor () -> Void) {
        MainActor.assumeIsolated { shared.notePendingCoverCompletion(work) }
    }

    nonisolated static func takeDesktopBlurForExit() -> CGFloat {
        MainActor.assumeIsolated { shared.takeDesktopBlurForExit() }
    }

    nonisolated static func showDesktopBlurExitFraction(_ fraction: CGFloat) {
        MainActor.assumeIsolated { shared.showDesktopBlurExitFraction(fraction) }
    }

    nonisolated static func reassertDesktopBlur() {
        MainActor.assumeIsolated { shared.reassertDesktopBlur() }
    }

    nonisolated static func flashDesktopBlur() {
        MainActor.assumeIsolated { shared.flashDesktopBlur() }
    }

    nonisolated static func restoreDesktopBlurForCover() {
        MainActor.assumeIsolated { shared.restoreDesktopBlurForCover() }
    }

    nonisolated static func prepareDesktopBlurForCover() {
        MainActor.assumeIsolated { shared.prepareDesktopBlurForCover() }
    }

    /// The wallpaper's enlargement set at once, for the doors with no
    /// transition to ride: seeding it as the Home Screen appears, and
    /// standing it back at rest under the cards when a cover is torn
    /// down beneath them (the still's copy walks home on the exit's
    /// progress; the live layer must already be home at the swap).
    /// Opening and going home themselves are `driveScreenZoom`'s,
    /// on the system transition's own progress. The setting off,
    /// rest is the only value this ever sets.
    func setScreenZoom(progress: CGFloat) {
        // A seed never overrides a cover standing over the
        // desktop: the appearance seed knows only the
        // built-in screen, so under a guest cover it seeds
        // rest, and landing mid-zoom it removed the
        // alongside animation and stood the wallpaper back
        // at rest while the icon was still growing. The one
        // door that means it -- a cover torn down under the
        // cards, the switcher standing -- still lands.
        if screenZoomCoverStanding, !HomeAppSwitcher.isShown { return }
        screenZoomCoverStanding = false
        let target = Self.wallpaperZoomEnabled ? min(max(progress, 0), 1) : 0
        // Already travelling to (or standing at) this value:
        // the transition's own animation is left whole, never
        // removed and snapped by a seeding call that agrees
        // with it.
        guard target != screenZoom else { return }
        screenZoom = target
        screenZoomGeneration += 1
        screenZoomCoordinator = nil
        container.layer.removeAnimation(forKey: "transform")
        applyScreenZoom()
    }

    private func applyScreenZoom(progress: CGFloat? = nil) {
        let scale = 1 + HomeDesign.wallpaperScreenZoom * (progress ?? screenZoom)
        container.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    private func layoutContents() {
        let bounds = container.bounds
        flipHost.frame = bounds
        imageView.frame = bounds
        dimmingView.frame = bounds
    }

    /// Takes the wallpaper out of the window, for when the Home Screen is gone.
    func hide() {
        setDesktopBlur(false, duration: 0)
        container.removeFromSuperview()
        container.alpha = 0
        imageView.image = nil
        folderBlurAnimator?.stopAnimation(true)
        folderBlurAnimator = nil
        folderBlurView = nil
        folderBlurDimView = nil
        folderBlurShown = false
        folderBlurTravel = nil
        folderBlurFraction = 0
        dimmingView.alpha = 0
        window = nil
        image = nil
        screenZoom = 0
        screenZoomCoverStanding = false
        desktopBlurSlept = false
        desktopBlurView.isHidden = false
        desktopBlurCoverArmed = false
        desktopBlurFadeCoordinator = nil
        screenZoomGeneration += 1
        screenZoomCoordinator = nil
        screenZoomCover = nil
        container.transform = .identity
        flipHost.transform = .identity
    }
}

/// An open folder's blurred backdrop: one live material inside
/// the Home Screen's own view, over the desktop icons and under
/// the folder's panel, overscanned past every edge by the
/// folder (see `HomeFolderContent`). Inside the root is the
/// whole point: the system's zoom shrinks the root as a screen
/// opens out of an icon in the folder, and this layer shrinks
/// with the desktop it blurs, its overscan still covering the
/// screen, so the shrunken desktop and the wallpaper round it
/// are one uniform blur with no seam and no second layer. The
/// wallpaper under it is not scaled to meet it; the material
/// stands over both. Dark in either appearance, the same
/// material at the same held fraction as the desktop blur over
/// the root, so the two places can trade shares under the
/// cards without the desktop's blur ever changing (see
/// `folderBlurShown` in the layer). The view itself is made
/// here and owned by the folder; the layer walks its fraction.
struct HomeFolderBackdrop: UIViewRepresentable {
    /// Whether the folder stands open over the desktop.
    let shown: Bool

    func makeUIView(context: Context) -> UIVisualEffectView {
        let view = UIVisualEffectView(effect: nil)
        view.overrideUserInterfaceStyle = .dark
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        let dim = UIView()
        dim.backgroundColor = .black
        dim.alpha = 0
        dim.isUserInteractionEnabled = false
        dim.translatesAutoresizingMaskIntoConstraints = false
        view.contentView.addSubview(dim)
        NSLayoutConstraint.activate([
            dim.leadingAnchor.constraint(equalTo: view.contentView.leadingAnchor),
            dim.trailingAnchor.constraint(equalTo: view.contentView.trailingAnchor),
            dim.topAnchor.constraint(equalTo: view.contentView.topAnchor),
            dim.bottomAnchor.constraint(equalTo: view.contentView.bottomAnchor),
        ])
        MainActor.assumeIsolated {
            HomeWallpaperLayer.shared.registerFolderBlur(view, dim: dim)
        }
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        let shown = shown
        MainActor.assumeIsolated {
            HomeWallpaperLayer.shared.setFolderBlur(shown: shown)
        }
    }

    static func dismantleUIView(_ view: UIVisualEffectView, coordinator: ()) {
        MainActor.assumeIsolated {
            HomeWallpaperLayer.shared.unregisterFolderBlur(view)
        }
    }
}

/// Wires the wallpaper's view to the window the Home Screen is in. The Home
/// Screen draws only what goes over the wallpaper (see HomeWallpaperOverlay),
/// so nothing it draws is scaled with the zoom when a screen opens.
struct HomeWallpaperLayerHost: UIViewRepresentable {
    /// The photo to show. Read in the view's body, from the store, so a photo
    /// picked or loaded after the Home Screen opened still comes through:
    /// what a representable reads in `updateUIView` doesn't draw it again.
    let image: UIImage?
    /// Whether Dark Mode dims the wallpaper.
    let dimmed: Bool
    /// Says whether the wallpaper is up in the window, which the Home Screen
    /// draws in full itself until it is, so the wallpaper is never missing.
    var isUp: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// What the layer was last handed, so an update that
    /// changes nothing -- every frame of a search pull, say,
    /// which redraws the Home Screen round this host -- hands
    /// it nothing again: no task hop, no repeated writes into
    /// the window layer a frame behind the overlay's own.
    @MainActor
    final class Coordinator {
        weak var window: UIWindow?
        var image: UIImage?
        var dimmed: Bool?
        var reportedUp: Bool?
        var size: CGSize?
        var scheduled = false
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let coordinator = context.coordinator
        // The window is only known once the view is in it, which is after the
        // pass that made it: that one hand-over waits a runloop,
        // once, however many updates ask meanwhile.
        guard let window = view.window else {
            guard !coordinator.scheduled else { return }
            coordinator.scheduled = true
            Task { @MainActor in
                coordinator.scheduled = false
                guard let window = view.window else {
                    if coordinator.reportedUp != false {
                        coordinator.reportedUp = false
                        isUp(false)
                    }
                    return
                }
                apply(on: window, coordinator: coordinator, reportAsync: false)
            }
            return
        }
        // In a window, the hand-over is synchronous, in the
        // same transaction as the overlay's own redraw: a new
        // photo or a dimming change reaches the window layer
        // the frame the blurred copy over it changes, not a
        // runloop later with the two copies disagreeing. Only
        // the up/down report hops, and only where it changed,
        // since it sets state on the Home Screen.
        apply(on: window, coordinator: coordinator, reportAsync: true)
    }

    @MainActor
    private func apply(on window: UIWindow, coordinator: Coordinator,
                       reportAsync: Bool) {
        if coordinator.window === window, coordinator.image === image,
           coordinator.dimmed == dimmed, coordinator.size == window.bounds.size,
           coordinator.reportedUp == true,
           window.rootViewController?.view.backgroundColor == .clear {
            return
        }
        coordinator.window = window
        coordinator.image = image
        coordinator.dimmed = dimmed
        coordinator.size = window.bounds.size
        // The window's own view is transparent where the Home Screen
        // shows, so what's under it is seen.
        if window.rootViewController?.view.backgroundColor != .clear {
            window.rootViewController?.view.backgroundColor = .clear
        }
        HomeWallpaperLayer.shared.show(on: window, image: image)
        HomeWallpaperLayer.shared.setDimmed(dimmed, animated: true)
        let up = HomeWallpaperLayer.shared.isUp(in: window)
        guard coordinator.reportedUp != up else { return }
        coordinator.reportedUp = up
        if reportAsync {
            Task { @MainActor in isUp(up) }
        } else {
            isUp(up)
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: ()) {
        Task { @MainActor in
            HomeWallpaperLayer.shared.hide()
        }
    }
}

/// The one door every built-in cover notes its transition through,
/// kept screen and plain alike: a view controller of no size in the
/// cover's background, whose appearance callbacks carry the cover
/// ancestor's transition coordinator -- the presentation and its
/// transition live up there, not on any child. The wallpaper's
/// enlargement rides that coordinator alongside the icon zoom, and
/// the desktop blur is placed over the root from the same breath.
/// A sheet standing over the cover dismisses nothing here, and a
/// spring-back's reappearance on the dismissal's own coordinator is
/// the system's reversal, answered by the layer's dedupe.
struct HomeCoverTransitionProbe: UIViewControllerRepresentable {
    /// The screen this cover is, so its icon's badge rides
    /// the same transition alongside.
    var screenID: String? = nil

    func makeUIViewController(context: Context) -> ProbeViewController {
        let controller = ProbeViewController()
        controller.screenID = screenID
        return controller
    }

    func updateUIViewController(_ controller: ProbeViewController, context: Context) {
        controller.screenID = screenID
    }

    final class ProbeViewController: UIViewController {
        var screenID: String?

        override func loadView() {
            let view = UIView()
            view.backgroundColor = .clear
            view.isUserInteractionEnabled = false
            view.accessibilityElementsHidden = true
            self.view = view
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            HomeWallpaperLayer.noteCoverTransition(coverCoordinator, cover: self, screenID: screenID)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            guard coverIsBeingDismissed else { return }
            HomeWallpaperLayer.noteCoverDismissal(coverCoordinator, cover: self, screenID: screenID)
        }

        private var coverCoordinator: UIViewControllerTransitionCoordinator? {
            var current: UIViewController? = self
            while let controller = current {
                if let coordinator = controller.transitionCoordinator {
                    return coordinator
                }
                current = controller.parent
            }
            return nil
        }

        private var coverIsBeingDismissed: Bool {
            var current: UIViewController? = self
            while let controller = current {
                if controller.isBeingDismissed { return true }
                current = controller.parent
            }
            return false
        }
    }
}

/// The blur travel's display link needs an Objective-C
/// target and the layer is no NSObject; this is that target
/// and nothing more. Held by the layer beside the link, let
/// go with it the frame the travel lands.
private final class DesktopBlurLinkTarget: NSObject {
    var tick: (() -> Void)?
    @objc func fire() { tick?() }
}
