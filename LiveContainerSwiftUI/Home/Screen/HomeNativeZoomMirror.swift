//
//  HomeNativeZoomMirror.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC

enum LCEdgeSide { case left, right }

/// A narrow sensor strip sitting *inside* a guest window's container, above
/// the guest scene — the one spot proven to receive touches over a remote
/// scene (the drag strip and the tap-outside scrim live there too). A gesture
/// on the host window never sees a touch that starts on the scene: the system
/// routes those straight to the guest process, which is why the window-level
/// driver that works for Settings (all host views) cannot work over an app.
///
/// The right strip always claims its touch (going home). The left strip asks
/// its gate first — synchronously, inside the hit test — and declining means
/// the touch falls through to the scene below untouched, so the guest's own
/// interactive pop runs exactly as if the strip were not there.
///
/// The strip only *claims* the touch; it carries no recognizer of its own.
/// The driver lives on the window, exactly as it does for Settings, and
/// recognises a strip touch by `touch.view`. A driver on the 24-point strip
/// itself (exclusive touch, touches cancelled in the view, the system's
/// targets copied onto it after the fact) tracked the finger on device but
/// never moved the system's dismissal with it — the cover only closed when
/// the release fallback fired. Whatever the private interaction checks
/// about the recognizer feeding it, the window-level shape is the one
/// proven to follow the finger, so the guest now uses that shape verbatim
/// and the strips are reduced to touch arbitration.
final class LCEdgeSensorView: UIView {
    let side: LCEdgeSide
    /// Left only: true unless the guest is confirmed able to go back.
    var shouldClaim: (() -> Bool)?

    init(side: LCEdgeSide) {
        self.side = side
        super.init(frame: .zero)
        // The same faintest tint the drag strip carries, and nothing else:
        // a fully clear view does not claim touches over the guest scene in
        // this window stack. A stretched near-clear `layer.contents` pixel
        // was added here on a touch-deferring theory and was plainly
        // visible as a pale band down the right edge on device, while the
        // plain tinted top strip claims its touches fine — so one layer,
        // like the top strip, view alpha untouched, not opaque.
        backgroundColor = UIColor(white: 1, alpha: 0.01)
        alpha = 1
        isOpaque = false
        accessibilityElementsHidden = true
        // No exclusive touch either: the window's driver must be offered
        // this touch as an ancestor's recognizer, and exclusivity is one
        // more difference from the accepted Settings shape for nothing.
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard super.point(inside: point, with: event) else { return false }
        // The left gate is asked unconditionally, event or no event. An
        // `event != nil` loophole here meant a probe with no event (and any
        // routing pass that asks before the event exists) saw the strip
        // claim the edge, and a tinted host view that has claimed a touch
        // cannot hand it on to the guest afterwards — level 2 went home.
        // The window also physically hides this strip whenever the guest
        // is confirmed able to go back; this is the belt to that brace.
        guard side == .left else { return true }
        return shouldClaim?() ?? false
    }
}

/// 左右边缘滑动返回，驱动的是系统 zoom 全屏呈现自带的“捏合关闭”交互
/// （`_UITransformGestureRecognizer` / `_UIPinchDismissSubInteraction.handlePinch:`）。
/// 动画、缩小、跟手、松手落回图标全部由系统原生 zoom 转场完成；
/// 这里只负责把边缘单指滑动换算成捏合关闭连续的 scale / velocity / location 输入，
/// 不做任何 layer 位移、缩放补偿、镜像或自写动画。
@MainActor
final class HomeNativeZoomMirror {
    private weak var installedWindow: UIWindow?
    /// The one driver, on the window, guest and Settings alike.
    private var driver: EdgePinchDismissDriver?
    private var strips: [LCEdgeSensorView] = []
    /// A close gesture has begun: whoever put a live view above the presented
    /// picture must step it aside now, or the system's scaling would be
    /// hidden under it. Nil for Settings/Sources, which have nothing above.
    var onEdgeInteractionBegan: (() -> Void)?
    /// That gesture let go, with how far it travelled (a share of the
    /// driver's span) and its release velocity, so the owner can tell a
    /// swipe that meant to close from one that sprang back — and close it
    /// itself, animated, if no system interaction ever took the gesture.
    var onEdgeInteractionEnded: ((CGFloat, CGFloat) -> Void)?
    private weak var nativeLeftEdgePan: UIGestureRecognizer?
    private weak var presentedController: UIViewController?
    private var retries: [DispatchWorkItem] = []
    private var leftPanSuppression: [DispatchWorkItem] = []
    private var isInstalledFlag = false
    private let gestureDelegate = EdgePinchGestureDelegate()
    /// False while a guest cover's entrance is still running: a swipe
    /// caught mid-transition fed the dismissal a picture the system was
    /// still growing, and on device the screen ran off to the top of the
    /// display. The snapshot controller turns this off at birth and on
    /// when the presentation has settled. Settings/Sources never touch
    /// it, so their accepted behaviour is unchanged.
    var edgeInteractionEnabled = true {
        didSet { driver?.isTrackingEnabled = edgeInteractionEnabled }
    }

