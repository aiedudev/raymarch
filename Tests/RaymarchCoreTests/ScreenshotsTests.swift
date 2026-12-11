import CryptoKit
import Foundation
import Testing
@testable import RaymarchCore

@Suite struct ScreenshotsTests {
    @Test func generatesSortableAndUniqueFilenames() {
        var cal = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        cal.timeZone = utc
        let date = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 4, minute: 30, second: 15))!

        #expect(Screenshots.baseFilename(for: date, timeZone: utc) == "Screenshot 2026-12-11 at 04.30.15")

        let dir = URL(fileURLWithPath: "/tmp/shots", isDirectory: true)
        let first = Screenshots.uniqueFileURL(in: dir, date: date, timeZone: utc, exists: { _ in false })
        #expect(first.lastPathComponent == "Screenshot 2026-12-11 at 04.30.15.png")

        let existing: Set<String> = [
            "/tmp/shots/Screenshot 2026-12-11 at 04.30.15.png",
            "/tmp/shots/Screenshot 2026-12-11 at 04.30.15 (2).png",
        ]
        let third = Screenshots.uniqueFileURL(in: dir, date: date, timeZone: utc, exists: { existing.contains($0) })
        #expect(third.lastPathComponent == "Screenshot 2026-12-11 at 04.30.15 (3).png")
    }

    @Test func listsOnlyImagesNewestFirstAndSearchesByTokens() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-shots-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let oldFile = dir.appendingPathComponent("Screenshot 2026-12-10 at 09.00.00.png")
        let newFile = dir.appendingPathComponent("Screenshot 2026-12-11 at 10.15.00.png")
        let jpgFile = dir.appendingPathComponent("mock-ui.JPG")
        let txtFile = dir.appendingPathComponent("notes.txt")
        let hiddenFile = dir.appendingPathComponent(".hidden.png")

        try Data([0x01, 0x02]).write(to: oldFile)
        try Data([0x01, 0x02, 0x03]).write(to: newFile)
        try Data([0x01]).write(to: jpgFile)
        try Data("hello".utf8).write(to: txtFile)
        try Data([0x01]).write(to: hiddenFile)

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let t2 = Date(timeIntervalSince1970: 1_700_000_100)
        let t3 = Date(timeIntervalSince1970: 1_700_000_200)
        try FileManager.default.setAttributes([.modificationDate: t1], ofItemAtPath: oldFile.path)
        try FileManager.default.setAttributes([.modificationDate: t2], ofItemAtPath: jpgFile.path)
        try FileManager.default.setAttributes([.modificationDate: t3], ofItemAtPath: newFile.path)

        let listed = Screenshots.list(in: dir.path)
        #expect(listed.map(\.name) == [
            "Screenshot 2026-12-11 at 10.15.00.png",
            "mock-ui.JPG",
            "Screenshot 2026-12-10 at 09.00.00.png",
        ])
        #expect(listed[0].bytes == 3)

        #expect(Screenshots.search(listed, query: "").count == 3)
        #expect(Screenshots.search(listed, query: "2026-12-11 10.15").map(\.name) == ["Screenshot 2026-12-11 at 10.15.00.png"])
        #expect(Screenshots.search(listed, query: "MOCK").map(\.name) == ["mock-ui.JPG"])
        #expect(Screenshots.search(listed, query: "nonexistent").isEmpty)
    }

    @Test func ocrIndexPersistsValidatesPrunesAndMatchesSearch() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-ocr-idx-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let t1 = Date(timeIntervalSince1970: 1_700_000_000)
        let e1 = ScreenshotEntry(url: dir.appendingPathComponent("Screenshot 2026-12-11 at 01.00.00.png"),
                                 name: "Screenshot 2026-12-11 at 01.00.00.png", date: t1, bytes: 1024)
        let e2 = ScreenshotEntry(url: dir.appendingPathComponent("Screenshot 2026-12-11 at 02.00.00.png"),
                                 name: "Screenshot 2026-12-11 at 02.00.00.png", date: t1, bytes: 2048)

        var index = ScreenshotOCRIndex()
        #expect(index.needsIndexing(e1) == true)
        index.set("Error: ECONNREFUSED 127.0.0.1:8080\nCheck oMLX server", for: e1)
        // Empty-text screenshot (e.g. photo) is cached and not re-indexed
        index.set("", for: e2)
        #expect(index.needsIndexing(e1) == false)
        #expect(index.needsIndexing(e2) == false)

        // Modified file (different size or mtime) invalidates cache
        let e1Edited = ScreenshotEntry(url: e1.url, name: e1.name, date: t1, bytes: 9999)
        #expect(index.needsIndexing(e1Edited) == true)
        #expect(index.text(for: e1Edited) == nil)

        // Round-trip save & load
        let cacheURL = dir.appendingPathComponent("screenshot-ocr.json")
        index.save(to: cacheURL)
        var loaded = ScreenshotOCRIndex.load(from: cacheURL)
        #expect(loaded.text(for: e1) == "Error: ECONNREFUSED 127.0.0.1:8080\nCheck oMLX server")
        #expect(loaded.text(for: e2) == "")

        // Search matches OCR text, mixed filename + OCR tokens, confusable I/l, and ignores empty-text entries
        #expect(Screenshots.search([e1, e2], query: "econnrefused omlx", ocrIndex: loaded) == [e1])
        #expect(Screenshots.search([e1, e2], query: "2026-12-11 8080", ocrIndex: loaded) == [e1])
        #expect(Screenshots.search([e1, e2], query: "missingword", ocrIndex: loaded).isEmpty)

        // Sans-serif OCR I/l confusable matching (e.g. Vision reading "mlx-llm" as "mlx-Ilm")
        var confusableIdx = ScreenshotOCRIndex()
        confusableIdx.set("mlx-Ilm-mac-arm64-apple-metal-advsimd (1.16.0)\nExtracting files...", for: e1)
        #expect(Screenshots.search([e1], query: "mlx-llm", ocrIndex: confusableIdx) == [e1])
        #expect(Screenshots.search([e1], query: "llm arm64", ocrIndex: confusableIdx) == [e1])
        let confusableSnip = Screenshots.snippet(in: "prefix text\nmlx-Ilm-mac-arm64-apple-metal-advsimd (1.16.0)", matching: "mlx-llm", maxLength: 36)
        #expect(confusableSnip != nil)
        #expect(confusableSnip!.contains("mlx-Ilm") == true)

        // Prune removes deleted entries
        #expect(loaded.prune(keeping: [e1.url.path]) == true)
        #expect(loaded.needsIndexing(e2) == true)
        #expect(loaded.prune(keeping: [e1.url.path]) == false)

        // Snippet highlights around matching token
        let snip = Screenshots.snippet(in: "Line one\n\nError: ECONNREFUSED 127.0.0.1:8080", matching: "econnrefused", maxLength: 40)
        #expect(snip != nil)
        #expect(snip!.localizedCaseInsensitiveContains("ECONNREFUSED") == true)
        #expect(Screenshots.snippet(in: "   \n  ", matching: "") == nil)
    }

    @Test func ocrIndexEncryptsAtRestAndMigratesLegacyPlaintext() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-ocr-enc-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let key = SymmetricKey(size: .bits256)
        let wrongKey = SymmetricKey(size: .bits256)
        let entry = ScreenshotEntry(url: dir.appendingPathComponent("secret.png"),
                                    name: "secret.png", date: Date(timeIntervalSince1970: 1_700_000_000), bytes: 512)
        let cacheURL = dir.appendingPathComponent("screenshot-ocr.json")

        // Save encrypted
        var idx = ScreenshotOCRIndex()
        idx.set("API_KEY=sk-super-secret-1234", for: entry)
        idx.save(to: cacheURL, key: key)

        let raw = try Data(contentsOf: cacheURL)
        #expect(ClipboardHistory.isEncrypted(raw) == true)
        #expect(ScreenshotOCRIndex.isLegacyPlaintext(at: cacheURL) == false)
        #expect(String(decoding: raw, as: UTF8.self).contains("sk-super-secret-1234") == false)

        // Wrong key or nil key cannot decrypt
        #expect(ScreenshotOCRIndex.load(from: cacheURL, key: nil).text(for: entry) == nil)
        #expect(ScreenshotOCRIndex.load(from: cacheURL, key: wrongKey).text(for: entry) == nil)
        // Correct key decrypts
        #expect(ScreenshotOCRIndex.load(from: cacheURL, key: key).text(for: entry) == "API_KEY=sk-super-secret-1234")

        // Legacy plaintext is detected and readable for migration
        idx.save(to: cacheURL, key: nil)
        #expect(ScreenshotOCRIndex.isLegacyPlaintext(at: cacheURL) == true)
        #expect(ScreenshotOCRIndex.load(from: cacheURL, key: key).text(for: entry) == "API_KEY=sk-super-secret-1234")
    }
}
