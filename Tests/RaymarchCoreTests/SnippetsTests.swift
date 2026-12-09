import Foundation
import Testing
@testable import RaymarchCore

@Suite struct SnippetsTests {
    private static func fixedDate() -> (Date, Calendar) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let comps = DateComponents(year: 2026, month: 12, day: 9, hour: 15, minute: 42, second: 7)
        return (cal.date(from: comps)!, cal)
    }

    @Test func rendersRaycastDynamicPlaceholders() {
        let (now, cal) = Self.fixedDate()
        let locale = Locale(identifier: "en_US_POSIX")

        let r1 = SnippetRenderer.render(
            "date: {date format=\"yyyy-MM-dd\"} time: {time format=\"HH:mm\"} short: {date:yyyy/MM}",
            now: now, calendar: cal, locale: locale
        )
        #expect(r1.text == "date: 2026-12-09 time: 15:42 short: 2026/12")
        #expect(r1.cursorOffset == nil)

        let r2 = SnippetRenderer.render(
            "tomorrow: {date format=\"yyyy-MM-dd\" offset=\"+1d\"} lastWeek: {date format=\"yyyy-MM-dd\" offset=\"-1w\"}",
            now: now, calendar: cal, locale: locale
        )
        #expect(r2.text == "tomorrow: 2026-12-10 lastWeek: 2026-12-02")

        let r3 = SnippetRenderer.render(
            "day={day} id={uuid} clip={clipboard} literal={unknown}",
            now: now, calendar: cal, locale: locale,
            clipboard: { "copied-val" },
            uuid: { "UUID-123" }
        )
        #expect(r3.text == "day=Wednesday id=UUID-123 clip=copied-val literal={unknown}")
    }

    @Test func cursorPlaceholderCalculatesOffset() {
        let r = SnippetRenderer.render("title: {cursor}\ndate: 2026-12-09")
        #expect(r.text == "title: \ndate: 2026-12-09")
        #expect(r.cursorOffset == "\ndate: 2026-12-09".count)
    }

    @Test func nestedSnippetsExpandAndGuardCycles() {
        let map: [String: String] = [
            "Sig": "-- Best, Alice",
            "LoopA": "{snippet name=\"LoopB\"}",
            "LoopB": "{snippet name=\"LoopA\"}",
        ]
        let r = SnippetRenderer.render("Hi!\n{snippet name=\"Sig\"}", lookup: { map[$0] })
        #expect(r.text == "Hi!\n-- Best, Alice")

        // Cycle terminates safely without stack overflow.
        let cycle = SnippetRenderer.render("{snippet name=\"LoopA\"}", lookup: { map[$0] })
        #expect(!cycle.text.isEmpty)
    }

    @Test func tomlRoundTripMultilineAndTags() throws {
        let frontmatter = """
        ---
        layout: post
        title: {cursor}
        date: {date format="yyyy-MM-dd"}
        excerpt:
        description:
        ---
        """
        let store = SnippetStore(entries: [
            Snippet(name: "Blog Frontmatter", keyword: ":fm", tags: ["Ducat", "blog"], text: frontmatter),
            Snippet(name: "Date & Time", keyword: ":dt:", tags: [], text: "{date format=\"yyyy-MM-dd HH:mm\"}"),
            Snippet(name: "No Keyword", keyword: "", tags: ["misc"], text: "plain text"),
        ])

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-snippets-\(UUID()).toml")
        defer { try? FileManager.default.removeItem(at: url) }
        try store.save(to: url)

        let loaded = try SnippetStore.load(from: url)
        #expect(loaded.entries.count == 3)
        #expect(loaded.entries[0].name == "Blog Frontmatter")
        #expect(loaded.entries[0].keyword == ":fm")
        #expect(loaded.entries[0].tags == ["Ducat", "blog"])
        #expect(loaded.entries[0].text == frontmatter)
        #expect(loaded.entries[1].keyword == ":dt:")
        #expect(loaded.entries[1].text == "{date format=\"yyyy-MM-dd HH:mm\"}")
        #expect(loaded.entries[2].keyword == "")
        #expect(loaded.entries[2].tags == ["misc"])
    }

    @Test func matcherTracksSuffixBackspaceResetAndLongestMatch() {
        let snippets = [
            Snippet(name: "Short", keyword: "dt:", text: "short"),
            Snippet(name: "Full", keyword: ":dt:", text: "full"),
            Snippet(name: "Frontmatter", keyword: ":fm", text: "fm"),
        ]
        var matcher = SnippetMatcher()
        #expect(matcher.append("h", snippets: snippets) == nil)
        #expect(matcher.append("i", snippets: snippets) == nil)
        #expect(matcher.append(" ", snippets: snippets) == nil)
        #expect(matcher.append(":", snippets: snippets) == nil)
        #expect(matcher.append("d", snippets: snippets) == nil)
        #expect(matcher.append("x", snippets: snippets) == nil)
        matcher.backspace()
        #expect(matcher.append("t", snippets: snippets) == nil)
        let hit = matcher.append(":", snippets: snippets)
        #expect(hit?.name == "Full") // longest keyword wins over "dt:"
        #expect(matcher.buffer.isEmpty)

        #expect(matcher.append(":f", snippets: snippets) == nil)
        matcher.reset()
        #expect(matcher.append("m", snippets: snippets) == nil)
    }

    @Test func searchRanksExactKeywordFirstAndMatchesTags() {
        let store = SnippetStore(entries: [
            Snippet(name: "Date Format Notes", keyword: ":notes", tags: ["docs"], text: "notes"),
            Snippet(name: "Blog Frontmatter", keyword: ":fm", tags: ["Ducat"], text: "---"),
            Snippet(name: "Date & Time", keyword: ":dt:", tags: ["dates"], text: "{date}"),
        ])
        #expect(store.search(":dt:").first?.name == "Date & Time")
        #expect(store.search("Ducat").first?.name == "Blog Frontmatter")
    }

    @Test func configSectionParses() throws {
        let c = try Config.parse("[extensions.snippets]\nexpand = false\nrestore_clipboard = false")
        let s = try SnippetsSettings(try #require(c.extensions["snippets"]))
        #expect(!s.expand && !s.restoreClipboard)
        #expect(c.extensions["snippets"]?.enabled == true)
    }
}