    /// The two edge sensors for a guest window, for the window to place inside
    /// its own container above the scene (left first). They claim touches
    /// only; the driver is made on the window at `install` and knows a strip
    /// touch by `touch.view`. A scene touch never reaches the host at all,
    /// but a touch a host strip has claimed is an ordinary host touch, and
    /// an ancestor's recognizer is offered it like any other.
    /// `leftGate` is asked synchronously in the left strip's hit test.
    func sensorViews(leftGate: @escaping () -> Bool) -> [UIView] {
        if strips.isEmpty {
            let left = LCEdgeSensorView(side: .left)
            left.shouldClaim = leftGate
            strips = [left, LCEdgeSensorView(side: .right)]
        } else {
            strips.first?.shouldClaim = leftGate
        }
        for strip in strips { strip.isUserInteractionEnabled = true }
        return strips
    }

    /// The guest's one window driver, made at `install` whether or not the
    /// system's pinch dismissal has been found yet: tracking the finger
    /// never waits for it, the targets join whenever a scan lands, and a
    /// swipe that still has no system interaction behind it closes the
    /// cover animated on release instead of doing nothing. Settings keeps
    /// its old shape — its driver is made in `attempt`, with the targets.
    private func ensureWindowDriver(in window: UIWindow) {
        if let driver {
            if driver.view === window { return }
            // A driver from another window carries that presentation's
            // targets; it never moves house.
            driver.view?.removeGestureRecognizer(driver)
            self.driver = nil
            isInstalledFlag = false
        }
        let gesture = makeDriver(guest: true)
        gesture.driverWindow = window
        window.addGestureRecognizer(gesture)
        driver = gesture
    }

    private func makeDriver(guest: Bool) -> EdgePinchDismissDriver {
        let gesture = EdgePinchDismissDriver(target: nil, action: nil)
        // Verbatim the accepted Settings shape, guest included: on the
        // window, touches not cancelled in the view, nothing delayed.
        gesture.cancelsTouchesInView = false
        gesture.delaysTouchesBegan = false
        gesture.delegate = gestureDelegate
        gesture.isTrackingEnabled = edgeInteractionEnabled
        if guest {
            gesture.claimsOnlyStrips = true
            gesture.leftStrip = strips.first
            gesture.rightStrip = strips.last
        }
        gesture.onBegan = { [weak self] in self?.onEdgeInteractionBegan?() }
        gesture.onEnded = { [weak self] progress, velocity in
            self?.onEdgeInteractionEnded?(progress, velocity)
        }
        gesture.onTouchBegan = { [weak self] window in
            // The surest scan there is: a finger is on the edge, the
            // presentation has long settled, and whatever dismissal
            // interaction the system was ever going to install is in the
            // window now. Timed retries can all miss a late or lazily
            // installed interaction; this cannot.
            guard let self, !self.isInstalledFlag else { return }
            self.attempt(in: window)
            if !self.isInstalledFlag {
                NSLog("[LCNav] edge touch: no system pinch dismissal found in window; release fallback armed")
            }
        }
        return gesture
    }

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, isInstalledFlag { return true }
        // `installedWindow` is the window this mirror is working in, set
        // below whether or not the pinch has been found: asking again in
        // the same window (viewWillAppear, then viewDidAppear) must not
        // tear the guest's driver down and remake it.
        if let installedWindow, window !== installedWindow { remove(detachingStrips: false) }
        installedWindow = window
        self.presentedController = presentedController
        if !strips.isEmpty { ensureWindowDriver(in: window) }

