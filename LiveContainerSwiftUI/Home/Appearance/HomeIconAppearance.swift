//
//  HomeIconAppearance.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// How Home Screen icons and widgets draw, chosen in edit mode's Customize
/// panel as on iOS: Default in colour, Dark on black, Clear as glass, or
/// Tinted in a chosen colour. The choice is saved in the app group's
/// defaults, beside the app theme, and AppIconAppearance resolves it
/// against Always/Automatic and Light or Dark Mode for every icon and
/// widget view under it, so the four styles are the one choice everywhere
/// on the Home Screen, as iOS's are.
enum HomeIconStyleChoice: String, CaseIterable, Identifiable {
    /// The artwork as the app drew it.
    case standard = "default"
    /// The artwork's dark version, on its black ground.
    case dark
    /// The artwork ghosted over clear glass, the wallpaper through it.
    case clear
    /// The artwork in one grey-blue tint.
    case tinted

    /// The defaults key the choice is saved under, in the app group's defaults.
    static let storageKey = "NCIconStyle"
    /// The defaults key for Customize's no-labels switch, in the same defaults.
    static let hideLabelsKey = "NCIconHideLabels"

    var id: Self {
        self
    }

    /// The choice's name in Customize, under its preview.
    var title: String {
        switch self {
        case .standard:
            "nc.home.customize.iconStyle.default".loc
        case .dark:
            "nc.home.customize.iconStyle.dark".loc
        case .clear:
            "nc.home.customize.iconStyle.clear".loc
        case .tinted:
            "nc.home.customize.iconStyle.tinted".loc
        }
    }
}

/// Whether Customize's style stands as chosen, or follows Light and Dark
/// Mode, the Always/Automatic capsule under the previews as on iOS.
enum HomeIconStyleMode: String, CaseIterable, Identifiable {
    /// The chosen style whatever the appearance: Dark stays dark in Light
    /// Mode, Default stays in colour in Dark Mode.
    case always
    /// The style follows the appearance: Default and Dark swap with Light
    /// and Dark Mode, and Clear and Tinted take their light or dark shade.
    case automatic

    /// The defaults key the setting is saved under, in the app group's defaults.
    static let storageKey = "NCIconStyleMode"

    var id: Self {
        self
    }

    /// The setting's name in Customize's capsule.
    var title: String {
        switch self {
        case .always:
            "nc.home.customize.iconStyle.always".loc
        case .automatic:
            "nc.home.customize.iconStyle.automatic".loc
        }
    }
}

/// Which shade Clear or Tinted draws in, the Light/Dark/Automatic capsule
/// Customize shows under those styles as on iOS. Each style keeps its own
/// choice, as iOS keeps them.
enum HomeIconShadeMode: String, CaseIterable, Identifiable {
    /// The light shade whatever the appearance.
    case light
    /// The dark shade whatever the appearance.
    case dark
    /// The shade follows Light and Dark Mode.
    case automatic

    /// The defaults key Clear's choice is saved under, in the app group's defaults.
    static let clearStorageKey = "NCIconClearShade"
    /// The defaults key Tinted's choice is saved under, in the same defaults.
    static let tintedStorageKey = "NCIconTintedShade"

    var id: Self {
        self
    }

    /// The setting's name in Customize's capsule, as Settings > Appearance
    /// names the same three.
    var title: String {
        switch self {
        case .light:
            AppAppearance.light.title
        case .dark:
            AppAppearance.dark.title
        case .automatic:
            AppAppearance.automatic.title
        }
    }

    /// Whether the dark shade draws, against the appearance showing.
    func isDark(systemIsDark: Bool) -> Bool {
        switch self {
        case .light:
            false
        case .dark:
            true
        case .automatic:
            systemIsDark
        }
    }
}

/// Tinted's colour, as Customize's two sliders set it: the hue around the
/// colour wheel and how strong the tint is, saved in the app group's
/// defaults beside the style itself. The defaults are the grey-blue
/// Tinted drew in before it could be chosen.
enum HomeIconTint {
    /// The defaults key the hue is saved under, 0 to 1 around the wheel.
    static let hueStorageKey = "NCIconTintHue"
    /// The defaults key the strength is saved under, 0 to 1.
    static let intensityStorageKey = "NCIconTintIntensity"
    /// The hue Tinted starts in, the grey-blue's.
    static let defaultHue = 0.583
    /// The strength Tinted starts at, the grey-blue's.
    static let defaultIntensity = 0.5
}

