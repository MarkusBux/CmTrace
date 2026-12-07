import Foundation
import Testing
import CmTraceParser
@testable import CmTrace

@MainActor
struct LiveTailAppendTests {
    typealias T = LogViewerModelTests

    private func nextItem(_ model: LogViewerModel, _ offset: TimeInterval?, _ message: String,
                          component: String? = nil, level: LogLevel = .information, source: URL = T.fileA, offsetID: Int = 0) -> LogItem {
        T.item(model.nextItemID + offsetID, offset, message, component: component, level: level, source: source)
    }

    @Test func appendInsertsIntoSortedAndVisibleCaches() {
        let model = T.sampleModel()
        // Newest entry goes behind the last timestamp, but before entries without a timestamp
        model.appendItems([nextItem(model, 500, "newest")])
        #expect(model.visibleEntries.map(\.id) == [1, 3, 0, 4, 5, 2])
        // An older entry is inserted in the middle
        model.appendItems([nextItem(model, 15, "older")])
        #expect(model.visibleEntries.map(\.id) == [1, 6, 3, 0, 4, 5, 2])
        // Without timestamp it goes last
        model.appendItems([nextItem(model, nil, "no time")])
        #expect(model.visibleEntries.last?.id == 7)
        #expect(model.totalEntriesCount == 8)
        #expect(model.nextItemID == 8)
        // The incremental result equals a full recompute
        let expected = LogViewerModel.sort(model.allEntries, by: model.sortOrder).map(\.id)
        #expect(model.visibleEntries.map(\.id) == expected)
    }

    @Test func appendKeepsLoadOrderForEqualTimestamps() {
        let model = T.sampleModel()
        model.appendItems([nextItem(model, 30, "same time as id 0")])
        #expect(model.visibleEntries.map(\.id) == [1, 3, 0, 5, 4, 2])
    }

    @Test func appendRespectsActiveFilter() {
        let model = T.sampleModel()
        model.searchText = "download"
        #expect(Set(model.visibleEntries.map(\.id)) == [1, 3])
        model.appendItems([nextItem(model, 600, "Download again"), nextItem(model, 601, "unrelated", offsetID: 1)])
        #expect(model.visibleEntries.map(\.id) == [1, 3, 5])
        #expect(model.totalEntriesCount == 7)

        model.tokens = [.severity(.error)]
        model.appendItems([nextItem(model, 700, "Download broke", level: .error), nextItem(model, 701, "Download ok", offsetID: 1)])
        #expect(model.visibleEntries.map(\.id) == [1, 7])

        let range = T.base.addingTimeInterval(650)...T.base.addingTimeInterval(800)
        model.tokens = []
        model.timeRange = range
        model.appendItems([nextItem(model, 900, "Download too late"), nextItem(model, 750, "Download in range", offsetID: 1)])
        #expect(model.visibleEntries.map(\.id) == [7, 8, 10])
        // Clearing the filter shows everything, in order
        model.timeRange = nil
        model.searchText = ""
        #expect(model.visibleEntries.count == model.totalEntriesCount)
    }

    @Test func appendWithOtherSortOrderRecomputes() {
        let model = T.sampleModel()
        model.sortOrder = [KeyPathComparator(\.componentSortKey)]
        #expect(!model.sortsByTimestampAscending)
        model.appendItems([nextItem(model, 500, "x", component: "Aaa")])
        #expect(model.visibleEntries.first?.id == 4 || model.visibleEntries.first?.id == 5)
        #expect(model.visibleEntries.map(\.id) == LogViewerModel.sort(model.allEntries, by: model.sortOrder).map(\.id))

        model.sortOrder = [KeyPathComparator(\.timestampSortKey, order: .reverse)]
        model.appendItems([nextItem(model, 999, "latest")])
        #expect(model.visibleEntries.first?.id == 6 || model.visibleEntries[0].id == 2)
        #expect(model.visibleEntries.map(\.id) == LogViewerModel.sort(model.allEntries, by: model.sortOrder).map(\.id))
    }

    @Test func appendUpdatesComponentsAndCounts() {
        let model = LogViewerModel(entries: [T.item(0, 1, "a", component: "B")], files: [T.fileA])
        #expect(model.components == ["B"])
        model.appendItems([nextItem(model, 2, "b", component: "A")])
        #expect(model.components == ["A", "B"])
    }

    @Test func appendOfParsedEntriesAssignsSequentialIds() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.log")
        try Data((Self.record("one", second: 1) + Self.record("two", second: 2)).utf8).write(to: file)

        let model = LogViewerModel()
        await model.load([file], follow: true)
        defer { model.stopFollowing() }
        #expect(model.isFollowing)
        #expect(model.allEntries.map(\.id) == [0, 1])

