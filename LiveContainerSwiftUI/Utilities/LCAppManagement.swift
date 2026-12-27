import Foundation

extension LCAppModel {
    /// `runApp` for add-ons in Objective-C, with the same meaning.
    @MainActor
    @objc
    func runFromObjectiveC(multitask: NSNumber?, containerFolderName: String?, bundleIdOverride: String?,
                           urlStr: String?, forceJIT: NSNumber?, completionHandler: @escaping (Error?) -> Void) {
        Task {
            do {
                try await runApp(multitask: multitask?.boolValue, containerFolderName: containerFolderName,
                                 bundleIdOverride: bundleIdOverride, urlStr: urlStr, forceJIT: forceJIT?.boolValue)
                completionHandler(nil)
            } catch {
                completionHandler(error)
            }
        }
    }
}

/// The app-list half of the add-on API, as official LiveContainer
/// exposes it. Add-ons look `LCUITweakHelper` up at runtime; nothing
/// here is linked into them.
@MainActor
extension LCUITweakHelper {
    @objc
    public static func apps() -> [LCAppModel] {
        DataManager.shared.model.apps
    }

    @objc
    public static func hiddenApps() -> [LCAppModel] {
        DataManager.shared.model.hiddenApps
    }

    @objc
    public static func arm32EmuApps() -> [LCAppModel] {
        DataManager.shared.model.arm32EmuApps
    }

    // Calling these three: the caller is fully responsible for
    // installing (signing) the app and setting its LCAppModel up.
    // They register or unregister it Ncontainer-wide so the rest of
    // the app handles it correctly.
    public static func addApp(_ app: LCAppModel) {
        if app.uiIsHidden {
            DataManager.shared.model.hiddenApps.append(app)
        } else {
            DataManager.shared.model.apps.append(app)
        }
        DataManager.shared.model.refreshAppIndexes()
    }

    public static func removeApp(_ app: LCAppModel) {
        DataManager.shared.model.apps.removeAll { $0 === app }
        DataManager.shared.model.hiddenApps.removeAll { $0 === app }
        DataManager.shared.model.refreshAppIndexes()
    }

    public static func updateVisibility(_ app: LCAppModel) {
        DataManager.shared.model.updateVisibility(of: app)
    }
}
