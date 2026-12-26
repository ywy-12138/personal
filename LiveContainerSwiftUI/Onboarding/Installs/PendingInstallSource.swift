//
//  PendingInstallSource.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Where an app waiting in PendingInstallQueue came from.
enum PendingInstallSource: Equatable {
    /// An install link's web address.
    case link(URL)

    /// An IPA opened with Ncontainer or shared to it. It may need a bookmark
    /// or security-scoped access to read, which the install takes care of.
    case openedFile(URL)

    /// An IPA picked in Files, which Files copied for Ncontainer.
    case pickedFile(URL)


    /// Whether the IPA is a copy of the app's own, which it deletes once
    /// installed. A downloaded link's copy is, and so is Files' copy.
    var isOwnCopy: Bool {
        switch self {
        case .link, .pickedFile:
            true
        case .openedFile:
            false
        }
    }

    /// What to call the app until it's installed and its own name is
    /// known: the IPA's file name, or for a link, where it comes from when
    /// the link doesn't name the IPA. A link to this iPhone says so
    /// instead.
    var name: String {
        switch self {
        case .link(let url):
            if Self.isLocal(url) {
                "nc.install.fromThisDevice".loc
            } else if Self.isIPA(url) {
                url.deletingPathExtension().lastPathComponent
            } else {
                url.host ?? url.absoluteString
            }
        case .openedFile(let url), .pickedFile(let url):
            url.deletingPathExtension().lastPathComponent
        }
    }

    /// The name to save a link's download under: its own when it names an
    /// IPA and can only name a file in the app's folder, or a stand-in,
    /// since the install reads the file whatever it's called. The address's
    /// last path component is percent-decoded, so `..%2F..%2Fx.ipa` reads as
    /// `../../x.ipa` and gets the stand-in.
    static func downloadName(for url: URL) -> String {
        let name = url.lastPathComponent
        return isFileName(name) && isIPA(url) ? name : "App.ipa"
    }

    /// Whether a name read from an address or a record names a file right
    /// inside a folder and nothing else: a single path component that isn't
    /// empty, doesn't start with a dot (which also rules out `.` and `..`),
    /// holds no NUL, and fits the file system's 255 bytes.
    static func isFileName(_ name: String) -> Bool {
        !name.isEmpty
            && !name.hasPrefix(".")
            && !name.contains("/")
            && !name.contains("\0")
            && name.utf8.count <= 255
    }

    private static func isIPA(_ url: URL) -> Bool {
        ["ipa", "tipa"].contains(url.pathExtension.lowercased())
    }

    /// Whether a link points at this iPhone, as one-time local links do.
    private static func isLocal(_ url: URL) -> Bool {
        ["127.0.0.1", "localhost", "::1"].contains(url.host?.lowercased() ?? "")
    }
}
