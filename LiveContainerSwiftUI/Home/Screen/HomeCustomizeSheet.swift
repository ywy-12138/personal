//
//  HomeCustomizeSheet.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Customize, from edit mode's Edit menu, as iOS's glass panel over the
/// Home Screen -- the sheet's own system glass, one layer, with nothing
/// drawn behind the content: the title between a brightness button, which
/// picks the app theme as Customize always has here, and the no-labels
/// button; the four icon styles with a preview of each -- Default in
/// colour, Dark on black,
/// Clear as glass, Tinted in grey-blue -- and Always/Automatic in a capsule
/// under them. Every choice saves as it is made and the icons behind the
/// panel take it at once, as on iOS; swiping the panel away or tapping the
/// Home Screen above it closes it, back in edit mode.
struct HomeCustomizeSheet: View {
    @AppStorage(AppAppearance.storageKey, store: LCUtils.appGroupUserDefault) private var appearance = AppAppearance.automatic
    @AppStorage(HomeIconStyleChoice.storageKey, store: LCUtils.appGroupUserDefault) private var iconStyle = HomeIconStyleChoice.standard
    @AppStorage(HomeIconStyleMode.storageKey, store: LCUtils.appGroupUserDefault) private var iconStyleMode = HomeIconStyleMode.automatic
    @AppStorage(HomeIconStyleChoice.hideLabelsKey, store: LCUtils.appGroupUserDefault) private var hideIconLabels = false
    @Environment(SystemAppearance.self) private var system

    var body: some View {
        VStack(spacing: 18) {
            header
            styles
            modeCapsule
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // No glass of our own and no presentation background: a
        // partial-height sheet already stands on the system's inset
        // Liquid Glass, so the panel is that one layer, as iOS's is.
        // Drawing a glass panel inside the sheet stacked a second layer
        // over it. The Home Screen above the sheet still shows and takes
        // each choice as it is made.
        .presentationDragIndicator(.hidden)
        .presentationDetents([.height(264)])
    }

    /// The brightness button, the title and the no-labels button, as iOS
    /// sets them across the panel's top.
    private var header: some View {
        HStack {
            brightnessMenu
            Spacer()
            Text("nc.home.customize".loc)
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            labelsButton
        }
    }

    /// The app theme -- Automatic, Light or Dark, as Settings > Appearance
    /// has it -- behind the brightness button at the panel's top left, the
    /// choice Customize made before it offered the icon styles. The symbol
    /// is the appearance showing: the sun in Light Mode, the moon in Dark.
    private var brightnessMenu: some View {
        Menu {
            ForEach(AppAppearance.allCases) { choice in
                Button {
                    appearance = choice
                } label: {
                    if appearance == choice {
                        Label(choice.title, systemImage: "checkmark")
                    } else {
                        Text(choice.title)
                    }
                }
            }
        } label: {
            Image(systemName: system.isDark ? "moon.fill" : "sun.max.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .homeGlass(.circle, isInteractive: true)
                .contentShape(.circle)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel("nc.settings.appearance.theme".loc)
        .accessibilityValue(appearance.title)
    }

    /// The no-labels switch at the panel's top right: the words under the
    /// icons go, the icons keep their places. Slashed and filled while it
    /// is on, as a switch that has taken the words away.
    private var labelsButton: some View {
        Button {
            withAnimation(.snappy) {
                hideIconLabels.toggle()
            }
        } label: {
            Image(systemName: "textformat")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .overlay {
                    if hideIconLabels {
                        Capsule()
                            .fill(.primary)
                            .frame(width: 26, height: 2.5)
                            .rotationEffect(.degrees(-45))
                    }
                }
                .homeGlass(.circle, isInteractive: true)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel("nc.home.customize.iconStyle.hideLabels".loc)
        .accessibilityAddTraits(hideIconLabels ? .isSelected : [])
    }

    /// The four styles, each previewed on the Sources artwork in that
    /// style -- its colour, its black, its glass, its tint -- with its name
    /// under it and a ring around the one chosen.
    private var styles: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(HomeIconStyleChoice.allCases) { choice in
                Button {
                    withAnimation(.snappy) {
                        iconStyle = choice
                    }
                } label: {
                    VStack(spacing: 8) {
                        preview(of: choice)
                            .frame(width: 68, height: 68)
                            .overlay {
                                if iconStyle == choice {
                                    RoundedRectangle(cornerRadius: 19, style: .continuous)
                                        .strokeBorder(.primary, lineWidth: 2.5)
                                }
                            }
                        Text(choice.title)
                            .font(.system(size: 13, weight: iconStyle == choice ? .semibold : .regular))
                            .foregroundStyle(iconStyle == choice ? .primary : .secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(choice.title)
                .accessibilityAddTraits(iconStyle == choice ? .isSelected : [])
            }
        }
    }

    /// One style's preview: the Sources tile in that style, resolved as
    /// Always so Dark previews dark in Light Mode and Default in colour in
    /// Dark Mode, with Clear and Tinted in the shade showing. The Sources
    /// artwork, not Settings': its colour is what Default and Dark have
    /// to show, where the grey gears read near-alike in every style.
    private func preview(of choice: HomeIconStyleChoice) -> some View {
        let effective = HomeIconEffectiveStyle.resolve(choice: choice, mode: .always, systemIsDark: system.isDark)
        return HomeSourcesArtwork(size: 58, cornerRadius: 15)
            .environment(\.prefersDarkAppIcons, effective.isDarkArtwork)
            .homeIconStyleTreatment(cornerRadius: 15, style: effective)
    }

    /// Always/Automatic, the capsule under the previews: the chosen style
    /// standing as it is, or following Light and Dark Mode.
    private var modeCapsule: some View {
        HStack(spacing: 4) {
            ForEach(HomeIconStyleMode.allCases) { mode in
                Button {
                    withAnimation(.snappy) {
                        iconStyleMode = mode
                    }
                } label: {
                    Text(mode.title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background {
                            if iconStyleMode == mode {
                                Capsule()
                                    .fill(Color(uiColor: .systemBackground))
                                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(mode.title)
                .accessibilityAddTraits(iconStyleMode == mode ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.primary.opacity(0.08), in: .capsule)
    }
}
