import AppKit
import Carbon
import RaymarchCore

/// Watches global keystrokes and expands snippet keywords in place in any app (needs Accessibility).
@MainActor
final class SnippetExpander {
    var snippets: [Snippet] = []
    var restoreClipboard = true
    /// Lookup for nested `{snippet name="..."}` placeholders.
    var lookup: (String) -> String? = { _ in nil }

    private var matcher = SnippetMatcher()
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var activationObserver: NSObjectProtocol?
    private var retryTimer: Timer?
    private var prompted = false
    private var expanding = false
    private static var pasteInFlight = false
    private static var pastePrompted = false

    deinit {
        // Ensure the unretained CGEventTap callback can never fire after deallocation.
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
    }

    /// Reads the current clipboard string, returning `""` if the pasteboard holds concealed/password-manager data.
    static func safeClipboardString(_ pb: NSPasteboard = .general) -> String {
        let types = Set((pb.types ?? []).map(\.rawValue))
        guard ClipboardHistory.allowsPasteboardTypes(types) else { return "" }
        return pb.string(forType: .string) ?? ""
    }

    /// True when the global keystroke tap is attached and listening.
    var isActive: Bool { tap != nil }

    /// Marker written to `eventSourceUserData` on synthetic events so the tap ignores them.
    private static let syntheticTag: Int64 = 0x524D_534E // "RMSN"

