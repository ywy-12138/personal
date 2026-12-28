//
//  HomeNativeZoomHost.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// 允许边缘驱动与滚动/导航等其它识别器同时识别，避免手势途中被抢而取消回弹；
/// 但绝不允许它和系统真正的双指捏合关闭识别器同时驱动同一个 zoom 关闭交互
/// （两者同时驱动会让缩放互相叠加，出现放大虚影）。边缘单指一旦开始驱动，
/// 后落下的第二根手指不会再唤醒系统捏合，松手时也不会触发系统取消回弹。
final class EdgePinchGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    /// The system's dismissal pans bound to the driver with
    /// `require(toFail:)` — the mirror's own weak table, handed
    /// over in `makeDriver`, never a copy.
    var boundSystemPans = NSHashTable<UIGestureRecognizer>.weakObjects()

    /// The driver this delegate speaks for, whichever side of
    /// the question UIKit puts it on.
    func driver(in pair: (UIGestureRecognizer, UIGestureRecognizer))
        -> EdgePinchDismissDriver? {
        (pair.0 as? EdgePinchDismissDriver) ?? (pair.1 as? EdgePinchDismissDriver)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        // Over the section index the answer is
        // `AppsSectionIndexEdge`'s; everywhere else it is the
        // ordinary yes it has always been.
        if let driver = gestureRecognizer as? EdgePinchDismissDriver,
           driver.isOverSectionIndex {
            return AppsSectionIndexEdge.driverShouldBegin()
        }
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        // A bound system pan never runs alongside the driver:
        // its failure requirement already keeps it waiting, and
        // this is the same answer said in arbitration's other
        // voice, letters included.
        if let driver = driver(in: (gestureRecognizer, otherGestureRecognizer)) {
            let other = gestureRecognizer === driver
                ? otherGestureRecognizer : gestureRecognizer
            if boundSystemPans.contains(other) { return false }
        }
        // Two edge drivers never drive together: a cover
        // dismissing under the next cover standing (Settings
        // under Sources, a guest over a built-in screen) left
        // both on the window, and simultaneous recognition --
        // this delegate's ordinary yes -- let both claim the
        // same edge touch and dispatch to two presentations'
        // dismissal interactions at once. The first to begin
        // owns the touch; the other fails, and its reset
        // settles its owner as the spring-back it is.
        if gestureRecognizer is EdgePinchDismissDriver,
           otherGestureRecognizer is EdgePinchDismissDriver {
            return false
        }
        if let driver = driver(in: (gestureRecognizer, otherGestureRecognizer)),
           driver.isOverSectionIndex {
            // The letters' arbitration: simultaneous with the
            // index and the scroll pan, never with the system's
            // own pinch (see `AppsSectionIndexEdge`).
            let other = gestureRecognizer === driver
                ? otherGestureRecognizer : gestureRecognizer
            return AppsSectionIndexEdge.shouldRecognizeSimultaneously(
                with: other, systemPinch: driver.systemPinch)
        }
        if let driver = gestureRecognizer as? EdgePinchDismissDriver,
           let systemPinch = driver.systemPinch, systemPinch === otherGestureRecognizer {
            return false
        }
        if let driver = otherGestureRecognizer as? EdgePinchDismissDriver,
           let systemPinch = driver.systemPinch, systemPinch === gestureRecognizer {
            return false
        }
        return true
    }

    /// No failure requirement in either direction over the
    /// letters: the driver does not wait for the index to
    /// fail, and the index may not require the driver to fail
    /// first (see `AppsSectionIndexEdge`). Off that rim the
    /// answers are the defaults they have always been, so no
    /// other page's arbitration changes.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let driver = driver(in: (gestureRecognizer, otherGestureRecognizer)),
              driver.isOverSectionIndex else { return false }
        let other = gestureRecognizer === driver
            ? otherGestureRecognizer : gestureRecognizer
        return AppsSectionIndexEdge.shouldRequireFailure(
            of: other, systemPinch: driver.systemPinch)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let driver = driver(in: (gestureRecognizer, otherGestureRecognizer)),
              driver.isOverSectionIndex else { return false }
        let other = gestureRecognizer === driver
            ? otherGestureRecognizer : gestureRecognizer
        return AppsSectionIndexEdge.shouldBeRequiredToFail(
            by: other, systemPinch: driver.systemPinch)
    }
}

