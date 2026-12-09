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

    /// Parses strings like `"30"`, `"30m"`, `"1.5h"`, `"2h 15m"`, `"1:30"`, `"90s"`, `"1d"`,
    /// or clock targets like `"until 5pm"`, `"until 17:30"`, `"5:30pm"`.
    /// Bare numbers are treated as minutes. Returns nil if empty, invalid, or <= 0.
    public static func parse(_ input: String, now: Date = Date(), calendar: Calendar = .current) -> TimeInterval? {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return nil }

        // Clock target: "until 5pm", "until 17:30", "5pm", "5:30 pm"
        if let until = parseUntilTime(s, now: now, calendar: calendar) {
            return until
        }

        // Colon duration: "1:30" -> 1h 30m, "0:45" -> 45m
        if s.contains(":"), !s.contains("am"), !s.contains("pm") {
            let parts = s.split(separator: ":", omittingEmptySubsequences: false)
            if parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]), h >= 0, m >= 0, m < 60 {
                let total = Double(h * 3600 + m * 60)
                return total > 0 ? total : nil
            }
            return nil
        }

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

    private static func parseUntilTime(_ s: String, now: Date, calendar: Calendar) -> TimeInterval? {
        let hasUntil = s.hasPrefix("until ") || s.hasPrefix("til ") || s.hasPrefix("to ")
        var body = s
        if body.hasPrefix("until ") { body = String(body.dropFirst(6)) }
        else if body.hasPrefix("til ") { body = String(body.dropFirst(4)) }
        else if body.hasPrefix("to ") { body = String(body.dropFirst(3)) }
        body = body.trimmingCharacters(in: .whitespaces)

        let isAM = body.hasSuffix("am")
        let isPM = body.hasSuffix("pm")
        // Without "until", require an explicit am/pm suffix so "1:30" stays 1h 30m.
        guard hasUntil || isAM || isPM else { return nil }

        if isAM || isPM { body = String(body.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        let parts = body.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2,
              var hour = Int(parts[0]),
              let minute = parts.count == 2 ? Int(parts[1]) : 0,
              minute >= 0 && minute < 60 else { return nil }

        if isAM || isPM {
            guard hour >= 1 && hour <= 12 else { return nil }
            if isPM && hour != 12 { hour += 12 }
            if isAM && hour == 12 { hour = 0 }
        } else {
            guard hour >= 0 && hour < 24 else { return nil }
        }

        var comps = calendar.dateComponents([.year, .month, .day], from: now)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        guard var target = calendar.date(from: comps) else { return nil }
        if target <= now {
            guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: target) else { return nil }
            target = tomorrow
        }
        let delta = target.timeIntervalSince(now)
        return delta > 0 ? delta : nil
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
