//
//  CmTraceParser2.swift
//  CmTraceParser
//
//  Created by Markus Bux on 02.12.22.
//

import Foundation

public struct CmTraceParser2: LogFileParser {
   
    static let checkPattern = /\s{1,2}\$\$\<.*\>/.ignoresCase()
    typealias Pattern = Regex<(Substring, Message: Substring, Component: Substring, Timestamp: Substring, Offset: Substring, TID: Substring)>
    static func makePattern() -> Pattern {
        /^(?<Message>.*)\s{1,2}\$\$\<(?<Component>.*?)\><(?<Timestamp>.*?)(?<Offset>[-+]\d{1,3})\><thread=(?<TID>\d+).*\>/.ignoresCase().dotMatchesNewlines()
    }
    
   
    public init(){}
    
    public func canParse(_ content: String) -> Bool {
        // Only the first three lines are inspected; `maxSplits` avoids splitting the whole content.
        let head = content.split(maxSplits: 3, omittingEmptySubsequences: true, whereSeparator: \.isNewline).prefix(3)
        return head.contains { $0.firstMatch(of: Self.checkPattern) != nil }
    }
    
    
    public func parse(_ content: String) async -> [LogEntry] {
        return await content.lines.parseConcurrently { chunk in
            // One regex instance per chunk: sharing a single instance between tasks causes heavy contention.
            let pattern = Self.makePattern()
            let calendar = Calendar.current
            return chunk.map { Self.parseLineEntry($0, pattern: pattern, calendar: calendar) }
        }
    }
    
    private static func parseLineEntry(_ line: String.SubSequence, pattern: Pattern, calendar: Calendar) -> LogEntry {
        // Work on a private copy: captures of a shared base string cause heavy reference-count contention across tasks.
        let line = String(line)
        if let match = line.firstMatch(of: pattern) {
            let message = match.output.Message
            let threadId = Int(match.output.TID) ?? 0
            let type = LogEntry.Severity.Information
            let component = match.output.Component
            
            // `Timestamp` looks like `11-30-2022 01:03:34.174`
            var timestamp:Date? = nil
            let parts = match.output.Timestamp.split(separator: " ", maxSplits: 1)
            if parts.count == 2 {
                timestamp = Timestamp.parse(date: parts[0], time: parts[1], minuteOffsetToUtc: Int(match.output.Offset) ?? 0, calendar: calendar)
            }
            
            return LogEntry(String(message), threadId: threadId, timestamp: timestamp, component: String(component), logLevel: type)
        }
        
        return LogEntry(line)
    }
}
