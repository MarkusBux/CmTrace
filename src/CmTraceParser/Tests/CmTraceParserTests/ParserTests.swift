import Testing
import Foundation
@testable import CmTraceParser

// These tests document the behavior of the parsers.

@Suite("canParse")
struct CanParseTests {
    @Test("CmTraceParser recognizes the <![LOG[ format",
          arguments: [("Data1", true), ("Data2", false), ("Data3", true), ("Data4", true), ("Data5", false), ("Data6", true)])
    func cmTraceParserCanParse(name: String, expected: Bool) throws {
        let content = try #require(TestSupport.allData.first { $0.name == name }).content
        #expect(CmTraceParser().canParse(content) == expected)
    }

    @Test("CmTraceParser2 recognizes the $$< format",
          arguments: [("Data1", false), ("Data2", true), ("Data3", false), ("Data4", false), ("Data5", true), ("Data6", false)])
    func cmTraceParser2CanParse(name: String, expected: Bool) throws {
        let content = try #require(TestSupport.allData.first { $0.name == name }).content
        #expect(CmTraceParser2().canParse(content) == expected)
    }

    @Test func emptyStringIsNotParsableByCmTraceParser() {
        #expect(CmTraceParser().canParse("") == false)
    }

    @Test("CmTraceParser2.canParse handles content with fewer than 3 lines",
          arguments: ["", "one line", "one\ntwo", "text $$<COMP><01-01-2022 00:00:00.000+0><thread=1>"])
    func cmTraceParser2ShortContent(content: String) {
        let expected = content.contains("$$<")
        #expect(CmTraceParser2().canParse(content) == expected)
    }

    @Test func cmTraceParser2EmptyString() {
        #expect(CmTraceParser2().canParse("") == false)
    }
}

@Suite("Parsing")
struct ParsingTests {
    @Test("entry count", arguments: [("Data1", 8), ("Data2", 17), ("Data3", 6), ("Data4", 6), ("Data5", 17), ("Data6", 5)])
    func entryCount(name: String, expected: Int) async throws {
        let content = try #require(TestSupport.allData.first { $0.name == name }).content
        let entries = await TestSupport.parse(content)
        #expect(entries.count == expected)
    }

    @Test func data1FirstEntry() async throws {
        let entries = await TestSupport.parse(MockData.Data1)
        let first = try #require(entries.first)
        #expect(first.message == "Successfully")
        #expect(first.threadId == 153)
        #expect(first.logLevel == .information)
        #expect(first.component == "SMS_SERVICE_CONNECTOR_GenericDownloadWorker")
        // No offset in the time attribute: interpreted as local time.
        let expected = TestSupport.local(2022, 11, 29, 13, 59, 35, millis: 672)
        #expect(TestSupport.isClose(first.timestamp, expected))
    }

    @Test func lastEntryIsNotDropped() async throws {
        let entries = await TestSupport.parse(MockData.Data1)
        let last = try #require(entries.last)
        #expect(last.message.isEmpty == false)
        #expect(last.component == "SMS_SERVICE_CONNECTOR_GenericDownloadWorker")
    }

    @Test func data1ThreadIds() async {
        let entries = await TestSupport.parse(MockData.Data1)
        #expect(entries.map(\.threadId) == [153, 153, 153, 153, 137, 137, 137, 137])
    }

    @Test func messageWithQuotesAndBrackets() async {
        let entries = await TestSupport.parse(MockData.Data1)
        #expect(entries[5].message == "[GenericDownloadWorker_ANY] Worker is \"run-once\" and no timers will be created.")
    }

    @Test func data3EmptyMessageAndSeverity() async {
        let entries = await TestSupport.parse(MockData.Data3)
        #expect(entries[0].message == "")
        #expect(entries[0].logLevel == .information)
        #expect(entries[1].logLevel == .error)
        #expect(entries[1].threadId == 14)
    }

