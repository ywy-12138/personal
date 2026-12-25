//
//  NContainerCard.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The card at the top of Settings:
/// one rounded mark carrying an "N", and the NContainer name. It is a plain
/// brand header — certificate and signing status live in their own rows,
/// not tied to a store account.
struct NContainerCard: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        if build.isEmpty || build == version { return version }
        return "\(version) (\(build))"
    }

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: SettingsDesign.headerSpacing))
            : AnyLayout(HStackLayout(spacing: SettingsDesign.cardSpacing))

        layout {
            NContainerMark(size: SettingsDesign.cardMarkSize)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)

            VStack(alignment: .leading, spacing: SettingsDesign.subtitleSpacing) {
                Text("NContainer")
                    .font(.title2)
                    .bold()
                    .foregroundStyle(.primary)

                Text(Self.versionText)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The rounded app mark: the same continuous corner as an icon, a blue
/// gradient and a bold white N, drawn in code so it scales with text size
/// without an image asset.
struct NContainerMark: View {
    let size: CGFloat

    var body: some View {
        let corner = size * HomeDesign.iconCornerFraction
        ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.55, blue: 0.98),
                                Color(red: 0.24, green: 0.34, blue: 0.92)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Text("N")
                .font(.system(size: size * 0.58, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
