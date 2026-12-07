import Testing
@testable import CmTrace

struct ErrorCodeExtractorTests {
    @Test func extractsHexCodesNormalizedAndDeduplicated() {
        let codes = ErrorCodeExtractor.codes(in: "Failed 0x80070005, retry gave 0X80070005 and 0xc0000142.")
        #expect(codes == ["0x80070005", "0xC0000142"])
    }

    @Test func ignoresShortOrLongHex() {
        #expect(ErrorCodeExtractor.codes(in: "0x1234 and 0x123456789 and abc0x80070005").isEmpty)
    }

    @Test func convertsNegativeDecimalHResult() {
        #expect(ErrorCodeExtractor.codes(in: "Error -2147024891 returned") == ["0x80070005"])
        #expect(ErrorCodeExtractor.codes(in: "code=-2147467259") == ["0x80004005"])
    }

    @Test func mergesHexAndDecimalOfSameCode() {
        #expect(ErrorCodeExtractor.codes(in: "0x80070005 / -2147024891") == ["0x80070005"])
    }

    @Test func ignoresOtherNumbers() {
        #expect(ErrorCodeExtractor.codes(in: "retry -1 of 5, size 2147024891, -2147024891.5, out of range -9999999999").isEmpty)
    }

    @Test func plainMessageHasNoCodes() {
        #expect(ErrorCodeExtractor.codes(in: "Everything is fine").isEmpty)
    }
}
