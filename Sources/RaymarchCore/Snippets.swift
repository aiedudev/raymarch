import Foundation

/// A text snippet with an optional auto-expansion keyword, tags, and dynamic placeholders.
public struct Snippet: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var keyword: String
    public var tags: [String]
    public var text: String

    public init(id: String = UUID().uuidString, name: String, keyword: String = "", tags: [String] = [], text: String) {
        self.id = id
        self.name = name
        self.keyword = keyword
        self.tags = tags
        self.text = text
    }

    /// Single-line summary of the body for list rows.
    public var preview: String {
        let collapsed = text.prefix(400).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return String(collapsed.prefix(120))
    }

    /// Display title: name if set, else keyword, else preview.
    public var displayTitle: String {
        if !name.isEmpty { return name }
        if !keyword.isEmpty { return keyword }
        return preview
    }
}

/// Result of expanding a snippet template.
public struct SnippetExpansion: Equatable, Sendable {
    public let text: String
    /// Number of characters from the end of `text` to move the cursor left, when `{cursor}` was present.
    public let cursorOffset: Int?

    public init(text: String, cursorOffset: Int? = nil) {
        self.text = text
        self.cursorOffset = cursorOffset
    }
}

/// Renders Raycast-compatible dynamic placeholders inside snippet templates.
///
/// Supported placeholders:
/// - `{date}`, `{date format="yyyy-MM-dd"}`, `{date:yyyy-MM-dd}`, `{date offset="+1d"}`
/// - `{time}`, `{time format="HH:mm:ss"}`, `{time:HH:mm}`, `{time offset="-2h"}`
/// - `{datetime}`, `{datetime format="..."}`, `{iso}`
/// - `{day}`, `{day offset="+1d"}`
/// - `{uuid}`
/// - `{clipboard}`
/// - `{cursor}`
/// - `{snippet name="Other Snippet"}`
public enum SnippetRenderer {
    private static let cursorSentinel = "\u{E000}RAYMARCH_CURSOR\u{E001}"

    public static func render(
        _ template: String,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current,
        clipboard: () -> String = { "" },
        lookup: (String) -> String? = { _ in nil },
        uuid: () -> String = { UUID().uuidString },
        depth: Int = 0
    ) -> SnippetExpansion {
        let rendered = expand(template, now: now, calendar: calendar, locale: locale,
                              clipboard: clipboard, lookup: lookup, uuid: uuid, depth: depth)
        guard let range = rendered.range(of: cursorSentinel) else {
            return SnippetExpansion(text: rendered, cursorOffset: nil)
        }
        let before = String(rendered[..<range.lowerBound])
        let after = String(rendered[range.upperBound...]).replacingOccurrences(of: cursorSentinel, with: "")
        return SnippetExpansion(text: before + after, cursorOffset: after.count)
    }

    private static let maxExpandedLength = 100_000

    private static func expand(
        _ template: String,
        now: Date,
        calendar: Calendar,
        locale: Locale,
        clipboard: () -> String,
        lookup: (String) -> String?,
        uuid: () -> String,
        depth: Int,
        visited: Set<String> = []
    ) -> String {
        var out = ""
        var i = template.startIndex
        while i < template.endIndex && out.count < maxExpandedLength {
            if template[i] == "{", let close = findClosingBrace(in: template, from: template.index(after: i)) {
                let inner = String(template[template.index(after: i)..<close])
                if let replacement = evaluate(inner, now: now, calendar: calendar, locale: locale,
                                              clipboard: clipboard, lookup: lookup, uuid: uuid, depth: depth, visited: visited) {
                    let remaining = maxExpandedLength - out.count
                    out += replacement.count > remaining ? String(replacement.prefix(remaining)) : replacement
                    i = template.index(after: close)
                    continue
                }
            }
            out.append(template[i])
            i = template.index(after: i)
        }
        return out
    }

    private static func findClosingBrace(in s: String, from start: String.Index) -> String.Index? {
        var i = start
        var quote: Character?
        while i < s.endIndex {
            let c = s[i]
            if let q = quote {
                if c == "\\" {
                    let next = s.index(after: i)
                    if next < s.endIndex { i = s.index(after: next); continue }
                } else if c == q {
                    quote = nil
                }
            } else {
                if c == "\"" || c == "'" { quote = c }
                else if c == "{" || c == "\n" { return nil }
                else if c == "}" { return i }
            }
            i = s.index(after: i)
        }
        return nil
    }

