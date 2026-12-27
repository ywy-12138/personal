//
//  HomeWallpaperLayer.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import CoreImage

/// The Home Screen's wallpaper and its backdrop effects, in a view of their
/// own at the bottom of the window, under everything the app draws.
///
/// A screen opened over the Home Screen zooms out of its icon with the
/// system's zoom, and that zoom scales the Home Screen's own view. Keeping
/// the wallpaper, its Dark Mode dimming and an open folder's blurred backdrop
/// here means none of them is scaled by the icon zoom: they get their own
/// slight zoom with the transition instead, all together, as the wallpaper
/// does on iOS.
@MainActor
final class HomeWallpaperLayer {
    static let shared = HomeWallpaperLayer()

    private let container = UIView()
    /// Holds everything drawn for the wallpaper.
    private let flipHost = UIView()
    private let imageView = UIImageView()
    private let dimmingView = UIView()
    private let folderBlurView = UIImageView()
    private let folderDimmingView = UIView()
    private weak var window: UIWindow?
    private var image: UIImage?
    private var isDimmed = false
    private var isFolderBackdropShown = false
    /// 0 is at rest, 1 is the slight enlargement while a screen is open over
    /// the Home Screen.
    private var screenZoom: CGFloat = 0
    private let blurContext = CIContext()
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
    /// placement follow (60/140/300ms) could do the same
    /// mid-fade whenever the system moved the root, and with
    /// the zoom setting ON the same move recreated the
    /// backdrop of a blur already standing, which is a flash
    /// of its own. So no Core Animation fade is ever trusted
    /// to survive a move again: this fraction is the truth,
    /// a property animator is only how it is shown and how a
    /// travel runs, and any reparent rebuilds that animator
    /// at the fraction standing in the same transaction as
    /// the move, resuming the travel it was in. Pinning,
    /// re-placing and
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
    private var desktopBlurLink: CADisplayLink?
    private var desktopBlurLinkTarget: DesktopBlurLinkTarget?
    /// Where a travel in flight is headed (held share up,
    /// nothing down), nil standing still: the watchdog's
    /// threshold and the direction a rebuild resumes. The
    /// animator itself runs the travel, at the folded
    /// whole duration below; the generation keeps a down
    /// travel's completion from clearing a newer state.
    private var desktopBlurTravelTarget: CGFloat?
    private var desktopBlurTravelDuration: TimeInterval = 1
    private var desktopBlurTravelGeneration = 0
    var desktopBlurIsShown: Bool { desktopBlurWanted }

