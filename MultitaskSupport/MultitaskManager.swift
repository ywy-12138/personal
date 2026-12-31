//
//  MultitaskManager.swift
//  LiveContainer
//
//  Created by s s on 2026/3/20.
//
import SwiftUI

enum MultitaskMode : Int {
    case virtualWindow = 0
    case nativeWindow = 1
}

@objc class MultitaskManager : NSObject {
    static private var usingMultitaskContainers : [String] = []
    
    @objc class func registerMultitaskContainer(container: String) {
        // A set, not a count: registering a container that
        // already stands changed nothing, and saying so
        // re-ran every listener and the keep-alive refresh.
        guard !usingMultitaskContainers.contains(container) else { return }
        usingMultitaskContainers.append(container)
        postRunningAppsChangedNotification()
    }

    @objc class func unregisterMultitaskContainer(container: String) {
        guard usingMultitaskContainers.contains(container) else { return }
        usingMultitaskContainers.removeAll(where: { c in
            return c == container
        })
        postRunningAppsChangedNotification()
    }

    /// A change note already queued for this turn: several
    /// containers registering or leaving together post
    /// once, and the keep-alive refresh runs once behind it.
    private static var runningAppsNoteQueued = false

    private class func postRunningAppsChangedNotification() {
        if runningAppsNoteQueued { return }
        runningAppsNoteQueued = true
        DispatchQueue.main.async {
            runningAppsNoteQueued = false
            NotificationCenter.default.post(name: NSNotification.MultitaskRunningAppsChanged, object: nil)
            // 游客集合变了，宿主保活重算一次（refresh 只读注册表，
            // 不碰坞管理器，任意时刻可调）。
            CZFHostKeepAlive.shared.refresh()
        }
    }

    /// Terminate the multitask session using the given container, in whichever
    /// multitask mode it is running. Returns false when the container is not
    /// running in this LiveContainer instance. A person's own close (the
    /// app list's red X), never the background cap -- the cap closes its
    /// window directly, tombstone first -- so no card stands afterwards.
    @objc class func terminateApp(container: String) -> Bool {
        guard isUsing(container: container) else {
            return false
        }
        // Virtual window mode: the dock tracks every running window.
        if #available(iOS 16.0, *) {
            if let app = MultitaskDockManager.shared.apps.first(where: { $0.appUUID == container }),
               let view = app.view,
               let decoratedVC = view.lc_windowController() as? DecoratedAppSceneViewController {
                decoratedVC.closeWindow()
                return true
            }
        }
        // Native window mode: ask the SwiftUI window hosting this container to close.
        if #available(iOS 16.1, *) {
            if MultitaskWindowManager.appDict[container] != nil {
                NotificationCenter.default.post(
                    name: NSNotification.MultitaskCloseWindowRequested,
                    object: nil,
                    userInfo: ["dataUUID": container]
                )
                return true
            }
        }
        return false
    }
    
    @objc class func isUsing(container: String) -> Bool {
        return usingMultitaskContainers.contains { c in
            return c == container
        }
    }
    
    @objc class func isMultitasking() -> Bool {
        return usingMultitaskContainers.count > 0
    }

    // MARK: - Split screen

    /// The half the next window to open should fill, asked for by the
    /// split-screen picker when an app is picked for the other half.
    /// It carries a timestamp and expires after 30 seconds, like the
    /// launch-maximized override: a launch that never creates a
    /// window (the app was already running, signing failed, Face ID
    /// was cancelled) leaves it behind, and a stale request must not
    /// pull a later, unrelated window into a half.
    private static var pendingSplitSlot = 0
    private static var pendingSplitSlotStamp: TimeInterval = 0

    @objc class func requestPendingSplitSlot(_ slot: Int) {
        pendingSplitSlot = slot
        pendingSplitSlotStamp = Date.timeIntervalSinceReferenceDate
    }

    @objc class func cancelPendingSplitSlot() {
        pendingSplitSlot = 0
    }

    /// Takes the pending half, if one was asked for recently.
    /// Returns 0 when there is none.
    @objc class func consumePendingSplitSlot() -> Int {
        let slot = pendingSplitSlot
        pendingSplitSlot = 0
        guard slot == 1 || slot == 2,
              Date.timeIntervalSinceReferenceDate - pendingSplitSlotStamp < 30 else {
            return 0
        }
        return slot
    }

    /// The picker for the empty half of a split screen: the installed
    /// apps that can run with multitasking, as a home-screen-style
    /// icon grid, without the app already in the other half. Picking
    /// one reports its container (nil when it has none yet), bundle
    /// path and name; the window that asked decides whether a running
    /// window just moves into the half or the app opens there.
    @objc class func makeSplitScreenPicker(excludingContainer: String?,
                                           stacksVertically: Bool,
                                           pickerIsFirst: Bool,
                                           onPick: @escaping (String?, String, String) -> Void,
                                           onCancel: @escaping () -> Void) -> UIViewController {
        let model = DataManager.shared.model
        let candidates = model.apps.filter { app in
            app.appInfo.defaultClassicMode == 0
                && app.uiSelectedContainer?.folderName != excludingContainer
        }
        let picker = SplitScreenPickerView(apps: candidates,
                                           stacksVertically: stacksVertically,
                                           pickerIsFirst: pickerIsFirst, onPick: { app in
            onPick(app.uiSelectedContainer?.folderName,
                   app.appInfo.relativeBundlePath,
                   app.displayName)
        }, onCancel: onCancel)
        let hosting = UIHostingController(
            rootView: DarkAppIconsEnvironment { picker })
        hosting.view.backgroundColor = .clear
        return hosting
    }

    /// Opens an app picked in the split-screen picker with
    /// multitasking, whatever its setting. The pending split slot
    /// (requested by the caller) puts its window in the half.
    @objc class func launchSplitScreenCandidate(bundlePath: String, container: String?) {
        let model = DataManager.shared.model
        guard let app = model.apps.first(where: { $0.appInfo.relativeBundlePath == bundlePath })
                ?? model.hiddenApps.first(where: { $0.appInfo.relativeBundlePath == bundlePath }) else {
            cancelPendingSplitSlot()
            return
        }
        Task {
            do {
                try await app.runApp(multitask: true, containerFolderName: container)
            } catch {
                print("Failed to open \(bundlePath) in split screen: \(error)")
                cancelPendingSplitSlot()
            }
        }
    }
}

