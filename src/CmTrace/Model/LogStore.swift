//
//  LogStore.swift
//  CmTrace2
//
//  Created by Markus Bux on 16.12.20.
//

import Foundation
import Observation
import os
import CmTraceParser

/// Holds the loaded log files and the currently displayed (filtered and sorted) entries.
@MainActor
@Observable
final class LogStore {
    /// Columns the entries can be sorted by. The raw value is the sort key of the table columns.
    enum SortColumn: String {
        case message
        case component
        case timestamp
        case correlationId
    }
    
    private let loader = CmLogFileLoader.default
    
    /// All loaded entries of all files regardless of the applied filter
    @ObservationIgnored private var allEntries: [LogItem] = []
    
    // MARK: - Data Access
    /// The currenlty loaded or filtered entries.
    private(set) var entries: [LogItem] = []
    
    /// Count of all loaded log entries regardless of some filters
    private(set) var totalEntriesCount = 0
    
    /// Array of files used to load the entries, in the order they were requested
    private(set) var loadedFiles: [URL] = []
    
    var hasLoadedData: Bool { !loadedFiles.isEmpty }
    
    // MARK: - Intents
    /// Loads all items from the requested files asynchronously and replaces the current content.
    ///
    /// - parameter files: files to load
    /// - returns: A stream that yields each file once it is parsed. The stream finishes after the loaded data was
    ///   applied to the store. Cancelling the iteration cancels the loading.
    func load(_ files: [URL]) -> AsyncStream<URL> {
        let loader = self.loader
        return AsyncStream { continuation in
            let task = Task {
                var parsed: [URL: [LogItem]] = [:]
                for await (url, items) in Self.parse(files, with: loader) {
                    parsed[url] = items
                    continuation.yield(url)
                }
                
                if !Task.isCancelled {
                    // Keep the order of the requested files
                    self.apply(files.map { ($0, parsed[$0] ?? []) })
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    
    /// Parses the files concurrently. The work runs outside of the main actor.
    private nonisolated static func parse(_ files: [URL], with loader: CmLogFileLoader) -> AsyncStream<(URL, [LogItem])> {
        AsyncStream { continuation in
            let task = Task {
                await withTaskGroup(of: (URL, [LogItem]).self) { group in
                    for file in files {
                        group.addTask(priority: .userInitiated) {
                            do {
                                let entries = try await loader.parse(fileAt: file)
                                Logger.logStore.debug("Retrieved '\(entries.count)' entries from file '\(file)'")
                                return (file, entries.map(LogItem.init))
                            } catch {
                                Logger.logStore.error("Error while parsing file '\(file, privacy: .public)'. \(error.localizedDescription, privacy: .public)")
                                return (file, [])
                            }
                        }
                    }
                    
                    for await result in group {
                        continuation.yield(result)
                    }
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
    
    private func apply(_ files: [(url: URL, items: [LogItem])]) {
        loadedFiles = files.map(\.url)
        allEntries = files.flatMap(\.items)
        entries = allEntries
        totalEntriesCount = allEntries.count
        Logger.logStore.debug("Loaded '\(self.totalEntriesCount)' entries in total")
    }
    
    /// Filter the loaded entries by the given string
    ///
    /// - parameter searchString: string to search for within the message
    func search(searchString value: String?) {
        guard let value, !value.isEmpty else {
            entries = allEntries
            return
        }
        
        entries = allEntries.filter { $0.message.localizedStandardContains(value) }
    }
    
    /// Sort the loaded / filtered entries
    func sort(by column: SortColumn, ascending: Bool) {
        let order: SortOrder = ascending ? .forward : .reverse
        let stringComparator = String.Comparator(options: .caseInsensitive, locale: .current)
        
        switch column {
        case .message:
            entries.sort(using: KeyPathComparator(\.message, comparator: stringComparator, order: order))
        case .component:
            entries.sort(using: KeyPathComparator(\.componentSortKey, comparator: stringComparator, order: order))
        case .timestamp:
            entries.sort(using: KeyPathComparator(\.timestampSortKey, order: order))
        case .correlationId:
            entries.sort(using: KeyPathComparator(\.operationIdSortKey, order: order))
        }
    }
}
