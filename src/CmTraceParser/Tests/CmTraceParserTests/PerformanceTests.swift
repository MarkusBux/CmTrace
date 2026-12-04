import Testing
import Foundation
@testable import CmTraceParser

@Suite("Timestamp")
struct TimestampTests {
    @Test("matches DateFormatter", arguments: [-60, 0, 60, 330, -540])
    func matchesDateFormatter(offset: Int) throws {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: -offset * 60)
        formatter.dateFormat = "MM-dd-yyyy HH:mm:ss.SSS"
        let expected = try #require(formatter.date(from: "02-29-2024 23:59:58.123"))

        let actual = try #require(Timestamp.parse(date: "02-29-2024", time: "23:59:58.123", minuteOffsetToUtc: offset, calendar: .current))
        #expect(abs(actual.timeIntervalSince(expected)) < 0.001)
    }

    @Test func splitsOffset() {
        #expect(Timestamp.splitOffset("01:03:34.174-60").offset == -60)
        #expect(Timestamp.splitOffset("01:03:34.174+060").offset == 60)
        #expect(Timestamp.splitOffset("01:03:34.174-60").time == "01:03:34.174")
        #expect(Timestamp.splitOffset("13:59:35.6721099").offset == nil)
    }

    @Test func rejectsInvalidInput() {
        #expect(Timestamp.parse(date: "13-40-2022", time: "00:00:00.000", minuteOffsetToUtc: 0, calendar: .current) == nil)
        #expect(Timestamp.parse(date: "01-01-2022", time: "nonsense", minuteOffsetToUtc: nil, calendar: .current) == nil)
    }

    @Test func fractionOfSecondIsKept() throws {
        let date = try #require(Timestamp.parse(date: "11-29-2022", time: "13:59:35.6721099", minuteOffsetToUtc: 0, calendar: .current))
        #expect(abs(date.timeIntervalSince1970.truncatingRemainder(dividingBy: 1) - 0.6721099) < 0.0001)
    }
}

@Suite("Large inputs")
struct LargeInputTests {
    /// Repeats the mock data until it contains `count` copies, so chunked parsing is exercised.
    static func repeated(_ content: String, _ count: Int) -> String {
        Array(repeating: content, count: count).joined(separator: "\n")
    }

    @Test("order is preserved across chunks", arguments: [MockData.Data1, MockData.Data2])
    func orderIsPreserved(content: String) async {
        let single = await TestSupport.parse(content)
        let many = await TestSupport.parse(Self.repeated(content, 2_000))
        #expect(many.count == single.count * 2_000)
        #expect(many.map(\.message) == Array(repeating: single.map(\.message), count: 2_000).flatMap { $0 })
        #expect(many.map(\.timestamp) == Array(repeating: single.map(\.timestamp), count: 2_000).flatMap { $0 })
    }

    @Test func parsesLargeLogQuickly() async {
        let content = Self.repeated(MockData.Data3, 20_000)
        let clock = ContinuousClock()
        var entries: [LogEntry] = []
        let elapsed = await clock.measure { entries = await TestSupport.parse(content) }
        print("Parsed \(entries.count) entries from \(content.utf8.count / 1_000_000) MB in \(elapsed)")
        #expect(entries.count == 6 * 20_000)
    }
}
