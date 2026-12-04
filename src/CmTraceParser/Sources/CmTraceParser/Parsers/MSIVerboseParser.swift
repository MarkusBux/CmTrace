//
//  MSIVerboseParser.swift
//  CmTraceParser
//

import Foundation

/// Parser for Windows Installer verbose logs (`msiexec /l*v`, e.g. `bgbisapiMSI.log`).
///
/// ```
/// === Verbose logging started: 14.09.2026  08:39:25  Build type: SHIP UNICODE 5.00.10011.00 ... ===
/// MSI (c) (04:34) [08:39:25:390]: Resetting cached policy values
/// MSI (s) (B8:60) [08:39:25:404]: ******* RunEngine:
///            ******* Product: C:\Apps\ConfigMgr\bin\x64\bgbisapi.msi
/// ```
/// Entry lines carry only a time of day, the date comes from the closest preceding `===` line. Its format depends on the
/// locale of the machine: `dd.MM.yyyy` or `M/d/yyyy` (the time may then be followed by `AM`/`PM`). When the time of day
/// wraps past midnight, the date advances by one day. Entries in front of the first `===` line have no timestamp.
///
/// `context` holds the side and the process/thread pair, e.g. `c 04:34` (written with `:` even if the log has `!`); the thread (hex) is the `threadId`.
/// Lines that start with neither `MSI (` nor `===` belong to the previous entry.
///
/// Severity heuristic: an entry is an `.error` if its message contains `Return value 3` (the failed result of an action) or
/// starts with `Error ` followed by a number (e.g. `Error 1603.`). Everything else is `.information`.
public struct MSIVerboseParser: LogFileParser {

    public init() {}

    public func canParse(_ content: String) -> Bool {
        let head = content.split(maxSplits: 10, omittingEmptySubsequences: true, whereSeparator: \.isNewline).prefix(10)
        guard let first = head.first else { return false }
        if first.hasPrefix("=== Verbose logging started:") { return true }
        return head.contains { Self.splitEntry($0) != nil }
    }

    public func parse(_ content: String) async -> [LogEntry] {
        await parse(content, continuingAfter: nil)
    }

    /// The date of the entries comes from `lastTimestamp` as long as there is no header line in `content`.
    public func parse(_ content: String, continuingAfter lastTimestamp: Date?) async -> [LogEntry] {
        let records = content.lines.groupingContinuations(isStart: Self.isStart)
        let days = Self.resolveDays(records, continuingAfter: lastTimestamp)
        return await records.parseConcurrently { chunk in
            let calendar = Calendar.current
            // `chunk` keeps the indices of `records`
            return chunk.indices.map { Self.parseRecord(records[$0], day: days[$0], calendar: calendar) }
        }
    }

    public func endOfCompleteRecords(in content: String) -> String.Index {
        // The last record may still get continuation lines
        content.startOfLastLine(where: Self.isStart) ?? content.startIndex
    }

    // MARK: - Line structure

    private static func isStart(_ line: Substring) -> Bool {
        line.hasPrefix("MSI (") || line.hasPrefix("===")
    }

    private typealias Entry = (side: Substring, process: Substring, thread: Substring, time: TimeOfDay, message: Substring)

    /// Time of day in `MSI (c) (04:34) [08:39:25:390]:`
    private typealias TimeOfDay = (hour: Int, minute: Int, second: Int, millisecond: Int)

