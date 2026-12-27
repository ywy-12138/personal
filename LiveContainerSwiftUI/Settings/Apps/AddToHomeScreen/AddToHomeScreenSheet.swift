//
//  AddToHomeScreenSheet.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UniformTypeIdentifiers

/// Add to Home Screen's sheet: first how the icon opens the app, then, once
/// the person taps Add, Safari offering the web clip's profile, in the same
/// sheet. iOS has the person allow the download and install the profile in
/// Settings, so once Safari shows, the sheet closes when Ncontainer goes to
/// the background, as it does on the way there, and isn't left open for the
/// person's return. The form's other way, a shortcut in Shortcuts, saves
/// the icon through the file exporter and copies the same launch link the
/// web clip opens, so both ways open the app the same way.
struct AddToHomeScreenSheet: View {
    let request: AppShortcutRequest

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @State private var options: AppShortcutOptions
    /// The profile Safari offers, once the person has tapped Add.
    @State private var webClipLink: URL?
    @State private var errorMessage: String?
    /// The icon being saved to a file, while the exporter is up.
    @State private var iconDocument: AppShortcutIconDocument?
    @State private var savingIcon = false

    init(request: AppShortcutRequest) {
        self.request = request
        _options = State(initialValue: AppShortcutOptions(app: request.app))
    }

    var body: some View {
        Group {
            if let webClipLink {
                SafariView(url: .constant(webClipLink))
            } else {
                AddToHomeScreenForm(
                    app: request.app, style: request.style, options: $options,
                    add: add, saveIcon: saveIcon, copyLaunchLink: copyLaunchLink
                )
            }
        }
        .fileExporter(
            isPresented: $savingIcon,
            document: iconDocument,
            contentType: .png,
            defaultFilename: iconDocument?.fileName
        ) { result in
            if case .failure(let error) = result,
               (error as? CocoaError)?.code != .userCancelled {
                errorMessage = error.localizedDescription
            }
            iconDocument = nil
        }
        .onChange(of: scenePhase) {
            if scenePhase == .background && webClipLink != nil {
                dismiss()
            }
        }
        .alert(
            "lc.common.error".loc,
            isPresented: Binding<Bool>.isPresented(for: $errorMessage),
            presenting: errorMessage
        ) { _ in
            Button("lc.common.ok".loc) { }
        } message: { message in
            Text(message)
        }
    }

    /// Saves the icon, as the form's Save App Icon does: the same icon the
    /// web clip would get, as a PNG the person files where Shortcuts can
    /// pick it as the shortcut's Home Screen icon.
    private func saveIcon() {
        do {
            iconDocument = try AppShortcuts.iconDocument(for: request.app, options: options, style: request.style)
            savingIcon = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Copies the launch link, as the form's Copy Launch URL does: the same
    /// link the web clip opens, container and `jit=true` included as the
    /// form stands, for a shortcut's Open URL to open.
    private func copyLaunchLink() -> Bool {
        do {
            UIPasteboard.general.string = try AppShortcuts.launchLink(for: request.app, options: options).absoluteString
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    private func add() {
        do {
            webClipLink = try AppShortcuts.webClipLink(for: request.app, options: options, style: request.style)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
