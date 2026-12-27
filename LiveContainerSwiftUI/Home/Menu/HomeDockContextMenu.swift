//
//  HomeDockContextMenu.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// The clear, untouched view filling a dock icon's slot, so the
/// shared watch below can ask UIKit where the slot is in the window. A
/// GeometryReader would answer in SwiftUI's global space, which is the
/// scene's, not necessarily this window's once multitasking windows are
/// about; a real view converts exactly.
struct HomeDockIconProbe: UIViewRepresentable {
    /// Which dock icon this slot is, as the cell reports its press by
    /// the same key: the shared watch holds every dock slot's probe
    /// weakly under its key and measures the one whose press began.
    let key: String

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.isOpaque = false
        HomeDockContextMenu.shared.registerProbe(view, for: key)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        HomeDockContextMenu.shared.registerProbe(view, for: key)
    }

    static func dismantleUIView(_ view: UIView, coordinator: ()) {
        // Only this slot's registration goes, and only if it is still
        // this view's: a cell churned away mid-menu must not stop the
        // shared watch, which is the whole point of its ownership.
        MainActor.assumeIsolated {
            HomeDockContextMenu.shared.unregisterProbe(view)
        }
    }
}

/// Holds the system's own context menu over a dock icon's slot, undoing
/// the safe-area clamp that lifts the platter out of the dock.
///
/// The menu is entirely the system's -- the real icon carries the same
/// `contextMenu` a page icon does -- so the platter's growth, glass,
/// shadow and morph are the system's own. What the system also does,
/// with no public opt-out in SwiftUI's menu or UIKit's
/// `UIContextMenuInteraction` (no margins, anchor or clamp switch; a
/// targeted preview is laid out by the same platter, and padding inside
/// the preview is clamped with it), is lay the lifted copy out inside
/// the safe area with padding of its own around it. A dock icon ends
/// 2.7 points inside the bottom safe area on a 402x874 screen, so the
/// grown platter is always pushed about 18 points up out of its slot,
/// and the menu with it. Moving the dock's layout to suit was ruled
/// out, an invisible trigger with the icon grown by hand under it never
/// looked like the platter, and a `Menu` lost the icon to the drag
/// interaction beside it.
///
/// So the presented menu is shifted back, by measurement rather than by
/// a guessed 18 points. From the press, a display link watches the
/// windows for the container the system presents the menu in, finds the
/// platter inside it, and every frame sets the container's transform so
/// the platter's center -- read from the presentation layers, so it is
/// where the platter is drawn this frame, mid-morph and all -- is the
/// slot's center recorded when the finger landed. The clamp is thus
/// cancelled as it animates in, a point or so a frame, instead of the
/// menu arriving high and then jumping down; the menu, in the same
/// container, comes down with the platter and keeps its own spacing to
/// it; and on dismissal the shift walks itself back to nothing as the
/// platter morphs into the slot. The container is the view shifted
/// because it is the one view the system is not animating: a frame or
/// transform set on the platter or the menu mid-morph would sit in the
/// model under the system's animation and only land, as a jump, when
/// the animation ended. The full-screen backdrop in the container is
/// shifted back by the same amount, so the dimming and the tap-to-close
/// area still cover the whole screen and no undimmed strip opens at the
/// top. Both axes are held, which is the same clamp on a landscape
/// dock's trailing edge and on a dock's end icons, not only the bottom.
///
/// One watch for the whole dock, owned by the singleton below rather
/// than by any cell: cells come and go under a presented menu --
/// paging, edit mode, a folder opening -- and a per-cell watch died
/// with its cell, dropping the shift mid-menu. A cell now only
/// reports its press, by key, and the watch outlives it. The watch
/// runs in phases. Seeking: the finger is down or just left and no
/// container has been found yet, the link looking each frame.
/// Morphing: the container is held and the shift is calibrated each
/// frame as the platter grows, settles or morphs back. Settled: the
/// finger has left and the shift has held still frame after frame,
/// so the menu is simply standing there -- the link pauses, and the
/// watch sleeps on KVO of the container's, platter's and backdrops'
/// layer model values (sublayers, bounds, opacity, position,
/// transform, superlayer), any of which the system must touch to
/// dismiss, morph back or take the menu away. The first such change
/// wakes it into dismissing: the link resumes, the shift walks back
/// to nothing as the platter returns to the slot, and the watch ends
/// when the container leaves the window, restoring what it shifted.
/// A drag out of the menu freezes straight into dismissing. Nothing
/// found at all is the old degradation whole: no container, no
/// touching, the system's menu exactly as presented.
///
/// The private hierarchy is found by name where it can be and by shape
/// where it cannot, in tiers, so a rename degrades rather than breaks:
/// a presented controller or container view named for the context menu,
/// then any large context-menu view; a platter-named view of about the
/// icon's size near the slot, then a preview-named one, then any
/// shallow icon-sized square near the slot that is not inside the menu's
/// list. If nothing is found, or the slot cannot be measured, nothing
/// is touched at all and the menu is exactly the system's, clamp and
/// all. Every outcome is written to the [LCNav] log -- what was found,
/// the shift it settled at, or the hierarchy that defeated the search
/// -- since none of this can be seen from anywhere but the device.
///
/// The platter is handed back the moment it is no longer the menu's:
/// dragging the icon out of its menu freezes the shift where it is
/// (the cell reports the drag, and a shift asked to grow past what
/// any clamp could need freezes itself, for a drag the model has
/// not heard of
/// yet), after which the link only waits for the container to leave the
/// window and then restores every transform it set, in case the system
/// presents the next menu in the same container. A tap, a hold slid off
/// the icon and edit mode never get as far as a container, and the watch
/// gives up soon after the finger leaves. Nothing here takes a touch,
/// so the tap, the menu's own items, the drag out of it and edit mode's
/// gesture are untouched whatever the search finds.
@MainActor
final class HomeDockContextMenu: NSObject {
    /// The one watch, for every dock icon; see the phases above.
    static let shared = HomeDockContextMenu()

