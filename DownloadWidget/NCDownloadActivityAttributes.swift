//
//  NCDownloadActivityAttributes.swift
//  DownloadWidget
//
//  The one Live Activity type for a source download. This file is compiled
//  into both DownloadWidget (which draws it) and LiveContainerSwiftUI (which
//  starts and updates it) -- see the explicit PBXBuildFile in
//  LiveContainerSwiftUI's Sources phase -- so the attributes type the app
//  requests is the type the widget renders, not a copy that merely looks
//  the same.
//

import ActivityKit
import Foundation

/// One app-source download, from enqueue to installed/failed/cancelled.
/// A job gets its own activity: several source downloads run in parallel,
/// and iOS stacks their activities on the Lock Screen and picks the most
/// relevant one for the Dynamic Island.
struct NCDownloadActivityAttributes: ActivityAttributes {
    /// What changes while the download runs.
    struct ContentState: Codable, Hashable {
        /// Where the job stands.
        enum Phase: String, Codable, Hashable {
            case downloading
            /// IPA on disk, waiting for the serial install turn.
            case waiting
            /// Unpacking/signing/replacing.
            case installing
            case done
            case failed
            case cancelled
        }

        var phase: Phase
        /// Download fraction, 0 to 1. Meaningful while downloading; 1 after.
        var progress: Double
        /// Bytes so far, and the total when the server said (0 when unknown).
        var downloadedBytes: Int64
        var totalBytes: Int64
        /// The download task is suspended by the person, not cancelled.
        var isPaused: Bool
        /// The app's icon has landed in the shared container (see
        /// `iconFileName`); flipping this is what redraws the island
        /// with the icon once the fetch behind it finishes.
        var iconReady: Bool = false
    }

    /// The app being brought in, as the source names it.
    var appName: String
    /// Its bundle identifier, which is also the job's identity in the queue.
    var bundleID: String
    /// The version the source offered, when it said.
    var version: String?
    /// File name (in the app group's `DownloadIcons` folder) the app
    /// writes the source's icon to for the island's leading side.
    /// Nil when the source offered no icon; the app's initial stands
    /// in until `ContentState.iconReady` says the file is there.
    var iconFileName: String?
    /// The app group the app actually resolved and wrote the icon
    /// into, as the installer signed it. This cannot be a constant
    /// either side guesses: the entitlements carry the bare
    /// `group.com.kdt.ncontainer.shared`, but AltStore/SideStore
    /// append the signing team when they install, so on device the
    /// entitled group is `group.com.kdt.ncontainer.shared.<team>`
    /// and the bare name resolves to no container at all -- which
    /// is why the island used to fall back to the app's initial
    /// even though the source list drew the icon fine. The app is
    /// the side that can ask (its team, its entitled groups), so it
    /// resolves the group once, writes there, and names it here;
    /// the widget only ever opens the group it is told. Nil when
    /// no shared container could be resolved, and then there is
    /// no icon file either.
    var iconGroupID: String?
}

/// Where a download's icon file lives, named once for both sides:
/// the app writes it, the widget reads it, and neither spells the
/// folder or the base group name on its own. Compiled into both
/// targets with the attributes above.
enum NCDownloadIconStore {
    /// Ncontainer's own app group as the entitlements spell it,
    /// before an installer appends the signing team.
    static let baseGroupID = "group.com.kdt.ncontainer.shared"
    static let folderName = "DownloadIcons"

    static func fileName(for bundleID: String) -> String {
        bundleID.replacingOccurrences(of: "/", with: "_") + ".png"
    }

    /// The icon file inside `groupID`'s container, or nil when
    /// this process is not entitled to that group (the system
    /// gives no container for a group the signature does not
    /// carry, which is also how the app probes its candidates).
    static func iconURL(groupID: String, fileName: String) -> URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appending(path: folderName, directoryHint: .isDirectory)
            .appending(path: fileName)
    }
}
