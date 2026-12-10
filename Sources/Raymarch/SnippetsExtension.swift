import AppKit
import RaymarchCore

/// Snippets: `snippets:search` browses/pastes snippets, `snippets:create` opens the two-column GUI editor,
/// and `SnippetExpander` auto-expands keywords globally as you type.
/// Backed by `~/.config/raymarch/snippets.toml` with live reload so it can also be edited in Vim.
@MainActor
final class SnippetsExtension: LauncherExtension {
    static let id = "snippets"
    private let host: ExtensionHost
    private let expander = SnippetExpander()
    private var store = SnippetStore()
    private var fileURL = SnippetStore.defaultURL
    private var watcher: DirectoryWatcher?
    private var watchedDir: String?
    private var lastLoadedData: Data?
    private var restoreClipboard = true
    private var expandEnabled = true
    private var placeholder = "search snippets"
    private var lastQuery = ""

    init(host: ExtensionHost) {
        self.host = host
        expander.lookup = { [weak self] name in self?.store.snippet(named: name)?.text }
    }

    func apply(_ s: ExtensionSettings) throws {
        let settings = try SnippetsSettings(s)
        restoreClipboard = settings.restoreClipboard
        expandEnabled = settings.expand
        placeholder = settings.placeholder
        fileURL = settings.file.isEmpty ? SnippetStore.defaultURL : URL(fileURLWithPath: settings.file)

        ensureStarterFileIfMissing()
        reloadFromDisk()
        watchFileDirectory()

        expander.restoreClipboard = restoreClipboard
        if settings.expand {
            expander.start()
        } else {
            expander.stop()
        }
    }

    func disable() {
        expander.stop()
        watcher = nil
        watchedDir = nil
    }

    var commands: [Command] {
        [
            Command(id: "search", title: "search", keepsOpen: true) { [unowned self] in
                reloadFromDisk()
                host.present(searchMode, "")
            },
            Command(id: "create", title: "create", keepsOpen: true) { [unowned self] in
                reloadFromDisk()
                openEditor(snippet: nil, returnToSearch: false)
            },
        ]
    }

    // MARK: Persistence & Live Reload

    private func ensureStarterFileIfMissing() {
        guard !FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let starter = SnippetStore(entries: [
            Snippet(name: "Date & Time", keyword: ":dt:", tags: ["dates"], text: "{date format=\"yyyy-MM-dd HH:mm\"}"),
            Snippet(name: "ISO Date", keyword: ":date:", tags: ["dates"], text: "{date format=\"yyyy-MM-dd\"}"),
        ])
        do { try starter.save(to: fileURL) }
        catch { NSLog("raymarch: could not create starter snippets.toml: \(error)") }
    }

