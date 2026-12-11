import AppKit
import ImageIO
import RaymarchCore
import Vision

/// Screen captures to the clipboard and optionally to a folder on disk (`save_path`):
/// `screenshot:screen` (display), `screenshot:area` (drag a region, solid border),
/// `screenshot:ocr` (drag a region, dashed border, copy recognized text), and
/// `screenshot:history` (browse saved screenshots with a live preview and copy any back to the clipboard).
@MainActor
final class ScreenshotExtension: LauncherExtension {
    static let id = "screenshot"

    private let host: ExtensionHost
    /// appearance.accent, the color of the selection border.
    private let accent: () -> NSColor
    private var savePath = ""
    private var placeholder = "search screenshots"

    private var entries: [ScreenshotEntry] = []
    private var thumbs: [String: NSImage] = [:]
    private var pendingThumbs: Set<String> = []
    private var dimensionsCache: [String: String] = [:]
    private var tiffProvider: ScreenshotTIFFProvider?

    init(host: ExtensionHost, accent: @escaping () -> NSColor) {
        self.host = host
        self.accent = accent
    }

    func apply(_ s: ExtensionSettings) throws {
        savePath = try s.path("save_path")
        placeholder = try s.string("placeholder")
    }

    var commands: [Command] {
        [Command(id: "screen", title: "screen") { [unowned self] in screen() },
         Command(id: "area", title: "area") { [unowned self] in area() },
         Command(id: "ocr", title: "ocr") { [unowned self] in ocr() },
         Command(id: "history", title: "history") { [unowned self] in openHistory() }]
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
                    Self.copySavedFileToPasteboard(file, owner: self)
                }
            } else {
                // -c: to the clipboard; -x: no sound.
                shoot(["-c", "-x"]) {}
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
                    Self.copySavedFileToPasteboard(file, owner: self)
                }
            } else {
                shoot(["-c", "-x", "-R", rect]) {}
            }
        }
    }

    /// Drag a region (dashed border); the text Vision recognizes in it is copied.
    private func ocr() {
        region(.dashed) { [self] rect in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("raymarch-ocr-\(UUID().uuidString).png")
            shoot(["-x", "-R", rect, file.path]) {
                let text = Self.recognize(file)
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

    /// Reads the saved screenshot off-main and puts its raw PNG (+ lazy TIFF) onto the general pasteboard,
    /// without a `.fileURL` type so `ClipboardMonitor` records it as an image in `clipboard:history`.
    nonisolated private static func copySavedFileToPasteboard(_ file: URL, owner: ScreenshotExtension?) {
        guard let png = try? Data(contentsOf: file), !png.isEmpty else { return }
        DispatchQueue.main.async {
            MainActor.assumeIsolated {
                owner?.writeImageToPasteboard(png)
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

    // MARK: - History / Viewer

    private func openHistory() {
        reloadEntries()
        host.present(historyMode, "")
    }

    private func reloadEntries() {
        entries = Screenshots.list(in: savePath)
        // Drop cached thumbnails for files that no longer exist on disk.
        let valid = Set(entries.map(\.url.path))
        thumbs = thumbs.filter { valid.contains($0.key) }
        dimensionsCache = dimensionsCache.filter { valid.contains($0.key) }
    }

    private var historyMode: PanelMode {
        PanelMode(name: "screenshots", placeholder: placeholder, search: { [unowned self] q in
            if savePath.isEmpty {
                return PanelResults([PanelItem(
                    title: "Set extensions.screenshot.save_path to save & browse screenshots",
                    iconPath: nil,
                    symbol: "folder.badge.questionmark",
                    keepsOpen: true
                ) {}])
            }
            let found = Screenshots.search(entries, query: q)
            if found.isEmpty {
                let msg = entries.isEmpty
                    ? "No screenshots in \(FileSearch.folder(of: savePath + "/x", home: NSHomeDirectory()))"
                    : "No matching screenshots"
                return PanelResults([PanelItem(title: msg, iconPath: nil, symbol: "photo", keepsOpen: true) {}])
            }
            let points = (host.iconPoints)()
            return PanelResults(count: found.count) { [unowned self] i in
                let entry = found[i]
                let thumb = thumbnail(for: entry, points: points)
                let title = entry.url.deletingPathExtension().lastPathComponent
                return PanelItem(
                    title: title,
                    iconPath: nil,
                    symbol: thumb != nil ? nil : "photo",
                    image: thumb,
                    detail: { [unowned self] in detail(for: entry) },
                    openInApp: ("Open in Preview", { NSWorkspace.shared.open(entry.url) }),
                    copy: ("Copy", { [unowned self] in copyScreenshot(entry) }),
                    launchTitle: "Copy",
                    extraActions: [
                        ("Reveal in Finder", [], { NSWorkspace.shared.activateFileViewerSelecting([entry.url]) }),
                        ("Move to Trash", [], { [unowned self] in
                            try? FileManager.default.trashItem(at: entry.url, resultingItemURL: nil)
                            reloadEntries()
                            host.refresh("screenshots")
                        }),
                    ]
                ) { [unowned self] in
                    copyScreenshot(entry)
                }
            }
        }, onClose: { [unowned self] in
            host.root("")
        }, showsDetail: true)
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

    private func detail(for entry: ScreenshotEntry) -> PanelDetail {
        var info: [(String, String, String?)] = []
        if let dims = dimensions(for: entry) {
            info.append(("Dimensions", dims, nil))
        }
        info.append(("Size", Screenshots.formatBytes(entry.bytes), nil))
        info.append(("Taken", Self.dateFormat.string(from: entry.date), nil))
        info.append(("File", entry.name, nil))
        return PanelDetail(
            id: entry.url.path + "\u{1}" + entry.date.description,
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
    }

    /// The recognized lines in reading order; nil when there is no image (the capture was cancelled).
    nonisolated private static func recognize(_ file: URL) -> String? {
        guard let image = NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        do { try VNImageRequestHandler(cgImage: image).perform([request]) } catch {
            NSLog("raymarch: text recognition failed: \(error)")
            return ""
        }
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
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
