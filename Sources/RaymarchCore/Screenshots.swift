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

    /// Filters entries by matching every whitespace-separated token in `query` against the filename.
    public static func search(_ entries: [ScreenshotEntry], query: String) -> [ScreenshotEntry] {
        let tokens = query.split(whereSeparator: \.isWhitespace).map { $0.lowercased() }
        guard !tokens.isEmpty else { return entries }
        return entries.filter { entry in
            let haystack = entry.name.lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    /// Human-readable file size, e.g. `"412 KB"`, `"1.4 MB"`.
    public static func formatBytes(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: max(0, bytes), countStyle: .file)
    }
}