    private override init() {
        super.init()
    }

    /// Every dock slot's probe, weakly, by the key its cell reports
    /// its press under; see HomeDockIconProbe.
    private final class WeakProbe {
        weak var view: UIView?
        init(_ view: UIView) { self.view = view }
    }
    private var probes: [String: WeakProbe] = [:]

    func registerProbe(_ view: UIView, for key: String) {
        probes[key] = WeakProbe(view)
    }

    /// Drops whichever registration is this view's, and no other: a
    /// dismantled slot's replacement may already stand under its key.
    func unregisterProbe(_ view: UIView) {
        probes = probes.filter { $0.value.view !== view }
    }

    /// Where the watch stands; see the phases above. Idle is no
    /// press being watched at all.
    private enum Phase {
        case idle, seeking, morphing, settled, dismissing
    }
    private var phase: Phase = .idle
    /// The key of the press being watched, so a late press-ended from
    /// some other cell -- churn, a second finger -- cannot end this
    /// press's watch or settle its menu early.
    private var currentKey: String?
    /// Consecutive frames the computed shift has held still, and the
    /// shift it held at: settled's evidence, gathered only once the
    /// finger has left.
    private var stableFrames = 0
    private var lastShift: CGPoint?
    /// The layer KVO standing while settled, held strongly by layer
    /// so removal always has a living object to remove from, whatever
    /// the system has already taken down. Empty in every other phase.
    private var settledObservations: [(layer: CALayer, keyPaths: [String])] = []
    /// The model values a dismissal, a morph back or a removal must
    /// touch on the container, the platter or a backdrop. Superlayer
    /// stands with the rest so a container simply taken out of the
    /// window wakes the watch too, not only one animated out.
    private static let settledKeyPaths = ["sublayers", "bounds", "opacity",
                                          "position", "transform", "superlayer"]
    /// Frames of still shift, finger gone, before the link may pause:
    /// a tenth of a second at 120Hz, a fifth at 60, past any morph's
    /// tail still moving by more than the hundredth of a point the
    /// stillness is measured to.
    private static let settledStableFrames = 12

