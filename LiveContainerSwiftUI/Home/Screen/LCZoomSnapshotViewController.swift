//
//  LCZoomSnapshotViewController.swift
//  LiveContainerSwiftUI
//
//  A still picture, presented and dismissed by the system's own zoom
//  transition — the same one the Settings and app-source pages use.
//
//  An app window here shows a guest process's remote rendering layer, and the
//  system will not put a foreign layer into its transition: it plays the zoom
//  on plain views only. iOS itself solves this the same way — what zooms out of
//  the icon on the Home Screen is the app's snapshot, not the running app. So
//  this controller carries a snapshot of the window, the system animates it from
//  the icon and back into it, and the live window is only shown once the
//  entrance has finished (and its scene hidden again the moment a close gesture
//  begins, revealing a picture taken that same instant).
//
//  The edge swipes that close it do NOT live here or on the host window: a touch
//  that starts on the guest scene goes straight to the guest process, so a
//  window-level gesture never sees it (which is exactly why Settings, all host
//  views, worked and an app did not). The window puts this controller's two
//  sensor strips inside its own container, above the scene, and the drivers on
//  those strips feed the system's pinch dismissal — same transition, same
//  curve, same spring as Settings.
//

import Combine
import UIKit

/// The app whose desktop icon a system zoom presentation is currently
/// standing in for, or nil. The zoom's source is a transparent stand-in
/// at the icon's frame (the real icon is SwiftUI's and cannot be handed
/// to UIKit), so without this the real icon stayed sitting on the desktop
/// while its app grew out of it and shrank back into it — the one thing
/// the system's own zoom never shows. The window sets it as it presents
/// and clears it, only if it is still its own, as the presentation comes
/// down; `HomeAppIcon` hides just the icon picture for it, name left
/// standing, as iOS does.
///
/// Its own tiny object, not a published property on the dock manager:
/// every desktop icon observes this, and observing the manager would
/// force the whole multitask dock (hosting view on the stage, hosting
/// controller, defaults and shake listeners) into existence on the
/// desktop's first frame, then re-render every icon on any of the
/// manager's published changes — a defaults write included.
@objc(LCZoomHiddenIconState)
final class LCZoomHiddenIconState: NSObject, ObservableObject {
    @objc static let shared = LCZoomHiddenIconState()
    @Published @objc var bundleId: String?
    private override init() { super.init() }
}

@objc(LCZoomSnapshotViewController)
final class LCZoomSnapshotViewController: UIViewController {

    /// The picture the system scales. Exactly one at a time: the window
    /// replaces it with a fresh capture before every close, and hands back the
    /// last one on a reopen, so it is never blank or from an earlier screen.
    private var snapshot: UIView?
    /// Where the system takes its geometry from — the tapped icon's frame,
    /// inside the presenting controller's own hierarchy.
    private weak var sourceView: UIView?

    private let mirror = HomeNativeZoomMirror()
    private var isDismissing = false
    /// A close gesture ran and its outcome is not settled yet: the live window
    /// is hidden under this picture until the system either finishes or springs
    /// back, and exactly one of those must be reported.
    private var interactionUnsettled = false
    private var settlePoll: DispatchWorkItem?

    /// A close gesture has begun: capture the scene as it is right now, hand it
    /// to `updateSnapshot`, then hide the live scene (not the whole window —
    /// the strip carrying the gesture is in it, and hiding it would cancel the
    /// touch mid-swipe).
    @objc var onInteractionBegan: (() -> Void)?
    /// That gesture ended without closing: the window must show itself again.
    @objc var onInteractionCancelled: (() -> Void)?
    /// The presentation is gone by the user's hand: the app is back home.
    @objc var onDismissed: (() -> Void)?
    /// Left-edge arbitration, asked synchronously in the strip's hit test: true
    /// only when the guest is positively on a root screen.
    @objc var leftEdgeShouldClaim: (() -> Bool)?

    /// `initWithSnapshotView:sourceView:` from Objective-C.
    @objc init(withSnapshotView snapshotView: UIView?, sourceView: UIView?) {
        self.snapshot = snapshotView
        self.sourceView = sourceView
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        // The host's status bar arrangement (the guest's own, or the fix that
        // hides it) stands: this picture must not take the status bar over and
        // hand it back changed on dismissal.
        modalPresentationCapturesStatusBarAppearance = false
        // The system's zoom transition (iOS 18+): it grows out of `sourceView`
        // and shrinks back into it, with its own curve, its own spring and its
        // own pinch-to-dismiss interaction — nothing here animates by hand.
        if #available(iOS 18.0, *), let sourceView {
            preferredTransition = .zoom { _ in sourceView }
        }
        mirror.onEdgeInteractionBegan = { [weak self] in
            guard let self else { return }
            self.interactionUnsettled = true
            self.onInteractionBegan?()
        }
        mirror.onEdgeInteractionEnded = { [weak self] in
            self?.interactionEnded()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // While the guest's first frame is still coming, this is what fills the
        // screen — the same plain background an app shows while it launches,
        // never a black flash. A cold launch has no picture and shows this.
        view.backgroundColor = .systemBackground
        if let snapshot { install(snapshot) }
    }

