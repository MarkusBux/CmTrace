//
//  FileWatcher.swift
//  CmTrace
//

import Foundation
import os

/// Reports changes of a file: through file system events and, as a fallback, by polling.
///
/// The poll is needed because Configuration Manager preallocates and rewrites log files in place, and some writers
/// do not trigger events. It also re-establishes the watch after the file was deleted or renamed (a rolled over log).
/// The access to the file (a security scope in the sandbox) must be open as long as the watcher exists.
@MainActor
final class FileWatcher {
    private let url: URL
    private let onChange: @MainActor () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var pollTask: Task<Void, Never>?

    /// - Parameters:
    ///   - pollInterval: how often the file is reported as changed regardless of events
    ///   - onChange: called on the main actor; it may be called without a real change
    init(url: URL, pollInterval: Duration = .seconds(2), onChange: @escaping @MainActor () -> Void) {
        self.url = url
        self.onChange = onChange
        openSource()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: pollInterval)
                guard !Task.isCancelled, let self else { return }
                if self.source == nil { self.openSource() }
                self.onChange()
            }
        }
    }

    isolated deinit {
        cancel()
    }

    func cancel() {
        pollTask?.cancel()
        pollTask = nil
        source?.cancel()
        source = nil
    }

    private func openSource() {
        let descriptor = open(url.path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor,
                                                               eventMask: [.write, .extend, .delete, .rename],
                                                               queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.source else { return }
                if source.data.contains(.delete) || source.data.contains(.rename) {
                    // The descriptor refers to the old file; watch the file at the path again
                    source.cancel()
                    self.source = nil
                    self.openSource()
                }
                self.onChange()
            }
        }
        source.setCancelHandler { close(descriptor) }
        self.source = source
        source.resume()
    }
}