/// The icon style as it draws right now: the choice and Always/Automatic
/// resolved against Light or Dark Mode. `kind` is never a choice Automatic
/// has swapped away -- Default in Dark Mode resolves to Dark, Dark in Light
/// Mode to Default -- and `isDarkArtwork` says which of the artwork's own
/// versions to draw under it. Clear and Tinted keep their kind in both
/// appearances and take the shade of the one showing, as iOS's do, so their
/// artwork follows the appearance even on Always.
struct HomeIconEffectiveStyle: Equatable {
    /// The style drawing: Default, Dark, Clear or Tinted.
    let kind: HomeIconStyleChoice
    /// Whether the artwork's dark version draws under the style.
    let isDarkArtwork: Bool
    /// Tinted's hue, 0 to 1 around the colour wheel.
    var tintHue = HomeIconTint.defaultHue
    /// How strong Tinted's colour is, 0 for the most transparent to 1.
    var tintIntensity = HomeIconTint.defaultIntensity

    /// Default in colour, the style before any choice is made.
    static let standard = HomeIconEffectiveStyle(kind: .standard, isDarkArtwork: false)

    /// Resolves a choice against its own options and the appearance, as
    /// iOS's Customize sets them: Default stands in colour with no option
    /// under it, Dark takes Always/Automatic, and Clear and Tinted take
    /// Light/Dark/Automatic for their shade.
    static func resolve(choice: HomeIconStyleChoice,
                        mode: HomeIconStyleMode,
                        clearShade: HomeIconShadeMode = .automatic,
                        tintedShade: HomeIconShadeMode = .automatic,
                        tintHue: Double = HomeIconTint.defaultHue,
                        tintIntensity: Double = HomeIconTint.defaultIntensity,
                        systemIsDark: Bool) -> HomeIconEffectiveStyle {
        switch choice {
        case .standard:
            return HomeIconEffectiveStyle(kind: .standard, isDarkArtwork: false,
                                          tintHue: tintHue, tintIntensity: tintIntensity)
        case .dark:
            // On Automatic Dark follows the appearance, in colour in Light
            // Mode; on Always the dark artwork stands.
            let dark = mode == .always || systemIsDark
            return HomeIconEffectiveStyle(kind: dark ? .dark : .standard, isDarkArtwork: dark,
                                          tintHue: tintHue, tintIntensity: tintIntensity)
        case .clear:
            return HomeIconEffectiveStyle(kind: .clear,
                                          isDarkArtwork: clearShade.isDark(systemIsDark: systemIsDark),
                                          tintHue: tintHue, tintIntensity: tintIntensity)
        case .tinted:
            return HomeIconEffectiveStyle(kind: .tinted,
                                          isDarkArtwork: tintedShade.isDark(systemIsDark: systemIsDark),
                                          tintHue: tintHue, tintIntensity: tintIntensity)
        }
    }

    /// The colour Tinted draws in: the chosen hue, as saturated and as
    /// deep as the strength asks. At the starting strength it is the
    /// grey-blue Tinted always drew in; at no strength it is a pale grey
    /// of the hue, the most transparent the tint goes.
    var tint: Color {
        Color(hue: tintHue,
              saturation: tintIntensity * 0.7,
              brightness: 0.95 - tintIntensity * 0.3)
    }

    /// The same tint for UIKit's glass, which takes a `UIColor`.
    var tintUIColor: UIColor {
        UIColor(hue: tintHue,
                saturation: tintIntensity * 0.7,
                brightness: 0.95 - tintIntensity * 0.3,
                alpha: 1)
    }

    /// How much of the tint the glass under a Tinted tile takes, from a
    /// whisper at no strength to the full tinted glass at full strength.
    var tintGlassOpacity: Double {
        HomeWidgetDesign.tintedGlassTintOpacity * (0.25 + tintIntensity * 0.75)
    }

    /// The colour scheme a widget's content draws in under this style.
    /// Default and Dark have already resolved against Always/Automatic,
    /// so their artwork answer is the scheme: Default light, Dark dark,
    /// whichever mode the phone is in. Clear keeps the appearance it
    /// resolved in, its ghosted content dark over light glass and light
    /// over dark. Tinted stands on its dark tinted glass in either
    /// appearance, as iOS's tinted widgets do, so its content is the
    /// dark version's, coloured by the tint.
    var widgetColorScheme: ColorScheme {
        kind == .tinted || isDarkArtwork ? .dark : .light
    }
}