    private func install(_ picture: UIView) {
        picture.frame = view.bounds
        picture.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        picture.isUserInteractionEnabled = false
        picture.isHidden = false
        // At the very back, always: the live window is this controller's
        // child, above the picture, and a fresh capture taken as a close
        // gesture begins must not land over it — a cancelled gesture would
        // restore the window under a still picture that takes no touches.
        view.insertSubview(picture, at: 0)
    }

    /// Replaces the picture with a fresh capture, dropping the old one: one
    /// snapshot exists at a time, and it is of the screen being closed.
    @objc func updateSnapshot(_ picture: UIView?) {
        // A capture is only handed over when the picture is about to be
        // what the system animates, so it shows — including when the
        // capture failed and the last picture stands in.
        guard let picture, picture !== snapshot else {
            if let snapshot {
                if snapshot.superview == nil { install(snapshot) }
                snapshot.isHidden = false
            }
            return
        }
        snapshot?.removeFromSuperview()
        snapshot = picture
        if isViewLoaded { install(picture) }
    }

    /// The live window is back above the picture: the picture goes out of
    /// the render tree instead of sitting full-screen under a running
    /// guest for the presentation's whole life, composited every frame
    /// for nothing. `updateSnapshot` shows it again the moment a close
    /// begins, which is the only time it is ever seen.
    @objc func setSnapshotHidden(_ hidden: Bool) {
        snapshot?.isHidden = hidden
    }

    /// The two edge sensors (left, right), for the window to place inside its
    /// container above the guest scene and below its traffic lights.
    @objc func edgeSensorViews() -> [UIView] {
        mirror.sensorViews { [weak self] in self?.leftEdgeShouldClaim?() ?? false }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // Appearing again after a close gesture is the system saying it sprang
        // back — the surest cancel signal there is.
        if interactionUnsettled, presentingViewController != nil {
            settleInteraction(closed: false)
        }
        if let window = view.window {
            mirror.install(in: window, presentedController: self)
        }
    }

    // MARK: - How a close gesture settled

    /// The finger is gone; the system now either finishes shrinking into the
    /// icon or springs back. Its transition coordinator knows which, so ask it
    /// instead of guessing a duration (a fixed half second restored the live
    /// window over a slow spring, and left a fast one showing a still picture
    /// that took no touches). Polling only backs the coordinator up, for a
    /// dismissal the system runs without one.
    private func interactionEnded() {
        guard interactionUnsettled else { return }
        if let coordinator = transitionCoordinator {
            coordinator.animate(alongsideTransition: nil) { [weak self] context in
                guard let self else { return }
                if context.isCancelled {
                    self.settleInteraction(closed: false)
                }
                // Not cancelled: viewDidDisappear reports the dismissal itself.
            }
        }
        pollForSettle(deadline: Date().addingTimeInterval(2.5))
    }

    private func pollForSettle(deadline: Date) {
        settlePoll?.cancel()
        var work: DispatchWorkItem?
        work = DispatchWorkItem { [weak self] in
            guard let self, self.interactionUnsettled else { return }
            if self.presentingViewController == nil {
                return // Gone; viewDidDisappear owns that report.
            }
            if !self.isBeingDismissed, self.transitionCoordinator == nil {
                self.settleInteraction(closed: false)
                return
            }
            if Date() < deadline {
                self.pollForSettle(deadline: deadline)
            } else {
                // The deadline is the deadline, `isBeingDismissed` or not:
                // a dismissal the system still claims to be running after
                // this long is one that is never going to report, and
                // gating on it left a still picture holding the screen
                // with the live window hidden under it. Still presented
                // (the nil-presenter case returned above), so the window
                // comes back; if the dismissal does land after all,
                // viewDidDisappear tears it down as usual.
                self.settleInteraction(closed: false)
            }
            _ = work
        }
        settlePoll = work
        if let work {
            // A beat first: the coordinator for the dismissal the gesture just
            // started may not exist on the very turn the finger lifted.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        }
    }

    private func settleInteraction(closed: Bool) {
        guard interactionUnsettled else { return }
        interactionUnsettled = false
        settlePoll?.cancel()
        settlePoll = nil
        if !closed { onInteractionCancelled?() }
    }

    /// Closes the same way: the system shrinks this picture into the icon.
    /// Dismissal by code reports through `completion` alone — `onDismissed` is
    /// the user's hand, and firing both ran the window's teardown twice.
    @objc(dismissZoomAnimated:completion:)
    func dismissZoom(animated: Bool, completion: (() -> Void)?) {
        guard !isDismissing else {
            completion?()
            return
        }
        isDismissing = true
        interactionUnsettled = false
        settlePoll?.cancel()
        settlePoll = nil
        onDismissed = nil
        mirror.remove()
        guard let presenter = presentingViewController else {
            completion?()
            return
        }
        presenter.dismiss(animated: animated) {
            completion?()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Still presenting something else? Then this only stepped aside.
        guard presentingViewController == nil else { return }
        interactionUnsettled = false
        settlePoll?.cancel()
        settlePoll = nil
        mirror.remove()
        let handler = onDismissed
        onDismissed = nil
        handler?()
    }
}