        // 系统左缘 pan 可能比捏合驱动晚装上，也可能被系统重新启用，
        // 在呈现后的几秒内持续压住它，避免左缘两个手势互相抢导致松手回弹。
        scheduleLeftPanSuppression(in: window)
        // 系统的关闭交互在呈现动画结束后才装上，按多个时间点重试。
        attempt(in: window)
        if isInstalledFlag { return true }
        retries.forEach { $0.cancel() }
        retries.removeAll()
        for delay in [0.1, 0.25, 0.45, 0.7, 1.0, 1.4, 2.0, 2.8, 3.8, 5.0, 7.0] {
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window else { return }
                if let work { self.retries.removeAll { $0 === work } }
                guard !self.isInstalledFlag else { return }
                self.attempt(in: window)
            }
            if let work {
                retries.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
        return isInstalledFlag
    }

    private func attempt(in window: UIWindow) {
        guard !isInstalledFlag else { return }
        guard let source = findPinchDismiss(in: window) else { return }
        let pairs = Self.targetPairs(of: source)
        guard !pairs.isEmpty else { return }

        if strips.isEmpty {
            // Settings/Sources, unchanged: 左缘系统 pan 与我们的左缘触发
            // 二选一，避免它抢走左缘手势。That path is accepted on device
            // and keeps its exact old behaviour, bare screen-edge rule and
            // all — the exact guest rule below is not worth re-testing it.
            Self.disableNativeLeftEdgePans(in: window)
        } else {
            // Guest: the system's zoom edge pans off, exactly matched and
            // all of them. The original pinch stays enabled — Settings
            // never disables it and works; disabling it here may switch
            // off the very interaction our copied target feeds.
            Self.disableNativeZoomEdgePans(in: window)
        }

        if strips.isEmpty {
            let gesture = makeDriver(guest: false)
            gesture.driverWindow = window
            for pair in pairs {
                gesture.addTarget(pair.target, action: pair.action)
            }
            gesture.pinchTargetsInstalled = true
            window.addGestureRecognizer(gesture)
            driver = gesture
        } else {
            // The one window driver, already tracking fingers since
            // `install`; the system's pinch targets simply join it.
            // Everything after the touch lands — scale, velocity, release
            // — is the very driver Settings/Sources use, unchanged.
            ensureWindowDriver(in: window)
            guard let gesture = driver else { return }
            for pair in pairs {
                gesture.addTarget(pair.target, action: pair.action)
            }
            gesture.pinchTargetsInstalled = true
        }
        NSLog("[LCNav] system pinch dismissal installed on window driver (%@), guest=%@",
              NSStringFromClass(type(of: source)), strips.isEmpty ? "no" : "yes")
        installedWindow = window
        isInstalledFlag = true

    }

    func remove(detachingStrips: Bool = true) {
        retries.forEach { $0.cancel() }
        retries.removeAll()
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        // The driver always goes, teardown or window change alike: it is
        // on a window and may carry that presentation's pinch targets, so
        // leaving it would let a dead cover's driver claim edges under the
        // next presentation — a Settings cover's, or another guest's. A
        // window change remakes it at the next `install`; the strips are
        // the window's own views and only a teardown takes them.
        if let driver { driver.view?.removeGestureRecognizer(driver) }
        driver = nil
        if detachingStrips {
            for strip in strips { strip.removeFromSuperview() }
            strips = []
        }
        nativeLeftEdgePan?.isEnabled = true
        nativeLeftEdgePan = nil
        // The system's edge dismiss recognizers are NOT re-enabled: they
        // belong to the presentation that is coming down, and turning them
        // back on mid-dismissal would hand the dismissal a second driver.
        // They die with the transition.
        presentedController = nil
        installedWindow = nil
        isInstalledFlag = false
    }

    var isInstalled: Bool { isInstalledFlag }

    // MARK: 查找系统的关闭驱动

