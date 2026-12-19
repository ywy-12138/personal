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
    /// One still, blurred picture of the desktop, shared by every
    /// surface that stands over it: a zoom cover opening or going
    /// home (where the setting allows), an edge pause the instant
    /// its haptic fires, and the app switcher's ground. A still,
    /// never a live effect view: the system dims and then removes
    /// the presenting desktop while a cancelled dismissal springs
    /// back under the cards, so a live blur sampled first a dark
    /// desktop and then a black window before the teardown gave
    /// the bright one back — the deep-then-light flash, and
    /// Settings' black one, on device. Taken at scale 1 with the
    /// dim baked in, so the same picture at the same tone is what
    /// every handoff shows; retaken as each cover opens.
    private(set) var desktopBlurImage: UIImage?
    private let desktopBlurView = UIImageView()
    private var desktopBlurWanted = false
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

    // MARK: The blurred desktop, one picture for zoom, pause and cards

    /// The desktop as it stands now, wallpaper and icons whole,
    /// gaussian-blurred and a touch darkened. The two views are
    /// drawn by name, never the window: a cover standing over the
    /// desktop is in the window's model tree at full screen, and
    /// picturing the window was the full-screen flash an earlier
    /// round removed. Sigma 16 at scale 1 under black 0.04 baked
    /// in — a live ultra-thin material in dark mode laid its own
    /// dark tint over the wallpaper besides, which is why the
    /// cards' ground read darker than an open folder's; this is
    /// the wallpaper's own colours, softened.
    func captureDesktopBlur() {
        // Only a desktop actually standing on the glass may be
        // pictured, and a refusal keeps the last good picture
        // whole. On device the blur vanished altogether: the
        // picture was taken from onChange, by which time the
        // full-screen cover had the presenting root off the
        // window (Settings' own teardown says as much), so the
        // root drew nothing and the still was wallpaper alone,
        // overwriting any good one. Callers now picture the
        // desktop before the state that raises a cover, and
        // this gate makes every later ask harmless.
        guard let window, window.bounds.width > 0, window.bounds.height > 0,
              let rootVC = window.rootViewController,
              rootVC.presentedViewController == nil,
              rootVC.view.window === window else { return }
        let bounds = window.bounds
        let overlayWasHidden = desktopBlurView.isHidden
        desktopBlurView.isHidden = true
        defer { desktopBlurView.isHidden = overlayWasHidden }
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        // The window whole, the folder backdrop's own proven
        // door: at rest nothing stands over the desktop but
        // what belongs to it, and drawing the wallpaper and
        // the root by name is what let an off-window root
        // contribute an empty half in silence.
        var drew = false
        let snapshot = renderer.image { _ in
            drew = window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        guard drew else { return }
        guard let picture = snapshot.cgImage else { return }
        let input = CIImage(cgImage: picture)
        let blurred = input.clampedToExtent()
            .applyingGaussianBlur(sigma: 16)
            .cropped(to: input.extent)
        guard let output = blurContext.createCGImage(blurred, from: blurred.extent)
        else { return }
        let soft = UIImage(cgImage: output)
        desktopBlurImage = renderer.image { _ in
            soft.draw(in: bounds)
            UIColor.black.withAlphaComponent(0.04).setFill()
            UIRectFill(bounds)
        }
        if desktopBlurWanted { desktopBlurView.image = desktopBlurImage }
    }

    /// The switcher's ground: the picture already taken, or one
    /// taken now where none stands (a cover that arrived by a
    /// door that never captured). Nil only with no window at all,
    /// where the cards keep their live effect.
    func switcherBackdropImage() -> UIImage? {
        if desktopBlurImage == nil { captureDesktopBlur() }
        return desktopBlurImage
    }

    /// The blurred desktop over the desktop itself, under any
    /// cover by construction: the overlay is the root view's own
    /// top subview, so the system's zoom scales it with the icons
    /// it covers and a presented screen always stands over it.
    /// Oversized by a margin, so a desktop the zoom scales down a
    /// little never bares a sharp rim. Never interactive, and
    /// taken out whole once faded, so the plain desktop carries
    /// no extra view.
    func setDesktopBlur(_ shown: Bool, duration: TimeInterval = 0.32) {
        desktopBlurWanted = shown
        guard let window, let root = window.rootViewController?.view else { return }
        if shown {
            if desktopBlurImage == nil { captureDesktopBlur() }
            guard let desktopBlurImage else { return }
            desktopBlurView.image = desktopBlurImage
            desktopBlurView.contentMode = .scaleToFill
            desktopBlurView.isUserInteractionEnabled = false
            desktopBlurView.accessibilityElementsHidden = true
            desktopBlurView.isHidden = false
            desktopBlurView.frame = root.bounds.insetBy(dx: -48, dy: -48)
            desktopBlurView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            if desktopBlurView.superview !== root {
                desktopBlurView.alpha = 0
                root.addSubview(desktopBlurView)
            } else {
                root.bringSubviewToFront(desktopBlurView)
            }
        }
        guard desktopBlurView.superview != nil else { return }
        if duration <= 0 {
            desktopBlurView.layer.removeAllAnimations()
            desktopBlurView.alpha = shown ? 1 : 0
            if !shown { desktopBlurView.removeFromSuperview() }
            return
        }
        UIView.animate(withDuration: duration, delay: 0,
                       options: [.curveEaseOut, .beginFromCurrentState, .allowUserInteraction]) {
            self.desktopBlurView.alpha = shown ? 1 : 0
        } completion: { _ in
            if !self.desktopBlurWanted { self.desktopBlurView.removeFromSuperview() }
        }
    }

    /// A pause taken back, or refused: the ground returns to
    /// whatever a cover standing over it asks for — blurred
    /// where the setting allows, the plain desktop where not.
    func restoreDesktopBlurForCover() {
        setDesktopBlur(Self.zoomBlurEnabled, duration: 0.24)
    }

    /// Before the state that raises a cover, never after it:
    /// picture the desktop while it is still on the glass and
    /// stand the blurred still in the root in the same breath,
    /// so whatever the system zoom does with the presenting
    /// view — live, snapshot, or off the window and back for
    /// the dismissal — the blur is already part of it. Asked
    /// from onChange it was too late on device: no blur
    /// opening, none coming home, and the switcher grounded
    /// on the same empty still.
    func prepareDesktopBlurForCover() {
        captureDesktopBlur()
        if Self.zoomBlurEnabled { setDesktopBlur(true, duration: 0.38) }
    }

    private var desktopBlurRefresh: Task<Void, Never>?

    /// The desktop settled — a page turned, a cover gone, the
    /// screen just up: retake the still a beat later, once,
    /// so a door that never pictures it itself still finds a
    /// current one. The capture's own gate refuses if a cover
    /// rose in between.
    func scheduleDesktopBlurRefresh() {
        desktopBlurRefresh?.cancel()
        desktopBlurRefresh = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled else { return }
            captureDesktopBlur()
        }
    }

    /// The same doors, for callers the compiler cannot prove are
    /// on the main actor — the switcher's plain enum above all,
    /// whose direct reach for this @MainActor layer's `shared`
    /// is what run #48 failed to compile on. Every one of them
    /// runs on the main thread by construction (a gesture, a
    /// view controller, the desktop's edge), so the isolation
    /// is assumed, never hopped: a blur that arrived a runloop
    /// later would miss the haptic it belongs to.
    nonisolated static func captureDesktopBlur() {
        MainActor.assumeIsolated { shared.captureDesktopBlur() }
    }

    nonisolated static func switcherBackdropImage() -> UIImage? {
        MainActor.assumeIsolated { shared.switcherBackdropImage() }
    }

    nonisolated static var desktopBlurIsShown: Bool {
        MainActor.assumeIsolated { shared.desktopBlurIsShown }
    }

    nonisolated static func setDesktopBlur(_ shown: Bool, duration: TimeInterval) {
        MainActor.assumeIsolated { shared.setDesktopBlur(shown, duration: duration) }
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
