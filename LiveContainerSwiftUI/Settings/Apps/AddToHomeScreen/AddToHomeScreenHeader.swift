//
//  AddToHomeScreenHeader.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The top of Add to Home Screen's sheet, as in Safari's: the icon the Home
/// Screen will show, with Ncontainer's frame when Frame Shortcut Icons is on,
/// beside the name under it, which the person can change, and the app it
/// opens.
struct AddToHomeScreenHeader: View {
    let app: LCAppModel
    /// The icon's style, as Ncontainer's Home Screen shows it.
    let style: GeneratedIconStyle
    @Binding var name: String

    @ScaledMetric(relativeTo: .body) private var iconSize = SettingsDesign.shortcutIconSize
    /// The icon the web clip gets, drawn once the sheet is up.
    @State private var icon: UIImage?

    var body: some View {
        let appName = app.appInfo.displayName() ?? ""
        HStack(spacing: SettingsDesign.shortcutSpacing) {
            // The icon as drawn for the web clip, over the
            // Home Screen's own meanwhile: the sheet used to
            // open on an empty image and pop the icon in after
            // drawing it synchronously on the main thread.
            ZStack {
                HomeAppIconImage(app: app, isDark: style == .Dark)
                if let icon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFill()
                }
            }
                .frame(width: iconSize, height: iconSize)
                .clipShape(.rect(cornerRadius: iconSize * SettingsDesign.iconCornerRatio))
                .overlay {
                    RoundedRectangle(cornerRadius: iconSize * SettingsDesign.iconCornerRatio)
                        .strokeBorder(.separator, lineWidth: SettingsDesign.iconOutlineWidth)
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: SettingsDesign.subtitleSpacing) {
                TextField("nc.shortcut.name".loc, text: $name, prompt: Text(appName))
                    .submitLabel(.done)
                Text("nc.shortcut.opensIn %@".localizeWithFormat(appName))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: style.rawValue) {
            // Drawn off the main thread, as the desktop draws
            // its icons: IconServices generation (and the frame
            // composite where that is on) is not first-frame work
            // for a sheet sliding up.
            let appInfo = app.appInfo
            let style = style
            let drawn = await Task.detached(priority: .userInitiated) {
                appInfo.generateLiveContainerWrappedIcon(with: style)
            }.value
            guard !Task.isCancelled else {
                return
            }
            icon = drawn
        }
    }
}
