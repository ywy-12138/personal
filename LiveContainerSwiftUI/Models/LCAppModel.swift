import Foundation
import Combine

/// What an app needs from the screens around it: JIT launches, the question
/// about stopping multitasking apps, and moving it when it is hidden or shown.
/// AppLaunchCoordinator is the delegate of every app.
@MainActor
protocol LCAppModelDelegate: AnyObject {
    /// Whether an install is running, which an app can't start during:
    /// Ncontainer would quit into it, cutting the install short, or sign it
    /// alongside the install.
    var isInstalling: Bool { get }
    func closeNavigationView()
    func changeAppVisibility(app : LCAppModel)
    func jitLaunch(appName: String, classicMode: UInt) async
    func jitLaunch(withScript script: String, appName: String, classicMode: UInt) async
    func jitLaunch(withPID pid: Int, withScript script: String?, appName: String) async
    func showRunWhenMultitaskAlert() async -> Bool?
}

/// Exposed to UI add-ons under its Objective-C name, as official
/// LiveContainer exposes it: add-ons look the class up at runtime
/// and read these properties, KVO included (`dynamic`). The
/// properties stay settable and the delegate stays Ncontainer's
/// own, unlike official's private(set) and add-on delegate: the
/// desktop's settings bind to them and its coordinator is the
/// delegate.
@objc(LCAppModel)
@objcMembers
public class LCAppModel: NSObject, ObservableObject {
    
    @Published dynamic var appInfo : LCAppInfo
    
    @Published dynamic var isAppRunning = false
    /// Goes up when the app's icons are cleared from the cache, so the views
    /// showing them draw them again.
    @Published dynamic var iconGeneration = 0
    @Published dynamic var isSigningInProgress = false
    @Published dynamic var signProgress = 0.0
    private var observer : NSKeyValueObservation?
    private var signingProgress: Progress?
    
