//
//  LCBottomSwipeHome.swift
//  LiveContainerSwiftUI
//

import Foundation
import UIKit

/// Settings > Appearance > Bottom Swipe Home (Experimental),
/// off until turned on. On, a swipe up from the bottom rim
/// of a maximized guest goes fast home, slow (or dwelt)
/// into the cards -- the edge swipes' own release reading,
/// judged here at the commit. Off, nothing below stands:
/// no deferral is declared, the guest is never armed, and
/// going home from the bottom is the single system swipe
/// it always was.
///
/// The swipe is recognised in the guest, not here. A touch
/// that starts on the guest scene goes straight to the
/// guest process, so no host sensor over the scene ever
/// sees the finger -- the bottom strip this replaces stood
/// in the rim and claimed taps the tab bar should have had,
/// while the deferral that was meant to hand it the first
/// swipe was declared where UIKit never asked. What stands
/// instead: the guest's own window pan, armed by a Darwin
/// word from here only while its cover is up, posting one
/// trigger word back at the verdict (see utils.h). That
/// channel merges posts and queues nothing, so this is a
/// trigger, never a finger follow: the picture does not
/// move under the hand, and the commit -- home shrink or
/// cards -- runs whole from the trigger.
///
/// The deferral half is a hook, because the honest doors
/// were both read by nobody: the SwiftUI modifier on the
/// cover content was never consulted, and a declaration on
/// the cover controller is a child's, which UIKit does not
/// forward to. So `preferredScreenEdgesDeferringSystemGestures`
/// is hooked on the base class, on the root controller's
/// class and on the presented top controller's class --
/// whichever of those the system asks, the answer is the
/// gate's: `.bottom` while the gate stands, the original
/// implementation's own answer the moment it does not.
/// Each class's original IMP is captured before its hook
/// lands, and a class that merely inherits the method is
/// given the base's true original, never the hook itself,
/// so the gate-off road cannot recurse into its own hook.
/// Refresh discovers the root and top classes afresh, so a
/// hosting-controller subclass that appears later is hooked
/// at the next refresh rather than missed for good.
/// Main thread only, whole: every refresh point, the hook's
/// query and the observers land there by construction.
enum LCBottomSwipeHome {
    static let settingKey = "LCBottomSwipeHomeEnabled"

