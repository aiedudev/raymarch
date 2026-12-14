import Foundation

/// The Steam games installed in Steam's libraries, for the steam extension.
public enum Steam {
    public struct Game: Equatable, Sendable {
        public let appID: String
        public let name: String
        /// The game's folder, under the library's steamapps/common.
        public let folder: String
        public init(appID: String, name: String, folder: String) {
            self.appID = appID
            self.name = name
            self.folder = folder
        }
        /// Starts the game through Steam.
        public var launchURL: URL { URL(string: "steam://rungameid/\(appID)")! }
    }

    /// Installed by Steam beside games; not a game.
    static let notGames: Set<String> = ["228980"]

    /// The quoted value of every "key" in a Valve key-value file (.vdf, .acf), in file order.
    public static func values(_ key: String, in text: String) -> [String] {
        var found: [String] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\"", omittingEmptySubsequences: false)
            // "key"<tab>"value" splits into ["", key, tabs, value, ""].
            guard parts.count >= 5, parts[1].lowercased() == key.lowercased() else { continue }
            found.append(parts[3].replacingOccurrences(of: "\\\\", with: "\\"))
        }
        return found
    }

    /// The libraries: Steam's own folder, then each one in steamapps/libraryfolders.vdf, once each.
    public static func libraries(root: String) -> [String] {
        let vdf = (try? String(contentsOfFile: root + "/steamapps/libraryfolders.vdf", encoding: .utf8)) ?? ""
        var seen: Set<String> = []
        return ([root] + values("path", in: vdf)).filter { seen.insert(($0 as NSString).standardizingPath).inserted }
    }

    /// A game from the text of an appmanifest_<id>.acf; nil when it has no id or name.
    public static func game(manifest text: String, library: String) -> Game? {
        guard let id = values("appid", in: text).first, let name = values("name", in: text).first,
              !id.isEmpty, !name.isEmpty, !notGames.contains(id) else { return nil }
        let dir = values("installdir", in: text).first ?? name
        return Game(appID: id, name: name, folder: library + "/steamapps/common/" + dir)
    }

    /// Every game installed in the libraries, by name.
    public static func games(root: String) -> [Game] {
        var found: [Game] = [], ids: Set<String> = []
        for library in libraries(root: root) {
            let apps = library + "/steamapps"
            let names = (try? FileManager.default.contentsOfDirectory(atPath: apps)) ?? []
            for file in names where file.hasPrefix("appmanifest_") && file.hasSuffix(".acf") {
                guard let text = try? String(contentsOfFile: apps + "/" + file, encoding: .utf8),
                      let g = game(manifest: text, library: library), ids.insert(g.appID).inserted else { continue }
                found.append(g)
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The app inside a game's folder, for its icon; nil when there is none.
    public static func app(in folder: String) -> String? {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.sorted().first { $0.hasSuffix(".app") }.map { folder + "/" + $0 }
    }

    /// The games matching what is typed, best first; all of them when nothing is typed.
    public static func search(_ games: [Game], _ query: String) -> [Game] {
        query.trimmingCharacters(in: .whitespaces).isEmpty ? games : Fuzzy.rank(query, games, limit: .max, name: \.name)
    }
}
