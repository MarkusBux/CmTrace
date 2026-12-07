import Testing
import Foundation
@testable import CmTraceParser

@Suite("Incremental reading")
struct TailReadingTests {

    /// A temporary file that is removed when the test ends
    final class TempFile {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")

        init(_ data: Data = Data()) throws { try data.write(to: url) }
        deinit { try? FileManager.default.removeItem(at: url) }

        func append(_ data: Data) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        }

        func append(_ text: String) throws { try append(Data(text.utf8)) }

        func replace(with data: Data) throws { try data.write(to: url) }
        func truncateAndWrite(_ data: Data) throws {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try handle.truncate(atOffset: 0)
            try handle.write(contentsOf: data)
        }
    }

    static func cmEntry(_ i: Int, lines: Int = 1) -> String {
        let message = (["message \(i)"] + (1..<max(lines, 1)).map { "continuation \(i).\($0)" }).joined(separator: "\n")
        return "<![LOG[\(message)]LOG]!><time=\"10:00:\(String(format: "%02d", i % 60)).0000000\" date=\"11-29-2022\" component=\"Comp\" context=\"\" type=\"1\" thread=\"\(i)\" file=\"\">\n"
    }

    static func messages(_ entries: [LogEntry]) -> [String] { entries.map(\.message) }

    // MARK: - CmTrace format

    @Test func cmTraceEntryCompletedByLaterAppend() async throws {
        let loader = CmLogFileLoader.default
        let all = (0..<6).map { Self.cmEntry($0, lines: $0 % 2 == 0 ? 1 : 3) }
        let expected = (0..<6).map { i in i % 2 == 0 ? "message \(i)" : "message \(i)\ncontinuation \(i).1\ncontinuation \(i).2" }

        // Entry 2 is cut in the middle of its message
        let third = all[2]
        let cut = third.index(third.startIndex, offsetBy: 14)
        let file = try TempFile(Data((all[0] + all[1] + third[..<cut]).utf8))

        var (entries, state) = try await loader.parseInitial(fileAt: file.url)
        #expect(Self.messages(entries) == Array(expected[0..<2]))
        #expect(state.parser is CmTraceParser)
        var collected = entries

        // The rest of entry 2, entry 3 and the beginning of entry 4
        let fourth = all[3]
        try file.append(String(third[cut...]) + fourth + String(all[4].prefix(9)))
        var update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.didReset == false)
        // Entry 3 is complete by its closing part, entry 4 is only started
        #expect(Self.messages(update.entries) == Array(expected[2..<4]))
        collected += update.entries
        state = update.state

        // Nothing new: nothing returned
        update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.entries.isEmpty)
        #expect(update.didReset == false)
        state = update.state

        try file.append(String(all[4].dropFirst(9)) + all[5])
        update = try await loader.parseAppended(fileAt: file.url, state: state)
        collected += update.entries
        #expect(Self.messages(collected) == expected)
        #expect(update.state.byteOffset == (try Data(contentsOf: file.url)).count)

        // Same result as a full parse
        let full = try await loader.parse(fileAt: file.url)
        #expect(collected == full)
    }

    @Test func cmTraceByteWiseAppendsNeverLoseOrDuplicate() async throws {
        let loader = CmLogFileLoader.default
        let text = (0..<8).map { Self.cmEntry($0, lines: 1 + $0 % 3) }.joined()
        let bytes = Array(text.utf8)
        let file = try TempFile(Data(bytes[..<(bytes.count / 3)]))

        var (collected, state) = try await loader.parseInitial(fileAt: file.url)
        var position = bytes.count / 3
        while position < bytes.count {
            let next = min(position + 37, bytes.count)
            try file.append(Data(bytes[position..<next]))
            position = next
            let update = try await loader.parseAppended(fileAt: file.url, state: state)
            #expect(update.didReset == false)
            collected += update.entries
            state = update.state
        }
        let full = try await loader.parse(fileAt: file.url)
        #expect(collected == full)
        #expect(collected.count == 8)
    }

    // MARK: - Line based and multi-line formats

    @Test func lineBasedEntryWaitsForNewline() async throws {
        let loader = CmLogFileLoader.default
        let lines = MockData.Data2.split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
        let full = try await Self.parseAll(MockData.Data2)

        let head = lines[0..<3].joined(separator: "\n") + "\n" + lines[3].prefix(20)
        let file = try TempFile(Data(head.utf8))
        var (collected, state) = try await loader.parseInitial(fileAt: file.url)
        #expect(state.parser is CmTraceParser2)
        #expect(collected.count == 3)
        #expect(state.pendingText == String(lines[3].prefix(20)))

        try file.append(String(lines[3].dropFirst(20)))
        var update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.entries.isEmpty) // still no newline
        state = update.state

        try file.append("\n" + lines[4...].joined(separator: "\n") + "\n")
        update = try await loader.parseAppended(fileAt: file.url, state: state)
        collected += update.entries
        #expect(collected == full)
    }

    @Test func msiRecordCompletedByNextEntryStart() async throws {
        let loader = CmLogFileLoader.default
        let header = "=== Verbose logging started: 14.09.2026  08:39:25  Build type: SHIP ===\n"
        let file = try TempFile(Data((header + "MSI (c) (04:34) [08:39:25:390]: first\nMSI (s) (B8:60) [08:39:25:404]: ******* RunEngine:\n").utf8))

        var (collected, state) = try await loader.parseInitial(fileAt: file.url)
        #expect(state.parser is MSIVerboseParser)
        #expect(collected.count == 2) // header and `first`; RunEngine may still get continuation lines

        try file.append("           ******* Product: x.msi\n")
        var update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.entries.isEmpty)
        state = update.state

        try file.append("MSI (s) (B8:60) [08:39:25:500]: last\n")
        update = try await loader.parseAppended(fileAt: file.url, state: state)
        collected += update.entries
        #expect(update.entries.count == 1)
        #expect(update.entries[0].message == "******* RunEngine:\n           ******* Product: x.msi")

        let full = try await loader.parse(fileAt: file.url)
        #expect(collected.count == full.count - 1) // `last` is held back until the next entry starts
        #expect(collected == Array(full.dropLast()))
    }

    // MARK: - Encodings

    @Test("UTF-16 appends in arbitrary pieces keep the offset aligned", arguments: [true, false])
    func utf16Appends(littleEndian: Bool) async throws {
        let loader = CmLogFileLoader.default
        let text = MSIVerboseParserTests.sample + "\nMSI (c) (04:34) [08:39:29:000]: Grüße 😀 end\n"
        let encoding: String.Encoding = littleEndian ? .utf16LittleEndian : .utf16BigEndian
        let bom = Data(littleEndian ? [0xFF, 0xFE] : [0xFE, 0xFF])
        let bytes = bom + text.data(using: encoding)!

        let expectedFile = try TempFile(bytes)
        let full = try await loader.parse(fileAt: expectedFile.url)

        let file = try TempFile(bytes.prefix(101)) // odd length
        var (collected, state) = try await loader.parseInitial(fileAt: file.url)
        #expect(state.byteOffset % 2 == 0)
        var position = 101
        while position < bytes.count {
            let next = min(position + 53, bytes.count)
            try file.append(bytes[position..<next])
            position = next
            let update = try await loader.parseAppended(fileAt: file.url, state: state)
            #expect(update.state.byteOffset % 2 == 0)
            collected += update.entries
            state = update.state
        }
        // The last entry is held back until the next one starts
        try file.append(encoding == .utf16LittleEndian ? "MSI (c) (04:34) [08:39:30:000]: x\n".data(using: encoding)! : "MSI (c) (04:34) [08:39:30:000]: x\n".data(using: encoding)!)
        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        collected += update.entries
        #expect(collected == full)
        #expect(collected.last?.message == "Grüße 😀 end")
    }

    @Test func utf8MultiByteCharacterSplitAcrossAppends() async throws {
        let loader = CmLogFileLoader.default
        let line = "text with Grüße $$<COMP><11-30-2022 01:03:34.174-60><thread=1 file=\"\">\n"
        let bytes = Array(line.utf8)
        let split = bytes.firstIndex(of: 0xC3)! + 1 // in the middle of "ü"
        let file = try TempFile(Data(MockData.Data2.utf8) + Data("\n".utf8) + Data(bytes[..<split]))
        var (collected, state) = try await loader.parseInitial(fileAt: file.url)
        let initialCount = collected.count

        try file.append(Data(bytes[split...]))
        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        collected += update.entries
        state = update.state
        #expect(collected.count == initialCount + 1)
        #expect(collected.last?.message.contains("Grüße") == true)
    }

    @Test func preallocatedNulPaddingIsOverwrittenInPlace() async throws {
        let loader = CmLogFileLoader.default
        let first = Self.cmEntry(0) + Self.cmEntry(1)
        let padding = Data(repeating: 0, count: 2048)
        let file = try TempFile(Data(first.utf8) + padding)

        var (collected, state) = try await loader.parseInitial(fileAt: file.url)
        #expect(collected.count == 2)
        #expect(state.byteOffset == first.utf8.count)

        // Overwrite the padding without changing the file size
        let handle = try FileHandle(forWritingTo: file.url)
        try handle.seek(toOffset: UInt64(first.utf8.count))
        try handle.write(contentsOf: Data((Self.cmEntry(2) + Self.cmEntry(3)).utf8))
        try handle.close()

        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        collected += update.entries
        state = update.state
        #expect(update.didReset == false)
        #expect(Self.messages(collected) == ["message 0", "message 1", "message 2", "message 3"])
    }

    // MARK: - Rotation

    @Test func truncatedFileIsReadFromScratch() async throws {
        let loader = CmLogFileLoader.default
        let file = try TempFile(Data((0..<5).map { Self.cmEntry($0) }.joined().utf8))
        let (entries, state) = try await loader.parseInitial(fileAt: file.url)
        #expect(entries.count == 5)

        // Rolled over: new, shorter content in the same file
        try file.truncateAndWrite(Data((Self.cmEntry(10) + Self.cmEntry(11)).utf8))
        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.didReset)
        #expect(Self.messages(update.entries) == ["message 10", "message 11"])

        // The state follows the new file
        try file.append(Self.cmEntry(12))
        let next = try await loader.parseAppended(fileAt: file.url, state: update.state)
        #expect(next.didReset == false)
        #expect(Self.messages(next.entries) == ["message 12"])
    }

    @Test func rewrittenFileLargerThanBeforeIsDetectedByItsBeginning() async throws {
        let loader = CmLogFileLoader.default
        let file = try TempFile(Data((0..<2).map { Self.cmEntry($0) }.joined().utf8))
        let (_, state) = try await loader.parseInitial(fileAt: file.url)

        try file.truncateAndWrite(Data((20..<26).map { Self.cmEntry($0) }.joined().utf8))
        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.didReset)
        #expect(update.entries.count == 6)
        #expect(update.entries.first?.message == "message 20")
    }

    @Test func replacedFileIsReadFromScratch() async throws {
        let loader = CmLogFileLoader.default
        let file = try TempFile(Data((0..<3).map { Self.cmEntry($0) }.joined().utf8))
        let (_, state) = try await loader.parseInitial(fileAt: file.url)

        // Same name, new file (e.g. rename + create): the contents start with the same bytes, only the identity differs
        let other = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).tmp")
        try Data((0..<6).map { Self.cmEntry($0) }.joined().utf8).write(to: other)
        _ = try FileManager.default.replaceItemAt(file.url, withItemAt: other)

        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.didReset)
        #expect(update.entries.count == 6)
    }

    @Test func rotationToEmptyFileKeepsFollowing() async throws {
        let loader = CmLogFileLoader.default
        let file = try TempFile(Data(Self.cmEntry(0).utf8))
        let (_, state) = try await loader.parseInitial(fileAt: file.url)

        try file.truncateAndWrite(Data())
        let update = try await loader.parseAppended(fileAt: file.url, state: state)
        #expect(update.didReset)
        #expect(update.entries.isEmpty)

        try file.append(Self.cmEntry(1))
        let next = try await loader.parseAppended(fileAt: file.url, state: update.state)
        #expect(Self.messages(next.entries) == ["message 1"])
    }

    // MARK: - Errors

    @Test func initialReadReportsOutcomes() async throws {
        let empty = try TempFile(Data(repeating: 0, count: 128))
        await #expect(throws: LogFileLoaderError.noContent) { _ = try await CmLogFileLoader.default.parseInitial(fileAt: empty.url) }

        let unknown = try TempFile(Data("nothing\nto see\n".utf8))
        await #expect(throws: LogFileLoaderError.unsupportedFormat) { _ = try await CmLogFileLoader.default.parseInitial(fileAt: unknown.url) }

        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        await #expect(throws: CocoaError.self) { _ = try await CmLogFileLoader.default.parseInitial(fileAt: missing) }
    }

    @Test func appendedReadOfDeletedFileThrows() async throws {
        let file = try TempFile(Data(Self.cmEntry(0).utf8))
        let (_, state) = try await CmLogFileLoader.default.parseInitial(fileAt: file.url)
        try FileManager.default.removeItem(at: file.url)
        await #expect(throws: CocoaError.self) { _ = try await CmLogFileLoader.default.parseAppended(fileAt: file.url, state: state) }
    }

    // MARK: -

    static func parseAll(_ content: String) async throws -> [LogEntry] {
        let file = try TempFile(Data(content.utf8))
        return try await CmLogFileLoader.default.parse(fileAt: file.url)
    }
}
