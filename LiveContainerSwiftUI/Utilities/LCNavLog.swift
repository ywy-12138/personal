//
//  LCNavLog.swift
//  LiveContainerSwiftUI
//
//  NSLog-shaped diagnostic logging that also lands in Documents/LCNav.log
//  (see LCSharedUtils), readable and copyable from Settings > Advanced
//  after a device test. Format and arguments are exactly NSLog's, so the
//  [LCNav] call sites changed name only.
//

import Foundation

func LCNavLog(_ format: String, _ arguments: CVarArg...) {
    guard LCSharedUtils.diagnosticLogEnabled() else { return }
    LCSharedUtils.appendNavLogLine(String(format: format, arguments: arguments))
}
