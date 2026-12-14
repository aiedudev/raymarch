import AppKit
import IOKit
import IOKit.ps
import IOKit.pwr_mgt
import RaymarchCore

/// Keeps the Mac awake until turned off, a timer expires, battery drops below the safety floor,
/// thermal pressure gets too high, or Raymarch quits. Normal mode prevents display + system sleep
/// (`caffeinate -di`); lock/system-only mode prevents only system idle sleep (`caffeinate -i`) so
/// the screen can lock & turn off while background processes, SSH, Rex, and local AI runs keep going.
/// Optionally disables lid-closed sleep via `pmset -a disablesleep 1` (restored to 0 when turned off
/// or on quit). While the lid is closed, the assertion automatically downgrades to system-only so the
/// display & GPU compositor can sleep instead of overheating.
@MainActor
enum Caffeinate {
    private static var assertion: IOPMAssertionID = 0
    private static var statusItem: NSStatusItem?
    private static var timer: Timer?
    private static var guardTimer: Timer?
    private static var thermalObserver: NSObjectProtocol?
    private static var lidNotifyPort: IONotificationPortRef?
    private static var lidInterestNotifier: io_object_t = IO_OBJECT_NULL
    private static let target = Target()
    private static let lidClosedKey = "caffeinateAllowLidClosed"
    private static let sleepDisabledKey = "caffeinateSleepDisabledByUs"
    private static let cupIcon = NSImage(systemSymbolName: "cup.and.saucer.fill", accessibilityDescription: "Caffeinate on")
    private static let heatCupIcon = NSImage(systemSymbolName: "cup.and.heat.waves.fill", accessibilityDescription: "Caffeinate on (lid closed)")
    private static let lockIcon = NSImage(systemSymbolName: "lock.fill", accessibilityDescription: "Caffeinate on (locked / system-only)")
    private static let warnIcon = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Lid-closed sleep still disabled")

