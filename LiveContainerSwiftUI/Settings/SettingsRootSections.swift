//
//  SettingsRootSections.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The rows Settings opens on: the top is the plain NContainer brand
/// card, and
/// the functional pages (general, appearance, wallpaper, multitasking,
/// add-ons, tweaks, apps, sources, signing and advanced) are filled in from the
/// LiveContainer side.
/// Each row opens a page of its own. Adding an app is not a row here: it is
/// the plus at the top right of Apps, and Sources sits under Apps in its
/// place.
struct SettingsRootSections: View {
    // multiLCStatus == 2 means this process is an LC2/LC3 secondary container.
    // Source catalogs, package downloads and new installs belong to the
    // primary LiveContainer, matching LiveContainer's own gating.
    @ObservedObject private var model = DataManager.shared.model

    private var isSecondaryContainer: Bool { model.multiLCStatus == 2 }

    var body: some View {
        Section {
            SettingsPageLink(page: .certificate) {
                NContainerCard()
            }
        }

        Section {
            SettingsPageLink(page: .general) {
                SettingsRow(page: .general)
            }

            SettingsPageLink(page: .appearance) {
                SettingsRow(page: .appearance)
            }

            SettingsPageLink(page: .wallpaper) {
                SettingsRow(page: .wallpaper)
            }
        }

        // Notifications, its own section above Multitasking, as
        // the Settings app keeps it near the top.
        Section {
            SettingsPageLink(page: .notifications) {
                SettingsRow(page: .notifications)
            }
        }

        // Between Wallpaper and Apps, as asked: multitasking is a
        // top-level page now, not a row of Advanced, with Add-Ons
        // below it and Tweaks -- out of Advanced -- below that.
        // A secondary container keeps the Add-Ons row -- its
        // UIAddOns is its own Documents', and the add-ons there
        // load into it, not into the primary -- but has no Tweaks
        // row: a second Ncontainer uses the first one's tweaks.
        Section {
            SettingsPageLink(page: .multitasking) {
                SettingsRow(page: .multitasking)
            }

            SettingsPageLink(page: .addOns) {
                SettingsRow(page: .addOns)
            }

            if !isSecondaryContainer {
                SettingsPageLink(page: .tweaks) {
                    SettingsRow(page: .tweaks)
                }
            }
        }

        Section {
            SettingsPageLink(page: .apps) {
                SettingsRow(page: .apps)
            }

            // Where Add App used to be. Source catalogs and downloads are
            // the primary container's, so a secondary one has no such row,
            // as it had none before.
            if !isSecondaryContainer {
                SettingsPageLink(page: .sourceManagement) {
                    SettingsRow(page: .sourceManagement)
                }
            }
        }

        Section {
            SettingsPageLink(page: .advanced) {
                SettingsRow(page: .advanced)
            }
        }
    }
}
