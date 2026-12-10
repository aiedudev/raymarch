import AppKit
import IOKit.pwr_mgt
import RaymarchCore

/// Keeps the Mac and its display awake, as `caffeinate -di` does, until turned off, a timer expires,
/// or Raymarch quits. Optionally disables lid-closed sleep via `pmset -a disablesleep 1` (restored to 0
/// when turned off or on quit). While on, a cup (plus remaining time when timed) shows in the menu bar.
@MainActor
enum Caffeinate {
    private static var assertion: IOPMAssertionID = 0
    private static var statusItem: NSStatusItem?
    private static var timer: Timer?
    private static let target = Target()
    private static let lidClosedKey = "caffeinateAllowLidClosed"

    private(set) static var expiresAt: Date?
    /// When true, also sets `pmset -a disablesleep 1` while caffeinate is active so the Mac stays awake
    /// even when the lid is closed (requires admin privileges once unless passwordless sudo is configured).
    private(set) static var allowLidClosed: Bool = UserDefaults.standard.bool(forKey: lidClosedKey)
    /// Tracks whether *we* set `disablesleep 1`, so we always restore `0` on `off()` / quit.
    private static var sleepDisabledByUs = false
    static var onChange: (() -> Void)?

    static var isOn: Bool { assertion != 0 }

    /// Remaining seconds when timed, or nil when off / indefinite.
    static var remaining: TimeInterval? {
        guard isOn, let expiresAt else { return nil }
        return max(0, expiresAt.timeIntervalSinceNow)
    }

    static func toggle() { isOn ? off() : on() }

    /// Toggles whether caffeinate also keeps the Mac awake with the lid closed.
    /// If caffeinate is currently active, applies the change immediately.
    @discardableResult
    static func toggleLidClosed() -> Bool {
        let next = !allowLidClosed
        if isOn {
            if next {
                guard setSystemSleepDisabled(true) else { return false }
                sleepDisabledByUs = true
            } else if sleepDisabledByUs {
                if setSystemSleepDisabled(false) { sleepDisabledByUs = false }
            }
        }
        allowLidClosed = next
        UserDefaults.standard.set(next, forKey: lidClosedKey)
        updateStatusItem()
        onChange?()
        return true
    }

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

        if allowLidClosed && !sleepDisabledByUs {
            if setSystemSleepDisabled(true) {
                sleepDisabledByUs = true
            }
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
        if sleepDisabledByUs {
            if setSystemSleepDisabled(false) { sleepDisabledByUs = false }
        }
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
        onChange?()
    }

    /// Uses `sudo -n /usr/bin/pmset -a disablesleep <0|1>` if passwordless sudo is configured,
    /// otherwise prompts via macOS's native administrator authorization dialog.
    private static func setSystemSleepDisabled(_ disable: Bool) -> Bool {
        let flag = disable ? "1" : "0"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        p.arguments = ["-n", "/usr/bin/pmset", "-a", "disablesleep", flag]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        if (try? p.run()) != nil {
            p.waitUntilExit()
            if p.terminationStatus == 0 { return true }
        }
        var error: NSDictionary?
        let script = "do shell script \"/usr/bin/pmset -a disablesleep \(flag)\" with administrator privileges"
        let ok = NSAppleScript(source: script)?.executeAndReturnError(&error) != nil
        if let error { NSLog("raymarch: pmset disablesleep \(flag) failed: \(error)") }
        return ok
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
        let lidSuffix = sleepDisabledByUs ? " (lid-closed active)" : ""
        let iconName = sleepDisabledByUs ? "cup.and.heat.waves.fill" : "cup.and.saucer.fill"
        button.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Caffeinate on")
        if let rem = remaining {
            let label = CaffeinateDuration.format(rem)
            button.title = " \(label)"
            button.toolTip = "Mac stays awake for \(label)\(lidSuffix). Click to stop."
        } else {
            button.title = ""
            button.toolTip = "Mac stays awake\(lidSuffix). Click to stop."
        }
    }

    private final class Target: NSObject {
        @MainActor @objc func clicked() { Caffeinate.off() }
    }
}
