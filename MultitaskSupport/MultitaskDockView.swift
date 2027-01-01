//
//  MultitaskDockView.swift
//  LiveContainer
//
//  Created by boa-z on 2025/6/28.
//
//  侧边快捷栏（多任务 Dock）换成 Ncontainer 的样式与交互：
//  - 竖排图标 + 加号，图标下方白点表示窗口在台上，窗口隐藏时图标变淡；
//  - 长按图标进入抖动模式，点左上角减号关闭窗口；
//  - 拖动 Dock 吸附到屏幕上下/中间，拖出边缘收起成贴边小把手（chevron）；
//  - 点/拖把手或从屏幕边缘滑出可拉回 Dock。
//
//  只替换快捷栏；窗口本体、红绿灯与窗口开合动画仍沿用 MultitaskSupport 里
//  现有实现（bringMultitaskViewToFront / animateViewAppearance 等）。
//

import Foundation
import SwiftUI
import UIKit
import Combine
import notify

// MARK: - App Info Provider
class AppInfoProvider {
    
    static let shared = AppInfoProvider()
    
    private var infoCacheByUUID = [String: LCAppInfo]()
    private var infoCacheByName = [String: LCAppInfo]()
    private let cacheQueue = DispatchQueue(label: "com.kdt.ncontainer.appinfoprovider.cachequeue", attributes: .concurrent)
    
    private init() {}

    /// Clears both info caches whole, for a memory warning
    /// (HomeAppSwitcher.handleMemoryWarning): every entry
    /// rebuilds on its next ask, from the shared model or
    /// disk, so nothing standing loses its app info -- a
    /// window holds its own LCAppInfo, not the cache's.
    public func purgeCaches() {
        cacheQueue.async(flags: .barrier) {
            self.infoCacheByUUID.removeAll()
            self.infoCacheByName.removeAll()
        }
    }
    
    public func findAppInfo(appName: String, dataUUID: String) -> LCAppInfo? {
        // The table first, as `cachedIcon` already reads it:
        // the shared-model search below walks every installed
        // app (and then every one again by name), and this is
        // asked per visible window on every keep-awake
        // recompute -- a whole installed-apps scan, several
        // times a round, for an answer that cannot change
        // while the window stands. The table holds the app
        // info itself, so a mode changed on it answers fresh;
        // a memory warning clears the table whole
        // (`purgeCaches`), which is also where a replaced
        // model's stale info leaves.
        if let cached = cacheQueue.sync(execute: { infoCacheByUUID[dataUUID] }) {
            return cached
        }
        if let appInfo = findAppInfoFromSharedModel(appName: appName, dataUUID: dataUUID) {
            cacheQueue.async(flags: .barrier) { self.infoCacheByUUID[dataUUID] = appInfo }
            return appInfo
        }
        if let appInfo = findAppInfo(byUUID: dataUUID) {
            return appInfo
        }
        return findAppInfo(byName: appName)
    }
    
    /// The table alone, no search: for a fingerprint that
    /// must stay cheaper than the scan it gates. Nil where
    /// no ask has found this container yet; the scan that
    /// follows finds and tables it, and the next
    /// fingerprint reads its mode from here.
    func cachedInfo(dataUUID: String) -> LCAppInfo? {
        cacheQueue.sync { infoCacheByUUID[dataUUID] }
    }

    /// A window registering with its info in hand tables
    /// that very instance, so the table-first read above
    /// can never answer with a disk-built stand-in from
    /// an ask that landed before the shared model stood.
    func seedCache(_ appInfo: LCAppInfo, dataUUID: String) {
        cacheQueue.async(flags: .barrier) {
            self.infoCacheByUUID[dataUUID] = appInfo
        }
    }

    public func findAppInfo(byUUID dataUUID: String) -> LCAppInfo? {
        if let cachedInfo = cacheQueue.sync(execute: { infoCacheByUUID[dataUUID] }) {
            return cachedInfo
        }
        
        guard let appGroupPath = LCSharedUtils.appGroupPath()?.path else { return nil }
        
        let searchPaths = [
            "\(appGroupPath)/Ncontainer/Data/Application/\(dataUUID)/LCAppInfo.plist",
            "\(appGroupPath)/Containers/\(dataUUID)/LCAppInfo.plist",
            "\(FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path ?? "")/Data/Application/\(dataUUID)/LCAppInfo.plist"
        ]
        
        for path in searchPaths {
            if FileManager.default.fileExists(atPath: path),
               let appInfoDict = NSDictionary(contentsOfFile: path),
               let bundlePath = appInfoDict["bundlePath"] as? String,
               let appInfo = LCAppInfo(bundlePath: bundlePath) {
                
                cacheQueue.async(flags: .barrier) { self.infoCacheByUUID[dataUUID] = appInfo }
                return appInfo
            }
        }
        return nil
    }

    public func findAppInfo(byName appName: String) -> LCAppInfo? {
        if let cachedInfo = cacheQueue.sync(execute: { infoCacheByName[appName] }) {
            return cachedInfo
        }

        var searchPaths: [String] = []
        if let appGroupPath = LCSharedUtils.appGroupPath()?.path {
            searchPaths.append("\(appGroupPath)/Ncontainer/Applications")
        }
        if let docPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first?.path {
            searchPaths.append("\(docPath)/Applications")
        }

        for appsPath in searchPaths {
            guard let appDirs = try? FileManager.default.contentsOfDirectory(atPath: appsPath) else { continue }
            
            for appDir in appDirs where appDir.hasSuffix(".app") {
                if let appInfo = LCAppInfo(bundlePath: "\(appsPath)/\(appDir)"), appInfo.displayName() == appName {
                    cacheQueue.async(flags: .barrier) { self.infoCacheByName[appName] = appInfo }
                    return appInfo
                }
            }
        }
        return nil
    }

    private func findAppInfoFromSharedModel(appName: String, dataUUID: String) -> LCAppInfo? {
        let allApps = DataManager.shared.model.apps + DataManager.shared.model.hiddenApps
        
        for appModel in allApps {
            if appModel.appInfo.containers.contains(where: { $0.folderName == dataUUID }) {
                return appModel.appInfo
            }
        }
        
        for appModel in allApps {
            if appModel.appInfo.displayName() == appName {
                return appModel.appInfo
            }
        }
        return nil
    }
    
    /// The app's Home Screen icon as it already stands -- in memory
    /// or saved, the other variant until this one has been drawn --
    /// or nil. The shared model only, and nothing drawn: this is
    /// asked on the main thread in the middle of a launch, where a
    /// disk search or a draw would be a hitch before the first
    /// frame, and no icon at all is a perfectly good answer.
    func cachedIcon(appName: String, dataUUID: String) -> UIImage? {
        // By container, from the table, where an earlier
        // ask already found it: the shared-model search
        // walks every installed app (and then every one
        // again by name), and the cards ask per card per
        // raising. The table holds the app info itself,
        // so the icon is still read off it fresh -- a
        // redrawn dark/light pair answers as drawn -- and
        // a memory warning clears the table whole
        // (`purgeCaches`), which is also where a replaced
        // model's stale info leaves.
        if let appInfo = cacheQueue.sync(execute: { infoCacheByUUID[dataUUID] }) {
            let isDark = LCAppearance.isDarkIcon
            return appInfo.cachedHomeScreenIconIsDarkIcon(isDark)
                ?? appInfo.cachedHomeScreenIconIsDarkIcon(!isDark)
        }
        guard let appInfo = findAppInfoFromSharedModel(appName: appName, dataUUID: dataUUID) else {
            return nil
        }
        cacheQueue.async(flags: .barrier) { self.infoCacheByUUID[dataUUID] = appInfo }
        let isDark = LCAppearance.isDarkIcon
        return appInfo.cachedHomeScreenIconIsDarkIcon(isDark)
            ?? appInfo.cachedHomeScreenIconIsDarkIcon(!isDark)
    }

}

// MARK: - App Model for Dock
@objc class DockAppModel: NSObject, ObservableObject, Identifiable {
    let id = UUID()
    @objc let appName: String
    @objc let appUUID: String
    let appInfo: LCAppInfo?
    var view: UIView?
    /// The window's controller, resolved once when the record
    /// is made (or re-attached by a repeat add) instead of by
    /// every reader walking the view's associated object.
    weak var decorated: DecoratedAppSceneViewController?
    /// Last time the guest was used (left for home/cards),
    /// stamped at the change points; the cap reads it here.
    var lastUsed: Date?
    /// The guest's published keep-awake request and its
    /// Darwin observer token, on the record itself.
    var guestKeepAwakeRequest = false
    var keepAwakeToken: Int32?
    
    @objc init(appName: String, appUUID: String, appInfo: LCAppInfo? = nil, view: UIView?) {
        self.appName = appName
        self.appUUID = appUUID
        self.appInfo = appInfo
        self.view = view
        self.decorated = view?.lc_windowController()
            as? DecoratedAppSceneViewController
        super.init()
    }
}


/// The dock's ear on the host's turn. The dock's hosting
/// controller is no one's child -- its view stands in the
/// key window by hand -- so UIKit never hands it the
/// rotation coordinator, and the dock used to answer a
/// device-orientation notification with a spring of its
/// own, beside the turn. This probe is a child of the root
/// controller with no visible view of its own; the turn
/// reaches it as it reaches every child, and the manager
/// writes the dock's landed frame in the coordinator's
/// alongside block, on the rotation's own curve.
@available(iOS 16.0, *)
private final class DockRotationProbeViewController: UIViewController {
    weak var manager: MultitaskDockManager?

    override func loadView() {
        let view = UIView(frame: .zero)
        view.isHidden = true
        view.isUserInteractionEnabled = false
        self.view = view
    }

    override func viewWillTransition(to size: CGSize,
                                     with coordinator: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: coordinator)
        manager?.dockHostWillTransition(to: size, with: coordinator)
    }
}

// MARK: - MultitaskDockView Manager
@available(iOS 16.0, *)
@objc public class MultitaskDockManager: NSObject, ObservableObject {
    @objc public static let shared = MultitaskDockManager()

    @Published var apps: [DockAppModel] = []
    @Published var isVisible: Bool = false
    @Published var isDockHidden: Bool = false
    /// The apps whose windows are out of sight, minimized or in Picture in
    /// Picture, by their container. The dock fades them and drops their dot.
    @Published var hiddenAppUUIDs: Set<String> = []
    @Published var settingsChanged: Bool = false

    @objc public var windowHostingView = VirtualWindowsHostView()

    /// Whether the side quick bar shows at all (Settings > Multitask,
    /// on unless turned off). Only the bar itself is at stake: `apps`
    /// is also the registry every icon tap finds its window through,
    /// so windows are added and removed exactly as before, and a
    /// window with nowhere in the bar to go shrinks into its Home
    /// Screen icon instead (DecoratedAppSceneViewController).
    @objc public var isQuickBarEnabled: Bool {
        guard let stored = LCUtils.appGroupUserDefault.object(forKey: "LCMultitaskQuickBarEnabled") as? NSNumber else {
            return true
        }
        return stored.boolValue
    }
    /// The setting as last applied to the bar, so the defaults
    /// observer below — which hears every write to the group suite,
    /// the sliders included — acts only when the switch itself moves.
    private var appliedQuickBarEnabled: Bool?

    /// The group-suite values the dock actually reads, as last seen by
    /// the defaults observer. The suite is written by half the app
    /// (layout saves, appearance, keep-alive…), and every write used to
    /// toggle `settingsChanged` -- a full dock redraw with its spring --
    /// and re-place the dock's frame, whether or not anything the dock
    /// reads had moved. Now a write that leaves these values as they
    /// were is ignored whole. Every key read anywhere in this file is
    /// here: the quick-bar switch, the dock's width and its ear's length
    /// and width (the hide threshold derives from the width), and the
    /// multitask mode. The appearance key is not: the icon views read it
    /// through `@AppStorage`, which already updates only them.
    private struct DockDefaultsSnapshot: Equatable {
        var quickBarEnabled: Bool?
        var dockWidth: Double
        var earLength: Double
        var earWidth: Double
        var multitaskMode: Int

        static func current() -> DockDefaultsSnapshot {
            let defaults = LCUtils.appGroupUserDefault
            return DockDefaultsSnapshot(
                quickBarEnabled: (defaults.object(forKey: "LCMultitaskQuickBarEnabled") as? NSNumber)?.boolValue,
                dockWidth: defaults.double(forKey: "LCDockWidth"),
                earLength: defaults.double(forKey: "LCDockEarLength"),
                earWidth: defaults.double(forKey: "LCDockEarWidth"),
                multitaskMode: defaults.integer(forKey: "LCMultitaskMode"))
        }
    }
    private var lastDockDefaults: DockDefaultsSnapshot?

