import AppKit
import RaymarchCore

/// Floating Quick Look-style zoomable image preview window for `screenshot:gallery` (Enter) and
/// `clipboard:history` (`Ctrl+Enter`). Expands freely beyond the launcher window up to 92% of the
/// active screen and dynamically resizes as you zoom (`+`/`-`/`0`/`f`).
@MainActor
final class ImageLightboxWindow: NSObject, NSWindowDelegate {
    private static var current: ImageLightboxWindow?
    static var isOpen: Bool { current != nil }

    private let panel: LightboxPanel
    private let view: ImageLightboxView
    private weak var returnWindow: NSWindow?
    private var keyMonitor: Any?

    static func show(
        title: String,
        url: URL,
        decrypt: (@Sendable (Data) -> Data?)? = nil,
        appearance: Config.Appearance,
        onCopy: @escaping () -> Void
    ) {
        current?.close(restoreParent: false)
        let parent = NSApp.keyWindow
        let screen = parent?.screen ?? NSScreen.main ?? NSScreen.screens.first
        let instance = ImageLightboxWindow(
            title: title,
            url: url,
            decrypt: decrypt,
            appearance: appearance,
            screen: screen,
            returnWindow: parent,
            onCopy: onCopy
        )
        current = instance
        instance.present()
    }

    static func closeCurrent() {
        current?.close(restoreParent: true)
    }

    private init(
        title: String,
        url: URL,
        decrypt: (@Sendable (Data) -> Data?)?,
        appearance: Config.Appearance,
        screen: NSScreen?,
        returnWindow: NSWindow?,
        onCopy: @escaping () -> Void
    ) {
        self.returnWindow = returnWindow
        let font = NSFont.systemFont(ofSize: appearance.fontSize)
        let initialSize = NSSize(width: 720, height: 480)
        let frame = Self.centeredFrame(size: initialSize, on: screen)

        panel = LightboxPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false

        var closeAction: (() -> Void)?
        var copyAndDismissAction: (() -> Void)?
        var resizeAction: ((NSSize) -> Void)?
        view = ImageLightboxView(
            title: title,
            url: url,
            decrypt: decrypt,
            appearance: appearance,
            font: font,
            screenSize: { screen?.visibleFrame.size ?? NSSize(width: 1440, height: 900) },
            onResizeWindow: { size in resizeAction?(size) },
            onCopy: { copyAndDismissAction?() },
            onClose: { closeAction?() }
        )

        super.init()

        closeAction = { [weak self] in self?.close(restoreParent: true) }
        copyAndDismissAction = { [weak self] in
            onCopy()
            guard let self else { return }
            let parent = self.returnWindow as? LauncherPanel
            self.close(restoreParent: false)
            parent?.dismiss()
        }
        resizeAction = { [weak self] targetSize in
            guard let self else { return }
            let targetScreen = self.panel.screen ?? screen
            let nextFrame = Self.centeredFrame(size: targetSize, on: targetScreen)
            self.panel.setFrame(nextFrame, display: true, animate: false)
        }

        panel.delegate = self
        panel.contentView = view
    }

    private func present() {
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.panel.isKeyWindow else { return event }
            return self.view.handleKey(event) ? nil : event
        }
    }

    private func close(restoreParent: Bool) {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        panel.delegate = nil
        panel.orderOut(nil)
        if Self.current === self { Self.current = nil }
        if restoreParent, let parent = returnWindow, parent.isVisible {
            parent.makeKeyAndOrderFront(nil)
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Clicking outside the lightbox closes it; if focus left Raymarch, also let the launcher close.
        let appStillActive = NSApp.isActive
        close(restoreParent: appStillActive)
    }

    private static func centeredFrame(size: NSSize, on screen: NSScreen?) -> NSRect {
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let maxW = (visible.width * 0.92).rounded()
        let maxH = (visible.height * 0.92).rounded()
        let w = min(maxW, max(380, size.width.rounded()))
        let h = min(maxH, max(200, size.height.rounded()))
        let x = (visible.midX - w / 2).rounded()
        let y = (visible.midY - h / 2).rounded()
        return NSRect(x: x, y: y, width: w, height: h)
    }
}

private final class LightboxPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Content view inside `ImageLightboxWindow`.
@MainActor
final class ImageLightboxView: NSView {
    private let theme: Config.Appearance
    private let titleText: String
    private let screenSize: () -> NSSize
    private let onResizeWindow: (NSSize) -> Void
    private let onCopy: () -> Void
    private let onClose: () -> Void

