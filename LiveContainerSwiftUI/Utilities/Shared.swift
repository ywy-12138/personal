//
//  Shared.swift
//  LiveContainerSwiftUI
//
//  Created by s s on 2024/8/22.
//

import SwiftUI
import UniformTypeIdentifiers
import SafariServices
import Security
import Combine

struct LCPath {
    public static let docPath = {
        let fm = FileManager()
        return fm.urls(for: .documentDirectory, in: .userDomainMask).last!
    }()
    public static let bundlePath = docPath.appendingPathComponent("Applications")
    public static let dataPath = docPath.appendingPathComponent("Data/Application")
    public static let appGroupPath = docPath.appendingPathComponent("Data/AppGroup")
    public static let tweakPath = docPath.appendingPathComponent("Tweaks")
    
    public static let lcGroupDocPath = {
        // Without an app group, shared apps live with the private ones.
        if let appGroupPathUrl = LCSharedUtils.appGroupPath() {
            return appGroupPathUrl.appendingPathComponent("Ncontainer")
        } else {
            return docPath
        }
    }()
    public static let lcGroupBundlePath = lcGroupDocPath.appendingPathComponent("Applications")
    public static let lcGroupDataPath = lcGroupDocPath.appendingPathComponent("Data/Application")
    public static let lcGroupAppGroupPath = lcGroupDocPath.appendingPathComponent("Data/AppGroup")
    public static let lcGroupTweakPath = lcGroupDocPath.appendingPathComponent("Tweaks")
    
    public static func ensureAppGroupPaths() throws {
        let fm = FileManager()
        if !fm.fileExists(atPath: LCPath.lcGroupBundlePath.path) {
            try fm.createDirectory(at: LCPath.lcGroupBundlePath, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: LCPath.lcGroupDataPath.path) {
            try fm.createDirectory(at: LCPath.lcGroupDataPath, withIntermediateDirectories: true)
        }
        if !fm.fileExists(atPath: LCPath.lcGroupTweakPath.path) {
            try fm.createDirectory(at: LCPath.lcGroupTweakPath, withIntermediateDirectories: true)
        }
    }
}

class SharedModel: ObservableObject {
    @Published var isHiddenAppUnlocked = false
    @Published var developerMode = false
    // 0 = current liveContainer is the primary one,
    // 2 = current liveContainer is not the primary one
    @Published var multiLCStatus = 0
    /// Badges UI add-ons set for their tabs this session, by tab tag
    /// (official `setBadge:forTab:`). The desktop has no tab bar to
    /// draw them on; the tab's mapped desktop icon carries its
    /// badge instead (HomeAddOnIcon).
    @Published var tabBadges: [String: String] = [:]
    /// The tab last selected through `selectTab:`, if any.
    /// Selecting one records it, posts
    /// `LCUITabSelectionDidChangeNotification`, and the desktop
    /// presents what the tab stands for here (HomeScreenView):
    /// the mapped page, Settings, its Tweaks page, or home.
    @Published var selectedAddOnTab: String?
    @Published var isJITModalOpen = false

    /// MultitaskSupport turns this on when a guest opens in its own window.
    @Published var enableMultipleWindow = false

    @Published var appDataFolderNames: [String] = []
    @Published var tweakFolderNames: [String] = []
    
    @Published var apps : [LCAppModel] = []
    @Published var arm32EmuApps : [LCAppModel] = []
    @Published var hiddenApps : [LCAppModel] = []
    
    @Published var pidCallback : ((NSNumber, Error?) -> Void)? = nil
    
    static let isPhone: Bool = {
        UIDevice.current.userInterfaceIdiom == .phone
    }()
    
    static let isLiquidGlassEnabled: Bool = {
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern:-2), "_UISolariumEnabled") {
            return unsafeBitCast(symbol, to: (@convention(c) () -> Bool).self)()
        }
        return false
    }()
    
    var mainWindowOpened = false
    
    public static let keychainAccessGroupCount = 128
    
    /// Whether this is a second copy of the app. A copy is the same app under a
    /// numbered name — bundle id `com.kdt.Ncontainer2` and scheme
    /// `ncontainer2` — so comparing its scheme with the host's tells nothing:
    /// the host is the copy itself. The number in the name is what differs, and
    /// both the bundle id and the scheme carry it; a team suffix may follow the
    /// number in the bundle id, so it is matched as its own component rather
    /// than by the bundle id's last characters.
    func updateMultiLCStatus() {
        let scheme = LCUtils.appUrlScheme()?.lowercased() ?? ""
        let bundleIdentifier = Bundle.main.bundleIdentifier?.lowercased() ?? ""
        let numberedScheme = scheme.range(of: "^ncontainer[0-9]+$", options: .regularExpression) != nil
        let numberedBundle = bundleIdentifier.range(of: "^com\\.kdt\\.ncontainer[0-9]+(\\.|$)", options: .regularExpression) != nil
        multiLCStatus = numberedScheme && numberedBundle ? 2 : 0
    }
    
    init() {
        updateMultiLCStatus()
    }
}