    /// Whether any app's window is on the stage (old nc
    /// MultitaskDockManager.hasWindows, which the Home Screen reads).
    @objc public static var hasWindows: Bool {
        !shared.apps.isEmpty
    }

    /// The one live-app list every reader shares: the
    /// registry itself, dead windows filtered in this one
    /// place. Cards, Dock, keep-awake and the cap all read
    /// `apps` (or this) instead of scanning windows afresh.
    var liveApps: [DockAppModel] {
        apps.filter { $0.decorated?.lc_isDead != true }
    }

    func guestRecord(uuid: String) -> DockAppModel? {
        apps.first { $0.appUUID == uuid }
    }

    /// A keep-awake input changed at its change point
    /// (cards, mode, PiP, guest request): mark and ask.
    @objc public func noteKeepAwakeInputsChanged() {
        keepScreenAwakeDirty = true
        updateKeepScreenAwake()
    }

    /// Puts the apps' windows back above the Home Screen, after a screen
    /// that covered it, like Settings, has closed.
    @objc public func keepWindowsAboveHomeScreen() {
        ensureWindowHostingViewOnStage()
    }

    /// How many full-screen windows are shown through the system's zoom
    /// presentation right now. Counted, not a flag: one window's
    /// presentation coming down must not declare another's gone. Each
    /// window adds and removes exactly its own. While one is up the
    /// dock's own window-level edge swipes stand down (see
    /// `setupEdgeGestureRecognizers`): the edges belong to the guest's
    /// close driver and, on the left at level 2+, to the guest itself —
    /// a dock edge pan on the same window would arbitrate against both.
    /// The tucked ear itself stays tappable wherever it shows.
    @objc public var zoomPresentationCount = 0 {
        didSet {
            if zoomPresentationCount > 0 {
                removeEdgeGestureRecognizers()
            } else if oldValue > 0 {
                setupEdgeGestureRecognizers()
            }
        }
    }
    @objc public var isZoomPresented: Bool { zoomPresentationCount > 0 }

    /// A built-in screen (Settings, Sources, an app's settings) is
    /// presented over the desktop. Its cover is not a zoom
    /// presentation by the count above — that is the guest's — so
    /// the bar's right screen-edge pan used to stay installed on
    /// the key window under it, answering the same hand the
    /// screen's own edge driver was driving: the bar out behind
    /// the cover at 30 points, and now the cards up at a pause
    /// with the bar already out under them. The screen says so
    /// while it stands and takes it back as it goes; counted like
    /// the zoom's, so an overlap cannot restore the edge early.
    /// The ear is a view, not this recognizer, and stays tappable
    /// wherever it shows. On the plain desktop the switcher's own
    /// edge pans settle the same hand by gesture dependency
    /// (HomeAppSwitcherDesktopEdge); this count is the in-app half,
    /// where the recognizer is simply not installed.
    @objc public var presentedScreenCount = 0 {
        didSet {
            if presentedScreenCount > 0 {
                removeEdgeGestureRecognizers()
            } else if oldValue > 0 {
                setupEdgeGestureRecognizers()
            }
            // A built-in cover standing over the stage occludes
            // every non-PiP guest (see the keep-awake occlusion
            // gate), and its going uncovers them: re-derive the
            // idle timer on the count's own change. didSet does
            // not run for the initial value, and the recompute
            // never writes this count, so neither init order nor
            // recursion is in play.
            if oldValue != presentedScreenCount {
                noteKeepAwakeInputsChanged()
                // A built-in cover over the guest stands
                // the bottom deferral down, its going
                // stands it back up (see
                // LCBottomSwipeDeferral).
                LCBottomSwipeDeferral.refresh(reason: "presented-screen")
            }
        }
    }

    /// Moving the host takes every guest scene out of a window for an
    /// instant, and a scene controller clears its delegate when that
    /// happens (its retain cycle's way out when a window really closes).
    /// The windows are still on stage, so their delegates go straight
    /// back — the scene controller itself is left exactly as it was,
    /// closing behaviour included.
    @objc public func lc_restoreSceneDelegates() {
        for subview in windowHostingView.subviews {
            if let vc = subview.lc_windowController() as? DecoratedAppSceneViewController {
                vc.appSceneVC.delegate = vc
            }
        }
    }

    /// The virtual windows host stays on the key window's root view, above
    /// the SwiftUI desktop, and is re-asserted on every window open.
    /// Not while a zoom presentation is up, though: the presented window
    /// is the snapshot controller's child, the desktop under the cover is
    /// what the system shrinks the picture back onto, and re-fronting the
    /// host (or moving it house) mid-presentation is how siblings and
    /// scene delegates get lost. The presentation's own teardown calls
    /// this again once it is gone.
    @objc public func ensureWindowHostingViewOnStage() {
        installRotationProbeIfNeeded()
        guard !isZoomPresented else {
            windowHostingView.isHidden = false
            windowHostingView.alpha = 1
            return
        }
        guard let window = keyWindow, let rootView = window.rootViewController?.view else { return }
        // Mounted once, then left where it stands -- official
        // LiveContainer hangs its host in the root view at
        // init and never moves it. Moving house on every
        // open takes every guest scene out of its window for
        // the move (viewDidMoveToWindow:nil clears delegates
        // on the way), so a host standing inside the root
        // hierarchy is never moved. A host outside it is the
        // parent-mismatch shape itself -- every window in it
        // is the root controller's child, and a child's view
        // may not live outside its parent's hierarchy -- so
        // that one state is repaired back into the root and
        // the delegates restored, instead of logged and left.
        var hostInRoot = false
        var ancestor: UIView? = windowHostingView
        while let view = ancestor {
            if view === rootView { hostInRoot = true; break }
            ancestor = view.superview
        }
        if !hostInRoot {
            LCNavLog("[LCNav] window-host: mounted in main window, scene windows levels=%@",
                     window.windowScene?.windows.map { String(format: "%.0f", $0.windowLevel.rawValue) }.joined(separator: ",") ?? "?")
            rootView.addSubview(windowHostingView)
            lc_restoreSceneDelegates()
        }
        if windowHostingView.frame != rootView.bounds {
            windowHostingView.frame = rootView.bounds
        }
        if windowHostingView.autoresizingMask != [.flexibleWidth, .flexibleHeight] {
            windowHostingView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        }
        if windowHostingView.isHidden { windowHostingView.isHidden = false }
        if windowHostingView.alpha != 1 { windowHostingView.alpha = 1 }
        if rootView.subviews.last !== windowHostingView {
            rootView.bringSubviewToFront(windowHostingView)
        }
    }

    internal var hostingController: UIHostingController<AnyView>?
    /// The rotation probe standing as the root controller's
    /// child (see DockRotationProbeViewController), installed
    /// when the dock shows and re-homed if the root changes.
    private var rotationProbe: DockRotationProbeViewController?
    private var leftEdgeGesture: UIScreenEdgePanGestureRecognizer?
    private var rightEdgeGesture: UIScreenEdgePanGestureRecognizer?
    /// Status bar fix state: whether the host status bar override is
    /// currently applied.
    private var statusBarFixApplied = false
    /// The app currently in front in multitask (nil when every window
    /// is minimized). Maintained by updateStatusBarFix(), which already
    /// runs on every front-app change.
    private var frontAppUUID: String?
    /// One visibility refresh already queued: the doors
    /// that ask (every status-bar ask, every mode setter)
    /// land several times a round, and each queued its own
    /// whole scan of the windows and their controllers.
    private var windowVisibilityRefreshQueued = false
    /// Keep-awake inputs changed since the last recompute.
    /// Change points set it; asks only check it, so a round
    /// of repeated asks costs one Bool, not a full scan.
    private var keepScreenAwakeDirty = true

    /// Screen keep-awake (屏幕长亮), owned here whole: this manager
    /// is the one writer of the host's idle timer. A guest cannot
    /// reach that timer from its own process, so it publishes its
    /// own keep-awake request as the state of a Darwin notification
    /// named for its container; the per-app mode in LCAppInfo says
    /// whether that request is followed (automatic), overridden to
    /// always awake while visible (keepAwake), or ignored
    /// (allowSleep). Tokens and last-read requests by container;
    /// a container leaves both when its window leaves `apps`.
    /// Containers whose observer registration has already been
    /// logged as failed, so a refresh retrying it does not log
    /// the same failure every time. Cleared on success/removal.
    private var keepScreenAwakeRegistrationFailures: Set<String> = []
    private static var keepScreenAwakeLifecycleRegistered = false

    public struct Constants {
        // MARK: - Layout & Sizing
        static let defaultDockWidth: CGFloat = 72.0
        static let minAdaptiveDockWidth: CGFloat = 50.0
        static let minAdaptiveIconSize: CGFloat = 10.0
        static let maxIconSize: CGFloat = 100.0
        static let initialDockShowHeight: CGFloat = 120.0
        /// The slim glass bar left on screen while the dock is tucked into
        /// its side, which brings the dock back when tapped or pulled.
        static let defaultDockEarLength: CGFloat = 96.0
        static let defaultDockEarWidth: CGFloat = 14.0
        /// Invisible touch padding on the screen side of that bar, so a thin
        /// glass bar is still easy to tap and drag.
        static let earHitSlop: CGFloat = 14.0
        /// Gap between the bar and the screen edge, so it doesn't sit right
        /// on the edge (where a full-screen app's own edge gesture owns the
        /// touches) and can still be grabbed.
        static let earEdgeGap: CGFloat = 5.0
        /// Room under the last app for its open-window dot.
        static let indicatorSpace: CGFloat = 6.0
        /// How far a finger can move on an icon and still tap it. Further,
        /// it's dragging the dock.
        static let tapSlop: CGFloat = 10.0
        /// How an app's icon comes into the dock and goes out of it, and how
        /// long that takes, after which the dock's frame catches up.
        static let appsAnimation = Animation.spring(response: 0.35, dampingFraction: 0.85)
        /// How far a drag, or a throw, toward the dock's edge has to go to
        /// tuck it.
        static let tuckDragDistance: CGFloat = 30.0
        static let tuckThrowDistance: CGFloat = 120.0

        // MARK: - Margins & Padding
        static let adaptiveWidthVerticalMargin: CGFloat = 20.0
        static let dockVerticalMargin: CGFloat = 30.0
        static let dockContentSpacing: CGFloat = 8.0
        /// The space inside the dock's glass around its buttons and icons, and
        /// how much it grows for each point the dock is wider than the default.
        static let panelBasePadding: CGFloat = 4.0
        static let panelPaddingPerExtraWidth: CGFloat = 0.2

        // MARK: - Ratios & Factors
        static let iconToWidthRatio: CGFloat = 0.75
        static let maxHeightRatioOfAvailableArea: CGFloat = 0.85

        // MARK: - Animation & Interaction
        static var hideGestureThreshold: CGFloat {
            get {
                let ans = LCUtils.appGroupUserDefault.double(forKey: "LCDockWidth")
                if ans != 0 {
                    return ans / 5
                } else {
                    return 16
                }
            }
        }
        static let edgeSwipeThreshold: CGFloat = 30.0

        static let standardAnimationDuration: TimeInterval = 0.3
        static let longAnimationDuration: TimeInterval = 0.4
        static let shortAnimationDuration1: TimeInterval = 0.15
        static let shortAnimationDuration2: TimeInterval = 0.1

        static let standardSpringDamping: CGFloat = 0.8
        static let showHideSpringDamping: CGFloat = 0.7
        static let standardSpringVelocity: CGFloat = 0.3
        static let showHideSpringVelocity: CGFloat = 0.5

        static let initialScale: CGFloat = 0.8
        static let bringToFrontScale: CGFloat = 1.02
    }

    // Original dock width from user settings (without auto-adjustment)
    private var originalDockWidth: CGFloat {
        let storedValue = LCUtils.appGroupUserDefault.double(forKey: "LCDockWidth")
        return storedValue > 0 ? CGFloat(storedValue) : Constants.defaultDockWidth
    }

