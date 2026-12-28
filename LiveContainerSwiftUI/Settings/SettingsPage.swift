//
//  SettingsPage.swift
//  LiveContainerSwiftUI
//

import Foundation

/// A page of Settings, which a row of its list opens. On iPad the list is
/// Settings' sidebar, and the page picked there shows beside it, as in the
/// iPad's Settings app.
enum SettingsPage: Hashable {
    /// The certificate page, behind the card at the top.
    case certificate
    /// The certificate page again, opened from the row under the card
    /// what is wrong. It is a page of its own so that, in the iPad's sidebar,
    /// only the row that was tapped is highlighted, as in the Settings app.
    case attention
    /// Settings > General.
    case general
    /// Settings > Appearance.
    case appearance
    /// Settings > Wallpaper.
    case wallpaper
    /// Settings > Multitasking, its own section between Wallpaper and
    /// Apps, as the iPad's Settings app keeps Multitasking & Gestures
    /// at the top level (it used to sit under Advanced).
    /// Settings > Notifications, its own section above Multitasking.
    case notifications
    case multitasking
    /// Settings > Apps, which holds each app's settings.
    case apps
    /// Settings > Advanced.
    case advanced
    /// Settings > Add-Ons, below Multitasking: the UI add-ons
    /// loaded into Ncontainer itself, listed, switched, imported
    /// and deleted there.
    case addOns
    /// Settings > Tweaks, below Add-Ons: the modules guest apps
    /// load, out of Advanced where they used to sit.
    case tweaks
    /// Settings > Source Management (downloads / saved packages).
    case sourceManagement
    /// An app's settings, by its Home Screen key, which search opens straight
    /// from the app's name, as the Settings app's search does.
    case app(String)

    /// The page that shows for this one: the attention row's is the
    /// certificate page.
    /// The iPad's detail column is rebuilt only when this changes, so moving
    /// the selection from the attention row to the card keeps the page.
    var shownPage: SettingsPage {
        self == .attention ? .certificate : self
    }
}
