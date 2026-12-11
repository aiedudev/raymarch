import AppKit
import IOKit.ps
import IOKit.pwr_mgt
import RaymarchCore

/// Keeps the Mac awake until turned off, a timer expires, battery drops below the safety floor,
/// or Raymarch quits. Normal mode prevents display + system sleep (`caffeinate -di`); lock/system-only
/// mode prevents only system idle sleep (`caffeinate -i`) so the screen can lock & turn off while
/// background processes and local AI runs keep going. Optionally disables lid-closed sleep via
/// `pmset -a disablesleep 1` (restored to 0 when turned off or on quit).
@MainActor
enum Caffeinate {
    private static var assertion: IOPMAssertionID = 0
    private static var statusItem: NSStatusItem?
    private static var timer: Timer?
    private static var batteryTimer: Timer?
    private static let target = Target()
    private static let lidClosedKey = "caffeinateAllowLidClosed"
    private static let sleepDisabledKey = "caffeinateSleepDisabledByUs"
    private static let cupIcon = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Caffeinate on")
    private static let heatCupIcon = NSImage(systemSymbolName: "cup.and.heat.waves.fill", accessibilityDescription: "Caffeinate on (lid closed)")
    private static let lockIcon = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Caffeinate on (locked / system-only)")
    private static let warnIcon = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Lid-closed sleep still disabled")

    private(set) static var expiresAt: Date?
    /// True when holding a system-only assertion (display is allowed to sleep / lock while CPU stays awake).
    private(set) static var isSystemOnly: Bool = false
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

    /// Turns caffeinate on (or updates its timer/mode if already on). `duration == nil` keeps awake indefinitely.
    /// When `lockScreen` is true, holds a system-only assertion (so the display can sleep) and locks macOS.
    static func on(for duration: TimeInterval? = nil, systemOnly: Bool = false, lockScreen: Bool = false) {
        if let duration, (!duration.isFinite || duration <= 0) { return }
        let effectiveSystemOnly = systemOnly || lockScreen
        if !isOn || isSystemOnly != effectiveSystemOnly {
            let assertionType = (effectiveSystemOnly
                ? kIOPMAssertionTypePreventUserIdleSystemSleep
                : kIOPMAssertionTypePreventUserIdleDisplaySleep) as CFString
            let reason = (effectiveSystemOnly
                ? "Raymarch: macos:caffeinate_lock"
                : "Raymarch: macos:caffeinate") as CFString
            var id: IOPMAssertionID = 0
            let result = IOPMAssertionCreateWithName(assertionType,
                                                     IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                     reason, &id)
            guard result == kIOReturnSuccess else {
                NSLog("raymarch: caffeinate failed: \(result)")
                return
            }
            let oldAssertion = assertion
            assertion = id
            isSystemOnly = effectiveSystemOnly
            if oldAssertion != 0 {
                IOPMAssertionRelease(oldAssertion)
            }
            ensureStatusItem()
        }

        if allowLidClosed && !sleepDisabledByUs {
            Task { @MainActor in
                let ok = await setSystemSleepDisabledAsync(true, allowPrompt: true)
                if ok {
                    if isOn {
                        sleepDisabledByUs = true
                        updateStatusItem()
                        onChange?()
                    } else {
                        // Turned off while admin dialog was open: immediately restore sleep.
                        _ = await setSystemSleepDisabledAsync(false, allowPrompt: false)
                    }
                }
                if lockScreen && isOn {
                    Power.lockScreen()
                }
            }
        } else if lockScreen {
            Power.lockScreen()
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
        ensureBatteryGuardTimer()
        updateStatusItem()
        onChange?()
    }

    /// Turns caffeinate off and restores `disablesleep 0` if we enabled it.
    /// Pass `synchronous: true` from `applicationWillTerminate` so cleanup runs before exit.
    /// Pass `allowPrompt: false` for background/locked stops so no admin dialog appears behind the lock screen.
    static func off(synchronous: Bool = false, allowPrompt: Bool = true) {
        guard isOn || sleepDisabledByUs else { return }
        timer?.invalidate()
        timer = nil
        batteryTimer?.invalidate()
        batteryTimer = nil
        expiresAt = nil
        isSystemOnly = false
        if assertion != 0 {
            IOPMAssertionRelease(assertion)
            assertion = 0
        }
        if sleepDisabledByUs {
            if synchronous {
                if Self.runPmset(disable: false, allowPrompt: false) || (allowPrompt && Self.runPmset(disable: false, allowPrompt: true)) {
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
                let ok = await setSystemSleepDisabledAsync(false, allowPrompt: allowPrompt)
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
    /// falling back to macOS's native administrator authorization dialog when `allowPrompt` is true.
    private static func setSystemSleepDisabledAsync(_ disable: Bool, allowPrompt: Bool = true) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            Self.runPmset(disable: disable, allowPrompt: allowPrompt)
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

    private static func ensureBatteryGuardTimer() {
        guard batteryTimer == nil else { return }
        let t = Timer(timeInterval: 30.0, repeats: true) { _ in
            MainActor.assumeIsolated { Caffeinate.checkBatteryFloor() }
        }
        t.tolerance = 5.0
        RunLoop.main.add(t, forMode: .common)
        batteryTimer = t
    }

    private static func checkBatteryFloor() {
        guard isOn else { return }
        let status = currentBatteryStatus()
        if CaffeinateBatteryGuard.shouldStop(status: status) {
            NSLog("raymarch: caffeinate stopped automatically at \(status?.percent ?? 0)% battery")
            off(allowPrompt: false)
        }
    }

    private static func currentBatteryStatus() -> CaffeinateBatteryGuard.Status? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else {
            return nil
        }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(info, ps)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let cur = desc[kIOPSCurrentCapacityKey] as? Int,
                  let maxCap = desc[kIOPSMaxCapacityKey] as? Int,
                  maxCap > 0 else { continue }
            let state = desc[kIOPSPowerSourceStateKey] as? String
            let onBattery = (state == kIOPSBatteryPowerValue)
            let pct = Int((Double(cur) / Double(maxCap) * 100.0).rounded())
            return CaffeinateBatteryGuard.Status(isOnBattery: onBattery, percent: pct)
        }
        return nil
    }

    private static func tick() {
        guard isOn, let expiresAt else { return }
        if expiresAt.timeIntervalSinceNow <= 0 {
            off(allowPrompt: !isSystemOnly)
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
        var suffixes: [String] = []
        if isSystemOnly { suffixes.append("display can sleep") }
        if sleepDisabledByUs { suffixes.append("lid-closed active") }
        let suffix = suffixes.isEmpty ? "" : " (\(suffixes.joined(separator: ", ")))"
        button.image = isSystemOnly ? lockIcon : (sleepDisabledByUs ? heatCupIcon : cupIcon)
        if let rem = remaining {
            let label = CaffeinateDuration.format(rem)
            button.title = " \(label)"
            button.toolTip = "Mac stays awake for \(label)\(suffix). Click to stop."
        } else {
            button.title = ""
            button.toolTip = "Mac stays awake\(suffix). Click to stop."
        }
    }

    private final class Target: NSObject {
        @MainActor @objc func clicked() { Caffeinate.off() }
    }
}
