import Foundation

/// A UI add-on, as official LiveContainer keeps them: a dylib or
/// framework in `Tweaks/UIAddOns`, loaded into Ncontainer itself at
/// launch (see LCBootstrap) and registering itself through
/// `LCUITweakHelper`. A `.disabled` suffix turns one off, the same
/// convention as tweaks. There is no built-in add-on here: Sources
/// is part of Ncontainer, not an add-on.
final class LCAddOn {
    static let folderName = "UIAddOns"

    /// Where the external add-ons live: `Tweaks/UIAddOns` in this
    /// container's own Documents, so a secondary container manages
    /// the add-ons that load into itself.
    static var folderURL: URL {
        LCPath.tweakPath.appendingPathComponent(folderName, isDirectory: true)
    }

    let name: String
    let title: String
    let fileURL: URL

    private init(name: String, fileURL: URL) {
        self.name = name
        self.title = name
        self.fileURL = fileURL
    }

    var identifier: String { "external." + name }

    var isEnabled: Bool {
        !fileURL.lastPathComponent.hasSuffix(LCTweakItem.disabledSuffix)
    }

    func setEnabled(_ enabled: Bool) throws {
        guard enabled != isEnabled else { return }
        let newName = enabled ? name : name + LCTweakItem.disabledSuffix
        let destination = fileURL.deletingLastPathComponent().appendingPathComponent(newName)
        try FileManager.default.moveItem(at: fileURL, to: destination)
    }

    /// Removes the add-on's file (or framework bundle) outright.
    /// One already loaded stays loaded until Ncontainer restarts,
    /// as with enabling and disabling.
    func delete() throws {
        try FileManager.default.removeItem(at: fileURL)
    }

    /// Moves a picked dylib or framework into `UIAddOns` and
    /// returns where it landed, for the caller to patch and sign
    /// the way the tweaks page does its imports. An add-on of the
    /// same name already there — enabled or `.disabled` — is
    /// replaced, so importing a newer build over the old one is
    /// the update path and the list never holds both spellings of
    /// one name.
    static func importAddOn(from sourceURL: URL) throws -> URL {
        let name = sourceURL.lastPathComponent
        guard name.hasSuffix(".dylib") || name.hasSuffix(".framework") else {
            throw NSError(domain: "LCAddOn", code: 0,
                          userInfo: [NSLocalizedDescriptionKey: "nc.addOns.importUnsupported".loc])
        }
        let fm = FileManager.default
        let root = folderURL
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        for existing in [name, name + LCTweakItem.disabledSuffix] {
            let url = root.appendingPathComponent(existing)
            if fm.fileExists(atPath: url.path) {
                try fm.removeItem(at: url)
            }
        }
        let destination = root.appendingPathComponent(name)
        try fm.moveItem(at: sourceURL, to: destination)
        return destination
    }

    static func externalAddOns() throws -> [LCAddOn] {
        let fm = FileManager.default
        let root = folderURL
        for directory in [LCPath.tweakPath, root] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            guard try fm.attributesOfItem(atPath: directory.path)[.type] as? FileAttributeType == .typeDirectory else {
                return []
            }
        }

        let items = try fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.fileResourceTypeKey], options: .skipsHiddenFiles)
        return items.compactMap { url -> LCAddOn? in
            let name = url.lastPathComponent.hasSuffix(LCTweakItem.disabledSuffix)
                ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
            let type = try? url.resourceValues(forKeys: [.fileResourceTypeKey]).fileResourceType
            guard (name.hasSuffix(".dylib") && type == .regular) ||
                  (name.hasSuffix(".framework") && type == .directory) else { return nil }
            return LCAddOn(name: name, fileURL: url)
        }.sorted { $0.name < $1.name }
    }
}
