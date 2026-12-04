//
//  AppDelegate.swift
//  CmTrace
//

import AppKit
import os

/// Minimal application delegate, kept for handling files that are opened from the Finder or the Dock.
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logger = Logger.appDelegate

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        logger.debug("Asked to open \(urls.count) file(s); handling follows in a later phase")
    }
}