/// The empty half of a split screen while it waits for its app: a
/// header with a close button and a grid of the apps that can open
/// there, icons and names as on the home screen. The window that
/// asked shapes and clips the panel; this view only fills it. Its
/// background follows the same Settings > Appearance choice as the
/// split-screen snap preview and the tucked-away window's tab
/// (`LCSplitPreviewStyle`): system glass where iOS 26 offers it and
/// that style is picked, shaped to the panel's rounded side as the
/// preview's glass is shaped to its half, and the opaque system
/// background it always was otherwise.
private struct SplitScreenPickerView: View {
    let apps: [LCAppModel]
    /// Whether the halves stack top and bottom, as in portrait.
    let stacksVertically: Bool
    /// Whether this picker fills the first half.
    let pickerIsFirst: Bool
    let onPick: (LCAppModel) -> Void
    let onCancel: () -> Void

    @AppStorage("LCSplitPreviewStyle") private var windowStyle = "systemGlass"

    var body: some View {
        ZStack {
            panelBackground
                .ignoresSafeArea()
            VStack(spacing: 0) {
                header
                if apps.isEmpty {
                    Text("没有可分屏打开的应用")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 76), spacing: 12)], spacing: 20) {
                            ForEach(apps, id: \.self) { app in
                                Button {
                                    onPick(app)
                                } label: {
                                    SplitScreenPickerCell(app: app)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(app.displayName)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.bottom, 20)
                    }
                }
            }
        }
    }

    /// The panel's shape: rounded at the corners facing the other
    /// half, as the app it waits for will be; the outer corners run
    /// off the screen. The same corners the asking window masks.
    private var panelShape: UnevenRoundedRectangle {
        let radius = LCPhoneSplitCornerRadius
        if stacksVertically {
            return pickerIsFirst
                ? UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
                : UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius, style: .continuous)
        }
        return pickerIsFirst
            ? UnevenRoundedRectangle(bottomTrailingRadius: radius, topTrailingRadius: radius, style: .continuous)
            : UnevenRoundedRectangle(topLeadingRadius: radius, bottomLeadingRadius: radius, style: .continuous)
    }

    @ViewBuilder
    private var panelBackground: some View {
        if #available(iOS 26.0, *), windowStyle == "systemGlass" {
            Color.clear
                .glassEffect(.regular, in: panelShape)
        } else {
            panelShape
                .fill(Color(.secondarySystemBackground))
        }
    }

    private var header: some View {
        ZStack {
            Text("选择应用")
                .font(.headline)
                .padding(.horizontal, 44)
            HStack {
                Button(action: onCancel) {
                    Image(systemName: "xmark")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color(.tertiarySystemFill)))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("lc.common.cancel".loc)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
        .padding(.bottom, 12)
    }
}

private struct SplitScreenPickerCell: View {
    let app: LCAppModel
    @State private var icon: UIImage?
    /// The effective dark-artwork answer, as the desktop
    /// draws it, handed in by DarkAppIconsEnvironment.
    @Environment(\.prefersDarkAppIcons) private var darkModeIcon

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color(.tertiarySystemFill))
                if let icon {
                    Image(uiImage: icon)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text(app.displayName)
                .font(.system(size: 12))
                .foregroundColor(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(height: 30, alignment: .top)
        }
        .frame(maxWidth: .infinity)
        // Keyed on the variant, so an appearance change
        // while the picker is up reloads the other
        // artwork instead of keeping the first load.
        .task(id: darkModeIcon) {
            let appInfo = app.appInfo
            let darkIcon = darkModeIcon
            let loaded = await Task.detached(priority: .userInitiated) {
                appInfo.iconIsDarkIcon(darkIcon)
            }.value
            if !Task.isCancelled, icon !== loaded {
                icon = loaded
            }
        }
    }
}
