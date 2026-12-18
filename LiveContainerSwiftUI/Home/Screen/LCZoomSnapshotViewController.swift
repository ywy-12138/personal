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
//  entrance has finished (and hidden again the moment a close gesture begins,
//  revealing a picture of exactly what was on screen).
//

import UIKit

@objc(LCZoomSnapshotViewController)
final class LCZoomSnapshotViewController: UIViewController {

    /// The picture the system scales: a snapshot view of the live window.
    private let snapshot: UIView?
    /// Where the system takes its geometry from — the tapped icon's frame.
    private weak var sourceView: UIView?

    private var mirror: HomeNativeZoomMirror?
    private var isDismissing = false

    /// The window should hide itself: a close gesture has begun and the system
    /// is now scaling this picture, which looks exactly like the live window.
    @objc var onInteractionBegan: (() -> Void)?
    /// That gesture ended without closing: the window must show itself again.
    @objc var onInteractionCancelled: (() -> Void)?
    /// The presentation is gone: the app is back on the Home Screen.
    @objc var onDismissed: (() -> Void)?

    /// `initWithSnapshotView:sourceView:` from Objective-C.
    @objc init(withSnapshotView snapshotView: UIView?, sourceView: UIView?) {
        self.snapshot = snapshotView
        self.sourceView = sourceView
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .fullScreen
        // The system's zoom transition (iOS 18+): it grows out of `sourceView`
        // and shrinks back into it, with its own curve, its own spring and its
        // own pinch-to-dismiss interaction — nothing here animates by hand.
        if #available(iOS 18.0, *), let sourceView {
            preferredTransition = .zoom { _ in sourceView }
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        // While the guest's first frame is still coming, this is what fills the
        // screen — the same plain background an app shows while it launches,
        // never a black flash.
        view.backgroundColor = .systemBackground
        if let snapshot {
            snapshot.frame = view.bounds
            snapshot.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(snapshot)
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        installEdgeDismissIfNeeded()
    }

    /// Left and right edge swipes drive the system's own close interaction —
    /// the driver the Settings and app-source pages already use, so the feel is
    /// identical by construction.
    private func installEdgeDismissIfNeeded() {
        guard mirror == nil, let window = view.window else { return }
        let mirror = HomeNativeZoomMirror(edgeWidth: 34)
        mirror.onEdgeInteractionBegan = { [weak self] in
            self?.onInteractionBegan?()
        }
        mirror.onEdgeInteractionEnded = { [weak self] in
            guard let self else { return }
            // The system settles its own way: either it finishes shrinking into
            // the icon (this controller is being dismissed) or it springs back
            // to full screen. Only the second case needs the window back.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                guard let self, self.presentingViewController != nil, !self.isBeingDismissed else { return }
                self.onInteractionCancelled?()
            }
        }
        mirror.install(in: window, presentedController: self)
        self.mirror = mirror
    }

    /// Closes the same way: the system shrinks this picture into the icon.
    @objc(dismissZoomAnimated:completion:)
    func dismissZoom(animated: Bool, completion: (() -> Void)?) {
        guard !isDismissing else { return }
        isDismissing = true
        mirror?.remove()
        mirror = nil
        let presenter = presentingViewController
        presenter?.dismiss(animated: animated) {
            completion?()
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        // Still presenting something else? Then this only stepped aside.
        guard presentingViewController == nil else { return }
        mirror?.remove()
        mirror = nil
        let handler = onDismissed
        onDismissed = nil
        handler?()
    }
}