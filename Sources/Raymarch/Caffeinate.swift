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
    private static let sleepDisabledKey = "caffeinateSleepDisabledByUs"
    private static let cupIcon = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Caffeinate on")
    private static let heatCupIcon = NSImage(systemSymbolName: "cup.and.heat.waves.fill", accessibilityDescription: "Caffeinate on (lid closed)")
    private static let warnIcon = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Lid-closed sleep still disabled")

    private(set) static var expiresAt: Date?
    /// When true, also sets `pmset -a disablesleep 1` while caffeinate is active so the Mac stays awake
    /// even when the lid is closed (requires admin privileges once unless passwordless sudo is configured).
    private(set) static var allowLidClosed: Bool = UserDefaults.standard.bool(forKey: lidClosedKey)
    /// Tracks whether *we* set `disablesleep 1` (persisted so crashes/kills can still be detected and restored).
    private(set) static var sleepDisabledByUs: Bool = UserDefaults.standard.bool(forKey: sleepDisabledKey) {
        didSet { UserDefaults.standard.set(sleepDisabledByUs, forKey: sleepDisabledKey) }
    }
    static var onChange: (() -> Void)?

    static var isOn: Bool { assertion != 0 }

    /// Remaining seconds when timed, or nil when off / indefinite.
    static var remaining: TimeInterval? {
        guard isOn, let expiresAt else { return nil }
        return max(0, expiresAt.timeIntervalSinceNow)
    }

    static func toggle() { (isOn || sleepDisabledByUs) ? off() : on() }

    /// Toggles whether caffeinate also keeps the Mac awake with the lid closed.
    /// If caffeinate is currently active, applies the change asynchronously off the main thread.
    static func toggleLidClosed() {
        let next = !allowLidClosed
        if isOn {
            if next {
                Task { @MainActor in
                    let ok = await setSystemSleepDisabledAsync(true)
                    guard ok else { return }
                    sleepDisabledByUs = true
                    allowLidClosed = true
                    UserDefaults.standard.set(true, forKey: lidClosedKey)
                    updateStatusItem()
                    onChange?()
                }
                return
            } else if sleepDisabledByUs {
                Task { @MainActor in
                    let ok = await setSystemSleepDisabledAsync(false)
                    guard ok else { return }
                    sleepDisabledByUs = false
                    allowLidClosed = false
                    UserDefaults.standard.set(false, forKey: lidClosedKey)
                    updateStatusItem()
                    onChange?()
                }
                return
            }
        }
        allowLidClosed = next
        UserDefaults.standard.set(next, forKey: lidClosedKey)
        updateStatusItem()
        onChange?()
    }

    /// Turns caffeinate on (or updates its timer if already on). `duration == nil` keeps awake indefinitely.
    static func on(for duration: TimeInterval? = nil) {
        if let duration, (!duration.isFinite || duration <= 0) { return }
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
            ensureStatusItem()
        }

        if allowLidClosed && !sleepDisabledByUs {
            Task { @MainActor in
                let ok = await setSystemSleepDisabledAsync(true)
                if ok {
                    if isOn {
                        sleepDisabledByUs = true
                        updateStatusItem()
                        onChange?()
                    } else {
                        // Turned off while admin dialog was open: immediately restore sleep.
                        _ = await setSystemSleepDisabledAsync(false)
                    }
                }
            }
        }

        timer?.invalidate()
        timer = nil
        if let duration {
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

    /// Turns caffeinate off and restores `disablesleep 0` if we enabled it.
    /// Pass `synchronous: true` from `applicationWillTerminate` so cleanup runs before exit.
    static func off(synchronous: Bool = false) {
        guard isOn || sleepDisabledByUs else { return }
        timer?.invalidate()
        timer = nil
        expiresAt = nil
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
        if sleepDisabledByUs {
            if synchronous {
                if Self.runPmset(disable: false, allowPrompt: false) || Self.runPmset(disable: false, allowPrompt: true) {
                    sleepDisabledByUs = false
                    removeStatusItem()
                }
                onChange?()
                return
            }
            // Keep status item visible until `disablesleep 0` succeeds so it is never silently orphaned.
            ensureStatusItem()
            updateStatusItem()
            onChange?()
            Task { @MainActor in
                let ok = await setSystemSleepDisabledAsync(false)
                if ok {
                    sleepDisabledByUs = false
                    if !isOn { removeStatusItem() }
                } else {
                    // User canceled or failed: leave warning indicator so they can click to retry.
                    ensureStatusItem()
                }
                updateStatusItem()
                onChange?()
            }
            return
        }
        removeStatusItem()
        onChange?()
    }

    private static func ensureStatusItem() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = cupIcon
        item.button?.imagePosition = .imageLeading
        item.button?.target = target
        item.button?.action = #selector(Target.clicked)
        statusItem = item
    }

    private static func removeStatusItem() {
        if let statusItem { NSStatusBar.system.removeStatusItem(statusItem) }
        statusItem = nil
    }

    /// Runs `sudo -n /usr/bin/pmset -a disablesleep <0|1>` off the main thread,
    /// falling back to macOS's native administrator authorization dialog when needed.
    private static func setSystemSleepDisabledAsync(_ disable: Bool) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            Self.runPmset(disable: disable, allowPrompt: true)
        }.value
    }

    private nonisolated static func runPmset(disable: Bool, allowPrompt: Bool) -> Bool {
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
        guard allowPrompt else { return false }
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
        if !isOn && sleepDisabledByUs {
            button.image = warnIcon
            button.title = " sleep off"
            button.toolTip = "Lid-closed sleep is still disabled. Click to restore normal sleep."
            return
        }
        let lidSuffix = sleepDisabledByUs ? " (lid-closed active)" : ""
        button.image = sleepDisabledByUs ? heatCupIcon : cupIcon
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
