import Foundation

/// Parses and formats durations for `macos:caffeinate_for` (e.g. "30m", "2h", "1h30m", "90").
public enum CaffeinateDuration {
    public static let presets: [(title: String, seconds: TimeInterval?)] = [
        ("Indefinitely", nil),
        ("15 minutes", 15 * 60),
        ("30 minutes", 30 * 60),
        ("1 hour", 60 * 60),
        ("2 hours", 2 * 60 * 60),
        ("4 hours", 4 * 60 * 60),
        ("8 hours", 8 * 60 * 60),
    ]

    /// Parses strings like `"30"`, `"30m"`, `"1.5h"`, `"2h 15m"`, `"90s"`, `"1d"`.
    /// Bare numbers are treated as minutes. Returns nil if empty, invalid, or <= 0.
    public static func parse(_ input: String) -> TimeInterval? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }

        // Bare number -> minutes.
        if let bare = Double(s) {
            return bare > 0 ? bare * 60 : nil
        }

        // Tokenize alternating number + unit pairs, e.g. "1h30m", "2h 15m", "1.5 hrs".
        var total: Double = 0
        var matchedAny = false
        var i = s.startIndex

        while i < s.endIndex {
            while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
            guard i < s.endIndex else { break }

            let numStart = i
            var sawDot = false
            while i < s.endIndex {
                let c = s[i]
                if c.isNumber {
                    i = s.index(after: i)
                } else if c == "." && !sawDot {
                    sawDot = true
                    i = s.index(after: i)
                } else {
                    break
                }
            }
            guard i > numStart, let value = Double(s[numStart..<i]) else { return nil }

            while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
            let unitStart = i
            while i < s.endIndex && s[i].isLetter { i = s.index(after: i) }
            let unit = String(s[unitStart..<i])

            let multiplier: Double
            switch unit {
            case "s", "sec", "secs", "second", "seconds": multiplier = 1
            case "m", "min", "mins", "minute", "minutes", "": multiplier = 60
            case "h", "hr", "hrs", "hour", "hours": multiplier = 3600
            case "d", "day", "days": multiplier = 86400
            default: return nil
            }
            total += value * multiplier
            matchedAny = true
        }

        return matchedAny && total > 0 ? total : nil
    }

    /// Formats a duration in seconds as a compact string, e.g. `"2h 30m"`, `"45m"`, `"45s"`.
    public static func format(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        if total < 60 { return "\(total)s" }
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days)d") }
        if hours > 0 { parts.append("\(hours)h") }
        if mins > 0 { parts.append("\(mins)m") }
        return parts.isEmpty ? "1m" : parts.joined(separator: " ")
    }
}