    private static func evaluate(
        _ raw: String,
        now: Date,
        calendar: Calendar,
        locale: Locale,
        clipboard: () -> String,
        lookup: (String) -> String?,
        uuid: () -> String,
        depth: Int,
        visited: Set<String>
    ) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }

        // Support shorthand `{date:yyyy-MM-dd}` / `{time:HH:mm}` as well as Raycast `{date format="yyyy-MM-dd"}`.
        let name: String
        var attrs: [String: String] = [:]
        if let colon = trimmed.firstIndex(of: ":"), !trimmed[..<colon].contains(where: \.isWhitespace) {
            name = trimmed[..<colon].lowercased()
            attrs["format"] = String(trimmed[trimmed.index(after: colon)...])
        } else if let space = trimmed.firstIndex(where: \.isWhitespace) {
            name = trimmed[..<space].lowercased()
            attrs = parseAttributes(String(trimmed[space...]))
        } else {
            name = trimmed.lowercased()
        }

        switch name {
        case "date":
            let target = applyOffset(attrs["offset"], to: now, calendar: calendar)
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            if let fmt = attrs["format"] {
                f.dateFormat = fmt
            } else {
                f.dateStyle = .medium
                f.timeStyle = .none
            }
            return f.string(from: target)

        case "time":
            let target = applyOffset(attrs["offset"], to: now, calendar: calendar)
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            if let fmt = attrs["format"] {
                f.dateFormat = fmt
            } else {
                f.dateStyle = .none
                f.timeStyle = .short
            }
            return f.string(from: target)

        case "datetime":
            let target = applyOffset(attrs["offset"], to: now, calendar: calendar)
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            if let fmt = attrs["format"] {
                f.dateFormat = fmt
            } else {
                f.dateStyle = .medium
                f.timeStyle = .short
            }
            return f.string(from: target)

        case "iso":
            let target = applyOffset(attrs["offset"], to: now, calendar: calendar)
            let f = ISO8601DateFormatter()
            f.timeZone = calendar.timeZone
            return f.string(from: target)

        case "day":
            let target = applyOffset(attrs["offset"], to: now, calendar: calendar)
            let f = DateFormatter()
            f.locale = locale
            f.calendar = calendar
            f.dateFormat = attrs["format"] ?? "EEEE"
            return f.string(from: target)

        case "uuid":
            return uuid()

        case "clipboard":
            return clipboard()

        case "cursor":
            return cursorSentinel

        case "snippet":
            guard depth < 5, let ref = attrs["name"] else { return nil }
            let key = ref.trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty, !visited.contains(key), let body = lookup(ref) else { return nil }
            var nextVisited = visited
            nextVisited.insert(key)
            return expand(body, now: now, calendar: calendar, locale: locale,
                          clipboard: clipboard, lookup: lookup, uuid: uuid, depth: depth + 1, visited: nextVisited)

        default:
            return nil
        }
    }

    /// Parses key="value" attributes inside a placeholder, e.g. `format="yyyy-MM-dd" offset="+1d"`.
    private static func parseAttributes(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        var i = s.startIndex
        while i < s.endIndex {
            while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
            let keyStart = i
            while i < s.endIndex && s[i] != "=" && !s[i].isWhitespace { i = s.index(after: i) }
            let key = s[keyStart..<i].lowercased()
            while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
            guard i < s.endIndex, s[i] == "=" else { break }
            i = s.index(after: i)
            while i < s.endIndex && s[i].isWhitespace { i = s.index(after: i) }
            guard i < s.endIndex else { break }
            let val: String
            if s[i] == "\"" || s[i] == "'" {
                let q = s[i]
                i = s.index(after: i)
                var buf = ""
                while i < s.endIndex && s[i] != q {
                    if s[i] == "\\" {
                        let next = s.index(after: i)
                        if next < s.endIndex { buf.append(s[next]); i = s.index(after: next); continue }
                    }
                    buf.append(s[i])
                    i = s.index(after: i)
                }
                if i < s.endIndex { i = s.index(after: i) }
                val = buf
            } else {
                let valStart = i
                while i < s.endIndex && !s[i].isWhitespace { i = s.index(after: i) }
                val = String(s[valStart..<i])
            }
            if !key.isEmpty { out[key] = val }
        }
        return out
    }

    /// Applies offsets like `+1d`, `-2w`, `+3M`, `+1y`, `-4h`, `+30m` (space-separated for multiples).
    private static func applyOffset(_ raw: String?, to date: Date, calendar: Calendar) -> Date {
        guard let raw, !raw.isEmpty else { return date }
        var current = date
        for token in raw.split(whereSeparator: \.isWhitespace) {
            let s = String(token)
            guard let unit = s.last, let amount = Int(s.dropLast()) else { continue }
            let comp: Calendar.Component? = switch unit {
            case "y": .year
            case "M": .month
            case "w": .weekOfYear
            case "d": .day
            case "h": .hour
            case "m": .minute
            case "s": .second
            default: nil
            }
            if let comp, let next = calendar.date(byAdding: comp, value: amount, to: current) {
                current = next
            }
        }
        return current
    }
}

