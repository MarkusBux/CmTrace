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

extension Array where Element == String.SubSequence {
    /// Merges continuation lines into the entry they belong to.
    ///
    /// Every returned element is one contiguous slice of the original content, starting with a line for which `isStart`
    /// returns `true` and containing the following lines up to the next start line. Lines in front of the first start
    /// line form a record of their own. The records can be transformed independently, e.g. with `parseConcurrently`.
    func groupingContinuations(isStart: (Element) -> Bool) -> [Element] {
        var records = [Element]()
        var current: Element?
        for line in self {
            if isStart(line) || current == nil {
                if let current { records.append(current) }
                current = line
            } else if let c = current {
                current = c.base[c.startIndex..<line.endIndex]
            }
        }
        if let current { records.append(current) }
        return records
    }
}
