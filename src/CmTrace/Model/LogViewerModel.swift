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

    /// All entries in `sortOrder`, before filtering
    @ObservationIgnored private var sortedEntries: [LogItem] = []
    @ObservationIgnored private var isBatchUpdating = false
    /// The id the next created item gets; ids are never reused within a model
    @ObservationIgnored private(set) var nextItemID = 0

    // MARK: - Live tail state
    /// `true` while at least one file is watched for appended content
    private(set) var isFollowing = false
    @ObservationIgnored private var tails: [URL: CmLogFileLoader.TailState] = [:]
    @ObservationIgnored private var watchers: [URL: FileWatcher] = [:]
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTasks: [URL: Task<Void, Never>] = [:]
    @ObservationIgnored private var needsRefresh: Set<URL> = []

    nonisolated static var defaultSortOrder: [KeyPathComparator<LogItem>] {
        [KeyPathComparator(\.timestampSortKey, order: .forward)]
    }

    private let loader = CmLogFileLoader.default

    init() {}

    /// Creates a model that already contains the given entries. Used by previews and tests.
    init(entries: [LogItem], files: [URL] = []) {
        nextItemID = (entries.map(\.id).max() ?? -1) + 1
        allEntries = entries
        loadedFiles = files
        for file in files { fileResults[file] = .loaded(entries.filter { $0.source == file }.count) }
        allEntriesDidChange()
    }

    // MARK: - Loading
    /// Loads all files in parallel and replaces the current content.
    ///
    /// Parsing runs outside of the main actor; only the final assignment happens on it.
    /// Cancelling the calling task discards the result.
    ///
    /// With `follow`, the files are read with `parseInitial(fileAt:)` and watched afterwards, see `startFollowing()`.
    func load(_ urls: [URL], follow: Bool = false) async {
        var files: [URL] = []
        for url in urls where !files.contains(url) { files.append(url) }

        loadProgress = LoadProgress(processed: 0, total: files.count)
        defer { loadProgress = nil }

        let loader = self.loader
        var parsed: [URL: Result<ParsedFile, Error>] = [:]
        await withTaskGroup(of: (URL, Result<ParsedFile, Error>).self) { group in
            for file in files {
                group.addTask(priority: .userInitiated) {
                    await (file, Self.parse(file, with: loader, keepingTailState: follow))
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
        var newTails: [URL: CmLogFileLoader.TailState] = [:]
        for file in files {
            switch parsed[file] {
            case .success(let result):
                results[file] = .loaded(result.entries.count)
                parsedFiles.append((file, result.entries))
                newTails[file] = result.tailState
            case .failure(let error as LogFileLoaderError):
                results[file] = error == .noContent ? .noContent : .unsupportedFormat
            case .failure(let error):
                results[file] = .failed(error.localizedDescription)
            case nil:
                results[file] = .failed(String(localized: "The file was not processed.", comment: "Load issue description"))
            }
        }

        let items = await Self.makeItems(parsedFiles, firstID: nextItemID)
        guard !Task.isCancelled else { return }
        nextItemID += items.count

        // Apply in one batch so that the derived values are computed only once
        stopWatching()
        isBatchUpdating = true
        tokens = []
        timeRange = nil
        loadedFiles = files
        fileResults = results
        isBatchUpdating = false
        allEntries = items
        Logger.logViewerModel.debug("Loaded '\(items.count)' entries from '\(files.count)' files")
        if follow { beginWatching(newTails) }
    }

    private nonisolated struct ParsedFile: Sendable {
        let entries: [LogEntry]
        let tailState: CmLogFileLoader.TailState?
    }

    @concurrent
    private nonisolated static func parse(_ file: URL, with loader: CmLogFileLoader, keepingTailState: Bool) async -> Result<ParsedFile, Error> {
        do {
            let parsed: ParsedFile
            if keepingTailState {
                let (entries, state) = try await loader.parseInitial(fileAt: file)
                parsed = ParsedFile(entries: entries, tailState: state)
            } else {
                parsed = ParsedFile(entries: try await loader.parse(fileAt: file), tailState: nil)
            }
            Logger.logViewerModel.debug("Retrieved '\(parsed.entries.count)' entries from file '\(file)'")
            return .success(parsed)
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

    // MARK: - Live tail
    /// Starts watching the loaded files for appended content. `isFollowing` is `true` right away; the returned task completes when the watching has begun.
    ///
    /// Reads each file once with `parseInitial(fileAt:)` to get the state for the incremental reads. The entries of that
    /// read replace the file's entries only if the file changed since it was loaded.
    /// Files that were not loaded successfully are not followed.
    @discardableResult
    func startFollowing() -> Task<Void, Never> {
        guard !isFollowing else { return startTask ?? Task {} }
        isFollowing = true
        let task = Task { await prepareFollowing() }
        startTask = task
        return task
    }

    private func prepareFollowing() async {
        let loader = self.loader
        var states: [URL: CmLogFileLoader.TailState] = [:]
        for file in loadedFiles {
            guard case .loaded(let count) = fileResults[file] else { continue }
            do {
                let (entries, state) = try await loader.parseInitial(fileAt: file)
                guard isFollowing, !Task.isCancelled else { return }
                states[file] = state
                if entries.count != count { replaceEntries(for: file, with: entries) }
            } catch {
                guard isFollowing, !Task.isCancelled else { return }
                fileResults[file] = .failed(Self.followFailureText(error))
            }
        }
        beginWatching(states)
    }

    /// Stops watching all files. The loaded entries stay.
    func stopFollowing() {
        stopWatching()
    }

    private func beginWatching(_ states: [URL: CmLogFileLoader.TailState]) {
        tails = states
        for url in states.keys {
            watchers[url] = FileWatcher(url: url) { [weak self] in
                Task { await self?.refresh(url) }
            }
        }
        isFollowing = !watchers.isEmpty
        for url in states.keys {
            // Catches what was appended between reading the file and watching it
            Task { await refresh(url) }
        }
    }

    private func stopWatching() {
        startTask?.cancel()
        startTask = nil
        watchers.values.forEach { $0.cancel() }
        watchers = [:]
        tails = [:]
        refreshTasks.values.forEach { $0.cancel() }
        refreshTasks = [:]
        needsRefresh = []
        isFollowing = false
    }

    /// Reads what was appended to a followed file and merges it. Concurrent calls for a file are coalesced.
    func refresh(_ url: URL) async {
        guard tails[url] != nil else { return }
        if let running = refreshTasks[url] {
            // Another read is in flight: make it read again afterwards and wait for it
            needsRefresh.insert(url)
            await running.value
            return
        }
        let task = Task { await readAppended(url) }
        refreshTasks[url] = task
        await task.value
        refreshTasks[url] = nil
    }

    private func readAppended(_ url: URL) async {
        repeat {
            needsRefresh.remove(url)
            guard let state = tails[url] else { return }
            do {
                let update = try await loader.parseAppended(fileAt: url, state: state)
                // Following may have been stopped while reading
                guard tails[url] != nil, !Task.isCancelled else { return }
                tails[url] = update.state
                if update.didReset {
                    replaceEntries(for: url, with: update.entries)
                } else {
                    append(update.entries, from: url)
                }
            } catch {
                stopFollowing(url, because: error)
                return
            }
        } while needsRefresh.contains(url)
    }

    private func stopFollowing(_ url: URL, because error: Error) {
        Logger.logViewerModel.error("Stopped following '\(url, privacy: .public)': \(error.localizedDescription, privacy: .public)")
        watchers[url]?.cancel()
        watchers[url] = nil
        tails[url] = nil
        fileResults[url] = .failed(Self.followFailureText(error))
        isFollowing = !watchers.isEmpty
    }

    private nonisolated static func followFailureText(_ error: Error) -> String {
        String(localized: "Stopped following the file: \(error.localizedDescription)", comment: "Load issue description. 1: reason")
    }

    /// Adds entries that were appended to `url`; they get the next ids.
    func append(_ entries: [LogEntry], from url: URL) {
        guard !entries.isEmpty else { return }
        var id = nextItemID
        let items = entries.map { entry -> LogItem in
            defer { id += 1 }
            return LogItem(entry, id: id, source: url)
        }
        appendItems(items)
    }

    /// Adds items to the end of the load order and to the sorted and visible caches.
    ///
    /// With the default sort (timestamp ascending) the items are inserted into the caches, which is cheap for the usual
    /// case that they are newer than everything else. For any other sort order the caches are recomputed.
    func appendItems(_ items: [LogItem]) {
        guard !items.isEmpty else { return }
        nextItemID = max(nextItemID, (items.map(\.id).max() ?? -1) + 1)
        isBatchUpdating = true
        allEntries.append(contentsOf: items)
        isBatchUpdating = false
        if case .loaded(let count)? = items.first.flatMap({ fileResults[$0.source] }) {
            fileResults[items[0].source] = .loaded(count + items.count)
        }

        let knownComponents = Set(components)
        if items.contains(where: { $0.component.map { !knownComponents.contains($0) } ?? false }) {
            updateComponents()
        }

        guard sortsByTimestampAscending, items.count <= Self.incrementalAppendLimit else {
            sortedEntries = Self.sort(allEntries, by: sortOrder)
            updateVisibleEntries()
            return
        }
        Self.insert(items, into: &sortedEntries)
        let matching = Self.filter(items, searchText: searchText, tokens: tokens, timeRange: timeRange)
        Self.insert(matching, into: &visibleEntries)
    }

    /// Replaces all entries of `url`, e.g. after the file was rotated
    func replaceEntries(for url: URL, with entries: [LogEntry]) {
        var id = nextItemID
        let items = entries.map { entry -> LogItem in
            defer { id += 1 }
            return LogItem(entry, id: id, source: url)
        }
        nextItemID = id
        var all = allEntries.filter { $0.source != url }
        all.append(contentsOf: items)
        if fileResults[url] != nil { fileResults[url] = .loaded(items.count) }
        allEntries = all
    }

    /// `true` for the default sort order, for which appended entries can be inserted without sorting everything again
    var sortsByTimestampAscending: Bool {
        sortOrder.count == 1 && sortOrder[0].keyPath == \LogItem.timestampSortKey && sortOrder[0].order == .forward
    }

    /// More new items than this are not inserted one by one
    private static let incrementalAppendLimit = 5000

    /// Inserts `items` (in load order) into `array`, which is sorted by timestamp ascending with ties in load order
    nonisolated static func insert(_ items: [LogItem], into array: inout [LogItem]) {
        for item in items {
            let key = item.timestampSortKey
            guard let last = array.last, last.timestampSortKey > key else {
                array.append(item)
                continue
            }
            // First index whose key is greater than the new one
            var low = 0, high = array.count
            while low < high {
                let mid = (low + high) / 2
                if array[mid].timestampSortKey > key { high = mid } else { low = mid + 1 }
            }
            array.insert(item, at: low)
        }
    }

    // MARK: - Window texts
    /// `true` if search text, tokens or a time range reduce the displayed entries
    var isFiltered: Bool {
        !searchText.trimmingCharacters(in: .whitespaces).isEmpty || !tokens.isEmpty || timeRange != nil
    }

    /// Text for the window subtitle, e.g. `File: a.log (1,234 entries) (Filtered: 12)`. Empty while nothing is loaded.
    var subtitle: String {
        guard let first = loadedFiles.first else { return "" }
        let entries = totalEntriesCount.formatted(.number)
        var text = loadedFiles.count == 1
            ? String(localized: "File: \(first.lastPathComponent) (\(entries) entries)",
                     comment: "Window subtitle for one file. 1: file name, 2: number of entries")
            : String(localized: "\(loadedFiles.count.formatted(.number)) files loaded (\(entries) entries)",
                     comment: "Window subtitle for several files. 1: number of files, 2: number of entries")
        if isFiltered {
            text += " " + String(localized: "(Filtered: \(visibleEntries.count.formatted(.number)))",
                                 comment: "Appended to the window subtitle while a filter is active. 1: number of shown entries")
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
        if issues.count == 1 && total == 1 { return String(localized: "The file could not be loaded", comment: "Load issue banner for a single file") }
        return String(localized: "\(issues.count.formatted(.number)) of \(total.formatted(.number)) files could not be loaded",
                      comment: "Load issue banner. 1: number of failed files, 2: number of requested files")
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
        updateComponents()
        updateVisibleEntries()
    }

    private func updateComponents() {
        components = Array(Set(allEntries.compactMap(\.component))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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
