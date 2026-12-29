//
//  HomeAppIcon.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// An app's icon as the Home Screen shows it: the icon IconServices drew for
/// the Home Screen, without its mask and border, clipped to the icon shape
/// here, in its dark version when the icon style asks for it, with the app's
/// name under it. While the app is being signed, the icon dims
/// and fills with iOS's progress pie. An app that always opens with JIT
/// wears a JIT sash across its corner.
struct HomeAppIcon: View {
    @ObservedObject var app: LCAppModel
    /// Where things go on this screen, for the icon's size.
    let metrics: HomeMetrics
    /// Whether the name shows under the icon. Icons in the dock have none.
    let showsLabel: Bool
    /// Whether the icon shows in its dark version, as the icon style asks.
    let darkModeIcon: Bool
    /// Marks the icon as the place its settings zoom out of.
    let zoomSource: HomeZoomSource
    /// What stands under the icon instead of the app's name while the
    /// app is being updated ("Updating..."), as iOS renames an icon
    /// for the work being done to it. Nil the rest of the time.
    var labelOverride: String? = nil
    /// The picture hidden while this app's cover stands in
    /// for the icon (`LCZoomHiddenIconState`); the name
    /// stays. No fade: the cover shrinking into this place
    /// is the motion, and the picture returns as it lands.
    var hidesArtwork = false

    /// The dots before names (new, updated, open in a small
    /// window). Read in the body, so this icon redraws when a
    /// dot changes and at no other time.
    private let dots = HomeIconDotStore.shared

    var body: some View {
        VStack(spacing: HomeDesign.labelSpacing) {
            // LCAppInfo keeps each icon in memory after drawing it once, and on
            // disk after the first launch, so it shows at once after the first
            // time. That first time it's drawn off the main thread.
            HomeAppIconImage(app: app, isDark: darkModeIcon)
                .frame(width: metrics.iconSize, height: metrics.iconSize)
                // Clear's glass or Tinted's colour over the artwork, as
                // Customize asks; Default and Dark draw it as it is. Under
                // the sash and the clip, so both keep their own colours.
                .homeIconStyleTreatment(cornerRadius: metrics.iconCornerRadius)
                // Under the clip, so the icon's corner cuts the sash's ends.
                .overlay {
                    if app.uiIsJITNeeded || app.appInfo.is32bit {
                        HomeJITRibbon(iconSize: metrics.iconSize)
                    }
                }
                .clipShape(.rect(cornerRadius: metrics.iconCornerRadius))
                .homeIconRim(cornerRadius: metrics.iconCornerRadius)
                .overlay {
                    if app.isSigningInProgress {
                        HomeProgressPie(progress: app.signProgress, cornerRadius: metrics.iconCornerRadius)
                    }
                }
                .modifier(HomeIconPointerLift(cornerRadius: metrics.iconCornerRadius))
                .modifier(zoomSource)
                // Hidden by hand where the presentation cannot
                // hide it itself -- a card-raised cover arrives
                // unanimated -- and in agreement with the
                // system's own hiding where it can.
                .opacity(hidesArtwork ? 0 : 1)
                .animation(nil, value: hidesArtwork)
                .accessibilityHidden(true)

            if showsLabel {
                // No dot while the work is still being done to the
                // app — "Updating..." and the pie are already saying
                // it, and the blue is for the update finished. The
                // dock has no names, so it carries no dots either,
                // as on iOS.
                HomeIconLabel(
                    title: labelOverride ?? app.displayName,
                    dot: labelOverride == nil && !app.isSigningInProgress ? dots.dot(for: app) : nil
                )
            }
        }
    }
}
