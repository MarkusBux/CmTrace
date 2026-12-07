import Foundation
import Testing
import CmTraceParser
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

struct LogExportTests {
    private let utc = TimeZone(identifier: "UTC")!
    private let source = URL(fileURLWithPath: "/tmp/a.log")

    @Test func csvQuotesSpecialCharactersAndHasHeader() {
        let item = LogItem(id: 0, timestamp: Date(timeIntervalSince1970: 1_700_000_000.123), message: "say \"hi\", ok\nline2",
                           component: "Comp", threadId: 7, logLevel: .warning, context: "ctx", source: source)
        let csv = LogExport.csv([item], timeZone: utc)
        #expect(csv == "Severity,Timestamp,Component,Thread,Context,File,Message\r\n"
                + "Warning,2023-11-14 22:13:20.123,Comp,7,ctx,a.log,\"say \"\"hi\"\", ok\nline2\"\r\n")
    }

    @Test func csvHandlesMissingValues() {
        let item = LogItem(id: 0, timestamp: nil, message: "plain", logLevel: .unknown, source: source)
        #expect(LogExport.csv([item], timeZone: utc).hasSuffix("\r\nUnknown,,,,,a.log,plain\r\n"))
    }

    @Test func tsvFlattensTabsAndLineBreaks() {
        let item = LogItem(id: 0, timestamp: nil, message: "a\tb\nc", component: "X", logLevel: .error, source: source)
        #expect(LogExport.tsv([item], timeZone: utc) == "Error\t\tX\t\t\ta.log\ta b c")
        #expect(LogExport.tsv([], timeZone: utc) == "")
    }

    @Test func goToTimeReplacesSeconds() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        let date = Date(timeIntervalSince1970: 1_700_000_000) // 22:13:20 UTC
        let result = GoToTimeSheet.date(date, withSecond: 5, calendar: calendar)
        #expect(calendar.component(.second, from: result) == 5)
        #expect(calendar.component(.minute, from: result) == 13)
    }
}

struct WindowPreferencesTests {
    @Test func preferenceKeysAreStable() {
        #expect(PreferenceKey.highlightWarningMessages == "highlightWarningMessages")
        #expect(PreferenceKey.highlightErrorMessages == "highlightErrorMessages")
        #expect(PreferenceKey.presentOpenFileDialogOnLoad == "presentOpenFileDialogOnLoad")
    }

    @Test func openDialogOnlyForPlainNewWindowWithSetting() {
        #expect(WindowPreferences.shouldPresentOpenDialog(setting: true, start: .empty))
        #expect(!WindowPreferences.shouldPresentOpenDialog(setting: false, start: .empty))
        #expect(!WindowPreferences.shouldPresentOpenDialog(setting: true, start: .files([URL(fileURLWithPath: "/tmp/a.log")])))
        #expect(!WindowPreferences.shouldPresentOpenDialog(setting: true, start: .restored))
    }
}

@MainActor
struct OpenRequestRouterTests {
    let a = URL(fileURLWithPath: "/tmp/a.log")
    let b = URL(fileURLWithPath: "/tmp/b.log")

    /// A stand-in for a window: records what it was asked to open
    final class FakeWindow {
        var accepted: [[URL]] = []
        var start: WindowStart?
        let id = UUID()
    }

    final class Opener {
        var opened: [OpenRequest.ID] = []
    }

    private func appear(_ router: OpenRequestRouter, _ window: FakeWindow, requestID: OpenRequest.ID? = nil, opener: Opener = Opener()) {
        window.start = router.windowAppeared(windowID: window.id, requestID: requestID,
                                             openWindow: { opener.opened.append($0) },
                                             accept: { window.accepted.append($0) })
    }