    @Test func data3MultilineMessages() async {
        let entries = await TestSupport.parse(MockData.Data3)
        #expect(entries[1].message == "IOCompletionCallback\nSystem.ComponentModel.Win32Exception (0x80004005): The specified network name is no longer available")
        #expect(entries[3].message == "IOCompletionCallback\nSystem.ComponentModel.Win32Exception (0x80004005):\nThe specified network name is no longer available")
        #expect(entries[4].message.hasPrefix("Processing\nincoming request"))
    }

    @Test func data3SecondEntryTimestamp() async throws {
        let entries = await TestSupport.parse(MockData.Data3)
        let expected = TestSupport.local(2022, 11, 30, 0, 0, 57, millis: 694)
        #expect(TestSupport.isClose(entries[1].timestamp, expected))
    }

    @Test func entryGluedToPreviousLineIsSplit() async {
        // Data3 has `...file=""><![LOG[Processing` on one line.
        let entries = await TestSupport.parse(MockData.Data3)
        #expect(entries[3].component == "Microsoft.Owin.Host.HttpListener.OwinHttpListener")
        #expect(entries[4].component == "Microsoft.ConfigurationManager.AdminService")
        #expect(entries[4].threadId == 20)
    }

    @Test func data4LeadingGarbageBecomesUnparsedEntry() async {
        let entries = await TestSupport.parse(MockData.Data4)
        let first = entries[0]
        #expect(first.message == "This is some dummy test]LOG]!><time=\"00:00:13.4128412\" date=\"11-30-2022\" component=\"Microsoft.ConfigurationManager.AdminService\" context=\"\" type=\"1\" thread=\"12\" file=\"\">")
        #expect(first.timestamp == nil)
        #expect(first.component == nil)
        #expect(first.logLevel == .information)
    }

    @Test func cmTraceParser2AppliesMinuteOffset() async throws {
        // "11-30-2022 01:03:34.174-60": offset -60 minutes => local time is UTC+1 => 00:03:34.174 UTC.
        let entries = await TestSupport.parse(MockData.Data2)
        let first = try #require(entries.first)
        let expected = TestSupport.utc(2022, 11, 30, 0, 3, 34, millis: 174)
        #expect(TestSupport.isClose(first.timestamp, expected))
        #expect(first.component == "SMS_COLLECTION_EVALUATOR")
        #expect(first.threadId == 4844)
        #expect(first.logLevel == .information)
        #expect(first.message == "SQL>>>>> Done. ") // trailing space: greedy capture before `\s{1,2}`
    }

    @Test func cmTraceParser2LastTimestamp() async throws {
        let entries = await TestSupport.parse(MockData.Data2)
        let last = try #require(entries.last)
        #expect(TestSupport.isClose(last.timestamp, TestSupport.utc(2022, 11, 30, 0, 8, 34, millis: 194)))
        #expect(last.message == "PF: Processing of file extensions starts ")
    }

    @Test func data2AndData5AreIdentical() async {
        let a = await TestSupport.parse(MockData.Data2)
        let b = await TestSupport.parse(MockData.Data5)
        #expect(a.map(\.message) == b.map(\.message))
        #expect(a.map(\.timestamp) == b.map(\.timestamp))
    }
}

@Suite("Registry and loader")
struct RegistryAndLoaderTests {
    @Test func registryPicksMatchingParser() {
        let registry = ParserRegistry([CmTraceParser(), CmTraceParser2()])
        #expect(registry.getParser(for: MockData.Data1) is CmTraceParser)
        #expect(registry.getParser(for: MockData.Data2) is CmTraceParser2)
    }

    @Test func registryIgnoresDuplicateParserTypes() {
        let registry = ParserRegistry(CmTraceParser())
        registry.registerParser(CmTraceParser())
        registry.registerParser(CmTraceParser2())
        #expect(registry.getParser(for: MockData.Data2) is CmTraceParser2)
    }

