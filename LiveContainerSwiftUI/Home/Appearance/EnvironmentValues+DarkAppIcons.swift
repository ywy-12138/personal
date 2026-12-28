//
//  EnvironmentValues+DarkAppIcons.swift
//  LiveContainerSwiftUI
//

import SwiftUI

extension EnvironmentValues {
    /// Whether apps' icons show in their dark versions: the dark artwork
    /// the resolved icon style asks for. AppIconAppearance sets it for the
    /// whole window.
    @Entry var prefersDarkAppIcons = false
    /// How Home Screen icons draw, resolved from Customize's choice, its
    /// Always/Automatic setting and Light or Dark Mode. AppIconAppearance
    /// sets it for the whole window; the icon views apply it where the
    /// artwork is drawn (HomeIconStyleTreatment).
    @Entry var homeIconStyle = HomeIconEffectiveStyle.standard
    /// Whether icons show without the name under them, Customize's
    /// no-labels switch. AppIconAppearance sets it for the whole window.
    @Entry var homeIconLabelsHidden = false
}
