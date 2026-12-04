//
//  LogFileParser.swift
//  CmTraceParser
//
//  Created by Markus Bux on 01.12.22.
//

import Foundation

public protocol LogFileParser: Sendable {
    func canParse(_ content: String) -> Bool
    func parse(_ content: String) async -> [LogEntry]

    /// Parses content that continues a log of which the entries up to `lastTimestamp` were already parsed.
    ///
    /// Used for incremental reading by parsers whose entries depend on earlier ones (e.g. a date that is only written in a
    /// header). `lastTimestamp` is the timestamp of the last parsed entry that had one. The default ignores it.
    func parse(_ content: String, continuingAfter lastTimestamp: Date?) async -> [LogEntry]

    /// Marks the end of the leading part of `content` that consists of complete entries only.
    ///
    /// Used for incremental reading: the text from the returned index on may still grow (an entry that is being written)
    /// and is held back until more content is available. The default treats every line as an entry, so everything up to the
    /// last newline is complete.
    func endOfCompleteRecords(in content: String) -> String.Index
}

extension LogFileParser {
    public func parse(_ content: String, continuingAfter lastTimestamp: Date?) async -> [LogEntry] {
        await parse(content)
    }

    public func endOfCompleteRecords(in content: String) -> String.Index {
        guard let newline = content.lastIndex(where: \.isNewline) else { return content.startIndex }
        return content.index(after: newline)
    }
}