    @Test func loaderParsesUtf8File() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        try MockData.Data2.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        let entries = try await CmLogFileLoader.default.parse(fileAt: url)
        #expect(entries.count == 17)
    }

    @Test("loader decodes BOM-prefixed and UTF-16 files",
          arguments: [String.Encoding.utf16LittleEndian, .utf16BigEndian, .utf8])
    func loaderDecodesEncodings(encoding: String.Encoding) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        let bom: [UInt8] = switch encoding {
        case .utf16LittleEndian: [0xFF, 0xFE]
        case .utf16BigEndian: [0xFE, 0xFF]
        default: [0xEF, 0xBB, 0xBF]
        }
        var data = Data(bom)
        data.append(try #require(MockData.Data1.data(using: encoding)))
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let entries = try await CmLogFileLoader.default.parse(fileAt: url)
        #expect(entries.count == 8)
        #expect(entries.first?.message == "Successfully")
    }

    @Test func loaderIgnoresNulPaddingAndInnerBOMs() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        // CM preallocates logs with zero bytes; appended writers can leave extra BOMs mid-file
        var data = Data(repeating: 0, count: 64)
        data.append(Data([0xEF, 0xBB, 0xBF]))
        data.append(try #require(MockData.Data2.data(using: .utf8)))
        data.append(Data([0xEF, 0xBB, 0xBF]))
        data.append(Data(repeating: 0, count: 4096))
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let entries = try await CmLogFileLoader.default.parse(fileAt: url)
        #expect(entries.count == 17)
        #expect(entries.allSatisfy { $0.timestamp != nil })
    }

    @Test("loader throws noContent for empty, whitespace-only and NUL-only files",
          arguments: [Data(), Data("  \r\n\n \t".utf8), Data(repeating: 0, count: 4096), Data([0xFF, 0xFE, 0, 0, 0, 0])])
    func loaderThrowsNoContent(data: Data) async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: LogFileLoaderError.noContent) {
            _ = try await CmLogFileLoader.default.parse(fileAt: url)
        }
    }

    @Test func loaderPropagatesReadErrors() async {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        await #expect(throws: CocoaError.self) {
            _ = try await CmLogFileLoader.default.parse(fileAt: url)
        }
    }

    @Test func loaderErrorsHaveDescriptions() {
        #expect(LogFileLoaderError.noContent.errorDescription == "The file has no log content.")
        #expect(LogFileLoaderError.unsupportedFormat.errorDescription == "The log format is not supported.")
        #expect(LogFileLoaderError.noContent.localizedDescription == "The file has no log content.")
    }

    @Test func loaderThrowsForUnknownContent() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("cmtrace-\(UUID().uuidString).log")
        try "nothing\nto\nsee here\n".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        await #expect(throws: LogFileLoaderError.unsupportedFormat) {
            _ = try await CmLogFileLoader.default.parse(fileAt: url)
        }
    }
}

@Suite("Setup and worker logs")
struct SetupAndWorkerTests {
    private static let setupSamples = [MockData.SetupSlash, MockData.SetupDash, MockData.SetupNamed]

