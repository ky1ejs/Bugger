import Foundation

/// Fits the app's logs into a report: keeps the newest whole lines within a size in UTF-8 bytes.
enum BuggerLogTrimming {
    /// The first line of a log that had earlier lines cut.
    static let notice = "[Earlier log lines were left out to keep the report small.]"

    /// Returns `logs` as it will be sent, or `nil` when there is nothing to send.
    ///
    /// - NUL characters are removed, because servers may refuse text that holds them.
    /// - A log over `maxBytes` keeps the newest whole lines that fit, after the `notice` line.
    ///   The result, notice included, is at most `maxBytes`. If even the newest line doesn't fit,
    ///   its end is kept, cut between characters, never inside one.
    /// - Empty or blank logs, and a `maxBytes` too small for the notice, give `nil`.
    static func trim(_ logs: String, maxBytes: Int) -> String? {
        let logs = logs.replacingOccurrences(of: "\0", with: "")
        guard !logs.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }

        let bytes = Array(logs.utf8)
        guard bytes.count > maxBytes else { return logs }

        let header = "\(notice)\n"
        let budget = maxBytes - header.utf8.count
        guard budget > 0 else { return nil }

        let earliestStart = bytes.count - budget
        let newline = UInt8(ascii: "\n")
        // The first line that starts inside the budget, if one does before the end.
        let lineStart = (earliestStart..<bytes.count).first { bytes[$0 - 1] == newline }
        var start = lineStart ?? earliestStart
        // Skip UTF-8 continuation bytes (10xxxxxx), so the cut falls between characters.
        while start < bytes.count, bytes[start] & 0b1100_0000 == 0b1000_0000 {
            start += 1
        }
        return header + String(decoding: bytes[start...], as: UTF8.self)
    }
}
