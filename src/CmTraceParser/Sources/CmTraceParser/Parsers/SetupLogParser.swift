//
//  SetupLogParser.swift
//  CmTraceParser
//

import Foundation

/// Parser for the ConfigMgr "setup" logs (`BgbSetup.log`, `ComRegSetup.log`, `ConnectorSetup.log`, ...).
///
/// Every entry starts with a timestamp in angle brackets, followed by the message. Lines that do not start
/// with such a timestamp belong to the previous entry. The timestamp comes in three variants and has no offset
/// (local time):
/// ```
/// <02/19/19 15:33:13> SMSBGB Setup Started....
/// <02-19-2019 15:28:13> SMSExec COM registry setup started....
/// <Mon Sep 14 08:34:48 2026> Registered DLL C:\Apps\...
/// ```
public struct SetupLogParser: LogFileParser {

    public init() {}

    public func canParse(_ content: String) -> Bool {
        // Only the first three non-empty lines are inspected; `maxSplits` avoids splitting the whole content.
        let head = content.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isNewline).prefix(3)
        let calendar = Calendar.current
        return head.contains { line in
            guard let header = Self.splitHeader(line) else { return false }
            return Self.parseTimestamp(header.timestamp, calendar: calendar) != nil
        }
    }

    public func parse(_ content: String) async -> [LogEntry] {
        let records = content.lines.groupingContinuations { Self.splitHeader($0) != nil }
        return await records.parseConcurrently { chunk in
            let calendar = Calendar.current
            return chunk.map { Self.parseRecord($0, calendar: calendar) }
        }
    }

    public func endOfCompleteRecords(in content: String) -> String.Index {
        // The last record may still get continuation lines
        content.startOfLastLine(where: { Self.splitHeader($0) != nil }) ?? content.startIndex
    }

    /// Splits `<timestamp> message` into the timestamp text and the message. Only checks the structure.
    private static func splitHeader(_ line: Substring) -> (timestamp: Substring, message: Substring)? {
        guard line.first == "<", let close = line.firstIndex(of: ">") else { return nil }
        let afterClose = line.index(after: close)
        if afterClose != line.endIndex && line[afterClose] != " " { return nil }
        let timestamp = line[line.index(after: line.startIndex)..<close]
        // A timestamp is short and contains a time of day; this keeps ordinary text in angle brackets out.
        guard (14...30).contains(timestamp.count), timestamp.contains(":") else { return nil }
        let messageStart = afterClose == line.endIndex ? afterClose : line.index(after: afterClose)
        return (timestamp, line[messageStart...])
    }

    private static func parseRecord(_ record: Substring, calendar: Calendar) -> LogEntry {
        // Work on a private copy: slices of a shared base string cause heavy reference-count contention across tasks.
        let record = String(record)
        var lines = record.lines[...]
        guard let first = lines.popFirst(), let header = splitHeader(first) else {
            return LogEntry(record)
        }
        var message = String(header.message)
        for line in lines {
            message += "\n"
            message += line
        }
        return LogEntry(message,
                        threadId: nil,
                        timestamp: parseTimestamp(header.timestamp, calendar: calendar),
                        component: nil,
                        logLevel: .information)
    }

    /// Parses `MM/dd/yy HH:mm:ss`, `MM-dd-yyyy HH:mm:ss` and `EEE MMM d HH:mm:ss yyyy`.
    private static func parseTimestamp(_ text: Substring, calendar: Calendar) -> Date? {
        let parts = text.split(separator: " ", omittingEmptySubsequences: true)
        switch parts.count {
        case 2:
            return Timestamp.parse(date: parts[0], time: parts[1], minuteOffsetToUtc: nil, calendar: calendar)
        case 5 where parts[0].allSatisfy(\.isLetter):
            return Timestamp.parse(monthName: parts[1], day: parts[2], year: parts[4], time: parts[3], calendar: calendar)
        default:
            return nil
        }
    }
}
