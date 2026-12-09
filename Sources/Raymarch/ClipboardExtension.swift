import AppKit
import RaymarchCore

/// Clipboard history: copied text is remembered while enabled; clipboard:history browses it, and
/// choosing an entry copies it again (and pastes it, with paste = true).
@MainActor
final class ClipboardExtension: LauncherExtension {
    static let id = "clipboard"
    private let host: ExtensionHost
    let monitor = ClipboardMonitor()
    private var paste = true
    private var placeholder = ""

    init(host: ExtensionHost) {
        self.host = host
        monitor.onThumbnail = { host.refresh("clipboard") }
    }

    func apply(_ s: ExtensionSettings) throws {
        let settings = try ClipboardSettings(s)
        paste = settings.paste
        placeholder = settings.placeholder
        monitor.apply(settings)
    }

    func disable() { monitor.apply(nil) }

    var commands: [Command] {
        [Command(id: "history", title: "history") { [unowned self] in host.present(mode, "") }]
    }

    /// Entries beside a detail pane: the text, or the image, above where and when it was copied.
    var mode: PanelMode {
        PanelMode(name: "clipboard", placeholder: placeholder, search: { [unowned self] q in
            let found = monitor.history.search(q, limit: .max)
            let points = (host.iconPoints)()
            return PanelResults(count: found.count) { [unowned self] i in
                let entry = found[i]
                let thumb = entry.image.flatMap { monitor.thumbnail($0, points: points) }
                return PanelItem(title: entry.preview, iconPath: nil, symbol: thumb != nil ? nil : entry.image == nil ? "doc.text" : "photo", image: thumb,
                                 detail: { [unowned self] in detail(entry) }) { [unowned self] in
                    monitor.copy(entry)
                    if paste { host.paste() }
                }
            }
        }, onClose: { [unowned self] in
            host.root("")
        }, showsDetail: true)
    }

    private static let copiedFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private func detail(_ entry: ClipEntry) -> PanelDetail {
        let preview: PanelDetail.Preview = entry.image.map { .image(monitor.imageURL($0), decrypt: monitor.imageDecryptor()) } ?? .text(entry.text)
        var info = entry.information.map { (label: $0.label, value: $0.value, iconPath: $0.label == "Source" ? entry.sourcePath : nil) }
        info.append(("Copied", Self.copiedFormat.string(from: entry.date), nil))
        return PanelDetail(id: entry.identity + "\u{1}" + entry.date.description, preview: preview, information: info)
    }
}