class DataManager {
    static let shared = DataManager()
    let model = SharedModel()
}

class AlertHelper<T> : ObservableObject {
    @Published var show = false
    private var result : T?
    private var c : UnsafeContinuation<Void, Never>? = nil
    
    func open() async -> T? {
        await withUnsafeContinuation { c in
            self.c = c
            Task { await MainActor.run {
                self.show = true
            }}
        }
        return self.result
    }
    
    func close(result: T?) {
        if let c {
            self.result = result
            c.resume()
            self.c = nil
        }
        DispatchQueue.main.async {
            self.show = false
        }

    }
}

typealias YesNoHelper = AlertHelper<Bool>

class InputHelper : AlertHelper<String> {
    @Published var initVal = ""
    
    func open(initVal: String) async -> String? {
        self.initVal = initVal
        return await super.open()
    }
    
    override func open() async -> String? {
        self.initVal = ""
        return await super.open()
    }
}

extension String: @retroactive Error {}
extension String: @retroactive LocalizedError {
    public var errorDescription: String? { return self }
        
    private static var enBundle : Bundle? = {
        let language = "en"
        let path = Bundle.main.path(forResource:language, ofType: "lproj")
        let bundle = Bundle(path: path!)
        return bundle
    }()
    
    var loc: String {
        let message = NSLocalizedString(self, comment: "")
        if message != self {
            return message
        }

        if let forcedString = String.enBundle?.localizedString(forKey: self, value: nil, table: nil){
            return forcedString
        }else {
            return self
        }
    }
    
    func localizeWithFormat(_ arguments: CVarArg...) -> String{
        String.localizedStringWithFormat(self.loc, arguments)
    }
    
    func sanitizeNonACSII() -> String  {
        filter { $0.isASCII }
    }
}

extension UTType {
    static let ipa = UTType(filenameExtension: "ipa")!
    static let tipa = UTType(filenameExtension: "tipa")!
    static let dylib = UTType(filenameExtension: "dylib")!
    static let lcFramework = UTType(filenameExtension: "framework", conformingTo: .package)!
    static let p12 = UTType(filenameExtension: "p12")!
}

struct SiteAssociationDetailItem : Codable {
    var appID: String?
    var appIDs: [String]?
    
    func getBundleIds() -> [String] {
        var ans : [String] = []
        // get rid of developer id
        if let appID = appID, appID.count > 11 {
            let index = appID.index(appID.startIndex, offsetBy: 11)
            let modifiedString = String(appID[index...])
            ans.append(modifiedString)
        }
        if let appIDs = appIDs {
            for appID in appIDs {
                if appID.count > 11 {
                    let index = appID.index(appID.startIndex, offsetBy: 11)
                    let modifiedString = String(appID[index...])
                    ans.append(modifiedString)
                }
            }
        }
        return ans
    }
}

struct AppLinks : Codable {
    var details : [SiteAssociationDetailItem]?
}

struct SiteAssociation : Codable {
    var applinks: AppLinks?
}


struct JITStreamerEBMountResponse : Codable {
    let ok: Bool
    let mounting: Bool
    let error: String?
}




enum BatchMoveError: LocalizedError {
    case emptySource(URL)
    case sourceDoesNotExist(URL)
    case sourceIsNotReachable(URL, underlying: Error)
    case sourceParentIsNotWritable(URL)
    case destinationAlreadyExists(URL)
    case destinationParentDoesNotExist(URL)
    case destinationParentIsNotDirectory(URL)
    case destinationParentIsNotWritable(URL)
    case duplicateSource(URL)
    case duplicateDestination(URL)
    case sourceEqualsDestination(URL)
    case moveWouldPlaceDirectoryInsideItself(source: URL, destination: URL)
    case moveFailed(source: URL, destination: URL, underlying: Error)

