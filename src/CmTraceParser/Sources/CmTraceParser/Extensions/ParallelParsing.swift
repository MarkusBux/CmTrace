//
//  ParallelParsing.swift
//  CmTraceParser
//

import Foundation

extension Array where Element == String.SubSequence {
    /// Transforms the raw entries in chunks on multiple tasks and returns the results in the original order.
    ///
    /// `transform` is called once per chunk, so it can create per-chunk state (e.g. its own `Regex` instance;
    /// sharing one regex between tasks is considerably slower because of contention).
    func parseConcurrently(minimumChunkSize: Int = 2_000,
                           _ transform: @escaping @Sendable (ArraySlice<String.SubSequence>) -> [LogEntry]) async -> [LogEntry] {
        let cores = Swift.max(ProcessInfo.processInfo.activeProcessorCount, 1)
        let chunkSize = Swift.max(minimumChunkSize, (count + cores - 1) / cores)

        guard count > chunkSize else {
            return transform(self[...])
        }

        return await withTaskGroup(of: (Int, [LogEntry]).self) { group in
            var chunkCount = 0
            for start in stride(from: 0, to: count, by: chunkSize) {
                let chunk = self[start..<Swift.min(start + chunkSize, count)]
                let index = chunkCount
                group.addTask { (index, transform(chunk)) }
                chunkCount += 1
            }

            var results = [[LogEntry]](repeating: [], count: chunkCount)
            for await (index, entries) in group {
                results[index] = entries
            }
            return results.flatMap { $0 }
        }
    }
}
