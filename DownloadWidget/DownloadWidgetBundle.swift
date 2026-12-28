//
//  DownloadWidgetBundle.swift
//  DownloadWidget
//
//  Only the download Live Activity lives here. There is deliberately no
//  Home Screen widget: nothing to configure, nothing in the widget gallery,
//  the extension exists so iOS can draw the activity on the Lock Screen and
//  in the Dynamic Island while Ncontainer is elsewhere.
//

import SwiftUI
import WidgetKit

@main
struct DownloadWidgetBundle: WidgetBundle {
    var body: some Widget {
        NCDownloadLiveActivity()
    }
}