    /// Splits `MSI (c) (04:34) [08:39:25:390]: message`. Only checks the structure.
    private static func splitEntry(_ line: Substring) -> Entry? {
        guard line.hasPrefix("MSI (") else { return nil }
        var rest = line.dropFirst(5)
        let side = rest.prefix(1)
        guard side == "c" || side == "s" else { return nil }
        rest = rest.dropFirst(1)
        guard rest.hasPrefix(") (") else { return nil }
        rest = rest.dropFirst(3)
        guard let close = rest.firstIndex(of: ")") else { return nil }
        // `!` instead of `:` appears for some processes, e.g. `(B8!04)`
        let ids = rest[..<close].split(omittingEmptySubsequences: false, whereSeparator: { $0 == ":" || $0 == "!" })
        guard ids.count == 2, ids.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isHexDigit) }) else { return nil }
        rest = rest[rest.index(after: close)...]
        guard rest.hasPrefix(" [") else { return nil }
        rest = rest.dropFirst(2)
        guard let timeClose = rest.firstIndex(of: "]") else { return nil }
        let parts = rest[..<timeClose].split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 4, let h = parts[0], let m = parts[1], let s = parts[2], let ms = parts[3],
              (0...23).contains(h), (0...59).contains(m), (0...60).contains(s) else { return nil }
        rest = rest[rest.index(after: timeClose)...]
        guard rest.hasPrefix(":") else { return nil }
        rest = rest.dropFirst(1)
        if rest.first == " " { rest = rest.dropFirst(1) }
        return (side, ids[0], ids[1], (h, m, s, ms), rest)
    }

    // MARK: - Dates

    /// Calendar day without time zone; `offset` is the number of days to add (midnight wrap-arounds).
    private struct Day: Sendable {
        var year: Int
        var month: Int
        var day: Int
        var offset = 0
    }

    /// Finds `<date> <time>` in a `===` line, e.g. `=== Verbose logging started: 14.09.2026  08:39:25  Build type: ...`
    private static func splitHeader(_ line: Substring) -> (day: Day, time: TimeOfDay)? {
        let tokens = line.split(separator: " ", omittingEmptySubsequences: true)
        for i in tokens.indices.dropLast() {
            guard let day = parseDay(tokens[i]), var time = parseTime(tokens[i + 1]) else { continue }
            if i + 2 < tokens.endIndex {
                switch tokens[i + 2].uppercased() {
                case "PM" where time.hour < 12: time.hour += 12
                case "AM" where time.hour == 12: time.hour = 0
                default: break
                }
            }
            return (day, time)
        }
        return nil
    }

    /// Parses `dd.MM.yyyy` and `M/d/yyyy`
    private static func parseDay(_ text: Substring) -> Day? {
        let separator: Character
        if text.contains(".") { separator = "." } else if text.contains("/") { separator = "/" } else { return nil }
        let parts = text.split(separator: separator, omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let a = parts[0], let b = parts[1], let year = parts[2], year >= 1000 else { return nil }
        let (month, day) = separator == "." ? (b, a) : (a, b)
        guard (1...12).contains(month), (1...31).contains(day) else { return nil }
        return Day(year: year, month: month, day: day)
    }

    /// Parses `HH:mm:ss`
    private static func parseTime(_ text: Substring) -> TimeOfDay? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, let h = parts[0], let m = parts[1], let s = parts[2],
              (0...23).contains(h), (0...59).contains(m), (0...60).contains(s) else { return nil }
        return (h, m, s, 0)
    }

    private static func secondsOfDay(_ t: TimeOfDay) -> Int { t.hour * 3_600 + t.minute * 60 + t.second }

    /// Determines the date of every record in one sequential pass (cheap, the actual parsing runs concurrently afterwards).
    private static func resolveDays(_ records: [Substring], continuingAfter lastTimestamp: Date?) -> [Day?] {
        var current: Day?
        var lastSeconds = 0
        if let lastTimestamp {
            let c = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: lastTimestamp)
            if let year = c.year, let month = c.month, let day = c.day {
                current = Day(year: year, month: month, day: day)
                lastSeconds = (c.hour ?? 0) * 3_600 + (c.minute ?? 0) * 60 + (c.second ?? 0)
            }
        }
        return records.map { record in
            // Only the first line of a record is relevant
            let line = record.prefix(while: { !$0.isNewline })
            if line.hasPrefix("===") {
                if let header = splitHeader(line) {
                    current = header.day
                    lastSeconds = secondsOfDay(header.time)
                    return current
                }
                return nil
            }
            guard current != nil, let entry = splitEntry(line) else { return nil }
            let seconds = secondsOfDay(entry.time)
            // A drop of more than 12 hours is a midnight wrap-around; smaller drops are jitter between threads
            if lastSeconds - seconds > 12 * 3_600 { current?.offset += 1 }
            lastSeconds = seconds
            return current
        }
    }

    // MARK: - Records

    private static func parseRecord(_ record: Substring, day: Day?, calendar: Calendar) -> LogEntry {
        // Work on a private copy: slices of a shared base string cause heavy reference-count contention across tasks.
        let record = String(record)
        var lines = record.lines[...]
        guard let first = lines.popFirst() else { return LogEntry(record) }
        // Continuation lines are joined with `\n`, regardless of the line endings in the file
        let continuation = lines.isEmpty ? "" : "\n" + lines.joined(separator: "\n")

        if first.hasPrefix("===") {
            var timestamp: Date?
            if let day, let header = splitHeader(first) {
                timestamp = makeDate(day, header.time, calendar: calendar)
            }
            return LogEntry(String(first) + continuation, threadId: nil, timestamp: timestamp, component: nil, logLevel: .information)
        }

        guard let entry = splitEntry(first) else { return LogEntry(record) }
        let message = String(entry.message) + continuation

        return LogEntry(message,
                        threadId: Int(entry.thread, radix: 16),
                        timestamp: day.flatMap { makeDate($0, entry.time, calendar: calendar) },
                        component: nil,
                        logLevel: severity(of: message),
                        context: "\(entry.side) \(entry.process):\(entry.thread)")
    }

    private static func makeDate(_ day: Day, _ time: TimeOfDay, calendar: Calendar) -> Date? {
        Timestamp.make(year: day.year, month: day.month, day: day.day + day.offset,
                       hour: time.hour, minute: time.minute, second: time.second, millisecond: time.millisecond,
                       calendar: calendar)
    }

    /// `Return value 3` marks a failed action; `Error <number>` at the start of the message is an installer error.
    private static func severity(of message: String) -> LogEntry.Severity {
        if message.hasPrefix("Error "), message.dropFirst(6).first?.isNumber == true { return .error }
        var search = message[...]
        while let range = search.range(of: "Return value 3") {
            if search[range.upperBound...].first?.isNumber != true { return .error }
            search = search[range.upperBound...]
        }
        return .information
    }
}
