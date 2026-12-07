import Foundation
import Testing
@testable import CmTrace

struct ErrorCodeCatalogTests {
    private let catalog = ErrorCodeCatalog(bundle: Bundle(for: LogViewerModel.self))

    @Test func bundledCatalogLoads() {
        #expect(catalog.info(for: "0x80004005")?.name == "E_FAIL")
    }

    @Test func decomposesHRESULT() throws {
        let info = try #require(catalog.info(for: "0x80070005"))
        #expect(info.isFailure)
        #expect(info.facility == 7)
        #expect(info.facilityName == "WIN32")
        #expect(info.code == 5)
        #expect(info.win32Code == 5)
        #expect(info.name == "E_ACCESSDENIED")
        #expect(info.description == "Access is denied")
    }

    @Test func win32ErrorFallsBackToWin32Table() throws {
        // 0x80070002 is not an HRESULT entry of its own, but wraps ERROR_FILE_NOT_FOUND
        let info = try #require(catalog.info(for: "0x80070002"))
        #expect(info.win32Code == 2)
        #expect(info.win32Name == "ERROR_FILE_NOT_FOUND")
        #expect(info.description == "The system cannot find the file specified.")
    }

    @Test func nonWin32FailureHasNoWin32Code() throws {
        let info = try #require(catalog.info(for: "0x80041003"))
        #expect(info.facility == 4)
        #expect(info.facilityName == "ITF")
        #expect(info.win32Code == nil)
        #expect(info.name == "WBEM_E_ACCESS_DENIED")
    }

    @Test func successCodeIsNotFailure() throws {
        let info = try #require(catalog.info(for: "0x00000000"))
        #expect(!info.isFailure)
        #expect(info.win32Code == nil)
        #expect(info.name == "S_OK")
    }

    @Test func unknownCodeHasDecompositionButNoDescription() throws {
        let info = try #require(catalog.info(for: "0x87D00324"))
        #expect(info.isFailure)
        #expect(info.facility == 2000)
        #expect(info.facilityName == nil)
        #expect(info.code == 0x0324)
        #expect(info.name == nil)
        #expect(info.description == nil)
    }

    @Test func lowercaseInputIsNormalizedAndInvalidInputRejected() {
        #expect(catalog.info(for: "0x8007000e")?.hex == "0x8007000E")
        #expect(catalog.info(for: "8007000E") == nil)
        #expect(catalog.info(for: "0xZZ") == nil)
    }

    @Test func malformedDataThrows() {
        #expect(throws: (any Error).self) { try ErrorCodeCatalog(data: Data("{}".utf8)) }
    }

    @Test func visibleEntryLookup() {
        let model = LogViewerModelTests.sampleModel()
        #expect(model.visibleEntry(withID: 3)?.message == "Retry download")
        #expect(model.visibleEntry(withID: nil) == nil)
        #expect(model.visibleEntry(withID: 99) == nil)
    }
}
