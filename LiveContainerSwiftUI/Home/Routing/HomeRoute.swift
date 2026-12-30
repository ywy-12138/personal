//
//  HomeRoute.swift
//  LiveContainerSwiftUI
//

import Foundation

/// Where a URL the app was opened with goes. HomeRouter reads it with
/// `init(url:)` and sends it on; the root view can also follow it, for example
/// by showing the screen it concerns.
enum HomeRoute: Equatable {
    /// Brings up the app's own screens and nothing else, as
    /// `ncontainer-launch?bundle-name=ui` asks, or an app link that names
    /// nothing to do.
    case home

    /// Installs, launches or opens something in an app, which
    /// AppLaunchCoordinator does.
    case app(AppLink)

    /// Stores a signing certificate, from `certificate?cert=&password=`, once
    /// the person says to use it.
    case certificate(CertificateLink)

    /// Stores the signing certificate in a .p12 (or .pfx) file the app was
    /// asked to open, once the person types its password and says to use it.
    case certificateFile(URL)

    /// Adds the AltStore source at this address to App Sources, from
    /// `livecontainer://source?url=<percent-encoded URL>`, the form
    /// official LiveContainer's built-in source manager registers and
    /// source pages link to. The address is nil when the link names
    /// none, which still brings App Sources up, as official switching
    /// to its Sources tab does. Official adds without asking; here the
    /// person confirms first, since any page can open the link and a
    /// source decides what the catalogue offers to install.
    case source(String?)


    /// Reads the route from a URL the app was opened with, either a link
    /// with its own scheme or a file it was asked to open. Returns nil for
    /// URLs the app doesn't handle.
    init?(url: URL) {
        // Any other file the app is asked to open is taken for an IPA.
        if url.isFileURL, Self.certificateFileExtensions.contains(url.pathExtension.lowercased()) {
            self = .certificateFile(url)
            return
        }
        if let link = AppLink(url: url) {
            self = .app(link)
            return
        }
        switch url.host?.lowercased() {
        case "ncontainer-launch", "livecontainer-launch", "install", "open-web-page", "open-url":
            self = .home
        case "certificate":
            guard let link = CertificateLink(url: url) else {
                return nil
            }
            self = .certificate(link)
        case "source":
            // The host is App Sources' own, as official's source
            // manager registers it, so the link is claimed here even
            // with no address to add: it never falls through to an
            // add-on handler registered for the same host.
            let queryItems = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let address = queryItems.last(where: { $0.name == "url" })?.value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self = .source(address?.isEmpty == false ? address : nil)
        default:
            return nil
        }
    }

    /// The extensions of the PKCS #12 files a certificate comes in.
    private static let certificateFileExtensions: Set<String> = ["p12", "pfx"]

}
