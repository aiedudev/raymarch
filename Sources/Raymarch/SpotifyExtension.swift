import AppKit
import RaymarchCore

@MainActor
final class SpotifyExtension: LauncherExtension {
    static let id = "spotify"
    private static let modeName = "spotify-prompt"
    private let host: ExtensionHost
    private let settings: () -> ExtensionSettings?
    private let dismiss: () -> Void
    private var task: Task<Void, Never>?
    private var submitted = ""
    private var failure: String?
    private var selected: String?

    init(host: ExtensionHost, settings: @escaping () -> ExtensionSettings?, dismiss: @escaping () -> Void) {
        self.host = host
        self.settings = settings
        self.dismiss = dismiss
    }

    var commands: [Command] {
        [LuaAction.command("play_pause", plugin: Self.qualified("play_pause")),
         Command(id: "ai", keepsOpen: true,
                 withText: { [unowned self] text in
                     let query = SpotifyMix.playQuery(text) ?? text.trimmingCharacters(in: .whitespacesAndNewlines)
                     host.show(mode, query)
                     submit(query)
                 }, defaultSymbol: "music.note.list") { [unowned self] in
             host.present(mode, "")
         }]
    }

    func disable() { reset() }

    private func reset() {
        task?.cancel()
        task = nil
        submitted = ""
        selected = nil
        failure = nil
    }

    private var mode: PanelMode {
        PanelMode(name: Self.modeName, placeholder: "What would you like to hear?", search: { [unowned self] text in
            let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if query != submitted { reset() }
            if task != nil {
                let status = selected.map { "Starting \($0)…" } ?? "Choosing a Spotify playlist…"
                return PanelResults([PanelItem(title: status, symbol: "music.note.list",
                                               keepsOpen: true, busy: true) {}])
            }
            let title = query.isEmpty ? "Try “ambient music for reading”" : "Play on Spotify"
            var rows = [PanelItem(title: failure ?? title, symbol: "music.note.list", keepsOpen: true,
                                  launchTitle: failure == nil ? "Play" : "Retry") { [unowned self] in submit(query) }]
            if failure != nil {
                var allowed = CharacterSet.alphanumerics
                allowed.insert(charactersIn: "-._~")
                if let encoded = query.addingPercentEncoding(withAllowedCharacters: allowed),
                   let url = URL(string: "spotify:search:" + encoded) {
                    rows.append(PanelItem(title: "Search Spotify for “\(query)”", symbol: "magnifyingglass",
                                          restoresFocus: false) { NSWorkspace.shared.open(url) })
                }
            }
            return PanelResults(rows)
        }, onClose: host.backToRoot, onLeave: { [weak self] in self?.reset() }, allowsLaunchRepeat: false)
    }

    private func submit(_ query: String) {
        guard !query.isEmpty, task == nil else { return }
        submitted = query
        selected = nil
        failure = nil
        task = Task { [weak self] in
            guard let self else { return }
            do {
                guard let mix = try await SpotifyMix.resolve(query, ai: settings()), let uri = mix.playbackURI else {
                    throw ConfigError("No matching playlist. Try a mood or genre.")
                }
                try Task.checkCancellation()
                selected = mix.name
                host.refresh(Self.modeName)
                try await SpotifyPlayback.play(uri)
                guard !Task.isCancelled else { return }
                dismiss()
            } catch {
                guard !Task.isCancelled else { return }
                failure = (error as? ConfigError)?.description ?? error.localizedDescription
                task = nil
                host.refresh(Self.modeName)
            }
        }
        host.refresh(Self.modeName)
    }
}
