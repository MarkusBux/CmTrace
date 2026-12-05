import Foundation
import Testing
@testable import CmTrace

@MainActor
struct LogWindowSupportTests {
    // MARK: Subtitle
    @Test func subtitleIsEmptyWithoutFiles() {
        #expect(LogViewerModel().subtitle == "")
    }

    @Test func subtitleForSingleFile() {
        let model = LogViewerModelTests.sampleModel()
        let single = LogViewerModel(entries: model.allEntries, files: [LogViewerModelTests.fileA])
        #expect(single.subtitle == "File: a.log (\(5.formatted(.number)) entries)")
    }

    @Test func subtitleForMultipleFilesAndFilter() {
        let model = LogViewerModelTests.sampleModel()
        #expect(model.subtitle == "2 files loaded (\(5.formatted(.number)) entries)")
        model.searchText = "download"
        #expect(model.subtitle == "2 files loaded (\(5.formatted(.number)) entries) (Filtered: 2)")
        model.searchText = "  "
        #expect(!model.isFiltered)
    }

    // MARK: Drop / open filter
    @Test func supportedURLsAcceptLogAndLoCaseInsensitive() {
        let urls = [
            URL(fileURLWithPath: "/tmp/a.log"), URL(fileURLWithPath: "/tmp/b.LO_"),
            URL(fileURLWithPath: "/tmp/c.txt"), URL(fileURLWithPath: "/tmp/d.LOG"),
            URL(fileURLWithPath: "/tmp/a.log"), URL(string: "https://example.com/x.log")!,
        ]
        #expect(LogFileTypes.supportedURLs(in: urls).map(\.lastPathComponent) == ["a.log", "b.LO_", "d.LOG"])
        #expect(LogFileTypes.supportedURLs(in: [URL(fileURLWithPath: "/tmp/c.txt")]).isEmpty)
    }

    @Test func rotatedLogTypeIsDeclared() {
        #expect(LogFileTypes.rotatedLog != nil)
        #expect(LogFileTypes.allowedContentTypes.count == 2)
    }

    // MARK: Load issues
    @Test func loadIssuesListOnlyFailedFiles() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let empty = dir.appendingPathComponent("empty.log")
        try Data().write(to: empty)
        let missing = dir.appendingPathComponent("missing.log")

        let model = LogViewerModel()
        await model.load([empty, missing])
        #expect(model.loadIssues.count == 2)
        #expect(model.loadIssueSummary == "2 of 2 files could not be loaded")
        #expect(model.loadIssues.first?.description == "The file has no log content.")
    }

    @Test func noIssuesForLoadedModel() {
        let model = LogViewerModelTests.sampleModel()
        #expect(model.loadIssues.isEmpty)
        #expect(model.loadIssueSummary == nil)
    }

    // MARK: Sort fast path
    @Test func fastSortMatchesComparatorSort() {
        let model = LogViewerModelTests.sampleModel()
        let items = model.allEntries
        let orders: [[KeyPathComparator<LogItem>]] = [
            [KeyPathComparator(\.componentSortKey)],
            [KeyPathComparator(\.componentSortKey, order: .reverse)],
            [KeyPathComparator(\.fileSortKey), KeyPathComparator(\.timestampSortKey, order: .reverse)],
            [KeyPathComparator(\.threadIdSortKey)],
            [KeyPathComparator(\.logLevelSortKey, order: .reverse)],
            [KeyPathComparator(\.timestampSortKey)],
        ]
        for order in orders {
            let expected = items.sorted(using: order + [KeyPathComparator(\.id)]).map(\.id)
            #expect(LogViewerModel.sort(items, by: order).map(\.id) == expected)
        }
    }

    @Test func messageSortIsCaseInsensitiveAndFirstLineOnly() {
        let source = LogViewerModelTests.fileA
        let items = [
            LogItem(id: 0, timestamp: nil, message: "banana", source: source),
            LogItem(id: 1, timestamp: nil, message: "Apple\nzzz", source: source),
            LogItem(id: 2, timestamp: nil, message: "apple", source: source),
            LogItem(id: 3, timestamp: nil, message: "Cherry", source: source),
        ]
        let ascending = LogViewerModel.sort(items, by: [KeyPathComparator(\.messageSortKey)])
        #expect(ascending.map(\.id) == [1, 2, 0, 3]) // "Apple" and "apple" tie and keep load order
        let descending = LogViewerModel.sort(items, by: [KeyPathComparator(\.messageSortKey, order: .reverse)])
        #expect(descending.map(\.id) == [3, 0, 1, 2])
    }
}
