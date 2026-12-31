import UIKit
import SwiftUI

@objc class AppDelegate: UIResponder, UIApplicationDelegate {
        
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? ) -> Bool {
        application.shortcutItems = nil
        UserDefaults.standard.removeObject(forKey: "LCNeedToAcquireJIT")
        
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            // Fix launching app if user opens JIT waiting dialog and kills the app. Won't trigger normally.
            if DataManager.shared.model.isJITModalOpen && !UserDefaults.standard.bool(forKey: "LCKeepSelectedWhenQuit"){
                UserDefaults.standard.removeObject(forKey: "selected")
                UserDefaults.standard.removeObject(forKey: "selectedContainer")
            }
            // The downloads stop with this process, so their Live
            // Activities end with it too, instead of freezing on
            // the Dynamic Island at their last percentage. A
            // force-quit from the app switcher never sends this;
            // the launch sweep below is that case's cleanup.
            MainActor.assumeIsolated {
                NCDownloadLiveActivityCenter.shared.endAllActivities()
            }
        }

        // The notification centre's delegate stands from here,
        // before launching finishes, so a notification tap that
        // cold-launches Ncontainer is heard and an arrival while
        // it is in front banners (LCNotificationManager).
        MainActor.assumeIsolated {
            LCNotificationManager.shared.start()
        }

        // A download left running when Ncontainer was last closed
        // stopped with that process -- the jobs are memory-only
        // and nothing restores them -- but its Live Activity is
        // the system's and is still on the island, frozen. This
        // process owns no download yet, so every activity still
        // standing is that leftover and ends now.
        MainActor.assumeIsolated {
            NCDownloadLiveActivityCenter.shared.endOrphanedActivities()
        }
        
        // allow new scene pop up as a new fullscreen window
        if let original = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.requestSceneSessionActivation(_ :userActivity:options:errorHandler:))),
           let hook = class_getInstanceMethod(UIApplication.self, #selector(UIApplication.hook_requestSceneSessionActivation(_:userActivity:options:errorHandler:))) {
            method_exchangeImplementations(original, hook)
        }

        // remove symbol caches if user upgraded iOS
        if let lastIOSBuildVersion = LCUtils.appGroupUserDefault.string(forKey: "LCLastIOSBuildVersion"),
           let currentVersion = UIDevice.current.buildVersion,
           lastIOSBuildVersion == currentVersion {
            
        } else {
            LCUtils.appGroupUserDefault.removeObject(forKey: "symbolOffsetCache")
            LCUtils.appGroupUserDefault.setValue(UIDevice.current.buildVersion, forKey: "LCLastIOSBuildVersion")
        }

        // Keep Alive's guest module: first remove any unsigned copy an older
        // build left in the Tweaks folders (it stopped guests opening), then
        // redeploy a signed one only when signing material exists.
        CZFHostKeepAlive.launchMaintenance()
        // The host keeper itself: without install() its background/
        // foreground observers never exist, isBackgrounded never turns
        // true, and the silent audio never plays -- the container was
        // killed in the background with keep-alive switched on.
        CZFHostKeepAlive.shared.install()

        // The first frame's ground. The launch screen follows iOS (white in
        // Light, black in Dark), but a window's own background starts unset,
        // which composites black, and the Home Screen's root view is made
        // transparent over the wallpaper layer -- so until the wallpaper
        // image arrives the desktop stood on black in either appearance.
        // Painting each normal-level window once with the dynamic system
        // background makes that ground follow the scene's trait, which
        // SystemAppearance has already given Settings > Appearance's choice
        // (Automatic leaves it to iOS): white in Light, black in Dark, the
        // choice first. Only normal level: the app switcher's window sits
        // one level above and keeps its own ground. Once per window, so a
        // background anything sets later is never repainted over.
        NotificationCenter.default.addObserver(forName: UIScene.willConnectNotification, object: nil, queue: .main) { notification in
            MainActor.assumeIsolated {
                guard let scene = notification.object as? UIWindowScene else {
                    return
                }
                for window in scene.windows {
                    Self.paintLaunchBackground(of: window)
                }
            }
        }
        // SwiftUI makes its window after the scene connects, so the window
        // is usually not there yet above; becoming key is the first moment
        // it certainly exists, still before its first frame is shown.
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeKeyNotification, object: nil, queue: .main) { notification in
            MainActor.assumeIsolated {
                if let window = notification.object as? UIWindow {
                    Self.paintLaunchBackground(of: window)
                }
            }
        }

        return true
    }

    /// Windows whose ground has been painted, weakly, so each is painted
    /// once and a dead window takes its entry with it.
    private static let paintedWindows = NSHashTable<UIWindow>.weakObjects()

    /// Gives a normal-level window the dynamic system background as its
    /// ground, the first time it is seen. See didFinishLaunching.
    static func paintLaunchBackground(of window: UIWindow) {
        guard window.windowLevel == .normal, !paintedWindows.contains(window) else {
            return
        }
        paintedWindows.add(window)
        window.backgroundColor = .systemBackground
    }
    
    func application(_ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
    
}

class SceneDelegate: NSObject, UIWindowSceneDelegate, ObservableObject { // Make SceneDelegate conform ObservableObject
    var window: UIWindow?
    /// Which way the scene shows its interface, which an iPad's Home button
    /// follows: see HomeButtonEdge.
    @Published private(set) var interfaceOrientation = UIInterfaceOrientation.portrait
    private var geometryObservation: NSKeyValueObservation?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        self.window = (scene as? UIWindowScene)?.keyWindow
        // The launch ground, for any window already here (see AppDelegate).
        for window in (scene as? UIWindowScene)?.windows ?? [] {
            AppDelegate.paintLaunchBackground(of: window)
        }
        // Turning an iPad all the way round leaves the window's size as it
        // was, so its geometry tells which way it now shows.
        geometryObservation = (scene as? UIWindowScene)?.observe(\.effectiveGeometry, options: [.initial, .new]) { [weak self] scene, _ in
            let orientation = scene.effectiveGeometry.interfaceOrientation
            DispatchQueue.main.async {
                if self?.interfaceOrientation != orientation {
                    self?.interfaceOrientation = orientation
                }
            }
        }
    }

}


@objc extension UIApplication {
    
    func hook_requestSceneSessionActivation(
        _ sceneSession: UISceneSession?,
        userActivity: NSUserActivity?,
        options: UIScene.ActivationRequestOptions?,
        errorHandler: ((any Error) -> Void)? = nil
    ) {
        // Full screen when the window in front is. With several scenes no
        // window may be key, such as while a restored app window reopens the
        // main one at launch, and then the options go through as they are.
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        let frontScene = scenes.first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
            ?? scenes.first { $0.keyWindow != nil }
        var newOptions = options
        if let frontScene, let frontWindow = frontScene.keyWindow {
            let fullScreenOptions = options ?? UIScene.ActivationRequestOptions()
            if fullScreenOptions.responds(to: Selector(("_setRequestFullscreen:"))) {
                fullScreenOptions._setRequestFullscreen(frontWindow.bounds == frontScene.screen.bounds)
            }
            newOptions = fullScreenOptions
        }
        self.hook_requestSceneSessionActivation(sceneSession, userActivity: userActivity, options: newOptions, errorHandler: errorHandler)
    }
    
}