    private var displayLink: CADisplayLink?
    private weak var sourceWindow: UIWindow?
    /// The slot's center in the source window, as the finger landed --
    /// fixed for the press, so jiggle or a reflow behind the menu cannot
    /// move the target.
    private var slotCenter = CGPoint.zero
    private var iconSize: CGFloat = 0
    private var pressedAt: CFTimeInterval = 0
    private var pressEndedAt: CFTimeInterval?

    private weak var container: UIView?
    private weak var platter: UIView?
    private var containerSeenAt: CFTimeInterval = 0
    private var didDumpHierarchy = false
    private var containerBase = CGAffineTransform.identity
    /// The container's full-screen backdrop views and the transforms
    /// they were found with, held strongly only until cleanup.
    private var backdrops: [(view: UIView, base: CGAffineTransform)] = []
    private var appliedShift = CGPoint.zero
    private var peakShift = CGPoint.zero
    private var isFrozen = false
    private var platterSeenAt: CFTimeInterval = 0
    private var didLogSettled = false
    private var didLogWildShift = false
    /// How many times a container left the window soon after appearing
    /// and was looked for again: the highlight's container being swapped
    /// for the menu's must not end the watch, but a dismissal must.
    private var containerLosses = 0

    /// The most shift any safe-area clamp could ask for: the dock needs
    /// about 18 points, a landscape dock's edge or an end icon less.
    /// Asked for more, the platter is following the finger, not being
    /// clamped, and is let go.
    private static let maximumShift: CGFloat = 44

    // MARK: The press

    func pressBegan(key: String) {
        stop()
        guard let probe = probes[key]?.view, let window = probe.window, probe.bounds.width > 1 else {
            log("dock menu: no probe in a window, leaving the system menu alone")
            return
        }
        currentKey = key
        phase = .seeking
        sourceWindow = window
        slotCenter = probe.convert(CGPoint(x: probe.bounds.midX, y: probe.bounds.midY), to: window)
        iconSize = probe.bounds.width
        pressedAt = CACurrentMediaTime()
        pressEndedAt = nil
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        displayLink = link
        // Logged for every dock press, taps included: if a long press
        // leaves no such line, the button's pressed state never fired
        // and the watch never started, which no later line could show.
        log("dock menu: press, slot \(describe(slotCenter)) icon \(Int(iconSize))")
    }

    /// The finger left, or the system cancelled the press as it presented
    /// the menu. The watch goes on a little longer for the second.
    func pressEnded(key: String) {
        guard key == currentKey, phase != .idle else { return }
        if pressEndedAt == nil { pressEndedAt = CACurrentMediaTime() }
    }

    /// Stops holding the platter over the slot, leaving the shift as it
    /// is until the container leaves the window and is restored.
    func freeze(reason: String) {
        guard phase != .idle, !isFrozen else { return }
        guard container != nil else {
            stop()
            return
        }
        isFrozen = true
        // A settled watch sleeps on KVO with its link paused; a drag
        // hands the platter to the finger now, so it wakes here and
        // only waits, in dismissing, for the container to leave.
        if phase == .settled {
            removeSettledObservations()
            displayLink?.isPaused = false
        }
        phase = .dismissing
        log("dock menu: frozen (\(reason)) at shift \(describe(appliedShift))")
    }

