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

/// Files that are to be shown in a new window. The request id is the value of the window (`openWindow(id:value:)`).
nonisolated struct OpenRequest: Identifiable, Sendable, Hashable {
    let id = UUID()
    let urls: [URL]
}

/// How a window that just appeared starts
nonisolated enum WindowStart: Equatable, Sendable {
    /// A new window without files, e.g. from File > New Window
    case empty
    /// The first window while the app is still launching. Files from the Finder may still replace it, so it does not
    /// present the open dialog yet; it gets `launchDidFinish` if it is still empty afterwards.
    case launching
    /// A window that shows these files
    case files([URL])
    /// A window the system restored; its files are not restored
    case restored
}

/// Gets files that the Finder or the Dock asks the app to open into windows, without any timing assumptions.
///
/// - A window opened for a request (`openWindow(id:value:)`) takes the files of that request.
/// - A window without a value (File > New Window, or the first window at launch) is "idle" until it has files.
///   A request that arrives while an idle window exists goes to that window; otherwise a new window is opened.
/// - SwiftUI may close the first window of a launch that opens files (and open another one for the request). The first
///   window therefore waits until `launchDidFinish()` before it presents the open dialog.
/// - Requests that arrive before any window exists (cold launch from the Finder) wait in `pending` and are taken by the
///   first window that appears, so exactly one window shows them and the open dialog is not presented.
@MainActor
final class OpenRequestRouter {
    static let shared = OpenRequestRouter()

    private struct IdleWindow {
        let id: UUID
        let accept: ([URL]) -> Void
        let launchDidFinish: () -> Void
    }

    private var idleWindows: [IdleWindow] = []
    private var requests: [OpenRequest.ID: [URL]] = [:]
    /// Requests that arrived before the first window
    private(set) var pending: [[URL]] = []
    private var openWindow: ((OpenRequest.ID) -> Void)?
    private(set) var hasFinishedLaunching = false

    /// Called with the files from the Finder or the Dock
    func enqueue(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        if let window = idleWindows.first {
            idleWindows.removeFirst()
            window.accept(urls)
        } else if openWindow != nil {
            open(urls)
        } else {
            pending.append(urls)
        }
    }

    /// Called when a window appears. Returns how the window starts.
    ///
    /// - Parameters:
    ///   - windowID: identifies the window until `windowGone(_:)`
    ///   - requestID: the value the window was opened with, `nil` for a plain window
    ///   - openWindow: opens a window for a request
    ///   - accept: called later if files are routed to this window while it is empty
    ///   - launchDidFinish: called when the launch is complete if the window is still empty and started as `.launching`
    func windowAppeared(windowID: UUID,
                        requestID: OpenRequest.ID?,
                        openWindow: @escaping (OpenRequest.ID) -> Void,
                        accept: @escaping ([URL]) -> Void,
                        launchDidFinish: @escaping () -> Void = {}) -> WindowStart {
        self.openWindow = openWindow
        if let requestID {
            if let urls = requests.removeValue(forKey: requestID) { return .files(urls) }
            idleWindows.append(IdleWindow(id: windowID, accept: accept, launchDidFinish: {}))
            return .restored
        }
        guard !pending.isEmpty else {
            idleWindows.append(IdleWindow(id: windowID, accept: accept, launchDidFinish: launchDidFinish))
            return hasFinishedLaunching ? .empty : .launching
        }
        let first = pending.removeFirst()
        let others = pending
        pending = []
        for urls in others { open(urls) }
        return .files(first)
    }

    /// Called by the app delegate when the launch is complete, i.e. after the files the app was launched with were delivered
    func launchDidFinish() {
        guard !hasFinishedLaunching else { return }
        hasFinishedLaunching = true
        for window in idleWindows { window.launchDidFinish() }
    }

    /// The window has files or is about to get some; no more files are routed to it
    func windowIsBusy(_ windowID: UUID) {
        idleWindows.removeAll { $0.id == windowID }
    }

    /// The window closed
    func windowGone(_ windowID: UUID) {
        windowIsBusy(windowID)
    }

    private func open(_ urls: [URL]) {
        let request = OpenRequest(urls: urls)
        requests[request.id] = urls
        openWindow?(request.id)
    }
}
