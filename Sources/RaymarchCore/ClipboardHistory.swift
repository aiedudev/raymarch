import CryptoKit
import Foundation

/// A copied image, kept as a PNG file in the history's image folder.
public struct ClipImage: Codable, Hashable, Sendable {
    /// File name inside the image folder: the PNG's content hash, so a copy made twice is stored once.
    public let file: String
    public let width: Int
    public let height: Int
    /// Size of the PNG.
    public let bytes: Int

    public init(file: String, width: Int, height: Int, bytes: Int) {
        self.file = file
        self.width = width
        self.height = height
        self.bytes = bytes
    }
}

public struct ClipEntry: Codable, Hashable, Sendable {
    /// The copied text; empty for an image.
    public let text: String
    public let image: ClipImage?
    public var date: Date
    /// The app that was in front when it was copied, and its bundle path for the icon.
    public var source: String?
    public var sourcePath: String?
    /// A single-line version of the text for display and matching; made once, not on every search.
    /// "Image (W×H)" for an image.
    public let preview: String
    /// `preview` lowercased, for matching.
    let matchText: String

    public init(text: String, date: Date, source: String? = nil, sourcePath: String? = nil) {
        self.text = text
        image = nil
        self.date = date
        self.source = source
        self.sourcePath = sourcePath
        let collapsed = text.prefix(1000).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        preview = String(collapsed.prefix(300))
        matchText = preview.lowercased()
    }

    public init(image: ClipImage, date: Date, source: String? = nil, sourcePath: String? = nil) {
        text = ""
        self.image = image
        self.date = date
        self.source = source
        self.sourcePath = sourcePath
        preview = "Image (\(image.width)×\(image.height))"
        matchText = "image \(image.width)x\(image.height)"
    }

    /// What makes two entries the same copy: the text, or the image's content.
    public var identity: String { image.map { "image:" + $0.file } ?? text }

    /// Rows for the details pane, without the copy date (formatted by the app in the user's locale).
    public var information: [(label: String, value: String)] {
        var rows: [(String, String)] = []
        if let source { rows.append(("Source", source)) }
        if let image {
            rows.append(("Type", "Image"))
            rows.append(("Dimensions", "\(image.width) × \(image.height)"))
            rows.append(("Size", ByteCountFormatter.string(fromByteCount: Int64(image.bytes), countStyle: .file)))
        } else {
            rows.append(("Type", "Text"))
            rows.append(("Characters", String(text.count)))
            rows.append(("Words", String(text.split(whereSeparator: \.isWhitespace).count)))
        }
        return rows
    }

    private enum CodingKeys: String, CodingKey { case text, image, date, source, sourcePath = "source_path" }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let date = try c.decode(Date.self, forKey: .date)
        let source = try c.decodeIfPresent(String.self, forKey: .source)
        let path = try c.decodeIfPresent(String.self, forKey: .sourcePath)
        if let image = try c.decodeIfPresent(ClipImage.self, forKey: .image) {
            self.init(image: image, date: date, source: source, sourcePath: path)
        } else {
            self.init(text: try c.decode(String.self, forKey: .text), date: date, source: source, sourcePath: path)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let image { try c.encode(image, forKey: .image) } else { try c.encode(text, forKey: .text) }
        try c.encode(date, forKey: .date)
        try c.encodeIfPresent(source, forKey: .source)
        try c.encodeIfPresent(sourcePath, forKey: .sourcePath)
    }
}

/// Copied text and images, newest first, without duplicates.
public struct ClipboardHistory: Sendable {
    public private(set) var entries: [ClipEntry]
    public var limit: Int { didSet { trim() } }

    /// Larger copies (a whole file, a huge log) are skipped rather than stored.
    public static let maxLength = 100_000

    public init(limit: Int, entries: [ClipEntry] = []) {
        self.limit = max(1, limit)
        self.entries = entries
        trim()
    }

    /// Records copied text, moving an existing identical entry to the front. Returns whether anything changed.
    @discardableResult
    public mutating func add(_ text: String, at date: Date = Date(), source: String? = nil, sourcePath: String? = nil) -> Bool {
        // Counting characters walks the whole text, so a huge copy is ruled out without reading past the limit.
        let fits = text.utf8.count <= Self.maxLength
            || text.index(text.startIndex, offsetBy: Self.maxLength + 1, limitedBy: text.endIndex) == nil
        guard fits, !text.allSatisfy(\.isWhitespace) else { return false }
        return add(ClipEntry(text: text, date: date, source: source, sourcePath: sourcePath))
    }

