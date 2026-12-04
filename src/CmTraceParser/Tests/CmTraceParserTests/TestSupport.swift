import Foundation
@testable import CmTraceParser

enum TestSupport {
    static let allData: [(name: String, content: String)] = [
        ("Data1", MockData.Data1),
        ("Data2", MockData.Data2),
        ("Data3", MockData.Data3),
        ("Data4", MockData.Data4),
        ("Data5", MockData.Data5),
        ("Data6", MockData.Data6),
    ]

    /// Same parsers and order as `CmLogFileLoader.default`.
    static func registry() -> ParserRegistry {
        ParserRegistry([CmTraceParser(), CmTraceParser2(), SetupLogParser(), WorkerLogParser()])
    }

    /// Parses `content` with the parser the default registry would pick.
    static func parse(_ content: String) async -> [LogEntry] {
        let registry = registry()
        guard let parser = registry.getParser(for: content) else { return [] }
        return await parser.parse(content)
    }

    /// Builds a date from UTC components.
    static func utc(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int, millis: Int = 0) -> Date {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second, nanosecond: millis * 1_000_000)
        return cal.date(from: comps)!
    }

    /// Builds a date from components in the current time zone (log lines without an offset are interpreted as local time).
    static func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int, _ second: Int, millis: Int = 0) -> Date {
        let comps = DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second, nanosecond: millis * 1_000_000)
        return Calendar.current.date(from: comps)!
    }
}