    @Test func coldLaunchRequestBeforeWindowIsTakenByFirstWindow() {
        let router = OpenRequestRouter()
        router.enqueue([a])
        router.enqueue([b])
        let opener = Opener()
        let first = FakeWindow()
        appear(router, first, opener: opener)
        #expect(first.start == .files([a]))     // exactly one window shows the first request, no dialog
        #expect(opener.opened.count == 1)       // the second request gets its own window
        #expect(router.pending.isEmpty)
        #expect(first.accepted.isEmpty)
    }

    @Test func coldLaunchWindowBeforeRequestClaimsIt() {
        let router = OpenRequestRouter()
        let opener = Opener()
        let first = FakeWindow()
        appear(router, first, opener: opener)
        #expect(first.start == .launching)      // no open dialog while files may still arrive
        router.enqueue([a])
        #expect(first.accepted == [[a]])
        #expect(opener.opened.isEmpty)          // no additional window
    }

    @Test func requestOpensNewWindowWhenAllWindowsHaveFiles() {
        let router = OpenRequestRouter()
        let opener = Opener()
        let first = FakeWindow()
        appear(router, first, opener: opener)
        router.windowIsBusy(first.id)
        router.enqueue([a, b])
        #expect(first.accepted.isEmpty)
        let requestID = try! #require(opener.opened.first)
        #expect(opener.opened.count == 1)
        // The new window carries the request id and gets exactly these files
        let second = FakeWindow()
        appear(router, second, requestID: requestID, opener: opener)
        #expect(second.start == .files([a, b]))
    }

    @Test func idleWindowIsClaimedOnlyOnce() {
        let router = OpenRequestRouter()
        let opener = Opener()
        let first = FakeWindow()
        appear(router, first, opener: opener)
        router.enqueue([a])
        router.enqueue([b])
        #expect(first.accepted == [[a]])
        #expect(opener.opened.count == 1)
    }

    @Test func closedWindowIsNotClaimed() {
        let router = OpenRequestRouter()
        let opener = Opener()
        let first = FakeWindow()
        appear(router, first, opener: opener)
        router.windowGone(first.id)
        router.enqueue([a])
        #expect(first.accepted.isEmpty)
        #expect(opener.opened.count == 1)
    }

    @Test func restoredWindowWithUnknownRequestStaysEmptyAndCanBeClaimed() {
        let router = OpenRequestRouter()
        let window = FakeWindow()
        appear(router, window, requestID: UUID())
        #expect(window.start == .restored)
        router.enqueue([a])
        #expect(window.accepted == [[a]])
    }

    @Test func firstWindowPresentsDialogOnlyAfterLaunchFinishedIfStillEmpty() {
        let router = OpenRequestRouter()
        var launchFinished = 0
        let window = FakeWindow()
        window.start = router.windowAppeared(windowID: window.id, requestID: nil, openWindow: { _ in },
                                             accept: { _ in }, launchDidFinish: { launchFinished += 1 })
        #expect(window.start == .launching)
        #expect(!WindowPreferences.shouldPresentOpenDialog(setting: true, start: .launching))
        router.launchDidFinish()
        #expect(launchFinished == 1)
        router.launchDidFinish()
        #expect(launchFinished == 1)
    }

    @Test func windowThatGotFilesDuringLaunchIsNotToldToPresentDialog() {
        let router = OpenRequestRouter()
        var launchFinished = 0
        let window = FakeWindow()
        _ = router.windowAppeared(windowID: window.id, requestID: nil, openWindow: { _ in },
                                  accept: { window.accepted.append($0) }, launchDidFinish: { launchFinished += 1 })
        router.enqueue([a])
        router.launchDidFinish()
        #expect(window.accepted == [[a]])
        #expect(launchFinished == 0)
    }

    @Test func plainNewWindowAfterLaunchIsEmptyAndPresentsDialog() {
        let router = OpenRequestRouter()
        router.launchDidFinish()
        let window = FakeWindow()
        appear(router, window)
        #expect(window.start == .empty)
        #expect(WindowPreferences.shouldPresentOpenDialog(setting: true, start: window.start ?? .restored))
    }
}
