//
//  CmLogFileLoader+Tail.swift
//  CmTraceParser
//

import Foundation

/// Incremental reading of a log file that is still being written ("live tail").
///
/// ```
/// var (entries, state) = try await loader.parseInitial(fileAt: url)
/// // ... later, e.g. when the file changed:
/// let update = try await loader.parseAppended(fileAt: url, state: state)
/// state = update.state
/// if update.didReset { /* replace all entries */ } else { /* append update.entries */ }
/// ```
extension CmLogFileLoader {

    /// The position of an incremental read. Pass it back to `parseAppended(fileAt:state:)`.
    public struct TailState: Sendable {
        /// Number of bytes of the file that have been consumed so far
        public internal(set) var byteOffset: Int

        /// Decoded text that has been read, but is not parsed yet because its last entry may be incomplete
        public internal(set) var pendingText: String

        let identity: FileIdentity
        /// The first bytes of the file, used to detect a file that was replaced by another one with the same identity
        var head: Data
        let encoding: TailEncoding
        let parser: any LogFileParser
        /// The timestamp of the last parsed entry that has one, for parsers that depend on earlier entries
        var lastTimestamp: Date?
    }

    /// Reads the whole file like `parse(fileAt:)`, but additionally returns the state needed to read what is appended later.
    ///
    /// An incomplete last entry is held back in the state and not part of `entries`.
    ///
    /// - Throws: `LogFileLoaderError.noContent` and `LogFileLoaderError.unsupportedFormat` like `parse(fileAt:)`,
    ///   or the error of the underlying read.
    public func parseInitial(fileAt file: URL) async throws -> (entries: [LogEntry], state: TailState) {
        let snapshot = try await Self.readSnapshot(of: file, from: 0)
        return try await start(with: snapshot, previousParser: nil)
    }

    /// Reads only the bytes after `state.byteOffset` and parses the entries that are complete now.
    ///
    /// The bytes are decoded with the encoding and parsed with the parser that were determined by `parseInitial(fileAt:)`.
    /// An incomplete trailing entry is held back until more content arrives: for multi-line formats until the next entry starts
    /// (or, for CmTrace logs, the closing `file="...">` was written), for line based formats until the line is terminated.
    ///
    /// If the file was rotated (it is smaller than before, has another identity or another beginning), it is read from the start
    /// and `didReset` is `true`: `entries` then replace everything read before instead of being appended.
    ///
    /// - Throws: the error of the underlying read.
    public func parseAppended(fileAt file: URL, state: TailState) async throws -> (entries: [LogEntry], state: TailState, didReset: Bool) {
        let snapshot = try await Self.readSnapshot(of: file, from: state.byteOffset)

        let rotated = snapshot.identity != state.identity
            || snapshot.size < state.byteOffset
            || !snapshot.head.starts(with: state.head)
        if rotated {
            let fresh = try await Self.readSnapshot(of: file, from: 0)
            let result = try await start(with: fresh, previousParser: state.parser)
            return (result.entries, result.state, true)
        }

        var state = state
        state.head = snapshot.head
        guard !snapshot.data.isEmpty else { return ([], state, false) }

        let chunk = Self.decodeChunk(snapshot.data, encoding: state.encoding)
        guard chunk.consumed > 0 else { return ([], state, false) }
        state.byteOffset += chunk.consumed

        let (entries, pending) = await Self.parseCompleteRecords(state.pendingText + Self.sanitize(chunk.text),
                                                                 with: state.parser, continuingAfter: state.lastTimestamp)
        state.pendingText = pending
        state.lastTimestamp = entries.lazy.compactMap(\.timestamp).last ?? state.lastTimestamp
        return (entries, state, false)
    }

    // MARK: - Implementation

    /// Identity of a file on disk; it changes when a file is replaced (e.g. a log is rolled over)
    struct FileIdentity: Sendable, Hashable {
        let device: Int64
        let inode: UInt64
    }

    enum TailEncoding: Sendable {
        case utf8, utf16LittleEndian, utf16BigEndian, windowsCP1252
    }

    private struct Snapshot {
        var identity: FileIdentity
        var size: Int
        var head: Data
        /// The bytes from the requested offset on; empty if the file is smaller than the offset
        var data: Data
    }

    private static let headLength = 64