/// Draws an icon's artwork in the resolved style: as it is for Default and
/// Dark (the dark version is the artwork's own, chosen before this), ghosted
/// in grey over clear glass for Clear, and in the one tint for Tinted. A
/// guest app's icon is one raster tile with no glyph layer to lift out, so
/// Clear and Tinted work on the tile's own greys -- desaturated, then
/// translucent over glass or coloured by the tint -- which is how the tile
/// itself can take the material. Applied where the artwork has its frame:
/// the pages, the dock, a folder's small icons, Settings and Sources, so
/// every place an icon stands takes the style, and nowhere else (Settings'
/// own app list keeps the artwork as it is).
struct HomeIconStyleTreatment: ViewModifier {
    /// The icon's corner radius, for the glass and the tint's outline.
    let cornerRadius: Double
    /// The style to draw in, or nil for the window's resolved style.
    /// Customize's previews name each style in turn, whatever is chosen.
    var explicitStyle: HomeIconEffectiveStyle?

    @Environment(\.homeIconStyle) private var environmentStyle

    private var style: HomeIconEffectiveStyle {
        explicitStyle ?? environmentStyle
    }

    func body(content: Content) -> some View {
        switch style.kind {
        case .standard, .dark:
            content
        case .clear:
            content
                .saturation(0)
                .contrast(1.12)
                .brightness(style.isDarkArtwork ? 0.04 : -0.04)
                .opacity(0.5)
                .background {
                    clearTile
                }
                .overlay {
                    rim
                }
        case .tinted:
            content
                .saturation(0)
                .contrast(1.05)
                .overlay {
                    // The tint takes the tile's greys as its shades: the
                    // blend keeps the artwork's luminance and gives it
                    // the tint's hue, then a little black deepens it in
                    // Dark Mode as iOS's tinted ground does.
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(style.tint)
                        .blendMode(.color)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.black.opacity(style.isDarkArtwork ? 0.30 : 0.10))
                }
                .compositingGroup()
                .clipShape(.rect(cornerRadius: cornerRadius))
                .overlay {
                    rim
                }
        }
    }

    /// The clear glass behind a Clear icon, the wallpaper showing through
    /// it: UIKit's glass on iOS 26, as a folder's is, so it tilts as one
    /// with the icon as it jiggles where SwiftUI's glass is drawn as the
    /// upright box around a tilted shape; before that, and with Liquid
    /// Glass off, a thin material under the same rim.
    @ViewBuilder
    private var clearTile: some View {
        HomeStyleGlass(cornerRadius: cornerRadius, isDark: style.isDarkArtwork)
    }

    /// The light line inside a Clear or Tinted icon's edge, which keeps
    /// its outline in sight over a bright wallpaper.
    private var rim: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .strokeBorder(.white.opacity(style.isDarkArtwork ? 0.35 : 0.55), lineWidth: 0.75)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The glass a Clear or Tinted tile stands on -- an icon's or a
/// widget's -- in the appearance the style resolved to: UIKit's glass
/// on iOS 26, so it tilts as one with the tile as it jiggles where
/// SwiftUI's glass is drawn as the upright box around a tilted shape,
/// clear for Clear and tinted for Tinted; before that, and with Liquid
/// Glass off, a thin material under the same rim, deepened by the tint
/// where there is one. Its corners follow the tile's radius as it
/// changes, as a folder's glass does. It is a background only: it
/// stands under the tile's content, never over it, and Default and
/// Dark tiles take none of it, so they carry no glass edge either.
struct HomeStyleGlass: View {
    var cornerRadius: Double
    /// Whether the glass stands in Dark Mode.
    let isDark: Bool
    /// The tint the glass is coloured with, or nil for clear glass.
    var tint: UIColor? = nil
    /// How much of the tint the glass takes.
    var tintOpacity = HomeWidgetDesign.tintedGlassTintOpacity

    var body: some View {
        if #available(iOS 26.0, *), SharedModel.isLiquidGlassEnabled {
            HomeStyleGlassView(cornerRadius: cornerRadius, isDark: isDark, tint: tint, tintOpacity: tintOpacity)
        } else if let tint {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(uiColor: tint).opacity(tintOpacity))
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.black.opacity(HomeWidgetDesign.tintedGlassShadeOpacity))
            }
        } else {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.ultraThinMaterial)
        }
    }
}

/// Liquid Glass the size of a tile, clear or tinted. See `HomeStyleGlass`.
@available(iOS 26.0, *)
private struct HomeStyleGlassView: UIViewRepresentable {
    var cornerRadius: Double
    let isDark: Bool
    let tint: UIColor?
    var tintOpacity = HomeWidgetDesign.tintedGlassTintOpacity