/// Rolling keystroke buffer that detects when typed text ends with a snippet keyword.
public struct SnippetMatcher: Sendable {
    public private(set) var buffer = ""

    public init() {}

    public mutating func reset() { buffer = "" }

    public mutating func backspace() {
        if !buffer.isEmpty { buffer.removeLast() }
    }

    /// Appends typed characters and returns the longest matching snippet whose keyword is a suffix of the buffer.
    public mutating func append(_ chars: String, snippets: [Snippet]) -> Snippet? {
        let maxLen = snippets.reduce(0) { max($0, $1.keyword.count) }
        guard maxLen > 0, !chars.isEmpty else { return nil }
        buffer.append(chars)
        if buffer.count > maxLen {
            buffer.removeFirst(buffer.count - maxLen)
        }
        var best: Snippet?
        for s in snippets where !s.keyword.isEmpty {
            if buffer.hasSuffix(s.keyword), s.keyword.count > (best?.keyword.count ?? 0) {
                best = s
            }
        }
        if best != nil { buffer = "" }
        return best
    }
}

/// Collection of snippets backed by a human-editable `snippets.toml` file.
public struct SnippetStore: Sendable {
    public var entries: [Snippet]

    public init(entries: [Snippet] = []) {
        self.entries = entries
    }

    public static var defaultURL: URL {
        ConfigLocation.url.deletingLastPathComponent().appendingPathComponent("snippets.toml")
    }

    public mutating func upsert(_ snippet: Snippet) {
        if let i = entries.firstIndex(where: { $0.id == snippet.id }) {
            entries[i] = snippet
        } else {
            entries.insert(snippet, at: 0)
        }
    }

    public mutating func remove(id: String) {
        entries.removeAll { $0.id == id }
    }

    public func snippet(named name: String) -> Snippet? {
        let q = name.trimmingCharacters(in: .whitespaces).lowercased()
        return entries.first { $0.name.trimmingCharacters(in: .whitespaces).lowercased() == q }
    }

