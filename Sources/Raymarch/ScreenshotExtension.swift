import AppKit
import AVFoundation
import ImageIO
import RaymarchCore
import Vision

/// Screen captures to the clipboard and optionally to a folder on disk (`save_path`):
/// `screenshot:screen` (display), `screenshot:area` (drag a region, solid border),
/// `screenshot:ocr` (drag a region, dashed border, copy recognized text), and
/// `screenshot:history` (browse saved screenshots with a live preview, background OCR search,
/// and copy any image or its text back to the clipboard).
@MainActor
final class ScreenshotExtension: LauncherExtension {
    static let id = "screenshot"

    private let host: ExtensionHost
    /// appearance.accent, the color of the selection border.
    private let accent: () -> NSColor
    private var savePath = ""
    private var placeholder = "search screenshots"
    private var soundEnabled = true
    private var activePlayer: AVAudioPlayer?

    private var entries: [ScreenshotEntry] = []
    private var lastDirMtime: Date?
    private var lastMtimeCheck = Date.distantPast
    private var reloadTask: Task<Void, Never>?
    private var thumbs: [String: NSImage] = [:]
    private var pendingThumbs: Set<String> = []
    private var dimensionsCache: [String: String] = [:]
    private var tiffProvider: ScreenshotTIFFProvider?

    /// Lazily loaded OCR cache for `screenshot:gallery` text search (`0o600`, FileVault-protected on disk).
    private var ocrIndex: ScreenshotOCRIndex?
    private var ocrTask: Task<Void, Never>?
    private var ocrDone = 0
    private var ocrTotal = 0
    private var lastQuery = ""

    init(host: ExtensionHost, accent: @escaping () -> NSColor) {
        self.host = host
        self.accent = accent
    }

    func apply(_ s: ExtensionSettings) throws {
        let nextPath = try s.path("save_path")
        let pathChanged = nextPath != savePath
        savePath = nextPath
        placeholder = try s.string("placeholder")
        soundEnabled = try s.bool("sound")
        if pathChanged && !savePath.isEmpty {
            reloadEntriesAsync(force: true)
        }
    }

    func disable() {
        ocrTask?.cancel()
        ocrTask = nil
        reloadTask?.cancel()
        reloadTask = nil
    }

    var commands: [Command] {
        [Command(id: "screen") { [unowned self] in screen() },
         Command(id: "area") { [unowned self] in area() },
         Command(id: "ocr") { [unowned self] in ocr() },
         Command(id: "gallery", keepsOpen: true) { [unowned self] in openHistory() }]
    }

    private static var asked = false

