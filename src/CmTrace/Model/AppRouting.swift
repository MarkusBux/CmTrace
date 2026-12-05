//
//  AppRouting.swift
//  CmTrace
//

import AppKit
import Observation

/// The recently opened files for the Open Recent menu
@MainActor
@Observable
final class RecentFiles {
    static let shared = RecentFiles()

    private(set) var urls: [URL] = NSDocumentController.shared.recentDocumentURLs

    func note(_ url: URL) {
        NSDocumentController.shared.noteNewRecentDocumentURL(url)
        urls = NSDocumentController.shared.recentDocumentURLs
    }

    func clear() {
        NSDocumentController.shared.clearRecentDocuments(nil)
        urls = NSDocumentController.shared.recentDocumentURLs
    }
}

/// Passes files that the Finder or the Dock asks the app to open to a window.
///
/// The app delegate enqueues the URLs. An empty window claims them; if none does, a new window is opened.
@MainActor
@Observable
final class OpenRequestRouter {
    static let shared = OpenRequestRouter()

    private(set) var pending: [URL] = []

    /// Registered by a window; opens a new window
    @ObservationIgnored var openNewWindow: (() -> Void)?

    func enqueue(_ urls: [URL]) {
        pending.append(contentsOf: urls)
        Task {
            // Give an empty window the chance to claim the files first
            try? await Task.sleep(for: .milliseconds(200))
            if !pending.isEmpty { openNewWindow?() }
        }
    }

    /// Takes all pending URLs
    func take() -> [URL] {
        defer { pending = [] }
        return pending
    }
}