    /// Records an entry, moving an existing copy of the same thing to the front. Returns whether anything changed.
    @discardableResult
    public mutating func add(_ entry: ClipEntry) -> Bool {
        if entries.first?.identity == entry.identity { return false }
        entries.removeAll { $0.identity == entry.identity }
        entries.insert(entry, at: 0)
        trim()
        return true
    }

    public mutating func remove(_ entry: ClipEntry) { entries.removeAll { $0.identity == entry.identity } }

    /// The image files the entries use; any other file in the image folder can go.
    public var imageFiles: Set<String> { Set(entries.compactMap { $0.image?.file }) }

    public mutating func clear() { entries = [] }

    /// An empty query lists the most recent entries; otherwise fuzzy matches, best first, ties by recency.
    public func search(_ query: String, limit: Int) -> [ClipEntry] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return Array(entries.prefix(limit)) }
        let lower = q.lowercased()
        return entries.enumerated()
            .compactMap { i, e in Fuzzy.score(lowercased: lower, e.matchText).map { (e, $0, i) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .prefix(limit)
            .map(\.0)
    }

    private mutating func trim() {
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    // MARK: Encryption & Persistence

    /// Magic prefix for AES-GCM encrypted clipboard blobs (history JSON and saved images).
    private static let encryptedMagic = Data("RMC1".utf8)

    public enum CryptoError: Error, LocalizedError {
        case missingKey
        case invalidFormat

        public var errorDescription: String? {
            switch self {
            case .missingKey: "Clipboard history is encrypted, but no encryption key was provided."
            case .invalidFormat: "Encrypted clipboard data is truncated or malformed."
            }
        }
    }

    public static func isEncrypted(_ data: Data) -> Bool {
        data.starts(with: encryptedMagic)
    }

    public static func encrypt(_ data: Data, using key: SymmetricKey) throws -> Data {
        let box = try AES.GCM.seal(data, using: key)
        guard let combined = box.combined else { throw CryptoError.invalidFormat }
        return encryptedMagic + combined
    }

    public static func decrypt(_ data: Data, using key: SymmetricKey) throws -> Data {
        guard isEncrypted(data) else { return data }
        let payload = data.dropFirst(encryptedMagic.count)
        let box = try AES.GCM.SealedBox(combined: payload)
        return try AES.GCM.open(box, using: key)
    }

    public func save(to url: URL, key: SymmetricKey? = nil) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let raw = try encoder.encode(entries)
        let output = try key.map { try Self.encrypt(raw, using: $0) } ?? raw
        try output.write(to: url, options: [.atomic])
        // Clipboard contents can be sensitive; keep the file private to the user.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    public static func load(from url: URL, limit: Int, key: SymmetricKey? = nil) throws -> ClipboardHistory {
        guard FileManager.default.fileExists(atPath: url.path) else { return ClipboardHistory(limit: limit) }
        let raw = try Data(contentsOf: url)
        let json: Data
        let wasPlaintext: Bool
        if isEncrypted(raw) {
            guard let key else { throw CryptoError.missingKey }
            json = try decrypt(raw, using: key)
            wasPlaintext = false
        } else {
            json = raw
            wasPlaintext = true
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let history = ClipboardHistory(limit: limit, entries: try decoder.decode([ClipEntry].self, from: json))
        // One-time migration: re-save legacy plaintext clipboard.json encrypted in place.
        if wasPlaintext, let key { try? history.save(to: url, key: key) }
        return history
    }

    /// Where copied images are kept: next to clipboard.json when the history is kept, else in a temporary folder.
    public static func imageFolder(persist: Bool) -> URL {
        persist ? storeURL.deletingLastPathComponent().appendingPathComponent("clipboard-images", isDirectory: true)
            : FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-clipboard-images", isDirectory: true)
    }

    /// `$XDG_DATA_HOME/raymarch/clipboard.json`, defaulting to `~/.local/share`.
    public static var storeURL: URL {
        let env = ProcessInfo.processInfo.environment
        let base = env["XDG_DATA_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share")
        return base.appendingPathComponent("raymarch/clipboard.json")
    }
}

/// [extensions.clipboard], read by the clipboard extension.
public struct ClipboardSettings: Equatable {
    public var maxItems: Int
    public var persist: Bool
    public var paste: Bool
    public var placeholder: String
    /// Milliseconds between the keys of clipboard:typewrite.
    public var typewriteDelay: Int

    public init(_ s: ExtensionSettings) throws {
        maxItems = max(1, try s.int("max_items"))
        persist = try s.bool("persist")
        paste = try s.bool("paste")
        placeholder = try s.string("placeholder")
        typewriteDelay = max(0, try s.int("typewrite_delay_ms"))
    }
}
