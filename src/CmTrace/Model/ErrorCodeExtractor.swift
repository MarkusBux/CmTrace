//
//  ErrorCodeExtractor.swift
//  CmTrace
//

import Foundation

/// Finds HRESULT / Win32 style error codes in log messages.
///
/// Recognized forms:
/// - `0x` followed by exactly 8 hex digits (case-insensitive), e.g. `0x80070005`
/// - negative decimal HRESULTs with at least 9 digits, e.g. `-2147024891`, which are
///   converted to their `0x…` form (`0x80070005`)
///
/// Results are normalized to `0x` plus uppercase hex digits, deduplicated and returned in order of first appearance.
nonisolated enum ErrorCodeExtractor {
    /// Minimum digit count of a negative decimal to be considered an HRESULT. Avoids matching small numbers such as `-1`.
    private static let minimumDecimalDigits = 9

    static func codes(in message: String) -> [String] {
        // Fast path: most messages contain neither a hex nor a negative decimal candidate.
        guard message.utf8.contains(UInt8(ascii: "x")) || message.utf8.contains(UInt8(ascii: "-")) else { return [] }

        var message = message
        return message.withUTF8 { scan($0) }
    }

    private static func scan(_ bytes: UnsafeBufferPointer<UInt8>) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        func add(_ code: String) {
            if seen.insert(code).inserted { result.append(code) }
        }

        let zero = UInt8(ascii: "0"), nine = UInt8(ascii: "9")
        func isDigit(_ b: UInt8) -> Bool { b >= zero && b <= nine }
        func isHex(_ b: UInt8) -> Bool {
            isDigit(b) || (b >= UInt8(ascii: "a") && b <= UInt8(ascii: "f")) || (b >= UInt8(ascii: "A") && b <= UInt8(ascii: "F"))
        }
        func isWordChar(_ b: UInt8) -> Bool {
            isHex(b) || (b >= UInt8(ascii: "g") && b <= UInt8(ascii: "z")) || (b >= UInt8(ascii: "G") && b <= UInt8(ascii: "Z")) || b == UInt8(ascii: "_")
        }

        var i = 0
        let n = bytes.count
        while i < n {
            let b = bytes[i]
            if b == zero, i + 1 < n, bytes[i + 1] == UInt8(ascii: "x") || bytes[i + 1] == UInt8(ascii: "X"),
               i == 0 || !isWordChar(bytes[i - 1]) {
                var j = i + 2
                while j < n, isHex(bytes[j]), j - (i + 2) < 8 { j += 1 }
                if j - (i + 2) == 8, j == n || !isHex(bytes[j]) {
                    let digits = String(decoding: UnsafeBufferPointer(rebasing: bytes[(i + 2)..<j]), as: UTF8.self)
                    add("0x" + digits.uppercased())
                    i = j
                    continue
                }
                i += 2
                continue
            }
            if b == UInt8(ascii: "-"), i + 1 < n, isDigit(bytes[i + 1]),
               i == 0 || !(isWordChar(bytes[i - 1]) || bytes[i - 1] == UInt8(ascii: ".")) {
                var j = i + 1
                while j < n, isDigit(bytes[j]) { j += 1 }
                let digitCount = j - (i + 1)
                // A decimal fraction or an alphanumeric suffix means this is not a plain integer
                let followedByNumberPart = j < n && (bytes[j] == UInt8(ascii: ".") || isWordChar(bytes[j]))
                if digitCount >= minimumDecimalDigits, digitCount <= 10, !followedByNumberPart,
                   let value = Int32(String(decoding: UnsafeBufferPointer(rebasing: bytes[i..<j]), as: UTF8.self)), value < 0 {
                    add(String(format: "0x%08X", UInt32(bitPattern: value)))
                }
                i = j
                continue
            }
            i += 1
        }
        return result
    }
}
