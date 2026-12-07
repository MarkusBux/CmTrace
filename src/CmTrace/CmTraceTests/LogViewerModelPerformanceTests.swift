import Foundation
import Testing
import CmTraceParser
@testable import CmTrace

/// Timing harness for large logs. Runs only if `CMTRACE_PERF_FILE` points to a log file
/// (pass it to xcodebuild as `TEST_RUNNER_CMTRACE_PERF_FILE`). Prints the timings (visible in the test log of Xcode, not in xcodebuild output); asserts only generous limits.
@MainActor
struct LogViewerModelPerformanceTests {
    private nonisolated static let perfFile = ProcessInfo.processInfo.environment["CMTRACE_PERF_FILE"]

    private static func report(_ line: String) {
        print(line)
    }

    private static func time(_ label: String, _ body: () -> Void) -> Double {
        let clock = ContinuousClock()
        let d = clock.measure(body)
        let seconds = Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
        Self.report("PERF \(label): \(String(format: "%.3f", seconds)) s")
        return seconds
    }

    @Test(.enabled(if: perfFile != nil))
    func largeFile() async throws {
        let url = URL(fileURLWithPath: try #require(Self.perfFile))
        let size = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int)
        let model = LogViewerModel()
        let parseStart = ContinuousClock.now
        let parsed = try await CmLogFileLoader.default.parse(fileAt: url)
        Self.report("PERF parser only: \(ContinuousClock.now - parseStart) for \(parsed.count) entries")
        let itemStart = ContinuousClock.now
        let items = parsed.enumerated().map { LogItem($1, id: $0, source: url) }
        Self.report("PERF LogItem creation: \(ContinuousClock.now - itemStart) (\(items.count))")

        let clock = ContinuousClock()
        let loadTime = await clock.measure { await model.load([url]) }
        Self.report("PERF file: \(size / 1_000_000) MB, entries: \(model.totalEntriesCount), load: \(loadTime)")
        #expect(model.totalEntriesCount > 0)

        let sortTime = Self.time("sort by component") {
            model.sortOrder = [KeyPathComparator(\.componentSortKey)]
        }
        _ = Self.time("sort by timestamp descending") {
            model.sortOrder = [KeyPathComparator(\.timestampSortKey, order: .reverse)]
        }
        _ = Self.time("sort by thread") {
            model.sortOrder = [KeyPathComparator(\.threadIdSortKey)]
        }
        _ = Self.time("sort by level") {
            model.sortOrder = [KeyPathComparator(\.logLevelSortKey)]
        }
        _ = Self.time("sort back to default") { model.sortOrder = LogViewerModel.defaultSortOrder }
        let filterTime = Self.time("search 'error'") { model.searchText = "error" }
        Self.report("PERF visible after search: \(model.visibleEntries.count)")
        _ = Self.time("search 'zzzznomatch'") { model.searchText = "zzzznomatch" }
        _ = Self.time("clear search") { model.searchText = "" }
        _ = Self.time("severity token") { model.tokens = [.severity(.error)] }
        _ = Self.time("clear token") { model.tokens = [] }
        #expect(sortTime < 10 && filterTime < 10)
    }
}
