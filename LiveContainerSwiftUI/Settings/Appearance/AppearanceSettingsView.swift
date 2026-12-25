//
//  AppearanceSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > Appearance: zContainer's app theme, Light, Dark or Automatic as
/// iOS is, which apps' icons follow too; whether the Home button floats over
/// the apps you open, which it doesn't until it's turned on here, while
/// zContainer's own screens always show it; on iPad, whether the dock shows
/// the apps opened most recently after its icons, as iPadOS's Show Suggested
/// and Recent Apps in Dock does, on until it's turned off; and zContainer's
/// own icon on the iPhone's Home Screen, which a second zContainer doesn't
/// offer, so it keeps the icon that tells it apart.
struct AppearanceSettingsView: View {
    @AppStorage(AppAppearance.storageKey, store: LCUtils.appGroupUserDefault) private var appearance = AppAppearance.automatic

    /// Whether apps show the Home button, which TweakLoader reads as
    /// "LCShowHomeButtonInApps" before it draws the button over an app. Off
    /// until it's turned on.
    @AppStorage("LCShowHomeButtonInApps") private var showsHomeButtonInApps = false

    /// Whether the iPad's dock shows recent apps, which the Home Screen
    /// follows.
    @AppStorage(HomeDockRecents.settingKey) private var showsDockRecents = true

    /// The desktop blurred behind a screen zooming out of its
    /// icon and back home. On until turned off; the app
    /// switcher's ground is blurred either way.
    @AppStorage(HomeWallpaperLayer.zoomBlurKey) private var zoomBackdropBlur = true

    /// The system zoom's input while an edge swipe is down, where
    /// the switch below allows (see `HomeZoomAnimationSettings`).
    /// Off until turned on, and off is the defaults whole, so the
    /// sliders can be left wherever they were tried.
    @AppStorage(HomeZoomAnimationSettings.enabledKey) private var customZoomAnimation = false
    @AppStorage(HomeZoomAnimationSettings.shrinkKey)
    private var zoomShrink = Double(HomeZoomAnimationSettings.defaultShrinkPerWidth)
    @AppStorage(HomeZoomAnimationSettings.minimumScaleKey)
    private var zoomMinimumScale = Double(HomeZoomAnimationSettings.defaultMinimumScale)
    @AppStorage(HomeZoomAnimationSettings.marginKey)
    private var zoomMargin = Double(HomeZoomAnimationSettings.defaultMarginPoints)
    @AppStorage(HomeZoomAnimationSettings.allowOffscreenKey)
    private var zoomAllowOffscreen = false

    var body: some View {
        List {
            Section {
                AppThemePicker(appearance: $appearance)
            } header: {
                Text("zc.settings.appearance.theme".loc)
                    .settingsSectionHeader()
            }

            Section {
                Toggle("zc.settings.appearance.homeButtonInApps".loc, isOn: $showsHomeButtonInApps)
            } footer: {
                Text("zc.settings.appearance.homeButtonInAppsFooter".loc)
            }

            Section {
                Toggle("zc.settings.appearance.zoomBlur".loc, isOn: $zoomBackdropBlur)
            } footer: {
                Text("zc.settings.appearance.zoomBlurFooter".loc)
            }

            if !SharedModel.isPhone {
                Section {
                    Toggle("zc.settings.appearance.dockRecents".loc, isOn: $showsDockRecents)
                } footer: {
                    Text("zc.settings.appearance.dockRecentsFooter".loc)
                }
            }

            Section {
                Toggle("zc.settings.appearance.zoomAnimation".loc, isOn: $customZoomAnimation)
                if customZoomAnimation {
                    zoomSlider("zc.settings.appearance.zoomShrink".loc,
                               value: $zoomShrink,
                               in: Double(HomeZoomAnimationSettings.shrinkRange.lowerBound)...Double(HomeZoomAnimationSettings.shrinkRange.upperBound),
                               step: 0.05,
                               reading: String(format: "%.2f×", zoomShrink))
                    zoomSlider("zc.settings.appearance.zoomMinimum".loc,
                               value: $zoomMinimumScale,
                               in: Double(HomeZoomAnimationSettings.minimumScaleRange.lowerBound)...Double(HomeZoomAnimationSettings.minimumScaleRange.upperBound),
                               step: 0.01,
                               reading: "\(Int((zoomMinimumScale * 100).rounded()))%")
                    zoomSlider("zc.settings.appearance.zoomMargin".loc,
                               value: $zoomMargin,
                               in: Double(HomeZoomAnimationSettings.marginRange.lowerBound)...Double(HomeZoomAnimationSettings.marginRange.upperBound),
                             step: 1,
                               reading: "\(Int(zoomMargin.rounded()))pt")
                    Toggle("zc.settings.appearance.zoomAllowOffscreen".loc,
                           isOn: $zoomAllowOffscreen)
                }
            } footer: {
                Text("zc.settings.appearance.zoomAnimationFooter".loc)
            }

        }
        .animation(.easeInOut(duration: 0.25), value: customZoomAnimation)
        .onAppear { HomeZoomAnimationSettings.migrateIfNeeded() }
        .navigationTitle("zc.settings.appearance".loc)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// One of the zoom sliders, its reading beside its name, as
    /// the multitask bar's size sliders stand.
    private func zoomSlider(_ title: String, value: Binding<Double>,
                            in range: ClosedRange<Double>, step: Double,
                            reading: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title)
                    .foregroundColor(.primary)
                Spacer()
                Text(reading)
                    .foregroundColor(.secondary)
                    .font(.caption)
            }
            Slider(value: value, in: range, step: step) {
                Text(title)
            }
            .tint(.accentColor)
        }
        .padding(.vertical, 4)
    }
}
