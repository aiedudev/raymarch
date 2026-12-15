import AppKit

/// A drag over any display picks a rectangle. Each command gives the rectangle a border of its own, so the
/// border shows which command is active. Escape, a right click or a click with no drag cancels.
@MainActor
final class RegionSelector {
    enum Border { case solid, dashed }

    private var windows: [NSWindow] = []
    private var previousApp: NSRunningApplication?
    private var done: ((CGRect?) -> Void)?
    private var resignObserver: NSObjectProtocol?
    private var pushedCursor = false

    /// `done` gets the rectangle in the coordinates of screencapture -R (points, origin at the top left
    /// of the main display), or nil after a cancel. The windows are off the screen before `done` runs.
    func begin(border: Border, color: NSColor, done: @escaping (CGRect?) -> Void) {
        guard windows.isEmpty else { return }
        self.done = done
        let front = NSWorkspace.shared.frontmostApplication
        previousApp = (front?.processIdentifier != NSRunningApplication.current.processIdentifier) ? front : nil

        // Activate Raymarch briefly while selecting so macOS honors our crosshair cursor and Escape key
        // over any underlying app (browsers, terminals, Electron apps, etc.).
        if !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            if AXIsProcessTrusted() {
                let app = AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier)
                AXUIElementSetAttributeValue(app, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            }
        }
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didResignActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.end(nil) }
        }
        NSCursor.crosshair.push()
        NSCursor.crosshair.set()
        pushedCursor = true

        let mouse = NSEvent.mouseLocation
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        var keyWindow: NSWindow?

        for screen in NSScreen.screens {
            let frame = screen.frame
            let view = RegionView(frame: NSRect(origin: .zero, size: frame.size))
            view.border = border
            view.color = color
            view.finish = { [weak self] rect in
                self?.end(rect.map {
                    CGRect(x: frame.minX + $0.minX, y: top - (frame.minY + $0.maxY), width: $0.width, height: $0.height)
                })
            }
            let window = RegionWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isOpaque = false
            // Almost clear: a fully clear window lets the clicks through to the windows below.
            window.backgroundColor = NSColor(white: 0, alpha: 0.01)
            window.hasShadow = false
            window.level = .screenSaver
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            window.isReleasedWhenClosed = false
            window.acceptsMouseMovedEvents = true
            window.ignoresMouseEvents = false
            window.contentView = view
            window.setFrame(frame, display: true)
            window.orderFrontRegardless()
            window.invalidateCursorRects(for: view)
            if frame.contains(mouse) {
                keyWindow = window
            }
            windows.append(window)
        }

        if let target = keyWindow ?? windows.first, let view = target.contentView {
            target.makeKeyAndOrderFront(nil)
            target.makeFirstResponder(view)
            target.invalidateCursorRects(for: view)
        }
        NSCursor.crosshair.set()
    }

    private func end(_ rect: CGRect?) {
        guard let done else { return }
        self.done = nil
        if let resignObserver {
            NotificationCenter.default.removeObserver(resignObserver)
            self.resignObserver = nil
        }
        windows.forEach { $0.orderOut(nil) }
        windows = []
        if pushedCursor {
            NSCursor.pop()
            pushedCursor = false
        }
        NSCursor.arrow.set()
        if NSApp.isActive, let previousApp {
            previousApp.activate()
        }
        previousApp = nil
        done(rect)
    }
}

private final class RegionWindow: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    override func becomeKey() {
        super.becomeKey()
        NSCursor.crosshair.set()
    }
}

private final class RegionView: NSView {
    var border = RegionSelector.Border.solid
    var color = NSColor.white
    var finish: ((NSRect?) -> Void)?
    private var origin: NSPoint?
    private var selection = NSRect.zero

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: bounds,
            options: [.activeAlways, .cursorUpdate, .mouseEnteredAndExited, .mouseMoved, .inVisibleRect],
            owner: self
        ))
    }

    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }
    override func mouseMoved(with event: NSEvent) { NSCursor.crosshair.set() }

    override func mouseDown(with event: NSEvent) {
        NSCursor.crosshair.set()
        origin = convert(event.locationInWindow, from: nil)
    }

    override func mouseDragged(with event: NSEvent) {
        NSCursor.crosshair.set()
        guard let origin else { return }
        var p = convert(event.locationInWindow, from: nil)
        p.x = min(max(p.x, bounds.minX), bounds.maxX)
        p.y = min(max(p.y, bounds.minY), bounds.maxY)
        selection = NSRect(x: min(origin.x, p.x), y: min(origin.y, p.y), width: abs(p.x - origin.x), height: abs(p.y - origin.y))
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        let rect = selection.integral
        finish?(rect.width >= 3 && rect.height >= 3 ? rect : nil)
    }

    override func rightMouseDown(with event: NSEvent) { finish?(nil) }

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { finish?(nil) } // Escape
    }

    override func draw(_ dirtyRect: NSRect) {
        guard selection.width > 0, selection.height > 0 else { return }
        color.withAlphaComponent(0.08).setFill()
        selection.fill()
        // A dark line below the colored one, so the border shows on light and on dark content.
        let path = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        path.lineWidth = 2
        NSColor(white: 0, alpha: 0.5).setStroke()
        path.stroke()
        path.lineWidth = 1
        if border == .dashed { path.setLineDash([6, 4], count: 2, phase: 0) }
        color.withAlphaComponent(1).setStroke()
        path.stroke()
    }
}
