//
//  LogViewerModel.swift
//  CmTrace
//
//  Created by Markus Bux on 16.12.20.
//

import Foundation
import Observation
import os
import CmTraceParser

/// Outcome of loading one file
nonisolated enum FileLoadResult: Sendable, Hashable {
    /// The file was parsed and yielded the given number of entries
    case loaded(Int)
    /// The file is empty or contains only padding
    case noContent
    /// The file has content, but its format is not recognized
    case unsupportedFormat
    /// The file could not be read; the associated value is a description of the error
    case failed(String)
}

extension FileLoadResult {
    /// `true` unless the file was loaded
    var isIssue: Bool {
        if case .loaded = self { return false }
        return true
    }

    /// A human readable description of why the file could not be loaded, `nil` if it was loaded
    var issueDescription: String? {
        switch self {
        case .loaded: nil
        case .noContent: LogFileLoaderError.noContent.localizedDescription
        case .unsupportedFormat: LogFileLoaderError.unsupportedFormat.localizedDescription
        case .failed(let message): message
        }
    }
}

/// A file that could not be loaded, as listed in the load issue banner
nonisolated struct LoadIssue: Identifiable, Hashable, Sendable {
    let url: URL
    let description: String
    var id: URL { url }
}

/// Progress of a running `load(_:)`
nonisolated struct LoadProgress: Sendable, Hashable {
    var processed: Int
    var total: Int

    var fraction: Double { total > 0 ? Double(processed) / Double(total) : 0 }
}

/// Holds the loaded log files of one window and the currently displayed (filtered and sorted) entries.
///
/// `visibleEntries` is a cached value: it is recomputed whenever one of its inputs changes, never while rendering.
@MainActor
@Observable
final class LogViewerModel {
    // MARK: - Inputs
    /// All loaded entries of all files regardless of any filter, in load order
    private(set) var allEntries: [LogItem] = [] {
        didSet {
            guard !isBatchUpdating else { return }
            allEntriesDidChange()
        }
    }

    /// Files used to load the entries, in the order they were requested
    private(set) var loadedFiles: [URL] = []

    /// Result of loading each of the requested files
    private(set) var fileResults: [URL: FileLoadResult] = [:]

    /// Filters the entries by their message
    var searchText = "" {
        didSet { if searchText != oldValue { updateVisibleEntries() } }
    }

    /// Severity, component and file filters
    var tokens: [LogFilterToken] = [] {
        didSet { if tokens != oldValue { updateVisibleEntries() } }
    }

    /// Only entries within this range are shown. Entries without timestamp are hidden while a range is set.
    var timeRange: ClosedRange<Date>? {
        didSet { if timeRange != oldValue { updateVisibleEntries() } }
    }

    /// Sort order of `visibleEntries`; defaults to timestamp ascending, entries without a timestamp last.
    var sortOrder: [KeyPathComparator<LogItem>] = LogViewerModel.defaultSortOrder {
        didSet {
            guard !isBatchUpdating else { return }
            sortedEntries = Self.sort(allEntries, by: sortOrder)
            updateVisibleEntries()
        }
    }

    /// Highlight entries that look like errors (per window)
    var highlightErrors = false
    /// Highlight entries that look like warnings (per window)
    var highlightWarnings = false

    /// Progress of a running load, `nil` while idle
    private(set) var loadProgress: LoadProgress?

    // MARK: - Derived (cached) values
    /// The filtered and sorted entries
    private(set) var visibleEntries: [LogItem] = []

    /// Distinct component names of all entries, sorted; used for token suggestions
    private(set) var components: [String] = []

    var totalEntriesCount: Int { allEntries.count }
    var hasLoadedData: Bool { !loadedFiles.isEmpty }
    var isLoading: Bool { loadProgress != nil }

    /// All entries in `sortOrder`, before filtering
    @ObservationIgnored private var sortedEntries: [LogItem] = []
    @ObservationIgnored private var isBatchUpdating = false
    @ObservationIgnored private var nextItemID = 0

    nonisolated static var defaultSortOrder: [KeyPathComparator<LogItem>] {
        [KeyPathComparator(\.timestampSortKey, order: .forward)]
    }

    private let loader = CmLogFileLoader.default

    init() {}

    /// Creates a model that already contains the given entries. Used by previews and tests.
    init(entries: [LogItem], files: [URL] = []) {
        allEntries = entries
        loadedFiles = files
        allEntriesDidChange()
    }