    var errorDescription: String? {
        switch self {
        case .emptySource(let url):
            return "Source URL is invalid: \(url)"
        case .sourceDoesNotExist(let url):
            return "Source does not exist: \(url.path)"
        case .sourceIsNotReachable(let url, let error):
            return "Source is not reachable: \(url.path). \(error)"
        case .sourceParentIsNotWritable(let url):
            return "Source parent is not writable: : \(url.path)"
        case .destinationAlreadyExists(let url):
            return "Destination already exists: \(url.path). Delete or rename this file/folder to continue."
        case .destinationParentDoesNotExist(let url):
            return "Destination parent directory does not exist: \(url.path)"
        case .destinationParentIsNotDirectory(let url):
            return "Destination parent is not a directory: \(url.path)"
        case .destinationParentIsNotWritable(let url):
            return "Destination parent is not writable: \(url.path)"
        case .duplicateSource(let url):
            return "Duplicate source URL in move list: \(url.path)"
        case .duplicateDestination(let url):
            return "Duplicate destination URL in move list: \(url.path)"
        case .sourceEqualsDestination(let url):
            return "Source and destination are the same: \(url.path)"
        case .moveWouldPlaceDirectoryInsideItself(let source, let destination):
            return "Cannot move directory \(source.path) inside itself at \(destination.path)"
        case .moveFailed(let source, let destination, let error):
            return "Failed to move \(source.path) to \(destination.path). \(error)"
        }
    }

}

extension SharedModel {
    /// Moves an app between the visible and hidden lists after its
    /// hidden state changed, and refreshes the indexes derived from
    /// them. The Home Screen's own path is
    /// `AppLaunchCoordinator.changeAppVisibility`; this is the same
    /// move for add-ons calling `LCUITweakHelper.updateVisibility`.
    @MainActor
    func updateVisibility(of app: LCAppModel) {
        guard apps.contains(app) || hiddenApps.contains(app) else { return }
        if app.uiIsHidden {
            apps.removeAll { $0 === app }
            if !hiddenApps.contains(app) { hiddenApps.append(app) }
        } else {
            hiddenApps.removeAll { $0 === app }
            if !apps.contains(app) { apps.append(app) }
        }
        refreshAppIndexes()
    }

    /// Recomputes what is derived from the app lists: the 32-bit
    /// emulator list, the guest URL schemes other copies read, and
    /// the app-list-changed notification add-ons observe.
    @MainActor
    func refreshAppIndexes() {
        let emuApps = (apps + hiddenApps).filter(\.uiIs32bitEmulator)
        if emuApps != arm32EmuApps {
            arm32EmuApps = emuApps
        }
        if multiLCStatus == 0 {
            let schemes = Set(apps.flatMap { $0.appInfo.urlSchemes() as? [String] ?? [] })
            let saved = Set(UserDefaults.lcShared().stringArray(forKey: "LCGuestURLSchemes") ?? [])
            if saved != schemes {
                UserDefaults.lcShared().set(Array(schemes), forKey: "LCGuestURLSchemes")
            }
        }
        NotificationCenter.default.post(name: .LCUIAppListDidChange, object: nil)
    }
}

extension Notification.Name {
    static let LCUIAppListDidChange = Notification.Name("LCUIAppListDidChangeNotification")
    static let LCUITabSelectionDidChange = Notification.Name("LCUITabSelectionDidChangeNotification")
}

/// The tab-selection half of the add-on API. Ncontainer's desktop is
/// not a tab bar: the built-in tags official add-ons know ("apps",
/// "tweaks", "settings", and the built-in "sources") and
/// registered add-on tags select what
/// they stand for here -- home, Settings' Tweaks page, Settings,
/// and the tab's mapped desktop page -- through the announcement
/// the desktop answers (HomeScreenView). As official, a badge may
/// be set for any registered tab, hidden or not, while selecting
/// a tab that does not stand (unregistered, switched off, its
/// icon hidden) returns false.
extension LCUITweakHelper: LCUITabSelection {
    public static var selectedTab: String {
        DataManager.shared.model.selectedAddOnTab ?? "apps"
    }

    @discardableResult
    public static func setBadge(_ text: String?, forTab tag: String) -> Bool {
        let model = DataManager.shared.model
        guard isKnownTab(tag) else { return false }
        if model.tabBadges[tag] != text {
            model.tabBadges[tag] = text
        }
        return true
    }

    @discardableResult
    public static func selectTab(_ tag: String) -> Bool {
        let model = DataManager.shared.model
        // Official selects among visible tabs alone; the
        // built-ins always stand here, an add-on tab stands
        // where its mapped (or explicit) page does.
        guard ["apps", "tweaks", "settings", "sources"].contains(tag)
                || LCAddOnPages.standingPageID(forTabTag: tag) != nil else {
            return false
        }
        model.selectedAddOnTab = tag
        NotificationCenter.default.post(name: .LCUITabSelectionDidChange, object: tag)
        return true
    }

    private static func isKnownTab(_ tag: String) -> Bool {
        ["apps", "tweaks", "settings", "sources"].contains(tag)
            || tabBarItems().contains { $0.tag == tag }
    }
}