    /// Ends the watch now, restoring anything shifted: a new press is
    /// starting over, the menu is gone, or none was ever found. Never
    /// a cell going away -- the singleton owns the watch, so churn
    /// under a presented menu leaves it standing. The probe registry
    /// is the dock's, not the press's, and stands through a stop.
    func stop() {
        removeSettledObservations()
        restore()
        phase = .idle
        currentKey = nil
        stableFrames = 0
        lastShift = nil
        displayLink?.invalidate()
        displayLink = nil
        container = nil
        platter = nil
        backdrops = []
        appliedShift = .zero
        peakShift = .zero
        isFrozen = false
        didDumpHierarchy = false
        didLogSettled = false
        didLogWildShift = false
        containerLosses = 0
        pressEndedAt = nil
    }

    @objc private nonisolated func tick() {
        MainActor.assumeIsolated { step() }
    }

    // MARK: Each frame

    private func step() {
        let now = CACurrentMediaTime()

        guard let container else {
            if let found = findContainer() {
                self.container = found
                phase = .morphing
                containerBase = found.transform
                containerSeenAt = now
                log("dock menu: container \(name(of: found)) frame \(describe(found.frame)) "
                    + "in \(found.window === sourceWindow ? "source" : "other") window, "
                    + "slot \(describe(slotCenter)) icon \(Int(iconSize)) "
                    + "safeInsets t\(Int(found.safeAreaInsets.top)) b\(Int(found.safeAreaInsets.bottom)) "
                    + "l\(Int(found.safeAreaInsets.left)) r\(Int(found.safeAreaInsets.right))")
            } else if let ended = pressEndedAt, now - ended > 1.2 {
                // Always logged, with how long the button said it was
                // pressed: a hold whose pressed state the system cancelled
                // early, before the menu appeared, is exactly the case a
                // duration threshold here would have hidden.
                log("dock menu: no context-menu container found "
                    + "(pressed \(Int((ended - pressedAt) * 1000))ms), system menu left alone")
                stop()
            } else if now - pressedAt > 15 {
                stop()
            }
            return
        }

        guard let window = container.window else {
            // A container that leaves soon after appearing may be the
            // highlight's, swapped for the menu's own; ending the watch
            // there would leave the real menu uncalibrated with nothing
            // in the log but this line. Look again a couple of times --
            // the press-ended grace above bounds each look, and the
            // platter still has to be found near this slot -- and only
            // a container that lived a while is taken for a dismissal.
            if !isFrozen, containerLosses < 2, now - containerSeenAt < 2 {
                containerLosses += 1
                log("dock menu: container left after \(Int((now - containerSeenAt) * 1000))ms, looking again")
                restore()
                self.container = nil
                phase = .seeking
                stableFrames = 0
                lastShift = nil
                platter = nil
                backdrops = []
                appliedShift = .zero
                didDumpHierarchy = false
                didLogSettled = false
                pressEndedAt = now
                return
            }
            log("dock menu: gone, peak shift \(describe(peakShift)), transforms restored")
            stop()
            return
        }
        if isFrozen { return }

        if platter == nil {
            adoptPlatter(in: container, window: window)
            if platter == nil {
                if !didDumpHierarchy, now - containerSeenAt > 0.5 {
                    didDumpHierarchy = true
                    log("dock menu: no platter recognised; hierarchy: \(dump(container))")
                }
                return
            }
        }
        guard let platter, platter.window === window,
              let drawn = Self.drawnCenter(of: platter, in: window) else {
            // The platter left without the container. That is the drag
            // taking it -- which the cell reports through the model
            // -- or the system swapping the highlight's platter for the
            // menu's, and freezing here would leave the real menu
            // uncalibrated for good. Look again instead: a drag's
            // container is on its way out, and nothing found near the
            // slot means nothing is shifted.
            log("dock menu: platter left the container, looking again")
            stableFrames = 0
            lastShift = nil
            self.platter = nil
            didLogSettled = false
            return
        }

        let target = targetCenter(in: window)
        // Feedback from the transform the container actually has, not
        // the one last applied: if the system's layout or animation
        // resets it, the applied shift would be added to the error it
        // no longer cancels, doubling every frame until the limit
        // below froze the watch with the menu still clamped. Read back,
        // a reset is just an error to cancel again this frame. The base
        // transform is identity in practice; a scaled or turned one
        // would only bias this by its own amount.
        let actual = CGPoint(x: container.transform.tx - containerBase.tx,
                             y: container.transform.ty - containerBase.ty)
        let shift = CGPoint(x: actual.x + target.x - drawn.x,
                            y: actual.y + target.y - drawn.y)
        guard abs(shift.x) <= Self.maximumShift, abs(shift.y) <= Self.maximumShift else {
            // One wild frame -- the platter measured mid-swap, or a
            // neighbouring icon's menu -- must not freeze the watch;
            // the frame is skipped and the last good shift stays, which
            // is all freezing would have drawn anyway. A real drag out
            // is frozen through the model.
            stableFrames = 0
            lastShift = nil
            if !didLogWildShift {
                didLogWildShift = true
                log("dock menu: shift \(describe(shift)) past any clamp, frame skipped "
                    + "drawn \(describe(drawn)) slot \(describe(target)) actual \(describe(actual))")
            }
            return
        }
        if !didLogSettled, now - platterSeenAt > 0.7 {
            didLogSettled = true
            log("dock menu: settled drawn \(describe(drawn)) slot \(describe(target)) "
                + "applied \(describe(appliedShift)) actual \(describe(actual)) "
                + "platter bounds \(describe(platter.bounds)) frame \(describe(platter.frame)) "
                + "container frame \(describe(container.frame))")
        }
        // Settled's evidence: the finger gone and the shift the
        // platter asks for holding still, to the hundredth of a point
        // the apply below already treats as nothing, frame after
        // frame. A morph still travelling, in or out, moves the shift
        // by more than that and keeps the count at nothing.
        if pressEndedAt != nil, let lastShift,
           abs(shift.x - lastShift.x) <= 0.01, abs(shift.y - lastShift.y) <= 0.01 {
            stableFrames += 1
        } else {
            stableFrames = 0
        }
        lastShift = shift
        if abs(shift.x - actual.x) > 0.01 || abs(shift.y - actual.y) > 0.01 {
            apply(shift)
        }
        if phase == .morphing, pressEndedAt != nil,
           stableFrames >= Self.settledStableFrames {
            enterSettled()
        }
    }

