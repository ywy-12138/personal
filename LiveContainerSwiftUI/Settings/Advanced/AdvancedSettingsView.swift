//
//  AdvancedSettingsView.swift
//  LiveContainerSwiftUI
//

import SwiftUI
import UIKit

/// Settings > Advanced: LiveContainer's power-user settings, with the pages
/// it already had. Tweaks; the JIT enabler and the 32-bit
/// emulator; Don't Sign New Apps; whether guest apps switch apps and open
/// links without asking; the sidebar over an app opened directly; the frame
/// on icons made by Add to Home Screen; and
/// the JIT-less diagnosis. Ncontainer's version sits at the bottom, and five
/// taps on it add the Developer page.
struct AdvancedSettingsView: View {
    @EnvironmentObject private var sharedModel: SharedModel

    @AppStorage("LCJITEnablerType", store: LCUtils.appGroupUserDefault) private var jitEnabler: JITEnablerType = .fallback
    @AppStorage("LCSelected32BitEmulator", store: LCUtils.appGroupUserDefault) private var selected32BitEmulator = ""
    @AppStorage("LCDontSignApp", store: LCUtils.appGroupUserDefault) private var dontSignApp = false
    // In the app group, where apps in multitasking windows read them too.
    @AppStorage("LCSwitchAppWithoutAsking", store: LCUtils.appGroupUserDefault) private var silentSwitchApp = false
    @AppStorage("LCOpenWebPageWithoutAsking", store: LCUtils.appGroupUserDefault) private var silentOpenWebPage = false
    @AppStorage("LCFrameShortcutIcons") private var frameShortcutIcons = false
    // In Ncontainer's own defaults, not the app group's: only an app opened
    // directly reads it (TweakLoader's LCHomeButtonController, as
    // lcUserDefaults), the way LCShowHomeButtonInApps is read. A multitask
    // window never shows the sidebar, so LiveProcess has no use for it.
    @AppStorage("LCShowSidebarInApps") private var showsSidebarInApps = false
    @State private var navLogMessage: String?

    /// The JIT row's value, read from this page's own @AppStorage so choosing
    /// an enabler in the pushed page updates the subtitle immediately on
    /// return. Legacy/unknown raw values fall back to the upstream default.
    private var displayedJITName: String {
        let resolved = JITEnablerType.selectable.contains(jitEnabler)
            ? jitEnabler
            : JITEnablerType.fallback
        return resolved.displayName
    }

    var body: some View {
        List {
            // A second Ncontainer uses the first one's tweaks.
            if sharedModel.multiLCStatus != 2 {
                Section {
                    NavigationLink {
                        LCTweakFolderView(baseUrl: LCPath.tweakPath, isRoot: true)
                            .settingsPageMargins()
                    } label: {
                        Text("lc.tabView.tweaks".loc)
                    }
                }
            }

            Section {
                NavigationLink {
                    LCKeepAliveSettingsView()
                        .settingsPageMargins()
                } label: {
                    Text("lc.keepAlive.entry".loc)
                }
            } footer: {
                Text("lc.keepAlive.desc".loc)
            }

            if sharedModel.multiLCStatus != 2 {
                Section {
                    NavigationLink {
                        LCMultiLCManagementView()
                            .settingsPageMargins()
                    } label: {
                        Text("lc.settings.multiLC".loc)
                    }
                } footer: {
                    Text("lc.settings.multiLCDesc".loc)
                }
            }

            Section {
                NavigationLink {
                    JITSettingsView()
                        .settingsPageMargins()
                } label: {
                    LabeledContent("nc.settings.advanced.jit".loc, value: displayedJITName)
                }

                if sharedModel.arm32EmuApps.isEmpty {
                    // No translation-layer app installed: show a plain Default
                    // value instead of drilling into an empty "None" list.
                    LabeledContent("nc.settings.advanced.emulator".loc,
                                   value: "lc.common.default".loc)
                } else {
                    Picker("nc.settings.advanced.emulator".loc, selection: $selected32BitEmulator) {
                        Text("lc.common.default".loc)
                            .tag("")
                        ForEach(sharedModel.arm32EmuApps, id: \.self) { app in
                            Text(app.displayName)
                                .tag(app.appInfo.relativeBundlePath ?? "")
                        }
                    }
                    .pickerStyle(.navigationLink)
                }
            } footer: {
                Text("nc.settings.advanced.emulatorFooter".loc)
            }

            Section {
                Toggle("lc.settings.dontSign".loc, isOn: $dontSignApp)
            } footer: {
                Text("lc.settings.dontSignDesc".loc)
            }

            Section {
                Toggle("lc.settings.silentSwitchApp".loc, isOn: $silentSwitchApp)
            } footer: {
                Text("lc.settings.silentSwitchAppDesc".loc)
            }

            Section {
                Toggle("lc.settings.silentOpenWebPage".loc, isOn: $silentOpenWebPage)
            } footer: {
                Text("lc.settings.silentOpenWebPageDesc".loc)
            }

            Section {
                Toggle("nc.settings.advanced.sidebarInApps".loc, isOn: $showsSidebarInApps)
            } footer: {
                Text("nc.settings.advanced.sidebarInAppsFooter".loc)
            }

            Section {
                Toggle("lc.settings.FrameIcon".loc, isOn: $frameShortcutIcons)
            } footer: {
                Text("nc.settings.advanced.frameIconsFooter".deviceLoc)
            }

            Section {
                NavigationLink {
                    LCJITLessDiagnoseView()
                        .settingsPageMargins()
                } label: {
                    Text("lc.settings.jitlessDiagnose".loc)
                }

                if sharedModel.developerMode {
                    NavigationLink {
                        DeveloperSettingsView()
                            .settingsPageMargins()
                    } label: {
                        Text("nc.settings.developer".loc)
                    }
                }

                // 手势/场景诊断日志（Documents/LCNav.log，宿主与 guest 同一份）。
                // 中文硬编码，不进本地化：这是给真机测试回传日志用的临时诊断入口。
                Button("复制手势诊断日志") { copyNavLog() }
                Button("清空手势诊断日志", role: .destructive) { clearNavLog() }
                if let navLogMessage {
                    Text(navLogMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } footer: {
                SettingsVersionFooter()
            }
        }
        .navigationTitle("nc.settings.advanced".loc)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// 尾 300 行加版本头进剪贴板：一次真机测试的量，粘贴回传不至于刷屏。
    private func copyNavLog() {
        let path = LCSharedUtils.navLogPath() ?? ""
        let text = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            .filter { !$0.isEmpty }
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        let header = "LCNav 诊断日志 版本 \(version) (\(build)) iOS \(UIDevice.current.systemVersion) 共 \(lines.count) 行，取尾 \(min(300, lines.count)) 行"
        UIPasteboard.general.string = ([header] + lines.suffix(300).map(String.init))
            .joined(separator: "\n")
        navLogMessage = lines.isEmpty ? "日志是空的，已复制版本头" : "已复制尾 \(min(300, lines.count)) 行"
    }

    /// 原地 truncate，绝不删文件：guest 手里是这一个文件的书签，
    /// 删掉再建就是另一个文件，正在跑的 app 就再也写不进来了。
    private func clearNavLog() {
        let path = LCSharedUtils.navLogPath() ?? ""
        if let handle = FileHandle(forWritingAtPath: path) {
            try? handle.truncate(atOffset: 0)
            try? handle.close()
            navLogMessage = "已清空"
        } else {
            navLogMessage = "日志文件还不存在"
        }
    }
}