    // Calculate adaptive dock width (auto-adjust when exceeding safe area)
    public var dockWidth: CGFloat {
        guard !apps.isEmpty else { return originalDockWidth }

        let totalVerticalMargin = Constants.adaptiveWidthVerticalMargin * 2
        let availableHeight = self.safeAreaHeight - totalVerticalMargin

        let maxSafeHeight = availableHeight * Constants.maxHeightRatioOfAvailableArea

        let userWidth = originalDockWidth
        let iconSize = calculateIconSize(for: userWidth)
        let requiredHeight = expandedDockHeight(for: userWidth, iconSize: iconSize)

        if requiredHeight > maxSafeHeight && !apps.isEmpty {
            let baseHeight = expandedDockBaseHeight(for: userWidth)
            let availableForIcons = maxSafeHeight - baseHeight
            let maxAllowedIconSize = availableForIcons / CGFloat(apps.count)

            let targetIconSize = max(Constants.minAdaptiveIconSize, maxAllowedIconSize)

            let targetWidth = targetIconSize / Constants.iconToWidthRatio

            return max(Constants.minAdaptiveDockWidth, targetWidth)
        }

        return userWidth
    }

    // Calculate icon size based on dock width
    private func calculateIconSize(for width: CGFloat) -> CGFloat {
        let iconSize = width * Constants.iconToWidthRatio
        return max(Constants.minAdaptiveIconSize, min(Constants.maxIconSize, iconSize))
    }

    /// Where on its side the dock sits. Like Picture in Picture, it keeps to
    /// the corners and the middle of the sides.
    enum DockAnchor {
        case top, middle, bottom
    }

    /// Where the dock sits on its side. It stays there as it grows or shrinks
    /// with the apps open, and as the screen turns, and the panel grows and
    /// shrinks from that edge.
    @Published private(set) var dockAnchor: DockAnchor = .middle

    /// The length (height) and thickness (width) of the slim glass bar left
    /// on screen while the dock is tucked away, adjustable in Settings.
    public var dockEarLength: CGFloat {
        let stored = LCUtils.appGroupUserDefault.double(forKey: "LCDockEarLength")
        let value = stored > 0 ? CGFloat(stored) : Constants.defaultDockEarLength
        return min(max(value, 40), 240)
    }

    public var dockEarWidth: CGFloat {
        let stored = LCUtils.appGroupUserDefault.double(forKey: "LCDockEarWidth")
        let value = stored > 0 ? CGFloat(stored) : Constants.defaultDockEarWidth
        return min(max(value, 6), 32)
    }

    /// The width of the dock view's frame while tucked away: the visible bar,
    /// the gap to the screen edge, and its invisible touch padding.
    private var dockEarFrameWidth: CGFloat {
        dockEarWidth + Constants.earHitSlop + Constants.earEdgeGap
    }

    /// The space inside the dock's glass around its buttons and icons, for a
    /// dock this wide.
    func panelPadding(for width: CGFloat) -> CGFloat {
        max(Constants.panelBasePadding, Constants.panelBasePadding + (width - Constants.defaultDockWidth) * Constants.panelPaddingPerExtraWidth)
    }

    /// How many things the open dock stacks, each an icon tall: its apps,
    /// and the plus button under them that adds one.
    private var dockItemCount: Int {
        self.apps.count + 1
    }

    /// How tall the dock is without its icons, as it's drawn: the spacing
    /// between them, and room for an app's dot, inside its padding.
    private func expandedDockBaseHeight(for width: CGFloat) -> CGFloat {
        let totalSpacingHeight = CGFloat(max(dockItemCount - 1, 0)) * Constants.dockContentSpacing
        return panelPadding(for: width) * 2 + totalSpacingHeight + Constants.indicatorSpace
    }

    private func expandedDockHeight(for width: CGFloat, iconSize: CGFloat) -> CGFloat {
        expandedDockBaseHeight(for: width) + CGFloat(dockItemCount) * iconSize
    }

    // Calculate adaptive icon size
    public var adaptiveIconSize: CGFloat {
        return calculateIconSize(for: dockWidth)
    }

    public var keyWindow: UIWindow? {
        // The main window, never windows.first: while the switcher
        // is up the scene holds a second window above this one, and
        // which of them windows lists first is the system's choice.
        // Naming the main window outright is simply the correct
        // window; it was not, on its own, the card-open crash
        // (that survived this change on device).
        MainWindow.window
    }

