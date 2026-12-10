import Foundation

/// Search and display rules for password entries in the launcher.
public enum PasswordList {
    /// An empty query keeps the original order. Other queries match the title and user name.
    public static func search<Entry>(_ query: String, entries: [Entry], title: (Entry) -> String,
                                     username: (Entry) -> String) -> [Entry] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return entries }
        return Fuzzy.rank(query, entries, limit: .max, name: { title($0) + " " + username($0) })
    }

    public static func entryTitle(_ title: String, url: String, username: String) -> String {
        if !title.isEmpty { return title }
        return url.isEmpty ? username : url
    }

    public static func siteTitle(_ url: String) -> String {
        var title = url
        for prefix in ["https://", "http://"] where title.hasPrefix(prefix) { title.removeFirst(prefix.count) }
        if title.hasSuffix("/") { title.removeLast() }
        return title
    }

    /// Labels distinct passwords in the order they first appear in one audit finding.
    public static func auditLetters(_ passwords: [String]) -> [String: String] {
        var letters: [String: String] = [:]
        for password in passwords where letters[password] == nil {
            letters[password] = String(UnicodeScalar(UInt8(65 + letters.count % 26)))
        }
        return letters
    }
}
