//
//  SettingsPageView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// The page a row of Settings opens: pushed over the list on iPhone, and on
/// iPad shown in the detail column beside the sidebar.
struct SettingsPageView: View {
    /// Which page to show.
    let page: SettingsPage

    @EnvironmentObject private var sharedModel: SharedModel

    var body: some View {
        // The inset grouped cards are named, not left to the automatic
        // style: on iOS 27.3.1 a pushed page's List resolved automatic
        // as plain -- full-width dark rows, no rounded cards -- while
        // the root list (no settingsPageMargins, large title) still
        // resolved inset grouped. The environment carries into every
        // page pushed or presented from here (General/Appearance/
        // Wallpaper/Multitasking/Apps/Advanced/Source Management,
        // the certificate page, an app's page, and their deeper links
        // pages); a List naming its own style closer in still wins.
        // Forms (Keep Alive, an app's settings, About, storage...)
        // are pinned grouped for the same reason.
        Group {
        switch page {
        case .certificate, .attention:
            NContainerPage()
        case .general:
            GeneralSettingsView()
                .settingsPageMargins()
        case .appearance:
            AppearanceSettingsView()
                .settingsPageMargins()
        case .wallpaper:
            WallpaperSettingsView()
                .settingsPageMargins()
        case .notifications:
            NotificationsSettingsView()
                .settingsPageMargins()
        case .multitasking:
            LCMultitaskSettingView()
                .settingsPageMargins()
        case .apps:
            AppsSettingsView()
        case .advanced:
            AdvancedSettingsView()
                .settingsPageMargins()
        case .addOns:
            LCAddOnsView()
                .settingsPageMargins()
        case .tweaks:
            LCTweakFolderView(baseUrl: LCPath.tweakPath, isRoot: true)
                .settingsPageMargins()
        case .sourceManagement:
            NCSourceManagementView()
                .settingsPageMargins()
        case .app(let key):
            // Apps, should the app have gone since search found it.
            if let app = sharedModel.apps.first(where: { $0.homeKey == key }) {
                SettingsAppPage(app: app)
            } else {
                AppsSettingsView()
            }
        case .about:
            LCAboutView()
                .settingsPageMargins()
        case .licenses:
            LCLicensesView()
                .settingsPageMargins()
        case .license(let fileName):
            if let license = ([LCLicense.Ncontainer] + LCLicense.thirdParty)
                .first(where: { $0.id == fileName }) {
                LCLicenseView(license: license)
                    .settingsPageMargins()
            } else {
                LCLicensesView()
                    .settingsPageMargins()
            }
        case .storageManagement:
            LCStorageManagementView()
                .settingsPageMargins()
        case .dataManagement:
            LCDataManagementView()
                .settingsPageMargins()
        case .reset:
            ResetSettingsView()
                .settingsPageMargins()
        case .keepAlive:
            LCKeepAliveSettingsView()
                .settingsPageMargins()
        case .keepAliveLog:
            LCKeepAliveLogView()
                .settingsPageMargins()
        case .multiLC:
            LCMultiLCManagementView()
                .settingsPageMargins()
        case .jit:
            JITSettingsView()
                .settingsPageMargins()
        case .jitLessDiagnose:
            LCJITLessDiagnoseView()
                .settingsPageMargins()
        case .entitlements(let isLiveProcess):
            LCEntitlementView(isLiveProcess: isLiveProcess)
                .settingsPageMargins()
        case .developer:
            DeveloperSettingsView()
                .settingsPageMargins()
        case .tweakFolder(let relativePath):
            LCTweakFolderView(
                baseUrl: LCPath.tweakPath.appendingPathComponent(relativePath),
                isRoot: false)
                .settingsPageMargins()
        case .addOnSettings(let identifier):
            if let builder = LCUITweakHelper.settingsPage(forAddOn: identifier) {
                LCAddOnSettingsPage(builder: builder)
                    .ignoresSafeArea(.container)
            } else {
                LCAddOnsView()
                    .settingsPageMargins()
            }
        }
        }
        .listStyle(.insetGrouped)
        .formStyle(.grouped)
    }
}