    public var safeAreaInsets: UIEdgeInsets {
        if #available(iOS 11.0, *) {
            return keyWindow?.safeAreaInsets ?? .zero
        }
        return .zero
    }

    private var safeAreaHeight: CGFloat {
        (keyWindow?.bounds.height ?? 0) - safeAreaInsets.top - safeAreaInsets.bottom
    }

    override init() {
        super.init()
        lastDockDefaults = DockDefaultsSnapshot.current()
        ensureWindowHostingViewOnStage()
        setupDockView()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(userDefaultsDidChange),
            name: UserDefaults.didChangeNotification,
            object: LCUtils.appGroupUserDefault
        )
        // Host lifecycle for keep-awake, registered once: resigning
        // active hands the screen back to system auto-lock, becoming
        // active re-derives it from the windows still standing.
        if !Self.keepScreenAwakeLifecycleRegistered {
            Self.keepScreenAwakeLifecycleRegistered = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keepScreenAwakeHostLifecycleChanged(_:)),
                name: UIApplication.didBecomeActiveNotification,
                object: nil
            )
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(keepScreenAwakeHostLifecycleChanged(_:)),
                name: UIApplication.willResignActiveNotification,
                object: nil
            )
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        for app in apps {
            if let token = app.keepAwakeToken { notify_cancel(token) }
        }
        Self.keepScreenAwakeLifecycleRegistered = false
    }

    /// Stands the rotation probe as the root controller's
    /// child, once, re-homing it if the root changed under
    /// it. Called where the dock shows and where the host
    /// is re-asserted, so a turn always finds it standing
    /// before the dock is on the glass.
    private func installRotationProbeIfNeeded() {
        guard let root = keyWindow?.rootViewController else { return }
        if let probe = rotationProbe, probe.parent === root { return }
        if let probe = rotationProbe {
            probe.willMove(toParent: nil)
            probe.view.removeFromSuperview()
            probe.removeFromParent()
        }
        let probe = DockRotationProbeViewController()
        probe.manager = self
        root.addChild(probe)
        root.view.addSubview(probe.view)
        probe.didMove(toParent: root)
        rotationProbe = probe
    }

    /// The host turning, from the probe: the dock's landed
    /// frame is written in the coordinator's alongside
    /// block, interpolated with the rotation itself -- the
    /// spring this replaces started after a device
    /// notification, on its own clock, beside the turn.
    /// The size the root is turning to names the landed
    /// screen; the completion settles whole on the landed
    /// bounds and safe area, which can still lag the size
    /// inside the block.
    fileprivate func dockHostWillTransition(to size: CGSize,
                                            with coordinator: UIViewControllerTransitionCoordinator) {
        guard isVisible else { return }
        coordinator.animate(alongsideTransition: { _ in
            self.updateDockFrame(animated: false,
                                 screenBounds: CGRect(origin: .zero, size: size))
        }, completion: { _ in
            if self.isVisible {
                self.updateDockFrame(animated: false)
            }
        })
    }

    /// A defaults answer already queued for this turn: a
    /// burst of writes queues one snapshot read, not one
    /// per write.
    private var defaultsAnswerQueued = false

    @objc private func userDefaultsDidChange() {
        if defaultsAnswerQueued { return }
        defaultsAnswerQueued = true
        DispatchQueue.main.async {
            self.defaultsAnswerQueued = false
            // Only a change to a value the dock reads redraws it or
            // re-places its frame; the rest of the suite's writes pass
            // by. The snapshot is taken here, on the main queue, so a
            // burst of writes coalesces into the first one that matters.
            let snapshot = DockDefaultsSnapshot.current()
            guard snapshot != self.lastDockDefaults else {
                return
            }
            self.lastDockDefaults = snapshot
            self.settingsChanged.toggle()
            let quickBarEnabled = self.isQuickBarEnabled
            if self.appliedQuickBarEnabled != quickBarEnabled {
                self.appliedQuickBarEnabled = quickBarEnabled
                if !quickBarEnabled {
                    // Down at once, edge swipes with it (hideDock's
                    // completion); the windows stay registered.
                    self.hideDock()
                    self.removeEdgeGestureRecognizers()
                } else if !self.apps.isEmpty {
                    self.showDock()
                }
            }
            if self.isVisible {
                self.updateDockFrame()
            }
        }
    }

    private func setupDockView() {
        DispatchQueue.main.async {
            let dockView = AnyView(DarkAppIconsEnvironment {
                MultitaskDockSwiftView()
                    .environmentObject(self)
            })

            self.hostingController = UIHostingController(rootView: dockView)
            self.hostingController?.view.autoresizingMask = [.flexibleTopMargin, .flexibleLeftMargin, .flexibleRightMargin, .flexibleBottomMargin]
            self.hostingController?.view.backgroundColor = .clear
        }
    }

    private func updateDockFrame(animated: Bool = true, screenBounds: CGRect? = nil,
                                 duration: TimeInterval = Constants.standardAnimationDuration,
                                 damping: CGFloat = Constants.standardSpringDamping) {
        installRotationProbeIfNeeded()
        guard let hostingController = hostingController,
              let screenBounds = screenBounds ?? keyWindow?.bounds else { return }

        let currentDockWidth = self.isDockHidden ? self.dockEarFrameWidth : self.dockWidth

        let dockHeight = calculateTargetDockHeight(forWidth: self.dockWidth)

        let currentFrame = hostingController.view.frame
        let isOnRightSide = (currentFrame.midX > screenBounds.width / 2) || (currentFrame.isEmpty)
        let targetX = calculateTargetX(isDockHidden: self.isDockHidden,
                                    isOnRightSide: isOnRightSide,
                                    dockWidth: currentDockWidth,
                                    screenWidth: screenBounds.width)

        let targetY = targetY(for: dockAnchor, dockHeight: dockHeight, screenHeight: screenBounds.height)

        let newFrame = CGRect(x: targetX, y: targetY, width: currentDockWidth, height: dockHeight)

        applyNewFrame(newFrame, for: hostingController, animated: animated,
                      duration: duration, damping: damping)
    }

    // MARK: - Frame Calculation Helpers

    private func calculateTargetDockHeight(forWidth width: CGFloat) -> CGFloat {
        if isDockHidden {
            return dockEarLength
        }
        return expandedDockHeight(for: width, iconSize: calculateIconSize(for: width))
    }

    func calculateTargetX(isDockHidden: Bool, isOnRightSide: Bool, dockWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
        // `dockWidth` is the dock view's frame width for the current state:
        // the full dock when open, the slim ear plus its touch padding when
        // tucked away (flush to the screen edge).
        let safeInsets = self.safeAreaInsets
        var ans : CGFloat
        if isOnRightSide {
            ans = screenWidth - dockWidth
            if self.hostingController?.view.window?.windowScene?.interfaceOrientation == UIInterfaceOrientation.landscapeLeft {
                ans -= safeInsets.right
            }
        } else {
            ans = 0
            if self.hostingController?.view.window?.windowScene?.interfaceOrientation == UIInterfaceOrientation.landscapeRight {
                ans += safeInsets.left
            }
        }

        return ans;

    }

    /// The dock's top for its place on its side: at the top, in the middle or
    /// at the bottom of the safe area, a margin in.
    private func targetY(for anchor: DockAnchor, dockHeight: CGFloat, screenHeight: CGFloat) -> CGFloat {
        let minY = self.safeAreaInsets.top + Constants.dockVerticalMargin
        let maxY = max(minY, screenHeight - self.safeAreaInsets.bottom - dockHeight - Constants.dockVerticalMargin)
        switch anchor {
        case .top:
            return minY
        case .middle:
            return (minY + maxY) / 2
        case .bottom:
            return maxY
        }
    }

    /// Where the dock goes when it's let go, as Picture in Picture goes: to
    /// the side, and the corner or middle of it, nearest where the throw was
    /// headed. Returns its new origin, and keeps to that place from then on.
    func snapOrigin(forProjected projected: CGRect) -> CGPoint {
        guard let screen = keyWindow?.bounds else { return projected.origin }
        let width = dockWidth
        let height = calculateTargetDockHeight(forWidth: width)
        let top = self.safeAreaInsets.top
        let third = (screen.height - self.safeAreaInsets.bottom - top) / 3
        if projected.midY < top + third {
            dockAnchor = .top
        } else if projected.midY > top + third * 2 {
            dockAnchor = .bottom
        } else {
            dockAnchor = .middle
        }
        let x = calculateTargetX(isDockHidden: false, isOnRightSide: projected.midX > screen.width / 2, dockWidth: width, screenWidth: screen.width)
        return CGPoint(x: x, y: targetY(for: dockAnchor, dockHeight: height, screenHeight: screen.height))
    }

    /// Whether a drag tucks the dock into its side, on the left as on the
    /// right: one that's mostly sideways, toward the edge the dock is on,
    /// a little way or flung.
    func dragTucksDock(from frame: CGRect, translation: CGSize, predicted: CGSize) -> Bool {
        guard let screen = keyWindow?.bounds else { return false }
        let isOnRightSide = frame.midX > screen.width / 2
        let isSideways = abs(translation.width) > abs(translation.height) * 1.2
            || abs(predicted.width) > abs(predicted.height) * 1.2
        let toward = isOnRightSide ? translation.width : -translation.width
        let predictedToward = isOnRightSide ? predicted.width : -predicted.width
        return isSideways && (toward > Constants.tuckDragDistance || predictedToward > Constants.tuckThrowDistance)
    }

    /// Whether a drag on the tucked dock pulls it back onto the screen.
    func pullBringsDockOut(from frame: CGRect, translation: CGSize) -> Bool {
        guard let screen = keyWindow?.bounds else { return false }
        let inward = frame.midX > screen.width / 2 ? -translation.width : translation.width
        return inward > Constants.hideGestureThreshold
    }

    private func applyNewFrame(_ newFrame: CGRect, for hostingController: UIHostingController<AnyView>, animated: Bool,
                               duration: TimeInterval = Constants.standardAnimationDuration,
                               damping: CGFloat = Constants.standardSpringDamping) {
        // Already standing there (the model frame is the
        // target a running spring is flying to): asking
        // again restarted that spring or re-laid the glass.
        guard hostingController.view.frame != newFrame else { return }
        if animated {
            UIView.animate(
                withDuration: duration,
                delay: 0,
                usingSpringWithDamping: damping,
                initialSpringVelocity: Constants.standardSpringVelocity,
                options: .curveEaseOut
            ) {
                hostingController.view.frame = newFrame
            }
        } else {
            hostingController.view.frame = newFrame
        }
    }

    @objc public func addRunningApp(_ appName: String, appUUID: String, view: UIView?) {
        // Make sure the host is on stage above the desktop before anything
        // else, or the new window opens invisibly.
        ensureWindowHostingViewOnStage()
        if let view, view.superview === windowHostingView,
           windowHostingView.subviews.last !== view {
            windowHostingView.bringSubviewToFront(view)
        }
        let appInfo = AppInfoProvider.shared.findAppInfo(appName: appName, dataUUID: appUUID)
        addRunningAppWithInfo(appInfo, appUUID: appUUID, view: view)
    }

    @objc public func removeRunningApp(_ appUUID: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.removeRunningApp(appUUID) }
            return
        }
        // Removal is never gated on the dock mode: a record
        // that stood must leave whoever asks, or it leaks.
        unregisterKeepScreenAwakeObserver(appUUID: appUUID)
        // A record that never stood (a second exit report):
        // no SwiftUI transaction and no frame spring for an
        // unchanged dock. The empty-dock hide and the
        // status/keep-awake answers below still run.
        let stood = self.apps.contains { $0.appUUID == appUUID }
        if stood {
            withAnimation(Constants.appsAnimation) {
                self.apps.removeAll { $0.appUUID == appUUID }
            }
        }
        // Frame rides the icons' spring (0.35/0.85 =
        // appsAnimation) from this turn, not a completion jump.
        if stood && !self.apps.isEmpty && self.isVisible {
            self.updateDockFrame(animated: true, duration: 0.35, damping: 0.85)
        }
        if self.apps.isEmpty {
            self.hideDock()
        }
        keepScreenAwakeDirty = true
        updateStatusBarFix()
        updateKeepScreenAwake()
    }

    @objc public func showDock() {
        guard isDockEnabled(), isQuickBarEnabled else { return }
        guard !isVisible, let hostingController = hostingController else { return }

        guard let keyWindow = self.keyWindow else { return }

        DispatchQueue.main.async {
            self.isVisible = true
            self.installRotationProbeIfNeeded()

            let screenBounds = keyWindow.bounds
            let currentDockWidth = self.dockWidth
            let initialHeight = Constants.initialDockShowHeight

            // If not already in view hierarchy, add it
            if hostingController.view.superview == nil {
                keyWindow.addSubview(hostingController.view)
                hostingController.view.frame = CGRect(
                    x: screenBounds.width - currentDockWidth,
                    y: (screenBounds.height - initialHeight) / 2,
                    width: currentDockWidth,
                    height: initialHeight
                )
            }

            self.updateDockFrame(animated: false)

            self.setupEdgeGestureRecognizers()

            hostingController.view.alpha = 0
            let initialScale = Constants.initialScale
            hostingController.view.transform = CGAffineTransform(scaleX: initialScale, y: initialScale)

            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: Constants.showHideSpringDamping,
                initialSpringVelocity: Constants.showHideSpringVelocity,
                options: .curveEaseOut
            ) {
                hostingController.view.alpha = 1
                hostingController.view.transform = .identity
            }
        }
    }

    @objc public func hideDock() {
        guard isVisible, let hostingController = hostingController else { return }

        DispatchQueue.main.async {
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: Constants.showHideSpringDamping,
                initialSpringVelocity: Constants.showHideSpringVelocity,
                options: .curveEaseOut
            ) {
                hostingController.view.alpha = 0
                let finalScale = Constants.initialScale
                hostingController.view.transform = CGAffineTransform(scaleX: finalScale, y: finalScale)
                // Move off-screen to hide, but keep in view hierarchy
                guard let screenBounds = self.keyWindow?.bounds else { return }
                let targetX = self.calculateTargetX(isDockHidden: true, isOnRightSide: hostingController.view.frame.midX > screenBounds.width / 2, dockWidth: self.dockEarFrameWidth, screenWidth: screenBounds.width)
                let targetY = hostingController.view.frame.origin.y // Keep current Y
                hostingController.view.frame.origin = CGPoint(x: targetX, y: targetY)
            } completion: { _ in
                self.isVisible = false
                hostingController.view.transform = .identity
                self.removeEdgeGestureRecognizers()
                // Switched back on while this was still fading (the
                // show then found the bar still "visible" and stood
                // down): up it goes now. An empty bar stays down.
                if self.isQuickBarEnabled && !self.apps.isEmpty {
                    self.showDock()
                }
            }
        }
    }

    @objc public func updateFrameAfterAnimation(finalOffset: CGSize) {
        guard let hostingController = self.hostingController else { return }

        let newFrame = hostingController.view.frame.offsetBy(dx: finalOffset.width, dy: finalOffset.height)

        hostingController.view.frame = newFrame
    }

    // Find and bring corresponding multitask view to front. When the
    // caller knows which icon was tapped (dock icon, banner),
    // it passes that icon's frame in window coordinates and the window
    // grows out of it, iOS-style.
    func bringMultitaskViewToFront(uuid: String, from sourceRect: CGRect? = nil) -> Bool {
        guard let windowScene = MainWindow.window?.windowScene
                ?? (UIApplication.shared.connectedScenes.first as? UIWindowScene) else {
            // Said out loud: a grown card's handoff now fails on
            // this return alone, with no deadline retry behind
            // it, so the log must name why the open refused.
            LCNavLog("[LCNav] bring refused uuid=%@: no window scene", uuid)
            return false
        }

        // The registry is the lookup, whole: the old loop
        // over the scene's windows re-asked it per window
        // (it never read the window), so a refusal scanned
        // the list once per window standing.
        guard let window = windowScene.windows.first,
              let targetView = findMultitaskView(in: window, withUUID: uuid)
        else {
            LCNavLog("[LCNav] bring refused uuid=%@: no window in the dock list", uuid)
            return false
        }
                // The window may already be frontmost inside its host while
                // the host itself has been buried under the desktop by a
                // re-render; bring the host back above the desktop too.
                let decorated = targetView.lc_windowController() as? DecoratedAppSceneViewController
                if decorated == nil {
                    // A view in the list with no window controller
                    // is not a window that can be brought anywhere:
                    // animating it plain reported success to every
                    // caller (a card handoff waited on a settled
                    // signal no one owned), where false is the
                    // honest answer -- a fresh launch for an icon
                    // tap, cards restored for a grown card.
                    LCNavLog("[LCNav] bring refused uuid=%@: view with no window controller", uuid)
                    return false
                }
                if let decorated, decorated.lc_isDead {
                    // A window whose termination was asked for, or whose
                    // process is gone and whose exit report was lost:
                    // bringing it back is how a red-dot close left an app
                    // that would not open again — this returned true for a
                    // corpse, so no fresh launch ever ran. Out of the list
                    // and off the stage (which also clears the scene's
                    // delegate, so a late exit report cannot remove the
                    // fresh window's entry by the same uuid), then false:
                    // the caller launches it new.
                    LCNavLog("[LCNav] bring refused uuid=%@: window dead", uuid)
                    unregisterKeepScreenAwakeObserver(appUUID: uuid)
                    apps.removeAll { $0.appUUID == uuid }
                    keepScreenAwakeDirty = true
                    // View and controller leave together; only
                    // the view was removed, leaving a dead
                    // window the root's child with no view.
                    decorated.willMove(toParent: nil)
                    targetView.removeFromSuperview()
                    decorated.removeFromParent()
                    // Its green dot, if it died still listed, goes now
                    // rather than at the next window change.
                    refreshWindowVisibility()
                    updateKeepScreenAwake()
                    return false
                }
                // Opening it, whichever surface asked — icon, dock,
                // card, banner: the new / updated dot before its
                // desktop name goes (HomeIconDots). After the dead
                // check, so a corpse clears nothing.
                Task { @MainActor in
                    HomeIconDotStore.shared.clearMark(forContainer: uuid)
                }
                // And the last app opened, for the switcher's order
                // (HomeAppSwitcher): an existing window brought
                // forward updates no launch date, so this funnel is
                // the one place that knows it was opened again.
                HomeAppSwitcher.noteGuestOpened(uuid: uuid)
                // The launch-form setting, re-read at the reopen:
                // a background window stands in the form the
                // setting names now, not the one it was created
                // in, decided before anything below reads
                // isMaximized to choose the entrance. The card
                // door asks earlier still (its growth decision
                // precedes this funnel); asking again here is
                // the same decision standing, logged as such.
                decorated?.lc_applyLaunchFormSettingForReopen(
                    from: sourceRect == nil ? "bring-card" : "bring-icon")
                ensureWindowHostingViewOnStage()
                // The icon just tapped is where a small or split window
                // grows out of and, with the quick bar off, shrinks back
                // into — noted afresh on every tap, so a page scrolled
                // or an icon moved since launch is not aimed at. A
                // full-screen window is handed the same rect by its own
                // zoom path below, untouched.
                if let decorated, !decorated.isMaximized,
                   let sourceRect, !sourceRect.isEmpty, !sourceRect.isNull {
                    decorated.zoomIconRect = sourceRect
                }
                // After the dead check: a corpse must not consume the URL
                // scheme the fresh launch is about to need.
                passURLSchemeToView(targetView)
                // A PiP window is a hidden one; only then is PiPManager even
                // asked, and only if it already stands: creating it sets
                // up an audio session, which a mere PiP question must not do.
                // A window pouring back out of its icon is
                // neither hidden nor in PiP, whatever its
                // presentation alpha stands at mid-flight:
                // lc_genieRestoring is the state truth.
                let inPiP = decorated?.lc_genieRestoring != true
                    && (targetView.isHidden || targetView.alpha < 0.1)
                    && decorated.map { PiPManager.sharedIfCreated?.isPiP(withDecoratedVC: $0) } == true
                if #available(iOS 18.0, *),
                   let decoratedVC = decorated,
                   decoratedVC.isMaximized, !inPiP,
                   !UIAccessibility.isReduceMotionEnabled {
                    // Full screen: the system's zoom transition opens it out
                    // of the tapped icon (the same transition the Settings
                    // and app-source pages use) and closes it back into it,
                    // edge swipes included — which is why this takes the
                    // place of the dock flyer for a maximized window: a
                    // full-screen window shown plain, flyer or not, has no
                    // edge swipes home. Small and split windows keep nc's
                    // restoreFromDock below, untouched. No icon rect (a
                    // banner, a previous-app jump) still goes through the
                    // presentation, from the middle. Picture in picture
                    // keeps the old path below, which stops PiP first.
                    if targetView.isHidden || targetView.alpha < 0.1 {
                        // What the plain entrance does for a returning window:
                        // clipping back on, a promoted partner back in its half.
                        decoratedVC.prepareToReturnToStage()
                        targetView.layer.removeAllAnimations()
                        targetView.transform = .identity
                        targetView.alpha = 1
                    }
                    if UserDefaults.lcShared().bool(forKey: "LCMaxOneAppOnStage") {
                        MultitaskDockManager.shared.minimizeAllWindows(except: decoratedVC)
                    }
                    decoratedVC.lc_openFullScreenWithZoom(fromRect: sourceRect ?? .zero)
                    updateStatusBarFix()
                    return true
                }
                animateViewAppearance(targetView, from: sourceRect, in: window)
                updateStatusBarFix()
                return true
    }

    private func passURLSchemeToView(_ view: UIView) {
        if let launchUrl = UserDefaults.standard.string(forKey: "launchAppUrlScheme") {
            UserDefaults.standard.removeObject(forKey: "launchAppUrlScheme")
            if let decoratedVC = view.lc_windowController() as? DecoratedAppSceneViewController {
                decoratedVC.appSceneVC.openURLScheme(launchUrl)
            }
        }
    }

    private func animateViewAppearance(_ view: UIView, from sourceRect: CGRect?, in window: UIWindow) {
        let decoratedVC = view.lc_windowController() as? DecoratedAppSceneViewController
        // Already pouring back out of its icon: a second tap
        // leaves that trip to land. Reading alpha here took
        // the flight down whole -- removeAllAnimations and a
        // hidden write in the animation-removal frame, the
        // desktop flash -- and the bounce below would write
        // the transform beside the keyframes.
        if decoratedVC?.lc_genieRestoring == true { return }
        let isHidden = view.isHidden || view.alpha < 0.1
        let isMaximized = decoratedVC?.isMaximized ?? false

        // when a fullscreen multitask app is brought to front, optionally hide other windows
        if UserDefaults.lcShared().bool(forKey: "LCMaxOneAppOnStage") && isMaximized {
            MultitaskDockManager.shared.minimizeAllWindows(except: decoratedVC)
        }

        if isHidden {
            // Returning into a split half whose partner took the whole screen
            // when this window minimized: the partner goes back to its half
            // as this one grows in.
            decoratedVC?.prepareToReturnToStage()
            view.layer.removeAllAnimations()
            view.isHidden = true
            view.transform = .identity
            if let decoratedVC, let pipManager = PiPManager.shared,
               pipManager.isPiP(withDecoratedVC: decoratedVC) {
                bringViewToFront(view, in: window)
                pipManager.stopPiP()
                return
            }
            if let decoratedVC {
                // Back out of its icon in the dock, the way it went in
                // (nc's restoreFromDock). Its frame stays as it is, so the
                // app isn't resized on the way.
                bringViewToFront(view, in: window)
                decoratedVC.restoreFromDock()
                return
            }
            // No decorated window to animate: scale in from the centre.
            let origFrame = view.frame
            view.transform = CGAffineTransform(scaleX: 0.1, y: 0.1)
            view.isHidden = false
            let smaller = min(view.frame.size.width, view.frame.size.height)
            view.frame.size = CGSize(width: smaller, height: smaller)
            if let sourceRect, let superview = view.superview {
                let startRect = superview.convert(sourceRect, from: window)
                view.center = CGPoint(x: startRect.midX, y: startRect.midY)
            }
            bringViewToFront(view, in: window)
            UIView.animate(
                withDuration: Constants.standardAnimationDuration,
                delay: 0,
                usingSpringWithDamping: 1.0,
                initialSpringVelocity: 0,
                options: .curveEaseInOut,
                animations: {
                    view.alpha = 1.0
                    view.transform = .identity
                    view.frame = origFrame
                }
            )
        } else {
            bringViewToFront(view, in: window)
            // nc's bring-to-front bounce.
            UIView.animate(withDuration: Constants.shortAnimationDuration1, animations: {
                let scale = Constants.bringToFrontScale
                view.transform = CGAffineTransform(scaleX: scale, y: scale)
            }) { _ in
                UIView.animate(withDuration: Constants.shortAnimationDuration2) {
                    view.transform = .identity
                } completion: { finished in
                    // Already standing and bounced to the front:
                    // no zoom finish follows a plain bring, so
                    // this landing is the settled signal a grown
                    // card waits on (its window flipped out of
                    // maximized between the tap and the bring).
                    // Interrupted, the superseding path reports.
                    guard finished else { return }
                    decoratedVC?.lc_reportOpenStandingOrFailed("plain bring bounce landed")
                }
            }
        }
    }

    private func bringViewToFront(_ view: UIView, in window: UIWindow) {
        if let superview = view.superview, superview.subviews.last !== view {
            superview.bringSubviewToFront(view)
        }
        if let windowSuperview = window.superview,
           windowSuperview.subviews.last !== window {
            windowSuperview.bringSubviewToFront(window)
        }
    }

    // Recursively find multitask view
    private func findMultitaskView(in view: UIView, withUUID uuid: String) -> UIView? {
        apps.first { $0.appUUID == uuid }?.view
    }

    @objc public func addRunningAppWithInfo(_ appInfo: LCAppInfo?, appUUID: String, view: UIView?) {
        guard isDockEnabled() else { return }
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.addRunningAppWithInfo(appInfo, appUUID: appUUID, view: view)
            }
            return
        }
        if let record = guestRecord(uuid: appUUID) {
            // Already registered: re-attach a view/controller
            // a view-less first add could not give it, retry
            // a failed observer, and re-ask keep-awake.
            if record.view == nil { record.view = view }
            if record.decorated == nil {
                record.decorated = view?.lc_windowController()
                    as? DecoratedAppSceneViewController
            }
            ensureKeepScreenAwakeObserver(appUUID: appUUID)
            keepScreenAwakeDirty = true
            updateKeepScreenAwake()
            return
        }
        if let appInfo {
            AppInfoProvider.shared.seedCache(appInfo, dataUUID: appUUID)
        }
        let appName = appInfo?.displayName() ?? "Unknown App"
        let appModel = DockAppModel(appName: appName, appUUID: appUUID, appInfo: appInfo, view: view)
        // Synchronous entry: the registry is the live list,
        // so a reader in the same breath (cap count, cards)
        // already sees the new window; the icon animation
        // still rides withAnimation.
        withAnimation(Constants.appsAnimation) {
            self.apps.append(appModel)
        }
        ensureKeepScreenAwakeObserver(appUUID: appUUID)
        // A window newly standing was just opened: the newest
        // card in the switcher (HomeAppSwitcher), stamped
        // after entry so the cap count includes it.
        HomeAppSwitcher.noteGuestOpened(uuid: appUUID)
        if self.apps.count == 1 {
            self.showDock()
        } else if self.isVisible {
            // Frame grows on the icons' spring, as on removal.
            self.updateDockFrame(animated: true, duration: 0.35, damping: 0.85)
        }
        keepScreenAwakeDirty = true
        self.updateStatusBarFix()
        self.updateKeepScreenAwake()
    }

    @objc public func minimizeAllWindows(except: DecoratedAppSceneViewController? = nil) {
        DispatchQueue.main.async {
            self.apps.forEach { app in
                if let vc = app.view?.lc_windowController() as? DecoratedAppSceneViewController,
                   vc != except {
                    app.view?.layer.removeAllAnimations()
                    vc.minimizeWindow()
                }
            }
            self.keepScreenAwakeDirty = true
            self.updateKeepScreenAwake()
        }
    }

    /// The visible glass bar rect inside the tucked dock's frame (which also
    /// carries invisible padding on its screen-facing side).
    private func dockEarBarRect(in frame: CGRect, containerBounds: CGRect) -> CGRect {
        guard !frame.isEmpty else { return .null }
        let isRight = frame.midX > containerBounds.midX
        let barWidth = dockEarWidth
        let gap = Constants.earEdgeGap
        return CGRect(x: isRight ? frame.maxX - gap - barWidth : frame.minX + gap,
                      y: frame.minY,
                      width: barWidth,
                      height: frame.height)
    }

    /// Where an app's icon sits in the dock, in `view`'s coordinates, for a
    /// window going into it or coming back out of it. While the dock is
    /// tucked away, the tab it's tucked into. Null when the dock isn't showing.
    @objc public func iconFrame(forAppUUID appUUID: String, in view: UIView) -> CGRect {
        guard isVisible,
              let hostingView = hostingController?.view,
              let container = hostingView.superview,
              let index = apps.firstIndex(where: { $0.appUUID == appUUID }) else {
            return .null
        }
        let frame = hostingView.frame
        let rect: CGRect
        if isDockHidden {
            let bar = dockEarBarRect(in: frame, containerBounds: container.bounds)
            guard !bar.isNull, !bar.isEmpty else { return .null }
            rect = CGRect(x: bar.midX - 12, y: bar.midY - 12, width: 24, height: 24)
        } else {
            // The panel fills the frame's height, with its icons centered
            // across it, one under another.
            let iconSize = adaptiveIconSize
            let y = frame.minY + panelPadding(for: dockWidth) + CGFloat(index) * (iconSize + Constants.dockContentSpacing)
            rect = CGRect(x: frame.midX - iconSize / 2, y: y, width: iconSize, height: iconSize)
        }
        return container.convert(rect, to: view)
    }

    /// Reads again which apps' windows are out of sight, as one is minimized
    /// or comes back.
    /// The app's already-cached Home Screen icon, for a card
    /// with no still to show; nil when none is to hand.
    @objc public func cachedIconImage(forAppUUID appUUID: String, appName: String) -> UIImage? {
        AppInfoProvider.shared.cachedIcon(appName: appName, dataUUID: appUUID)
    }

    @objc public func refreshWindowVisibility() {
        // Coalesced to one queued scan: it reads the
        // windows as they stand when it runs, so a second
        // ask in the same turn has nothing to add.
        guard !windowVisibilityRefreshQueued else { return }
        windowVisibilityRefreshQueued = true
        DispatchQueue.main.async {
            self.windowVisibilityRefreshQueued = false
            let hidden = Set(self.apps.compactMap { app -> String? in
                guard let view = app.view else { return nil }
                // Restoring counts as away until it lands,
                // read off the flag: its model alpha stands
                // at the landing value through the flight.
                let restoring = app.decorated?.lc_genieRestoring ?? false
                return view.isHidden || view.alpha < 0.1 || restoring
                    ? app.appUUID : nil
            })
            if hidden != self.hiddenAppUUIDs {
                self.hiddenAppUUIDs = hidden
                self.keepScreenAwakeDirty = true
            }
            // The green dot before a desktop name (HomeIconDots),
            // read on this same refresh — which already runs
            // whenever a window is added, minimized (hideInDock),
            // brought back or removed, and now also whenever one
            // changes mode (the isMaximized / snapSlot setters in
            // DecoratedAppSceneViewController ask for it, since
            // entering or leaving a split half otherwise refreshed
            // nothing) — so the dots follow the windows with no
            // polling of their own. Open in a small window, and
            // only that, whatever its visibility: showing beside
            // the desktop, minimized, still pouring out of its icon,
            // in picture in picture — the dot stands
            // from the open until the close. Not maximized (a
            // full-screen app, on stage, home behind its icon or in
            // the cards, gets none), in no split half, and alive.
            // The mode is settled in the window's init before it is
            // added here, so a small window's dot is already right
            // on the refresh its arrival runs, and closing takes
            // the window out of `apps` before this runs, so the dot
            // goes with it.
            let smallOpen = Set(self.apps.compactMap { app -> String? in
                guard app.view != nil,
                      let decorated = app.decorated,
                      !decorated.isMaximized, decorated.snapSlot == 0,
                      !decorated.lc_isDead else { return nil }
                return app.appUUID
            })
            MainActor.assumeIsolated {
                HomeIconDotStore.shared.noteSmallWindowsOpen(smallOpen)
            }
            self.updateKeepScreenAwake()
        }
    }

    /// A collapse change already queued for this turn.
    /// The edge swipe asks on every changed event past its
    /// threshold and a scrim tap can ask twice in a turn;
    /// each ask used to queue its own async block, and
    /// every block re-assigned the published state (a
    /// whole dock body redraw, glass included), re-sprang
    /// the frame and rebuilt the edge recognizer.
    private var collapseChangeQueued = false

    @objc public func showDockFromHidden() {
        queueCollapseChange(hidden: false)
    }

    @objc public func hideDockToSide() {
        queueCollapseChange(hidden: true)
    }

    private func queueCollapseChange(hidden: Bool) {
        if collapseChangeQueued { return }
        collapseChangeQueued = true
        DispatchQueue.main.async {
            self.collapseChangeQueued = false
            if self.isDockHidden != hidden {
                self.isDockHidden = hidden
            }
            self.updateDockFrame()
            self.setupEdgeGestureRecognizers()
        }
    }

    /// Kept for the window scrim's tap path: hide the dock to its side, or
    /// bring it back out when it is tucked away.
    @objc public func toggleDockCollapse() {
        guard isQuickBarEnabled else { return }
        DispatchQueue.main.async {
            if self.isDockHidden {
                self.showDockFromHidden()
            } else {
                self.hideDockToSide()
            }
        }
    }

    // Add edge gesture recognition areas when dock is hidden
    private func setupEdgeGestureRecognizers() {
        guard let keyWindow = self.keyWindow else { return }

        // The legacy left recognizer never stands.
        if let leftEdgeGesture {
            leftEdgeGesture.view?.removeGestureRecognizer(leftEdgeGesture)
            self.leftEdgeGesture = nil
        }
        // The standing right recognizer, on the standing
        // window, under the standing conditions, is kept:
        // this setup re-runs behind every collapse, cover
        // and screen change, and tearing the recognizer
        // down to rebuild its twin could cut an edge pan
        // already in the hand.
        let wanted = isDockHidden && isVisible && !isZoomPresented
            && presentedScreenCount == 0 && isQuickBarEnabled
        if wanted, let rightEdgeGesture, rightEdgeGesture.view === keyWindow {
            return
        }
        if let rightEdgeGesture {
            rightEdgeGesture.view?.removeGestureRecognizer(rightEdgeGesture)
            self.rightEdgeGesture = nil
        }

        // Never under a guest's zoom presentation or a built-in
        // screen: these are window-level screen-edge pans, and the
        // edges in an app are spoken for — the close driver on its
        // sensor strips or the screen's own, a pause on either
        // edge opening the cards, the guest's own pop on the left
        // at level 2+. Both counts re-run this when the last cover
        // comes down. In an app the switcher has both edges and
        // this pan is not installed at all; on the desktop it is,
        // and the switcher's pans there are required to fail by
        // nobody — this one waits on them, the ear aside.
        if wanted {
            // No left-edge swipe any more: the left edge is the app
            // switcher's, in an app and on the desktop alike
            // (HomeAppSwitcherDesktopEdge, a window-level pan on
            // this same window), and two screen-edge pans on one
            // edge would answer one hand twice — the bar out at 30
            // points, the cards up at the pause. The bar keeps its
            // ear, tapped or pulled, and the right edge below.
            // `leftEdgeGesture` stays declared and removed above,
            // so a recognizer an earlier build of this process
            // installed can never outlive the next setup.
            let rightEdgeGesture = UIScreenEdgePanGestureRecognizer(target: self, action: #selector(handleEdgeSwipe(_:)))
            rightEdgeGesture.edges = .right
            keyWindow.addGestureRecognizer(rightEdgeGesture)
            self.rightEdgeGesture = rightEdgeGesture
        }
    }

    private func removeEdgeGestureRecognizers() {
        if let leftEdgeGesture {
            leftEdgeGesture.view?.removeGestureRecognizer(leftEdgeGesture)
            self.leftEdgeGesture = nil
        }
        if let rightEdgeGesture {
            rightEdgeGesture.view?.removeGestureRecognizer(rightEdgeGesture)
            self.rightEdgeGesture = nil
        }
    }

    @objc private func handleEdgeSwipe(_ gesture: UIScreenEdgePanGestureRecognizer) {
        guard isDockHidden, gesture.state == .began || gesture.state == .changed else {
            return
        }

        let translation = gesture.translation(in: gesture.view)
        let swipeDistance = abs(translation.x)

        if swipeDistance > Constants.edgeSwipeThreshold {
            showDockFromHidden()
        }
    }

    // MARK: - Front app & status bar fix

    /// Every app view's place in its superview, read in one
    /// pass per superview. The front-app, fingerprint and
    /// occlusion reads each asked `firstIndex` per window --
    /// the host's whole subview list re-walked per window,
    /// per ask, several asks a round.
    private func appViewZOrders() -> [ObjectIdentifier: Int] {
        var orders: [ObjectIdentifier: Int] = [:]
        var walked = Set<ObjectIdentifier>()
        for app in apps {
            guard let superview = app.view?.superview,
                  walked.insert(ObjectIdentifier(superview)).inserted
            else { continue }
            for (index, subview) in superview.subviews.enumerated() {
                orders[ObjectIdentifier(subview)] = index
            }
        }
        return orders
    }

    /// The app currently in front: among the dock's app windows, the
    /// visible one with the highest z-order in their shared host view.
    /// Nil when every window is minimized (i.e. the user is on the LC home
    /// screen, or all apps are in the background).
    private func frontAppIndex() -> Int? {
        let orders = appViewZOrders()
        var best: (index: Int, zOrder: Int)?
        for (index, app) in apps.enumerated() {
            guard let view = app.view, !view.isHidden, view.alpha >= 0.1,
                  let zOrder = orders[ObjectIdentifier(view)] else { continue }
            if best == nil || zOrder > best!.zOrder {
                best = (index, zOrder)
            }
        }
        return best?.index
    }

    /// Status bar fix (状态栏修复): while the front multitask app has
    /// the per-app fix enabled and its window is maximized, hide the
    /// host status bar so it cannot cover the app's top controls. A
    /// windowed window needs no fix: its own window bar sits above the
    /// app content, so the status bar never reaches the app's controls.
    /// Flip-only: the private override is applied solely when the
    /// desired state changes, and it is restored as soon as another app
    /// comes to front, everything minimizes to the LC home screen, or
    /// the window closes.
    @objc public func updateStatusBarFix() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.updateStatusBarFix() }
            return
        }
        refreshWindowVisibility()
        var hide = false
        var frontUUID: String? = nil
        if let index = frontAppIndex() {
            let app = apps[index]
            frontUUID = app.appUUID
            if let info = app.appInfo, info.statusBarFix,
               let vc = app.decorated {
                hide = vc.isMaximized
            }
        }
        if frontAppUUID != frontUUID {
            frontAppUUID = frontUUID
        }
        if hide != statusBarFixApplied,
           LCStatusBarManager.lc_setOverridingStatusBarHidden(hide) {
            statusBarFixApplied = hide
        }
        // This door is called at landing points (minimize,
        // restore, bring, zoom settle): visibility just
        // changed, so the next keep-awake ask recomputes.
        keepScreenAwakeDirty = true
        updateKeepScreenAwake()
    }

    /// Repeated asks in one round check the dirty flag
    /// only; the recompute below runs once per real change.

    // MARK: - Screen keep-awake

    /// The guest's published keep-awake request, by container:
    /// state 1 while the guest asks for the screen to stay awake.
    private static let guestKeepScreenAwakePrefix =
        "com.kdt.ncontainer.guestKeepScreenAwake."

    @objc private func keepScreenAwakeHostLifecycleChanged(
        _ notification: Notification
    ) {
        // willResignActive lands while applicationState still
        // reads active, so the notification itself says which
        // side of the line this is.
        keepScreenAwakeDirty = false
        updateKeepScreenAwake(
            hostActive: notification.name
                == UIApplication.didBecomeActiveNotification)
    }

    /// Registers the Darwin observer for one container, once.
    /// A failed registration leaves automatic mode reading no
    /// request (keepAwake mode is unaffected) and is retried by
    /// the next refresh/add/update that asks again.
    private func ensureKeepScreenAwakeObserver(appUUID: String) {
        // Token/request state is main-queue confined, as the
        // handler and every recompute already are.
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.ensureKeepScreenAwakeObserver(appUUID: appUUID)
            }
            return
        }
        // Standing token, standing request: the notify
        // handler records every change and recomputes
        // there, so re-reading the state on every ask --
        // every window, every recompute -- bought nothing.
        guard let record = guestRecord(uuid: appUUID),
              record.keepAwakeToken == nil else { return }
        var token: Int32 = Int32(NOTIFY_TOKEN_INVALID)
        let name = Self.guestKeepScreenAwakePrefix + appUUID
        let status = notify_register_dispatch(name, &token, .main) {
            [weak self] _ in
            guard let self,
                  self.guestRecord(uuid: appUUID)?.keepAwakeToken != nil else {
                return
            }
            self.readGuestKeepScreenAwakeRequest(appUUID: appUUID)
            self.updateKeepScreenAwake()
        }
        guard status == NOTIFY_STATUS_OK else {
            record.guestKeepAwakeRequest = false
            if keepScreenAwakeRegistrationFailures.insert(appUUID).inserted {
                LCNavLog("[LCNav] keep-awake: observer registration failed uuid=%@ status=%u, automatic reads no request",
                         appUUID, status)
            }
            return
        }
        record.keepAwakeToken = token
        keepScreenAwakeRegistrationFailures.remove(appUUID)
        readGuestKeepScreenAwakeRequest(appUUID: appUUID)
    }

    private func readGuestKeepScreenAwakeRequest(appUUID: String) {
        guard let record = guestRecord(uuid: appUUID) else { return }
        guard let token = record.keepAwakeToken else {
            record.guestKeepAwakeRequest = false
            return
        }
        var state: UInt64 = 0
        let asks = notify_get_state(token, &state) == NOTIFY_STATUS_OK
            && state == 1
        if asks != record.guestKeepAwakeRequest {
            record.guestKeepAwakeRequest = asks
            keepScreenAwakeDirty = true
        }
    }

    private func unregisterKeepScreenAwakeObserver(appUUID: String) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.unregisterKeepScreenAwakeObserver(appUUID: appUUID)
            }
            return
        }
        if let record = guestRecord(uuid: appUUID),
           let token = record.keepAwakeToken {
            notify_cancel(token)
            record.keepAwakeToken = nil
            record.guestKeepAwakeRequest = false
        }
        keepScreenAwakeRegistrationFailures.remove(appUUID)
    }

    /// One window's keep-awake facts, read once per recompute:
    /// its controller, whether its own view is on the glass,
    /// and whether it is in Picture in Picture. The PiP word is
    /// split out from plain visibility because the occlusion
    /// and cards gates treat it differently -- a PiP picture
    /// plays in the system's window, over covers and cards
    /// alike -- and because the manager is asked at most once
    /// per window per recompute, only if it already stands:
    /// creating it sets up an audio session, which a mere
    /// visibility question must not do.
    private struct KeepScreenAwakeWindow {
        let app: DockAppModel
        let decorated: DecoratedAppSceneViewController?
        let viewVisible: Bool
        let inPiP: Bool
        /// Place in its superview, read once for the whole
        /// recompute (`appViewZOrders`); -1 with no superview.
        let zOrder: Int

        var visible: Bool { viewVisible || inPiP }
    }

    private func keepScreenAwakeWindow(
        for app: DockAppModel, zOrders: [ObjectIdentifier: Int]
    ) -> KeepScreenAwakeWindow {
        guard let view = app.view else {
            return KeepScreenAwakeWindow(
                app: app, decorated: nil,
                viewVisible: false, inPiP: false, zOrder: -1)
        }
        let zOrder = zOrders[ObjectIdentifier(view)] ?? -1
        let decorated = app.decorated
        if let decorated, decorated.lc_isDead {
            return KeepScreenAwakeWindow(
                app: app, decorated: decorated,
                viewVisible: false, inPiP: false, zOrder: zOrder)
        }
        let viewVisible = !view.isHidden && view.alpha >= 0.1
            && view.window != nil
        let inPiP = decorated.map {
            PiPManager.sharedIfCreated?.isPiP(withDecoratedVC: $0)
        } == true
        return KeepScreenAwakeWindow(
            app: app, decorated: decorated,
            viewVisible: viewVisible, inPiP: inPiP, zOrder: zOrder)
    }

    /// Whether another window stands over this one in the same
    /// superview. Sibling order is the whole of it: a small
    /// window floating over a maximized one shares its
    /// superview at a higher index and is not covered by it,
    /// while the same small window under that maximized one
    /// is. Windows in different superviews are not ordered
    /// here -- the one such cover, the zoom presentation, is
    /// named outright in the occlusion gate below.
    private func isKeepScreenAwakeAbove(
        _ covering: KeepScreenAwakeWindow,
        _ covered: KeepScreenAwakeWindow
    ) -> Bool {
        guard let coveringView = covering.app.view,
              let coveredView = covered.app.view,
              let superview = coveringView.superview,
              coveredView.superview === superview,
              covering.zOrder >= 0, covered.zOrder >= 0
        else { return false }
        return covering.zOrder > covered.zOrder
    }

    /// Whether this window is covered, so its ask must not hold
    /// the screen: a built-in cover standing (Settings, Sources,
    /// an app's settings) covers every guest under it; another
    /// maximized window standing visible covers the small,
    /// split or maximized window under it in sibling order; and
    /// a zoom presentation's cover covers the host windows
    /// under it, while the zoom-presented window itself is the
    /// cover's own and is never covered by a host window. PiP
    /// is covered by none of these: its picture stands in the
    /// system's window, over all of them.
    private func isKeepScreenAwakeOccluded(
        _ candidate: KeepScreenAwakeWindow,
        among windows: [KeepScreenAwakeWindow]
    ) -> Bool {
        if candidate.inPiP { return false }
        if presentedScreenCount > 0 { return true }
        if candidate.decorated?.isZoomPresented == true {
            return false
        }
        return windows.contains { other in
            guard other.app !== candidate.app,
                  other.decorated?.isMaximized == true
            else { return false }
            // The zoom cover itself is the occluder, standing
            // over the host whether or not the adopted window's
            // own view is showing inside it yet (entrance) or
            // still (dismissal); a PiP window has no cover over
            // the stage, whatever its snapshot controller last
            // said. A plain maximized window occludes only
            // where its view actually stands over the candidate
            // -- PiP or not, a view on the glass covers what is
            // under it, and a hidden PiP shell covers nothing.
            if other.decorated?.isZoomPresented == true {
                return !other.inPiP
            }
            return other.viewVisible
                && isKeepScreenAwakeAbove(other, candidate)
        }
    }

    /// Re-derives the host idle timer from every registered
    /// window: any foreground-visible, uncovered window whose
    /// mode is keepAwake, or automatic with the guest asking,
    /// holds the screen awake; allowSleep never contributes,
    /// and neither does a window a built-in cover, a maximized
    /// window over it, or a zoom presentation's cover hides
    /// (a small window floating over a maximized one is not
    /// hidden by it). Cards standing (a peek is not cards
    /// standing -- the guest is still being watched under the
    /// finger) hold nothing of a non-PiP window's, and a host
    /// that is not active holds nothing at all; a PiP picture,
    /// standing in the system's window over covers and cards
    /// alike, contributes through both. Going home, minimizing,
    /// closing, entering the cards and leaving the app all hand
    /// the screen back to system auto-lock, and returning
    /// restores whatever the standing windows ask for. Called
    /// on add/remove, visibility refreshes, guest request
    /// changes, host lifecycle, switcher present/dismiss,
    /// built-in cover changes and per-app setting changes; no
    /// polling, no timer. The idle timer is written only when
    /// the answer changes.
    @objc public func updateKeepScreenAwake() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { self.updateKeepScreenAwake() }
            return
        }
        // Dirty-flag gate: change points mark, asks check.
        // A record with no observer token yet also asks, so
        // a failed registration keeps its retry.
        guard keepScreenAwakeDirty
                || apps.contains(where: { $0.keepAwakeToken == nil })
        else { return }
        keepScreenAwakeDirty = false
        updateKeepScreenAwake(hostActive: nil)
    }

    private func updateKeepScreenAwake(hostActive: Bool?) {
        if !Thread.isMainThread {
            DispatchQueue.main.async {
                self.updateKeepScreenAwake(hostActive: hostActive)
            }
            return
        }
        // Observers live on the records: ensured at entry,
        // cancelled at removal. A failed registration is
        // retried here, the one ask that already runs.
        for app in apps where app.keepAwakeToken == nil {
            ensureKeepScreenAwakeObserver(appUUID: app.appUUID)
        }

        let hostIsActive = hostActive
            ?? (UIApplication.shared.applicationState == .active)
        var contributors: [String] = []
        if hostIsActive {
            let zOrders = appViewZOrders()
            let windows = apps.map {
                keepScreenAwakeWindow(for: $0, zOrders: zOrders)
            }
            let cardsStanding = HomeAppSwitcher.cardsStanding
            for window in windows where window.visible {
                // The cards cover the stage, not the system's
                // PiP window: only a non-PiP window stands down
                // while they stand, and a covered window's ask
                // holds nothing either way.
                if cardsStanding, !window.inPiP { continue }
                if isKeepScreenAwakeOccluded(window, among: windows) {
                    continue
                }
                let app = window.app
                // Raw values, not case names: LCScreenAwakeMode
                // is an ObjC NS_ENUM (automatic 0, keepAwake 1,
                // allowSleep 2). The cached shared info first
                // (a mode just changed in App Settings stands
                // there), the record's own as fallback; no
                // scan, no disk, on this path.
                let info = AppInfoProvider.shared.cachedInfo(
                        dataUUID: app.appUUID)
                    ?? app.appInfo
                let mode = info?.screenAwakeMode.rawValue ?? 0
                let guestAsks = app.guestKeepAwakeRequest
                let contributes = mode == 1 || (mode == 0 && guestAsks)
                if contributes {
                    contributors.append(
                        "\(app.appUUID) mode=\(mode == 1 ? "keepAwake" : "automatic") guestRequest=\(guestAsks ? "yes" : "no")")
                }
            }
        }
        let target = !contributors.isEmpty
        guard UIApplication.shared.isIdleTimerDisabled != target else {
            return
        }
        UIApplication.shared.isIdleTimerDisabled = target
        LCNavLog("[LCNav] keep-awake: idleTimerDisabled=%@ contributors=%@",
                 target ? "yes" : "no",
                 contributors.isEmpty
                    ? "none" : contributors.joined(separator: ", "))
    }

    // MARK: - Multitask Mode Check
    private func isDockEnabled() -> Bool {
        let multitaskMode = MultitaskMode(rawValue: LCUtils.appGroupUserDefault.integer(forKey: "LCMultitaskMode")) ?? .virtualWindow
        return multitaskMode == .virtualWindow
    }
}