    private func reloadFromDisk() {
        do {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                lastLoadedData = nil
                store = SnippetStore()
                expander.snippets = []
                return
            }
            let data = try Data(contentsOf: fileURL)
            // Skip redundant reloads when unrelated files in ~/.config/raymarch/ change or right after our own save.
            if data == lastLoadedData { return }
            lastLoadedData = data
            let raw = String(decoding: data, as: UTF8.self)
            var loaded = SnippetStore.parse(raw)
            // Preserve existing IDs for unchanged entries so open editors / action menus never duplicate or miss deletes.
            var oldPool = store.entries
            for idx in loaded.entries.indices {
                let e = loaded.entries[idx]
                if let matchIdx = oldPool.firstIndex(where: { $0.name == e.name && $0.keyword == e.keyword && $0.text == e.text })
                    ?? oldPool.firstIndex(where: { !$0.keyword.isEmpty && $0.keyword == e.keyword })
                    ?? oldPool.firstIndex(where: { !$0.name.isEmpty && $0.name == e.name }) {
                    loaded.entries[idx].id = oldPool[matchIdx].id
                    oldPool.remove(at: matchIdx)
                }
            }
            store = loaded
            expander.snippets = store.entries
        } catch {
            NSLog("raymarch: could not load snippets from \(fileURL.path): \(error)")
        }
    }

    private func saveToDisk() {
        do {
            try store.save(to: fileURL)
            lastLoadedData = try? Data(contentsOf: fileURL)
            expander.snippets = store.entries
        } catch {
            NSLog("raymarch: could not save snippets to \(fileURL.path): \(error)")
        }
    }

    private func watchFileDirectory() {
        let resolved = FileManager.default.fileExists(atPath: fileURL.path) ? fileURL.resolvingSymlinksInPath() : fileURL
        let dir = resolved.deletingLastPathComponent().path
        guard dir != watchedDir else { return }
        watchedDir = dir
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        watcher = DirectoryWatcher(paths: [dir]) { [weak self] in
            self?.reloadFromDisk()
            self?.host.refresh("snippets")
        }
    }

    // MARK: Search Mode

    private var searchMode: PanelMode {
        PanelMode(name: "snippets", placeholder: placeholder, search: { [unowned self] q in
            lastQuery = q
            let found = store.search(q)
            if found.isEmpty {
                let trimmed = q.trimmingCharacters(in: .whitespaces)
                let title = trimmed.isEmpty
                    ? "Create Snippet"
                    : "Create Snippet \u{201C}\(trimmed)\u{201D}"
                let prefill = trimmed.isEmpty ? nil : Snippet(name: trimmed, keyword: "", tags: [], text: "")
                let item = PanelItem(
                    title: title,
                    iconPath: nil,
                    symbol: "plus.circle",
                    kind: ItemKind(label: "New", standalone: true),
                    keepsOpen: true
                ) { [unowned self] in
                    openEditor(snippet: prefill, returnToSearch: true, isNew: true)
                }
                return PanelResults([item])
            }
            let symbol = host.symbol(Self.qualified("search"), "text.badge.plus")
            var items = found.map { row(for: $0, symbol: symbol) }
            // Append Accessibility hint at the bottom when query is empty so it never hijacks Enter on search results.
            if expandEnabled && !expander.isActive && q.trimmingCharacters(in: .whitespaces).isEmpty {
                items.append(PanelItem(
                    title: "Enable Accessibility for auto-expansion",
                    iconPath: nil,
                    symbol: "exclamationmark.triangle",
                    kind: ItemKind(label: "Permission", standalone: true),
                    keepsOpen: false
                ) {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                        NSWorkspace.shared.open(url)
                    }
                })
            }
            return PanelResults(items)
        }, onClose: { [unowned self] in
            host.root("")
        }, showsDetail: true)
    }

    private func row(for snippet: Snippet, symbol: String) -> PanelItem {
        let kind: ItemKind? = snippet.keyword.isEmpty ? nil : ItemKind(label: snippet.keyword)
        return PanelItem(
            title: snippet.displayTitle,
            iconPath: nil,
            symbol: symbol,
            kind: kind,
            detail: { [unowned self] in detail(for: snippet) },
            copy: (title: "Copy Snippet", run: { [unowned self] in copyExpanded(snippet) }),
            launchTitle: "Paste Snippet",
            extraActions: [
                (title: "Edit Snippet", keys: [], run: { [unowned self] in openEditor(snippet: snippet, returnToSearch: true) }),
                (title: "New Snippet", keys: [], run: { [unowned self] in openEditor(snippet: nil, returnToSearch: true) }),
                (title: "Delete Snippet", keys: [], run: { [unowned self] in delete(snippet) }),
                (title: "Open snippets.toml", keys: [], run: { [unowned self] in openInEditor() }),
            ]
        ) { [unowned self] in
            pasteExpanded(snippet)
        }
    }

    private func detail(for snippet: Snippet) -> PanelDetail {
        let clip = SnippetExpander.safeClipboardString()
        let expanded = SnippetRenderer.render(
            snippet.text,
            clipboard: { clip },
            lookup: { [weak self] name in self?.store.snippet(named: name)?.text }
        )
        var info: [(label: String, value: String, iconPath: String?)] = []
        if !snippet.keyword.isEmpty { info.append(("Keyword", snippet.keyword, nil)) }
        if !snippet.tags.isEmpty { info.append(("Tags", snippet.tags.joined(separator: ", "), nil)) }
        if expanded.text != snippet.text { info.append(("Template", snippet.preview, nil)) }
        info.append(("File", fileURL.lastPathComponent, nil))
        return PanelDetail(id: snippet.id + "\u{1}" + expanded.text, preview: .text(expanded.text), information: info)
    }

    private func pasteExpanded(_ snippet: Snippet) {
        let clip = SnippetExpander.safeClipboardString()
        let expanded = SnippetRenderer.render(
            snippet.text,
            clipboard: { clip },
            lookup: { [weak self] name in self?.store.snippet(named: name)?.text }
        )
        let shouldRestore = restoreClipboard
        // Wait briefly for the panel to dismiss and hand focus back to the previous app.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            SnippetExpander.pasteExpansion(expanded, restoreClipboard: shouldRestore)
        }
    }

    private func copyExpanded(_ snippet: Snippet) {
        let clip = SnippetExpander.safeClipboardString()
        let expanded = SnippetRenderer.render(
            snippet.text,
            clipboard: { clip },
            lookup: { [weak self] name in self?.store.snippet(named: name)?.text }
        )
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(expanded.text, forType: .string)
    }

    private func delete(_ snippet: Snippet) {
        store.remove(id: snippet.id)
        saveToDisk()
        host.refresh("snippets")
    }

    private func openInEditor() {
        ensureStarterFileIfMissing()
        host.refresh("snippets")
        NSWorkspace.shared.open(fileURL)
    }

    // MARK: Two-Column GUI Editor Mode

    private func openEditor(snippet: Snippet?, returnToSearch: Bool, isNew: Bool = false) {
        weak var editorRef: SnippetEditorView?
        let back: () -> Void = { [unowned self] in
            if returnToSearch {
                host.present(searchMode, lastQuery)
            } else {
                host.root("")
            }
        }
        let mode = PanelMode(
            name: "snippets-editor",
            placeholder: "",
            search: { _ in .empty },
            onClose: back,
            staysOpen: true,
            customView: { [unowned self] appearance, font in
                let view = SnippetEditorView(
                    snippet: snippet,
                    isNew: isNew || snippet == nil,
                    appearance: appearance,
                    font: font,
                    lookup: { [weak self] name in self?.store.snippet(named: name)?.text },
                    onSave: { [unowned self] saved in
                        store.upsert(saved)
                        saveToDisk()
                        host.present(searchMode, "")
                    },
                    onCancel: back
                )
                editorRef = view
                return view
            },
            handleKey: { event in
                editorRef?.handleKey(event) ?? false
            }
        )
        host.show(mode, "")
    }
}