    private(set) static var expiresAt: Date?
    /// True when the active assertion is system-only (display is allowed to sleep / lock while CPU stays awake).
    private(set) static var isSystemOnly: Bool = false
    /// True when the caller explicitly requested system-only / lock mode (as opposed to auto-downgrade on lid close).
    private static var requestedSystemOnly: Bool = false
    /// Cached laptop lid state (`AppleClamshellState`), refreshed on start and via IOKit interest notifications.
    private(set) static var isLidClosed: Bool = false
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
        requestedSystemOnly = systemOnly || lockScreen
        isLidClosed = readLidClosedState()
        guard reconcileAssertion() else { return }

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
        startSafetyMonitors()
        updateStatusItem()
        onChange?()
    }

    /// Ensures the active IOPMAssertion matches `CaffeinateAssertionPolicy.effectiveMode(...)`.
    /// Creates the replacement assertion before releasing the previous one so there is no gap.
    @discardableResult
    private static func reconcileAssertion() -> Bool {
        let mode = CaffeinateAssertionPolicy.effectiveMode(
            requestedSystemOnly: requestedSystemOnly,
            lidClosed: isLidClosed
        )
        let wantSystemOnly = (mode == .systemOnly)
        if isOn && isSystemOnly == wantSystemOnly {
            return true
        }
        let assertionType = (wantSystemOnly
            ? kIOPMAssertionTypePreventUserIdleSystemSleep
            : kIOPMAssertionTypePreventUserIdleDisplaySleep) as CFString
        let reason: CFString = if requestedSystemOnly {
            "Raymarch: macos:caffeinate_lock" as CFString
        } else if wantSystemOnly {
            "Raymarch: macos:caffeinate (lid closed)" as CFString
        } else {
            "Raymarch: macos:caffeinate" as CFString
        }
        var id: IOPMAssertionID = 0
        let result = IOPMAssertionCreateWithName(assertionType,
                                                 IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                                 reason, &id)
        guard result == kIOReturnSuccess else {
            NSLog("raymarch: caffeinate failed: \(result)")
            return false
        }
        let oldAssertion = assertion
        assertion = id
        isSystemOnly = wantSystemOnly
        if oldAssertion != 0 {
            IOPMAssertionRelease(oldAssertion)
        }
        ensureStatusItem()
        return true
    }

    /// Turns caffeinate off and restores `disablesleep 0` if we enabled it.
    /// Pass `synchronous: true` from `applicationWillTerminate` so cleanup runs before exit.
    /// Pass `allowPrompt: false` for background/locked stops so no admin dialog appears behind the lock screen.
    static func off(synchronous: Bool = false, allowPrompt: Bool = true) {
        guard isOn || sleepDisabledByUs else { return }
        timer?.invalidate()
        timer = nil
        stopSafetyMonitors()
        expiresAt = nil
        isSystemOnly = false
        requestedSystemOnly = false
        isLidClosed = false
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

    private static func startSafetyMonitors() {
        if guardTimer == nil {
            let t = Timer(timeInterval: 30.0, repeats: true) { _ in
                MainActor.assumeIsolated { Caffeinate.runSafetyChecks() }
            }
            t.tolerance = 5.0
            RunLoop.main.add(t, forMode: .common)
            guardTimer = t
        }
        if thermalObserver == nil {
            thermalObserver = NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification,
                object: nil,
                queue: .main
            ) { _ in
                MainActor.assumeIsolated { Caffeinate.checkThermalGuard() }
            }
        }
        startLidStateObserver()
    }

    private static func stopSafetyMonitors() {
        guardTimer?.invalidate()
        guardTimer = nil
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
            self.thermalObserver = nil
        }
        stopLidStateObserver()
    }

    private static func startLidStateObserver() {
        guard lidNotifyPort == nil else { return }
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(service) }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .commonModes)
        var notifier: io_object_t = IO_OBJECT_NULL
        let callback: IOServiceInterestCallback = { _, _, _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { Caffeinate.handleLidStateChange() }
            }
        }
        let kr = IOServiceAddInterestNotification(port, service, kIOGeneralInterest, callback, nil, &notifier)
        if kr == KERN_SUCCESS {
            lidNotifyPort = port
            lidInterestNotifier = notifier
        } else {
            IONotificationPortDestroy(port)
        }
    }

    private static func stopLidStateObserver() {
        if lidInterestNotifier != IO_OBJECT_NULL {
            IOObjectRelease(lidInterestNotifier)
            lidInterestNotifier = IO_OBJECT_NULL
        }
        if let port = lidNotifyPort {
            IONotificationPortDestroy(port)
            lidNotifyPort = nil
        }
    }

    private static func readLidClosedState() -> Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != IO_OBJECT_NULL else { return false }
        defer { IOObjectRelease(service) }
        guard let prop = IORegistryEntryCreateCFProperty(
            service,
            "AppleClamshellState" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return false
        }
        return (prop as? Bool) ?? false
    }

    private static func handleLidStateChange() {
        guard isOn else { return }
        let closed = readLidClosedState()
        guard closed != isLidClosed else { return }
        isLidClosed = closed
        NSLog("raymarch: caffeinate lid state changed (closed=\(closed))")
        reconcileAssertion()
        updateStatusItem()
        onChange?()
        checkThermalGuard()
    }

    private static func runSafetyChecks() {
        guard isOn else { return }
        handleLidStateChange()
        guard isOn else { return }
        checkThermalGuard()
        guard isOn else { return }
        checkBatteryFloor()
    }

    private static func checkThermalGuard() {
        guard isOn else { return }
        let state = ProcessInfo.processInfo.thermalState
        if CaffeinateThermalGuard.shouldStop(thermalState: state, lidClosed: isLidClosed) {
            NSLog("raymarch: caffeinate stopped automatically due to thermal state \(state.rawValue) (lidClosed=\(isLidClosed))")
            off(allowPrompt: false)
        }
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