    /// The menu is standing still with no finger on it: pause the
    /// link and sleep on the layers' model values instead. The KVO
    /// is installed before the pause, and the shift last applied
    /// stands untouched through the sleep -- nothing here writes a
    /// transform while settled, so no wake is of our own making.
    private func enterSettled() {
        guard container != nil, platter != nil else { return }
        phase = .settled
        var layers: [CALayer] = []
        if let container { layers.append(container.layer) }
        if let platter { layers.append(platter.layer) }
        layers += backdrops.map { $0.view.layer }
        var seen = Set<ObjectIdentifier>()
        for layer in layers where seen.insert(ObjectIdentifier(layer)).inserted {
            for keyPath in Self.settledKeyPaths {
                layer.addObserver(self, forKeyPath: keyPath, options: [], context: nil)
            }
            settledObservations.append((layer, Self.settledKeyPaths))
        }
        displayLink?.isPaused = true
        log("dock menu: settled at shift \(describe(appliedShift)), link paused, "
            + "watching \(settledObservations.count) layers")
    }

    /// A settled layer's model value moved: the system is dismissing,
    /// morphing back or taking the menu away. Resume the link in
    /// dismissing and let the frames walk the shift back to nothing
    /// and end the watch when the container leaves, exactly as the
    /// unpaused watch did. A wake that turns out spurious -- a layout
    /// pass over a menu still standing -- costs only the old
    /// per-frame watch until the real dismissal; dismissing never
    /// settles again, so a morph out can never be slept through.
    private func wakeFromSettled() {
        guard phase == .settled else { return }
        removeSettledObservations()
        phase = .dismissing
        stableFrames = 0
        lastShift = nil
        displayLink?.isPaused = false
        log("dock menu: woken at shift \(describe(appliedShift)), dismissing")
    }

