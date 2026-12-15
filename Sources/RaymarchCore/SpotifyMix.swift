import Foundation

public struct SpotifyMix: Decodable, Equatable, Sendable {
    public static let command = "spotify:ai"
    public let name: String
    public let id: String

    public static func playQuery(_ text: String) -> String? {
        guard text.prefix(5).lowercased() == "play " else { return nil }
        let query = text.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? nil : query
    }

    public static func select(query: String, answer: String) throws -> SpotifyMix? {
        let input = ["query": query, "answer": Chat.visible(answer)]
        return try LuaPlugin.call(command, "select", input, as: SpotifyMix?.self)
    }

    public static func resolve(_ query: String, ai: ExtensionSettings?) async throws -> SpotifyMix? {
        guard let ai, ai.enabled else { return try select(query: query, answer: "") }
        let prompt = try LuaPlugin.call(command, "prompt", "", as: String.self)
        do {
            guard var request = try Chat.request(base: ai.string("url"), model: ai.string("model"),
                                                  question: query, system: prompt, apiKey: ai.string("api_key"),
                                                  maxTokens: 16) else { throw ConfigError("Check extensions.ai.url") }
            request.timeoutInterval = 20
            let (bytes, response) = try await URLSession.shared.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                throw ConfigError("The AI server could not select a playlist")
            }
            var answer = ""
            stream: for try await line in bytes.lines {
                try Task.checkCancellation()
                switch try Chat.event(line) {
                case .text(let text): answer += text
                case .done: break stream
                case nil: continue
                }
            }
            return try select(query: query, answer: answer)
        } catch {
            try Task.checkCancellation()
            if let fallback = try select(query: query, answer: "") { return fallback }
            throw error
        }
    }

    public var playbackURI: String? {
        guard id.utf8.count == 22, id.utf8.allSatisfy({
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0)
        }) else { return nil }
        return "spotify:playlist:\(id)"
    }
}