    /// Settings > Appearance: the desktop blurred while a screen
    /// zooms out of its icon and back. On until turned off. The
    /// switcher's own ground and the pause's blur are not this
    /// setting's to take away.
    nonisolated static let zoomBlurKey = "LCZoomBackdropBlur"
    nonisolated static var zoomBlurEnabled: Bool {
        UserDefaults.standard.object(forKey: zoomBlurKey) as? Bool ?? true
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

        folderBlurView.contentMode = .scaleAspectFill
        folderBlurView.clipsToBounds = true
        folderBlurView.alpha = 0
        folderBlurView.isUserInteractionEnabled = false
        folderBlurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

        folderDimmingView.backgroundColor = .black
        folderDimmingView.alpha = 0
        folderDimmingView.isUserInteractionEnabled = false
        folderDimmingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]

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
        flipHost.addSubview(folderBlurView)
        flipHost.addSubview(folderDimmingView)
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
        imageView.alpha = 1
        // Alphas are only forced here when the layer first arrives; later
        // updates animate them through setDimmed / setFolderBackdrop.
        if isNewWindow || container.alpha == 0 {
            container.alpha = 1
            dimmingView.alpha = isDimmed ? HomeDesign.wallpaperDimming : 0
            folderBlurView.alpha = isFolderBackdropShown ? 1 : 0
            folderDimmingView.alpha = isFolderBackdropShown ? HomeDesign.folderDim : 0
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

    /// Takes a picture of the Home Screen as the folder opens, blurs it for
    /// the folder's backdrop. It is kept here, under the app's own view, so
    /// opening Settings from inside the folder scales it with the wallpaper
    /// rather than with the Settings icon. The blur is lighter than the old
    /// double material + blur, like iOS 27's open folder.
    func prepareFolderBackdrop(excluding excluded: CGRect? = nil) {
        guard let window, window.bounds.width > 0, window.bounds.height > 0 else { return }
        let bounds = window.bounds
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let wallpaper = imageView.image
        let snapshot = renderer.image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
            // 打开文件夹时桌面上的那个文件夹图标/名字不应该出现在模糊背景里，
            // 否则大文件夹、2x1、1x2 的模糊快照里还会看到一个桌面文件夹。
            if let excluded, let wallpaper, let cg = UIGraphicsGetCurrentContext() {
                let clipped = excluded.intersection(bounds)
                guard !clipped.isNull, !clipped.isEmpty else { return }
                cg.saveGState()
                cg.clip(to: clipped)
                let imageSize = wallpaper.size
                guard imageSize.width > 0, imageSize.height > 0 else {
                    cg.restoreGState()
                    return
                }
                let scale = max(bounds.width / imageSize.width, bounds.height / imageSize.height)
                let drawSize = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
                let origin = CGPoint(x: (bounds.width - drawSize.width) / 2,
                                     y: (bounds.height - drawSize.height) / 2)
                wallpaper.draw(in: CGRect(origin: origin, size: drawSize))
                if isDimmed {
                    UIColor.black.withAlphaComponent(HomeDesign.wallpaperDimming).setFill()
                    cg.fill(clipped)
                }
                cg.restoreGState()
            }
        }
        guard let picture = snapshot.cgImage else { return }
        let input = CIImage(cgImage: picture)
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: HomeDesign.folderBackdropBlurRadius)
            .cropped(to: input.extent)
        guard let output = blurContext.createCGImage(blurred, from: blurred.extent) else { return }
        folderBlurView.image = UIImage(cgImage: output)
    }

    /// The blurred picture of the Home Screen taken as the folder opens,
    /// drawn by the folder over the desktop while it is open.
    var folderBackdropImage: UIImage? { folderBlurView.image }

    func setFolderBackdrop(shown: Bool, animated: Bool) {
        guard isFolderBackdropShown != shown else { return }
        isFolderBackdropShown = shown
        if shown, folderBlurView.image == nil {
            prepareFolderBackdrop()
        }
        let blurAlpha: CGFloat = shown ? 1 : 0
        let dimAlpha: CGFloat = shown ? HomeDesign.folderDim : 0
        guard animated else {
            folderBlurView.alpha = blurAlpha
            folderDimmingView.alpha = dimAlpha
            return
        }
        let duration: TimeInterval = shown ? 0.36 : 0.30
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 0.9,
                       initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.folderBlurView.alpha = blurAlpha
            self.folderDimmingView.alpha = dimAlpha
        }
    }

    // MARK: The blurred desktop, one live layer for zoom, pause and cards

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
        guard desktopBlurWanted || desktopBlurWarmed, let window else { return }
        let root = window.rootViewController?.view
        var moved = false
        if desktopBlurPinned {
            if desktopBlurView.superview !== window {
                window.addSubview(desktopBlurView)
                moved = true
            } else {
                window.bringSubviewToFront(desktopBlurView)
            }
            desktopBlurView.frame = window.bounds
        } else if let root, let host = root.superview {
            let placed = desktopBlurView.superview === host
                && (host.subviews.firstIndex(where: { $0 === desktopBlurView }) ?? -1)
                    > (host.subviews.firstIndex(where: { $0 === root }) ?? -1)
            if !placed {
                host.insertSubview(desktopBlurView, aboveSubview: root)
                moved = true
            }
            desktopBlurView.frame = host.bounds
        } else if desktopBlurView.window !== window {
            window.insertSubview(desktopBlurView, aboveSubview: container)
            desktopBlurView.frame = window.bounds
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
            LCNavLog("[LCNav] blur-reparent: fraction=%.3f travelling=%@ pinned=%@",
                     desktopBlurFraction,
                     desktopBlurTravelTarget != nil ? "yes" : "no",
                     desktopBlurPinned ? "yes" : "no")
        }
    }

    /// Event placement for a cover transition: re-placed
    /// over the root alongside the transition and once on
    /// completion, the two moments the system changes the
    /// root's hands -- no timed follow-up. Placement only.
    /// No coordinator standing is one plain placement.
    func noteCoverTransition(_ coordinator: UIViewControllerTransitionCoordinator?) {
        guard let coordinator else {
            placeDesktopBlur()
            return
        }
        coordinator.animate(alongsideTransition: { [weak self] _ in
            // Placement, not an animation of ours: the frame
            // stands where the host is, it does not travel to it.
            UIView.performWithoutAnimation { self?.placeDesktopBlur() }
        }, completion: { [weak self] _ in
            self?.placeDesktopBlur()
        })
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
    /// (an edge swipe's first move, blur setting off), so a
    /// pause haptic a beat later finds it in place and its
    /// effect can actually travel; a cover transition then
    /// re-places it by event (`noteCoverTransition`).
    func warmDesktopBlur() {
        guard !desktopBlurWanted else { return }
        desktopBlurWarmed = true
        placeDesktopBlur()
    }

    /// The fraction standing, read off a running animator
    /// before a takeover: the variable alone lags it.
    private func syncDesktopBlurFraction() {
        if let animator = desktopBlurAnimator, animator.state == .active {
            desktopBlurFraction = animator.fractionComplete
        }
    }

    /// The animator that shows `desktopBlurFraction`, built
    /// fresh from a clear effect every time (the one public
    /// way to hold a material short of whole, and to show an
    /// exact fraction after a reparent). Standing still it
    /// pauses at the fraction; travelling it is created
    /// with the folded duration, paused at the fraction
    /// standing, then started -- up as it is, down reversed
    /// -- so it runs the travel itself, rebuild included.
    /// Linear: the fraction is the material's share, and a
    /// timing curve would show its own value at the held
    /// fraction instead of the held share.
    private func rebuildDesktopBlurAnimator() {
        // Mid-travel the running animator is the truth; standing
        // still the fraction variable is (a caller may have just
        // stood it at the held share for a rebuild).
        if desktopBlurTravelTarget != nil { syncDesktopBlurFraction() }
        desktopBlurAnimator?.stopAnimation(true)
        desktopBlurAnimator = nil
        desktopBlurView.effect = nil
        guard desktopBlurFraction > 0 || desktopBlurTravelTarget != nil else { return }
        let travelling = desktopBlurTravelTarget != nil
        let animator = UIViewPropertyAnimator(
            duration: travelling ? desktopBlurTravelDuration : 1,
            curve: .linear) { [weak self] in
            self?.desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
        }
        animator.pausesOnCompletion = true
        animator.pauseAnimation()
        animator.fractionComplete = desktopBlurFraction
        desktopBlurAnimator = animator
        guard let target = desktopBlurTravelTarget else { return }
        if target < desktopBlurFraction {
            // Down: reversed, the animator completes at
            // nothing on its own and its completion is the
            // only exit -- no watchdog writes anything.
            stopDesktopBlurLink()
            let generation = desktopBlurTravelGeneration
            animator.addCompletion { [weak self] position in
                MainActor.assumeIsolated {
                    guard let self, position == .start,
                          self.desktopBlurTravelGeneration == generation,
                          self.desktopBlurTravelTarget == 0 else { return }
                    self.desktopBlurTravelTarget = nil
                    self.clearDesktopBlur()
                    LCNavLog("[LCNav] blur-travel done: fraction=0.000 wanted=%@",
                             self.desktopBlurWanted ? "yes" : "no")
                }
            }
            animator.isReversed = true
            animator.startAnimation()
        } else if target > desktopBlurFraction {
            // Up: the animator runs past the held share
            // toward the whole material, so a bounded
            // watchdog link pauses it at the target. It
            // reads the fraction, never walks it.
            animator.startAnimation()
            startDesktopBlurWatchdog()
        } else {
            desktopBlurTravelTarget = nil
        }
    }

    /// The fraction travelled to `target`, from wherever it
    /// stands this instant -- a travel interrupted (the
    /// pause taken back, the flash's own clock, a close over
    /// a fade in) is taken over at its current share, never
    /// restarted and never snapped. The duration asked for
    /// is the whole clear-to-held travel's, scaled to the
    /// share actually left, so a short remainder is not
    /// stretched slow; folded into the animator's whole
    /// clear-to-material duration, that scaled share is
    /// exactly the time the animator itself takes to cross
    /// it, up to the target or reversed down to nothing.
    private func travelDesktopBlur(to target: CGFloat, duration: TimeInterval) {
        syncDesktopBlurFraction()
        let distance = abs(target - desktopBlurFraction)
        guard distance > 0.001 else {
            desktopBlurTravelTarget = nil
            desktopBlurTravelGeneration += 1
            stopDesktopBlurLink()
            if target == 0 {
                clearDesktopBlur()
            } else if let animator = desktopBlurAnimator {
                if animator.isRunning { animator.pauseAnimation() }
                animator.fractionComplete = target
                desktopBlurFraction = target
            }
            return
        }
        let scaled = max(duration * Double(distance / Self.desktopBlurHeldFraction), 0.08)
        desktopBlurTravelTarget = target
        desktopBlurTravelDuration = scaled / Double(distance)
        desktopBlurTravelGeneration += 1
        LCNavLog("[LCNav] blur-travel: %.3f to %.3f over %.2fs",
                 desktopBlurFraction, target, scaled)
        rebuildDesktopBlurAnimator()
    }

    private func startDesktopBlurWatchdog() {
        guard desktopBlurLink == nil else { return }
        let linkTarget = DesktopBlurLinkTarget()
        linkTarget.tick = { [weak self] in MainActor.assumeIsolated { self?.desktopBlurWatchdogTick() } }
        let link = CADisplayLink(target: linkTarget, selector: #selector(DesktopBlurLinkTarget.fire))
        link.add(to: .main, forMode: .common)
        desktopBlurLinkTarget = linkTarget
        desktopBlurLink = link
    }

    private func stopDesktopBlurLink() {
        desktopBlurLink?.invalidate()
        desktopBlurLink = nil
        desktopBlurLinkTarget = nil
    }

    /// The up watchdog: reads the running animator's
    /// fraction and, the frame it reaches the target,
    /// pauses it there (one terminal write, held share
    /// exact). No per-frame fraction, easing or stall
    /// compensation of ours; the link dies with the pause.
    private func desktopBlurWatchdogTick() {
        guard let target = desktopBlurTravelTarget,
              let animator = desktopBlurAnimator else {
            stopDesktopBlurLink()
            return
        }
        desktopBlurFraction = animator.fractionComplete
        guard animator.fractionComplete >= target else { return }
        if animator.isRunning { animator.pauseAnimation() }
        animator.fractionComplete = target
        desktopBlurFraction = target
        desktopBlurTravelTarget = nil
        stopDesktopBlurLink()
        LCNavLog("[LCNav] blur-travel done: fraction=%.3f wanted=%@",
                 desktopBlurFraction, desktopBlurWanted ? "yes" : "no")
    }

    /// No blur at all: link dead, animator stopped and let
    /// go, effect nil, view out. The only exit, so no paused
    /// animator or backdrop pass outlives the ground it was
    /// for.
    private func clearDesktopBlur() {
        desktopBlurTravelTarget = nil
        desktopBlurTravelGeneration += 1
        stopDesktopBlurLink()
        desktopBlurAnimator?.stopAnimation(true)
        desktopBlurAnimator = nil
        desktopBlurFraction = 0
        desktopBlurView.effect = nil
        desktopBlurView.removeFromSuperview()
    }

    /// The peek scrub's share of the one blur layer: the
    /// finger's progress, written straight to the paused
    /// animator's fraction. No travel, no link, no second
    /// material; the commit pins this same layer and fades
    /// the remainder, a cancel asks it down as before.
    func scrubDesktopBlur(progress: CGFloat) {
        let clamped = min(max(progress, 0), 1)
        if !desktopBlurWanted { desktopBlurGeneration += 1 }
        desktopBlurWanted = true
        desktopBlurTravelTarget = nil
        desktopBlurTravelGeneration += 1
        stopDesktopBlurLink()
        placeDesktopBlur()
        guard desktopBlurView.superview != nil else { return }
        desktopBlurFraction = clamped * Self.desktopBlurHeldFraction
        if desktopBlurAnimator == nil { rebuildDesktopBlurAnimator() }
        if desktopBlurAnimator?.isRunning == true {
            desktopBlurAnimator?.pauseAnimation()
        }
        desktopBlurAnimator?.fractionComplete = desktopBlurFraction
    }

    func setDesktopBlur(_ shown: Bool, duration: TimeInterval = 0.32) {
        if shown {
            let already = desktopBlurWanted
            desktopBlurWanted = true
            if !already { desktopBlurGeneration += 1 }
            placeDesktopBlur()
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
                syncDesktopBlurFraction()
                LCNavLog("[LCNav] blur-asked-again: fraction=%.3f travelling=%@ pinned=%@",
                         desktopBlurFraction,
                         desktopBlurTravelTarget != nil ? "yes" : "no",
                         desktopBlurPinned ? "yes" : "no")
                return
            }
            if duration <= 0 {
                desktopBlurTravelTarget = nil
                desktopBlurTravelGeneration += 1
                stopDesktopBlurLink()
                desktopBlurFraction = Self.desktopBlurHeldFraction
                rebuildDesktopBlurAnimator()
                return
            }
            // From the fraction standing (nothing, from the
            // clear warmed layer; a share, where a fade out
            // is taken back) to the held share, on the
            // caller's clock. No runloop of grace needed any
            // more: the animator is paused at the current
            // fraction in this transaction, inserted this
            // breath or not, and started from there.
            travelDesktopBlur(to: Self.desktopBlurHeldFraction, duration: duration)
            return
        }
        let was = desktopBlurWanted
        let wasWarmed = desktopBlurWarmed && !was
        desktopBlurWanted = false
        desktopBlurWarmed = false
        desktopBlurPinned = false
        desktopBlurGeneration += 1
        guard desktopBlurView.superview != nil else { clearDesktopBlur(); return }
        // Asked down where it is already going down (the cover's
        // state after the driver's own close): the fade in flight
        // finishes, never cut short by the second ask.
        if !was, duration > 0 {
            // Only the clear warmed layer can be standing here,
            // or a fade out already travelling, which the
            // reversed animator is running to nothing itself.
            if wasWarmed, desktopBlurTravelTarget == nil { clearDesktopBlur() }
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
        desktopBlurPinned = true
        setDesktopBlur(true, duration: duration)
        // A peek scrub may have left the layer at the
        // finger's share; the cards' ground is the held
        // share, travelled on the entrance's clock.
        syncDesktopBlurFraction()
        if desktopBlurFraction < Self.desktopBlurHeldFraction - 0.01 {
            travelDesktopBlur(to: Self.desktopBlurHeldFraction, duration: duration)
        }
        placeDesktopBlur()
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
        syncDesktopBlurFraction()
        desktopBlurTravelTarget = nil
        desktopBlurTravelGeneration += 1
        stopDesktopBlurLink()
        if desktopBlurAnimator?.isRunning == true {
            desktopBlurAnimator?.pauseAnimation()
        }
        return desktopBlurView.superview != nil ? desktopBlurFraction : 0
    }

    /// One tick of that exit; nothing clears the layer whole,
    /// the same only exit as every other door.
    func showDesktopBlurExitFraction(_ fraction: CGFloat) {
        guard fraction > 0.001 else { clearDesktopBlur(); return }
        desktopBlurFraction = fraction
        if desktopBlurAnimator == nil { rebuildDesktopBlurAnimator() }
        if desktopBlurAnimator?.isRunning == true {
            desktopBlurAnimator?.pauseAnimation()
        }
        desktopBlurAnimator?.fractionComplete = fraction
    }

    /// Nothing behind the desktop: the same layer flashed once
    /// with the two taps and gone — no window of its own, no
    /// second material. A blur already standing is left whole,
    /// and one raised for real in between is never taken down
    /// by the flash's own clock.
    func flashDesktopBlur() {
        guard !desktopBlurWanted else { return }
        setDesktopBlur(true, duration: 0.14)
        let generation = desktopBlurGeneration
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(150))
            guard desktopBlurGeneration == generation else { return }
            setDesktopBlur(false, duration: 0.18)
        }
    }

    /// A pause taken back, or refused: the ground returns to
    /// whatever a cover standing over it asks for — blurred
    /// where the setting allows, the plain desktop where not.
    func restoreDesktopBlurForCover() {
        setDesktopBlur(Self.zoomBlurEnabled, duration: 0.24)
    }

    /// Before the state that raises a cover, never after it: the
    /// layer stood over the desktop in the same breath, so the
    /// zoom opens over a ground already going soft, and the
    /// transition's own events carry it into whatever
    /// container the system moves the root to. Said plainly:
    /// while a cover stands settled the desktop is off the glass
    /// and the layer shows nothing, which is right; an edge
    /// dismissal gives the root back and the driver's first move
    /// re-places the layer over it.
    func prepareDesktopBlurForCover() {
        if Self.zoomBlurEnabled { setDesktopBlur(true, duration: 0.38) }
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
    /// ours a cover cover hiding (HomeAppSwitcher) must never hide.
    nonisolated static var coverHidingExemptViews: [UIView] {
        MainActor.assumeIsolated { [shared.container, shared.desktopBlurView] }
    }

    nonisolated static func warmDesktopBlur() {
        MainActor.assumeIsolated { shared.warmDesktopBlur() }
    }

    nonisolated static func noteCoverTransition(
        _ coordinator: UIViewControllerTransitionCoordinator?
    ) {
        MainActor.assumeIsolated { shared.noteCoverTransition(coordinator) }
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

    /// Follows the screen's zoom transition, or a trailing-edge swipe that is
    /// pulling a screen back into its icon.
    func setScreenZoom(progress: CGFloat, animated: Bool, duration: TimeInterval = 0.42) {
        let clamped = min(max(progress, 0), 1)
        guard abs(clamped - screenZoom) > 0.0005 || !animated else { return }
        screenZoom = clamped
        guard animated else {
            applyScreenZoom()
            return
        }
        UIView.animate(withDuration: duration, delay: 0, usingSpringWithDamping: 0.92,
                       initialSpringVelocity: 0,
                       options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.applyScreenZoom()
        }
    }

    private func applyScreenZoom() {
        let scale = 1 + HomeDesign.wallpaperScreenZoom * screenZoom
        container.transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    private func layoutContents() {
        let bounds = container.bounds
        flipHost.frame = bounds
        imageView.frame = bounds
        dimmingView.frame = bounds
        folderBlurView.frame = bounds
        folderDimmingView.frame = bounds
    }

    /// Takes the wallpaper out of the window, for when the Home Screen is gone.
    func hide() {
        setDesktopBlur(false, duration: 0)
        container.removeFromSuperview()
        container.alpha = 0
        imageView.image = nil
        folderBlurView.image = nil
        folderBlurView.alpha = 0
        folderDimmingView.alpha = 0
        dimmingView.alpha = 0
        window = nil
        image = nil
        isFolderBackdropShown = false
        screenZoom = 0
        container.transform = .identity
        flipHost.transform = .identity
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
    /// Whether a folder is open over the Home Screen.
    let folderShown: Bool
    /// Says whether the wallpaper is up in the window, which the Home Screen
    /// draws in full itself until it is, so the wallpaper is never missing.
    var isUp: (Bool) -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        let image = image
        let dimmed = dimmed
        let folderShown = folderShown
        // The window is only known once the view is in it, which is after the
        // pass that made it.
        Task { @MainActor in
            guard let window = view.window else {
                isUp(false)
                return
            }
            // The window's own view is transparent where the Home Screen
            // shows, so what's under it is seen.
            window.rootViewController?.view.backgroundColor = .clear
            HomeWallpaperLayer.shared.show(on: window, image: image)
            HomeWallpaperLayer.shared.setDimmed(dimmed, animated: true)
            HomeWallpaperLayer.shared.setFolderBackdrop(shown: folderShown, animated: true)
            isUp(HomeWallpaperLayer.shared.isUp(in: window))
        }
    }

    static func dismantleUIView(_ view: UIView, coordinator: ()) {
        Task { @MainActor in
            HomeWallpaperLayer.shared.hide()
        }
    }
}

/// The up travel's watchdog display link needs an
/// Objective-C target and the layer is no NSObject; this
/// is that target and nothing more. Held by the layer
/// beside the link, let go with it the frame the animator
/// is paused at the held share.
private final class DesktopBlurLinkTarget: NSObject {
    var tick: (() -> Void)?
    @objc func fire() { tick?() }
}
