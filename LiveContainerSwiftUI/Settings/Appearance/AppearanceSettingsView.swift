//
//  AppearanceSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > Appearance: Ncontainer's app theme, Light, Dark or Automatic as
/// iOS is, which apps' icons follow too; whether the Home button floats over
/// the apps you open, which it doesn't until it's turned on here, while
/// Ncontainer's own screens always show it; and on iPad, whether the dock
/// shows the apps opened most recently after its icons, as iPadOS's Show
/// Suggested and Recent Apps in Dock does, on until it's turned off.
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

    /// How that blur arrives: the material's own fraction walked
    /// gradually, as it always stood, or the whole material faded
    /// in and out by the system. Gradual until changed.
    @AppStorage(HomeWallpaperLayer.desktopBlurStyleKey)
    private var desktopBlurStyle = "gradual"

    /// The wallpaper growing slightly as a screen zooms out of its
    /// icon and settling back on the way home. On until turned
    /// off; off, the wallpaper does not move at all.
    @AppStorage(HomeWallpaperLayer.wallpaperZoomKey) private var wallpaperZoom = true

    /// How the desktop blurs behind search as it is pulled
    /// down on iPhone: the whole pages blurred, as they always
    /// were, or one system material over the desktop. Whole
    /// page until changed.
    @AppStorage(HomeSearchBackdropStyle.settingKey)
    private var searchBackdropStyle = HomeSearchBackdropStyle.pageBlur

    /// How a small window's split-screen snap preview and the
    /// tab a tucked-away window leaves at the screen's edge are
    /// drawn, one choice for both: system glass (regular, with
    /// its blur) where iOS 26 offers it, or the old material
    /// each has always used. System glass until changed -- a
    /// choice already made stands, since only the default
    /// moved and nothing writes the key here; the window code
    /// reads the same key (`LCSplitPreviewStyle`, named for
    /// the preview it first styled, kept so a choice already
    /// made carries over) when a drag starts and when a
    /// window tucks away, reading an unset key as glass to
    /// match this default.
    @AppStorage("LCSplitPreviewStyle") private var windowStyle = "systemGlass"

    /// How a small window tucked into a side stands: the
    /// full-height label over its exposed sliver, as it always
    /// has, or wholly offscreen behind a small glass arrow,
    /// as iPad Slide Over leaves it. Read by the window only
    /// when it tucks, so a change lands on the next tuck and
    /// never moves a window already tucked away.
    @AppStorage("LCSmallWindowStashMode") private var stashMode = "edgeLabel"

    /// The experimental swipe up from the bottom rim of a
    /// maximized app: fast home, slow into the multitask
    /// cards, the edge swipes' own reading. Off until turned
    /// on; off, no bottom sensor stands and no system
    /// gesture is deferred (see `LCBottomSwipeHome`).
    @AppStorage(LCBottomSwipeHome.settingKey)
    private var bottomSwipeHome = false

    /// Multitask card style: the overlapping stack, or tiled
    /// cards in a system scroll view. Stack until changed.
    @AppStorage(HomeAppSwitcherViewController.cardStyleKey)
    private var cardStyle = "stacked"

    /// What a multitask card shows: the still picture it has
    /// always shown, or a live mirror of the app as it stands
    /// now. Still until changed; a card that cannot be
    /// mirrored falls back to its still.
    @AppStorage(HomeAppSwitcherCard.pictureStyleKey)
    private var cardPicture = "still"

    /// The system zoom's input while an edge swipe is down, where
    /// the switch below allows (see `HomeZoomAnimationSettings`).
    /// Off until turned on, and off is the defaults whole, so the
    /// sliders can be left wherever they were tried.
    @AppStorage(HomeZoomAnimationSettings.enabledKey) private var customZoomAnimation = false

    var body: some View {
        List {
            Section {
                AppThemePicker(appearance: $appearance)
            } header: {
                Text("nc.settings.appearance.theme".loc)
                    .settingsSectionHeader()
            }

            Section {
                Toggle("nc.settings.appearance.homeButtonInApps".loc, isOn: $showsHomeButtonInApps)
            } footer: {
                Text("nc.settings.appearance.homeButtonInAppsFooter".loc)
            }

            Section {
                Toggle("nc.settings.appearance.zoomBlur".loc, isOn: $zoomBackdropBlur)
                Picker("nc.settings.appearance.zoomBlurStyle".loc,
                       selection: $desktopBlurStyle) {
                    Text("nc.settings.appearance.zoomBlurGradual".loc)
                        .tag("gradual")
                    Text("nc.settings.appearance.zoomBlurSystemFade".loc)
                        .tag("systemFade")
                    Text("nc.settings.appearance.zoomBlurRadius".loc)
                        .tag("radiusBlur")
                }
                .disabled(!zoomBackdropBlur)
            } footer: {
                Text("nc.settings.appearance.zoomBlurFooter".loc)
            }

            Section {
                Toggle("nc.settings.appearance.wallpaperZoom".loc, isOn: $wallpaperZoom)
            } footer: {
                Text("nc.settings.appearance.wallpaperZoomFooter".loc)
            }

            // Search leaves the iPad's desktop sharp either way,
            // so the choice stands on iPhone only.
            if SharedModel.isPhone {
                Section {
                    Picker("nc.settings.appearance.searchBackdropStyle".loc,
                           selection: $searchBackdropStyle) {
                        Text("nc.settings.appearance.searchBackdropPageBlur".loc)
                            .tag(HomeSearchBackdropStyle.pageBlur)
                        Text("nc.settings.appearance.searchBackdropSystemMaterial".loc)
                            .tag(HomeSearchBackdropStyle.systemMaterial)
                    }
                } footer: {
                    Text("nc.settings.appearance.searchBackdropFooter".loc)
                }
            }

            Section {
                Picker("nc.settings.appearance.cardStyle".loc,
                       selection: $cardStyle) {
                    Text("nc.settings.appearance.cardStyleStacked".loc)
                        .tag("stacked")
                    Text("nc.settings.appearance.cardStyleTiled".loc)
                        .tag("tiled")
                }
            } footer: {
                Text("nc.settings.appearance.cardStyleFooter".loc)
            }

            Section {
                Picker("nc.settings.appearance.cardPicture".loc,
                       selection: $cardPicture) {
                    Text("nc.settings.appearance.cardPictureStill".loc)
                        .tag("still")
                    Text("nc.settings.appearance.cardPictureLive".loc)
                        .tag("live")
                }
            } footer: {
                Text("nc.settings.appearance.cardPictureFooter".loc)
            }

            Section {
                Picker("nc.settings.appearance.windowStyle".loc,
                       selection: $windowStyle) {
                    Text("nc.settings.appearance.windowStyleOldMaterial".loc)
                        .tag("ultraThin")
                    Text("nc.settings.appearance.windowStyleSystemGlass".loc)
                        .tag("systemGlass")
                }
            } footer: {
                Text("nc.settings.appearance.windowStyleFooter".loc)
            }

            Section {
                Picker("nc.settings.appearance.stashMode".loc,
                       selection: $stashMode) {
                    Text("nc.settings.appearance.stashModeEdgeLabel".loc)
                        .tag("edgeLabel")
                    Text("nc.settings.appearance.stashModeSlideOver".loc)
                        .tag("slideOver")
                }
            } footer: {
                Text("nc.settings.appearance.stashModeFooter".loc)
            }

            Section {
                Toggle("nc.settings.appearance.bottomSwipeHome".loc,
                       isOn: $bottomSwipeHome)
                    .onChange(of: bottomSwipeHome) { _, _ in
                        // The deferral gate re-reads the
                        // switch at its change (see
                        // LCBottomSwipeDeferral); the strip
                        // under a standing cover re-syncs
                        // on the return from Settings.
                        LCBottomSwipeDeferral.refresh(reason: "switch")
                    }
            } footer: {
                Text("nc.settings.appearance.bottomSwipeHomeFooter".loc)
            }

            if !SharedModel.isPhone {
                Section {
                    Toggle("nc.settings.appearance.dockRecents".loc, isOn: $showsDockRecents)
                } footer: {
                    Text("nc.settings.appearance.dockRecentsFooter".loc)
                }
            }

            Section {
                Toggle("nc.settings.appearance.zoomAnimation".loc, isOn: $customZoomAnimation)
                if customZoomAnimation {
                    ZoomAnimationSliders()
                }
            } footer: {
                Text("nc.settings.appearance.zoomAnimationFooter".loc)
            }

        }
        .animation(.easeInOut(duration: 0.25), value: customZoomAnimation)
        .navigationTitle("nc.settings.appearance".loc)
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The Adjust System Animation sliders, their own view so the
/// Appearance list's builder stays small enough to type-check
/// (it has timed out at Archive before). Ranges are literals,
/// matching `HomeZoomAnimationSettings`, for the same reason.
private struct ZoomAnimationSliders: View {
    @AppStorage(HomeZoomAnimationSettings.shrinkKey)
    private var zoomShrink = Double(HomeZoomAnimationSettings.defaultShrinkPerWidth)
    @AppStorage(HomeZoomAnimationSettings.minimumScaleKey)
    private var zoomMinimumScale = Double(HomeZoomAnimationSettings.defaultMinimumScale)
    @AppStorage(HomeZoomAnimationSettings.marginKey)
    private var zoomMargin = Double(HomeZoomAnimationSettings.defaultMarginPoints)
    @AppStorage(HomeZoomAnimationSettings.allowOffscreenKey)
    private var zoomAllowOffscreen = false
    @AppStorage(HomeZoomAnimationSettings.releaseVelocityKey)
    private var zoomReleaseVelocity = Double(HomeZoomAnimationSettings.defaultReleaseVelocity)
    @AppStorage(HomeZoomAnimationSettings.holdDurationKey)
    private var zoomHoldDuration = Double(HomeZoomAnimationSettings.defaultHoldDuration)
    @AppStorage(HomeZoomAnimationSettings.followRatioKey)
    private var zoomFollowRatio = Double(HomeZoomAnimationSettings.defaultFollowRatio)
    @AppStorage(HomeZoomAnimationSettings.switcherLeftMarginKey)
    private var switcherLeftMargin = Double(HomeZoomAnimationSettings.defaultSwitcherLeftMargin)
    @AppStorage(HomeZoomAnimationSettings.switcherPeekWidthKey)
    private var switcherPeekWidth = Double(HomeZoomAnimationSettings.defaultSwitcherPeekWidth)
    @AppStorage(HomeZoomAnimationSettings.switcherCardShareKey)
    private var switcherCardShare = Double(HomeZoomAnimationSettings.defaultSwitcherCardShare)
    @AppStorage(HomeZoomAnimationSettings.edgeTriggerDistanceKey)
    private var edgeTriggerDistance = Double(HomeZoomAnimationSettings.defaultEdgeTriggerDistance)

    var body: some View {
        Group {
            zoomSlider("nc.settings.appearance.zoomShrink".loc,
                       value: $zoomShrink,
                       in: 0.9...1.8,
                       step: 0.05,
                       reading: String(format: "%.2f×", zoomShrink))
            zoomSlider("nc.settings.appearance.zoomMinimum".loc,
                       value: $zoomMinimumScale,
                       in: 0.15...0.45,
                       step: 0.01,
                       reading: "\(Int((zoomMinimumScale * 100).rounded()))%")
            zoomSlider("nc.settings.appearance.zoomMargin".loc,
                       value: $zoomMargin,
                       in: 0...40,
                       step: 1,
                       reading: "\(Int(zoomMargin.rounded()))pt")
            Toggle("nc.settings.appearance.zoomAllowOffscreen".loc,
                   isOn: $zoomAllowOffscreen)
            zoomSlider("nc.settings.appearance.zoomReleaseVelocity".loc,
                       value: $zoomReleaseVelocity,
                       in: 0.10...1.50,
                       step: 0.01,
                       reading: String(format: "%.2f×/s", zoomReleaseVelocity))
            zoomSlider("nc.settings.appearance.zoomHoldDuration".loc,
                       value: $zoomHoldDuration,
                       in: 0.05...0.50,
                       step: 0.01,
                       reading: String(format: "%.2fs", zoomHoldDuration))
            zoomSlider("nc.settings.appearance.zoomFollowRatio".loc,
                       value: $zoomFollowRatio,
                       in: 0.50...1.50,
                       step: 0.05,
                       reading: String(format: "%.2f×", zoomFollowRatio))
            zoomSlider("nc.settings.appearance.switcherLeftMargin".loc,
                       value: $switcherLeftMargin,
                       in: 20...72,
                       step: 1,
                       reading: "\(Int(switcherLeftMargin.rounded()))pt")
            zoomSlider("nc.settings.appearance.switcherPeekWidth".loc,
                       value: $switcherPeekWidth,
                       in: 16...64,
                       step: 1,
                       reading: "\(Int(switcherPeekWidth.rounded()))pt")
            zoomSlider("nc.settings.appearance.switcherCardShare".loc,
                       value: $switcherCardShare,
                       in: 0.62...0.78,
                       step: 0.01,
                       reading: "\(Int((switcherCardShare * 100).rounded()))%")
            zoomSlider("nc.settings.appearance.edgeTriggerDistance".loc,
                       value: $edgeTriggerDistance,
                       in: 8...40,
                       step: 1,
                       reading: "\(Int(edgeTriggerDistance.rounded()))pt")
        }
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
