//
//  AppShortcuts.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UniformTypeIdentifiers

/// Makes what puts an app inside Ncontainer on the iPhone's own Home Screen:
/// a configuration profile with a web clip, whose icon opens the app in
/// Ncontainer the way Add to Home Screen's sheet says, or, for a shortcut
/// the person makes in Shortcuts, the icon to save and the launch link to
/// copy. Icons have Ncontainer's frame around them when Frame Shortcut
/// Icons is on.
@MainActor
enum AppShortcuts {
    /// The profile as a data link Safari offers to download, which Settings
    /// then installs.
    static func webClipLink(for app: LCAppModel, options: AppShortcutOptions, style: GeneratedIconStyle) throws -> URL {
        let profile = try profile(for: app, options: options, style: style)
        let data = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
        guard let link = URL(string: "data:application/x-apple-aspen-config;base64,\(data.base64EncodedString())") else {
            throw CocoaError(.propertyListWriteInvalid)
        }
        return link
    }

    /// Whether the icon opens the app with JIT: when the sheet's switch says
    /// so, and always for an app that always opens with JIT, whose switch
    /// the sheet shows on and locked. The link, the profile's summary and
    /// its identifier all read this, so they agree with the switch.
    private static func opensWithJIT(_ app: LCAppModel, options: AppShortcutOptions) -> Bool {
        options.opensWithJIT || app.uiIsJITNeeded || app.uiIs32bit
    }

    /// The link the icon opens, which Ncontainer reads as an AppLink, as an
    /// app running in Ncontainer does too: the app's folder, its container,
    /// and `jit=true` when the icon opens it with JIT.
    static func launchLink(for app: LCAppModel, options: AppShortcutOptions) throws -> URL {
        var items = [URLQueryItem(name: "bundle-name", value: app.appInfo.relativeBundlePath)]
        if let containerFolderName = options.containerFolderName {
            items.append(URLQueryItem(name: "container-folder-name", value: containerFolderName))
        }
        if opensWithJIT(app, options: options) {
            items.append(URLQueryItem(name: "jit", value: "true"))
        }
        var components = URLComponents()
        components.scheme = LCSharedUtils.hostAppUrlScheme()
        components.host = "ncontainer-launch"
        components.queryItems = items
        guard let link = components.url else {
            throw CocoaError(.propertyListWriteInvalid)
        }
        return link
    }

    /// The icon as a PNG file to save, for a shortcut's Home Screen icon:
    /// the same icon the web clip gets, named for the icon as the sheet
    /// names it.
    static func iconDocument(for app: LCAppModel, options: AppShortcutOptions, style: GeneratedIconStyle) throws -> AppShortcutIconDocument {
        guard let icon = app.appInfo.generateLiveContainerWrappedIcon(with: style)?.pngData() else {
            throw CocoaError(.fileWriteUnknown)
        }
        let appName = app.appInfo.displayName() ?? ""
        let trimmedName = options.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = (trimmedName.isEmpty ? appName : trimmedName)
            .replacingOccurrences(of: "/", with: "_")
        return AppShortcutIconDocument(data: icon, fileName: "\(name) Icon")
    }

    /// The profile: one full screen web clip, with the icon and the name the
    /// Home Screen shows. It has no consent text, which would add a page to
    /// the install in Settings.
    private static func profile(for app: LCAppModel, options: AppShortcutOptions, style: GeneratedIconStyle) throws -> [String: Any] {
        let appName = app.appInfo.displayName() ?? ""
        let trimmedName = options.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmedName.isEmpty ? appName : trimmedName
        guard let icon = app.appInfo.generateLiveContainerWrappedIcon(with: style)?.pngData() else {
            throw CocoaError(.propertyListWriteInvalid)
        }
        let summaryKey = opensWithJIT(app, options: options) ? "nc.shortcut.profileSummaryJIT %@" : "nc.shortcut.profileSummary %@"
        let summary = summaryKey.localizeWithFormat(appName)
        // Each way of opening an app gets a profile of its own, so adding an
        // app again the same way replaces its icon, while an icon that opens
        // it another way, such as with JIT, goes beside it.
        // Namespaced under Ncontainer's own identifier, so a profile for
        // the same app from official LiveContainer is not replaced.
        let identifier = (["com.kdt.ncontainer", app.appInfo.bundleIdentifier() ?? "app", options.containerFolderName, opensWithJIT(app, options: options) ? "jit" : nil] as [String?])
            .compactMap { $0 }
            .joined(separator: ".")
        let webClip: [String: Any] = [
            "FullScreen": true,
            "Icon": icon,
            "IgnoreManifestScope": true,
            "IsRemovable": true,
            "Label": name,
            "PayloadDescription": summary,
            "PayloadDisplayName": name,
            "PayloadIdentifier": "\(identifier).webclip",
            "PayloadType": "com.apple.webClip.managed",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
            "Precomposed": false,
            "URL": try launchLink(for: app, options: options).absoluteString,
        ]
        return [
            "PayloadContent": [webClip],
            "PayloadDescription": summary,
            "PayloadDisplayName": name,
            "PayloadIdentifier": identifier,
            "PayloadOrganization": "Ncontainer",
            "PayloadRemovalDisallowed": false,
            "PayloadType": "Configuration",
            "PayloadUUID": UUID().uuidString,
            "PayloadVersion": 1,
        ]
    }
}

/// The saved icon, as the file exporter writes it.
struct AppShortcutIconDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.png]

    var data: Data
    /// What the exporter offers to name the file, without the extension.
    var fileName: String

    init(data: Data, fileName: String) {
        self.data = data
        self.fileName = fileName
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
        fileName = "Icon"
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