    private let headerBar = NSView()
    private let titleLabel = NSTextField(labelWithString: "")
    private let zoomLabel = NSTextField(labelWithString: "Fit")
    private let headerDivider = NSView()
    private let scrollView = NSScrollView()
    private let documentContainer = CenteringImageContainer()
    private let imageView = NSImageView()
    private let footerDivider = NSView()
    private let footerBar = NSView()
    private let hintLabel = NSTextField(labelWithString: "+ / - Zoom   ·   0 Actual Size   ·   f Fit   ·   ⌘C Copy   ·   Esc Close")
    private let statusLabel = NSTextField(labelWithString: "")

    private var loadedImage: NSImage?
    /// `nil` = fit cleanly on screen (up to 88% of screen); otherwise explicit scale relative to 1:1 points.
    private var zoomScale: CGFloat? = nil
    private var statusClear: DispatchWorkItem?

    private static let headerH: CGFloat = 34
    private static let footerH: CGFloat = 30
    private static let minZoom: CGFloat = 0.10
    private static let maxZoom: CGFloat = 8.0
    private static let zoomStep: CGFloat = 0.10

    init(
        title: String,
        url: URL,
        decrypt: (@Sendable (Data) -> Data?)? = nil,
        appearance: Config.Appearance,
        font: NSFont,
        screenSize: @escaping () -> NSSize,
        onResizeWindow: @escaping (NSSize) -> Void,
        onCopy: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) {
        self.theme = appearance
        self.titleText = title
        self.screenSize = screenSize
        self.onResizeWindow = onResizeWindow
        self.onCopy = onCopy
        self.onClose = onClose
        super.init(frame: .zero)
        buildUI(font: font)
        loadImage(from: url, decrypt: decrypt)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private func buildUI(font: NSFont) {
        wantsLayer = true
        layer?.backgroundColor = NSColor(theme.background).cgColor
        layer?.cornerRadius = theme.cornerRadius
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(theme.border).cgColor
        layer?.masksToBounds = true

        let fg = NSColor(theme.foreground)
        let dim = NSColor(theme.dimmed)
        let border = NSColor(theme.border)

        headerBar.wantsLayer = true
        headerDivider.wantsLayer = true
        headerDivider.layer?.backgroundColor = border.cgColor
        footerDivider.wantsLayer = true
        footerDivider.layer?.backgroundColor = border.cgColor
        footerBar.wantsLayer = true

        titleLabel.stringValue = titleText
        titleLabel.font = NSFont(descriptor: font.fontDescriptor, size: theme.fontSize * 0.9) ?? font
        titleLabel.textColor = fg
        titleLabel.lineBreakMode = .byTruncatingMiddle

        zoomLabel.font = NSFont.monospacedDigitSystemFont(ofSize: theme.fontSize * 0.85, weight: .medium)
        zoomLabel.textColor = dim
        zoomLabel.alignment = .right

        hintLabel.font = NSFont(descriptor: font.fontDescriptor, size: theme.fontSize * 0.78) ?? font
        hintLabel.textColor = dim

        statusLabel.font = NSFont(descriptor: font.fontDescriptor, size: theme.fontSize * 0.78) ?? font
        statusLabel.textColor = NSColor(theme.accent)
        statusLabel.alignment = .right

        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        documentContainer.addSubview(imageView)

        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.documentView = documentContainer

        headerBar.addSubview(titleLabel)
        headerBar.addSubview(zoomLabel)
        footerBar.addSubview(hintLabel)
        footerBar.addSubview(statusLabel)
        [headerBar, headerDivider, scrollView, footerDivider, footerBar].forEach(addSubview)
    }

    private func loadImage(from url: URL, decrypt: (@Sendable (Data) -> Data?)?) {
        Task.detached(priority: .userInitiated) {
            guard let raw = try? Data(contentsOf: url) else { return }
            let data = decrypt?(raw) ?? raw
            guard let rep = NSBitmapImageRep(data: data) else { return }
            let image = NSImage(size: NSSize(width: rep.pixelsWide, height: rep.pixelsHigh))
            image.addRepresentation(rep)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.loadedImage = image
                self.imageView.image = image
                self.applyZoomAndResizeWindow()
            }
        }
    }