    // MARK: - Loading
    /// Loads all files in parallel and replaces the current content.
    ///
    /// Parsing runs outside of the main actor; only the final assignment happens on it.
    /// Cancelling the calling task discards the result.
    func load(_ urls: [URL]) async {
        var files: [URL] = []
        for url in urls where !files.contains(url) { files.append(url) }

        loadProgress = LoadProgress(processed: 0, total: files.count)
        defer { loadProgress = nil }

        let loader = self.loader
        var parsed: [URL: Result<[LogEntry], Error>] = [:]
        await withTaskGroup(of: (URL, Result<[LogEntry], Error>).self) { group in
            for file in files {
                group.addTask(priority: .userInitiated) {
                    await (file, Self.parse(file, with: loader))
                }
            }
            for await (url, result) in group {
                parsed[url] = result
                loadProgress?.processed += 1
            }
        }
        guard !Task.isCancelled else { return }

        var results: [URL: FileLoadResult] = [:]
        var parsedFiles: [(url: URL, entries: [LogEntry])] = []
        for file in files {
            switch parsed[file] {
            case .success(let entries):
                results[file] = .loaded(entries.count)
                parsedFiles.append((file, entries))
            case .failure(let error as LogFileLoaderError):
                results[file] = error == .noContent ? .noContent : .unsupportedFormat
            case .failure(let error):
                results[file] = .failed(error.localizedDescription)
            case nil:
                results[file] = .failed("The file was not processed.")
            }
        }

        let items = await Self.makeItems(parsedFiles, firstID: nextItemID)
        guard !Task.isCancelled else { return }
        nextItemID += items.count

        // Apply in one batch so that the derived values are computed only once
        isBatchUpdating = true
        tokens = []
        timeRange = nil
        loadedFiles = files
        fileResults = results
        isBatchUpdating = false
        allEntries = items
        Logger.logViewerModel.debug("Loaded '\(items.count)' entries from '\(files.count)' files")
    }

    @concurrent
    private nonisolated static func parse(_ file: URL, with loader: CmLogFileLoader) async -> Result<[LogEntry], Error> {
        do {
            let entries = try await loader.parse(fileAt: file)
            Logger.logViewerModel.debug("Retrieved '\(entries.count)' entries from file '\(file)'")
            return .success(entries)
        } catch {
            Logger.logViewerModel.error("Error while parsing file '\(file, privacy: .public)'. \(error.localizedDescription, privacy: .public)")
            return .failure(error)
        }
    }

    /// Converts the parsed entries to items with sequential ids, in the order of the files
    @concurrent
    private nonisolated static func makeItems(_ files: [(url: URL, entries: [LogEntry])], firstID: Int) async -> [LogItem] {
        var items: [LogItem] = []
        items.reserveCapacity(files.reduce(0) { $0 + $1.entries.count })
        var id = firstID
        for (url, entries) in files {
            for entry in entries {
                items.append(LogItem(entry, id: id, source: url))
                id += 1
            }
        }
        return items
    }

