//
//  AppsSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// Settings > Apps, like the Apps page of the Settings app: every app inside
/// Ncontainer by name, under its first letter, each opening its settings,
/// with a search field and, on iOS 26 and later, the index of letters along
/// the edge. Hidden Apps comes last and opens after Face ID, Touch ID or the
/// passcode, as on iOS. The plus at the top right adds an app, as Settings'
/// Add App row used to.
struct AppsSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel

    @State private var searchText = ""
    @State private var isShowingHiddenApps = false
    @State private var errorMessage: String?

    var body: some View {
        let sections = AppsLetterSection.sections(of: sharedModel.apps, matching: searchText)

        List {
            if sharedModel.apps.isEmpty {
                Section {
                    ContentUnavailableView(
                        "nc.settings.apps.empty".loc,
                        systemImage: "square.grid.2x2",
                        description: Text("nc.settings.apps.emptyDetail".loc)
                    )
                }
                .listRowBackground(Color.clear)
            }

            ForEach(sections) { section in
                Section(section.title) {
                    ForEach(section.apps, id: \.self) { app in
                        if let key = app.homeKey {
                            NavigationLink(value: SettingsPage.app(key)) {
                                SettingsAppRow(app: app)
                            }
                        } else {
                            NavigationLink {
                                SettingsAppPage(app: app)
                            } label: {
                                SettingsAppRow(app: app)
                            }
                        }
                    }
                }
                .modifier(AppsSectionIndexLabel(label: section.title))
            }

            if searchText.isEmpty {
                Section {
                    Button(action: showHiddenApps) {
                        SettingsDisclosureLabel(title: "lc.appList.hiddenApps".loc)
                    }
                }
            }
        }
        .modifier(AppsSectionIndexVisibility())
        // The letters along the rim share it with the right edge
        // swipe while this page shows, and only then (see
        // `AppsSectionIndexEdge`): a pushed app's settings gets
        // the ordinary rim back.
        .onAppear { AppsSectionIndexEdge.appeared() }
        .onDisappear { AppsSectionIndexEdge.disappeared() }
        .overlay {
            if !searchText.isEmpty && sections.isEmpty {
                ContentUnavailableView.search
            }
        }
        .navigationTitle("lc.tabView.apps".loc)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // Secondary containers (multiLCStatus == 2) cannot claim new
            // installs, so they get no plus, as they had no Add App row.
            // A different placement from the bottom search field's, so the
            // two toolbar modifiers leave each other alone.
            if sharedModel.multiLCStatus != 2 {
                ToolbarItem(placement: .topBarTrailing) {
                    SettingsAddAppButton()
                }
            }
        }
        .searchable(text: $searchText, prompt: "nc.settings.apps.search".loc)
        .settingsBottomSearch()
        .navigationDestination(isPresented: $isShowingHiddenApps) {
            HiddenAppsSettingsView()
        }
        .alert(
            "lc.common.error".loc,
            isPresented: Binding<Bool>.isPresented(for: $errorMessage),
            presenting: errorMessage
        ) { _ in
            Button("lc.common.ok".loc) { }
        } message: { message in
            Text(message)
        }
    }

    /// Opens Hidden Apps once Face ID, Touch ID or the passcode passes, which
    /// shows the hidden apps until Ncontainer quits.
    private func showHiddenApps() {
        Task {
            do {
                isShowingHiddenApps = try await LCUtils.authenticateUser()
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
