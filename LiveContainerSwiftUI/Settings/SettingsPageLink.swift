//
//  SettingsPageLink.swift
//  LiveContainerSwiftUI
//

import SwiftUI

/// A row of Settings that opens one of its pages, by value on both
/// devices. On iPhone the value lands in `SettingsNavigationStore`'s
/// path — held outside the cover's hierarchy, which is what lets the
/// page left be the page reopened; the destination form this used to
/// push with kept where Settings stood only inside SwiftUI's graph,
/// and closing the cover lost it every time (see the store). The
/// stack answers the value with `SettingsPageView` (SettingsView).
/// On iPad, where the list is the sidebar of a split view, the same
/// value picks the page, and the split view shows it in the detail
/// column.
struct SettingsPageLink<Label: View>: View {
    /// The page the row opens.
    let page: SettingsPage
    @ViewBuilder let label: Label

    var body: some View {
        NavigationLink(value: page) {
            label
        }
    }
}
