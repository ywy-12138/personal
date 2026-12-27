//
//  AppIconPicker.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Settings > Appearance > NContainer Icon: the alternate icons the build
/// registers under CFBundleAlternateIcons (Scripts/nc/alternate_icons.py
/// copies Resources/AppIcons into the bundle and lists each name, and the
/// asset catalog's AppIconGrey rides along), shown as rounded squares, like Home Screen icons, in a grid.
/// Tapping one switches the Home Screen icon for real through
/// UIApplication.setAlternateIconName; the default icon switches back with
/// nil. The names come from the bundle's own Info.plist, so the picker can
/// only offer icons iOS actually has registered.
struct AppIconPicker: View {
    /// One choice: nil name is the default icon.
    private struct Choice: Identifiable {
        let name: String?
        let title: String
        let image: UIImage?

        var id: String { name ?? "" }
    }

    @State private var currentName = UIApplication.shared.alternateIconName
    @State private var switchingName: String??
    @State private var errorMessage: String?

    private var choices: [Choice] {
        [Choice(name: nil,
                title: "nc.settings.appIcon.default".loc,
                image: Self.primaryIconImage())]
            + Self.alternateIcons().map { name, file in
                Choice(name: name,
                       title: Self.title(for: name),
                       image: file.flatMap { UIImage(named: $0) })
            }
    }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 20)],
                      spacing: 24) {
                ForEach(choices) { choice in
                    Button {
                        switchIcon(to: choice.name)
                    } label: {
                        VStack(spacing: 8) {
                            ZStack(alignment: .bottomTrailing) {
                                iconImage(choice.image)
                                    .frame(width: 64, height: 64)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(
                                                choice.name == currentName
                                                    ? Color.accentColor
                                                    : Color.secondary.opacity(0.25),
                                                lineWidth: choice.name == currentName ? 3 : 1)
                                    }
                                if choice.name == currentName {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(.white, Color.accentColor)
                                        .background(Circle().fill(.background))
                                        .offset(x: 4, y: 4)
                                }
                            }
                            Text(choice.title)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(switchingName != nil)
                    .accessibilityAddTraits(choice.name == currentName ? .isSelected : [])
                }
            }
            .padding(20)

            Text("nc.settings.appIcon.footer".loc)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 20)
                .padding(.bottom, 20)
        }
        .navigationTitle("nc.settings.appIcon".loc)
        .navigationBarTitleDisplayMode(.inline)
        .alert("nc.settings.appIcon.failed".loc,
               isPresented: Binding(get: { errorMessage != nil },
                                    set: { if !$0 { errorMessage = nil } })) {
            Button("lc.common.ok".loc, role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .onAppear {
            currentName = UIApplication.shared.alternateIconName
        }
    }

    @ViewBuilder
    private func iconImage(_ image: UIImage?) -> some View {
        if let image {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            Image(systemName: "app.fill")
                .resizable()
                .scaledToFit()
                .padding(12)
                .foregroundStyle(.secondary)
                .background(Color.secondary.opacity(0.12))
        }
    }

    private func switchIcon(to name: String?) {
        guard name != currentName else { return }
        guard UIApplication.shared.supportsAlternateIcons else {
            errorMessage = "nc.settings.appIcon.unsupported".loc
            return
        }
        switchingName = name
        UIApplication.shared.setAlternateIconName(name) { error in
            Task { @MainActor in
                switchingName = nil
                if let error {
                    errorMessage = error.localizedDescription
                } else {
                    currentName = UIApplication.shared.alternateIconName
                }
            }
        }
    }

    /// The registered alternate icons and a preview file for each, read from
    /// the bundle so the names always match CFBundleAlternateIcons. The
    /// asset catalog registers AppIconGrey under its own name; the loose
    /// PNGs alternate_icons.py copies register as Blue, Gold, and so on.
    private static func alternateIcons() -> [(name: String, file: String?)] {
        let info = Bundle.main.infoDictionary
        var registered: [String: [String: Any]] = [:]
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let icons = info?[key] as? [String: Any]
            let alternates = icons?["CFBundleAlternateIcons"] as? [String: [String: Any]]
            for (name, entry) in alternates ?? [:] where registered[name] == nil {
                registered[name] = entry
            }
        }
        return registered.keys.sorted().map { name in
            let files = registered[name]?["CFBundleIconFiles"] as? [String]
            return (name, files?.first)
        }
    }

    /// The default icon's picture, from the primary icon files the bundle
    /// declares.
    private static func primaryIconImage() -> UIImage? {
        let info = Bundle.main.infoDictionary
        for key in ["CFBundleIcons", "CFBundleIcons~ipad"] {
            let icons = info?[key] as? [String: Any]
            let primary = icons?["CFBundlePrimaryIcon"] as? [String: Any]
            let files = primary?["CFBundleIconFiles"] as? [String]
            if let file = files?.last, let image = UIImage(named: file) {
                return image
            }
        }
        return UIImage(named: "AppIcon")
    }

    private static func title(for name: String) -> String {
        let key = "nc.settings.appIcon.\(name.lowercased())"
        let title = key.loc
        return title == key ? name : title
    }
}