    /// macOS ties the permission to the signature the app had at the grant. After the signature changes
    /// (an ad hoc build replaced by a signed one) the old grant shows as on in System Settings but does
    /// not apply, and its switch does not repair it. So the first refusal after a start removes the
    /// old grant, and macOS asks again for the current signature.
    private static var allowed: Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // The preflight answer does not change until a restart. screencapture is a new process and gets
        // the current answer, so a grant given after the request applies immediately.
        if asked { return true }
        asked = true
        if let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "ScreenCapture", id]
            reset.standardOutput = FileHandle.nullDevice
            reset.standardError = FileHandle.nullDevice
            if (try? reset.run()) != nil { reset.waitUntilExit() }
        }
        CGRequestScreenCaptureAccess()
        NSLog("raymarch: grant Screen Recording permission to capture the screen")
        return false
    }

    /// Captures the screen: saves to `save_path` (when configured) and copies the image to the clipboard
    /// so it pastes anywhere and is picked up by `clipboard:history`.
    private func screen() {
        guard !running, Self.allowed else { return }
        running = true
        // Give the launcher a moment to fade out so it isn't in the picture.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [self] in
            if let file = prepareSaveFile() {
                shoot(["-x", file.path]) { [weak self] in
                    Self.afterSavedCapture(file, owner: self, fullScreen: true)
                }
            } else {
                // -c: to the clipboard; -x: no stock shutter sound (we play our own).
                shoot(["-c", "-x"]) { [weak self] in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.playCaptureSound(fullScreen: true) } }
                }
            }
        }
    }

    private var running = false
    private let selector = RegionSelector()

    /// Drag a region (solid border); saves to `save_path` (when configured) and copies the image to the clipboard.
    private func area() {
        region(.solid) { [self] rect in
            if let file = prepareSaveFile() {
                shoot(["-x", "-R", rect, file.path]) { [weak self] in
                    Self.afterSavedCapture(file, owner: self)
                }
            } else {
                shoot(["-c", "-x", "-R", rect]) { [weak self] in
                    DispatchQueue.main.async { MainActor.assumeIsolated { self?.playCaptureSound() } }
                }
            }
        }
    }

    /// Drag a region (dashed border); the text Vision recognizes in it is copied.
    private func ocr() {
        region(.dashed) { [self] rect in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-ocr-\(UUID().uuidString).png")
            shoot(["-x", "-R", rect, file.path]) {
                let text = Self.recognize(file, maxPixelSize: nil)
                try? FileManager.default.removeItem(at: file)
                DispatchQueue.main.async { MainActor.assumeIsolated { self.finish(text) } }
            }
        }
    }

    /// Creates `savePath` if needed and returns a unique PNG file URL, or nil if saving to disk is disabled.
    private func prepareSaveFile() -> URL? {
        guard !savePath.isEmpty else { return nil }
        let dir = URL(fileURLWithPath: savePath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return Screenshots.uniqueFileURL(in: dir)
        } catch {
            NSLog("raymarch: could not create screenshot folder \(savePath): \(error)")
            return nil
        }
    }

    /// Reads the saved screenshot off-main, puts its raw PNG (+ lazy TIFF) onto the general pasteboard
    /// (without `.fileURL` so `ClipboardMonitor` records it in `clipboard:history`), and indexes its OCR text
    /// in the background so it is immediately searchable in `screenshot:history`.
    nonisolated private static func afterSavedCapture(_ file: URL, owner: ScreenshotExtension?, fullScreen: Bool = false) {
        guard let png = try? Data(contentsOf: file), !png.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                owner?.writeImageToPasteboard(png)
                owner?.playCaptureSound(fullScreen: fullScreen)
                owner?.indexSingleCapture(file)
                owner?.reloadEntriesAsync(force: true)
            }
        }
    }

    private func writeImageToPasteboard(_ data: Data) {
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
            item.setData(data, forType: .png)
            let provider = ScreenshotTIFFProvider(data: data)
            tiffProvider = provider
            item.setDataProvider(provider, forTypes: [.tiff])
            pb.writeObjects([item])
        } else if let image = NSImage(data: data), let tiff = image.tiffRepresentation {
            if let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                item.setData(png, forType: .png)
                let provider = ScreenshotTIFFProvider(data: png)
                tiffProvider = provider
                item.setDataProvider(provider, forTypes: [.tiff])
                pb.writeObjects([item])
            } else {
                pb.setData(tiff, forType: .tiff)
            }
        }
    }

    /// Copies an existing screenshot file from disk back onto the clipboard.
    private func copyScreenshot(_ entry: ScreenshotEntry) {
        let url = entry.url
        Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: url), !data.isEmpty else { return }
            await MainActor.run { [weak self] in
                self?.writeImageToPasteboard(data)
            }
        }
    }

    /// Copies the recognized OCR text of a screenshot, running Vision on demand if not cached yet,
    /// then dismisses the gallery panel.
    private func copyScreenshotText(_ entry: ScreenshotEntry) {
        let index = ensureOCRIndex()
        if let cached = index.text(for: entry) {
            finish(cached)
            host.present(historyMode, "")
            return
        }
        let url = entry.url
        host.present(historyMode, "")
        Task.detached(priority: .userInitiated) {
            let text = Self.recognize(url, maxPixelSize: 2048) ?? ""
            await MainActor.run { [weak self] in
                guard let self else { return }
                var idx = self.ensureOCRIndex()
                idx.set(text, for: entry)
                self.ocrIndex = idx
                self.saveOCRIndexInBackground(idx)
                self.finish(text)
            }
        }
    }

    // MARK: - Background OCR Indexing

    private func ensureOCRIndex() -> ScreenshotOCRIndex {
        if let ocrIndex { return ocrIndex }
        let loaded = ScreenshotOCRIndex.load()
        ocrIndex = loaded
        return loaded
    }

    private func saveOCRIndexInBackground(_ snapshot: ScreenshotOCRIndex) {
        Task.detached(priority: .utility) {
            snapshot.save()
        }
    }

    private func clearOCRCache() {
        ocrTask?.cancel()
        ocrTask = nil
        ocrDone = 0
        ocrTotal = 0
        ocrIndex = ScreenshotOCRIndex()
        try? FileManager.default.removeItem(at: ScreenshotOCRIndex.defaultURL)
        host.refresh("screenshots")
    }

    /// Indexes one freshly captured screenshot on a low-priority background task.
    private func indexSingleCapture(_ file: URL) {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .fileSizeKey]
        guard let values = try? file.resourceValues(forKeys: keys) else { return }
        let date = values.contentModificationDate ?? values.creationDate ?? Date()
        let bytes = Int64(values.fileSize ?? 0)
        let entry = ScreenshotEntry(url: file, name: file.lastPathComponent, date: date, bytes: bytes)
        Task.detached(priority: .utility) {
            let text = Self.recognize(file, maxPixelSize: 2048) ?? ""
            await MainActor.run { [weak self] in
                guard let self else { return }
                var idx = self.ensureOCRIndex()
                idx.set(text, for: entry)
                self.ocrIndex = idx
                self.saveOCRIndexInBackground(idx)
            }
        }
    }

    /// Lazily backfills OCR for unindexed screenshots newest-first using 1 serial `.utility` worker.
    private func startOCRBackfillIfNeeded() {
        guard ocrTask == nil, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let idx = ensureOCRIndex()
        let pending = entries.filter { idx.needsIndexing($0) }
        guard !pending.isEmpty else {
            ocrDone = 0
            ocrTotal = 0
            return
        }
        ocrTotal = entries.count
        ocrDone = entries.count - pending.count
        ocrTask = Task.detached(priority: .utility) { [weak self] in
            var sinceSave = 0
            var lastRefresh = Date.distantPast
            for entry in pending {
                if Task.isCancelled { break }
                let text = Self.recognize(entry.url, maxPixelSize: 2048) ?? ""
                if Task.isCancelled { break }
                sinceSave += 1
                let shouldFlush = sinceSave >= 15
                if shouldFlush { sinceSave = 0 }
                let now = Date()
                let allowRefresh = now.timeIntervalSince(lastRefresh) >= 0.5
                let didRefresh = await MainActor.run { [weak self] () -> Bool in
                    guard let self else { return false }
                    // Skip re-inserting entries that were trashed while Vision was running.
                    guard self.entries.contains(where: { $0.url == entry.url }) else { return false }
                    var cur = self.ensureOCRIndex()
                    cur.set(text, for: entry)
                    self.ocrIndex = cur
                    self.ocrDone = min(self.ocrTotal, self.ocrDone + 1)
                    if shouldFlush {
                        self.saveOCRIndexInBackground(cur)
                    }
                    if allowRefresh {
                        self.host.refresh("screenshots")
                        return true
                    }
                    return false
                }
                if didRefresh { lastRefresh = now }
            }
            if !Task.isCancelled {
                await MainActor.run { [weak self] in
                    guard let self, let cur = self.ocrIndex else { return }
                    self.saveOCRIndexInBackground(cur)
                    self.ocrTask = nil
                    self.ocrDone = 0
                    self.ocrTotal = 0
                    self.host.refresh("screenshots")
                }
            }
        }
    }

    // MARK: - History / Viewer

    private func openHistory() {
        host.present(historyMode, "")
        reloadEntriesAsync(force: false)
    }

    private func reloadEntriesAsync(force: Bool) {
        let path = savePath
        guard !path.isEmpty else {
            entries = []
            lastDirMtime = nil
            return
        }
        let now = Date()
        if !force && !entries.isEmpty && now.timeIntervalSince(lastMtimeCheck) < 1.5 {
            return
        }
        lastMtimeCheck = now
        let prevMtime = lastDirMtime
        let hadEntries = !entries.isEmpty
        reloadTask?.cancel()
        reloadTask = Task.detached(priority: .userInitiated) { [weak self] in
            let dirMtime = (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
            if !force && hadEntries, let dirMtime, dirMtime == prevMtime {
                return
            }
            let listed = Screenshots.list(in: path)
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard let self, self.savePath == path else { return }
                self.lastDirMtime = dirMtime
                self.applyReloadedEntries(listed)
                self.startOCRBackfillIfNeeded()
                self.host.refresh("screenshots")
            }
        }
    }

    private func reloadEntries() {
        let listed = Screenshots.list(in: savePath)
        lastDirMtime = (try? FileManager.default.attributesOfItem(atPath: savePath))?[.modificationDate] as? Date
        applyReloadedEntries(listed)
    }

    private func applyReloadedEntries(_ listed: [ScreenshotEntry]) {
        entries = listed
        let valid = Set(entries.map(\.url.path))
        thumbs = thumbs.filter { valid.contains($0.key) }
        dimensionsCache = dimensionsCache.filter { valid.contains($0.key) }
        var idx = ensureOCRIndex()
        if idx.prune(keeping: valid) {
            ocrIndex = idx
            saveOCRIndexInBackground(idx)
        }
    }

    private var historyMode: PanelMode {
        PanelMode(name: "screenshots", placeholder: placeholder, search: { [unowned self] q in
            lastQuery = q.trimmingCharacters(in: .whitespacesAndNewlines)
            if savePath.isEmpty {
                return PanelResults([PanelItem(
                    title: "Set extensions.screenshot.save_path to save & browse screenshots",
                    iconPath: nil,
                    symbol: "folder.badge.questionmark",
                    keepsOpen: true
                ) {}])
            }
            let found = Screenshots.search(entries, query: q, ocrIndex: ocrIndex)
            if found.isEmpty {
                let msg: String
                if entries.isEmpty {
                    msg = "No screenshots in \(FileSearch.folder(of: savePath + "/x", home: NSHomeDirectory()))"
                } else if ocrTask != nil && ocrTotal > 0 {
                    msg = "No matching screenshots yet (indexing OCR \(ocrDone)/\(ocrTotal)…)"
                } else {
                    msg = "No matching screenshots"
                }
                return PanelResults([PanelItem(title: msg, iconPath: nil, symbol: "photo", keepsOpen: true) {}])
            }
            let points = (host.iconPoints)()
            let activeQuery = lastQuery
            return PanelResults(count: found.count) { [unowned self] i in
                let entry = found[i]
                let thumb = thumbnail(for: entry, points: points)
                let title = entry.url.deletingPathExtension().lastPathComponent
                return PanelItem(
                    title: title,
                    iconPath: nil,
                    symbol: thumb != nil ? nil : "photo",
                    image: thumb,
                    keepsOpen: true,
                    detail: { [unowned self] in detail(for: entry, query: activeQuery) },
                    openInApp: ("Open in Preview", { NSWorkspace.shared.open(entry.url) }),
                    copy: ("Copy", { [unowned self] in copyScreenshot(entry) }),
                    launchTitle: "Large Preview",
                    extraActions: [
                        PanelAction(title: "Copy Image") { [unowned self] in
                            copyScreenshot(entry)
                            host.present(historyMode, "")
                        },
                        PanelAction(title: "Copy Text (OCR)") { [unowned self] in copyScreenshotText(entry) },
                        PanelAction(title: "Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) },
                        PanelAction(title: "Move to Trash") { [unowned self] in
                            try? FileManager.default.trashItem(at: entry.url, resultingItemURL: nil)
                            reloadEntries()
                            host.refresh("screenshots")
                        },
                        PanelAction(title: "Clear OCR Cache") { [unowned self] in clearOCRCache() },
                    ],
                    onQuickPreview: { [unowned self] in openImagePreview(found, index: i) }
                ) { [unowned self] in
                    openImagePreview(found, index: i)
                }
            }
        }, onClose: { [unowned self] in
            lastQuery = ""
            host.root("")
        }, showsDetail: true)
    }

    private func openImagePreview(_ entries: [ScreenshotEntry], index: Int) {
        let items = entries.map { entry in
            let baseTitle = entry.url.deletingPathExtension().lastPathComponent
            let dims = dimensions(for: entry).map { " · \($0)" } ?? ""
            return LightboxItem(
                title: "\(baseTitle)\(dims)",
                url: entry.url,
                decrypt: nil,
                onCopy: { [unowned self] in copyScreenshot(entry) }
            )
        }
        ImageLightboxWindow.show(
            items: items,
            initialIndex: index,
            appearance: host.appearance()
        )
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private func detail(for entry: ScreenshotEntry, query: String) -> PanelDetail {
        var info: [(String, String, String?)] = []
        if let dims = dimensions(for: entry) {
            info.append(("Dimensions", dims, nil))
        }
        info.append(("Size", Screenshots.formatBytes(entry.bytes), nil))
        info.append(("Taken", Self.dateFormat.string(from: entry.date), nil))
        info.append(("File", entry.name, nil))
        let ocrText = ocrIndex?.text(for: entry)
        if let ocrText, let snippet = Screenshots.snippet(in: ocrText, matching: query, maxLength: 60) {
            info.append(("Text", snippet, nil))
        } else if ocrText == nil && ocrTask != nil {
            info.append(("Text", "Indexing…", nil))
        }
        let ocrState = ocrText.map { String($0.count) } ?? (ocrTask != nil ? "indexing" : "none")
        return PanelDetail(
            id: entry.url.path + "\u{1}" + entry.date.description + "\u{1}" + query + "\u{1}" + ocrState,
            preview: .image(entry.url, decrypt: nil),
            information: info
        )
    }

    private func dimensions(for entry: ScreenshotEntry) -> String? {
        if let cached = dimensionsCache[entry.url.path] { return cached }
        guard let src = CGImageSourceCreateWithURL(entry.url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
              let w = props[kCGImagePropertyPixelWidth] as? Int,
              let h = props[kCGImagePropertyPixelHeight] as? Int else { return nil }
        let s = "\(w) × \(h)"
        dimensionsCache[entry.url.path] = s
        return s
    }

    private func thumbnail(for entry: ScreenshotEntry, points: CGFloat) -> NSImage? {
        let key = entry.url.path
        if let img = thumbs[key] { return img }
        guard !pendingThumbs.contains(key) else { return nil }
        pendingThumbs.insert(key)
        let url = entry.url
        let maxPx = max(32, Int((points * 2).rounded()))
        Task.detached(priority: .utility) {
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPx,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            let cg: CGImage?
            if let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            } else {
                cg = nil
            }
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.pendingThumbs.remove(key)
                if let cg {
                    self.thumbs[key] = NSImage(cgImage: cg, size: NSSize(width: points, height: points))
                    self.host.refresh("screenshots")
                }
            }
        }
        return nil
    }

    // MARK: - Capture Helpers

    /// The dragged rectangle, as the value of screencapture -R. Nothing runs after a cancel.
    private func region(_ border: RegionSelector.Border, then: @escaping (String) -> Void) {
        guard !running, Self.allowed else { return }
        running = true
        selector.begin(border: border, color: accent()) { [self] rect in
            guard let rect else { running = false; return }
            let value = [rect.minX, rect.minY, rect.width, rect.height].map { String(Int($0)) }.joined(separator: ",")
            // Give the selection a moment to go off the screen so it isn't in the picture.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { then(value) }
        }
    }

    /// Runs screencapture; `then` runs off the main thread after it ends.
    private func shoot(_ arguments: [String], then: @escaping @Sendable () -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        process.terminationHandler = { _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self.running = false } }
            then()
        }
        do { try process.run() } catch {
            running = false
            NSLog("raymarch: could not start screencapture: \(error)")
        }
    }

    private func finish(_ text: String?) {
        guard let text else { return } // cancelled
        guard !text.isEmpty else { NSSound.beep(); return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        playCaptureSound()
    }

    private func playCaptureSound(fullScreen: Bool = false) {
        guard soundEnabled else { return }
        let name = fullScreen ? "screenshot-screen" : "screenshot-capture"
        let url = Bundle.main.url(forResource: name, withExtension: "wav")
            ?? URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("assets/\(name).wav")
        do {
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = 0.45
            player.prepareToPlay()
            activePlayer = player
            player.play()
        } catch {
            NSLog("raymarch: could not play \(name).wav: \(error)")
        }
    }

    /// The recognized lines in reading order; nil when there is no image (the capture was cancelled).
    /// When `maxPixelSize` is set, decodes a downscaled thumbnail directly via ImageIO to reduce RAM and time.
    nonisolated private static func recognize(_ file: URL, maxPixelSize: Int?) -> String? {
        autoreleasepool {
            let cgImage: CGImage?
            if let maxPx = maxPixelSize, let src = CGImageSourceCreateWithURL(file as CFURL, nil) {
                let opts: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPx,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                ]
                cgImage = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
            } else {
                cgImage = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil)
            }
            guard let cgImage else { return nil }
            let request = VNRecognizeTextRequest()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            do { try VNImageRequestHandler(cgImage: cgImage).perform([request]) } catch {
                NSLog("raymarch: text recognition failed: \(error)")
                return ""
            }
            return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
    }
}

/// Supplies `.tiff` lazily from PNG bytes only when a pasting app asks for TIFF.
private final class ScreenshotTIFFProvider: NSObject, NSPasteboardItemDataProvider {
    private let data: Data
    init(data: Data) { self.data = data }
    func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem, provideDataForType type: NSPasteboard.PasteboardType) {
        if type == .tiff, let tiff = NSImage(data: data)?.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
    }
}