    static var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: settingKey)
    }

    /// The gate, whole: the switch on, a guest cover up,
    /// no cards over it, no built-in screen over that. The
    /// order short-circuits -- off, or no cover, asks
    /// nothing further, so a refresh on the plain desktop
    /// never wakes the dock manager to answer it.
    static var gate: Bool {
        isEnabled
            && LCZoomCoverState.shared.cover != nil
            && !HomeAppSwitcher.isShown
            && MultitaskDockManager.shared.presentedScreenCount == 0
    }

    /// The gate as the hook and the guest hear it: a reset
    /// pulse stands suppressed between its off and its on,
    /// and both answers follow the suppression whole.
    private static var suppressed = false
    private static var effectiveGate: Bool { gate && !suppressed }

    /// How many times the system has asked the deferral
    /// question through the hook, said in every refresh log:
    /// a gate standing with no queries behind it is the
    /// declaration nobody reads, and the log should convict
    /// exactly that.
    private static var queryCount = 0

    /// The window last armed, weak: disarming it is owed
    /// even after its cover is down and the presented-window
    /// lookup no longer names it.
    private static weak var lastArmedWindow: DecoratedAppSceneViewController?

    private static var observersInstalled = false
    private static var pulseGeneration = 0

    /// When the cards last rose on a bottom trigger, for
    /// the resign rollback below; nil where the last
    /// trigger went home or none stands.
    private static var cardsOpenedByTriggerAt: Date?

    // MARK: - Refresh

    /// Re-derive everything from the gate as it stands now:
    /// hooks on the classes the system may ask, the update
    /// request on the root and top controllers, and the
    /// armed word for the cover's container. Called where
    /// any gate input moves -- the cover, the cards window,
    /// the presented-screen count, the switch itself, the
    /// cover settling, the host returning to the foreground
    /// -- and nowhere per frame.
    static func refresh(reason: String) {
        installObserversIfNeeded()
        // Never enabled this process: no hook stands and no
        // update is asked, so the standing shape is untouched
        // whole. Once enabled, the hook stays (the gate-off
        // road is the original answer) and every refresh asks
        // the update, the switch-off refresh included, or a
        // deferral declared while on would stand past it.
        if isEnabled || !originals.isEmpty {
            installHook(on: UIViewController.self)
            let root = keyWindow?.rootViewController
            let top = root?.topPresentedViewController
            if let root { installHook(on: type(of: root)) }
            if let top { installHook(on: type(of: top)) }
            root?.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            if let top, top !== root {
                top.setNeedsUpdateOfScreenEdgesDeferringSystemGestures()
            }
        }
        publishArmedWord()
        // The presented count is read only where the gate
        // itself reached it, so this log never wakes the
        // dock manager to answer a desktop refresh.
        let presented = isEnabled
            && LCZoomCoverState.shared.cover != nil
            && !HomeAppSwitcher.isShown
            ? MultitaskDockManager.shared.presentedScreenCount : -1
        LCNavLog("[LCNav] bottomSwipe refresh reason=%@ gate=%@ suppressed=%@ queries=%d cover=%@ cards=%@ presented=%d switch=%@",
                 reason,
                 gate ? "yes" : "no",
                 suppressed ? "yes" : "no",
                 queryCount,
                 LCZoomCoverState.shared.cover != nil ? "yes" : "no",
                 HomeAppSwitcher.isShown ? "yes" : "no",
                 presented,
                 isEnabled ? "on" : "off")
    }

    /// The armed word for the cover's container, and the
    /// disarm owed to whichever container was armed before
    /// it. The cover's window is named by the presented
    /// lookup, set before the cover state moves, with the
    /// cover's own child behind it for a cover the lookup
    /// has already let go of.
    private static func publishArmedWord() {
        let coverWindow: DecoratedAppSceneViewController? =
            LCZoomCoverState.shared.cover.flatMap { cover in
                DecoratedAppSceneViewController.lc_zoomPresentedWindow()
                    ?? cover.controller.children
                        .compactMap { $0 as? DecoratedAppSceneViewController }
                        .first
            }
        if effectiveGate, let coverWindow {
            if let lastArmedWindow, lastArmedWindow !== coverWindow {
                lastArmedWindow.lc_publishBottomSwipeArmed(false)
            }
            coverWindow.lc_publishBottomSwipeArmed(true)
            lastArmedWindow = coverWindow
        } else {
            lastArmedWindow?.lc_publishBottomSwipeArmed(false)
            lastArmedWindow = nil
        }
    }

    /// The deferral is one swipe deep: the first swipe up
    /// spends it, and re-asking with the same answer standing
    /// does not re-arm it. So the reset is a pulse -- gate
    /// suppressed off, update asked, then on again a beat
    /// later -- and the guest's armed word pulses with it,
    /// so no pan stands armed over a deferral that is
    /// momentarily not declared. Run after every trigger
    /// (cards refused, it is the whole answer; home or cards
    /// accepted, the gate's own inputs have already closed
    /// it and the pulse is harmless) and on the host's
    /// return to the foreground, where the system's one
    /// swipe may have been spent outside.
    static func resetDeferral(reason: String) {
        // Nothing ever declared, nothing to reset: the
        // foreground observer lands here on every return,
        // switch off included.
        guard isEnabled || !originals.isEmpty else { return }
        pulseGeneration += 1
        let generation = pulseGeneration
        suppressed = true
        refresh(reason: reason + ":pulseOff")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            guard generation == pulseGeneration else { return }
            suppressed = false
            refresh(reason: reason + ":pulseOn")
        }
    }

    // MARK: - Trigger outcomes

    /// The cards rose on a bottom trigger just now. If the
    /// host resigns active within about half a second of
    /// it, the system took that swipe home after all -- the
    /// deferral did not hold -- and cards standing over a
    /// desktop nobody is looking at are taken down whole,
    /// so the return lands on the desktop the system swipe
    /// asked for. A home trigger records nothing: resigning
    /// behind it is the expected road, never rolled back.
    static func noteCardsOpenedByTrigger() {
        cardsOpenedByTriggerAt = Date()
    }

    static func noteHomeByTrigger() {
        cardsOpenedByTriggerAt = nil
    }

    private static func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    resetDeferral(reason: "foreground")
                }
            }
        NotificationCenter.default.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    guard let openedAt = cardsOpenedByTriggerAt else { return }
                    cardsOpenedByTriggerAt = nil
                    guard Date().timeIntervalSince(openedAt) <= 0.5,
                          HomeAppSwitcher.isShown else { return }
                    LCNavLog("[LCNav] bottomSwipe resign rollback: cards down")
                    HomeAppSwitcher.dismiss(animated: false)
                }
            }
    }

    private static var keyWindow: UIWindow? {
        UIApplication.shared.connectedScenes
            .lazy
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
    }

    // MARK: - The deferral hook

    private typealias DeferralIMP =
        @convention(c) (AnyObject, Selector) -> UInt

    /// Each hooked class's original implementation, by class
    /// identity. System and hosting classes outlive the
    /// process, so nothing here is ever unhooked.
    private static var originals: [ObjectIdentifier: IMP] = [:]

    private static let hookIMP: IMP = unsafeBitCast(
        { (receiver: AnyObject, selector: Selector) -> UInt in
            LCBottomSwipeHome.queryCount += 1
            if LCBottomSwipeHome.effectiveGate {
                return UIRectEdge.bottom.rawValue
            }
            guard let original = LCBottomSwipeHome
                    .originalIMP(for: receiver) else {
                return 0
            }
            return unsafeBitCast(original, to: DeferralIMP.self)(
                receiver, selector)
        } as DeferralIMP,
        to: IMP.self)

    /// The original answer for this receiver: the nearest
    /// hooked class in its own hierarchy. A subclass of a
    /// hooked class that overrides nothing inherits the hook
    /// and walks up to that class's original; a class hooked
    /// in its own right answers with its own.
    private static func originalIMP(for receiver: AnyObject) -> IMP? {
        var cls: AnyClass? = object_getClass(receiver)
        while let current = cls {
            if let original = originals[ObjectIdentifier(current)] {
                return original
            }
            cls = class_getSuperclass(current)
        }
        return nil
    }

    private static func installHook(on cls: AnyClass) {
        let key = ObjectIdentifier(cls)
        guard originals[key] == nil else { return }
        let selector = #selector(
            getter: UIViewController
                .preferredScreenEdgesDeferringSystemGestures)
        guard let method = class_getInstanceMethod(cls, selector) else {
            return
        }
        // Whether this class defines the method itself or
        // merely inherits it. Inherited, the IMP standing
        // there now may already be the base hook (the base is
        // always hooked first), and capturing it as the
        // original would make the gate-off road call the hook
        // from the hook for good -- so an inheriting class is
        // given the base's captured true original, and the
        // hook is added to it outright.
        var count: UInt32 = 0
        let methods = class_copyMethodList(cls, &count)
        var definesItsOwn = false
        if let methods {
            for index in 0..<Int(count) where
                method_getName(methods[index]) == selector {
                definesItsOwn = true
                break
            }
            free(methods)
        }
        if definesItsOwn {
            originals[key] = method_setImplementation(method, hookIMP)
        } else {
            let baseOriginal = originals[ObjectIdentifier(UIViewController.self)]
                ?? method_getImplementation(method)
            originals[key] = baseOriginal
            class_addMethod(cls, selector, hookIMP,
                            method_getTypeEncoding(method))
        }
        LCNavLog("[LCNav] bottomSwipe deferral hook installed on %@ own=%@",
                 NSStringFromClass(cls), definesItsOwn ? "yes" : "no")
    }
}