// MARK: - SwiftUI Dock View (Ncontainer side quick bar)
@available(iOS 16.0, *)
public struct MultitaskDockSwiftView: View {
    @EnvironmentObject var dockManager: MultitaskDockManager
    @State private var dragOffset = CGSize.zero
    @State private var isMoving: Bool = false
    /// Whether the icons wiggle with a minus badge that closes each app's
    /// window, after a long press on one of them.
    @State private var isWigglingApps = false

    /// The space inside the glass, the same the manager sizes the dock with.
    private var dynamicPadding: CGFloat {
        dockManager.panelPadding(for: dockManager.dockWidth)
    }

    /// The panel's corner radius: half a round icon plus the padding around
    /// it, so the panel is a pill whose ends run around the icons.
    private var panelCornerRadius: CGFloat {
        dockManager.adaptiveIconSize / 2 + dynamicPadding
    }

    /// Where the panel sits in the dock's frame: against the edge the dock
    /// keeps to, so it grows and shrinks from there as apps come and go.
    private var panelAlignment: Alignment {
        switch dockManager.dockAnchor {
        case .top:
            return .top
        case .middle:
            return .center
        case .bottom:
            return .bottom
        }
    }

    /// Whether the dock is on the screen's right edge, worked out as the
    /// manager does when it places the dock.
    private var isOnRightEdge: Bool {
        guard let frame = dockManager.hostingController?.view.frame, !frame.isEmpty,
              let screenWidth = dockManager.keyWindow?.bounds.width else {
            return true
        }
        return frame.midX > screenWidth / 2
    }

