//
//  HomeNativeZoomMirror+Recognizers.swift
//  LiveContainerSwiftUI
//

import UIKit
import ObjectiveC

@MainActor
extension HomeNativeZoomMirror {
    // MARK: 查找系统的关闭驱动

    static func collect(in view: UIView, into result: inout [UIGestureRecognizer],
                                seen: inout Set<ObjectIdentifier>,
                                isRoot: Bool = true) {
        // A hidden subtree arbitrates no touch and holds no
        // standing dismissal: the desktop keeps whole pages
        // and covers parked hidden under a presentation,
        // and the quarantined previous cover -- its spent
        // dismissal included -- stands hidden in this same
        // window. Walking them was the bulk of a wide scan,
        // inside the first frames of the swipe that asked.
        // The root itself is never pruned: a window asked
        // about directly answers for its own recognizers.
        if !isRoot, view.isHidden || view.alpha == 0 { return }
        if let recognizers = view.gestureRecognizers {
            // A set, not `result.contains`: the desktop under the cover
            // makes this list long, and the quadratic check was part of
            // every scan's main-thread stall.
            for recognizer in recognizers where seen.insert(ObjectIdentifier(recognizer)).inserted {
                result.append(recognizer)
            }
        }
        for subview in view.subviews {
            collect(in: subview, into: &result, seen: &seen, isRoot: false)
        }
    }