    /// The radius last stood on the glass, as the folder glass keeps
    /// its own: a Clear or Tinted desktop carries one of these under
    /// every icon, and a redraw that moves nothing writes nothing.
    final class Coordinator {
        var cornerRadius: Double?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIVisualEffectView {
        let effect = UIGlassEffect(style: tint == nil ? .clear : .regular)
        effect.tintColor = tint?.withAlphaComponent(CGFloat(tintOpacity))
        let view = UIVisualEffectView(effect: effect)
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: UIVisualEffectView, context: Context) {
        if context.coordinator.cornerRadius != cornerRadius {
            context.coordinator.cornerRadius = cornerRadius
            view.cornerConfiguration = .corners(radius: .fixed(cornerRadius))
        }
        let style: UIUserInterfaceStyle = isDark ? .dark : .light
        if view.overrideUserInterfaceStyle != style {
            view.overrideUserInterfaceStyle = style
        }
        // Clear and Tinted are different glass, not one glass
        // recoloured: a tile switched between them gets the other
        // effect, rather than a tint set on clear glass or left on
        // regular glass. Within one kind nothing is replaced, so
        // the glass is never reset under a jiggling tile.
        let current = view.effect as? UIGlassEffect
        if (current?.tintColor == nil) != (tint == nil) {
            let effect = UIGlassEffect(style: tint == nil ? .clear : .regular)
            effect.tintColor = tint?.withAlphaComponent(CGFloat(tintOpacity))
            view.effect = effect
        } else if let tint {
            // The tint's colour and strength follow Customize's sliders
            // as they move, on the glass already standing -- and only
            // as they move: the same tint restated is no write.
            let colour = tint.withAlphaComponent(CGFloat(tintOpacity))
            if current?.tintColor != colour {
                current?.tintColor = colour
            }
        }
    }
}

/// Draws a widget in Customize's style, the four the icons take, as
/// iOS's widgets take them with the icons. Default and Dark are the
/// widget as it draws, in the scheme the style resolved to (see
/// `widgetColorScheme`, which the widget view sets): colour on white,
/// or the dark version on its dark ground, even against the phone's
/// mode on Always, and with no glass under or over the tile. Clear is
/// the content ghosted in grey over clear glass, the wallpaper
/// through it; Tinted is the content in the one tint over tinted
/// glass, on the dark ground in either appearance. The widget's own
/// background gives way under Clear and Tinted
/// (`HomeWidgetBackground` draws nothing there), so the glass here is
/// the one background, drawn once, under content whose colours the
/// treatment takes to greys and then to the style -- a photo or a map
/// ghosts and tints with the text, as iOS's do, rather than staying
/// in colour on glass. As a background it takes the content frame's
/// size exactly and cannot move or crop the content, and it is added
/// after the content's opacity and tint, so neither fades nor
/// recolours the glass itself. Applied by `HomeWidgetView`, so a
/// widget on a page, lifted under the finger and in the gallery all
/// take the one style.
struct HomeWidgetStyleTreatment: ViewModifier {
    /// The widget's corner radius, for the glass.
    let cornerRadius: Double

    @Environment(\.homeIconStyle) private var style

    func body(content: Content) -> some View {
        switch style.kind {
        case .standard, .dark:
            content
        case .clear:
            content
                .saturation(0)
                .contrast(HomeWidgetDesign.clearContentContrast)
                .brightness(style.isDarkArtwork
                    ? HomeWidgetDesign.clearContentBrightness
                    : -HomeWidgetDesign.clearContentBrightness)
                .opacity(HomeWidgetDesign.clearContentOpacity)
                .background {
                    HomeStyleGlass(cornerRadius: cornerRadius,
                                   isDark: style.isDarkArtwork, tint: nil)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        case .tinted:
            content
                .saturation(0)
                .contrast(HomeWidgetDesign.tintedContentContrast)
                // The tint takes the content's greys as its shades:
                // white text in the tint, greys in deeper shades of
                // it, over the tinted glass. Multiplied rather than
                // blended, so the transparent ground the widget's own
                // background gave way to stays transparent and the
                // glass shows, instead of a solid tinted rectangle
                // painted over it.
                .colorMultiply(style.tint)
                .background {
                    HomeStyleGlass(cornerRadius: cornerRadius,
                                   isDark: true,
                                   tint: style.tintUIColor,
                                   tintOpacity: style.tintGlassOpacity)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
        }
    }
}

extension View {
    /// Draws this icon artwork in Customize's style. `style` names one
    /// outright, for Customize's previews; without it the window's
    /// resolved style applies.
    func homeIconStyleTreatment(cornerRadius: Double, style: HomeIconEffectiveStyle? = nil) -> some View {
        modifier(HomeIconStyleTreatment(cornerRadius: cornerRadius, explicitStyle: style))
    }

    /// Draws this widget in Customize's style, the window's resolved
    /// one. See `HomeWidgetStyleTreatment`.
    func homeWidgetStyleTreatment(cornerRadius: Double) -> some View {
        modifier(HomeWidgetStyleTreatment(cornerRadius: cornerRadius))
    }
}
