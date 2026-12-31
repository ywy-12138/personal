//
//  HomeCustomizeSheet.swift
//  LiveContainerSwiftUI
//

import CoreImage
import SwiftUI
import UIKit

/// Customize, from edit mode's Edit menu, as iOS's glass panel over the
/// Home Screen -- the sheet's own system glass, one layer, with nothing
/// drawn behind the content: the title between the sun button, which
/// dims the wallpaper in Dark Mode, and the large-icons button, which
/// takes the names away and grows the icons; the four icon styles with a
/// preview of each -- Default in colour, Dark on black, Clear as glass,
/// Tinted in a chosen colour -- and, under the style chosen, its own
/// options as iOS sets them: none under Default, Always/Automatic under
/// Dark, Light/Dark/Automatic under Clear, and under Tinted its hue and
/// strength sliders, the most-transparent, wallpaper-colour and
/// eyedropper buttons, and Light/Dark/Automatic. Every choice saves as
/// it is made and the icons behind the panel take it at once, as on iOS;
/// the Home Screen above the panel stays tappable while it stands, and
/// swiping the panel away closes it, back in edit mode.
struct HomeCustomizeSheet: View {
    @AppStorage(HomeIconStyleChoice.storageKey, store: LCUtils.appGroupUserDefault) private var iconStyle = HomeIconStyleChoice.standard
    @AppStorage(HomeIconStyleMode.storageKey, store: LCUtils.appGroupUserDefault) private var iconStyleMode = HomeIconStyleMode.automatic
    @AppStorage(HomeIconShadeMode.clearStorageKey, store: LCUtils.appGroupUserDefault) private var clearShade = HomeIconShadeMode.automatic
    @AppStorage(HomeIconShadeMode.tintedStorageKey, store: LCUtils.appGroupUserDefault) private var tintedShade = HomeIconShadeMode.automatic
    @AppStorage(HomeIconTint.hueStorageKey, store: LCUtils.appGroupUserDefault) private var tintHue = HomeIconTint.defaultHue
    @AppStorage(HomeIconTint.intensityStorageKey, store: LCUtils.appGroupUserDefault) private var tintIntensity = HomeIconTint.defaultIntensity
    @AppStorage(HomeIconStyleChoice.hideLabelsKey, store: LCUtils.appGroupUserDefault) private var hideIconLabels = false
    @Environment(WallpaperStore.self) private var wallpaper
    /// Whether the eyedropper's colour picker is up.
    @State private var isPickingColour = false
    @Environment(SystemAppearance.self) private var system

