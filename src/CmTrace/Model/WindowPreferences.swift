//
//  WindowPreferences.swift
//  CmTrace
//

import Foundation

/// The user defaults keys of the app. The names are shared with earlier versions and must not change.
nonisolated enum PreferenceKey {
    static let highlightWarningMessages = "highlightWarningMessages"
    static let highlightErrorMessages = "highlightErrorMessages"
    static let presentOpenFileDialogOnLoad = "presentOpenFileDialogOnLoad"
}

nonisolated enum WindowPreferences {
    /// Whether a window that just appeared should present the open dialog by itself:
    /// only a new plain window, and only if the setting is on. Windows opened for files or restored ones never do.
    static func shouldPresentOpenDialog(setting: Bool, start: WindowStart) -> Bool {
        setting && start == .empty
    }
}
