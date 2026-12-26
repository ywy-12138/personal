//
//  JITEnablerType.swift
//  LiveContainerSwiftUI
//

import Foundation

/// The tool that enables JIT for apps that need it. The raw values are
/// saved as LCJITEnablerType in the app group's defaults and match
/// upstream LiveContainer exactly, including SideStore at 4. A saved raw
/// value with no case here (such as the removed 7) decodes to nil and
/// falls back to the default.
enum JITEnablerType: Int, CaseIterable, Identifiable {
    case SideJITServer = 0
    case StikJIT = 1
    case JITStreamerEBLegacy = 2
    case StikJITLC = 3
    case SideStore = 4
    case StosDebug = 5
    case StosDebugLC = 6

    var id: Int {
        rawValue
    }

    /// The tools Settings offers: every case.
    static let selectable: [JITEnablerType] = allCases

    /// Upstream LiveContainer's default JIT enabler.
    static let fallback: JITEnablerType = .SideJITServer

    /// The raw value actually saved, before any UI normalization.
    static var stored: JITEnablerType? {
        let defaults = LCUtils.appGroupUserDefault
        guard defaults.object(forKey: storageKey) != nil else { return nil }
        return JITEnablerType(rawValue: defaults.integer(forKey: storageKey))
    }

    /// The tool set in Settings. Matches upstream's default
    /// (SideJITServer) when nothing was chosen, and normalizes a
    /// removed/unknown choice so Picker always has a valid tag.
    static var current: JITEnablerType {
        guard let chosen = stored else { return fallback }
        return selectable.contains(chosen) ? chosen : fallback
    }

    /// The app group defaults key the choice is saved under.
    static let storageKey = "LCJITEnablerType"

    /// The tool's name.
    var displayName: String {
        switch self {
        case .StikJIT: "StikDebug"
        case .StikJITLC: "StikDebug (Another LiveContainer/Multitask)"
        case .StosDebug: "StosDebug"
        case .StosDebugLC: "StosDebug (Another LiveContainer/Multitask)"
        case .SideStore: "SideStore"
        case .JITStreamerEBLegacy: "JitStreamer-EB (Relaunch)"
        case .SideJITServer: "SideJITServer/JITStreamer 2.0"
        }
    }

    /// Whether Ncontainer reaches the tool at an address typed into Settings.
    var needsServerAddress: Bool {
        self == .SideJITServer || self == .JITStreamerEBLegacy
    }

    /// An example of the address the tool listens at, as the address field's
    /// placeholder.
    var addressPlaceholder: String {
        self == .SideJITServer ? "http://x.x.x.x:8080" : "http://[fd00::]:9172"
    }
}
