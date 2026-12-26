//
//  HomeNativeZoomMirror+Recognizers.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit
import ObjectiveC
import Darwin

@MainActor
extension HomeNativeZoomMirror {
    // MARK: 查找系统的关闭驱动

    static func allRecognizers(in window: UIWindow) -> [UIGestureRecognizer] {
        var roots: [UIView] = [window]
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for candidate in windowScene.windows where !roots.contains(where: { $0 === candidate }) {
                roots.append(candidate)
            }
        }
        var result: [UIGestureRecognizer] = []
        var seen: Set<ObjectIdentifier> = []
        for root in roots {
            collect(in: root, into: &result, seen: &seen)
        }
        return result
    }

    static func collect(in view: UIView, into result: inout [UIGestureRecognizer],
                                seen: inout Set<ObjectIdentifier>) {
        if let recognizers = view.gestureRecognizers {
            // A set, not `result.contains`: the desktop under the cover
            // makes this list long, and the quadratic check was part of
            // every scan's main-thread stall.
            for recognizer in recognizers where seen.insert(ObjectIdentifier(recognizer)).inserted {
                result.append(recognizer)
            }
        }
        for subview in view.subviews {
            collect(in: subview, into: &result, seen: &seen)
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
    ///
    /// Lazy, tier by tier, and memoised: the dismissal is on an
    /// ancestor in the normal case, and building all three up front
    /// walked the whole window and then every window — desktop,
    /// icons, dock and all — on the main thread for a scan whose
    /// first tier already had the answer. Same tiers, same order,
    /// same matches; a wider tier is only walked when a pass really
    /// reaches it.
    func recognizerTierProvider(in window: UIWindow) -> (Int) -> [UIGestureRecognizer] {
        var seen: Set<ObjectIdentifier> = []
        var computed: [[UIGestureRecognizer]] = []
        let presentedView = presentedController?.viewIfLoaded
        func fresh(_ list: [UIGestureRecognizer]) -> [UIGestureRecognizer] {
            list.filter { recognizer in
                !(recognizer is EdgePinchDismissDriver)
                    && seen.insert(ObjectIdentifier(recognizer)).inserted
            }
        }
        func tier(_ index: Int) -> [UIGestureRecognizer] {
            while computed.count <= index {
                switch computed.count {
                case 0:
                    var ancestors: [UIGestureRecognizer] = []
                    var view = presentedView
                    while let current = view {
                        ancestors += current.gestureRecognizers ?? []
                        if current === window { break }
                        view = current.superview
                    }
                    computed.append(fresh(ancestors))
                case 1:
                    var inWindow: [UIGestureRecognizer] = []
                    var collected: Set<ObjectIdentifier> = []
                    Self.collect(in: window, into: &inWindow, seen: &collected)
                    computed.append(fresh(inWindow))
                default:
                    computed.append(fresh(Self.allRecognizers(in: window)))
                }
            }
            return computed[index]
        }
        return tier
    }

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        let tier = recognizerTierProvider(in: window)
        // Memoised for the scan: four passes ask every recognizer its
        // names, and each answer is ivar reflection — once each is enough.
        var namesCache: [ObjectIdentifier: (className: String, pairs: [(selector: String, targetClass: String)])] = [:]
        func names(_ recognizer: UIGestureRecognizer) -> (className: String, pairs: [(selector: String, targetClass: String)]) {
            if let cached = namesCache[ObjectIdentifier(recognizer)] { return cached }
            let found = (NSStringFromClass(type(of: recognizer)).lowercased(),
                         Self.targetPairs(of: recognizer).map {
                             (NSStringFromSelector($0.action).lowercased(),
                              NSStringFromClass(type(of: $0.target)).lowercased())
                         })
            namesCache[ObjectIdentifier(recognizer)] = found
            return found
        }
        // Exact passes first, then the baseline's loose passes restored
        // verbatim — narrowing this to exact-only is one of the changes
        // that left the guest's edges with no follow-finger at all on
        // device, and the baseline scan is the one Settings was accepted
        // with. Every pass walks the tiers nearest-first, and every hit is
        // logged whole, so a device log says exactly what was copied and
        // from where if a bystander ever wins.
        func firstMatch(pass: String, tiers: ClosedRange<Int> = 0...2,
                        where matches: (UIGestureRecognizer) -> Bool) -> UIGestureRecognizer? {
            for index in tiers {
                for recognizer in tier(index) where matches(recognizer) {
                    let found = names(recognizer)
                    LCNavLog("[LCNav] pinch scan hit pass=%@ tier=%d class=%@ targets=%@ view=%@ enabled=%@",
                          pass, index, NSStringFromClass(type(of: recognizer)),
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
        // Guest only: Settings has no settled report and keeps the
        // loose passes from the start, as accepted. A guest entrance
        // used to skip them whole, which is one way its opening could
        // never be interrupted if this system renamed the interaction
        // past the exact passes — Settings, loose passes live from
        // `didMoveToWindow`, always could. Mid-entrance they now run
        // on the ancestor tier alone: the dismissal hangs in that
        // chain, and no desktop bystander is ever in it, so the
        // bystander this gate existed for still cannot be copied.
        let looseTiers: ClosedRange<Int> =
            (strips.isEmpty || presentationHasSettled) ? 0...2 : 0...0
        // Baseline, word for word: any pair whose selector names a pinch,
        // whose target is the pinch dismissal, or whose recognizer is the
        // private transform recognizer.
        if let hit = firstMatch(pass: "baseline-loose", tiers: looseTiers, where: { recognizer in
            let found = names(recognizer)
            return found.pairs.contains { pair in
                pair.selector.contains("pinch")
                    || pair.targetClass.contains("pinchdismiss")
                    || found.className.contains("transformgesturerecognizer")
            }
        }) { return hit }
        if let hit = firstMatch(pass: "baseline-pinch", tiers: looseTiers, where: {
            $0 is UIPinchGestureRecognizer && !names($0).pairs.isEmpty
        }) { return hit }
        LCNavLog("[LCNav] pinch scan: nothing among %d recognizers",
              (0...2).reduce(0) { $0 + tier($1).count })
        return nil
    }

    /// 原生左缘关闭 pan：`_UIParallaxTransitionPanGestureRecognizer` → `_UIEdgePanDismissSubInteraction.handlePan:`。
    /// Settings/Sources only, baseline verbatim — the guest's exact rule is
    /// `disableNativeZoomEdgePans` below, and says why this one never
    /// switched the system pan off through a cover.
    static func findNativeLeftEdgePan(in window: UIWindow) -> UIGestureRecognizer? {
        for recognizer in allRecognizers(in: window) where !(recognizer is EdgePinchDismissDriver) {
            // The nc dock's own window-level edge pans are bare
            // UIScreenEdgePanGestureRecognizers on the key window, so they
            // come first in this walk: without this skip the bare rule
            // below would switch the dock's left swipe off and leave the
            // system's pan driving Settings alongside our driver.
            if targetPairs(of: recognizer).contains(where: {
                NSStringFromClass(type(of: $0.target)).contains("MultitaskDockManager")
            }) { continue }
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

    /// Guest path only: the system's zoom dismissal pans, all of them,
    /// exactly matched — `_UIParallaxTransitionPanGestureRecognizer` by
    /// class, or a target naming `_UIEdgePanDismissSubInteraction`, and
    /// now the third dismissal gesture the zoom installs, the content
    /// swipe / swipe-down, which nothing here had ever suppressed.
    /// That asymmetry is the left edge's: our synthetic pinch is a
    /// continuous mirror of the right, but the driver waits 45ms
    /// before it begins and the delegate allows simultaneous
    /// recognition, so a content swipe left enabled takes a leftward-
    /// starting finger first and drives the same cover its own way —
    /// on device, off to the top-left. Pans only, still: the original
    /// pinch stays enabled, as it does for Settings, and the delegate
    /// is not turned to false, which would let a bystander cancel the
    /// edge swipe instead.
    ///
    /// The old finder returned the *first* match and tried a bare
    /// `UIScreenEdgePanGestureRecognizer` before the exact rule, with no
    /// `isEnabled` filter: through the cover the desktop is still in the
    /// window, its navigation pop is exactly such a bare left edge pan and
    /// comes first in the walk, so the system's own parallax pan was never
    /// the one switched off — a left swipe just after opening was the
    /// system pan and our driver driving the same cover at once. No bare
    /// rule here, so no navigation pop, the desktop's included, can match.
    /// Returns every pan it matched, enabled or not, so the caller can
    /// cache them and never scan for them again.
    /// Ancestor chain only — the presented view up to the window, where
    /// the system hangs this cover's dismissal. The old walk crossed
    /// every window and the whole desktop under the cover, so the
    /// widened rules below could never be trusted: somebody else's
    /// sheet swipe, or the desktop navigation's own pop, was one
    /// private name away. In the chain there is no desktop pop (it
    /// lives on the navigation view, a sibling under the cover, never
    /// an ancestor) and no other window's anything, so a target that
    /// names a dismissal and not the pinch is this cover's, whatever
    /// this system calls it. Every full scan logs its whole matched
    /// list, already-disabled included: "nothing was disabled" and
    /// "it was already off" used to read exactly alike in a log.
    @discardableResult
    func disableNativeZoomEdgePans() -> [UIGestureRecognizer] {
        let ancestors = ancestorRecognizers()
        let matched = ancestors.filter {
            !($0 is EdgePinchDismissDriver) && Self.isNativeZoomDismissPan($0)
        }
        let entries = matched.map { recognizer in
            let targets = Self.targetPairs(of: recognizer)
                .map { "\(NSStringFromClass(type(of: $0.target))).\(NSStringFromSelector($0.action))" }
                .joined(separator: ",")
            return "\(NSStringFromClass(type(of: recognizer)))"
                + "[on=\(recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil")"
                + " wasEnabled=\(recognizer.isEnabled)"
                + " targets=\(targets.isEmpty ? "none" : targets)]"
        }
        LCNavLog("[LCNav] zoom pan full scan ancestors=%d matched=%d: %@",
                 ancestors.count, matched.count,
                 entries.isEmpty ? "none" : entries.joined(separator: " | "))
        for recognizer in matched { recognizer.isEnabled = false }
        return matched
    }

    static func isNativeZoomDismissPan(_ recognizer: UIGestureRecognizer) -> Bool {
        let className = NSStringFromClass(type(of: recognizer)).lowercased()
        if className.contains("parallaxtransition")
            || className.contains("contentswipedismiss") || className.contains("swipedown") {
            return true
        }
        // The pinch is never touched, by shape or by name: it is the
        // interaction our driver feeds, and disabling it may switch
        // the very dismissal off.
        if recognizer is UIPinchGestureRecognizer
            || className.contains("pinch") || className.contains("transformgesture") {
            return false
        }
        return targetPairs(of: recognizer).contains {
            let target = NSStringFromClass(type(of: $0.target)).lowercased()
            if target.contains("edgepandismiss") || target.contains("swipedismiss")
                || target.contains("contentpan") {
                return true
            }
            // Fallback, safe only because the caller walks the ancestor
            // chain alone: any other dismissal target this system
            // hangs over the cover, the pinch's excepted. A renamed
            // private interaction is then still suppressed instead of
            // driving the cover alongside our driver.
            return target.contains("dismiss") && !target.contains("pinch")
        }
    }

    func scheduleLeftPanSuppression(in window: UIWindow) {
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
                    // Cached once known, so the timed suppressions that
                    // land inside a swipe just after opening no longer
                    // walk every window on the main thread mid-gesture.
                    self.suppressZoomEdgePans(in: window)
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

    /// Deepest navigation stack in this one window (0: none).
    /// Touch-down only, for the section-index check below: the
    /// typed Settings path still says Apps while an app's own
    /// settings stand pushed over it, and the depth is what tells
    /// the letters' page (2) from that page (3). This window
    /// alone, never the others `hasPushedNavigation` walks: a
    /// guest or desktop stack elsewhere says nothing about which
    /// Settings page is on the glass here.
    static func navigationDepth(in window: UIWindow) -> Int {
        var depth = 0
        func visit(_ vc: UIViewController?) {
            guard let vc else { return }
            if let nav = vc as? UINavigationController {
                depth = max(depth, nav.viewControllers.count)
                for child in nav.viewControllers { visit(child) }
            }
            if let presented = vc.presentedViewController { visit(presented) }
            for child in vc.children { visit(child) }
        }
        visit(window.rootViewController)
        return depth
    }

    // MARK: target/action 读取

    struct TargetAction {
        let target: AnyObject
        let action: Selector
    }

    static func targetPairs(of gesture: UIGestureRecognizer) -> [TargetAction] {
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

    static func objectIvar(_ object: AnyObject, named name: String) -> AnyObject? {
        var cls: AnyClass? = object_getClass(object)
        while let current = cls {
            if let ivar = class_getInstanceVariable(current, name) {
                return object_getIvar(object, ivar) as AnyObject?
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }

    static func selectorIvar(_ object: AnyObject, named name: String) -> Selector? {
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
