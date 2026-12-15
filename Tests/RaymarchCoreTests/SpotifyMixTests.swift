import Foundation
import Testing
@testable import RaymarchCore

@Suite struct SpotifyMixTests {
    @Test func rootPlayShortcut() {
        #expect(SpotifyMix.command == "spotify:ai")
        #expect(LuaPlugin.ids.contains(SpotifyMix.command))
        #expect(SpotifyMix.playQuery("Play   ambient music ") == "ambient music")
        #expect(SpotifyMix.playQuery("play ") == nil)
        #expect(SpotifyMix.playQuery("playlist") == nil)
        #expect(SpotifyMix.playQuery("display settings") == nil)
    }

    @Test func offlineAndModelChoice() throws {
        let ambient = try #require(try SpotifyMix.select(query: "play and ambient music", answer: ""))
        #expect(ambient.name == "Ambient Relaxation")
        #expect(try SpotifyMix.select(query: "a dark ambient soundtrack", answer: "bad")?.name == "Dark Ambient")
        #expect(try SpotifyMix.select(query: "calm", answer: "<think>2</think>1") == ambient)
        #expect(try SpotifyMix.select(query: "unlisted", answer: "0") == nil)
        #expect(try SpotifyMix.select(query: "unknown", answer: "spotify:playlist:123") == nil)
        #expect(SpotifyMix(name: "", id: "\" & do shell script").playbackURI == nil)
    }

    @Test func playlistCatalog() throws {
        let count = try LuaPlugin.call(SpotifyMix.command, "count", "", as: Int.self)
        var ids = Set<String>()
        for number in 1...count {
            let mix = try #require(try SpotifyMix.select(query: "", answer: String(number)))
            #expect(mix.playbackURI != nil)
            #expect(ids.insert(mix.id).inserted)
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["RAYMARCH_TEST_MUSIC_MODEL"] == "1"))
    func localModel() async throws {
        let config = try Config.load(from: ConfigLocation.url)
        let settings = try #require(config.extensions["ai"])
        #expect(settings.enabled)
        let result = try await SpotifyMix.resolve("play ambient music", ai: settings)
        #expect(result?.name == "Ambient Relaxation")
        let mood = try await SpotifyMix.resolve("something soothing for drifting off under the covers", ai: settings)
        print("Bedtime selection:", mood?.name ?? "none")
        #expect(mood != nil)
    }
}
