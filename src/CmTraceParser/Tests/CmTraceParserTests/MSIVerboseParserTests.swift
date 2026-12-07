import Testing
import Foundation
@testable import CmTraceParser

@Suite("MSI verbose logs")
struct MSIVerboseParserTests {
    static let sample = """
=== Verbose logging started: 14.09.2026  08:39:25  Build type: SHIP UNICODE 5.00.10011.00  Calling process: C:\\Apps\\rolesetup.exe ===
MSI (c) (04:34) [08:39:25:390]: Resetting cached policy values
MSI (s) (B8:60) [08:39:25:404]: ******* RunEngine:
           ******* Product: C:\\Apps\\bgbisapi.msi
           ******* Action: 
MSI (s) (B8:60) [08:39:26:100]: Note: 1: 2203 2: C:\\WINDOWS\\Installer\\x.ipi 3: -2147287038 
Action ended 08:39:26: CostInitialize. Return value 3.
MSI (s) (B8:60) [08:39:27:000]: Error 1603. Fatal error during installation.
MSI (c) (04:34) [08:39:27:500]: Return value 30 is not an error
=== Verbose logging stopped: 14.09.2026  08:39:28 ===
"""

    @Test func canParse() {
        #expect(MSIVerboseParser().canParse(Self.sample))
        #expect(MSIVerboseParser().canParse("\n\n=== Verbose logging started: 9/14/2026  8:39:25  Build type: SHIP ==="))
        #expect(MSIVerboseParser().canParse("MSI (s) (B8:60) [08:39:25:404]: text\nmore"))
        #expect(MSIVerboseParser().canParse("") == false)
        #expect(MSIVerboseParser().canParse("MSI (x) (B8:60) [08:39:25:404]: text") == false)
        #expect(MSIVerboseParser().canParse("MSI (c) (B8:60) [08:39:25]: text") == false)
        for (name, content) in TestSupport.allData {
            #expect(MSIVerboseParser().canParse(content) == false, "\(name)")
        }
        for content in [MockData.SetupSlash, MockData.SetupDash, MockData.SetupNamed, MockData.Worker] {
            #expect(MSIVerboseParser().canParse(content) == false)
        }
    }

    @Test func registryRoutesMsiLogs() throws {
        #expect(try #require(TestSupport.registry().getParser(for: Self.sample)) is MSIVerboseParser)
    }

    @Test func parsesEntries() async throws {
        let entries = await MSIVerboseParser().parse(Self.sample)
        // header, 5 entries (one with continuation lines), footer
        #expect(entries.count == 7)

        let header = entries[0]
        #expect(header.message.hasPrefix("=== Verbose logging started: 14.09.2026"))
        #expect(TestSupport.isClose(header.timestamp, TestSupport.local(2026, 9, 14, 8, 39, 25)))

        let first = entries[1]
        #expect(first.message == "Resetting cached policy values")
        #expect(first.context == "c 04:34")
        #expect(first.threadId == 0x34)
        #expect(first.logLevel == .information)
        #expect(TestSupport.isClose(first.timestamp, TestSupport.local(2026, 9, 14, 8, 39, 25, millis: 390)))

        // The (s) side with a hex thread id; continuation lines are merged
        let engine = entries[2]
        #expect(engine.context == "s B8:60")
        #expect(engine.threadId == 0x60)
        #expect(engine.message == "******* RunEngine:\n           ******* Product: C:\\Apps\\bgbisapi.msi\n           ******* Action: ")

        #expect(TestSupport.isClose(entries[6].timestamp, TestSupport.local(2026, 9, 14, 8, 39, 28)))
    }

    @Test func severityHeuristic() async {
        let entries = await MSIVerboseParser().parse(Self.sample)
        #expect(entries[3].logLevel == .error) // continuation line "Return value 3."
        #expect(entries[4].logLevel == .error) // "Error 1603."
        #expect(entries[5].logLevel == .information) // "Return value 30"
        #expect(entries[3].message.hasSuffix("Return value 3."))
    }