    private static func allRecognizers(in window: UIWindow) -> [UIGestureRecognizer] {
        var roots: [UIView] = [window]
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for candidate in windowScene.windows where !roots.contains(where: { $0 === candidate }) {
                roots.append(candidate)
            }
        }
        var result: [UIGestureRecognizer] = []
        for root in roots {
            collect(in: root, into: &result)
        }
        return result
    }

    private static func collect(in view: UIView, into result: inout [UIGestureRecognizer]) {
        if let recognizers = view.gestureRecognizers {
            for recognizer in recognizers where !result.contains(where: { $0 === recognizer }) {
                result.append(recognizer)
            }
        }
        for subview in view.subviews {
            collect(in: subview, into: &result)
        }
    }

    /// Where the dismissal is looked for, nearest first: the presented
    /// view and its ancestors up to the window (the presentation container
    /// the system hangs its dismissal on is one of them), then the rest of
    /// this window, then every other window. Through the SwiftUI cover the
    /// desktop stays in the window under the presentation, so a flat
    /// hierarchy walk meets the desktop's recognizers first — which is how
    /// a loose match copies a bystander. Tiers keep the loose passes, but
    /// make them look at this cover before anything else.
    private func recognizerTiers(in window: UIWindow) -> [[UIGestureRecognizer]] {
        var seen: [UIGestureRecognizer] = []
        func fresh(_ list: [UIGestureRecognizer]) -> [UIGestureRecognizer] {
            let result = list.filter { recognizer in
                !(recognizer is EdgePinchDismissDriver)
                    && !seen.contains(where: { $0 === recognizer })
            }
            seen += result
            return result
        }
        var ancestors: [UIGestureRecognizer] = []
        var view = presentedController?.viewIfLoaded
        while let current = view {
            ancestors += current.gestureRecognizers ?? []
            if current === window { break }
            view = current.superview
        }
        var inWindow: [UIGestureRecognizer] = []
        Self.collect(in: window, into: &inWindow)
        return [fresh(ancestors), fresh(inWindow), fresh(Self.allRecognizers(in: window))]
    }

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    private func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        let tiers = recognizerTiers(in: window)
        func names(_ recognizer: UIGestureRecognizer) -> (className: String, pairs: [(selector: String, targetClass: String)]) {
            (NSStringFromClass(type(of: recognizer)).lowercased(),
             Self.targetPairs(of: recognizer).map {
                 (NSStringFromSelector($0.action).lowercased(),
                  NSStringFromClass(type(of: $0.target)).lowercased())
             })
        }
        // Exact passes first, then the baseline's loose passes restored
        // verbatim — narrowing this to exact-only is one of the changes
        // that left the guest's edges with no follow-finger at all on
        // device, and the baseline scan is the one Settings was accepted
        // with. Every pass walks the tiers nearest-first, and every hit is
        // logged whole, so a device log says exactly what was copied and
        // from where if a bystander ever wins.
        func firstMatch(pass: String, where matches: (UIGestureRecognizer) -> Bool) -> UIGestureRecognizer? {
            for (tier, recognizers) in tiers.enumerated() {
                for recognizer in recognizers where matches(recognizer) {
                    let found = names(recognizer)
                    NSLog("[LCNav] pinch scan hit pass=%@ tier=%d class=%@ targets=%@ view=%@ enabled=%@",
                          pass, tier, NSStringFromClass(type(of: recognizer)),
                          found.pairs.map { "\($0.targetClass).\($0.selector)" }.joined(separator: ","),
                          recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil",
                          recognizer.isEnabled ? "yes" : "no")
                    return recognizer
                }
            }
            return nil
        }
        if let hit = firstMatch(pass: "exact-target", where: {
            names($0).pairs.contains(where: { $0.targetClass.contains("pinchdismiss") })
        }) { return hit }
        if let hit = firstMatch(pass: "exact-selector", where: {
            names($0).pairs.contains(where: { $0.selector.contains("handlepinch") && $0.targetClass.contains("dismiss") })
        }) { return hit }
        // The loose passes only once the presentation has settled (always
        // true for Settings, whose gate never closes): run during a guest
        // entrance, before the system has installed its dismissal at all,
        // they could only copy a bystander — and copying anything marks
        // this installed and stops every later scan. The retries run for
        // seconds past the entrance and every edge touch scans again, so
        // nothing is lost by waiting for the real thing to exist.
        guard edgeInteractionEnabled else { return nil }
        // Baseline, word for word: any pair whose selector names a pinch,
        // whose target is the pinch dismissal, or whose recognizer is the
        // private transform recognizer.
        if let hit = firstMatch(pass: "baseline-loose", where: { recognizer in
            let found = names(recognizer)
            return found.pairs.contains { pair in
                pair.selector.contains("pinch")
                    || pair.targetClass.contains("pinchdismiss")
                    || found.className.contains("transformgesturerecognizer")
            }
        }) { return hit }
        if let hit = firstMatch(pass: "baseline-pinch", where: {
            $0 is UIPinchGestureRecognizer && !Self.targetPairs(of: $0).isEmpty
        }) { return hit }
        NSLog("[LCNav] pinch scan: nothing among %d recognizers",
              tiers.reduce(0) { $0 + $1.count })
        return nil
    }

    /// 原生左缘关闭 pan：`_UIParallaxTransitionPanGestureRecognizer` → `_UIEdgePanDismissSubInteraction.handlePan:`。
    /// Settings/Sources only, baseline verbatim — the guest's exact rule is
    /// `disableNativeZoomEdgePans` below, and says why this one never
    /// switched the system pan off through a cover.
    private static func findNativeLeftEdgePan(in window: UIWindow) -> UIGestureRecognizer? {
        for recognizer in allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
            if let edge = recognizer as? UIScreenEdgePanGestureRecognizer,
               edge.edges.contains(.left),
               !targetPairs(of: edge).isEmpty {
                return edge
            }
            let pairs = targetPairs(of: recognizer)
            let className = NSStringFromClass(type(of: recognizer)).lowercased()
            let matches = pairs.contains { pair in
                let selector = NSStringFromSelector(pair.action).lowercased()
                let targetClass = NSStringFromClass(type(of: pair.target)).lowercased()
                return selector.contains("handlepan")
                    && (targetClass.contains("edgepandismiss") || className.contains("parallaxtransition"))
            }
            if matches { return recognizer }
        }
        return nil
    }

    static func disableNativeLeftEdgePans(in window: UIWindow) {
        if let pan = findNativeLeftEdgePan(in: window) {
            if pan.isEnabled { pan.isEnabled = false }
        }
    }

    /// Guest path only: the system's zoom edge pans, all of them, exactly
    /// matched — `_UIParallaxTransitionPanGestureRecognizer` by class, or a
    /// target naming `_UIEdgePanDismissSubInteraction`. Edge pans only:
    /// the original pinch stays enabled, as it does for Settings.
    ///
    /// The old finder returned the *first* match and tried a bare
    /// `UIScreenEdgePanGestureRecognizer` before the exact rule, with no
    /// `isEnabled` filter: through the cover the desktop is still in the
    /// window, its navigation pop is exactly such a bare left edge pan and
    /// comes first in the walk, so the system's own parallax pan was never
    /// the one switched off — a left swipe just after opening was the
    /// system pan and our driver driving the same cover at once. No bare
    /// rule here, so no navigation pop, the desktop's included, can match.
    static func disableNativeZoomEdgePans(in window: UIWindow) {
        for recognizer in allRecognizers(in: window)
        where !(recognizer is EdgePinchDismissDriver) && recognizer.isEnabled
            && isNativeZoomEdgePan(recognizer) {
            recognizer.isEnabled = false
            NSLog("[LCNav] disabled system zoom edge pan %@ on %@",
                  NSStringFromClass(type(of: recognizer)),
                  recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil")
        }
    }

    private static func isNativeZoomEdgePan(_ recognizer: UIGestureRecognizer) -> Bool {
        if NSStringFromClass(type(of: recognizer)).lowercased().contains("parallaxtransition") {
            return true
        }
        return targetPairs(of: recognizer).contains {
            NSStringFromClass(type(of: $0.target)).lowercased().contains("edgepandismiss")
        }
    }

    private func scheduleLeftPanSuppression(in window: UIWindow) {
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        for delay in [0.15, 0.4, 0.8, 1.3, 2.0, 3.0, 4.5] {
            var work: DispatchWorkItem?
            work = DispatchWorkItem { [weak self, weak window] in
                guard let self, let window else { return }
                if let work { self.leftPanSuppression.removeAll { $0 === work } }
                if self.strips.isEmpty {
                    Self.disableNativeLeftEdgePans(in: window)
                } else {
                    Self.disableNativeZoomEdgePans(in: window)
                }
            }
            if let work {
                leftPanSuppression.append(work)
                DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
            }
        }
    }

    /// 左缘在导航子页面里应优先返回上一页，不抢系统的交互返回。
    static func hasPushedNavigation(in window: UIWindow) -> Bool {
        var result = false
        func visit(_ vc: UIViewController?) {
            guard !result, let vc else { return }
            if let nav = vc as? UINavigationController {
                if nav.viewControllers.count > 1 { result = true; return }
                for child in nav.viewControllers { visit(child) }
            }
            if let presented = vc.presentedViewController { visit(presented) }
            for child in vc.children { visit(child) }
        }
        visit(window.rootViewController)
        for scene in UIApplication.shared.connectedScenes {
            guard let ws = scene as? UIWindowScene else { continue }
            for w in ws.windows where w !== window {
                visit(w.rootViewController)
            }
        }
        return result
    }

    // MARK: target/action 读取

    private struct TargetAction {
        let target: AnyObject
        let action: Selector
    }

    private static func targetPairs(of gesture: UIGestureRecognizer) -> [TargetAction] {
        guard let rawTargets = objectIvar(gesture, named: "_targets") as? [AnyObject] else {
            return []
        }
        var result: [TargetAction] = []
        for rawTarget in rawTargets {
            guard let target = objectIvar(rawTarget, named: "_target"),
                  let action = selectorIvar(rawTarget, named: "_action") else { continue }
            result.append(TargetAction(target: target, action: action))
        }
        return result
    }

    private static func objectIvar(_ object: AnyObject, named name: String) -> AnyObject? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                return object_getIvar(object, ivar) as AnyObject?
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }

    private static func selectorIvar(_ object: AnyObject, named name: String) -> Selector? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                let offset = ivar_getOffset(ivar)
                let pointer = Unmanaged.passUnretained(object).toOpaque().advanced(by: offset)
                return pointer.assumingMemoryBound(to: Selector.self).pointee
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }
}

