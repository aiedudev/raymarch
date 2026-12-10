import RaymarchCore
import Testing

@Suite struct PasswordListTests {
    private struct Login: Equatable {
        let title: String
        let username: String
    }

    @Test func searchRanksTitleAndUserNameAndPreservesOrderForBlankQueries() {
        let entries = [
            Login(title: "Work Mail", username: "alex"),
            Login(title: "Alex", username: "other"),
            Login(title: "Calendar", username: "pat"),
        ]
        #expect(PasswordList.search(" \t ", entries: entries, title: \.title, username: \.username) == entries)
        #expect(PasswordList.search(" ALEX ", entries: entries, title: \.title, username: \.username) == [entries[1], entries[0]])
        #expect(PasswordList.search("work", entries: entries, title: \.title, username: \.username) == [entries[0]])
        #expect(PasswordList.search("missing", entries: entries, title: \.title, username: \.username).isEmpty)
    }

    @Test func entryTitleFallsBackToAddressAndThenUserName() {
        #expect(PasswordList.entryTitle("Mail", url: "example.com", username: "pat") == "Mail")
        #expect(PasswordList.entryTitle("", url: "example.com", username: "pat") == "example.com")
        #expect(PasswordList.entryTitle("", url: "", username: "pat") == "pat")
        #expect(PasswordList.entryTitle("", url: "", username: "").isEmpty)
    }

    @Test(arguments: [("https://example.test/", "example.test"), ("http://example.test/path", "example.test/path"),
                      ("https://example.test/path//", "example.test/path/"), ("https://example.test/?page=2", "example.test/?page=2"),
                      ("ftp://example.test/", "ftp://example.test"), ("example.test", "example.test"), ("", "")])
    func siteTitles(_ url: String, _ expected: String) {
        #expect(PasswordList.siteTitle(url) == expected)
    }

    @Test func auditLettersUseFirstOccurrenceAndRepeatAfterZ() {
        #expect(PasswordList.auditLetters([]).isEmpty)
        #expect(PasswordList.auditLetters(["one", "two", "one", "", "Three", "three"]) ==
                ["one": "A", "two": "B", "": "C", "Three": "D", "three": "E"])
        let passwords = (0..<28).map { "sample-\($0)" }
        let letters = PasswordList.auditLetters(passwords)
        #expect(letters.count == 28)
        #expect(letters[passwords[25]] == "Z")
        #expect(letters[passwords[26]] == "A")
        #expect(letters[passwords[27]] == "B")
    }
}