    /// Fuzzy-matches across name, keyword, tags, and body; exact keyword match ranks first.
    public func search(_ query: String, limit: Int = .max) -> [Snippet] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(entries.prefix(limit)) }
        let ranked = Fuzzy.rank(q, entries, limit: limit) { s in
            [s.name, s.keyword, s.tags.joined(separator: " "), String(s.text.prefix(1000))]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        let lower = q.lowercased()
        if let exact = entries.first(where: { !$0.keyword.isEmpty && $0.keyword.lowercased() == lower }) {
            return Array(([exact] + ranked.filter { $0.id != exact.id }).prefix(limit))
        }
        return ranked
    }

    // MARK: TOML Persistence

    public static func load(from url: URL) throws -> SnippetStore {
        guard FileManager.default.fileExists(atPath: url.path) else { return SnippetStore() }
        return parse(try String(contentsOf: url, encoding: .utf8))
    }

    public func save(to url: URL) throws {
        // Resolve symlinks so dotfiles symlinks (e.g. ~/.config/raymarch/snippets.toml -> ~/dotfiles/...) stay intact.
        let target = FileManager.default.fileExists(atPath: url.path) ? url.resolvingSymlinksInPath() : url
        let dir = target.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = Data(serialize().utf8)
        let tmp = dir.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        let created = FileManager.default.createFile(
            atPath: tmp.path,
            contents: data,
            attributes: [.posixPermissions: 0o600]
        )
        guard created else {
            throw CocoaError(.fileWriteUnknown)
        }
        do {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: tmp)
        } catch {
            try? FileManager.default.removeItem(at: tmp)
            throw error
        }
    }

    /// Parses `[[snippet]]` blocks from TOML (including multi-line `"""..."""` and `'''...'''` strings).
    public static func parse(_ raw: String) -> SnippetStore {
        // Normalize CRLF / CR to LF first so Swift's "\r\n" grapheme cluster never breaks line scanning.
        let source = raw.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var snippets: [Snippet] = []
        var current: (id: String?, name: String, keyword: String, tags: [String], text: String)?

        func flush() {
            guard let c = current else { return }
            if !c.name.isEmpty || !c.keyword.isEmpty || !c.text.isEmpty {
                snippets.append(Snippet(id: c.id ?? UUID().uuidString, name: c.name, keyword: c.keyword, tags: c.tags, text: c.text))
            }
            current = nil
        }

        var i = source.startIndex
        while i < source.endIndex {
            // Skip horizontal whitespace and blank lines.
            while i < source.endIndex && (source[i] == " " || source[i] == "\t" || source[i] == "\n") {
                i = source.index(after: i)
            }
            guard i < source.endIndex else { break }

            // Comment line.
            if source[i] == "#" {
                while i < source.endIndex && source[i] != "\n" { i = source.index(after: i) }
                continue
            }

            // Table header `[[snippet]]` (flush on any other table header so its keys don't corrupt the previous snippet).
            if source[i] == "[" {
                let lineEnd = source[i...].firstIndex(of: "\n") ?? source.endIndex
                let header = source[i..<lineEnd].trimmingCharacters(in: .whitespacesAndNewlines)
                i = lineEnd
                flush()
                if header == "[[snippet]]" {
                    current = (id: nil, name: "", keyword: "", tags: [], text: "")
                }
                continue
            }

            // Key = value.
            let keyStart = i
            while i < source.endIndex && source[i] != "=" && source[i] != "\n" { i = source.index(after: i) }
            guard i < source.endIndex, source[i] == "=" else {
                while i < source.endIndex && source[i] != "\n" { i = source.index(after: i) }
                continue
            }
            let key = source[keyStart..<i].trimmingCharacters(in: .whitespaces)
            i = source.index(after: i) // skip '='
            while i < source.endIndex && (source[i] == " " || source[i] == "\t") { i = source.index(after: i) }

            if key == "tags" {
                let (tags, next) = parseStringArray(in: source, from: i)
                i = next
                current?.tags = tags
            } else {
                let (val, next) = parseStringValue(in: source, from: i)
                i = next
                switch key {
                case "id": current?.id = val
                case "name": current?.name = val
                case "keyword": current?.keyword = val
                case "text": current?.text = val
                default: break
                }
            }
        }
        flush()
        return SnippetStore(entries: snippets)
    }

    private static func parseStringValue(in s: String, from start: String.Index) -> (String, String.Index) {
        var i = start
        // Multi-line basic string """..."""
        if s[i...].hasPrefix("\"\"\"") {
            i = s.index(i, offsetBy: 3)
            if i < s.endIndex && s[i] == "\r" { i = s.index(after: i) }
            if i < s.endIndex && s[i] == "\n" { i = s.index(after: i) }
            var out = ""
            while i < s.endIndex {
                if s[i...].hasPrefix("\"\"\"") {
                    i = s.index(i, offsetBy: 3)
                    return (out, i)
                }
                if s[i] == "\\" {
                    let (ch, next) = unescape(in: s, from: i)
                    out += ch
                    i = next
                } else {
                    out.append(s[i])
                    i = s.index(after: i)
                }
            }
            return (out, i)
        }
        // Multi-line literal string '''...'''
        if s[i...].hasPrefix("'''") {
            i = s.index(i, offsetBy: 3)
            if i < s.endIndex && s[i] == "\r" { i = s.index(after: i) }
            if i < s.endIndex && s[i] == "\n" { i = s.index(after: i) }
            var out = ""
            while i < s.endIndex {
                if s[i...].hasPrefix("'''") {
                    i = s.index(i, offsetBy: 3)
                    return (out, i)
                }
                out.append(s[i])
                i = s.index(after: i)
            }
            return (out, i)
        }
        // Single-line basic string "..."
        if i < s.endIndex && s[i] == "\"" {
            i = s.index(after: i)
            var out = ""
            while i < s.endIndex && s[i] != "\"" && s[i] != "\n" {
                if s[i] == "\\" {
                    let (ch, next) = unescape(in: s, from: i)
                    out += ch
                    i = next
                } else {
                    out.append(s[i])
                    i = s.index(after: i)
                }
            }
            if i < s.endIndex && s[i] == "\"" { i = s.index(after: i) }
            return (out, i)
        }
        // Single-line literal string '...'
        if i < s.endIndex && s[i] == "'" {
            i = s.index(after: i)
            var out = ""
            while i < s.endIndex && s[i] != "'" && s[i] != "\n" {
                out.append(s[i])
                i = s.index(after: i)
            }
            if i < s.endIndex && s[i] == "'" { i = s.index(after: i) }
            return (out, i)
        }
        // Fallback: rest of line
        let lineEnd = s[i...].firstIndex(of: "\n") ?? s.endIndex
        return (s[i..<lineEnd].trimmingCharacters(in: .whitespacesAndNewlines), lineEnd)
    }

    private static func parseStringArray(in s: String, from start: String.Index) -> ([String], String.Index) {
        var i = start
        guard i < s.endIndex && s[i] == "[" else {
            let end = s[i...].firstIndex(of: "\n") ?? s.endIndex
            return ([], end)
        }
        i = s.index(after: i)
        var items: [String] = []
        while i < s.endIndex {
            while i < s.endIndex && (s[i].isWhitespace || s[i] == ",") { i = s.index(after: i) }
            guard i < s.endIndex else { break }
            if s[i] == "]" { return (items, s.index(after: i)) }
            if s[i] == "#" {
                while i < s.endIndex && s[i] != "\n" { i = s.index(after: i) }
                continue
            }
            if s[i] == "\"" || s[i] == "'" {
                let (val, next) = parseStringValue(in: s, from: i)
                if !val.isEmpty { items.append(val) }
                i = next
            } else {
                // Unquoted fallback: stop at `,`, `]`, or `\n` so malformed arrays never eat the rest of the file.
                let startTok = i
                while i < s.endIndex && s[i] != "," && s[i] != "]" && s[i] != "\n" { i = s.index(after: i) }
                let val = s[startTok..<i].trimmingCharacters(in: .whitespaces)
                if !val.isEmpty { items.append(val) }
            }
        }
        return (items, i)
    }

    private static func unescape(in s: String, from backslash: String.Index) -> (String, String.Index) {
        let next = s.index(after: backslash)
        guard next < s.endIndex else { return ("\\", next) }
        let after = s.index(after: next)
        switch s[next] {
        case "n": return ("\n", after)
        case "r": return ("\r", after)
        case "t": return ("\t", after)
        case "\"": return ("\"", after)
        case "\\": return ("\\", after)
        default: return (String(s[next]), after)
        }
    }

    /// Formats snippets as a clean, Vim-editable TOML file.
    public func serialize() -> String {
        var out = """
        # Raymarch snippets — edit in Vim or with snippets:create / snippets:search.
        # Dynamic placeholders: {date format="yyyy-MM-dd"}, {date offset="+1d"}, {time}, {datetime}, {day}, {uuid}, {clipboard}, {cursor}

        """
        for s in entries {
            out += "\n[[snippet]]\n"
            out += "name = \(tomlBasicString(s.name))\n"
            if !s.keyword.isEmpty {
                out += "keyword = \(tomlBasicString(s.keyword))\n"
            }
            if !s.tags.isEmpty {
                out += "tags = [\(s.tags.map(tomlBasicString).joined(separator: ", "))]\n"
            }
            if s.text.contains("\n") {
                out += "text = \"\"\"\n\(escapeMultiline(s.text))\"\"\"\n"
            } else {
                out += "text = \(tomlBasicString(s.text))\n"
            }
        }
        return out
    }

    private func tomlBasicString(_ s: String) -> String {
        var out = "\""
        for c in s {
            switch c {
            case "\\": out += "\\\\"
            case "\"": out += "\\\""
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(c)
            }
        }
        out.append("\"")
        return out
    }

    private func escapeMultiline(_ s: String) -> String {
        var out = s.replacingOccurrences(of: "\\", with: "\\\\")
        out = out.replacingOccurrences(of: "\"\"\"", with: "\\\"\\\"\\\"")
        // Escape trailing quote(s) so they don't merge with the closing `"""` delimiter.
        var trailingQuotes = 0
        while out.hasSuffix("\"") {
            out.removeLast()
            trailingQuotes += 1
        }
        if trailingQuotes > 0 {
            out += String(repeating: "\\\"", count: trailingQuotes)
        }
        return out
    }
}

/// `[extensions.snippets]`, read by the snippets extension.
public struct SnippetsSettings: Equatable, Sendable {
    public var expand: Bool
    public var restoreClipboard: Bool
    public var file: String
    public var placeholder: String

    public init(_ s: ExtensionSettings) throws {
        expand = try s.bool("expand")
        restoreClipboard = try s.bool("restore_clipboard")
        file = try s.path("file")
        placeholder = try s.string("placeholder")
    }
}