/// 左右边缘单指滑动，伪装成系统的“捏合缩小”：scale 从 1 递减、
/// velocity 为负、中心点就是手指真实位置。它把系统的 `handlePinch:` 当作
/// 自己的 target，所以缩放、跟手、松手回图标全部由系统原生 zoom 关闭交互完成。
private final class EdgePinchDismissDriver: UIPinchGestureRecognizer {
    /// Guest only: this window driver takes a touch only when a sensor
    /// strip claimed it (`touch.view` is one of the two strips, which is
    /// also what names the edge). Every other host touch — traffic lights,
    /// the dock, the desktop under the cover — is ignored outright, so
    /// moving the driver back to the window cannot widen what it claims.
    /// False for Settings/Sources, where the touch's x decides, exactly as
    /// it always has.
    var claimsOnlyStrips = false
    weak var leftStrip: LCEdgeSensorView?
    weak var rightStrip: LCEdgeSensorView?
    /// Off while a guest cover's entrance runs (see the mirror).
    var isTrackingEnabled = true
    /// Fired once when the edge swipe turns into a real gesture (before the
    /// state change hands the system its first pinch), and again when the
    /// finger leaves.
    var onBegan: (() -> Void)?
    /// Release progress (a share of the span) and velocity; (0, 0) when
    /// the touch was cancelled rather than let go.
    var onEnded: ((CGFloat, CGFloat) -> Void)?
    /// A finger just landed on a strip: the owner's chance for one last,
    /// surest scan for the system's dismissal interaction.
    var onTouchBegan: ((UIWindow) -> Void)?
    /// The system's pinch targets are on this driver — logged at every
    /// claimed touch and every began, so a device log separates "no
    /// system interaction was ever copied" from "copied, and it did not
    /// follow the finger".
    var pinchTargetsInstalled = false
    weak var driverWindow: UIWindow?
    private var trackedTouch: UITouch?
    private var startPoint: CGPoint = .zero
    private var latestPoint: CGPoint = .zero
    private var startEdge: LCEdgeSide?
    private var samples: [(time: TimeInterval, point: CGPoint)] = []
    private var currentScale: CGFloat = 1
    private var currentVelocity: CGFloat = 0
    private var hasBegun = false
    private var currentTranslation: CGPoint = .zero

