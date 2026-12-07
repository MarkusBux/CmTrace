import Foundation
import Testing
import CmTraceParser
@testable import CmTrace

@MainActor
struct LogViewerModelTests {
    static let base = Date(timeIntervalSince1970: 1_700_000_000)
    static let fileA = URL(fileURLWithPath: "/tmp/a.log")
    static let fileB = URL(fileURLWithPath: "/tmp/b.log")

    static func item(_ id: Int, _ offset: TimeInterval?, _ message: String,
                     component: String? = nil, level: LogLevel = .information, source: URL = fileA) -> LogItem {
        LogItem(id: id, timestamp: offset.map { base.addingTimeInterval($0) }, message: message,
                component: component, logLevel: level, source: source)
    }

    static func sampleModel() -> LogViewerModel {
        LogViewerModel(entries: [
            item(0, 30, "Installing package", component: "AppEnforce", level: .information),
            item(1, 10, "Download failed", component: "ContentAccess", level: .error),
            item(2, nil, "No timestamp here", component: "AppEnforce", level: .warning),
            item(3, 20, "Retry download", component: "ContentAccess", level: .warning, source: fileB),
            item(4, 400, "Done", component: nil, level: .information, source: fileB),
        ], files: [fileA, fileB])
    }

    // MARK: Sorting
    @Test func defaultSortIsTimestampAscendingWithNilLast() {
        let model = Self.sampleModel()
        #expect(model.visibleEntries.map(\.id) == [1, 3, 0, 4, 2])
    }

    @Test func descendingSortPutsNilFirst() {
        let model = Self.sampleModel()
        model.sortOrder = [KeyPathComparator(\.timestampSortKey, order: .reverse)]
        #expect(model.visibleEntries.map(\.id) == [2, 4, 0, 3, 1])
    }

    @Test func sortByComponentKeepsLoadOrderForTies() {
        let model = Self.sampleModel()
        model.sortOrder = [KeyPathComparator(\.componentSortKey, comparator: String.Comparator(options: .caseInsensitive, locale: .current))]
        #expect(model.visibleEntries.map(\.id) == [4, 0, 2, 1, 3])
    }

    // MARK: Filtering
    @Test func searchTextFiltersMessage() {
        let model = Self.sampleModel()
        model.searchText = "DOWNLOAD"
        #expect(Set(model.visibleEntries.map(\.id)) == [1, 3])
        model.searchText = ""
        #expect(model.visibleEntries.count == 5)
        #expect(model.totalEntriesCount == 5)
    }

    @Test func tokensOfSameKindAreOred() {
        let model = Self.sampleModel()
        model.tokens = [.severity(.error), .severity(.warning)]
        #expect(Set(model.visibleEntries.map(\.id)) == [1, 2, 3])
        model.tokens = [.component("AppEnforce"), .component("ContentAccess")]
        #expect(Set(model.visibleEntries.map(\.id)) == [0, 1, 2, 3])
    }

    @Test func tokensOfDifferentKindsAreAnded() {
        let model = Self.sampleModel()
        model.tokens = [.severity(.warning), .component("ContentAccess")]
        #expect(model.visibleEntries.map(\.id) == [3])
        model.tokens = [.severity(.warning), .file(Self.fileA)]
        #expect(model.visibleEntries.map(\.id) == [2])
        model.searchText = "retry"
        #expect(model.visibleEntries.isEmpty)
    }

    @Test func timeRangeFiltersAndHidesEntriesWithoutTimestamp() {
        let model = Self.sampleModel()
        let start = Self.base.addingTimeInterval(15)
        model.timeRange = start...start.addingTimeInterval(20)
        #expect(model.visibleEntries.map(\.id) == [3, 0])
        model.searchText = "install"
        #expect(model.visibleEntries.map(\.id) == [0])
        model.clearTimeRange()
        model.searchText = ""
        #expect(model.visibleEntries.count == 5)
    }

    @Test func focusAroundItemUsesMinutes() throws {
        let model = Self.sampleModel()
        let item = try #require(model.allEntries.first { $0.id == 0 })
        model.focus(around: item, minutes: 5)
        // 30s +/- 5min covers entries at 10s, 20s and 30s but not the one at 400s
        #expect(Set(model.visibleEntries.map(\.id)) == [0, 1, 3])
        model.focus(around: Self.item(9, nil, "x"))
        #expect(model.timeRange != nil)
    }

    @Test func nearestEntryUsesVisibleEntries() {
        let model = Self.sampleModel()
        #expect(model.nearestEntry(to: Self.base.addingTimeInterval(18))?.id == 3)
        model.tokens = [.severity(.information)]
        #expect(model.nearestEntry(to: Self.base.addingTimeInterval(18))?.id == 0)
        model.tokens = [.severity(.unknown)]
        #expect(model.nearestEntry(to: Self.base) == nil)
    }

    // MARK: Suggestions
    @Test func suggestionsComeFromData() {
        let model = Self.sampleModel()
        #expect(model.suggestedTokens(for: "err").contains(.severity(.error)))
        #expect(model.suggestedTokens(for: "content") == [.component("ContentAccess")])
        #expect(model.suggestedTokens(for: "b.l") == [.file(Self.fileB)])
        #expect(model.suggestedTokens(for: "").isEmpty)
        model.tokens = [.component("ContentAccess")]
        #expect(model.suggestedTokens(for: "content").isEmpty)
    }

