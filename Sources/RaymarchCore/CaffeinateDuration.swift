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

    /// Upper bound (1 year) to prevent `Double` -> `Int` overflow or `.infinity` traps.
    public static let maxSeconds: TimeInterval = 365 * 86400

    /// True when the input means indefinite caffeinate (e.g. `"0"`, `"inf"`, `"infinity"`, `"indef"`, `"forever"`, `"∞"`).
    public static func isIndefinite(_ input: String) -> Bool {
        let s = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !s.isEmpty else { return false }
        if s == "0" || s == "∞" || s == "forever" || s == "indef" || s == "indefinite" || s == "indefinitely" {
            return true
        }
        return s.count >= 3 && "infinity".hasPrefix(s)
    }

    /// Parses strings like `"30"`, `"30m"`, `"1.5h"`, `"2h 15m"`, `"1:30"`, `"90s"`, `"1d"`,
    /// or clock targets like `"until 5pm"`, `"until 17:30"`, `"5:30pm"`.
    /// Bare numbers are treated as minutes. Returns nil if empty, invalid, non-finite, or <= 0.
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
            if parts.count == 2,
               !parts[0].isEmpty, !parts[1].isEmpty,
               parts[0].allSatisfy(\.isASCIIUnsignedDigit),
               parts[1].allSatisfy(\.isASCIIUnsignedDigit),
               let h = Int(parts[0]), let m = Int(parts[1]), m < 60 {
                let total = Double(h) * 3600 + Double(m) * 60
                return total > 0 && total.isFinite && total <= maxSeconds ? total : nil
            }
            return nil
        }

        // Bare positive decimal number -> minutes (rejects "inf", "nan", "0x10", "1e20", "-5").
        if isPlainDecimal(s), let bare = Double(s), bare.isFinite, bare > 0 {
            let total = bare * 60
            return total.isFinite && total <= maxSeconds ? total : nil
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
                if c.isASCIIUnsignedDigit {
                    i = s.index(after: i)
                } else if c == "." && !sawDot {
                    sawDot = true
                    i = s.index(after: i)
                } else {
                    break
                }
            }
            guard i > numStart, let value = Double(s[numStart..<i]), value.isFinite else { return nil }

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
            guard total.isFinite && total <= maxSeconds else { return nil }
            matchedAny = true
        }

        return matchedAny && total > 0 && total.isFinite && total <= maxSeconds ? total : nil
    }

    private static func isPlainDecimal(_ s: String) -> Bool {
        var sawDigit = false
        var sawDot = false
        for c in s {
            if c.isASCIIUnsignedDigit {
                sawDigit = true
            } else if c == "." && !sawDot {
                sawDot = true
            } else {
                return false
            }
        }
        return sawDigit
    }

    private static func parseUntilTime(_ s: String, now: Date, calendar: Calendar) -> TimeInterval? {
        var body = s
        var hasUntil = false
        for prefix in ["until", "til", "to"] {
            if body.hasPrefix(prefix) {
                let rest = body.dropFirst(prefix.count)
                if let first = rest.first, first.isWhitespace {
                    hasUntil = true
                    body = String(rest).trimmingCharacters(in: .whitespaces)
                    break
                }
            }
        }

        let isAM = body.hasSuffix("am")
        let isPM = body.hasSuffix("pm")
        // Without "until", require an explicit am/pm suffix so "1:30" stays 1h 30m.
        guard hasUntil || isAM || isPM else { return nil }

        if isAM || isPM { body = String(body.dropLast(2)).trimmingCharacters(in: .whitespaces) }
        let parts = body.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 1 || parts.count == 2,
              !parts[0].isEmpty, parts[0].allSatisfy(\.isASCIIUnsignedDigit),
              parts.count == 1 || (!parts[1].isEmpty && parts[1].allSatisfy(\.isASCIIUnsignedDigit)),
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
        return delta > 0 && delta.isFinite ? delta : nil
    }

    /// Formats a duration in seconds as a compact string, e.g. `"2h 30m"`, `"45m"`, `"1m 30s"`, `"45s"`.
    public static func format(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite else { return "Indefinitely" }
        let clamped = min(max(0, seconds), maxSeconds)
        let total = Int(clamped.rounded(.up))
        if total < 60 { return "\(total)s" }
        let days = total / 86400
        let hours = (total % 86400) / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        if days > 0 { parts.append("\(days)d") }
        if hours > 0 { parts.append("\(hours)h") }
        if mins > 0 { parts.append("\(mins)m") }
        if days == 0 && hours == 0 && secs > 0 { parts.append("\(secs)s") }
        return parts.isEmpty ? "1m" : parts.joined(separator: " ")
    }
}

private extension Character {
    var isASCIIUnsignedDigit: Bool {
        guard let v = asciiValue else { return false }
        return v >= 48 && v <= 57
    }
}

/// Pure decision helper for stopping caffeinate automatically when running on low battery.
public enum CaffeinateBatteryGuard {
    /// Default minimum battery percentage when unplugged before caffeinate auto-stops.
    public static let defaultFloorPercent = 15

    public struct Status: Equatable, Sendable {
        public let isOnBattery: Bool
        public let percent: Int

        public init(isOnBattery: Bool, percent: Int) {
            self.isOnBattery = isOnBattery
            self.percent = percent
        }
    }

    /// Returns true when the Mac is on battery power and at or below `floorPercent`.
    /// Never triggers on AC power, desktop Macs (`status == nil`), or when `floorPercent <= 0`.
    public static func shouldStop(status: Status?, floorPercent: Int = defaultFloorPercent) -> Bool {
        guard floorPercent > 0, let status, status.isOnBattery else { return false }
        return status.percent <= floorPercent
    }
}

/// Pure decision helper for choosing whether caffeinate should prevent display sleep or only system sleep.
public enum CaffeinateAssertionPolicy {
    public enum Mode: Equatable, Sendable {
        case displayAndSystem
        case systemOnly
    }

    /// Returns `.systemOnly` whenever the caller explicitly requested system-only mode
    /// or the laptop lid is closed (so the display and GPU compositor can sleep instead of
    /// overheating inside a closed MacBook while SSH/Rex/T3 Code stay reachable).
    public static func effectiveMode(requestedSystemOnly: Bool, lidClosed: Bool) -> Mode {
        (requestedSystemOnly || lidClosed) ? .systemOnly : .displayAndSystem
    }
}

/// Pure decision helper for stopping caffeinate automatically under high thermal pressure.
public enum CaffeinateThermalGuard {
    /// Returns true when caffeinate should auto-stop to protect the Mac from overheating:
    /// - Always at `.critical` thermal state.
    /// - At `.serious` thermal state when the lid is closed (e.g. inside a bag or sleeve).
    public static func shouldStop(thermalState: ProcessInfo.ThermalState, lidClosed: Bool) -> Bool {
        switch thermalState {
        case .critical:
            return true
        case .serious:
            return lidClosed
        default:
            return false
        }
    }
}
