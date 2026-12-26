//
//  LCWindowSnapManager.swift
//  LiveContainerSwiftUI
//
//  Adapter for the transplanted old-nc Home Screen (§57): old nc's
//  split screen is run by an Objective-C LCWindowSnapManager; the
//  fork's windows already implement halves themselves
//  (DecoratedAppSceneViewController snapToSlot, the pending split
//  slot a new window opens into, the divider and its ratio). This
//  keeps old nc's interface for the desktop and forwards to those.
//

import SwiftUI

/// The corner radius of a split half, matching the fork window's.
let LCPhoneSplitCornerRadius: CGFloat = 28

extension Notification.Name {
    /// Posted when the split screen starts or stops waiting for its
    /// second app, for the Home Screen to show or hide the picker.
    static let LCPhoneSplitDidChange = Notification.Name("LCPhoneSplitDidChangeNotification")
    /// Posted as the multitask dock's plus is tapped, for the Home
    /// Screen to offer the apps to open with multitasking. The fork's
    /// dock has no plus yet, so nothing posts it; the sheet it opens
    /// (HomeAddAppSheet) is retained for when it does.
    static let multitaskDockAddApp = Notification.Name("LCMultitaskDockAddApp")
}

/// The multitask dock's own notifications, as the ported MultitaskSupport
/// code asks for them: it spells them `NSNotification.<name>`, the way the
/// old app defined them.
extension NSNotification {
    /// Posted whenever the dock's set of running apps changes.
    static let MultitaskRunningAppsChanged = Notification.Name("MultitaskRunningAppsChanged")
    /// Posted to ask a window to close itself, for the dock's close button.
    static let MultitaskCloseWindowRequested = Notification.Name("MultitaskCloseWindowRequested")
    /// Posted when the main window is accepted.
    static let MainWindowOpened = Notification.Name("LCMainWindowOpened")
}

/// Which half of the split screen a window goes into.
enum LCWindowSnapSlot {
    case first
    case second

    var rawValue: Int {
        switch self {
        case .first: return 1
        case .second: return 2
        }
    }
}

@MainActor
final class LCWindowSnapManager {
    static let shared = LCWindowSnapManager()

    /// Whether the first half holds an app and the second waits for
    /// one, which the Home Screen then offers there.
    private(set) var isAwaitingSecondPhoneSplitApp = false
    /// The container of the app in the first half.
    private(set) var firstPhoneSplitDataUUID: String?
    /// The half requested for the next window to open, until a new
    /// window consumes it (through MultitaskManager's pending slot)
    /// or an already-running app's window claims it.
    private var pendingSlot: LCWindowSnapSlot?

    private init() {}

    /// Asks for the next window to open to go into `slot`. A first
    /// half also starts the wait for the second app.
    func requestPhoneSplitSlot(_ slot: LCWindowSnapSlot) {
        pendingSlot = slot
        MultitaskManager.requestPendingSplitSlot(slot.rawValue)
        if slot == .first {
            isAwaitingSecondPhoneSplitApp = true
            postDidChange()
        }
    }

    /// Notes which app is going into the first half, so the picker
    /// leaves it out. Called by the desktop as it opens that app.
    func noteFirstPhoneSplitApp(dataUUID: String?) {
        firstPhoneSplitDataUUID = dataUUID
        postDidChange()
    }

    /// Drops a request no window took, as when Face ID was cancelled:
    /// the wait for a second app ends with it.
    func cancelPhoneSplitRequest() {
        pendingSlot = nil
        MultitaskManager.cancelPendingSplitSlot()
        if isAwaitingSecondPhoneSplitApp {
            isAwaitingSecondPhoneSplitApp = false
            firstPhoneSplitDataUUID = nil
            postDidChange()
        }
    }

    /// Stops waiting for a second app: the first fills the screen
    /// again, as cancelling the fork window's own picker does.
    func cancelPhoneSplit() {
        pendingSlot = nil
        MultitaskManager.cancelPendingSplitSlot()
        let wasAwaiting = isAwaitingSecondPhoneSplitApp
        isAwaitingSecondPhoneSplitApp = false
        firstPhoneSplitDataUUID = nil
        if wasAwaiting {
            windowInSnapSlot(1)?.cancelSplitPicker()
            postDidChange()
        }
    }

    /// An already-running app was brought forward while a split half
    /// was requested for it: its window moves into that half. The
    /// second app arriving ends the wait.
    func claimPendingSplitSlot(forDataUUID dataUUID: String) {
        guard let slot = pendingSlot else { return }
        pendingSlot = nil
        MultitaskManager.cancelPendingSplitSlot()
        if let window = window(forDataUUID: dataUUID) {
            window.snap(toSlot: slot.rawValue, showPicker: false)
        }
        if slot == .second {
            isAwaitingSecondPhoneSplitApp = false
            firstPhoneSplitDataUUID = nil
            postDidChange()
        }
    }

    /// The second app opened as a new window: the wait is over. The
    /// desktop calls this once the pick has opened.
    func secondPhoneSplitAppDidOpen() {
        pendingSlot = nil
        if isAwaitingSecondPhoneSplitApp {
            isAwaitingSecondPhoneSplitApp = false
            firstPhoneSplitDataUUID = nil
            postDidChange()
        }
    }

    /// Prepares to add an app beside the one showing, as the dock's
    /// plus asks: a full-screen window moves up to the first half and
    /// the second waits. Returns false when no window is showing, or
    /// a split pair already fills both halves, so the app just opens
    /// in a window instead.
    func prepareToAddPhoneSplitApp(in hostView: UIView) -> Bool {
        guard SharedModel.isPhone else { return false }
        if windowInSnapSlot(1) != nil && windowInSnapSlot(2) != nil {
            return false
        }
        if let first = windowInSnapSlot(1), windowInSnapSlot(2) == nil {
            // Already waiting in the first half.
            firstPhoneSplitDataUUID = first.dataUUID
            isAwaitingSecondPhoneSplitApp = true
            postDidChange()
            return true
        }
        guard let front = frontmostWindow(), front.isMaximized else {
            return false
        }
        front.snap(toSlot: 1, showPicker: false)
        firstPhoneSplitDataUUID = front.dataUUID
        isAwaitingSecondPhoneSplitApp = true
        postDidChange()
        return true
    }

    // MARK: Windows

    private func windows() -> [DecoratedAppSceneViewController] {
        MultitaskDockManager.shared.apps.compactMap { app in
            app.view?.lc_windowController() as? DecoratedAppSceneViewController
        }
    }

    private func window(forDataUUID dataUUID: String) -> DecoratedAppSceneViewController? {
        windows().first { $0.dataUUID == dataUUID }
    }

    private func windowInSnapSlot(_ slot: Int) -> DecoratedAppSceneViewController? {
        windows().first { $0.snapSlot == slot && !($0.view?.isHidden ?? true) }
    }

    private func frontmostWindow() -> DecoratedAppSceneViewController? {
        let host = MultitaskDockManager.shared.windowHostingView
        for subview in host.subviews.reversed() where !subview.isHidden {
            if let window = subview.lc_windowController() as? DecoratedAppSceneViewController {
                return window
            }
        }
        return nil
    }

    private func postDidChange() {
        NotificationCenter.default.post(name: .LCPhoneSplitDidChange, object: self)
    }
}