    /// The width of the slim glass bar left on screen while tucked away.
    private var earWidth: CGFloat {
        dockManager.dockEarWidth
    }

    /// The open dock: the apps, each with the dot the Mac's dock puts under
    /// an app whose window shows, and a plus under them that adds an app.
    private var panel: some View {
        VStack(spacing: MultitaskDockManager.Constants.dockContentSpacing) {
            ForEach(dockManager.apps) { app in
                AppIconView(app: app, isWiggling: $isWigglingApps)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
            DockAddAppButton(isWiggling: $isWigglingApps)
        }
        .padding(dynamicPadding)
        // Room under the last app for its dot.
        .padding(.bottom, MultitaskDockManager.Constants.indicatorSpace)
        // In wiggle mode a tap on the dock outside its icons ends it.
        .background {
            if isWigglingApps {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture {
                        isWigglingApps = false
                    }
                    .accessibilityHidden(true)
            }
        }
        // The whole panel takes drags.
        .contentShape(.rect(cornerRadius: panelCornerRadius))
    }

    /// The dock tucked into its side: a slim vertical glass bar along the
    /// screen edge, its length and thickness adjustable in Settings. The
    /// glass uses the system Liquid Glass effect where available. A tap or a
    /// pull toward the screen brings the dock back.
    @ViewBuilder
    private func tuckedEar(height: CGFloat) -> some View {
        let barHeight = max(1, height)
        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
            Color.clear
                .frame(width: earWidth, height: barHeight)
                .glassEffect(.regular, in: Capsule(style: .continuous))
                .contentShape(.rect)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Show Dock")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    dockManager.showDockFromHidden()
                }
        } else {
            Capsule(style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(.white.opacity(0.22), lineWidth: 0.5)
                }
                .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                .frame(width: earWidth, height: barHeight)
                .contentShape(.rect)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Show Dock")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction {
                    dockManager.showDockFromHidden()
                }
        }
    }

    public var body: some View {
        GeometryReader { g in
            if dockManager.isDockHidden {
                // The hosting frame is the bar plus invisible touch padding on
                // the screen side, so the visible bar sits flush with the edge.
                tuckedEar(height: g.size.height)
                    .padding(isOnRightEdge ? .trailing : .leading, MultitaskDockManager.Constants.earEdgeGap)
                    .frame(width: g.size.width, height: g.size.height, alignment: isOnRightEdge ? .trailing : .leading)
                    .environment(\.colorScheme, .dark)
                    .environment(\.layoutDirection, .leftToRight)
                    .scaleEffect(dockManager.isVisible ? 1.0 : 0.8)
                    .offset(dragOffset)
            } else {
                panel
                    .modifier { content in
                        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
                            content.glassEffect(.regular, in: .rect(cornerRadius: panelCornerRadius))
                        } else {
                            content.background {
                                RoundedRectangle(cornerRadius: panelCornerRadius)
                                    .fill(.ultraThinMaterial)
                                    .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
                                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
                            }
                        }
                    }
                    // The dock stays dark over any wallpaper or app. It sits on
                    // a physical edge of the screen, so it lays out left to
                    // right in every language.
                    .environment(\.colorScheme, .dark)
                    .environment(\.layoutDirection, .leftToRight)
                    .scaleEffect(dockManager.isVisible ? 1.0 : 0.8)
                    .offset(dragOffset)
                    .frame(width: g.size.width, height: g.size.height, alignment: panelAlignment)
            }
        }
        // Tucked away, a tap anywhere on what shows of the dock brings it back.
        .overlay {
            if dockManager.isDockHidden {
                Color.clear
                    .contentShape(.rect)
                    .onTapGesture {
                        dockManager.showDockFromHidden()
                    }
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
            .onChanged { value in
                if !self.isMoving { self.isMoving = true }
                if self.dragOffset != value.translation {
                    self.dragOffset = value.translation
                }
            }
            .onEnded { value in
                if !self.isMoving { self.isMoving = true }
                let frame = dockManager.hostingController?.view.frame ?? .zero
                let settle = Animation.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping)

                // Tucked away, a pull back onto the screen brings it out.
                // Anything else leaves it where it is.
                if dockManager.isDockHidden {
                    if dockManager.pullBringsDockOut(from: frame, translation: value.translation) {
                        dockManager.showDockFromHidden()
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    }
                    withAnimation(settle, completionCriteria: .removed) {
                        self.dragOffset = .zero
                    } completion: {
                        self.isMoving = false
                    }
                    return
                }

                // Pushed toward the edge it's on, it tucks into it, as Picture
                // in Picture does.
                if dockManager.dragTucksDock(from: frame, translation: value.translation, predicted: value.predictedEndTranslation) {
                    dockManager.hideDockToSide()
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    withAnimation(settle, completionCriteria: .removed) {
                        self.dragOffset = .zero
                    } completion: {
                        self.isMoving = false
                    }
                    return
                }

                // Otherwise it goes to the corner, or the middle of a side,
                // nearest where the throw was headed.
                let projected = frame.offsetBy(dx: value.predictedEndTranslation.width, dy: value.predictedEndTranslation.height)
                let origin = dockManager.snapOrigin(forProjected: projected)
                let newOffset = CGSize(width: origin.x - frame.origin.x, height: origin.y - frame.origin.y)
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(settle, completionCriteria: .removed) {
                    self.dragOffset = newOffset
                } completion: {
                    dockManager.updateFrameAfterAnimation(finalOffset: newOffset)
                    self.dragOffset = .zero
                    self.isMoving = false
                }
            }
        )
        // No SwiftUI animation on isDockHidden: panel/ear swap
        // in one step, the hosting frame's UIKit spring is the
        // one clock resizing the glass (was two, out of step).
        .animation(.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping), value: dockManager.dockWidth)
        .animation(.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping), value: dockManager.settingsChanged)
        .animation(.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping), value: dockManager.dockEarLength)
        .animation(.spring(response: MultitaskDockManager.Constants.longAnimationDuration, dampingFraction: MultitaskDockManager.Constants.standardSpringDamping), value: dockManager.dockEarWidth)
        .animation(HomeDesign.modeChange, value: isWigglingApps)
        .sensoryFeedback(.impact(weight: .medium), trigger: isWigglingApps) { _, isWiggling in
            isWiggling
        }
        // Wiggle mode ends when the dock tucks into the edge or has no apps
        // left.
        .onChange(of: dockManager.isDockHidden) { _, _ in
            isWigglingApps = false
        }
        .onChange(of: dockManager.apps.isEmpty) { _, isEmpty in
            if isEmpty {
                isWigglingApps = false
            }
        }
    }

    public init() {}
}

