import AppKit
import Testing
import RaymarchCore
@testable import Raymarch

@MainActor
@Suite struct SpotifyPlaybackTests {
    @Test func launchesWithoutShowingWindows() {
        let options = SpotifyPlayback.launchConfiguration()
        #expect(!options.activates)
        #expect(options.hides)
    }

    @Test func sendsPlaylistDirectlyWithoutOpeningAURL() throws {
        let mix = try #require(try SpotifyMix.select(query: "ambient", answer: ""))
        let uri = try #require(mix.playbackURI)
        #expect(uri == "spotify:playlist:37i9dQZF1DX3Ogo9pFvBkY")
        let event = SpotifyPlayback.event(uri, pid: getpid())
        #expect(event.eventClass == 0x73706679)
        #expect(event.eventID == 0x50437478)
        #expect(event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue == uri)
    }
}
