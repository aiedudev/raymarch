import CryptoKit
import Foundation

/// A saved screenshot file on disk.
public struct ScreenshotEntry: Equatable, Sendable {
    public let url: URL
    public let name: String
    public let date: Date
    public let bytes: Int64

    public init(url: URL, name: String, date: Date, bytes: Int64) {
        self.url = url
        self.name = name
        self.date = date
        self.bytes = bytes
    }
}

/// On-disk cache of Vision OCR text for saved screenshots, keyed by file path and validated
/// against `(mtime, bytes)` so unchanged screenshots (including empty-text photos) are only OCRed once.
public struct ScreenshotOCRIndex: Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public let mtime: TimeInterval
        public let bytes: Int64
        public let text: String

        public init(mtime: TimeInterval, bytes: Int64, text: String) {
            self.mtime = mtime
            self.bytes = bytes
            self.text = text
        }
    }

    public private(set) var records: [String: Record]
    private var lowercased: [String: String]

    public init(records: [String: Record] = [:]) {
        self.records = records
        var lower: [String: String] = [:]
        lower.reserveCapacity(records.count)
        for (k, v) in records {
            lower[k] = v.text.lowercased()
        }
        self.lowercased = lower
    }

    public static var defaultURL: URL {
        let base = ProcessInfo.processInfo.environment["XDG_DATA_HOME"]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share", isDirectory: true)
        return base.appendingPathComponent("raymarch/screenshot-ocr.json")
    }

    public static func load(from url: URL = defaultURL, key: SymmetricKey? = nil) -> ScreenshotOCRIndex {
        guard let data = try? Data(contentsOf: url) else {
            return ScreenshotOCRIndex()
        }
        let plain: Data
        if ClipboardHistory.isEncrypted(data) {
            guard let key, let decrypted = try? ClipboardHistory.decrypt(data, using: key) else {
                return ScreenshotOCRIndex()
            }
            plain = decrypted
        } else {
            plain = data
        }
        guard let decoded = try? JSONDecoder().decode([String: Record].self, from: plain) else {
            return ScreenshotOCRIndex()
        }
        return ScreenshotOCRIndex(records: decoded)
    }

    /// True if the on-disk file exists and is still legacy plaintext (not AES.GCM encrypted).
    public static func isLegacyPlaintext(at url: URL = defaultURL) -> Bool {
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return false }
        return !ClipboardHistory.isEncrypted(data)
    }

    public func save(to url: URL = defaultURL, key: SymmetricKey? = nil) {
        do {
            let dir = url.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let json = try JSONEncoder().encode(records)
            let payload = try key.map { try ClipboardHistory.encrypt(json, using: $0) } ?? json
            try payload.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("raymarch: could not save screenshot OCR index: \(error)")
        }
    }

    public func isValid(_ record: Record, for entry: ScreenshotEntry) -> Bool {
        record.bytes == entry.bytes && abs(record.mtime - entry.date.timeIntervalSince1970) <= 1.0
    }

    public func needsIndexing(_ entry: ScreenshotEntry) -> Bool {
        guard let rec = records[entry.url.path] else { return true }
        return !isValid(rec, for: entry)
    }

    public func text(for entry: ScreenshotEntry) -> String? {
        guard let rec = records[entry.url.path], isValid(rec, for: entry) else { return nil }
        return rec.text
    }

    public func lowercasedText(for entry: ScreenshotEntry) -> String? {
        guard let rec = records[entry.url.path], isValid(rec, for: entry) else { return nil }
        return lowercased[entry.url.path] ?? rec.text.lowercased()
    }

    public mutating func set(_ text: String, for entry: ScreenshotEntry) {
        let key = entry.url.path
        records[key] = Record(mtime: entry.date.timeIntervalSince1970, bytes: entry.bytes, text: text)
        lowercased[key] = text.lowercased()
    }

    @discardableResult
    public mutating func prune(keeping paths: Set<String>) -> Bool {
        let before = records.count
        records = records.filter { paths.contains($0.key) }
        if records.count != before {
            lowercased = lowercased.filter { paths.contains($0.key) }
            return true
        }
        return false
    }
}