    @Test func parsesUsDateFormat() async {
        let content = """
=== Verbose logging started: 9/14/2026  8:39:25  Build type: SHIP ===
MSI (c) (04:34) [08:39:25:390]: text
"""
        let entries = await MSIVerboseParser().parse(content)
        #expect(TestSupport.isClose(entries[1].timestamp, TestSupport.local(2026, 9, 14, 8, 39, 25, millis: 390)))
    }

    @Test func usDateWithMeridiem() async {
        let content = """
=== Verbose logging started: 9/14/2026  11:59:50 PM  Build type: SHIP ===
MSI (c) (04:34) [23:59:51:000]: text
"""
        let entries = await MSIVerboseParser().parse(content)
        #expect(TestSupport.isClose(entries[0].timestamp, TestSupport.local(2026, 9, 14, 23, 59, 50)))
        #expect(TestSupport.isClose(entries[1].timestamp, TestSupport.local(2026, 9, 14, 23, 59, 51)))
    }

    @Test func advancesDateAtMidnight() async {
        let content = """
=== Verbose logging started: 30.09.2026  23:59:58  Build type: SHIP ===
MSI (c) (04:34) [23:59:59:900]: before midnight
MSI (c) (04:34) [00:00:00:100]: after midnight
MSI (s) (B8:60) [00:00:00:090]: jitter between threads
MSI (c) (04:34) [00:00:01:000]: later
"""
        let entries = await MSIVerboseParser().parse(content)
        #expect(TestSupport.isClose(entries[1].timestamp, TestSupport.local(2026, 9, 30, 23, 59, 59, millis: 900)))
        #expect(TestSupport.isClose(entries[2].timestamp, TestSupport.local(2026, 10, 1, 0, 0, 0, millis: 100)))
        #expect(TestSupport.isClose(entries[3].timestamp, TestSupport.local(2026, 10, 1, 0, 0, 0, millis: 90)))
        #expect(TestSupport.isClose(entries[4].timestamp, TestSupport.local(2026, 10, 1, 0, 0, 1)))
    }

    @Test func continuesDateFromLastTimestamp() async {
        let last = TestSupport.local(2026, 9, 30, 23, 59, 58)
        let entries = await MSIVerboseParser().parse("MSI (c) (04:34) [23:59:59:000]: a\nMSI (c) (04:34) [00:00:01:000]: b", continuingAfter: last)
        #expect(TestSupport.isClose(entries[0].timestamp, TestSupport.local(2026, 9, 30, 23, 59, 59)))
        #expect(TestSupport.isClose(entries[1].timestamp, TestSupport.local(2026, 10, 1, 0, 0, 1)))
    }

    @Test func acceptsExclamationMarkInProcessThreadPair() async {
        let entries = await MSIVerboseParser().parse("MSI (s) (B8!98) [08:39:25:627]: Doing action: X")
        #expect(entries[0].message == "Doing action: X")
        #expect(entries[0].threadId == 0x98)
        #expect(entries[0].context == "s B8:98")
    }

    @Test func entriesWithoutHeaderHaveNoTimestamp() async {
        let entries = await MSIVerboseParser().parse("MSI (c) (04:34) [08:39:25:390]: text\nMSI (c) (04:34) [08:39:25:391]: more")
        #expect(entries.count == 2)
        #expect(entries.allSatisfy { $0.timestamp == nil })
        #expect(entries[0].message == "text")
    }

    @Test func unparsableLeadingTextBecomesEntryWithoutTimestamp() async {
        let entries = await MSIVerboseParser().parse("garbage\n=== Verbose logging started: 14.09.2026  08:39:25 ===\nMSI (c) (04:34) [08:39:26:000]: text")
        #expect(entries.count == 3)
        #expect(entries[0].timestamp == nil)
        #expect(entries[2].timestamp != nil)
    }

    @Test func parsesLargeLogsInChunksInOrder() async {
        var content = "=== Verbose logging started: 14.09.2026  08:00:00 ===\n"
        for i in 0..<10_000 { content += "MSI (c) (04:34) [08:\(String(format: "%02d", i / 60 % 60)):\(String(format: "%02d", i % 60)):000]: entry \(i)\n" }
        let entries = await MSIVerboseParser().parse(content)
        #expect(entries.count == 10_001)
        #expect(entries.dropFirst().map(\.message) == (0..<10_000).map { "entry \($0)" })
    }
}
