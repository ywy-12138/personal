//
//  LCMultitaskSettingView.swift
//  LiveContainer
//
//  Created by s s on 2026/3/21.
//

import SwiftUI

struct LCMultitaskSettingView: View {
    @AppStorage("LCMultitaskMode", store: LCUtils.appGroupUserDefault) var multitaskMode: MultitaskMode = .virtualWindow
    @AppStorage("LCLaunchInMultitaskMode") var launchInMultitaskMode = false
    @AppStorage("LCLaunchMultitaskMaximized") var launchMultitaskMaximized = false
    @AppStorage("LCAutoEndPiP", store: LCUtils.appGroupUserDefault) var autoEndPiP = false
    @AppStorage("LCSkipTerminatedScreen", store: LCUtils.appGroupUserDefault) var skipTerminatedScreen = false
    @AppStorage("LCRestartTerminatedApp", store: LCUtils.appGroupUserDefault) var restartTerminatedApp = false
    @AppStorage("LCMaxOneAppOnStage", store: LCUtils.appGroupUserDefault) var onlyOneAppOnStage = false
    // The stand-down ladder's last rung (guest self-suspend
    // after a long background spell): default on, and the one
    // switch that turns it off whole if a guest misbehaves
    // frozen -- the downgrade before it stands either way.
    @AppStorage("LCBackgroundSuspendEnabled", store: LCUtils.appGroupUserDefault) var backgroundSuspendEnabled = true
    @AppStorage("LCMultitaskQuickBarEnabled", store: LCUtils.appGroupUserDefault) var quickBarEnabled = true
    @AppStorage("LCDockWidth", store: LCUtils.appGroupUserDefault) var dockWidth: Double = 72
    @AppStorage("LCDockEarLength", store: LCUtils.appGroupUserDefault) var dockEarLength: Double = 96
    @AppStorage("LCDockEarWidth", store: LCUtils.appGroupUserDefault) var dockEarWidth: Double = 14
    @AppStorage("LCRedirectURLToHost", store: LCUtils.appGroupUserDefault) var redirectURLToHost = false

    init() {
        // The bottom window bar is gone for good -- its runtime
        // went when the window bar itself became the traffic-light
        // capsule (DecoratedAppSceneViewController: "There is no
        // window bar"), and this page's switch was the last reader
        // of the key. Drop a value an older build left in the app
        // group so nothing stale can be read back if the name is
        // ever reused. One defaults look-up when the page is made,
        // nothing standing.
        let defaults = LCUtils.appGroupUserDefault
        if defaults.object(forKey: "LCMultitaskBottomWindowBar") != nil {
            defaults.removeObject(forKey: "LCMultitaskBottomWindowBar")
        }
    }

    var body: some View {
        List {
            Section {
                if(UIApplication.shared.supportsMultipleScenes) {
                    Picker(selection: $multitaskMode) {
                        Text("lc.settings.multitaskMode.virtualWindow".loc).tag(MultitaskMode.virtualWindow)
                        Text("lc.settings.multitaskMode.nativeWindow".loc).tag(MultitaskMode.nativeWindow)
                    } label: {
                        Text("lc.settings.multitaskMode".loc)
                    }
                }
                Toggle(isOn: $launchInMultitaskMode) {
                    Text("lc.settings.autoLaunchInMultitaskMode".loc)
                }
                
                if multitaskMode == .virtualWindow {
                    Toggle(isOn: $launchMultitaskMaximized) {
                        Text("lc.settings.launchMultitaskMaximized".loc)
                    }
                    if launchMultitaskMaximized {
                        Toggle(isOn: $onlyOneAppOnStage) {
                            Text("lc.settings.onlyOneAppOnStage".loc)
                        }
                    }
                    Toggle(isOn: $autoEndPiP) {
                        Text("lc.settings.autoEndPiP".loc)
                    }
                    Toggle(isOn: $backgroundSuspendEnabled) {
                        Text("lc.settings.backgroundSuspend".loc)
                    }
                    Toggle(isOn: $skipTerminatedScreen) {
                        Text("lc.settings.skipTerminatedScreen".loc)
                    }
                    if skipTerminatedScreen {
                        Toggle(isOn: $restartTerminatedApp) {
                            Text("lc.settings.restartTerminatedApp".loc)
                        }
                    }
                    Toggle(isOn: $redirectURLToHost) {
                        Text("lc.settings.redirectURLToHost".loc)
                    }

                }
            }
            
            Section {
                Toggle(isOn: $quickBarEnabled) {
                    Text("lc.settings.quickBar".loc)
                }
                // The bar's own size sliders only mean anything
                // while the bar shows: off, the section is the
                // switch alone (the footer still says where a
                // minimized window goes instead).
                if quickBarEnabled {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("lc.settings.dockWidth".loc)
                                .foregroundColor(.primary)
                            Spacer()
                            Text("\(Int(dockWidth))px")
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                        Slider(value: $dockWidth, in: 20...120) {
                            Text("lc.settings.dockWidth".loc)
                        }
                        .tint(.accentColor)
                    }
                    .padding(.vertical, 4)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("lc.settings.dockEarLength".loc)
                                .foregroundColor(.primary)
                            Spacer()
                            Text("\(Int(dockEarLength))px")
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                        Slider(value: $dockEarLength, in: 40...240) {
                            Text("lc.settings.dockEarLength".loc)
                        }
                        .tint(.accentColor)
                    }
                    .padding(.vertical, 4)
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("lc.settings.dockEarWidth".loc)
                                .foregroundColor(.primary)
                            Spacer()
                            Text("\(Int(dockEarWidth))px")
                                .foregroundColor(.secondary)
                                .font(.caption)
                        }
                        Slider(value: $dockEarWidth, in: 6...32) {
                            Text("lc.settings.dockEarWidth".loc)
                        }
                        .tint(.accentColor)
                    }
                    .padding(.vertical, 4)
                }
            } footer: {
                Text("lc.settings.quickBar.footer".loc)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: quickBarEnabled)
        .navigationTitle("lc.appBanner.multitask".loc)
        .navigationBarTitleDisplayMode(.inline)
    }
}