    override func layout() {
        super.layout()
        let pad = theme.padding
        let w = bounds.width
        let h = bounds.height

        headerBar.frame = NSRect(x: 0, y: 0, width: w, height: Self.headerH)
        let zoomW: CGFloat = 86
        zoomLabel.frame = NSRect(x: w - pad - zoomW, y: (Self.headerH - 18) / 2, width: zoomW, height: 18)
        titleLabel.frame = NSRect(x: pad, y: (Self.headerH - 18) / 2, width: max(40, w - pad * 3 - zoomW), height: 18)
        headerDivider.frame = NSRect(x: 0, y: Self.headerH, width: w, height: 1)

        footerBar.frame = NSRect(x: 0, y: h - Self.footerH, width: w, height: Self.footerH)
        footerDivider.frame = NSRect(x: 0, y: h - Self.footerH - 1, width: w, height: 1)
        let statusW: CGFloat = 80
        statusLabel.frame = NSRect(x: w - pad - statusW, y: (Self.footerH - 16) / 2, width: statusW, height: 16)
        hintLabel.frame = NSRect(x: pad, y: (Self.footerH - 16) / 2, width: max(40, w - pad * 3 - statusW), height: 16)

        scrollView.frame = NSRect(x: 0, y: Self.headerH + 1, width: w, height: max(0, h - Self.headerH - Self.footerH - 2))
        updateCanvasLayout()
    }

    /// Natural display size in points (Retina-aware: 100% is true 1:1 on screen).
    private func actualPointSize(for image: NSImage) -> NSSize {
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0
        guard let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 else {
            return image.size
        }
        return NSSize(width: CGFloat(rep.pixelsWide) / scale, height: CGFloat(rep.pixelsHigh) / scale)
    }

    /// Largest scale that still keeps the entire image inside the max floating window bounds (92% of screen).
    private func maxFitScale(for actual: NSSize) -> CGFloat {
        let screen = screenSize()
        let chromeH = Self.headerH + Self.footerH + 2
        let pad = theme.padding * 2
        let availW = max(200, (screen.width * 0.92).rounded(.down) - pad)
        let availH = max(140, (screen.height * 0.92).rounded(.down) - chromeH - pad)
        guard actual.width > 0, actual.height > 0 else { return 1.0 }
        return min(Self.maxZoom, max(Self.minZoom, min(availW / actual.width, availH / actual.height)))
    }

    private func screenFitScale(for actual: NSSize) -> CGFloat {
        min(1.0, maxFitScale(for: actual))
    }

    private func effectiveScale(for actual: NSSize) -> CGFloat {
        let ceiling = maxFitScale(for: actual)
        let raw = zoomScale ?? screenFitScale(for: actual)
        return min(ceiling, max(Self.minZoom, raw))
    }

    private func applyZoomAndResizeWindow() {
        guard let image = loadedImage else { return }
        let actual = actualPointSize(for: image)
        let scale = effectiveScale(for: actual)
        if zoomScale != nil { zoomScale = scale }
        let imgW = max(1, (actual.width * scale).rounded(.down))
        let imgH = max(1, (actual.height * scale).rounded(.down))
        let chromeH = Self.headerH + Self.footerH + 2
        let pad = theme.padding * 2
        let desired = NSSize(width: imgW + pad, height: imgH + chromeH + pad)
        onResizeWindow(desired)
        updateCanvasLayout()
        centerScrollView()
    }

    private func updateCanvasLayout() {
        let viewport = scrollView.contentSize
        guard let image = loadedImage else {
            documentContainer.frame = NSRect(origin: .zero, size: viewport)
            return
        }
        let actual = actualPointSize(for: image)
        let scale = effectiveScale(for: actual)
        // Always clamp drawn image inside the current viewport so it never clips out of bounds.
        let pad = theme.padding * 2
        let maxW = max(1, viewport.width - pad)
        let maxH = max(1, viewport.height - pad)
        let fitted = min(scale, min(maxW / max(1, actual.width), maxH / max(1, actual.height)))
        let imgW = max(1, (actual.width * fitted).rounded(.down))
        let imgH = max(1, (actual.height * fitted).rounded(.down))

        documentContainer.frame = NSRect(origin: .zero, size: viewport)
        imageView.frame = NSRect(
            x: ((viewport.width - imgW) / 2).rounded(),
            y: ((viewport.height - imgH) / 2).rounded(),
            width: imgW,
            height: imgH
        )

        let pct = Int((fitted * 100).rounded())
        if zoomScale != nil {
            zoomLabel.stringValue = "\(pct)%"
        } else {
            zoomLabel.stringValue = "Fit (\(pct)%)"
        }
    }

