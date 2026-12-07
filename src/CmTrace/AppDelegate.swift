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

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            OpenRequestRouter.shared.launchDidFinish()
        }
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    func application(_ sender: NSApplication, open urls: [URL]) {
        let supported = LogFileTypes.supportedURLs(in: urls)
        logger.debug("Asked to open \(urls.count) file(s), \(supported.count) supported")
        guard !supported.isEmpty else { return }
        MainActor.assumeIsolated {
            OpenRequestRouter.shared.enqueue(supported)
        }
    }
}