    // MARK: - Window texts
    /// `true` if search text, tokens or a time range reduce the displayed entries
    var isFiltered: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty || !tokens.isEmpty || timeRange != nil
    }

    /// Text for the window subtitle, e.g. `File: a.log (1,234 entries) (Filtered: 12)`. Empty while nothing is loaded.
    var subtitle: String {
        guard let first = loadedFiles.first else { return "" }
        var text = loadedFiles.count == 1
            ? "File: \(first.lastPathComponent) (\(totalEntriesCount.formatted(.number)) entries)"
            : "\(loadedFiles.count) files loaded (\(totalEntriesCount.formatted(.number)) entries)"
        if isFiltered {
            text += " (Filtered: \(visibleEntries.count.formatted(.number)))"
        }
        return text
    }

    /// The files of the last load that did not yield entries, in load order
    var loadIssues: [LoadIssue] {
        loadedFiles.compactMap { url in
            fileResults[url]?.issueDescription.map { LoadIssue(url: url, description: $0) }
        }
    }

    /// Summary for the load issue banner, e.g. `2 of 5 files contain no log data`. `nil` if all files were loaded.
    var loadIssueSummary: String? {
        let issues = loadIssues
        guard !issues.isEmpty else { return nil }
        let total = loadedFiles.count
        if issues.count == 1 && total == 1 { return "The file could not be loaded" }
        return "\(issues.count) of \(total) files could not be loaded"
    }

    // MARK: - Rotated files
    /// For every `X.log` the existing sibling `X.lo_` and vice versa, unless it is already part of `urls`.
    nonisolated func relatedRotatedFiles(for urls: [URL]) -> [URL] {
        let known = Set(urls.map { $0.standardizedFileURL })
        var result: [URL] = []
        for url in urls {
            let counterpart: String
            switch url.pathExtension.lowercased() {
            case "log": counterpart = "lo_"
            case "lo_": counterpart = "log"
            default: continue
            }
            let candidate = url.deletingPathExtension().appendingPathExtension(counterpart)
            guard !known.contains(candidate.standardizedFileURL),
                  !result.contains(candidate),
                  FileManager.default.fileExists(atPath: candidate.path) else { continue }
            result.append(candidate)
        }
        return result
    }

    // MARK: - Time range
    /// Shows only the entries within `minutes` before and after the given entry
    func focus(around item: LogItem, minutes: Int = 5) {
        guard let timestamp = item.timestamp else { return }
        let interval = TimeInterval(minutes) * 60
        timeRange = timestamp.addingTimeInterval(-interval)...timestamp.addingTimeInterval(interval)
    }

    func clearTimeRange() {
        timeRange = nil
    }

    /// The visible entry with the given id; `nil` if it is filtered out or unknown
    func visibleEntry(withID id: LogItem.ID?) -> LogItem? {
        guard let id else { return nil }
        return visibleEntries.first { $0.id == id }
    }

    /// The visible entry whose timestamp is closest to `date`
    func nearestEntry(to date: Date) -> LogItem? {
        var best: LogItem?
        var bestDistance = TimeInterval.infinity
        for item in visibleEntries {
            guard let timestamp = item.timestamp else { continue }
            let distance = abs(timestamp.timeIntervalSince(date))
            if distance < bestDistance {
                best = item
                bestDistance = distance
            }
        }
        return best
    }

    // MARK: - Token suggestions
    /// Tokens matching `text`, derived from the loaded data. Tokens that are already applied are left out.
    func suggestedTokens(for text: String) -> [LogFilterToken] {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }

        var suggestions: [LogFilterToken] = []
        for level in [LogLevel.error, .warning, .information] where String(describing: level).localizedStandardContains(text) {
            suggestions.append(.severity(level))
        }
        for component in components where component.localizedStandardContains(text) {
            suggestions.append(.component(component))
            if suggestions.count >= 20 { break }
        }
        for file in loadedFiles where file.lastPathComponent.localizedStandardContains(text) {
            suggestions.append(.file(file))
        }
        return suggestions.filter { !tokens.contains($0) }
    }

    /// Adds or removes `token` from the applied tokens
    func setToken(_ token: LogFilterToken, active: Bool) {
        if active {
            if !tokens.contains(token) { tokens.append(token) }
        } else {
            tokens.removeAll { $0 == token }
        }
    }

    // MARK: - Derived value computation
    private func allEntriesDidChange() {
        sortedEntries = Self.sort(allEntries, by: sortOrder)
        components = Array(Set(allEntries.compactMap(\.component))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        updateVisibleEntries()
    }

    private func updateVisibleEntries() {
        guard !isBatchUpdating else { return }
        visibleEntries = Self.filter(sortedEntries, searchText: searchText, tokens: tokens, timeRange: timeRange)
    }

    /// Sorts by the given comparators; ties keep the load order.
    ///
    /// Comparators on the known sort keys of `LogItem` take a fast path: the keys are extracted once into plain
    /// numbers (strings are ranked by sorting their distinct values only) and an index array is sorted.
    /// This is an order of magnitude faster than `sorted(using:)` with key path comparators for several hundred
    /// thousand entries. Any other comparator falls back to `sorted(using:)`.
    nonisolated static func sort(_ items: [LogItem], by order: [KeyPathComparator<LogItem>]) -> [LogItem] {
        if let sorted = fastSort(items, by: order) { return sorted }
        return items.sorted(using: order + [KeyPathComparator(\.id)])
    }

    private nonisolated static func fastSort(_ items: [LogItem], by order: [KeyPathComparator<LogItem>]) -> [LogItem]? {
        var columns: [(keys: [Double], ascending: Bool)] = []
        for comparator in order {
            let keyPath = comparator.keyPath
            let keys: [Double]
            if keyPath == \LogItem.timestampSortKey {
                keys = items.map { $0.timestampSortKey.timeIntervalSinceReferenceDate }
            } else if keyPath == \LogItem.threadIdSortKey {
                keys = items.map { Double($0.threadIdSortKey) }
            } else if keyPath == \LogItem.logLevelSortKey {
                keys = items.map { Double($0.logLevelSortKey) }
            } else if keyPath == \LogItem.id {
                keys = items.map { Double($0.id) }
            } else if keyPath == \LogItem.messageSortKey {
                keys = caseInsensitiveRankedKeys(items) { $0.messageSortKey }
            } else if keyPath == \LogItem.componentSortKey {
                keys = rankedKeys(items) { $0.componentSortKey }
            } else if keyPath == \LogItem.fileSortKey {
                keys = rankedKeys(items) { $0.fileSortKey }
            } else {
                return nil
            }
            columns.append((keys, comparator.order == .forward))
        }

        if columns.isEmpty { return items }
        if columns.count == 1 {
            // Common case: one sort column. Sort (key, index) pairs directly.
            let keys = columns[0].keys
            var pairs = keys.enumerated().map { (key: $1, index: $0) }
            if columns[0].ascending {
                pairs.sort { $0.key != $1.key ? $0.key < $1.key : $0.index < $1.index }
            } else {
                pairs.sort { $0.key != $1.key ? $0.key > $1.key : $0.index < $1.index }
            }
            return pairs.map { items[$0.index] }
        }

        var indices = Array(items.indices)
        indices.sort { lhs, rhs in
            for column in columns {
                let a = column.keys[lhs], b = column.keys[rhs]
                if a != b { return column.ascending ? a < b : a > b }
            }
            return lhs < rhs // items are in load order
        }
        return indices.map { items[$0] }
    }

    /// Maps each item to the rank of its string among all distinct strings, using the standard localized order
    private nonisolated static func rankedKeys(_ items: [LogItem], _ key: (LogItem) -> String) -> [Double] {
        let values = items.map(key)
        let distinct = Set(values).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        var ranks: [String: Double] = [:]
        ranks.reserveCapacity(distinct.count)
        var rank = 0.0
        for (index, value) in distinct.enumerated() {
            // Strings that compare equal share a rank
            if index > 0 && distinct[index - 1].localizedStandardCompare(value) != .orderedSame { rank += 1 }
            ranks[value] = rank
        }
        return values.map { ranks[$0] ?? 0 }
    }

    /// Like `rankedKeys`, but compares case-insensitively by plain lowercased text.
    ///
    /// Messages are mostly distinct, so the cheap comparison matters: a localized comparison of several hundred
    /// thousand distinct messages would take far too long.
    private nonisolated static func caseInsensitiveRankedKeys(_ items: [LogItem], _ key: (LogItem) -> String) -> [Double] {
        let values = items.map { key($0).lowercased() }
        let distinct = Array(Set(values)).sorted()
        var ranks: [String: Double] = [:]
        ranks.reserveCapacity(distinct.count)
        for (index, value) in distinct.enumerated() { ranks[value] = Double(index) }
        return values.map { ranks[$0] ?? 0 }
    }

    /// Applies search text, tokens and time range. Tokens of the same kind are OR-ed, everything else is AND-ed.
    nonisolated static func filter(_ items: [LogItem],
                                   searchText: String,
                                   tokens: [LogFilterToken],
                                   timeRange: ClosedRange<Date>?) -> [LogItem] {
        var levels: Set<LogLevel> = []
        var components: Set<String> = []
        var files: Set<URL> = []
        for token in tokens {
            switch token {
            case .severity(let level): levels.insert(level)
            case .component(let name): components.insert(name)
            case .file(let url): files.insert(url)
            }
        }
        let search = searchText.trimmingCharacters(in: .whitespaces)
        if search.isEmpty && tokens.isEmpty && timeRange == nil { return items }

        return items.filter { item in
            if !levels.isEmpty && !levels.contains(item.logLevel) { return false }
            if !components.isEmpty {
                guard let component = item.component, components.contains(component) else { return false }
            }
            if !files.isEmpty && !files.contains(item.source) { return false }
            if let timeRange {
                guard let timestamp = item.timestamp, timeRange.contains(timestamp) else { return false }
            }
            if !search.isEmpty && !item.message.localizedStandardContains(search) { return false }
            return true
        }
    }
}
