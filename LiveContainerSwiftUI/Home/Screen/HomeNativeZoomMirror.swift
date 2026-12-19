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
final class LCEdgeSensorView: UIView {
    let side: LCEdgeSide
    /// Left only: true when the guest is positively on a root screen.
    var shouldClaim: (() -> Bool)?

    init(side: LCEdgeSide) {
        self.side = side
        super.init(frame: .zero)
        // The same faintest tint the drag strip carries: a fully clear view
        // does not claim touches over the guest scene in this window stack.
        backgroundColor = UIColor(white: 1, alpha: 0.01)
        accessibilityElementsHidden = true
        isExclusiveTouch = true
        // Off until a driver is actually on it: a strip claiming an edge
        // touch with no recognizer yet (the system's close interaction can
        // land late, hence the retries) would just eat the guest's edge.
        isUserInteractionEnabled = false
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
        // is not on a root screen; this is the belt to that brace.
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
    private var drivers: [EdgePinchDismissDriver] = []
    private var strips: [LCEdgeSensorView] = []
    /// A close gesture has begun: whoever put a live view above the presented
    /// picture must step it aside now, or the system's scaling would be
    /// hidden under it. Nil for Settings/Sources, which have nothing above.
    var onEdgeInteractionBegan: (() -> Void)?
    /// That gesture let go; whether the system finished or sprang back is its
    /// own decision, this only says the finger is gone.
    var onEdgeInteractionEnded: (() -> Void)?
    private weak var nativeLeftEdgePan: UIGestureRecognizer?
    /// The system's own pinch-dismiss recognizer our drivers copied their
    /// target/action from. On the guest path it stays disabled for the
    /// presentation's life (see `attempt`); kept weak so the suppression
    /// passes can re-disable this exact recognizer if the system turns it
    /// back on, even if a name-based scan would not recognise it.
    private weak var nativePinchDismiss: UIGestureRecognizer?
    private weak var presentedController: UIViewController?
    private var retries: [DispatchWorkItem] = []
    private var leftPanSuppression: [DispatchWorkItem] = []
    private var isInstalledFlag = false
    private let gestureDelegate = EdgePinchGestureDelegate()

    /// The two edge sensors for a guest window, for the window to place inside
    /// its own container above the scene (left first). Once these exist the
    /// drivers attach to them, never to the window: a scene touch never
    /// reaches a window-level gesture. `leftGate` is asked synchronously in
    /// the left strip's hit test.
    func sensorViews(leftGate: @escaping () -> Bool) -> [UIView] {
        if strips.isEmpty {
            let left = LCEdgeSensorView(side: .left)
            left.shouldClaim = leftGate
            strips = [left, LCEdgeSensorView(side: .right)]
        } else {
            strips.first?.shouldClaim = leftGate
        }
        return strips
    }

    @discardableResult
    func install(in window: UIWindow, presentedController: UIViewController?) -> Bool {
        if installedWindow === window, isInstalledFlag { return true }
        if window !== installedWindow { remove(detachingStrips: false) }
        self.presentedController = presentedController

        // 系统左缘 pan 可能比捏合驱动晚装上，也可能被系统重新启用，
        // 在呈现后的几秒内持续压住它，避免左缘两个手势互相抢导致松手回弹。
        scheduleLeftPanSuppression(in: window)
        // 系统的关闭交互在呈现动画结束后才装上，按多个时间点重试。
        attempt(in: window)
        if isInstalledFlag { return true }
        retries.forEach { $0.cancel() }
        retries.removeAll()
        for delay in [0.2, 0.45, 0.8, 1.2, 1.8, 2.6, 3.6, 5.0] {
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
            // and keeps its exact old behaviour.
            Self.disableNativeLeftEdgePans(in: window)
        } else {
            // Guest: the strips are the only close gesture there may be.
            // Copying the system's pinch target/action and leaving the
            // original `_UITransformGestureRecognizer` enabled left two
            // recognizers driving one dismissal — whichever the system
            // arbitrated first won, which on device read as edges that
            // sometimes did nothing and a right edge that flashed home
            // with no animation. The original goes off, and so does every
            // system edge-pan dismissal, both edges, not just the first
            // left one found.
            nativePinchDismiss = source
            source.isEnabled = false
            Self.disableNativeZoomDismissRecognizers(in: window)
        }

        func makeDriver(fixedEdge: LCEdgeSide?) -> EdgePinchDismissDriver {
            let gesture = EdgePinchDismissDriver(target: nil, action: nil)
            // On a sensor strip the touch is already the strip's alone — the
            // guest never saw it — so cancelling it in the view costs nothing
            // and keeps one recognizer the touch's only owner. On the host
            // window (Settings/Sources) the accepted behaviour stands.
            gesture.cancelsTouchesInView = fixedEdge != nil
            gesture.delaysTouchesBegan = false
            gesture.delegate = gestureDelegate
            gesture.driverWindow = window
            gesture.fixedEdge = fixedEdge
            gesture.onBegan = { [weak self] in self?.onEdgeInteractionBegan?() }
            gesture.onEnded = { [weak self] in self?.onEdgeInteractionEnded?() }
            for pair in pairs {
                gesture.addTarget(pair.target, action: pair.action)
            }
            return gesture
        }
        if strips.isEmpty {
            let gesture = makeDriver(fixedEdge: nil)
            window.addGestureRecognizer(gesture)
            drivers = [gesture]
        } else {
            // One driver per strip, each knowing its edge: the strip's hit
            // test already decided the touch is ours, so no x-position or
            // host-navigation guessing happens here. Everything after the
            // touch lands — scale, velocity, release — is the very driver
            // Settings/Sources use, unchanged.
            drivers = strips.map { strip in
                let gesture = makeDriver(fixedEdge: strip.side)
                strip.addGestureRecognizer(gesture)
                strip.isUserInteractionEnabled = true
                return gesture
            }
        }
        installedWindow = window
        isInstalledFlag = true

    }

    func remove(detachingStrips: Bool = true) {
        retries.forEach { $0.cancel() }
        retries.removeAll()
        leftPanSuppression.forEach { $0.cancel() }
        leftPanSuppression.removeAll()
        for driver in drivers { driver.view?.removeGestureRecognizer(driver) }
        drivers = []
        for strip in strips { strip.isUserInteractionEnabled = false }
        if detachingStrips {
            for strip in strips { strip.removeFromSuperview() }
            strips = []
        }
        nativeLeftEdgePan?.isEnabled = true
        nativeLeftEdgePan = nil
        // The system's pinch/edge dismiss recognizers are NOT re-enabled:
        // they belong to the presentation that is coming down, and turning
        // them back on mid-dismissal would hand the dismissal a second
        // driver. They die with the transition.
        nativePinchDismiss = nil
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

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    private func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        for recognizer in Self.allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
            let pairs = Self.targetPairs(of: recognizer)
            let className = NSStringFromClass(type(of: recognizer)).lowercased()
            let matches = pairs.contains { pair in
                let selector = NSStringFromSelector(pair.action).lowercased()
                let targetClass = NSStringFromClass(type(of: pair.target)).lowercased()
                return selector.contains("pinch")
                    || targetClass.contains("pinchdismiss")
                    || className.contains("transformgesturerecognizer")
            }
            if matches { return recognizer }
        }
        for recognizer in Self.allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
            if let pinch = recognizer as? UIPinchGestureRecognizer, !Self.targetPairs(of: pinch).isEmpty {
                return pinch
            }
        }
        return nil
    }

    /// 原生左缘关闭 pan：`_UIParallaxTransitionPanGestureRecognizer` → `_UIEdgePanDismissSubInteraction.handlePan:`。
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

    /// Guest path only: every system zoom-dismissal recognizer in the
    /// window stack, off — the original pinch (`_UIPinchDismissSubInteraction`),
    /// and the edge pans on BOTH edges (`_UIParallaxTransitionPanGestureRecognizer`
    /// → `_UIEdgePanDismissSubInteraction.handlePan:`), however many the
    /// system installed and whenever it installed them. Our strip drivers
    /// feed the same dismissal by target/action, so nothing of the
    /// transition is lost; what is lost is the second driver.
    ///
    /// Deliberately NOT matched: a bare `handlePan:` (the dock handle's own
    /// pan is exactly that selector, and disabling it would kill the side
    /// dock) and a bare `UIScreenEdgePanGestureRecognizer` with a target
    /// (a navigation controller's interactive pop is one, and the host's
    /// stacks under the presentation must keep theirs). A recognizer only
    /// counts when its class or its target names the system's dismissal
    /// machinery, or a screen-edge pan's action is `handlePan:` itself
    /// with no navigation target.
    static func disableNativeZoomDismissRecognizers(in window: UIWindow) {
        for recognizer in allRecognizers(in: window)
        where !(recognizer is EdgePinchDismissDriver) && recognizer.isEnabled {
            if isNativeZoomDismissRecognizer(recognizer) {
                recognizer.isEnabled = false
            }
        }
    }

    private static func isNativeZoomDismissRecognizer(_ recognizer: UIGestureRecognizer) -> Bool {
        let className = NSStringFromClass(type(of: recognizer)).lowercased()
        if className.contains("parallaxtransition") { return true }
        for pair in targetPairs(of: recognizer) {
            let selector = NSStringFromSelector(pair.action).lowercased()
            let targetClass = NSStringFromClass(type(of: pair.target)).lowercased()
            // A navigation stack's pop is never the zoom's to switch off.
            if targetClass.contains("navigation") { continue }
            if targetClass.contains("edgepandismiss")
                || targetClass.contains("pandismiss")
                || targetClass.contains("pinchdismiss")
                || targetClass.contains("subinteraction") {
                return true
            }
            if (selector.contains("handlepan") || selector.contains("handlepinch")),
               targetClass.contains("dismiss") || className.contains("parallax") {
                return true
            }
            if recognizer is UIScreenEdgePanGestureRecognizer,
               selector == "handlepan:" || targetClass.contains("dismiss") {
                return true
            }
        }
        return false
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
                    // The system can install its dismissal recognizers
                    // late, or turn them back on; on the guest path every
                    // pass puts the whole set — and the exact pinch
                    // recognizer we copied — back off.
                    self.nativePinchDismiss?.isEnabled = false
                    Self.disableNativeZoomDismissRecognizers(in: window)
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
    /// Set when the driver sits on a sensor strip: that strip's edge, already
    /// arbitrated by its hit test. Nil on the host window (Settings/Sources),
    /// where the touch's x decides, exactly as it always has.
    var fixedEdge: LCEdgeSide?
    /// Fired once when the edge swipe turns into a real gesture (before the
    /// state change hands the system its first pinch), and again when the
    /// finger leaves. Nil on the host window.
    var onBegan: (() -> Void)?
    var onEnded: (() -> Void)?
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

    private var window: UIWindow? { driverWindow ?? (view as? UIWindow) ?? view?.window }

    private func clearTracking() {
        trackedTouch = nil
        samples.removeAll()
    }

    private func point(of touch: UITouch) -> CGPoint? {
        guard let window else { return nil }
        return touch.location(in: window)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // 不调用 super：单指捏合会被系统判失败，这里自己驱动状态。
        guard let touch = touches.first, let window, let point = point(of: touch) else { return }
        if let fixedEdge {
            // A sensor strip: its hit test already arbitrated this touch
            // (left only on a guest root screen, right always), so the edge
            // is known and no position or host-navigation check applies.
            // A finger is down and the timed suppression may be long over:
            // the system's own dismissal recognizers go back off now, both
            // edges, before this touch can be arbitrated against them.
            HomeNativeZoomMirror.disableNativeZoomDismissRecognizers(in: window)
            startEdge = fixedEdge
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
        // the driver actually took (and whether it took one at all).
        NSLog("[LCNav] driver touchesBegan edge=%@ on=%@ x=%.0f",
              startEdge == .left ? "left" : "right", fixedEdge != nil ? "strip" : "window", point.x)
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
        guard let touch = touches.first ?? trackedTouch, trackedTouch != nil,
              let point = point(of: touch), let window, let edge = startEdge else { return }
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
            onBegan?()
            if state == .possible { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        if hasBegun, state == .began || state == .changed {
            // 右缘单指滑动比左缘更常遇到短距离松手：系统捏合关闭会按
            // 最终 scale / velocity 决定完成还是回弹。滑过一定距离后给一个
            // 最低收尾速度，避免拖到一半松手偶尔被判成取消而弹回去。
            if let window {
                let span = max(window.bounds.width, 320) * 0.48
                let travel = abs(latestPoint.x - startPoint.x)
                let progress = travel / span
                if progress >= 0.26 {
                    let minimumVelocity: CGFloat = progress >= 0.42 ? 4.6 : 3.2
                    if currentVelocity > -minimumVelocity {
                        currentVelocity = -minimumVelocity
                    }
                }
            }
            state = .ended
            onEnded?()
        }
        clearTracking()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        if hasBegun, state == .began || state == .changed {
            state = .cancelled
            onEnded?()
        }
        clearTracking()
    }

    override func reset() {
        super.reset()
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