        try Self.append(Self.record("three", second: 3) + Self.record("four", second: 4), to: file)
        await model.refresh(file)
        #expect(model.allEntries.map(\.id) == [0, 1, 2, 3])
        #expect(model.visibleEntries.map(\.message) == ["one", "two", "three", "four"])
        #expect(model.fileResults[file] == .loaded(4))
    }

    @Test func rotationReplacesTheEntriesOfThatFileOnly() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let live = dir.appendingPathComponent("live.log"), other = dir.appendingPathComponent("other.log")
        try Data((Self.record("a1", second: 1) + Self.record("a2", second: 2)).utf8).write(to: live)
        try Data(Self.record("o1", second: 10).utf8).write(to: other)

        let model = LogViewerModel()
        await model.load([live, other], follow: true)
        defer { model.stopFollowing() }
        #expect(model.totalEntriesCount == 3)

        // The log is rolled over: shorter content replaces the old
        try Data(Self.record("fresh", second: 5).utf8).write(to: live)
        await model.refresh(live)
        #expect(Set(model.allEntries.map(\.message)) == ["fresh", "o1"])
        #expect(model.fileResults[live] == .loaded(1))
        #expect(model.allEntries.map(\.id).allSatisfy { $0 >= 3 || $0 == 2 })
        #expect(Set(model.allEntries.map(\.id)).count == 2)
    }

    @Test func deletedFileStopsFollowingAndReportsIssue() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("gone.log")
        try Data(Self.record("one", second: 1).utf8).write(to: file)

        let model = LogViewerModel()
        await model.load([file], follow: true)
        #expect(model.isFollowing)
        try FileManager.default.removeItem(at: file)
        await model.refresh(file)
        #expect(!model.isFollowing)
        #expect(model.loadIssues.count == 1)
        #expect(model.totalEntriesCount == 1)
    }

    @Test func startFollowingAfterLoad() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.log")
        try Data(Self.record("one", second: 1).utf8).write(to: file)

        let model = LogViewerModel()
        await model.load([file])
        #expect(!model.isFollowing)
        let task = model.startFollowing()
        #expect(model.isFollowing)
        await task.value
        try Self.append(Self.record("two", second: 2), to: file)
        await model.refresh(file)
        #expect(model.visibleEntries.map(\.message) == ["one", "two"])
        model.stopFollowing()
        #expect(!model.isFollowing)
    }

    @Test func watcherReportsAppendedContent() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("a.log")
        try Data(Self.record("one", second: 1).utf8).write(to: file)

        let model = LogViewerModel()
        await model.load([file], follow: true)
        defer { model.stopFollowing() }
        try Self.append(Self.record("two", second: 2), to: file)
        // The file system event or the poll (2 s) delivers the change
        for _ in 0..<80 where model.totalEntriesCount < 2 {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(model.visibleEntries.map(\.message) == ["one", "two"])
    }

    // MARK: Helpers
    static func record(_ message: String, second: Int) -> String {
        "<![LOG[\(message)]LOG]!><time=\"08:00:\(String(format: "%02d", second)).000+000\" date=\"9-14-2026\" component=\"C\" context=\"\" type=\"1\" thread=\"1\" file=\"x.cpp:1\">\n"
    }

    static func append(_ text: String, to file: URL) throws {
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
    }
}

@MainActor
struct LiveTailRealFileTests {
    /// A copy of a real log. The sandboxed test host cannot read ~/Downloads, so copy it here first:
    /// `mkdir -p /tmp/CmTraceRealLog && cp ~/Downloads/CMLogs/Logs/AdminService.log /tmp/CmTraceRealLog/`
    nonisolated static let source = URL(fileURLWithPath: "/tmp/CmTraceRealLog/AdminService.log")

    /// Appends a real ConfigMgr log in odd-sized chunks and checks that following yields exactly what a full parse yields
    @Test(.enabled(if: FileManager.default.isReadableFile(atPath: LiveTailRealFileTests.source.path)))
    func chunkedAppendMatchesFullParse() async throws {
        var full = Data(try Data(contentsOf: Self.source).prefix(400_000))
        // End with a complete line: a full parse also reads a half written last entry, a follower holds it back
        if let lastLine = full.lastIndex(of: 0x0A) { full = full.prefix(through: lastLine) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("AdminService.log")

        // Start with a first part, then append the rest in chunks that cut through entries and characters
        let firstPart = 50_001
        try full.prefix(firstPart).write(to: copy)
        let model = LogViewerModel()
        await model.load([copy], follow: true)
        defer { model.stopFollowing() }

        var offset = firstPart
        var size = 997
        while offset < full.count {
            let end = min(offset + size, full.count)
            let handle = try FileHandle(forWritingTo: copy)
            try handle.seekToEnd()
            try handle.write(contentsOf: full[offset..<end])
            try handle.close()
            await model.refresh(copy)
            offset = end
            size = size * 3 % 20_011 + 101
        }
        await model.refresh(copy)

        let reference = dir.appendingPathComponent("reference.log")
        try Data(full).write(to: reference)
        let expected = try await CmLogFileLoader.default.parse(fileAt: reference)
        #expect(expected.count > 100)
        #expect(model.totalEntriesCount == expected.count)
        #expect(model.allEntries.map(\.message) == expected.map(\.message))
        #expect(model.allEntries.map(\.id) == Array(0..<expected.count))
        #expect(model.visibleEntries.count == expected.count)
    }
}

struct TailScrollTrackerTests {
    @Test func scrollsOnlyWhenAtBottomAndRowsWereAdded() {
        var tracker = TailScrollTracker()
        func scrolls(_ rows: Int, _ follows: Bool) -> Bool { tracker.shouldScroll(rowCount: rows, followsTail: follows) }
        #expect(scrolls(10, true))   // initial rows, at bottom
        #expect(!scrolls(10, true))  // nothing added
        tracker.wasAtBottom = false
        #expect(!scrolls(12, true))  // user scrolled up
        tracker.wasAtBottom = true
        #expect(!scrolls(14, false)) // not following
        #expect(scrolls(15, true))
        #expect(!scrolls(5, true))   // fewer rows (filter)
    }

    @Test func bottomDetectionHasTolerance() {
        #expect(TailScrollTracker.isAtBottom(visibleMaxY: 1000, contentHeight: 1000))
        #expect(TailScrollTracker.isAtBottom(visibleMaxY: 999, contentHeight: 1000))
        #expect(!TailScrollTracker.isAtBottom(visibleMaxY: 900, contentHeight: 1000))
        #expect(TailScrollTracker.isAtBottom(visibleMaxY: 300, contentHeight: 200))
    }
}
