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

    static func externalAddOns() throws -> [LCAddOn] {
        let fm = FileManager.default
        let root = folderURL
        for directory in [LCPath.tweakPath, root] {
            // Made only where missing: this list is re-read on
            // every appearance of the Add-Ons page (and asked of
            // by the desktop's reconcile), and creating a
            // directory that stands, then stating it, was two
            // writes and two stats of pure repetition per ask.
            var isDirectory: ObjCBool = false
            if fm.fileExists(atPath: directory.path, isDirectory: &isDirectory) {
                guard isDirectory.boolValue else {
                    return []
                }
            } else {
                try fm.createDirectory(at: directory, withIntermediateDirectories: true)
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