    private func removeSettledObservations() {
        for observation in settledObservations {
            for keyPath in observation.keyPaths {
                observation.layer.removeObserver(self, forKeyPath: keyPath)
            }
        }
        settledObservations = []
    }

    /// The settled KVO, and nothing else this object observes: any
    /// callback is a settled layer moving. Delivered on the thread
    /// that moved the model value, the main thread for the system's
    /// menu work, as the display link's tick already assumes.
    nonisolated override func observeValue(forKeyPath keyPath: String?, of object: Any?,
                                           change: [NSKeyValueChangeKey: Any]?,
                                           context: UnsafeMutableRawPointer?) {
        guard keyPath != nil else {
            super.observeValue(forKeyPath: keyPath, of: object, change: change, context: context)
            return
        }
        MainActor.assumeIsolated { wakeFromSettled() }
    }

    private func apply(_ shift: CGPoint) {
        guard let container else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container.transform = containerBase.concatenating(
            CGAffineTransform(translationX: shift.x, y: shift.y))
        for backdrop in backdrops {
            backdrop.view.transform = backdrop.base.concatenating(
                CGAffineTransform(translationX: -shift.x, y: -shift.y))
        }
        CATransaction.commit()
        appliedShift = shift
        if hypot(shift.x, shift.y) > hypot(peakShift.x, peakShift.y) { peakShift = shift }
    }

    private func restore() {
        guard container != nil || !backdrops.isEmpty else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        container?.transform = containerBase
        for backdrop in backdrops { backdrop.view.transform = backdrop.base }
        CATransaction.commit()
    }

    private func targetCenter(in window: UIWindow) -> CGPoint {
        guard let sourceWindow, sourceWindow !== window else { return slotCenter }
        return sourceWindow.convert(slotCenter, to: window)
    }

    /// Where a view's center is drawn this frame, through the
    /// presentation layers: each layer's animated bounds, anchor,
    /// transform and position, from the view up to the window. The model
    /// layers would give where the morph is going, and shifting by that
    /// at once would start the platter a clamp's width below the slot
    /// and let it rise into place. Sublayer transforms are not read; the
    /// menu's hierarchy has none worth the name, and one appearing would
    /// only bias the measurement, not break it.
    private static func drawnCenter(of view: UIView, in window: UIWindow) -> CGPoint? {
        let first = view.layer.presentation() ?? view.layer
        var point = CGPoint(x: first.bounds.midX, y: first.bounds.midY)
        var current: UIView? = view
        while let step = current, step !== window {
            let layer = step.layer.presentation() ?? step.layer
            let bounds = layer.bounds
            let anchor = CGPoint(x: bounds.minX + layer.anchorPoint.x * bounds.width,
                                 y: bounds.minY + layer.anchorPoint.y * bounds.height)
            let turned = CGPoint(x: point.x - anchor.x, y: point.y - anchor.y)
                .applying(CATransform3DGetAffineTransform(layer.transform))
            point = CGPoint(x: turned.x + layer.position.x, y: turned.y + layer.position.y)
            current = step.superview
        }
        return current === window ? point : nil
    }

    // MARK: Finding the system's menu

    /// The container the menu is presented in, in the icon's window
    /// first, then its scene's, then any other: multitasking has several
    /// windows and the desktop is not always the key one. Only one
    /// context menu is ever on screen, and this watch runs only from a
    /// press on this icon, so a menu found now is this icon's.
    private func findContainer() -> UIView? {
        var windows: [UIWindow] = []
        if let sourceWindow {
            windows.append(sourceWindow)
            windows += sourceWindow.windowScene?.windows.filter { $0 !== sourceWindow } ?? []
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let scene = scene as? UIWindowScene else { continue }
            windows += scene.windows.filter { window in !windows.contains { $0 === window } }
        }
        for window in windows {
            if let found = findContainer(in: window) { return found }
        }
        return nil
    }

