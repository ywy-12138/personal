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
    /// material, one dim, the whole way through — the layer the
    /// pause haptic raises is the very layer the cards stand on,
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
    private let desktopBlurDim = UIView()
    /// The system's own dimming, handed over instead of dropped.
    /// While a cover stands over the desktop the system dims the
    /// presenting desktop under it, and the live blur samples
    /// that dimming; the unanimated teardown under the cards
    /// takes the cover and its dimming away in one frame, so the
    /// ground jumped a step lighter all at once — the flash seen
    /// on device, deep then suddenly light (frames of
    /// 2026-12-20: the ground brightening about a tenth in a
    /// single frame at the teardown, nothing of ours moving).
    /// This layer takes that share over at the very moment the
    /// cover goes — black at about the depth the system was
    /// holding — and lets it go over a smooth fade, so the
    /// ground travels from deep to light instead of stepping.
    /// At rest it is clear and costs nothing.
    private let desktopBlurReleaseDim = UIView()
    private var dimmingReleaseWatch: Task<Void, Never>?
    private var desktopBlurWanted = false
    /// The cards are up: the layer stands pinned at the front of
    /// the main window (their window is over it), where a cover
    /// torn down under them cannot take it away with its
    /// transition container. Cleared when the blur goes.
    private var desktopBlurPinned = false
    private var desktopBlurGeneration = 0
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
        container.backgroundColor = .black
        container.alpha = 0
        container.isUserInteractionEnabled = false
        container.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        container.accessibilityElementsHidden = true

        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = .black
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

        desktopBlurView.isUserInteractionEnabled = false
        desktopBlurView.accessibilityElementsHidden = true
        desktopBlurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        // Black 0.04 over the ultra-thin material, everywhere and
        // always: run #47's switcher stood at 0.02 and was plainly
        // seen; a touch more, so the blur is never mistaken for
        // none, and one number, so no handoff changes tone.
        desktopBlurDim.backgroundColor = UIColor.black.withAlphaComponent(0.04)
        desktopBlurDim.alpha = 0
        desktopBlurDim.isUserInteractionEnabled = false
        desktopBlurDim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        desktopBlurView.contentView.addSubview(desktopBlurDim)

        desktopBlurReleaseDim.backgroundColor = .black
        desktopBlurReleaseDim.alpha = 0
        desktopBlurReleaseDim.isUserInteractionEnabled = false
        desktopBlurReleaseDim.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        desktopBlurView.contentView.addSubview(desktopBlurReleaseDim)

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
    /// window instead. Moving is placement only: the effect and
    /// the dim are never touched here.
    private func placeDesktopBlur() {
        guard desktopBlurWanted, let window else { return }
        let root = window.rootViewController?.view
        if desktopBlurPinned {
            if desktopBlurView.superview !== window {
                window.addSubview(desktopBlurView)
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
            }
            desktopBlurView.frame = host.bounds
        } else if desktopBlurView.window !== window {
            window.insertSubview(desktopBlurView, aboveSubview: container)
            desktopBlurView.frame = window.bounds
        }
        desktopBlurDim.frame = desktopBlurView.bounds
        desktopBlurReleaseDim.frame = desktopBlurView.bounds
    }

    private var desktopBlurPlacement: Task<Void, Never>?

    /// The system moves the presenting root a beat after a cover
    /// is asked for, and again as a dismissal begins; the same
    /// layer is re-placed over it a few times on that clock, so
    /// it is standing where the desktop actually is rather than
    /// where it was. Placement only, never the effect.
    private func followDesktopBlurPlacement() {
        desktopBlurPlacement?.cancel()
        desktopBlurPlacement = Task { @MainActor in
            for delay in [60, 140, 300] {
                try? await Task.sleep(for: .milliseconds(delay))
                guard !Task.isCancelled, desktopBlurWanted else { return }
                placeDesktopBlur()
            }
        }
    }

    /// The blur in or out, once. Asked for where it already
    /// stands — the pause haptic over a zoom blur, the cards
    /// over the pause's — it is only re-placed: the fade in
    /// flight or finished is never restarted, no second layer
    /// rises, and the material and dim never change, so the
    /// ground can only go soft once and then hold. The effect
    /// itself is animated, never the effect view's alpha, which
    /// is the one way a blur fades without popping.
    func setDesktopBlur(_ shown: Bool, duration: TimeInterval = 0.32) {
        if shown {
            let already = desktopBlurWanted
            desktopBlurWanted = true
            desktopBlurGeneration += 1
            placeDesktopBlur()
            followDesktopBlurPlacement()
            guard !already, desktopBlurView.superview != nil else { return }
            desktopBlurReleaseDim.layer.removeAllAnimations()
            desktopBlurReleaseDim.alpha = 0
            if duration <= 0 {
                desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
                desktopBlurDim.alpha = 1
                return
            }
            UIView.animate(withDuration: duration, delay: 0,
                           options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
                self.desktopBlurView.effect = UIBlurEffect(style: .systemUltraThinMaterial)
                self.desktopBlurDim.alpha = 1
            }
            return
        }
        let was = desktopBlurWanted
        desktopBlurWanted = false
        desktopBlurPinned = false
        desktopBlurGeneration += 1
        desktopBlurPlacement?.cancel()
        dimmingReleaseWatch?.cancel()
        dimmingReleaseWatch = nil
        guard desktopBlurView.superview != nil else { return }
        // Asked down where it is already going down (the cover's
        // state after the driver's own close): the fade in flight
        // finishes, never cut short by the second ask.
        if !was, duration > 0 { return }
        if duration <= 0 {
            desktopBlurView.layer.removeAllAnimations()
            desktopBlurView.effect = nil
            desktopBlurDim.alpha = 0
            desktopBlurReleaseDim.layer.removeAllAnimations()
            desktopBlurReleaseDim.alpha = 0
            desktopBlurView.removeFromSuperview()
            return
        }
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.desktopBlurView.effect = nil
            self.desktopBlurDim.alpha = 0
            self.desktopBlurReleaseDim.alpha = 0
        } completion: { _ in
            if !self.desktopBlurWanted { self.desktopBlurView.removeFromSuperview() }
        }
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
        placeDesktopBlur()
        if watchDimmingRelease() {
            // The lightening starts at the release, not at the
            // teardown: the share of our own the pause stood up
            // (`armDesktopBlurReleaseDim`) is given back over one
            // long ease from this breath, so the ground is already
            // travelling light while the cards travel. Said
            // plainly, the trade: the system's share under the
            // blur is not ours to subtract while its cover stands,
            // so this first stretch can only give back our own
            // share; when the teardown drops the system's, the
            // same layer takes exactly that much over in that
            // frame and goes on letting go (`finishDimmingRelease`)
            // — one continuous lightening, no step and no restart
            // the eye can point at, instead of dark held whole
            // until the teardown and then a short fade, which read
            // abrupt on device.
            UIView.animate(withDuration: 0.85, delay: 0,
                           options: [.curveEaseInOut, .beginFromCurrentState,
                                     .allowUserInteraction]) {
                self.desktopBlurReleaseDim.alpha = 0
            }
        } else {
            // No cover — the desktop's own edge, a peek — is no
            // system dimming and no share of ours either: the
            // cards stand on the light ground whole, never
            // darkened to be lightened again.
            desktopBlurReleaseDim.layer.removeAllAnimations()
            desktopBlurReleaseDim.alpha = 0
        }
    }

    /// A small share of the dark, made ours at the pause haptic
    /// inside an app, faded in on the blur's own clock. The hand
    /// is holding a dark ground either way — the system's dimming
    /// of the desktop, about 0.12, under the standing 0.04 — and
    /// 0.05 more, arriving with the tap the hand just felt, is
    /// the part of that dark the release can actually give back
    /// the instant the finger lifts; without it nothing could
    /// lighten until the cover's teardown, because a black layer
    /// over the blur cannot subtract the system's share beneath
    /// it. Taken back whole wherever the pause is
    /// (`restoreDesktopBlurForCover`, the blur going down), so a
    /// swipe that goes on home or springs back carries none of it.
    func armDesktopBlurReleaseDim() {
        guard desktopBlurWanted, desktopBlurView.superview != nil else { return }
        UIView.animate(withDuration: 0.22, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState,
                                 .allowUserInteraction]) {
            self.desktopBlurReleaseDim.alpha = 0.05
        }
    }

    /// Watches for the cover the cards rose over to leave its
    /// window, which is the frame the system gives its dimming
    /// of the desktop back. No cover standing — the desktop's
    /// own edge, a peek — is no system dimming either, and
    /// nothing is watched or darkened. The check runs every
    /// few milliseconds for at most a couple of seconds (the
    /// spring-back, the settle polls and the unanimated
    /// teardown all live inside that), on the main actor, so
    /// the handover lands in the teardown's own frame or the
    /// one after it, never a poll's beat later. The blur going
    /// down cancels it whole.
    /// Whether a cover was standing to watch — the pin's cue
    /// that there is a system share to hand over at all.
    private func watchDimmingRelease() -> Bool {
        dimmingReleaseWatch?.cancel()
        dimmingReleaseWatch = nil
        guard let root = window?.rootViewController,
              let cover = root.presentedViewController else { return false }
        dimmingReleaseWatch = Task { @MainActor in
            let deadline = CACurrentMediaTime() + 2.5
            while CACurrentMediaTime() < deadline {
                guard !Task.isCancelled, desktopBlurWanted, desktopBlurPinned else { return }
                if cover.viewIfLoaded?.window == nil
                    || root.presentedViewController !== cover {
                    finishDimmingRelease()
                    return
                }
                try? await Task.sleep(for: .milliseconds(4))
            }
            dimmingReleaseWatch = nil
        }
        return true
    }

    /// The handover itself: the share the system was holding
    /// stood back up in our own layer in the same breath, then
    /// let go over one smooth ease-in-out, deep to light with
    /// no step in it. About a tenth of black is what the device
    /// frames showed the ground gaining in the teardown's
    /// frame; the material and the standing 0.04 never move,
    /// so the ground the cards end on is exactly the light one
    /// it always ended on, only reached by travelling.
    private func finishDimmingRelease() {
        dimmingReleaseWatch?.cancel()
        dimmingReleaseWatch = nil
        guard desktopBlurWanted, desktopBlurPinned,
              desktopBlurView.superview != nil else { return }
        // What the glass is actually showing of our share this
        // frame — mid-fade from the release, or nothing where
        // that fade already landed or no pause stood a share up
        // — plus the system's 0.12, stood up in the same frame
        // the system drops it: the net dark does not move, and
        // the ease-in-out that carries it the rest of the way
        // starts slow, so the rate the ground was lightening at
        // is picked up rather than jumped. 0.75s for this
        // stretch, where 0.45 whole read abrupt on device.
        let standing = desktopBlurReleaseDim.layer.presentation()
            .map { CGFloat($0.opacity) } ?? desktopBlurReleaseDim.alpha
        desktopBlurReleaseDim.layer.removeAllAnimations()
        desktopBlurReleaseDim.alpha = standing + 0.12
        UIView.animate(withDuration: 0.75, delay: 0,
                       options: [.curveEaseInOut, .allowUserInteraction]) {
            self.desktopBlurReleaseDim.alpha = 0
        }
    }

    /// A cover gone under the cards, the root given back to the
    /// window wherever the system put it: the same layer put
    /// back over it. Where the teardown's own completion beats
    /// the watch to saying so (a guest's does; a built-in's
    /// poll is the slower of the two), the dimming handover
    /// runs from here instead — once, whichever door is first.
    func reassertDesktopBlur() {
        placeDesktopBlur()
        if dimmingReleaseWatch != nil { finishDimmingRelease() }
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
        // The pause's own share of the dark goes with the pause,
        // even where the blur itself stands on for the cover —
        // a swipe gone home or sprung back is never a shade
        // darker for having paused.
        if desktopBlurWanted {
            UIView.animate(withDuration: 0.24, delay: 0,
                           options: [.curveEaseOut, .beginFromCurrentState,
                                     .allowUserInteraction]) {
                self.desktopBlurReleaseDim.alpha = 0
            }
        }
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

    nonisolated static func armDesktopBlurReleaseDim() {
        MainActor.assumeIsolated { shared.armDesktopBlurReleaseDim() }
    }

    nonisolated static func pinDesktopBlurForSwitcher(duration: TimeInterval) {
        MainActor.assumeIsolated { shared.pinDesktopBlurForSwitcher(duration: duration) }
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
