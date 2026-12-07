//
//  ErrorCodeCatalog.swift
//  CmTrace
//

import Foundation

/// Everything known about one HRESULT / Win32 style error code
nonisolated struct ErrorCodeInfo: Hashable, Sendable {
    /// Normalized `0x` plus 8 uppercase hex digits
    let hex: String
    let value: UInt32
    /// Bit 31 of an HRESULT: the code signals a failure
    let isFailure: Bool
    /// Bits 16 to 26
    let facility: Int
    let facilityName: String?
    /// The lower 16 bits
    let code: Int
    /// The Win32 error code if the HRESULT wraps one (failure with facility `WIN32`, i.e. `0x8007xxxx`)
    let win32Code: Int?
    /// Name of the code, e.g. `E_ACCESSDENIED`; `nil` if the code is not in the catalog
    let name: String?
    /// Description of the code; `nil` if the code is not in the catalog
    let description: String?
    /// The name of the wrapped Win32 error, e.g. `ERROR_ACCESS_DENIED`
    let win32Name: String?

    static let win32Facility = 7
}

/// Looks up error codes in the bundled `ErrorCodes.json` and decomposes them.
///
/// The catalog contains only well-established descriptions. Codes that are not listed have no description.
nonisolated struct ErrorCodeCatalog: Sendable {
    struct Entry: Decodable, Sendable {
        let name: String
        let description: String
    }

    private struct File: Decodable {
        let facilities: [String: String]
        let hresults: [String: Entry]
        let win32: [String: Entry]
    }

    private let facilities: [Int: String]
    private let hresults: [UInt32: Entry]
    private let win32: [Int: Entry]

    /// The catalog from the main bundle's `ErrorCodes.json`
    static let shared = ErrorCodeCatalog(bundle: .main)

    init(data: Data) throws {
        let file = try JSONDecoder().decode(File.self, from: data)
        facilities = Dictionary(uniqueKeysWithValues: file.facilities.compactMap { key, value in Int(key).map { ($0, value) } })
        hresults = Dictionary(uniqueKeysWithValues: file.hresults.compactMap { key, value in Self.parse(key).map { ($0, value) } })
        win32 = Dictionary(uniqueKeysWithValues: file.win32.compactMap { key, value in Int(key).map { ($0, value) } })
    }

    /// Loads `ErrorCodes.json` from the bundle; the catalog is empty if the file is missing or malformed
    init(bundle: Bundle) {
        if let url = bundle.url(forResource: "ErrorCodes", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let catalog = try? ErrorCodeCatalog(data: data) {
            self = catalog
        } else {
            self = ErrorCodeCatalog()
        }
    }

    private init() {
        facilities = [:]
        hresults = [:]
        win32 = [:]
    }

    /// Parses `0x` followed by hex digits
    static func parse(_ hex: String) -> UInt32? {
        guard hex.hasPrefix("0x") || hex.hasPrefix("0X") else { return nil }
        return UInt32(hex.dropFirst(2), radix: 16)
    }

    /// Decomposes the code and adds name and description if known. `nil` if `hex` is not a `0x…` value.
    func info(for hex: String) -> ErrorCodeInfo? {
        guard let value = Self.parse(hex) else { return nil }
        let isFailure = value & 0x8000_0000 != 0
        let facility = Int((value >> 16) & 0x7FF)
        let code = Int(value & 0xFFFF)
        let win32Code = isFailure && facility == ErrorCodeInfo.win32Facility ? code : nil

        let direct = hresults[value]
        let wrapped = win32Code.flatMap { win32[$0] }
        return ErrorCodeInfo(hex: String(format: "0x%08X", value),
                             value: value,
                             isFailure: isFailure,
                             facility: facility,
                             facilityName: facilities[facility],
                             code: code,
                             win32Code: win32Code,
                             name: direct?.name ?? wrapped?.name,
                             description: direct?.description ?? wrapped?.description,
                             win32Name: wrapped?.name)
    }
}