    private static func readSnapshot(of file: URL, from offset: Int) async throws -> Snapshot {
        try await Task {
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }

            var info = stat()
            guard fstat(handle.fileDescriptor, &info) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
            let size = Int(info.st_size)

            try handle.seek(toOffset: 0)
            let head = try handle.read(upToCount: headLength) ?? Data()
            var data = Data()
            if offset <= size {
                try handle.seek(toOffset: UInt64(offset))
                data = try handle.readToEnd() ?? Data()
            }
            return Snapshot(identity: FileIdentity(device: Int64(info.st_dev), inode: UInt64(info.st_ino)),
                            size: size, head: head, data: data)
        }.value
    }

    /// Starts reading at the beginning of the file. `previousParser` is used when the file has no recognizable content (yet)
    /// after a rotation; for a first read this is an error instead.
    private func start(with snapshot: Snapshot, previousParser: (any LogFileParser)?) async throws -> (entries: [LogEntry], state: TailState) {
        let (encoding, bomLength) = Self.detectEncoding(snapshot.data)
        let chunk = Self.decodeChunk(snapshot.data.dropFirst(bomLength), encoding: encoding)
        let text = Self.sanitize(chunk.text)

        let parser: any LogFileParser
        if text.contains(where: { !$0.isWhitespace }) {
            guard let found = parserRegistry.getParser(for: text) ?? previousParser else {
                throw LogFileLoaderError.unsupportedFormat
            }
            parser = found
        } else if let previousParser {
            parser = previousParser
        } else {
            throw LogFileLoaderError.noContent
        }

        let (entries, pending) = await Self.parseCompleteRecords(text, with: parser)
        let state = TailState(byteOffset: bomLength + chunk.consumed,
                              pendingText: pending,
                              identity: snapshot.identity,
                              head: snapshot.head,
                              encoding: encoding,
                              parser: parser,
                              lastTimestamp: entries.lazy.compactMap(\.timestamp).last)
        return (entries, state)
    }

    /// Parses the complete leading part of `text` and returns the rest as pending text
    private static func parseCompleteRecords(_ text: String, with parser: any LogFileParser,
                                             continuingAfter lastTimestamp: Date? = nil) async -> (entries: [LogEntry], pending: String) {
        let end = parser.endOfCompleteRecords(in: text)
        guard end > text.startIndex else { return ([], text) }
        let entries = await parser.parse(String(text[..<end]), continuingAfter: lastTimestamp)
        return (entries, String(text[end...]))
    }

    /// Detects the encoding like `decode(_:)` and returns the length of the byte order mark
    private static func detectEncoding(_ data: Data) -> (TailEncoding, bomLength: Int) {
        let bytes = [UInt8](data.prefix(3))
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { return (.utf8, 3) }
        if bytes.starts(with: [0xFF, 0xFE]) { return (.utf16LittleEndian, 2) }
        if bytes.starts(with: [0xFE, 0xFF]) { return (.utf16BigEndian, 2) }
        let complete = data.prefix(completeLength(of: data, encoding: .utf8))
        return (String(data: complete, encoding: .utf8) != nil ? .utf8 : .windowsCP1252, 0)
    }

    /// Decodes as many bytes as possible and reports how many were used. Not consumed are
    /// - trailing NUL bytes: CM preallocates log files with zeros that are overwritten in place later
    /// - an incomplete multi-byte sequence at the end (UTF-8, UTF-16 surrogate pair or half a UTF-16 unit)
    ///
    /// They are read again with the next call, which keeps the byte offset on a character boundary.
    private static func decodeChunk(_ data: Data, encoding: TailEncoding) -> (text: String, consumed: Int) {
        let consumed = completeLength(of: data, encoding: encoding)
        let usable = data.prefix(consumed)
        let text: String
        switch encoding {
        case .utf8:
            text = String(decoding: usable, as: UTF8.self)
        case .utf16LittleEndian, .utf16BigEndian:
            let bytes = [UInt8](usable)
            let little = encoding == .utf16LittleEndian
            let units = stride(from: 0, to: bytes.count - 1, by: 2).map { i in
                little ? UInt16(bytes[i]) | UInt16(bytes[i + 1]) << 8 : UInt16(bytes[i]) << 8 | UInt16(bytes[i + 1])
            }
            text = String(decoding: units, as: UTF16.self)
        case .windowsCP1252:
            text = String(data: usable, encoding: .windowsCP1252) ?? String(decoding: usable, as: UTF8.self)
        }
        return (text, consumed)
    }

    /// The number of leading bytes of `data` that can be decoded now, see `decodeChunk(_:encoding:)`
    private static func completeLength(of data: Data, encoding: TailEncoding) -> Int {
        let bytes = [UInt8](data)
        var end = bytes.count
        while end > 0 && bytes[end - 1] == 0 { end -= 1 }

        switch encoding {
        case .utf8:
            // Look back for the lead byte of the last character
            var lead = end - 1
            while lead >= 0 && lead > end - 4 && bytes[lead] & 0xC0 == 0x80 { lead -= 1 }
            if lead >= 0 {
                let byte = bytes[lead]
                let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
                if lead + length > end { end = lead }
            }
        case .utf16LittleEndian, .utf16BigEndian:
            if end % 2 == 1 {
                // Zeros were trimmed from the second byte of a unit: put it back
                end = end < bytes.count ? end + 1 : end - 1
            }
            if end >= 2 {
                let high = encoding == .utf16LittleEndian ? bytes[end - 1] : bytes[end - 2]
                // High surrogate (D800...DBFF) at the end: its low surrogate is missing
                if (0xD8...0xDB).contains(high) { end -= 2 }
            }
        case .windowsCP1252:
            break
        }
        return end
    }
}