    var body: some View {
        VStack(spacing: 18) {
            header
            styles
            options
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // No glass of our own and no presentation background: a
        // partial-height sheet already stands on the system's inset
        // Liquid Glass, so the panel is that one layer, as iOS's is.
        // Drawing a glass panel inside the sheet stacked a second layer
        // over it. The Home Screen above the sheet still shows and takes
        // each choice as it is made. The panel is as tall as the chosen
        // style's options need, and grows or shrinks with the choice.
        .presentationDragIndicator(.hidden)
        .presentationDetents([.height(panelHeight)])
        // The Home Screen behind stays live, as iOS's panel
        // leaves it: icons take each choice as it is made and
        // stay tappable above the panel.
        .presentationBackgroundInteraction(.enabled)
        // Sliders and buttons win over the sheet's own drag.
        .presentationContentInteraction(.scrolls)
        .sheet(isPresented: $isPickingColour) {
            ColorPicker(selection: pickedColour, supportsOpacity: false) {
                Text("nc.home.customize.iconStyle.tintPick".loc)
            }
            .padding(20)
            .presentationDetents([.medium])
            .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            .presentationContentInteraction(.scrolls)
        }
    }

    /// How tall the panel stands for the style chosen: Default has no
    /// options under it, Dark and Clear their capsule, and Tinted its
    /// sliders and buttons over its capsule.
    private var panelHeight: Double {
        switch iconStyle {
        case .standard:
            204
        case .dark, .clear:
            264
        case .tinted:
            404
        }
    }

    /// The sun button, the title and the large-icons button, as iOS sets
    /// them across the panel's top.
    private var header: some View {
        HStack {
            dimmingButton
            Spacer()
            Text("nc.home.customize".loc)
                .font(.system(size: 17, weight: .semibold))
            Spacer()
            labelsButton
        }
    }

    /// The sun at the panel's top left: whether the wallpaper dims in
    /// Dark Mode, the same choice Settings > Wallpaper offers, where iOS
    /// puts it in Customize. Filled while the wallpaper dims, slashed
    /// while it stands as it is.
    private var dimmingButton: some View {
        Button {
            withAnimation(.snappy) {
                wallpaper.dimsInDarkMode.toggle()
            }
        } label: {
            Image(systemName: "sun.max.fill")
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .overlay {
                    if !wallpaper.dimsInDarkMode {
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
        .accessibilityLabel("zc.settings.wallpaper.dim".loc)
        .accessibilityAddTraits(wallpaper.dimsInDarkMode ? .isSelected : [])
    }

    /// The large-icons switch at the panel's top right: the words under
    /// the icons go and the icons, folders and widgets grow by 76/64
    /// where they stand, as iOS's does. Slashed and filled while it is
    /// on, as a switch that has taken the words away.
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
    /// it would draw with its own options -- Dark always dark so it
    /// previews dark in Light Mode, Default in colour in Dark Mode,
    /// Clear and Tinted in the shade and colour chosen for them. The
    /// Sources artwork, not Settings': its colour is what Default and
    /// Dark have to show, where the grey gears read near-alike in every
    /// style.
    private func preview(of choice: HomeIconStyleChoice) -> some View {
        let effective = HomeIconEffectiveStyle.resolve(choice: choice, mode: .always,
                                                       clearShade: clearShade, tintedShade: tintedShade,
                                                       tintHue: tintHue, tintIntensity: tintIntensity,
                                                       systemIsDark: system.isDark)
        return HomeSourcesArtwork(size: 58, cornerRadius: 15)
            .environment(\.prefersDarkAppIcons, effective.isDarkArtwork)
            .homeIconStyleTreatment(cornerRadius: 15, style: effective)
    }

    /// The chosen style's own options under the previews, as iOS sets
    /// them: none for Default, Always/Automatic for Dark,
    /// Light/Dark/Automatic for Clear, and Tinted's colour controls over
    /// its Light/Dark/Automatic.
    @ViewBuilder
    private var options: some View {
        switch iconStyle {
        case .standard:
            EmptyView()
        case .dark:
            capsule(HomeIconStyleMode.allCases, selection: $iconStyleMode) { $0.title }
        case .clear:
            capsule(HomeIconShadeMode.allCases, selection: $clearShade) { $0.title }
        case .tinted:
            VStack(spacing: 14) {
                tintControls
                capsule(HomeIconShadeMode.allCases, selection: $tintedShade) { $0.title }
            }
        }
    }

    /// A capsule of choices under the previews, the chosen one standing
    /// on its own pill.
    private func capsule<Choice: Hashable & Identifiable>(
        _ choices: [Choice],
        selection: Binding<Choice>,
        title: @escaping (Choice) -> String
    ) -> some View {
        HStack(spacing: 4) {
            ForEach(choices) { choice in
                Button {
                    withAnimation(.snappy) {
                        selection.wrappedValue = choice
                    }
                } label: {
                    Text(title(choice))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 40)
                        .background {
                            if selection.wrappedValue == choice {
                                Capsule()
                                    .fill(Color(uiColor: .systemBackground))
                                    .shadow(color: .black.opacity(0.12), radius: 4, y: 1)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title(choice))
                .accessibilityAddTraits(selection.wrappedValue == choice ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Color.primary.opacity(0.08), in: .capsule)
    }

    /// Tinted's colour: the hue slider over the strength slider, and
    /// under them the most-transparent, wallpaper-colour and eyedropper
    /// buttons, as iOS sets them. The icons behind the panel take the
    /// colour as the sliders move.
    private var tintControls: some View {
        VStack(spacing: 10) {
            Slider(value: $tintHue, in: 0...1)
                .tint(Color(hue: tintHue, saturation: 0.85, brightness: 0.9))
                .accessibilityLabel("nc.home.customize.iconStyle.tintHue".loc)
            Slider(value: $tintIntensity, in: 0...1)
                .tint(Color(hue: tintHue, saturation: tintIntensity * 0.7, brightness: 0.95 - tintIntensity * 0.3))
                .accessibilityLabel("nc.home.customize.iconStyle.tintIntensity".loc)
            HStack(spacing: 16) {
                tintButton("circle.dashed", label: "nc.home.customize.iconStyle.tintTransparent".loc) {
                    // The most transparent the tint goes: no strength,
                    // the hue kept for when it is raised again.
                    tintIntensity = 0
                }
                tintButton("photo", label: "nc.home.customize.iconStyle.tintWallpaper".loc) {
                    takeWallpaperColour()
                }
                tintButton("eyedropper", label: "nc.home.customize.iconStyle.tintPick".loc) {
                    isPickingColour = true
                }
            }
            // The three round glass buttons fuse as one
            // material where they stand near each other.
            .homeGlassContainer(spacing: 24)
        }
    }

    /// One of Tinted's round buttons.
    private func tintButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy) {
                action()
            }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 40, height: 40)
                .homeGlass(.circle, isInteractive: true)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityLabel(label)
    }

    /// The eyedropper's colour, the sliders' hue and strength as one
    /// colour and back: picking a colour sets the hue and the strength
    /// its saturation asks for.
    private var pickedColour: Binding<Color> {
        Binding {
            Color(hue: tintHue, saturation: tintIntensity * 0.7, brightness: 0.95 - tintIntensity * 0.3)
        } set: { colour in
            var hue: CGFloat = 0
            var saturation: CGFloat = 0
            UIColor(colour).getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
            tintHue = Double(hue)
            tintIntensity = min(max(Double(saturation) / 0.7, 0), 1)
        }
    }

    /// Takes the wallpaper's own colour for the tint, as iOS's
    /// wallpaper-colour button does: the picture's average colour sets
    /// the hue, and its saturation the strength.
    private func takeWallpaperColour() {
        guard let image = wallpaper.image else {
            return
        }
        // The average is rendered off the main thread: a fresh
        // CIContext and a full-size area average stood in the tap's
        // own frame, over the sheet's animation.
        Task { @MainActor in
            let taken = await Task.detached(priority: .userInitiated) { () -> (hue: Double, intensity: Double)? in
                guard let input = CIImage(image: image),
                      let filter = CIFilter(name: "CIAreaAverage", parameters: [
                          kCIInputImageKey: input,
                          kCIInputExtentKey: CIVector(cgRect: input.extent),
                      ]),
                      let output = filter.outputImage else {
                    return nil
                }
                var pixel: [UInt8] = [0, 0, 0, 0]
                CIContext().render(output, toBitmap: &pixel, rowBytes: 4,
                                   bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                   format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
                var hue: CGFloat = 0
                var saturation: CGFloat = 0
                UIColor(red: Double(pixel[0]) / 255, green: Double(pixel[1]) / 255,
                        blue: Double(pixel[2]) / 255, alpha: 1)
                    .getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
                return (Double(hue), min(max(Double(saturation) / 0.7, 0.15), 1))
            }.value
            guard let taken else { return }
            withAnimation(.snappy) {
                tintHue = taken.hue
                tintIntensity = taken.intensity
            }
        }
    }
}