    func start() {
        guard tap == nil else { return }
        if activationObserver == nil {
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.matcher.reset() }
            }
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.leftMouseDown.rawValue)
        let me = Unmanaged.passUnretained(self).toOpaque()
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                let expander = Unmanaged<SnippetExpander>.fromOpaque(info).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    MainActor.assumeIsolated { expander.reenable() }
                    return Unmanaged.passUnretained(event)
                }
                if type == .leftMouseDown {
                    MainActor.assumeIsolated { expander.matcher.reset() }
                } else if type == .keyDown {
                    MainActor.assumeIsolated { expander.handle(event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: me
        ) else {
            if !prompted {
                prompted = true
                NSLog("raymarch: grant Accessibility permission for global snippet expansion")
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            scheduleRetry()
            return
        }
        retryTimer?.invalidate()
        retryTimer = nil
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        self.source = source
    }

    private func scheduleRetry() {
        guard retryTimer == nil else { return }
        let t = Timer(timeInterval: 3.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.start() }
        }
        RunLoop.main.add(t, forMode: .common)
        retryTimer = t
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        matcher.reset()
    }

    private func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func handle(_ event: CGEvent) {
        guard !expanding, !snippets.isEmpty else { return }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.syntheticTag else { return }
        // Never record or expand inside password fields or Raymarch's own UI.
        guard !IsSecureEventInputEnabled(), !NSApp.isActive else { matcher.reset(); return }

        let flags = event.flags
        if flags.contains(.maskCommand) || flags.contains(.maskControl) {
            matcher.reset()
            return
        }

        let code = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        switch code {
        case 51: // Backspace (Option+Backspace deletes a whole word, so reset the buffer)
            if flags.contains(.maskAlternate) {
                matcher.reset()
            } else {
                matcher.backspace()
            }
            return
        case 36, 48, 53, 76, 115, 117, 119, 123, 124, 125, 126: // Return, Tab, Esc, Enter, Home/Del/End, Arrows
            matcher.reset()
            return
        default:
            break
        }

        var len = 0
        var buf = [UniChar](repeating: 0, count: 8)
        event.keyboardGetUnicodeString(maxStringLength: buf.count, actualStringLength: &len, unicodeString: &buf)
        guard len > 0 else { return }
        let chars = String(utf16CodeUnits: buf, count: len)
        guard let matched = matcher.append(chars, snippets: snippets) else { return }
        expand(matched)
    }

    private func expand(_ snippet: Snippet) {
        let currentClipboard = Self.safeClipboardString()
        let result = SnippetRenderer.render(snippet.text, clipboard: { currentClipboard }, lookup: lookup)
        let backspaces = snippet.keyword.count
        let shouldRestore = restoreClipboard

        expanding = true
        // Wait for the triggering keystroke to land and for held modifiers (e.g. Shift on `:dt:`) to release
        // so synthetic Backspace, Cmd+V, and Left Arrow aren't corrupted into Shift+Cmd+V / Option+Backspace.
        Self.afterModifiersReleased(initialDelay: 0.015, deadline: Date().addingTimeInterval(0.35)) { [weak self] in
            guard let self else { return }
            Self.performExpansion(backspaces: backspaces, expansion: result, restoreClipboard: shouldRestore) {
                self.expanding = false
            }
        }
    }

    private static func afterModifiersReleased(initialDelay: TimeInterval, deadline: Date, run: @escaping @MainActor () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + initialDelay) {
            let held = NSEvent.modifierFlags.intersection([.shift, .option, .control, .command])
            if held.isEmpty || Date() >= deadline {
                run()
            } else {
                afterModifiersReleased(initialDelay: 0.015, deadline: deadline, run: run)
            }
        }
    }

    /// Pastes an already-rendered expansion into the frontmost app (used by both auto-expansion and snippets:search).
    static func pasteExpansion(_ expansion: SnippetExpansion, restoreClipboard: Bool, done: @escaping () -> Void = {}) {
        guard !pasteInFlight else { done(); return }
        // Without Accessibility permission, Cmd+V cannot be posted; leave the expanded text on the clipboard instead.
        guard AXIsProcessTrusted() else {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(expansion.text, forType: .string)
            if !pastePrompted {
                pastePrompted = true
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            done()
            return
        }
        pasteInFlight = true
        performExpansion(backspaces: 0, expansion: expansion, restoreClipboard: restoreClipboard) {
            pasteInFlight = false
            done()
        }
    }

    private static func performExpansion(
        backspaces: Int,
        expansion: SnippetExpansion,
        restoreClipboard: Bool,
        done: @escaping () -> Void
    ) {
        let pb = NSPasteboard.general
        let types = Set((pb.types ?? []).map(\.rawValue))
        // Never snapshot/re-write concealed password-manager items (re-writing bumps changeCount and breaks auto-clear).
        let canRestore = restoreClipboard && ClipboardHistory.allowsPasteboardTypes(types)
        let saved: [[(NSPasteboard.PasteboardType, Data)]]? = canRestore ? snapshot(pb) : nil

        // 1. Erase the typed keyword.
        let src = CGEventSource(stateID: .combinedSessionState)
        for _ in 0..<backspaces {
            postKey(51, flags: [], source: src)
        }

        // 2. Put the expanded text on the pasteboard marked transient so clipboard:history ignores it.
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        let autoGen = NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType")
        pb.clearContents()
        pb.declareTypes([.string, transient, autoGen], owner: nil)
        pb.setString(expansion.text, forType: .string)
        pb.setString("", forType: transient)
        pb.setString("", forType: autoGen)
        let changeCount = pb.changeCount

        // 3. Paste with Cmd+V.
        postKey(9, flags: .maskCommand, source: src) // 'v'

        // 4. Reposition caret if {cursor} was used, then restore the clipboard.
        let moveLeft = expansion.cursorOffset ?? 0
        let cursorDelay = 0.04
        if moveLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + cursorDelay) {
                let s = CGEventSource(stateID: .combinedSessionState)
                for _ in 0..<moveLeft {
                    postKey(123, flags: [], source: s) // Left Arrow
                }
            }
        }

        let restoreDelay = moveLeft > 0 ? 0.18 : 0.14
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay) {
            if let saved, pb.changeCount == changeCount {
                restore(saved, to: pb)
            }
            done()
        }
    }

    private static func postKey(_ code: CGKeyCode, flags: CGEventFlags, source: CGEventSource?) {
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.setIntegerValueField(.eventSourceUserData, value: syntheticTag)
            e.post(tap: .cghidEventTap)
        }
    }

    /// Only snapshot common, non-promised types so lazy Finder/Photoshop/Excel pasteboard providers don't hang the main thread.
    private static let safeSnapshotTypes: Set<NSPasteboard.PasteboardType> = [
        .string, .rtf, .rtfd, .html, .png, .tiff, .URL, .fileURL,
    ]

    private static func snapshot(_ pb: NSPasteboard) -> [[(NSPasteboard.PasteboardType, Data)]] {
        (pb.pasteboardItems ?? []).map { item in
            item.types.filter { safeSnapshotTypes.contains($0) }.compactMap { type in
                item.data(forType: type).map { (type, $0) }
            }
        }.filter { !$0.isEmpty }
    }

    private static func restore(_ items: [[(NSPasteboard.PasteboardType, Data)]], to pb: NSPasteboard) {
        pb.clearContents()
        guard !items.isEmpty else { return }
        let transient = NSPasteboard.PasteboardType("org.nspasteboard.TransientType")
        let restored = items.map { pairs -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            // Mark restored item transient so ClipboardMonitor doesn't re-record it as a new copy.
            item.setString("", forType: transient)
            return item
        }
        pb.writeObjects(restored)
    }
}
