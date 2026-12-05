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
    /// Whether a window that just appeared should present the open dialog by itself.
    ///
    /// Not if the setting is off, if the window already has (or is loading) files, or if files are waiting
    /// for a window (opened from Finder, Dock or Open Recent).
    static func shouldPresentOpenDialog(setting: Bool, hasLoadedData: Bool, isLoading: Bool, hasPendingFiles: Bool) -> Bool {
        setting && !hasLoadedData && !isLoading && !hasPendingFiles
    }
}
