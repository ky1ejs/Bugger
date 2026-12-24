import Foundation

/// Fits the app's logs into a report: replaces characters that are unsafe to read in a terminal,
/// and keeps the newest whole lines within a size in UTF-8 bytes.
enum BuggerLogTrimming {
    /// The first line of a log that had earlier lines cut.
    static let notice = "[Earlier log lines were left out to keep the report small.]"

    /// Returns `logs` as it will be sent, or `nil` when there is nothing to send.
    ///
    /// - Each unsafe character (see `isUnsafe`) is replaced with U+FFFD, so the reporter sees what
    ///   is sent, and a developer who reads the log isn't misled by terminal escapes or reordered text.
    /// - A log over `maxBytes`, counted after those replacements, keeps the newest whole lines that
    ///   fit after the `notice` line. The result, notice included, is at most `maxBytes`. If even
    ///   the newest line doesn't fit, its end is kept, cut between Unicode scalars, never inside one.
    /// - It gives `nil` when the text it would send is empty or blank. That includes a `maxBytes`
    ///   too small for the notice and the log's newest character.
    ///
    /// It reads `logs` back from its end only as far as it keeps, and copies only that part, so a
    /// provider that returns a long log doesn't cost several copies of it in memory.
    static func trim(_ logs: String, maxBytes: Int) -> String? {
        let scalars = logs.unicodeScalars
        let header = "\(notice)\n"
        let budget = maxBytes - header.utf8.count

        // Walk back from the newest character, adding up the bytes each one is sent as.
        var start = scalars.endIndex
        var size = 0
        // The earliest point whose rest fits in `budget`, and the earliest such point that starts a line.
        var budgetStart = scalars.endIndex
        var lineStart: String.UnicodeScalarView.Index?
        while start > scalars.startIndex {
            let previous = scalars.index(before: start)
            let scalar = scalars[previous]
            if scalar == "\n", size <= budget, start < scalars.endIndex {
                lineStart = start
            }
            size += sentByteCount(scalar)
            guard size <= maxBytes else { break }
            if size <= budget {
                budgetStart = previous
            }
            start = previous
        }

        if start == scalars.startIndex {
            return sanitized(scalars[...], after: "", capacity: size)
        }
        return sanitized(scalars[(lineStart ?? budgetStart)...], after: header, capacity: maxBytes)
    }

    /// Whether a character is replaced before sending: C0 controls except tab, line feed and
    /// carriage return (so NUL too), DEL, C1 controls (U+0080–U+009F: terminals such as xterm.js
    /// read U+009B as CSI and U+009D as OSC), and the bidi overrides and isolates (U+202A–U+202E,
    /// U+2066–U+2069).
    private static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0D: false
        case 0x00...0x1F, 0x7F...0x9F, 0x202A...0x202E, 0x2066...0x2069: true
        default: false
        }
    }

    private static let replacement: Unicode.Scalar = "\u{FFFD}"

    private static func sentByteCount(_ scalar: Unicode.Scalar) -> Int {
        isUnsafe(scalar) ? replacement.utf8.count : scalar.utf8.count
    }

    /// `header`, then `kept` with unsafe characters replaced; `nil` when `kept` is blank.
    private static func sanitized(_ kept: Substring.UnicodeScalarView, after header: String, capacity: Int) -> String? {
        guard kept.contains(where: { isUnsafe($0) || !CharacterSet.whitespacesAndNewlines.contains($0) }) else {
            return nil
        }
        var result = header
        result.reserveCapacity(capacity)
        result.unicodeScalars.append(contentsOf: kept.lazy.map { isUnsafe($0) ? replacement : $0 })
        return result
    }
}
