//
//  WorkerLogParser.swift
//  CmTraceParser
//

import Foundation

/// Parser for the ConfigMgr "worker" logs (e.g. `BusinessAppProcessWorker.log`).
///
/// ```
/// [8, PID:3816][02/19/2019 15:29:42] :Business App Process Worker starts
/// ```
/// The first number is the thread id, the process id is stored in `context` (`PID:3816`). The time has no offset
/// (local time). Lines that do not match the pattern belong to the previous entry.
public struct WorkerLogParser: LogFileParser {

    public init() {}

    public func canParse(_ content: String) -> Bool {
        let head = content.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isNewline).prefix(3)
        let calendar = Calendar.current
        return head.contains { line in
            guard let header = Self.splitHeader(line) else { return false }
            return Timestamp.parse(date: header.date, time: header.time, minuteOffsetToUtc: nil, calendar: calendar) != nil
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

    private typealias Header = (threadId: Int, pid: Int, date: Substring, time: Substring, message: Substring)

    /// Splits `[<tid>, PID:<pid>][MM/dd/yyyy HH:mm:ss] :<message>` into its parts. Only checks the structure.
    private static func splitHeader(_ line: Substring) -> Header? {
        guard line.first == "[", let close = line.firstIndex(of: "]") else { return nil }
        let ids = line[line.index(after: line.startIndex)..<close].split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false)
        guard ids.count == 2, let threadId = Int(ids[0]), ids[1].hasPrefix(" PID:"), let pid = Int(ids[1].dropFirst(5)) else { return nil }

        let rest = line[line.index(after: close)...]
        guard rest.hasPrefix("["), let timeClose = rest.firstIndex(of: "]") else { return nil }
        let stamp = rest[rest.index(after: rest.startIndex)..<timeClose].split(separator: " ", omittingEmptySubsequences: true)
        let tail = rest[rest.index(after: timeClose)...]
        guard stamp.count == 2, tail.hasPrefix(" :") else { return nil }
        return (threadId, pid, stamp[0], stamp[1], tail.dropFirst(2))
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
                        threadId: header.threadId,
                        timestamp: Timestamp.parse(date: header.date, time: header.time, minuteOffsetToUtc: nil, calendar: calendar),
                        component: nil,
                        logLevel: .information,
                        context: "PID:\(header.pid)")
    }
}