    /// Where the dismissal is looked for, nearest first: the presented
    /// view and its ancestors up to the window (the presentation container
    /// the system hangs its dismissal on is one of them), then the rest of
    /// this window. Never another window: this presentation's dismissal
    /// hangs in its own window by construction, so a recognizer found in
    /// the switcher's or any other window is another presentation's --
    /// the stale one, exactly -- and walking every window to find it was
    /// both the misidentification and a whole-hierarchy scan inside the
    /// swipe that asked. Through the SwiftUI cover the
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
                    computed.append([])
                }
            }
            return computed[index]
        }
        return tier
    }

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    /// The four passes themselves live in `SystemZoomDismissal.locate`,
    /// verbatim; only which tiers the loose passes may walk is this
    /// mirror's to say.
    func findPinchDismiss(in window: UIWindow) -> UIGestureRecognizer? {
        // The loose passes only once the presentation has settled (always
        // true for Settings, whose gate never closes): run during a guest
        // entrance, before the system has installed its dismissal at all,
        // they could only copy a bystander — and copying anything marks
        // this installed and stops every later scan. Settled, the
        // transition's end and every edge touch scan again, so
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
            (strips.isEmpty || presentationHasSettled) ? 0...1 : 0...0
        // The exact passes keep the same gate, for the
        // same reason the loose ones do: an exact name is
        // not proof of ownership -- the previous
        // presentation's dismissal has the exact name too,
        // and before this cover's own stands, a wide scan
        // can only meet that one or a bystander. In the
        // ancestor chain the exact question runs from the
        // first ask, entrance included; wide, it waits
        // for settled, when this cover's own dismissal is
        // in the window to be found. Settings, with no
        // settled report, keeps the wide exact scan from
        // the start, as accepted.
        // Refused candidates are skipped inside the scan,
        // never returned to be refused whole: the stale
        // dismissal stands earlier in the chain than this
        // cover's own, so a scan that returned it and
        // stopped would refuse every retry on the same
        // object and never reach the fresh one behind it
        // -- installed flag never standing, every swipe
        // rescanning, and the release fallback closing
        // what the finger could not drive. Spent or
        // claimed by identity, standing in another window,
        // or standing on another branch: each is skipped
        // and the search goes on to this presentation's
        // own.
        let presentedView = presentedController?.viewIfLoaded
        return SystemZoomDismissal.locate(
            tier: recognizerTierProvider(in: window),
            exactTiers: looseTiers, looseTiers: looseTiers,
            refusing: { source in
                // Driving or disabled candidates are skipped
                // inside the scan, like spent ones: returning
                // the first and refusing it whole in `attempt`
                // never reached this presentation's own
                // dismissal standing behind it, and a card
                // gate waiting on that attach waited for good.
                if source.state != .possible || !source.isEnabled {
                    return true
                }
                if Self.isSpentOrClaimed(
                    source, pairs: SystemZoomDismissal.targets(of: source)) {
                    return true
                }
                // No view, no claim: a recognizer standing
                // in no hierarchy cannot be this
                // presentation's dismissal in this window,
                // whatever its targets name.
                guard let sourceView = source.view else { return true }
                if sourceView.window !== window {
                    return true
                }
                if let presentedView, sourceView !== window,
                   !presentedView.isDescendant(of: sourceView),
                   !sourceView.isDescendant(of: presentedView) {
                    return true
                }
                return false
            })
    }

    /// 原生左缘关闭 pan：`_UIParallaxTransitionPanGestureRecognizer` → `_UIEdgePanDismissSubInteraction.handlePan:`。
    /// Settings/Sources only, baseline verbatim — the guest's exact rule is
    /// `bindZoomEdgePans` below, and says why this one never
    /// bound the system pan through a cover.
    func findNativeLeftEdgePan(in window: UIWindow) -> UIGestureRecognizer? {
        // The ancestor chain and the window, where the
        // system hangs this presentation's dismissal --
        // never every window and the whole desktop under
        // the cover. The wide walk ran at a left
        // touch-down, reflecting every recognizer in every
        // window inside the swipe's first frames, and the
        // first bare edge pan it met could be another
        // presentation's. In the chain there is no desktop
        // pop and no other window's anything, the same
        // ground `bindZoomEdgePans` stands on.
        var seen: Set<ObjectIdentifier> = []
        let candidates = (ancestorRecognizers() + (window.gestureRecognizers ?? []))
            .filter { seen.insert(ObjectIdentifier($0)).inserted }
        // Already-bound pans are skipped whole, stale ones
        // included: returning the first match and stopping
        // there let a previous presentation's pan, bound
        // at install before this cover's own stood, answer
        // every later ask while the fresh pan behind it
        // stayed unbound and drove alongside the driver.
        for recognizer in candidates
        where !(recognizer is EdgePinchDismissDriver)
            && !boundSystemPans.contains(recognizer) {
            // The nc dock's own window-level edge pans are bare
            // UIScreenEdgePanGestureRecognizers on the key window, so they
            // come first in this walk: without this skip the bare rule
            // below would bind the dock's left swipe and leave the
            // system's pan driving Settings alongside our driver.
            let pairs = SystemZoomDismissal.targets(of: recognizer)
            if pairs.contains(where: {
                NSStringFromClass(type(of: $0.target)).contains("MultitaskDockManager")
            }) { continue }
            if let edge = recognizer as? UIScreenEdgePanGestureRecognizer,
               edge.edges.contains(.left),
               !pairs.isEmpty {
                return edge
            }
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

    /// Settings/Sources: the system's left-edge pan waits for
    /// our driver to fail instead of being switched off — public
    /// arbitration, so a system re-enable cannot undo it. The
    /// driver holds every touch it claimed (begun, or still
    /// possible) and ignores one it did not; its one failure is
    /// `abandonBeforeDriving` — a second finger, or the system
    /// pinch already driving — which frees the pan mid-touch,
    /// the one case disabling never had. Bound once, weak-recorded;
    /// asked again at every left touch-down in case the system
    /// installed its pan late, or replaced it.
    func bindNativeLeftEdgePans(in window: UIWindow) {
        guard let driver,
              let pan = findNativeLeftEdgePan(in: window),
              !boundSystemPans.contains(pan) else { return }
        boundSystemPans.add(pan)
        pan.require(toFail: driver)
        LCNavLog("[LCNav] native left edge pan bound to driver class=%@ view=%@",
              NSStringFromClass(type(of: pan)),
              pan.view.map { NSStringFromClass(type(of: $0)) } ?? "nil")
    }

    /// Guest path only: the system's zoom dismissal pans, all of them,
    /// exactly matched — `_UIParallaxTransitionPanGestureRecognizer` by
    /// class, or a target naming `_UIEdgePanDismissSubInteraction`, and
    /// now the third dismissal gesture the zoom installs, the content
    /// swipe / swipe-down, which nothing here had ever bound.
    /// That asymmetry is the left edge's: our synthetic pinch is a
    /// continuous mirror of the right, but the driver begins only
    /// at its direction gate and the delegate allows simultaneous
    /// recognition, so a content swipe left enabled takes a leftward-
    /// starting finger first and drives the same cover its own way —
    /// on device, off to the top-left. Pans only, still: the original
    /// pinch stays enabled and unbound, as it does for Settings.
    /// Bound, not switched off: each matched pan is told to wait
    /// for our driver to fail (`require(toFail:)`), public
    /// arbitration a system re-enable cannot undo — the driver
    /// holds every touch it claimed and ignores one it did not,
    /// so a bound pan cannot take an edge touch the driver holds
    /// (its one failure, `abandonBeforeDriving`, frees the pan
    /// mid-touch; see `bindNativeLeftEdgePans`), and the
    /// delegate's simultaneous answer for it is no besides.
    ///
    /// The old finder returned the *first* match and tried a bare
    /// `UIScreenEdgePanGestureRecognizer` before the exact rule, with no
    /// `isEnabled` filter: through the cover the desktop is still in the
    /// window, its navigation pop is exactly such a bare left edge pan and
    /// comes first in the walk, so the system's own parallax pan was never
    /// the one dealt with — a left swipe just after opening was the
    /// system pan and our driver driving the same cover at once. No bare
    /// rule here, so no navigation pop, the desktop's included, can match.
    /// Matching rules unchanged from the disabling days; only the
    /// dealing-with changed. A pan already bound is skipped whole
    /// — no second requirement, no ivar reflection — so asking
    /// again at every signal (install, settled, prewarm, touch)
    /// costs the ancestor walk alone once the pans are known, and
    /// a pan the system installs late, or replaces, is bound at
    /// the next ask.
    /// Ancestor chain only — the presented view up to the window, where
    /// the system hangs this cover's dismissal. The old walk crossed
    /// every window and the whole desktop under the cover, so the
    /// widened rules below could never be trusted: somebody else's
    /// sheet swipe, or the desktop navigation's own pop, was one
    /// private name away. In the chain there is no desktop pop (it
    /// lives on the navigation view, a sibling under the cover, never
    /// an ancestor) and no other window's anything, so a target that
    /// names a dismissal and not the pinch is this cover's, whatever
    /// this system calls it. Only a scan that binds something new
    /// logs, and logs exactly what it bound: this runs at touch-down
    /// too, where a log-file write per swipe was its own stall.
    func bindZoomEdgePans() {
        guard let driver else { return }
        let ancestors = ancestorRecognizers()
        let matched = ancestors.filter {
            !($0 is EdgePinchDismissDriver)
                && !boundSystemPans.contains($0)
                && Self.isNativeZoomDismissPan($0)
        }
        guard !matched.isEmpty else { return }
        if LCSharedUtils.diagnosticLogEnabled() {
            let entries = matched.map { recognizer in
                let targets = SystemZoomDismissal.targets(of: recognizer)
                    .map { "\(NSStringFromClass(type(of: $0.target))).\(NSStringFromSelector($0.action))" }
                    .joined(separator: ",")
                return "\(NSStringFromClass(type(of: recognizer)))"
                    + "[on=\(recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil")"
                    + " enabled=\(recognizer.isEnabled)"
                    + " targets=\(targets.isEmpty ? "none" : targets)]"
            }
            LCNavLog("[LCNav] zoom pans bound to driver ancestors=%d newlyBound=%d: %@",
                     ancestors.count, matched.count, entries.joined(separator: " | "))
        }
        for recognizer in matched {
            boundSystemPans.add(recognizer)
            recognizer.require(toFail: driver)
        }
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
        return SystemZoomDismissal.targets(of: recognizer).contains {
            let target = NSStringFromClass(type(of: $0.target)).lowercased()
            if target.contains("edgepandismiss") || target.contains("swipedismiss")
                || target.contains("contentpan") {
                return true
            }
            // Fallback, safe only because the caller walks the ancestor
            // chain alone: any other dismissal target this system
            // hangs over the cover, the pinch's excepted. A renamed
            // private interaction is then still bound instead of
            // driving the cover alongside our driver.
            return target.contains("dismiss") && !target.contains("pinch")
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

    // MARK: ZoomOptions 私有接入

    /// SwiftUI 的 `.navigationTransition(.zoom)` 不公开它内部那份
    /// `UIViewController.Transition.ZoomOptions`，所以
    /// `interactiveDismissShouldBegin` / `alignmentRectProvider`
    /// 无从直接设置。这里在系统捏合关闭已经接上驱动的那一刻
    /// （`attempt` 成功、guest 的 settled 再补问一次），从这份
    /// 呈现自己的对象出发私有反射找那份 options：被呈现
    /// controller 链的 `preferredTransition` / `transitioningDelegate`、
    /// 它的 presentation controller、以及刚接上的捏合 target。
    /// 找不到、类型对不上、或系统改了内部结构，就什么都不动，
    /// 现状原样——边缘驱动照旧喂系统捏合。
    ///
    /// 找到后两个回调都先问 SwiftUI 原本装的那个（有的话），
    /// 没有才答系统默认：interactive 答 true、alignment 答 nil
    /// （整页对齐）。也就是说这一步只把接入点接通并在诊断日志里
    /// 留痕，不改变任何一次打开/关闭的答案；真要拦某次关闭或
    /// 改对齐矩形，改下面两个闭包的答案即可，不必再找 options。
    func wireZoomOptions(source: UIGestureRecognizer) {
        guard #available(iOS 18.0, *) else { return }
        wireZoomOptions18(source: source)
    }

    @available(iOS 18.0, *)
    private func wireZoomOptions18(source: UIGestureRecognizer) {
        var roots: [AnyObject] = []
        var controller = presentedController
        while let current = controller {
            if let transition = current.preferredTransition {
                roots.append(transition)
            }
            if let delegate = current.transitioningDelegate {
                roots.append(delegate as AnyObject)
            }
            controller = current.parent
        }
        // 只读已经存在的 presentation controller：无条件读这个
        // 属性会在没有时新建一个，那是改呈现，不是找 options。
        if presentedController?.presentingViewController != nil,
           let presentation = presentedController?.presentationController {
            roots.append(presentation)
            if let delegate = presentation.delegate {
                roots.append(delegate as AnyObject)
            }
        }
        for pair in SystemZoomDismissal.targets(of: source) {
            roots.append(pair.target)
        }
        guard let options = SystemZoomDismissal.zoomOptions(in: roots) else {
            LCNavLog("[LCNav] zoom options not found label=%@ roots=%@; leaving zoom as-is",
                     diagnosticLabel,
                     roots.map { NSStringFromClass(type(of: $0)) }
                        .joined(separator: ","))
            return
        }
        guard SystemZoomDismissal.claimZoomOptions(options) else { return }
        let previousInteractive = options.interactiveDismissShouldBegin
        options.interactiveDismissShouldBegin = { context in
            let answer = previousInteractive?(context) ?? true
            LCNavLog("[LCNav] zoom options interactiveDismissShouldBegin location=%.0f,%.0f answer=%@ chained=%@",
                     context.location.x, context.location.y,
                     answer ? "yes" : "no",
                     previousInteractive != nil ? "yes" : "no")
            return answer
        }
        let previousAlignment = options.alignmentRectProvider
        options.alignmentRectProvider = { context in
            let rect = previousAlignment?(context)
            LCNavLog("[LCNav] zoom options alignmentRectProvider zoomed=%@ rect=%@ chained=%@",
                     NSStringFromClass(type(of: context.zoomedViewController)),
                     rect.map { NSCoder.string(for: -e) } ?? "nil",
                     previousAlignment != nil ? "yes" : "no")
            return rect
        }
        LCNavLog("[LCNav] zoom options wired label=%@ options=%@ chainedInteractive=%@ chainedAlignment=%@",
                 diagnosticLabel,
                 NSStringFromClass(type(of: options)),
                 previousInteractive != nil ? "yes" : "no",
                 previousAlignment != nil ? "yes" : "no")
    }

}

/// 系统 zoom 关闭交互的适配层：私有 ivar 读取只许出现在这里。
/// 外面只见三个入口——`locate` 找捏合关闭识别器（四级匹配原样，
/// 收窄是功能变更），`targets(of:)` 读一个识别器的 target/action
/// 供拷贝与匹配规则用，`zoomOptions(in:)` 从一份呈现自己的对象
/// 里找 SwiftUI 没公开的那份 ZoomOptions。私有类名、ivar 名若随
/// 系统改名，改这一处。
@MainActor
enum SystemZoomDismissal {
    struct TargetAction {
        let target: AnyObject
        let action: Selector
    }

    /// 一个识别器的 target/action，读自私有 `_targets`。
    static func targets(of recognizer: UIGestureRecognizer) -> [TargetAction] {
        targetPairs(of: recognizer)
    }

    /// 已经接过回调的 options，弱持有、进程级：同一份 options
    /// 被 settled 的补问或下一份呈现再找到时不许再包一层，
    /// 否则链会一层层套自己的日志闭包。options 死了条目自清，
    /// 新呈现的新 options 照常接。
    private static let wiredZoomOptions =
        NSHashTable<AnyObject>.weakObjects()

    /// 这份 options 还没接过才答 true 并记下；接过答 false。
    @available(iOS 18.0, *)
    static func claimZoomOptions(
        _ options: UIViewController.Transition.ZoomOptions) -> Bool {
        guard !wiredZoomOptions.contains(options) else { return false }
        wiredZoomOptions.add(options)
        return true
    }

    /// 从这份呈现自己的对象出发，广度优先找它内部那份
    /// ZoomOptions。只走对象型 ivar（类型编码 `@` 开头、block
    /// 除外——把结构体/标量 ivar 当对象读是崩溃），深度与
    /// 访问量都有界；view / controller / layer / 识别器不展开，
    /// 免得顺着引用走到桌面或另一份呈现的 transition 上去
    /// （controller 只交出它自己的 transition 与 delegate）。
    /// 找不到答 nil，调用方什么都不动。
    @available(iOS 18.0, *)
    static func zoomOptions(
        in roots: [AnyObject]) -> UIViewController.Transition.ZoomOptions? {
        var queue: [(object: AnyObject, depth: Int)] = []
        var seen: Set<ObjectIdentifier> = []
        func enqueue(_ object: AnyObject, depth: Int) {
            guard seen.count < 384,
                  seen.insert(ObjectIdentifier(object)).inserted else { return }
            queue.append((object, depth))
        }
        for root in roots { enqueue(root, depth: 0) }
        var index = 0
        while index < queue.count {
            let (object, depth) = queue[index]
            index += 1
            if let options = object as? UIViewController.Transition.ZoomOptions {
                return options
            }
            guard depth < 4 else { continue }
            if let controller = object as? UIViewController {
                if let transition = controller.preferredTransition {
                    enqueue(transition, depth: depth + 1)
                }
                if let delegate = controller.transitioningDelegate {
                    enqueue(delegate as AnyObject, depth: depth + 1)
                }
                continue
            }
            if object is UIView || object is CALayer
                || object is UIGestureRecognizer
                || object is NSString || object is NSNumber
                || object is NSValue || object is NSDate
                || object is NSData || object is UIColor
                || object is UIFont || object is UIImage
                || NSStringFromClass(type(of: object)).contains("Block") {
                continue
            }
            if let array = object as? NSArray {
                for element in array {
                    if let element = element as? AnyObject {
                        enqueue(element, depth: depth + 1)
                    }
                }
                continue
            }
            if let set = object as? NSSet {
                for element in set {
                    if let element = element as? AnyObject {
                        enqueue(element, depth: depth + 1)
                    }
                }
                continue
            }
            var cls: AnyClass? = object_getClass(object)
            while let current = cls,
                  ObjectIdentifier(current) != ObjectIdentifier(NSObject.self) {
                var count: UInt32 = 0
                if let ivars = class_copyIvarList(current, &count) {
                    for offset in 0..<Int(count) {
                        let ivar = ivars[offset]
                        guard let encoding = ivar_getTypeEncoding(ivar) else {
                            continue
                        }
                        let type = String(cString: encoding)
                        guard type.hasPrefix("@"), type != "@?",
                              let value = object_getIvar(object, ivar)
                                as? AnyObject else { continue }
                        enqueue(value, depth: depth + 1)
                    }
                    free(ivars)
                }
                cls = class_getSuperclass(current)
            }
        }
        return nil
    }

    /// 捏合关闭驱动：实际类名是私有的 `_UITransformGestureRecognizer`，
    /// target 是 `_UIPinchDismissSubInteraction`、selector 是 `handlePinch:`。
    static func locate(tier: (Int) -> [UIGestureRecognizer],
                       exactTiers: ClosedRange<Int> = 0...1,
                       looseTiers: ClosedRange<Int>,
                       refusing: (UIGestureRecognizer) -> Bool = { _ in false })
        -> UIGestureRecognizer? {
        // Memoised for the scan: four passes ask every recognizer its
        // names, and each answer is ivar reflection — once each is enough.
        var namesCache: [ObjectIdentifier: (className: String, pairs: [(selector: String, targetClass: String)])] = [:]
        func names(_ recognizer: UIGestureRecognizer) -> (className: String, pairs: [(selector: String, targetClass: String)]) {
            if let cached = namesCache[ObjectIdentifier(recognizer)] { return cached }
            let found = (NSStringFromClass(type(of: recognizer)).lowercased(),
                         targetPairs(of: recognizer).map {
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
        func firstMatch(pass: String, tiers: ClosedRange<Int> = 0...1,
                        where matches: (UIGestureRecognizer) -> Bool) -> UIGestureRecognizer? {
            for index in tiers {
                for recognizer in tier(index)
                where matches(recognizer) && !refusing(recognizer) {
                    if LCSharedUtils.diagnosticLogEnabled() {
                        let found = names(recognizer)
                        LCNavLog("[LCNav] pinch scan hit pass=%@ tier=%d class=%@ targets=%@ view=%@ enabled=%@",
                              pass, index, NSStringFromClass(type(of: recognizer)),
                              found.pairs.map { "\($0.targetClass).\($0.selector)" }.joined(separator: ","),
                              recognizer.view.map { NSStringFromClass(type(of: $0)) } ?? "nil",
                              recognizer.isEnabled ? "yes" : "no")
                    }
                    return recognizer
                }
            }
            return nil
        }
        // The ancestor tier is asked whole; the wide tier
        // only through a class-name prefilter. Reflecting
        // every recognizer in the window -- ivar walks for
        // the desktop's hundreds of taps, pans and drags --
        // to learn none of them feeds a pinch dismissal
        // was a scan the asking swipe paid for in its
        // first frames, at install, at settled and again
        // at touch-down whenever the dismissal had not
        // stood yet. The system's dismissal recognizer
        // names its shape (`_UITransformGestureRecognizer`,
        // a pinch by class or by name); a recognizer that
        // names none of those, standing outside this
        // cover's own chain, is not this cover's dismissal
        // whatever its targets say. Inside the chain the
        // full question still runs, so a renamed
        // interaction on the container is found exactly
        // as before.
        func shapedLikePinch(_ recognizer: UIGestureRecognizer) -> Bool {
            if recognizer is UIPinchGestureRecognizer { return true }
            let className = NSStringFromClass(type(of: recognizer)).lowercased()
            return className.contains("transformgesture")
                || className.contains("pinch")
        }
        func exactTarget(_ recognizer: UIGestureRecognizer) -> Bool {
            names(recognizer).pairs.contains(where: { $0.targetClass.contains("pinchdismiss") })
        }
        func exactSelector(_ recognizer: UIGestureRecognizer) -> Bool {
            names(recognizer).pairs.contains(where: { $0.selector.contains("handlepinch") && $0.targetClass.contains("dismiss") })
        }
        func baselineLoose(_ recognizer: UIGestureRecognizer) -> Bool {
            let found = names(recognizer)
            return found.pairs.contains { pair in
                pair.selector.contains("pinch")
                    || pair.targetClass.contains("pinchdismiss")
                    || found.className.contains("transformgesturerecognizer")
            }
        }
        let exactAncestor = exactTiers.lowerBound...min(exactTiers.upperBound, 0)
        if let hit = firstMatch(pass: "exact-target", tiers: exactAncestor, where: exactTarget)
            ?? (exactTiers.upperBound >= 1
                ? firstMatch(pass: "exact-target", tiers: 1...1,
                             where: { shapedLikePinch($0) && exactTarget($0) })
                : nil) { return hit }
        if let hit = firstMatch(pass: "exact-selector", tiers: exactAncestor, where: exactSelector)
            ?? (exactTiers.upperBound >= 1
                ? firstMatch(pass: "exact-selector", tiers: 1...1,
                             where: { shapedLikePinch($0) && exactSelector($0) })
                : nil) { return hit }
        let looseAncestor = looseTiers.lowerBound...min(looseTiers.upperBound, 0)
        if let hit = firstMatch(pass: "baseline-loose", tiers: looseAncestor, where: baselineLoose)
            ?? (looseTiers.upperBound >= 1
                ? firstMatch(pass: "baseline-loose", tiers: 1...1,
                             where: { shapedLikePinch($0) && baselineLoose($0) })
                : nil) { return hit }
        if let hit = firstMatch(pass: "baseline-pinch", tiers: looseTiers, where: {
            $0 is UIPinchGestureRecognizer && !names($0).pairs.isEmpty
        }) { return hit }
        // Only the tiers actually searched are counted:
        // counting a wider one walked it, whole, to write
        // a log line about finding nothing.
        if LCSharedUtils.diagnosticLogEnabled() {
            LCNavLog("[LCNav] pinch scan: nothing among %d recognizers",
                  (0...max(exactTiers.upperBound, looseTiers.upperBound))
                    .reduce(0) { $0 + tier($1).count })
        }
        return nil
    }

    // MARK: 私有 ivar 读取（本类型私有实现）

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