    @Test func setupParserCanParse() {
        for content in Self.setupSamples { #expect(SetupLogParser().canParse(content)) }
        #expect(SetupLogParser().canParse(MockData.Worker) == false)
        #expect(SetupLogParser().canParse("") == false)
        #expect(SetupLogParser().canParse("<not a date> text\n<12:00> text") == false)
        #expect(SetupLogParser().canParse("plain text\nwithout header") == false)
    }

    @Test func workerParserCanParse() {
        #expect(WorkerLogParser().canParse(MockData.Worker))
        for content in Self.setupSamples { #expect(WorkerLogParser().canParse(content) == false) }
        #expect(WorkerLogParser().canParse("") == false)
        #expect(WorkerLogParser().canParse("[8, PID:x][02/19/2019 15:29:42] :text") == false)
    }

    @Test("existing data is not claimed by the new parsers", arguments: ["Data1", "Data2", "Data3", "Data4", "Data5", "Data6"])
    func existingDataStaysWithOldParsers(name: String) throws {
        let content = try #require(TestSupport.allData.first { $0.name == name }).content
        #expect(SetupLogParser().canParse(content) == false)
        #expect(WorkerLogParser().canParse(content) == false)
        let parser = try #require(TestSupport.registry().getParser(for: content))
        #expect(parser is CmTraceParser || parser is CmTraceParser2)
    }

    @Test func registryRoutesNewFormats() throws {
        let registry = TestSupport.registry()
        for content in Self.setupSamples { #expect(try #require(registry.getParser(for: content)) is SetupLogParser) }
        #expect(try #require(registry.getParser(for: MockData.Worker)) is WorkerLogParser)
    }

    @Test("entry count including continuation lines",
          arguments: [(MockData.SetupSlash, 4), (MockData.SetupDash, 4), (MockData.SetupNamed, 3), (MockData.Worker, 4)])
    func entryCount(content: String, expected: Int) async {
        #expect(await TestSupport.parse(content).count == expected)
    }

    @Test func setupSlashEntries() async throws {
        let entries = await TestSupport.parse(MockData.SetupSlash)
        #expect(TestSupport.isClose(entries[1].timestamp, TestSupport.local(2019, 2, 19, 15, 33, 13)))
        #expect(entries[1].message == "SMSBGB Setup Started....")
        #expect(entries[1].logLevel == .information)
        #expect(entries[1].component == nil)
        #expect(entries[1].threadId == nil)
        #expect(entries[2].message.hasSuffix("SMSBGB 0\n        second line of the parameters"))
        #expect(TestSupport.isClose(entries[3].timestamp, TestSupport.local(2019, 2, 19, 15, 33, 15)))
    }

    @Test func setupDashTimestamps() async throws {
        let entries = await TestSupport.parse(MockData.SetupDash)
        #expect(TestSupport.isClose(entries[0].timestamp, TestSupport.local(2019, 2, 19, 15, 28, 13)))
        #expect(TestSupport.isClose(entries[3].timestamp, TestSupport.local(2019, 2, 19, 16, 35, 22)))
    }

    @Test func setupNamedTimestamps() async throws {
        let entries = await TestSupport.parse(MockData.SetupNamed)
        #expect(TestSupport.isClose(entries[0].timestamp, TestSupport.local(2026, 9, 14, 8, 34, 48)))
        #expect(TestSupport.isClose(entries[2].timestamp, TestSupport.local(2026, 9, 1, 9, 5, 7)))
        #expect(entries[1].message.hasPrefix("Registered DLL"))
    }

    @Test func workerEntries() async throws {
        let entries = await TestSupport.parse(MockData.Worker)
        let first = entries[0]
        #expect(first.message == "Business App Process Worker starts")
        #expect(first.threadId == 8)
        #expect(first.context == "PID:3816")
        #expect(first.logLevel == .information)
        #expect(TestSupport.isClose(first.timestamp, TestSupport.local(2019, 2, 19, 15, 29, 42)))
        #expect(entries[2].threadId == 12)
        #expect(entries[2].message.hasSuffix("businessappprocess.box\ncontinuation of the previous message"))
        #expect(TestSupport.isClose(entries[3].timestamp, TestSupport.local(2019, 2, 19, 15, 29, 44)))
    }

    @Test func leadingContinuationLineBecomesOwnEntry() async {
        let entries = await TestSupport.parse("<02/19/19 15:33:13> first\n<broken\n")
        #expect(entries.count == 1)
        #expect(entries[0].message == "first\n<broken")
    }

    @Test func manyEntriesKeepOrderAcrossChunks() async {
        let content = (0..<9_000).map { "[\($0), PID:1][02/19/2019 15:29:42] :msg \($0)\nextra \($0)" }.joined(separator: "\n")
        let entries = await WorkerLogParser().parse(content)
        #expect(entries.count == 9_000)
        #expect(entries.enumerated().allSatisfy { $0.element.threadId == $0.offset && $0.element.message == "msg \($0.offset)\nextra \($0.offset)" })
    }
}
