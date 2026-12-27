//
//  JITLessCheck.swift
//  LiveContainerSwiftUI
//

import Foundation

/// The JIT-less check: whether the stored certificate signs a test library
/// that iOS accepts, as it has to for apps to open without JIT.
enum JITLessCheck {
    /// Whether the last check passed. Nil until one has run for the
    /// certificate stored now. Kept in the standard defaults, since the
    /// check signs and loads a library in this app, which a second copy
    /// sharing the app group would do again.
    static var lastCheckPassed: Bool? {
        get {
            UserDefaults.standard.object(forKey: lastCheckPassedKey) as? Bool
        }
        set {
            if let newValue {
                UserDefaults.standard.set(newValue, forKey: lastCheckPassedKey)
            } else {
                UserDefaults.standard.removeObject(forKey: lastCheckPassedKey)
            }
        }
    }

    private static let lastCheckPassedKey = "ZCLastSetupCheckPassed"

    /// Signs a test library with the stored certificate and asks iOS
    /// whether it accepts the signature. Settings, the JIT-less diagnosis
    /// and the check after a certificate is stored all run it, sometimes at
    /// once, and every run signs the same copy of the library in the
    /// temporary folder, so each one waits for the one before it.
    @MainActor
    static func validateJITLessSetup() async -> (Bool, Error?) {
        let previous = runningCheck
        let check = Task { @MainActor in
            _ = await previous?.value
            return await signTestLibrary()
        }
        runningCheck = check
        return await check.value
    }

    /// The last check started, which the next one waits for.
    @MainActor private static var runningCheck: Task<(Bool, Error?), Never>?

    /// LCUtils.validateJITLessSetup waits for the signer on the calling thread, so
    /// it runs off the main thread here; it reports back on the main queue.
    private static func signTestLibrary() async -> (Bool, Error?) {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                LCUtils.validateJITLessSetup { success, error in
                    continuation.resume(returning: (success, error))
                }
            }
        }
    }
}