    private func findContainer(in window: UIWindow) -> UIView? {
        // The container the system adds to the window itself
        // (_UIContextMenuContainerView, still so named on iOS 27) is
        // asked for first. A presented controller named for the context
        // menu may also exist, but its view need not be that container
        // -- it can be the actions' or the preview's own, with no
        // platter inside it -- and taking it first locked the watch
        // onto a view the platter search could never succeed in, with
        // no second look. Large, below, so a hold's highlight is never
        // taken for the menu.
        let views = descendants(of: window, depth: 3, limit: 400)
        if let named = views.first(where: { name(of: $0.view).contains("ContextMenuContainer") }) {
            return named.view
        }
        if let large = views.first(where: {
            name(of: $0.view).contains("ContextMenu")
                && $0.view.bounds.width >= window.bounds.width / 2
                && $0.view.bounds.height >= window.bounds.height / 2
        }) {
            return large.view
        }
        var controller = window.rootViewController?.presentedViewController
        while let presented = controller {
            let presentation = presented.presentationController.map { name(of: $0) } ?? ""
            if name(of: presented).contains("ContextMenu") || presentation.contains("ContextMenu"),
               presented.view.window === window,
               presented.view.bounds.width >= window.bounds.width / 2,
               presented.view.bounds.height >= window.bounds.height / 2 {
                return presented.view
            }
            controller = presented.presentedViewController
        }
        return nil
    }

    private func adoptPlatter(in container: UIView, window: UIWindow) {
        let target = targetCenter(in: window)
        let views = descendants(of: container, depth: 8, limit: 500).filter { !$0.view.isHidden }

        func center(of view: UIView) -> CGPoint {
            view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: window)
        }
        /// About the icon's size -- the platter's own bounds may carry its
        /// glass and shadow padding, and its growth is a transform over
        /// them -- roughly square, and near the slot it was clamped from.
        func isIconSized(_ view: UIView, reach: CGFloat, most: CGFloat = 2.2) -> Bool {
            let size = view.bounds.size
            guard size.width >= iconSize * 0.7, size.width <= iconSize * most,
                  size.height >= iconSize * 0.7, size.height <= iconSize * most,
                  size.width / max(size.height, 1) > 0.65,
                  size.width / max(size.height, 1) < 1.5 else { return false }
            let middle = center(of: view)
            return hypot(middle.x - target.x, middle.y - target.y) <= reach
        }

        // Breadth first throughout, so the shallowest match wins: the
        // platter itself, not the snapshot inside it.
        var found: (view: UIView, tier: String)?
        // A platter by name is allowed to be larger: its bounds may
        // carry a wide soft shadow around a 68-point icon, and its
        // center is the icon's however much padding is symmetric
        // around it. The shift limit still refuses anything whose
        // center is not really the slot's.
        if let match = views.first(where: { name(of: $0.view).contains("Platter") && isIconSized($0.view, reach: 200, most: 3.2) }) {
            found = (match.view, "platter name")
        } else if let match = views.first(where: {
            name(of: $0.view).contains("ContextMenu") && name(of: $0.view).contains("Preview")
                && isIconSized($0.view, reach: 160)
        }) {
            found = (match.view, "preview name")
        } else if let match = views.first(where: {
            isIconSized($0.view, reach: 90) && !isInsideMenuList($0.view, container: container)
        }) {
            found = (match.view, "icon-sized square")
        }
        guard let found else { return }