// MARK: - Add App Button
/// The plus under the dock's apps, which has the Home Screen offer the apps
/// to open with multitasking. A circle the size of the apps' icons, as their
/// placeholder is. Only a tap opens the apps on offer: a finger that moves is
/// dragging the dock. In wiggle mode a tap ends it.
@available(iOS 16.0, *)
struct DockAddAppButton: View {
    @Binding var isWiggling: Bool
    @EnvironmentObject var dockManager: MultitaskDockManager
    @State private var isPressed = false

    var body: some View {
        let iconSize = dockManager.adaptiveIconSize
        Image(systemName: "plus")
            .font(.system(size: iconSize * 0.4, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: iconSize, height: iconSize)
            .background(.white.opacity(isPressed ? 0.24 : 0.14), in: .circle)
            .scaleEffect(isPressed ? 0.92 : 1.0)
            .animation(.easeInOut(duration: 0.1), value: isPressed)
            .contentShape(.circle)
            .onPressGesture(
                onPress: {
                    if !isPressed { isPressed = true }
                },
                onCancel: {
                    if isPressed { isPressed = false }
                },
                onRelease: { _ in
                    if isPressed { isPressed = false }
                    if isWiggling {
                        isWiggling = false
                        return
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    offerApps()
                }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("nc.multitask.addApp".loc)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                offerApps()
            }
    }

    private func offerApps() {
        NotificationCenter.default.post(name: .multitaskDockAddApp, object: nil)
    }
}

// MARK: - App Icon View
@available(iOS 16.0, *)
struct AppIconView: View {
    let app: DockAppModel
    /// Whether the dock's icons wiggle, each with a minus badge that closes
    /// its app's window.
    @Binding var isWiggling: Bool
    @State private var isPressed = false
    @State private var appIcon: UIImage?
    @State private var isLoading = true
    /// The artwork variant the standing icon was loaded
    /// for: onAppear and an appearance change both ask,
    /// and the same variant standing asks for no reload.
    @State private var loadedIconVariant: Bool?
    /// Whether the finger whose long press started wiggle mode is still
    /// down, so lifting it isn't taken for a tap.
    @State private var isHoldingAfterLongPress = false
    @EnvironmentObject var dockManager: MultitaskDockManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The effective dark-artwork answer, as the desktop
    /// draws it -- not this dock's forced dark colour
    /// scheme, which would keep icons dark even when
    /// they are set to their light version.
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    private var iconSize: CGFloat {
        return dockManager.adaptiveIconSize
    }

    /// Whether the app's window is out of sight, minimized or in Picture in
    /// Picture.
    private var isWindowHidden: Bool {
        dockManager.hiddenAppUUIDs.contains(app.appUUID)
    }

    /// The size of the minus badge, smaller on a small dock.
    private var badgeSize: CGFloat {
        min(20, iconSize * 0.36)
    }

    /// A number that stays the same for this app, so its icon always
    /// wiggles its own way, as on the Home Screen.
    private var jiggleSeed: Int {
        app.appUUID.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xFFFF }
    }

    var body: some View {
        Group {
            if isLoading && appIcon == nil {
                LoadingIconView()
            } else if let icon = appIcon {
                Image(uiImage: icon)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.white.opacity(0.12)
            }
        }
        .frame(width: iconSize, height: iconSize)
        .clipShape(.circle)
        // Faded while the window is out of sight; the dot below marks one
        // that shows, as on the Mac's dock.
        .opacity(isWindowHidden ? 0.5 : 1)
        .overlay(alignment: .bottom) {
            Circle()
                .fill(.white.opacity(0.9))
                .frame(width: 4, height: 4)
                .offset(y: 7)
                .opacity(isWindowHidden ? 0 : 1)
                .accessibilityHidden(true)
        }
        .animation(.easeInOut(duration: 0.2), value: isWindowHidden)
        .brightness(isPressed ? -0.08 : 0)
        .shadow(color: .black.opacity(0.25), radius: 6, y: 3)
        .scaleEffect(isPressed ? 0.92 : 1.0)
        .animation(.easeInOut(duration: 0.1), value: isPressed)
        .animation(.easeInOut(duration: MultitaskDockManager.Constants.standardAnimationDuration), value: dockManager.settingsChanged)
        .onAppear {
            loadAppIcon()
        }
        .onChange(of: darkModeIcon) { _, _ in
            loadAppIcon()
        }
        .overlay {
            // UIKit touch tracking: the release hands the icon's own rect
            // (window coordinates) to the window opening animation, and a
            // finger that slides off the icon cancels the tap.
            DockIconTouchObserver(
                onBegan: {
                    isPressed = true
                },
                onMoved: { inside in
                    if isPressed != inside {
                        isPressed = inside
                    }
                },
                onEnded: { inside, iconRect, moved in
                    isPressed = false
                    if isHoldingAfterLongPress {
                        isHoldingAfterLongPress = false
                        return
                    }
                    if isWiggling {
                        isWiggling = false
                        return
                    }
                    guard inside, moved < 12 else { return }
                    let impactFeedback = UIImpactFeedbackGenerator(style: .medium)
                    impactFeedback.impactOccurred()
                    _ = dockManager.bringMultitaskViewToFront(uuid: app.appUUID, from: iconRect)
                },
                onCancelled: {
                    isPressed = false
                }
            )
        }
        .simultaneousGesture(
            LongPressGesture(minimumDuration: 0.5, maximumDistance: 5)
                .onEnded { _ in
                    startWiggling()
                }
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(app.appName)
        .accessibilityValue(isWindowHidden ? "Minimized" : "Open")
        .accessibilityAddTraits(.isButton)
        // The badge sits over the icon, outside its gestures, so a tap on it
        // only closes the window. It stays inside the icon's corner, since
        // the dock's window may cut off anything past the panel.
        .overlay(alignment: .topLeading) {
            if isWiggling {
                Button(action: closeAppWindow) {
                    Label("Close \(app.appName)", systemImage: "minus")
                        .labelStyle(.iconOnly)
                        .font(.system(size: badgeSize * 0.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: badgeSize, height: badgeSize)
                        .background(.black.opacity(0.3), in: .circle)
                        .background(.ultraThinMaterial, in: .circle)
                        // A little room around the badge takes the tap too.
                        .padding(4)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .offset(x: -4, y: -4)
                .transition(.scale.combined(with: .opacity))
            }
        }
        .homeJiggle(isActive: isWiggling && !reduceMotion, seed: jiggleSeed)
    }

    /// Starts wiggle mode from a long press on the icon, while the finger is
    /// still down.
    private func startWiggling() {
        isPressed = false
        isHoldingAfterLongPress = true
        isWiggling = true
    }

    /// Closes the app's window, as its red dot does, which also takes the
    /// app out of the dock. No tombstone stands afterwards.
    private func closeAppWindow() {
        guard let decorated = app.view?.lc_windowController() as? DecoratedAppSceneViewController else {
            return
        }
        decorated.closeWindow()
    }

    /// Shows the app's Home Screen icon: the app's own image, unmasked, so
    /// the dock rounds it as the Home Screen does, rather than the icon with
    /// IconServices' mask and rim. One not drawn yet is drawn off the main
    /// thread.
    private func loadAppIcon() {
        if appIcon != nil, loadedIconVariant == darkModeIcon {
            return
        }
        if let appInfo = app.appInfo {
            showIcon(of: appInfo)
            return
        }
        let appName = app.appName
        let appUUID = app.appUUID
        // Finding the app can read the disk, so it's done off the main thread.
        DispatchQueue.global(qos: .userInitiated).async {
            let found = AppInfoProvider.shared.findAppInfo(appName: appName, dataUUID: appUUID)
            DispatchQueue.main.async {
                if let found {
                    self.showIcon(of: found)
                } else if self.isLoading {
                    self.isLoading = false
                }
            }
        }
    }

    private func showIcon(of appInfo: LCAppInfo) {
        let isDark = darkModeIcon
        if let icon = appInfo.cachedHomeScreenIconIsDarkIcon(isDark) {
            if appIcon !== icon { appIcon = icon }
            loadedIconVariant = isDark
            if isLoading { isLoading = false }
            return
        }
        appInfo.drawHomeScreenIconIsDarkIcon(isDark) {
            guard self.darkModeIcon == isDark else { return }
            if let icon = appInfo.cachedHomeScreenIconIsDarkIcon(isDark) {
                if self.appIcon !== icon { self.appIcon = icon }
                self.loadedIconVariant = isDark
            }
            if self.isLoading { self.isLoading = false }
        }
    }
}

// MARK: - Press Gesture Helper
extension View {
    /// A press that lights up as the finger lands and acts as it lifts, but
    /// only for a tap. A finger that moves is dragging the dock, so the press
    /// lets go instead.
    func onPressGesture(onPress: @escaping () -> Void, onCancel: @escaping () -> Void, onRelease: @escaping (_ location: CGPoint) -> Void) -> some View {
        self.simultaneousGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if value.translation == CGSize.zero {
                        onPress()
                    } else if hypot(value.translation.width, value.translation.height) > MultitaskDockManager.Constants.tapSlop {
                        onCancel()
                    }
                }
                .onEnded { value in
                    if hypot(value.translation.width, value.translation.height) > MultitaskDockManager.Constants.tapSlop {
                        onCancel()
                    } else {
                        onRelease(value.startLocation)
                    }
                }
        )
    }
}

// MARK: - Dock Icon Touch Tracking
/// UIKit touch tracking for a dock icon, following the finger:
/// sliding off the icon cancels the press (and the release), exactly
/// like a home-screen icon. The previous implementation observed a
/// DragGesture and acted on the release wherever the finger ended
/// up, so sliding across icons still activated the first one
/// touched. This layer installs no gesture recognizers and does not
/// override hit testing, so the dock's own drag and the long-press
/// close keep working as before; it only observes (the same pattern
/// as the app grid icon host's press tracking).
private final class DockIconTouchView: UIView {
    var onBegan: (() -> Void)?
    var onMoved: ((Bool) -> Void)?
    var onEnded: ((Bool, CGRect, CGFloat) -> Void)?
    var onCancelled: (() -> Void)?
    private var startLocation: CGPoint = .zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            startLocation = touch.location(in: self)
        }
        onBegan?()
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            onMoved?(bounds.contains(touch.location(in: self)))
        }
        super.touchesMoved(touches, with: event)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let touch = touches.first {
            let location = touch.location(in: self)
            let inside = bounds.contains(location)
            // The switch animation grows out of the icon's own rect,
            // in window coordinates.
            let iconRect = convert(bounds, to: nil)
            let moved = hypot(location.x - startLocation.x, location.y - startLocation.y)
            onEnded?(inside, iconRect, moved)
        }
        super.touchesEnded(touches, with: event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        onCancelled?()
        super.touchesCancelled(touches, with: event)
    }
}

private struct DockIconTouchObserver: UIViewRepresentable {
    var onBegan: () -> Void
    var onMoved: (Bool) -> Void
    var onEnded: (Bool, CGRect, CGFloat) -> Void
    var onCancelled: () -> Void

    func makeUIView(context: Context) -> DockIconTouchView {
        let view = DockIconTouchView()
        wire(view)
        return view
    }

    func updateUIView(_ uiView: DockIconTouchView, context: Context) {
        wire(uiView)
    }

    private func wire(_ view: DockIconTouchView) {
        view.onBegan = onBegan
        view.onMoved = onMoved
        view.onEnded = onEnded
        view.onCancelled = onCancelled
    }
}

// MARK: - Loading Icon View
struct LoadingIconView: View {
    var body: some View {
        Circle()
            .fill(.white.opacity(0.12))
            .overlay {
                ProgressView()
                    .controlSize(.small)
                    .tint(.white)
            }
    }
}