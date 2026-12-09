import AppKit
import IOKit.pwr_mgt
import RaymarchCore

/// Keeps the Mac and its display awake, as `caffeinate -di` does, until turned off, a timer expires,
/// or Raymarch quits. While on, a cup (plus remaining time when timed) shows in the menu bar; a click turns it off.
@MainActor
enum Caffeinate {
    private static var assertion: IOPMAssertionID = 0
    private static var statusItem: NSStatusItem?
    private static var timer: Timer?
    private static let target = Target()

    private(set) static var expiresAt: Date?
    static var onChange: (() -> Void)?

    static var isOn: Bool { assertion != 0 }

    /// Remaining seconds when timed, or nil when off / indefinite.
    static var remaining: TimeInterval? {
        guard isOn, let expiresAt else { return nil }
        return max(0, expiresAt.timeIntervalSinceNow)
    }

    static func toggle() { isOn ? off() : on() }

    /// Turns caffeinate on (or updates its timer if already on). `duration == nil` keeps awake indefinitely.
    static func on(for duration: TimeInterval? = nil) {
        if !isOn {
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     "Raymarch: macos:caffeinate" as CFString, &id)
            guard result == kIOReturnSuccess else {
                NSLog("raymarch: caffeinate failed: \(result)")
                return
            }
            assertion = id
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            item.button?.image = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Caffeinate on")
            item.button?.imagePosition = .imageLeading
            item.button?.target = target
            item.button?.action = #selector(Target.clicked)
            statusItem = item
        }

        timer?.invalidate()
        timer = nil
        if let duration, duration > 0 {
            expiresAt = Date().addingTimeInterval(duration)
            let t = Timer(timeInterval: 1.0, repeats: true) { _ in
                MainActor.assumeIsolated { Caffeinate.tick() }
            }
            t.tolerance = 0.25
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else {
            expiresAt = nil
        }
        updateStatusItem()
        onChange?()
    }

    static func off() {
        guard isOn else { return }
        timer?.invalidate()
        timer = nil
        expiresAt = nil
        IOPMAssertionRelease(assertion)
        assertion = 0
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        onChange?()
    }

    private static func tick() {
        guard isOn, let expiresAt else { return }
        if expiresAt.timeIntervalSinceNow <= 0 {
            off()
        } else {
            updateStatusItem()
        }
    }

    private static func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        if let rem = remaining {
            let label = CaffeinateDuration.format(rem)
            button.title = " \(label)"
            button.toolTip = "Mac stays awake for \(label). Click to stop."
        } else {
            button.title = ""
            button.toolTip = "Mac stays awake. Click to stop."
        }
    }

    private final class Target: NSObject {
        @MainActor @objc func clicked() { Caffeinate.off() }
    }
}