    @Published dynamic var uiIsJITNeeded : Bool {
        didSet {
            appInfo.isJITNeeded = uiIsJITNeeded
        }
    }
    @Published dynamic var uiClassicMode : Bool {
        didSet {
            appInfo.classicMode = uiClassicMode
        }
    }
    @Published dynamic var uiHelperProcessesSupport: Bool {
        didSet {
            appInfo.helperProcessesSupport = uiHelperProcessesSupport
        }
    }
    @Published dynamic var uiStatusBarFix : Bool {
        didSet {
            appInfo.statusBarFix = uiStatusBarFix
            // If this app is frontmost in multitask right now, its host
            // status-bar override follows the new value immediately.
            if #available(iOS 16.0, *) {
                MultitaskDockManager.shared.updateStatusBarFix()
            }
        }
    }
    @Published dynamic var uiIsHidden : Bool
    @Published dynamic var uiIsLocked : Bool
    @Published dynamic var uiIsShared : Bool
    @Published dynamic var uiDefaultDataFolder : String?
    @Published dynamic var uiContainers : [LCContainer]
    @Published dynamic var uiSelectedContainer : LCContainer?
    @Published dynamic var uiIs32bit : Bool
    @Published dynamic var uiIs32bitEmulator : Bool
    @Published dynamic var uiTweakFolder : String? {
        didSet {
            appInfo.tweakFolder = uiTweakFolder
        }
    }
    @Published dynamic var uiDoSymlinkInbox : Bool {
        didSet {
            appInfo.doSymlinkInbox = uiDoSymlinkInbox
        }
    }
    @Published dynamic var uiUseLCBundleId : Bool {
        didSet {
            appInfo.doUseLCBundleId = uiUseLCBundleId
        }
    }
    
    @Published dynamic var uiFixFilePickerNew : Bool {
        didSet {
            appInfo.fixFilePickerNew = uiFixFilePickerNew
        }
    }
    @Published dynamic var uiFixLocalNotification : Bool {
        didSet {
            appInfo.fixLocalNotification = uiFixLocalNotification
        }
    }
    @Published dynamic var uiFixBackgroundTaskIdentifiers : Bool {
        didSet {
            appInfo.fixBackgroundTaskIdentifiers = uiFixBackgroundTaskIdentifiers
        }
    }
    
    @Published dynamic var uiHideLiveContainer : Bool {
        didSet {
            appInfo.hideLiveContainer = uiHideLiveContainer
        }
    }
    /// Whether the Home button floats over the app while it runs.
    @Published dynamic var uiShowsHomeButton : Bool {
        didSet {
            appInfo.hideHomeButton = !uiShowsHomeButton
        }
    }
    @Published dynamic var uiTweakLoaderInjectFailed : Bool
    @Published dynamic var uiDontInjectTweakLoader : Bool {
        didSet {
            appInfo.dontInjectTweakLoader = uiDontInjectTweakLoader
        }
    }
    @Published dynamic var uiDontLoadTweakLoader : Bool {
        didSet {
            appInfo.dontLoadTweakLoader = uiDontLoadTweakLoader
        }
    }
    @Published dynamic var uiOrientationLock : LCOrientationLock {
        didSet {
            appInfo.orientationLock = uiOrientationLock
        }
    }
    @Published dynamic var uiSelectedLanguage : String {
        didSet {
            appInfo.selectedLanguage = uiSelectedLanguage
        }
    }
    
    @Published dynamic var uiDontSign : Bool {
        didSet {
            appInfo.dontSign = uiDontSign
        }
    }
    
    @Published dynamic var jitLaunchScriptJs: String? {
        didSet {
            appInfo.jitLaunchScriptJs = jitLaunchScriptJs
        }
    }
    
    @Published dynamic var uiSelected32BitEmulator : String {
        didSet {
            appInfo.selected32BitEmulator = uiSelected32BitEmulator
        }
    }
    
    @Published dynamic var uiSpoofSDKVersion : Bool {
        didSet {
            appInfo.spoofSDKVersion = uiSpoofSDKVersion
        }
    }
    
    @Published dynamic var uiRemark : String {
        didSet {
            appInfo.remark = uiRemark
        }
    }
    
    @Published dynamic var uiIsMultitaskModeSpecificed : MultitaskSpecified {
        didSet {
            appInfo.multitaskSpecified = uiIsMultitaskModeSpecificed;
        }
    }
    @Published dynamic var uiScreenAwakeMode : LCScreenAwakeMode {
        didSet {
            appInfo.screenAwakeMode = uiScreenAwakeMode
            // If this app is visible in multitask right now, the
            // host idle timer follows the new value immediately.
            if #available(iOS 16.0, *) {
                MultitaskDockManager.shared.updateKeepScreenAwake()
            }
        }
    }
    
    public var bundleIdentifier: String {
        get {
            return appInfo.bundleIdentifier() ?? "?"
        }
    }
    
    public var version: String {
        get {
            return appInfo.version() ?? "?"
        }
    }

    /// The installed build (CFBundleVersion), nil when the plist has
    /// none; a source re-shipping the same version as a higher build
    /// is judged against this.
    public var buildVersion: String? {
        appInfo.buildVersion()
    }
    
    public var displayName: String {
        get {
            return appInfo.displayName() ?? "?"
        }
    }
    
    public var shouldLaunchInMultitaskMode : Bool {
        get {
            if #available(iOS 16.0, *) {
                return uiIsMultitaskModeSpecificed == .yes ||
                (uiIsMultitaskModeSpecificed == .default && UserDefaults.standard.bool(forKey: "LCLaunchInMultitaskMode"))
            } else {
                return false
            }
        }
    }
    
    @Published dynamic var supportedLanguages : [String]?
    
    @nonobjc weak var delegate : LCAppModelDelegate?

    // The delegate is Ncontainer's own Swift protocol (it carries
    // `isInstalling` and `changeAppVisibility`, and its only
    // conformer is the pure-Swift AppLaunchCoordinator), so this
    // initializer is Swift-only; add-ons construct a model with
    // the Objective-C initializer below.
    @nonobjc
    init(appInfo : LCAppInfo, delegate: LCAppModelDelegate?) {
        self.appInfo = appInfo
        self.delegate = delegate

        if !appInfo.isLocked && appInfo.isHidden {
            appInfo.isLocked = true
        }
        
        self.uiIsJITNeeded = appInfo.isJITNeeded
        self.uiClassicMode = appInfo.classicMode
        self.uiHelperProcessesSupport = appInfo.helperProcessesSupport
        self.uiStatusBarFix = appInfo.statusBarFix
        self.uiIsHidden = appInfo.isHidden
        self.uiIsLocked = appInfo.isLocked
        self.uiIsShared = appInfo.isShared
        self.uiSelectedLanguage = appInfo.selectedLanguage ?? ""
        self.uiDefaultDataFolder = appInfo.dataUUID
        self.uiContainers = appInfo.containers
        self.uiTweakFolder = appInfo.tweakFolder
        self.uiDoSymlinkInbox = appInfo.doSymlinkInbox
        self.uiOrientationLock = appInfo.orientationLock
        self.uiIsMultitaskModeSpecificed = appInfo.multitaskSpecified
        self.uiScreenAwakeMode = appInfo.screenAwakeMode
        self.uiUseLCBundleId = appInfo.doUseLCBundleId
        self.uiFixFilePickerNew = appInfo.fixFilePickerNew
        self.uiFixLocalNotification = appInfo.fixLocalNotification
        self.uiFixBackgroundTaskIdentifiers = appInfo.fixBackgroundTaskIdentifiers
        self.uiHideLiveContainer = appInfo.hideLiveContainer
        self.uiShowsHomeButton = !appInfo.hideHomeButton
        self.uiDontInjectTweakLoader = appInfo.dontInjectTweakLoader
        self.uiTweakLoaderInjectFailed = appInfo.info()["LCTweakLoaderCantInject"] as? Bool ?? false
        self.uiDontLoadTweakLoader = appInfo.dontLoadTweakLoader
        self.uiDontSign = appInfo.dontSign
        self.jitLaunchScriptJs = appInfo.jitLaunchScriptJs
        self.uiSelected32BitEmulator = appInfo.selected32BitEmulator ?? ""
        self.uiSpoofSDKVersion = appInfo.spoofSDKVersion
        self.uiRemark = appInfo.remark ?? ""
        self.uiIs32bit = appInfo.is32bit
        self.uiIs32bitEmulator = appInfo.is32bitEmulator
        super.init()
        for container in uiContainers {
            if container.folderName == uiDefaultDataFolder {
                self.uiSelectedContainer = container;
                break
            }
        }
    }
    
    // Identity equality and hashing come from NSObject, as in
    // official LiveContainer since LCAppModel was exposed to add-ons.

    /// The initializer add-ons in Objective-C construct a model
    /// with (`initWithAppInfo:`); the delegate stays Ncontainer's
    /// to assign.
    @objc
    convenience init(appInfo: LCAppInfo) {
        self.init(appInfo: appInfo, delegate: nil)
    }
    
    // You should let LCAppModel.runApp to decide whether to run in multitask mode, but you may override the multitask parameter if necessary.
    // `willLaunch` runs just before Ncontainer turns into the app the classic way, after signing, so the Home Screen can zoom into it.
    @nonobjc func runApp(multitask: Bool? = nil, containerFolderName : String? = nil, bundleIdOverride : String? = nil, urlStr : String? = nil, forceJIT: Bool? = nil, willLaunch: (@MainActor () async -> Void)? = nil, sourceRect: CGRect? = nil) async throws{
        if isAppRunning {
            return
        }
        
        await MainActor.run {
            if uiContainers.isEmpty {
                let newName = NSUUID().uuidString
                let newContainer = LCContainer(folderName: newName, name: newName, isShared: uiIsShared)
                uiContainers.append(newContainer)
                if uiSelectedContainer == nil {
                    uiSelectedContainer = newContainer;
                }
                appInfo.containers = uiContainers;
                newContainer.makeLCContainerInfoPlist(appIdentifier: appInfo.bundleIdentifier()!, keychainGroupId: Int.random(in: 0..<SharedModel.keychainAccessGroupCount))
                appInfo.dataUUID = newName
                uiDefaultDataFolder = newName
            }
            if let containerFolderName {
                uiSelectedContainer = uiContainers.first { $0.folderName == containerFolderName } ?? uiSelectedContainer
            }
        }
        let currentDataFolder = containerFolderName ?? uiSelectedContainer?.folderName
        
        let classicMode = appInfo.defaultClassicMode
        let multitask = classicMode == 0 ? (multitask ?? shouldLaunchInMultitaskMode) : false

        // MultitaskManager is changed only on the main thread, so read it there
        let isMultitasking = await MainActor.run { MultitaskManager.isMultitasking() }
        if isMultitasking || multitask,
           let currentDataFolder {
            if await bringExistingMultitaskWindowIfNeeded(dataUUID: currentDataFolder, urlScheme: urlStr, sourceRect: sourceRect) {
                return
            }
            
        }

        if await MainActor.run(body: { delegate?.isInstalling ?? false }) {
            throw "nc.install.busy".loc
        }
        
        // this is rerouted to bringing app to front, so not needed here?
//        if(MultitaskManager.isUsing(container: uiSelectedContainer!.folderName)) {
//            throw "lc.container.inUse".loc + "\n MultiTask"
//        }
        
        // if the selected container is in use (either other lc or multitask), open the host lc associated with it
        if
            let fn = uiSelectedContainer?.folderName,
            var runningLC = LCSharedUtils.getContainerUsingLCScheme(withFolderName: fn)
        {
            runningLC = (runningLC as NSString).deletingPathExtension
            
            var openURLComp = URLComponents()
            openURLComp.scheme = runningLC
            if let urlStr {
                openURLComp.host = "open-url"
                openURLComp.queryItems = [
                    URLQueryItem(name: "url", value: Data(urlStr.utf8).base64EncodedString())
                ]
            }
            if await UIApplication.shared.canOpenURL(openURLComp.url!) {
                await UIApplication.shared.open(openURLComp.url!)
                return
            }
        }
        
        // find a free lc to run non-multitasking shared app. If none, ask user if they want to terminate all multitasking apps
        // read again on the main thread: a multitasking app may have closed during the awaits above
        let isStillMultitasking = await MainActor.run { MultitaskManager.isMultitasking() }
        if isStillMultitasking && !multitask {
            if self.uiIsShared {
                var freeScheme: String? = nil
                LCUtils.forEachInstalledLC(isFree: true) { scheme, shouldBreak in
                    freeScheme = scheme
                    shouldBreak = true
                }
                if let freeScheme {
                    LCUtils.appGroupUserDefault.set(freeScheme, forKey: "LCLaunchExtensionScheme")
                    LCUtils.appGroupUserDefault.set(self.appInfo.relativeBundlePath, forKey: "LCLaunchExtensionBundleID")
                    LCUtils.appGroupUserDefault.set(uiSelectedContainer?.folderName, forKey: "LCLaunchExtensionContainerName")
                    if let urlStr {
                        LCUtils.appGroupUserDefault.set(urlStr, forKey: "LCLaunchExtensionLaunchURL")
                    } else {
                        LCUtils.appGroupUserDefault.removeObject(forKey: "LCLaunchExtensionLaunchURL")
                    }
                    LCUtils.appGroupUserDefault.set(Date.now, forKey: "LCLaunchExtensionLaunchDate")
                    var launchURLComp = URLComponents()
                    launchURLComp.scheme = freeScheme
                    launchURLComp.host = "ncontainer-launch"
                    var queryItems: [URLQueryItem] = []
                    if let bundlePath = self.appInfo.relativeBundlePath {
                        queryItems.append(URLQueryItem(name: "bundle-name", value: bundlePath))
                    }
                    if let folderName = uiSelectedContainer?.folderName {
                        queryItems.append(URLQueryItem(name: "container-folder-name", value: folderName))
                    }
                    
                    launchURLComp.queryItems = queryItems
                    
                    if let url = launchURLComp.url {
                        await UIApplication.shared.open(url)
                    } else {
                        throw "Unable to build URL from launchURLComp???"
                    }
                    return
                }
            }
            
            guard let ans = await delegate?.showRunWhenMultitaskAlert(), ans else {
                return
            }
        }
        
        await MainActor.run {
            isAppRunning = true
        }
        defer {
            Task { await MainActor.run {
                isAppRunning = false
            }}
        }
        var jitNeeded = appInfo.isJITNeeded || appInfo.is32bit
        if let forceJIT {
            jitNeeded = forceJIT
        }
#if targetEnvironment(simulator)
        jitNeeded = false
#endif
        // A multitasking launch's window and zoom entrance
        // stand at once on the tap, as ZContainer's black
        // zoom and official LiveContainer's direct first
        // frame do: signing runs beside the animation and
        // only the guest's spawn waits for it, held on the
        // gate. The classic launch still signs first --
        // this process turns into the guest, so there is no
        // window to stand meanwhile -- and so does a JIT
        // launch with no multitasking window to stand.
        let multitaskLaunch: Bool = {
            guard multitask else { return false }
            if jitNeeded {
                if #available(iOS 17.4, *) { return true }
                return false
            }
            if #available(iOS 16.0, *) { return true }
            return false
        }()
        if multitaskLaunch {
            if let bundleIdOverride {
                UserDefaults.standard.set(bundleIdOverride, forKey: "selected")
            } else {
                UserDefaults.standard.set(self.appInfo.relativeBundlePath, forKey: "selected")
            }
            if let urlStr {
                UserDefaults.standard.setValue(urlStr, forKey: "launchAppUrlScheme")
            }
            UserDefaults.standard.set(uiSelectedContainer?.folderName, forKey: "selectedContainer")

            let spawnGate = LCGuestSpawnGate()
            // Signing beside the entrance animation; its
            // answer releases the spawn, its error is the
            // launch's error and the guest never spawns.
            // The new / updated dot goes once signing has
            // succeeded, as it did when signing came first
            // (a launch that fails to sign keeps its dot).
            let signTask = Task<Void, Error> {
                do {
                    try await self.signApp(force: false)
                } catch {
                    spawnGate.lc_open(withError: error as NSError)
                    throw error
                }
                await MainActor.run {
                    HomeIconDotStore.shared.clearMark(for: self)
                }
                spawnGate.lc_open(withError: nil)
            }
            do {
                let pid = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int, Error>) in
                    LCUtils.launchMultitaskGuestApp(appInfo.displayName(), sourceRect: sourceRect ?? .zero, spawnGate: spawnGate) { pidNumber, error in
                        if let error {
                            spawnGate.cancel()
                            continuation.resume(throwing: error)
                            return
                        }
                        guard let pidNumber = pidNumber else {
                            spawnGate.cancel()
                            continuation.resume(throwing: "Failed to obtain PID from LiveProcess")
                            return
                        }
                        continuation.resume(returning: pidNumber.intValue)
                    }
                }
                try await signTask.value
                if jitNeeded {
                    if let scriptData = self.jitLaunchScriptJs, !scriptData.isEmpty {
                        await self.delegate?.jitLaunch(withPID: pid, withScript: scriptData, appName: self.appInfo.displayName())
                    } else {
                        await self.delegate?.jitLaunch(withPID: pid, withScript: nil, appName: self.appInfo.displayName())
                    }
                }
            } catch {
                let failure = error as NSError
                if failure.domain == LCGuestSpawnGateErrorDomain,
                   failure.code == LCGuestSpawnGateError.cancelled.rawValue {
                    // The hand closed the window while signing
                    // ran beside its entrance: the guest never
                    // spawned, and that is the user's answer,
                    // not an error to report.
                    _ = try? await signTask.value
                    return
                }
                throw error
            }
        } else {
            try await signApp(force: false)

            // The app is opening: its new / updated dot goes for good
            // (HomeIconDots). Here, in the one launch funnel every
            // entry takes — desktop, dock, folder, search, small
            // window, split, launch links, schemes — after signing
            // has succeeded (a launch that fails to sign keeps its
            // dot) and before the branches below, because the classic
            // one quits this process into the guest and nothing after
            // it is promised a run.
            await MainActor.run {
                HomeIconDotStore.shared.clearMark(for: self)
            }

            if let bundleIdOverride {
                UserDefaults.standard.set(bundleIdOverride, forKey: "selected")
            } else {
                UserDefaults.standard.set(self.appInfo.relativeBundlePath, forKey: "selected")
            }
            if let urlStr {
                UserDefaults.standard.setValue(urlStr, forKey: "launchAppUrlScheme")
            }
            UserDefaults.standard.set(uiSelectedContainer?.folderName, forKey: "selectedContainer")

            if jitNeeded {
                if let scriptData = jitLaunchScriptJs, !scriptData.isEmpty {
                    await delegate?.jitLaunch(withScript: scriptData, appName: self.appInfo.displayName(), classicMode: classicMode)
                } else {
                    await delegate?.jitLaunch(appName: self.appInfo.displayName(), classicMode: classicMode)
                }
            } else {
                if #available(iOS 26.0, *), FileManager.default.fileExists(atPath: "\(appInfo.bundlePath()!)/Frameworks/MetalANGLE.framework/MetalANGLE") {
                    let fileContents = "\(appInfo.bundlePath()!)/Frameworks/MetalANGLE.framework/MetalANGLE".data(using: .utf8)
                    let fileURL = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("preloadLibraries.txt")
                    try fileContents?.write(to: fileURL)
                }
                await willLaunch?()
                LCSharedUtils.launchToGuestApp(withClassicMode: classicMode)
            }
        }
        
        await MainActor.run {
            // Record the launch time
            appInfo.lastLaunched = Date()
            isAppRunning = false
        }
    }
    
    func forceResign() async throws {
        if isAppRunning {
            return
        }
        await MainActor.run {
            isAppRunning = true
        }
        defer {
            Task{ await MainActor.run {
                self.isAppRunning = false
            }}

        }
        try await signApp(force: true)
    }
    
    // Signing callbacks can arrive off the main thread. Ignore late
    // updates from the previous phase or from an earlier launch of
    // this app (official c557dd3).
    private func observeSigning(_ progress: Progress) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.signingProgress = progress
            self.signProgress = progress.fractionCompleted
            self.isSigningInProgress = true
            self.observer = progress.observe(\.fractionCompleted, options: [.initial, .new]) { [weak self] current, _ in
                DispatchQueue.main.async {
                    guard let self, self.signingProgress === current else { return }
                    self.signProgress = current.fractionCompleted
                }
            }
        }
    }

    private func finishSigning() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.signingProgress != nil else { return }
            self.observer = nil
            self.signingProgress = nil
            self.isSigningInProgress = false
            self.signProgress = 0
        }
    }

    func signApp(force: Bool = false) async throws {
        var signError : String? = nil
        var signSuccess = false
        defer { finishSigning() }

        await withUnsafeContinuation({ c in
            appInfo.patchExecAndSignIfNeed(completionHandler: { success, error in
                signError = error;
                signSuccess = success;
                c.resume()
            }, progressHandler: { [self] signProgress in
                guard let signProgress else {
                    return
                }
                self.observeSigning(signProgress)
            }, forceSign: force)
        })
        if let signError {
            if !signSuccess {
                throw signError.loc
            }
        }
        
        // sign its tweak, as official LiveContainer does: no
        // folder selected, no tweak signing at launch at all
        guard let tweakFolder = appInfo.tweakFolder else {
            return
        }

        let tweakFolderUrl : URL
        if(appInfo.isShared) {
            tweakFolderUrl = LCPath.lcGroupTweakPath.appendingPathComponent(tweakFolder)
        } else {
            tweakFolderUrl = LCPath.tweakPath.appendingPathComponent(tweakFolder)
        }
        try await LCUtils.signTweaks(tweakFolderUrl: tweakFolderUrl, force: force, progressHandler: observeSigning)

        // sign global tweak
        try await LCUtils.signTweaks(tweakFolderUrl: LCPath.tweakPath, force: force, progressHandler: observeSigning)
    }

    @MainActor
    func setLocked(newLockState: Bool) async {
        // if locked state in appinfo already match with the new state, we just the change
        if appInfo.isLocked == newLockState {
            return
        }
        
        if newLockState {
            appInfo.isLocked = true
        } else {
            // authenticate before cancelling locked state
            do {
                let result = try await LCUtils.authenticateUser()
                if !result {
                    uiIsLocked = true
                    return
                }
            } catch {
                uiIsLocked = true
                return
            }
            
            // auth pass, we need to cancel app's lock and hidden state
            appInfo.isLocked = false
            if appInfo.isHidden {
                await toggleHidden()
            }
        }
    }
    
    @MainActor
    func toggleHidden() async {
        delegate?.closeNavigationView()
        if appInfo.isHidden {
            appInfo.isHidden = false
            uiIsHidden = false
        } else {
            appInfo.isHidden = true
            uiIsHidden = true
        }
        delegate?.changeAppVisibility(app: self)
    }
    
    func loadSupportedLanguages() throws {
        let fm = FileManager.default
        if supportedLanguages != nil {
            return
        }
        supportedLanguages = []
        let fileURLs = try fm.contentsOfDirectory(at: URL(fileURLWithPath: appInfo.bundlePath()!) , includingPropertiesForKeys: nil)
        for fileURL in fileURLs {
            let attributes = try fm.attributesOfItem(atPath: fileURL.path)
            let fileType = attributes[.type] as? FileAttributeType
            if(fileType == .typeDirectory && fileURL.lastPathComponent.hasSuffix(".lproj")) {
                supportedLanguages?.append(fileURL.deletingPathExtension().lastPathComponent)
            }
        }
        
    }
    
    private func bringExistingMultitaskWindowIfNeeded(dataUUID: String, urlScheme: String?, sourceRect: CGRect? = nil) async -> Bool {
        guard #available(iOS 16.0, *) else { return false }
        return await MainActor.run {
            if let urlScheme {
                UserDefaults.standard.setValue(urlScheme, forKey: "launchAppUrlScheme")
            }
            var found = false
            if #available(iOS 16.1, *) {
                found = MultitaskWindowManager.openExistingAppWindow(dataUUID: dataUUID)
            }
            if !found {
                found = MultitaskDockManager.shared.bringMultitaskViewToFront(uuid: dataUUID, from: sourceRect)
            }
            if let urlScheme, !found  {
                UserDefaults.standard.removeObject(forKey: "launchAppUrlScheme")
            }
            return found
        }
    }
}