    @Test func suggestionsIgnoreCaseAndWhitespace() {
        let model = Self.sampleModel()
        #expect(model.suggestedTokens(for: "  ").isEmpty)
        #expect(model.suggestedTokens(for: "APPENF") == [.component("AppEnforce")])
        #expect(model.suggestedTokens(for: " ERROR ").contains(.severity(.error)))
        #expect(model.suggestedTokens(for: "zzz").isEmpty)
    }

    @Test func suggestionsAreLimitedForComponents() {
        let items = (0..<60).map { Self.item($0, TimeInterval($0), "m", component: "Comp\($0)") }
        let model = LogViewerModel(entries: items, files: [Self.fileA])
        #expect(model.suggestedTokens(for: "comp").count == 20)
    }

    @Test func setTokenAddsOnceAndRemoves() {
        let model = Self.sampleModel()
        model.setToken(.severity(.error), active: true)
        model.setToken(.severity(.error), active: true)
        #expect(model.tokens == [.severity(.error)])
        #expect(model.visibleEntries.map(\.id) == [1])
        model.setToken(.severity(.error), active: false)
        #expect(model.tokens.isEmpty)
        #expect(model.visibleEntries.count == 5)
    }

    @Test func subtitleReflectsTokenFilter() {
        let model = Self.sampleModel()
        model.setToken(.severity(.warning), active: true)
        #expect(model.subtitle.hasSuffix("(Filtered: 2)"))
    }

    @Test func tokenIdsAreUnique() {
        let tokens: [LogFilterToken] = [.severity(.error), .severity(.warning), .component("x"), .file(Self.fileA), .file(Self.fileB)]
        #expect(Set(tokens.map(\.id)).count == tokens.count)
    }

    // MARK: LogItem
    @Test func logItemPrecomputesDerivedFields() {
        let item = Self.item(0, 0, "Operation failed with 0x80070005\nsecond line")
        #expect(item.firstLine == "Operation failed with 0x80070005")
        #expect(item.isErrorLike)
        #expect(!item.isWarningLike)
        #expect(item.errorCodes == ["0x80070005"])
    }

    // MARK: Rotated files
    @Test func rotatedFilePairing() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for name in ["a.log", "a.lo_", "b.log", "c.lo_", "d.log", "d.lo_"] {
            try Data("x".utf8).write(to: dir.appendingPathComponent(name))
        }
        let model = LogViewerModel()
        let a = dir.appendingPathComponent("a.log"), aOld = dir.appendingPathComponent("a.lo_")
        let b = dir.appendingPathComponent("b.log")
        let c = dir.appendingPathComponent("c.lo_"), cNew = dir.appendingPathComponent("c.log")
        let d = dir.appendingPathComponent("d.log"), dOld = dir.appendingPathComponent("d.lo_")

        #expect(model.relatedRotatedFiles(for: [a]) == [aOld])
        #expect(model.relatedRotatedFiles(for: [aOld]) == [a])
        #expect(model.relatedRotatedFiles(for: [b]).isEmpty)
        #expect(model.relatedRotatedFiles(for: [c]).isEmpty)
        #expect(!FileManager.default.fileExists(atPath: cNew.path))
        #expect(model.relatedRotatedFiles(for: [d, dOld]).isEmpty)
        #expect(model.relatedRotatedFiles(for: [a, b, d]) == [aOld, dOld])
    }

    // MARK: Loading
    @Test func loadReportsResultPerFileAndKeepsOrder() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let empty = dir.appendingPathComponent("empty.log")
        let nul = dir.appendingPathComponent("nul.log")
        let valid = dir.appendingPathComponent("valid.log")
        let missing = dir.appendingPathComponent("missing.log")
        try Data().write(to: empty)
        try Data(count: 64).write(to: nul)
        let line = "<![LOG[Hello world 0x80070005]LOG]!><time=\"08:39:25.390+000\" date=\"9-14-2026\" component=\"Comp\" context=\"\" type=\"1\" thread=\"42\" file=\"x.cpp:1\">\n"
        try Data((line + line).utf8).write(to: valid)

        let model = LogViewerModel()
        await model.load([valid, empty, nul, missing, valid])

        #expect(model.loadedFiles == [valid, empty, nul, missing])
        #expect(model.fileResults[valid] == .loaded(2))
        #expect(model.fileResults[empty] == .noContent)
        #expect(model.fileResults[nul] == .noContent)
        if case .failed = model.fileResults[missing] {} else { Issue.record("expected .failed for missing file, got \(String(describing: model.fileResults[missing]))") }
        #expect(model.loadProgress == nil)
        #expect(model.allEntries.count == 2)
        #expect(model.allEntries.map(\.id) == [0, 1])
        #expect(model.visibleEntries.count == 2)
        let first = try #require(model.visibleEntries.first)
        #expect(first.source == valid)
        #expect(first.component == "Comp")
        #expect(first.threadId == 42)
        #expect(first.timestamp != nil)
        #expect(first.errorCodes == ["0x80070005"])

        // Loading again replaces the content, ids stay unique
        model.tokens = [.component("Comp")]
        await model.load([valid])
        #expect(model.allEntries.map(\.id) == [2, 3])
        #expect(model.tokens.isEmpty)
        #expect(model.loadedFiles == [valid])
    }
}
