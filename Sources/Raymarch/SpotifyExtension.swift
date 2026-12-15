import Foundation

@MainActor
final class SpotifyExtension: LauncherExtension {
    static let id = "spotify"

    var commands: [Command] {
        [LuaAction.command("play_pause", plugin: Self.qualified("play_pause"))]
    }
}