        platter = found.view
        platterSeenAt = CACurrentMediaTime()
        // On a second adoption the old backdrops still carry the
        // inverse shift; put them back before their transforms are
        // read as bases again, then re-apply the shift in force so the
        // new set is held against it from this frame.
        for backdrop in backdrops { backdrop.view.transform = backdrop.base }
        backdrops = []
        collectBackdrops(in: container, depth: 3, window: window, platter: found.view)
        if appliedShift != .zero { apply(appliedShift) }
        log("dock menu: platter \(name(of: found.view)) (\(found.tier)) "
            + "bounds \(describe(found.view.bounds)) center \(describe(center(of: found.view))) "
            + "slot \(describe(target)), backdrops "
            + (backdrops.isEmpty ? "none" : backdrops.map { name(of: $0.view) }.joined(separator: ",")))
    }

    private func isInsideMenuList(_ view: UIView, container: UIView) -> Bool {
        var current: UIView? = view
        while let step = current, step !== container {
            let stepName = name(of: step)
            if stepName.contains("Actions") || stepName.contains("MenuList") || stepName.contains("ListView")
                || step is UICollectionView || step is UITableView {
                return true
            }
            current = step.superview
        }
        return false
    }

    /// The container's full-screen backdrop views, shallowest only, so a
    /// wrapper and the blur inside it are never both shifted back. A
    /// backdrop is named for one, is an effect view, or draws nothing
    /// but itself -- a full-screen wrapper holding the menu must not be
    /// taken for one, or the menu would stay where the clamp put it.
    private func collectBackdrops(in view: UIView, depth: Int, window: UIWindow, platter: UIView) {
        guard depth > 0 else { return }
        for child in view.subviews where !child.isHidden {
            let childName = name(of: child)
            let isBackdrop = !platter.isDescendant(of: child)
                && child.bounds.width >= window.bounds.width * 0.9
                && child.bounds.height >= window.bounds.height * 0.9
                && (child is UIVisualEffectView || child.subviews.isEmpty
                    || childName.contains("Background") || childName.contains("Backdrop")
                    || childName.contains("Blur") || childName.contains("Dim") || childName.contains("Effect"))
            if isBackdrop {
                backdrops.append((child, child.transform))
            } else {
                collectBackdrops(in: child, depth: depth - 1, window: window, platter: platter)
            }
        }
    }

    private func descendants(of root: UIView, depth: Int, limit: Int = 200) -> [(view: UIView, depth: Int)] {
        var result: [(view: UIView, depth: Int)] = []
        var queue = root.subviews.map { (view: $0, depth: 1) }
        while !queue.isEmpty, result.count < limit {
            let next = queue.removeFirst()
            result.append(next)
            if next.depth < depth {
                queue += next.view.subviews.map { (view: $0, depth: next.depth + 1) }
            }
        }
        return result
    }

    // MARK: The log

    private func log(_ message: String) {
        LCNavLog("[LCNav] %@", message)
    }

    private func name(of object: AnyObject) -> String {
        NSStringFromClass(type(of: object))
    }

    private func describe(_ point: CGPoint) -> String {
        String(format: "(%.1f,%.1f)", point.x, point.y)
    }

    private func describe(_ rect: CGRect) -> String {
        String(format: "(%.0f,%.0f %.0fx%.0f)", rect.minX, rect.minY, rect.width, rect.height)
    }

    private func dump(_ root: UIView) -> String {
        ([(view: root, depth: 0)] + descendants(of: root, depth: 4, limit: 50))
            .map { "\(String(repeating: ".", count: $0.depth))\(name(of: $0.view))\(describe($0.view.frame))" }
            .joined(separator: " | ")
    }
}

/// A dock icon's button style: HomeIconButtonStyle's darkening, by the
/// same amount, and a report of whether the finger is on it, which is
/// when HomeDockContextMenu starts and ends its watch.
struct HomeDockIconButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .brightness(configuration.isPressed ? -0.3 : 0)
            .onChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
    }
}
