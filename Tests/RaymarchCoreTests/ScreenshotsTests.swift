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
}
