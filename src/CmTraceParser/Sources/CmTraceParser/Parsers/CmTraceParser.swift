//
//  CmTraceParser.swift
//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation

public struct CmTraceParser: LogFileParser {
   
    static func makePattern() -> Regex<(Substring, Message: Substring?, Time: Substring?, Date: Substring?, Component: Substring?, Context: Substring?, Type: Substring?, TID: Substring?, Reference: Substring?)> {
        /\<\!\[LOG\[(?<Message>.*)?\]LOG\]\!\>\<time=\"(?<Time>.+?)?\"\s+date=\"(?<Date>.+?)?\"\s+component=\"(?<Component>.+?)?\"\s+context=\"(?<Context>.*?)?\"\s+type=\"(?<Type>\d)?\"\s+thread=\"(?<TID>\d+)?\"\s+file=\"(?<Reference>.*)?\"\>/
            .ignoresCase()
            .dotMatchesNewlines()
    }
    
    let logStartToken = "<![LOG["
    let logEndToken = "]LOG]!>"
    
   
    public init(){}
    
    public func canParse(_ content: String) -> Bool {
        return content.contains(logStartToken) || content.contains(logEndToken)
    }
    
    
    public func parse(_ content: String) async -> [LogEntry] {
        let lines = getSingleRawEntries(content)
        return await lines.parseConcurrently { chunk in
            // One regex instance per chunk: sharing a single instance between tasks causes heavy contention.
            let pattern = Self.makePattern()
            let calendar = Calendar.current
            return chunk.map { Self.parseLineEntry($0, pattern: pattern, calendar: calendar) }
        }
    }
    
    /// An entry is complete once the next one starts, or when the last one has its closing `file="...">` part.
    /// Text after the end of the last complete entry (e.g. the beginning of the next start token) is held back.
    public func endOfCompleteRecords(in content: String) -> String.Index {
        guard let start = content.range(of: logStartToken, options: .backwards)?.lowerBound else { return content.startIndex }
        return content[start...].firstMatch(of: Self.makePattern())?.range.upperBound ?? start
    }

    private static func parseLineEntry(_ line: String.SubSequence, pattern: Regex<(Substring, Message: Substring?, Time: Substring?, Date: Substring?, Component: Substring?, Context: Substring?, Type: Substring?, TID: Substring?, Reference: Substring?)>, calendar: Calendar) -> LogEntry {
        // Work on a private copy: captures of a shared base string cause heavy reference-count contention across tasks.
        let line = String(line)
        if let match = line.firstMatch(of: pattern) {
            let message = match.output.Message ?? ""
            let threadId = match.output.TID.flatMap { Int($0) } ?? 0
            let type = match.output.Type.flatMap { Int($0) }.flatMap { LogEntry.Severity(rawValue: $0) } ?? LogEntry.Severity.unknown
            let component = match.output.Component ?? ""
            let context = match.output.Context ?? ""
            let file = match.output.Reference ?? ""
            
            var timestamp:Date? = nil

            if let date = match.output.Date, let time = match.output.Time {
                // The time may carry a trailing minute offset to UTC, e.g. `13:59:35.672+060`
                let (timeOnly, offset) = Timestamp.splitOffset(time)
                timestamp = Timestamp.parse(date: date, time: timeOnly, minuteOffsetToUtc: offset, calendar: calendar)
            }
            
            return LogEntry(String(message), threadId: threadId, timestamp: timestamp, component: String(component), logLevel: type, logFile: String(file),context: String(context))
        }
        
        return LogEntry(line)
    }
    
    /// Splits the content into raw entries. Continuation lines are collected and joined once per entry,
    /// which keeps the work linear for long multi-line entries.
    private func getSingleRawEntries(_ content: String) -> [String.SubSequence] {
        var entries:[String.SubSequence] = []
        var currentLines:[String.SubSequence] = []
        
        func flush() {
            switch currentLines.count {
            case 0: break
            case 1: entries.appendIfNotEmpty(currentLines[0])
            default: entries.appendIfNotEmpty(String.SubSequence(currentLines.joined(separator: "\n")))
            }
            currentLines.removeAll(keepingCapacity: true)
        }
        
        for rawLine in content.lines {
            // Check if this is the start of a new entry
            if let range = rawLine.range(of: logStartToken) {
                // If the token is at the start of the line, the current entry is complete.
                // Otherwise the part in front of the token still belongs to the current entry.
                if range.lowerBound != rawLine.startIndex {
                    currentLines.append(rawLine[..<range.lowerBound])
                }
                flush()
                
                // Start over with a new log entry
                currentLines.append(rawLine[range.lowerBound...])
            } else {
                // This is an additional line for an existing entry
                // as no `logStartToken` was found
                currentLines.append(rawLine)
            }
        }
        
        // The last entry is still pending after the final line
        flush()
        
        return entries
    }
}
