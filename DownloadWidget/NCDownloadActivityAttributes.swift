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
    }

    /// The app being brought in, as the source names it.
    var appName: String
    /// Its bundle identifier, which is also the job's identity in the queue.
    var bundleID: String
    /// The version the source offered, when it said.
    var version: String?
}
