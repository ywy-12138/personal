//
//  LiveContainerSwiftUIApp.swift
//  LiveContainer
//
//  Created by s s on 2025/5/16.
//
import SwiftUI

@main
struct LiveContainerSwiftUIApp : SwiftUI.App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @State private var coordinator: AppLaunchCoordinator
    @State private var router: HomeRouter
    @State private var home: HomeScreenModel
    @State private var wallpaper = WallpaperStore()
    @State private var systemAppearance = SystemAppearance()
    
    init() {
        let fm = FileManager()

        var tempApps: [LCAppModel] = []
        var tempArm32EmuApps: [LCAppModel] = []
        var tempHiddenApps: [LCAppModel] = []
        var tempURLSchemes: Set<String>? = DataManager.shared.model.multiLCStatus != 2 ? Set() : nil
        Self.moveGuestSettingsToAppGroup()
        // Before any view reads the zoom sliders' stored values, so
        // values saved under the old defaults are dropped even if
        // Settings > Appearance is never opened.
        HomeZoomAnimationSettings.migrateIfNeeded()

        do {
            // load apps
            try fm.createDirectory(at: LCPath.bundlePath, withIntermediateDirectories: true)
            // Delete what a replace that stopped halfway left behind.
            AppBundleSwap.recover(in: LCPath.bundlePath)
            let appDirs = try fm.contentsOfDirectory(atPath: LCPath.bundlePath.path)
            for appDir in appDirs {
                if !appDir.hasSuffix(".app") {
                    continue
                }
                let newApp = LCAppInfo(bundlePath: "\(LCPath.bundlePath.path)/\(appDir)")!
                newApp.relativeBundlePath = appDir
                newApp.isShared = false
                let model = LCAppModel(appInfo: newApp)
                if newApp.isHidden {
                    tempHiddenApps.append(model)
                } else {
                    tempApps.append(model)
                    tempURLSchemes?.formUnion(newApp.urlSchemes() as? [String] ?? [])
                }
                if newApp.is32bitEmulator {
                    tempArm32EmuApps.append(model)
                }
            }
            if LCPath.lcGroupDocPath != LCPath.docPath {
                try fm.createDirectory(at: LCPath.lcGroupBundlePath, withIntermediateDirectories: true)
                // Only the primary Ncontainer installs shared apps, so only it
                // cleans up after them: a secondary one starting while the
                // primary replaces a shared app would delete its new copy.
                if DataManager.shared.model.multiLCStatus != 2 {
                    AppBundleSwap.recover(in: LCPath.lcGroupBundlePath)
                }
                let appDirsShared = try fm.contentsOfDirectory(atPath: LCPath.lcGroupBundlePath.path)
                for appDir in appDirsShared {
                    if !appDir.hasSuffix(".app") {
                        continue
                    }
                    let newApp = LCAppInfo(bundlePath: "\(LCPath.lcGroupBundlePath.path)/\(appDir)")!
                    newApp.relativeBundlePath = appDir
                    newApp.isShared = true
                    let model = LCAppModel(appInfo: newApp)
                    if newApp.isHidden {
                        tempHiddenApps.append(model)
                    } else {
                        tempApps.append(model)
                        tempURLSchemes?.formUnion(newApp.urlSchemes() as? [String] ?? [])
                    }
                    if newApp.is32bitEmulator {
                        tempArm32EmuApps.append(model)
                    }
                }
            }
            // The document and tweak folders themselves are made here, as
            // before, so anything launched at once finds them; listing what
            // is in them waits until after the first frame (below), since
            // only an app's settings and the tweaks page read those names.
            try fm.createDirectory(at: LCPath.dataPath, withIntermediateDirectories: true)
            try fm.createDirectory(at: LCPath.tweakPath, withIntermediateDirectories: true)
            // The official global tweaks folder, so a module placed
            // there the official way loads for every app.
            try fm.createDirectory(at: LCPath.tweakPath.appendingPathComponent("global"), withIntermediateDirectories: true)
        } catch {
            NSLog("[LC] error:\(error)")
        }

        DataManager.shared.model.apps = tempApps
        DataManager.shared.model.arm32EmuApps = tempArm32EmuApps
        DataManager.shared.model.hiddenApps = tempHiddenApps
        Self.loadFolderNamesAfterLaunch()
        if let tempURLSchemes {
            // Written only when the set actually changed: the app-group
            // write wakes every reader of the shared defaults, and on an
            // ordinary launch the schemes are the ones already saved.
            let saved = Set(UserDefaults.lcShared().stringArray(forKey: "LCGuestURLSchemes") ?? [])
            if saved != tempURLSchemes {
                UserDefaults.lcShared().set(Array(tempURLSchemes), forKey: "LCGuestURLSchemes")
            }
        }

        // The brand tint in place of iOS's blue, in every window, before the
        // first one opens.
        AppAccent.tintWindows()

        // Made after the apps are loaded, so the coordinator becomes their
        // delegate and the Home Screen places them.
        let coordinator = AppLaunchCoordinator(sharedModel: DataManager.shared.model)
        _coordinator = State(initialValue: coordinator)
        _router = State(initialValue: HomeRouter(coordinator: coordinator))
        _home = State(initialValue: HomeScreenModel(coordinator: coordinator))
    }
    
    var body: some Scene {
        WindowGroup(id: "Main") {
            AppRootView()
                .handlesExternalEvents(preferring: ["*"], allowing: ["*"])
                .environmentObject(DataManager.shared.model)
                .environment(coordinator)
                .environment(router)
                .environment(home)
                .environment(wallpaper)
                .environment(systemAppearance)
        }
        // Ncontainer shows one main window. On iPad, File > New Window and
        // Command-N would open a second one only for it to close again.
        .commands {
            CommandGroup(replacing: .newItem) { }
        }
        
        if UIApplication.shared.supportsMultipleScenes, #available(iOS 16.1, *) {
            WindowGroup(id: "appView", for: String.self) { $id in
                if let id {
                    MultitaskAppWindow(id: id)
                }
            }

        }
    }
    

    /// Lists the document and tweak folders off the main actor, after
    /// launch, and puts the names in the shared model. Only an app's
    /// settings, the tweaks page and data management read them, none of
    /// which is the desktop's first frame; a name added meanwhile (a new
    /// container made in the first moments) is kept, not overwritten.
    private static func loadFolderNamesAfterLaunch() {
        Task.detached(priority: .utility) {
            let fm = FileManager()
            var dataFolderNames: [String] = []
            for dataDir in (try? fm.contentsOfDirectory(atPath: LCPath.dataPath.path)) ?? [] {
                if LCPath.dataPath.appendingPathComponent(dataDir).hasDirectoryPath {
                    dataFolderNames.append(dataDir)
                }
            }
            var tweakFolderNames: [String] = []
            for tweakDir in (try? fm.contentsOfDirectory(atPath: LCPath.tweakPath.path)) ?? [] {
                // "global" loads for every app and "UIAddOns" loads
                // into Ncontainer itself; neither is a folder an app
                // selects, so both stay out of the picker.
                if tweakDir == "global" || tweakDir == "global.disabled"
                    || tweakDir.caseInsensitiveCompare(LCAddOn.folderName) == .orderedSame
                    || tweakDir.caseInsensitiveCompare(LCAddOn.folderName + ".disabled") == .orderedSame {
                    continue
                }
                if LCPath.tweakPath.appendingPathComponent(tweakDir).hasDirectoryPath {
                    tweakFolderNames.append(tweakDir.hasSuffix(".disabled") ? String(tweakDir.dropLast(".disabled".count)) : tweakDir)
                }
            }
            await MainActor.run {
                let model = DataManager.shared.model
                model.appDataFolderNames = dataFolderNames + model.appDataFolderNames.filter { !dataFolderNames.contains($0) }
                model.tweakFolderNames = tweakFolderNames + model.tweakFolderNames.filter { !tweakFolderNames.contains($0) }
            }
        }
    }

    /// Moves the settings apps read as they run, saved in Ncontainer's own
    /// defaults before 1.0 (5), into the app group, where apps in multitasking
    /// windows, which run in the LiveProcess extension, can read them too.
    private static func moveGuestSettingsToAppGroup() {
        let group = LCUtils.appGroupUserDefault
        for key in ["LCSwitchAppWithoutAsking", "LCOpenWebPageWithoutAsking"] {
            guard let value = UserDefaults.standard.object(forKey: key) else {
                continue
            }
            if group.object(forKey: key) == nil {
                group.set(value, forKey: key)
            }
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