    private func zoom(delta: CGFloat) {
        guard let image = loadedImage else { return }
        let actual = actualPointSize(for: image)
        let ceiling = maxFitScale(for: actual)
        let current = effectiveScale(for: actual)
        // Snap to clean 10% increments (clamped so the image never overflows the window bounds).
        let stepped = ((current / Self.zoomStep).rounded() * Self.zoomStep) + delta
        let next = min(ceiling, max(Self.minZoom, stepped))
        zoomScale = next
        applyZoomAndResizeWindow()
    }

    private func resetActualSize() {
        guard let image = loadedImage else { return }
        let actual = actualPointSize(for: image)
        zoomScale = min(1.0, maxFitScale(for: actual))
        applyZoomAndResizeWindow()
    }

    private func resetFit() {
        zoomScale = nil
        applyZoomAndResizeWindow()
    }

    private func centerScrollView() {
        let clip = scrollView.contentView
        let doc = documentContainer.frame.size
        let vis = clip.bounds.size
        let x = max(0, (doc.width - vis.width) / 2)
        let y = max(0, (doc.height - vis.height) / 2)
        clip.scroll(to: NSPoint(x: x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    private func pan(dx: CGFloat, dy: CGFloat) {
        let clip = scrollView.contentView
        let doc = documentContainer.frame.size
        let vis = clip.bounds.size
        let cur = clip.bounds.origin
        let x = min(max(0, doc.width - vis.width), max(0, cur.x + dx))
        let y = min(max(0, doc.height - vis.height), max(0, cur.y + dy))
        clip.scroll(to: NSPoint(x: x, y: y))
        scrollView.reflectScrolledClipView(clip)
    }

    private func flashStatus(_ text: String) {
        statusClear?.cancel()
        statusLabel.stringValue = text
        let work = DispatchWorkItem { [weak self] in self?.statusLabel.stringValue = "" }
        statusClear = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4, execute: work)
    }

    func handleKey(_ event: NSEvent) -> Bool {
        let mods = Modifiers(event.modifierFlags)
        let code = event.keyCode
        let chars = event.charactersIgnoringModifiers ?? ""

        // Esc or Ctrl+Enter closes back to the launcher list
        if code == 53 || (mods == .control && (code == 36 || code == 76)) {
            onClose()
            return true
        }
        // Cmd+C copies the image and closes the preview + launcher so you can paste immediately
        if mods == .command && chars.lowercased() == "c" {
            onCopy()
            return true
        }
        // + / = (plain, Shift, Cmd, or numpad +) zooms in by 10%
        if chars == "+" || chars == "=" || code == 24 || code == 69 {
            zoom(delta: Self.zoomStep)
            return true
        }
        // - / _ (plain, Cmd, or numpad -) zooms out by 10%
        if chars == "-" || chars == "_" || code == 27 || code == 78 {
            zoom(delta: -Self.zoomStep)
            return true
        }
        // 0 (plain, Cmd, or numpad 0) resets to 100% actual size
        if chars == "0" || code == 29 || code == 82 {
            resetActualSize()
            return true
        }
        // f fits back to screen
        if mods.isEmpty && chars.lowercased() == "f" {
            resetFit()
            return true
        }
        // Arrow keys / Ctrl+hjkl pan when zoomed larger than screen
        let step: CGFloat = 56
        if code == 123 || (mods == .control && code == KeyCombo.keyCodes["h"]) { pan(dx: -step, dy: 0); return true }
        if code == 124 || (mods == .control && code == KeyCombo.keyCodes["l"]) { pan(dx: step, dy: 0); return true }
        if code == 126 || (mods == .control && code == KeyCombo.keyCodes["k"]) { pan(dx: 0, dy: -step); return true }
        if code == 125 || (mods == .control && code == KeyCombo.keyCodes["j"]) { pan(dx: 0, dy: step); return true }
        return true
    }
}

private final class CenteringImageContainer: NSView {
    override var isFlipped: Bool { true }
}