    private var window: UIWindow? {
        (view as? UIWindow) ?? view?.window ?? driverWindow
    }

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    private func point(of touch: UITouch) -> CGPoint? {
        guard let window else { return nil }
        return touch.location(in: window)
    }

    private func stripEdge(for touch: UITouch) -> LCEdgeSide? {
        if let leftStrip, touch.view === leftStrip { return .left }
        if let rightStrip, touch.view === rightStrip { return .right }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // 不调用 super：单指捏合会被系统判失败，这里自己驱动状态。
        guard let window else { return }
        guard isTrackingEnabled else {
            // The entrance is still running. The strip has claimed the
            // touch, so nothing else gets it either; it simply does not
            // become a dismissal the system is still growing.
            if claimsOnlyStrips { for touch in touches { ignore(touch, for: event) } }
            return
        }
        let touch: UITouch
        if claimsOnlyStrips {
            guard trackedTouch == nil,
                  let claimed = touches.first(where: { stripEdge(for: $0) != nil }) else {
                for other in touches { ignore(other, for: event) }
                return
            }
            touch = claimed
            for other in touches where other !== touch { ignore(other, for: event) }
        } else {
            guard let first = touches.first else { return }
            touch = first
        }
        guard let point = point(of: touch) else { return }
        if claimsOnlyStrips {
            // A sensor strip claimed it: its hit test already arbitrated
            // this touch (left unless the guest is confirmed able to go
            // back, right always), so the edge is known and no position or
            // host-navigation check applies. One last scan, now that the
            // presentation has certainly settled, then the system's own
            // zoom edge pans back off — exactly matched, pinch untouched —
            // before this touch can be arbitrated against them. If no pinch
            // was ever found the release fallback still closes the cover,
            // so a native pan left on would only be a second driver.
            guard let edge = stripEdge(for: touch) else { return }
            onTouchBegan?(window)
            HomeNativeZoomMirror.disableNativeZoomEdgePans(in: window)
            startEdge = edge
        } else {
            let width = window.bounds.width
            let edgeWidth: CGFloat = 34
            if point.x <= edgeWidth {
                if HomeNativeZoomMirror.hasPushedNavigation(in: window) { return }
                // 左缘手指刚落下就再压一次系统左缘 pan，防止它晚到抢手势。
                HomeNativeZoomMirror.disableNativeLeftEdgePans(in: window)
                startEdge = .left
            } else if point.x >= width - edgeWidth {
                startEdge = .right
            } else {
                return
            }
        }
        // One line per claimed edge swipe, so a device log says which edge
        // the driver actually took, whether the window driver was offered
        // the strip's touch at all, and whether the system's targets are
        // on it by then.
        NSLog("[LCNav] driver touchesBegan edge=%@ guest=%@ x=%.0f pinchTargets=%@",
              startEdge == .left ? "left" : "right", claimsOnlyStrips ? "yes" : "no",
              point.x, pinchTargetsInstalled ? "installed" : "MISSING")
        trackedTouch = touch
        startPoint = point
        latestPoint = point
        samples = [(touch.timestamp, point)]
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let trackedTouch else { return }
        // The tracked finger, not whichever touch a set happens to yield
        // first: on the window this driver is offered other host touches
        // too. A guest swipe only ever moves on its own strip touch.
        if claimsOnlyStrips, !touches.contains(trackedTouch) { return }
        let touch = touches.contains(trackedTouch) ? trackedTouch : (touches.first ?? trackedTouch)
        guard let point = point(of: touch), let window, let edge = startEdge else { return }
        latestPoint = point
        let time = touch.timestamp
        samples.append((time, point))
        samples.removeAll { time - $0.time > 0.1 }

        let dx = point.x - startPoint.x
        let dy = point.y - startPoint.y
        currentTranslation = CGPoint(x: dx, y: dy)
        switch edge {
        case .right:
            guard dx < -3, abs(dx) > abs(dy) * 0.8 else { return }
        case .left:
            guard dx > 3, abs(dx) > abs(dy) * 0.8 else { return }
        }

        let travel = abs(dx)
        let width = max(window.bounds.width, 320)
        let span = width * 0.48
        currentScale = max(0.02, 1 - travel / span)
        if let last = samples.last, let first = samples.first, last.time - first.time > 0.008 {
            let speed = abs(last.point.x - first.point.x) / (last.time - first.time)
            currentVelocity = -(speed / span)
        }
        if !hasBegun {
            hasBegun = true
            NSLog("[LCNav] driver began edge=%@ pinchTargets=%@ state=%d scale=%.3f",
                  edge == .left ? "left" : "right",
                  pinchTargetsInstalled ? "installed" : "MISSING",
                  state.rawValue, currentScale)
            onBegan?()
            if state == .possible { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if claimsOnlyStrips, let trackedTouch, !touches.contains(trackedTouch) { return }
        // `hasBegun` alone, never the recognizer's state besides: a state
        // the system had already moved on (failed, reset under the finger)
        // used to swallow the release whole, leaving the owner with an
        // unsettled interaction, a hidden live scene and no fallback.
        if hasBegun {
            // 右缘单指滑动比左缘更常遇到短距离松手：系统捏合关闭会按
            // 最终 scale / velocity 决定完成还是回弹。滑过一定距离后给一个
            // 最低收尾速度，避免拖到一半松手偶尔被判成取消而弹回去。
            var progress: CGFloat = 0
            if let window {
                let span = max(window.bounds.width, 320) * 0.48
                let travel = abs(latestPoint.x - startPoint.x)
                progress = travel / span
                if progress >= 0.26 {
                    let minimumVelocity: CGFloat = progress >= 0.42 ? 4.6 : 3.2
                    if currentVelocity > -minimumVelocity {
                        currentVelocity = -minimumVelocity
                    }
                }
            }
            if state == .began || state == .changed { state = .ended }
            hasBegun = false
            onEnded?(progress, currentVelocity)
        }
        clearTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if claimsOnlyStrips, let trackedTouch, !touches.contains(trackedTouch) { return }
        if hasBegun {
            if state == .began || state == .changed { state = .cancelled }
            hasBegun = false
            onEnded?(0, 0)
        }
        clearTracking()
    }

    override func reset() {
        super.reset()
        clearTracking()
        hasBegun = false
        currentScale = 1
        currentVelocity = 0
        currentTranslation = .zero
        startEdge = nil
    }

    override var scale: CGFloat {
        get { currentScale }
        set { currentScale = newValue }
    }

    // `_UITransformGestureRecognizer` 的 handlePinch: 会读取 translation / rotation
    // 等组合手势属性；补上这些 selector，避免 unrecognized selector 崩溃。
    @objc var translation: CGPoint {
        get { currentTranslation }
        set { currentTranslation = newValue }
    }

    @objc func translationInView(_ view: UIView?) -> CGPoint {
        currentTranslation
    }

    @objc func setTranslation(_ translation: CGPoint, in view: UIView?) {
        currentTranslation = translation
    }

    @objc var rotation: CGFloat {
        get { 0 }
        set { _ = newValue }
    }

    @objc func velocityInView(_ view: UIView?) -> CGPoint {
        CGPoint(x: currentVelocity * 300, y: 0)
    }

    override var velocity: CGFloat {
        get { currentVelocity }
    }

    override var numberOfTouches: Int {
        get { trackedTouch != nil ? 2 : 0 }
    }

    override func location(ofTouch touchIndex: Int, in view: UIView?) -> CGPoint {
        guard let window else { return super.location(ofTouch: touchIndex, in: view) }
        guard let view, view !== window else { return latestPoint }
        return window.convert(latestPoint, to: view)
    }

    override func location(in view: UIView?) -> CGPoint {
        guard let window else { return super.location(in: view) }
        guard let view, view !== window else { return latestPoint }
        return window.convert(latestPoint, to: view)
    }
}

/// 允许边缘驱动与滚动/导航等其它识别器同时识别，避免手势途中被抢而取消回弹。
private final class EdgePinchGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        true
    }
}

/// SwiftUI bridge that installs the edge driver on the presented
/// Settings/Sources screen.
@MainActor
struct HomeNativeZoomHost: UIViewRepresentable {
    let enabled: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> HostView {
        let view = HostView()
        view.coordinator = context.coordinator
        context.coordinator.enabled = enabled
        context.coordinator.hostView = view
        return view
    }

    func updateUIView(_ view: HostView, context: Context) {
        context.coordinator.enabled = enabled
        context.coordinator.hostView = view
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

        func enclosingViewController() -> UIViewController? {
            var responder: UIResponder? = next
            while let current = responder {
                if let controller = current as? UIViewController { return controller }
                responder = current.next
            }
            return nil
        }

        func ensureOpaqueBacking() {
            guard let controller = enclosingViewController() else { return }
            controller.view.backgroundColor = .systemBackground
        }
    }

    @MainActor
    final class Coordinator {
        weak var hostView: HostView?
        var enabled = false
        private let mirror = HomeNativeZoomMirror()

        func install(on window: UIWindow, presentedController: UIViewController?) {
            guard enabled else { return }
            _ = mirror.install(in: window, presentedController: presentedController)
        }

        func remove() {
            mirror.remove()
        }
    }
}