/// Naming, listing, and searching saved screenshots in `extensions.screenshot.save_path`.
public enum Screenshots {
    public static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "webp", "heic", "tiff", "tif", "gif"]

    private static func makeFilenameFormatter(timeZone: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "'Screenshot' yyyy-MM-dd 'at' HH.mm.ss"
        return f
    }

    /// Base filename without extension, e.g. `"Screenshot 2026-12-11 at 04.30.15"`.
    public static func baseFilename(for date: Date = Date(), timeZone: TimeZone = .current) -> String {
        makeFilenameFormatter(timeZone: timeZone).string(from: date)
    }

    /// Returns a non-colliding `.png` URL inside `directory` for `date`.
    public static func uniqueFileURL(in directory: URL, date: Date = Date(), timeZone: TimeZone = .current,
                                     exists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }) -> URL {
        let base = baseFilename(for: date, timeZone: timeZone)
        var candidate = directory.appendingPathComponent("\(base).png")
        var n = 2
        while exists(candidate.path) {
            candidate = directory.appendingPathComponent("\(base) (\(n)).png")
            n += 1
        }
        return candidate
    }

    /// Lists image files in `directory` (non-recursive, skipping hidden files), newest first.
    public static func list(in directory: String) -> [ScreenshotEntry] {
        guard !directory.isEmpty else { return [] }
        let dirURL = URL(fileURLWithPath: directory, isDirectory: true)
        let keys: [URLResourceKey] = [.isRegularFileKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: dirURL, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles]
        ) else { return [] }

        var entries: [ScreenshotEntry] = []
        entries.reserveCapacity(urls.count)
        for url in urls {
            guard imageExtensions.contains(url.pathExtension.lowercased()) else { continue }
            guard let values = try? url.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true else { continue }
            let date = values.contentModificationDate ?? values.creationDate ?? .distantPast
            let bytes = Int64(values.fileSize ?? 0)
            entries.append(ScreenshotEntry(url: url, name: url.lastPathComponent, date: date, bytes: bytes))
        }
        entries.sort {
            if $0.date != $1.date { return $0.date > $1.date }
            return $0.name.localizedStandardCompare($1.name) == .orderedDescending
        }
        return entries
    }

    /// Filters entries by matching every whitespace-separated token in `query` against either
    /// the filename or the cached OCR text (when `ocrIndex` is provided).
    /// For tokens of length >= 3, also tolerates sans-serif OCR `I`/`l` confusion (e.g. `mlx-llm` matching `mlx-Ilm`).
    public static func search(_ entries: [ScreenshotEntry], query: String, ocrIndex: ScreenshotOCRIndex? = nil) -> [ScreenshotEntry] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        guard !tokens.isEmpty else { return entries }
        return entries.filter { entry in
            let nameLower = entry.name.lowercased()
            let ocrLower = ocrIndex?.lowercasedText(for: entry)
            let ocrFolded = ocrLower.map(ocrFold)
            return tokens.allSatisfy { token in
                if nameLower.contains(token) { return true }
                guard let ocrLower else { return false }
                if ocrLower.contains(token) { return true }
                if token.count >= 3, let ocrFolded {
                    return ocrFolded.contains(ocrFold(token))
                }
                return false
            }
        }
    }

    /// Folds common sans-serif Vision OCR confusables (`i`/`l`) after lowercasing.
    public static func ocrFold(_ lowercased: String) -> String {
        lowercased.replacingOccurrences(of: "i", with: "l")
    }

    /// Returns a compact single-line excerpt of `text` centered around the first matching token in `query`
    /// (or the start of `text` when `query` is empty or unmatched).
    public static func snippet(in text: String, matching query: String = "", maxLength: Int = 80) -> String? {
        let collapsed = text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
        guard !collapsed.isEmpty, maxLength > 0 else { return nil }
        if collapsed.count <= maxLength { return collapsed }

        let tokens = query.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        let lower = collapsed.lowercased()
        let folded = ocrFold(lower)
        let matchOffset: Int? = tokens.lazy.compactMap { token -> Int? in
            if let r = lower.range(of: token) {
                return lower.distance(from: lower.startIndex, to: r.lowerBound)
            }
            if token.count >= 3, let r = folded.range(of: ocrFold(token)) {
                return folded.distance(from: folded.startIndex, to: r.lowerBound)
            }
            return nil
        }.first
        if let matchOffset {
            let startOffset = max(0, matchOffset - maxLength / 4)
            let startIdx = collapsed.index(collapsed.startIndex, offsetBy: min(startOffset, collapsed.count))
            let remaining = collapsed[startIdx...]
            let prefix = startOffset > 0 ? "…" : ""
            let budget = max(1, maxLength - prefix.count - 1)
            if remaining.count <= budget {
                return prefix + remaining
            }
            return prefix + remaining.prefix(budget) + "…"
        }
        return String(collapsed.prefix(max(1, maxLength - 1))) + "…"
    }

    /// Human-readable file size, e.g. `"412 KB"`, `"1.4 MB"`.
    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