/// SwiftUI bridge that installs the edge driver on the presented
/// Settings/Sources screen.
@MainActor
struct HomeNativeZoomHost: UIViewRepresentable {
    let enabled: Bool
    var diagnosticLabel = "settings"
    /// The edge pause that opens the cards, for a screen that has
    /// a card to open them from (Settings/Sources on a phone);
    /// nil leaves the driver never dwelling, as before.
    var onHold: ((CGFloat, LCEdgeSide?) -> Bool)? = nil
    var onHoldArmedMoved: ((CGFloat, CGRect?) -> Void)? = nil
    var onCrossPageClose: ((CGRect?) -> Bool)? = nil
    /// Who was presented and in which window, each time the host
    /// attaches: the card session's way to the view it pictures
    /// and the coordinator it waits on, neither of which SwiftUI
    /// hands the screen itself.
    var onInstall: ((UIViewController?, UIWindow) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.enabled = enabled
        context.coordinator.mirror.diagnosticLabel = diagnosticLabel
        context.coordinator.onHold = onHold
        context.coordinator.mirror.onEdgeHoldArmedMoved = onHoldArmedMoved
        context.coordinator.mirror.onEdgeCrossPageClose = onCrossPageClose
        context.coordinator.onInstall = onInstall
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.onHold = onHold
        context.coordinator.mirror.onEdgeHoldArmedMoved = onHoldArmedMoved
        context.coordinator.mirror.onEdgeCrossPageClose = onCrossPageClose
        context.coordinator.onInstall = onInstall
        view.attachIfNeeded()
        view.ensureOpaqueBacking()
    }

    static func dismantleUIView(_ view: HostView, coordinator: Coordinator) {
        coordinator.remove()
    }

    final class HostView: UIView {
        weak var coordinator: Coordinator?
        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                coordinator?.remove()
            } else {
                attachIfNeeded()
                ensureOpaqueBacking()
            }
        }

        func attachIfNeeded() {
            guard let window else { return }
            coordinator?.install(on: window, presentedController: enclosingViewController())
        }

        weak var backedController: UIViewController?

        func enclosingViewController() -> UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }

        func ensureOpaqueBacking() {
            // Once per controller: this ran on every SwiftUI
            // update -- responder-chain walk plus a background
            // write that invalidates the presented view -- for a
            // colour that never changes under one presentation.
            guard let controller = enclosingViewController(),
                  backedController !== controller else { return }
            backedController = controller
            controller.view.backgroundColor = .systemBackground
        }
    }

    @MainActor
    final class Coordinator {
        var enabled = false
        let mirror = HomeNativeZoomMirror()
        /// Kept in step with the representable's, and handed to
        /// the mirror at once: the driver may already stand, and
        /// its `holdSupported` follows this through the mirror.
        var onHold: ((CGFloat, LCEdgeSide?) -> Bool)? {
            didSet { mirror.onEdgeInteractionHeld = onHold }
        }
        var onInstall: ((UIViewController?, UIWindow) -> Void)?
        weak var installedWindow: UIWindow?
        weak var installedController: UIViewController?

        func install(on window: UIWindow, presentedController: UIViewController?) {
            guard enabled else { return }
            _ = mirror.install(in: window, presentedController: presentedController)
            // The owner's note is per (controller, window), not
            // per SwiftUI update: it rewrote the cover registry
            // dictionaries on every update of the presented
            // screen, gesture frames included.
            if installedWindow !== window
                || installedController !== presentedController {
                installedWindow = window
                installedController = presentedController
                onInstall?(presentedController, window)
            }
        }

        func remove() {
            installedWindow = nil
            installedController = nil
            mirror.remove()
        }
    }
}
