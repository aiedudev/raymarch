import Foundation
import Testing
@testable import RaymarchCore

@Suite struct CaffeinateDurationTests {
    @Test func parsesSingleCompoundAndBareDurations() {
        #expect(CaffeinateDuration.parse("30") == 1800)
        #expect(CaffeinateDuration.parse("45m") == 2700)
        #expect(CaffeinateDuration.parse("2h") == 7200)
        #expect(CaffeinateDuration.parse("1.5h") == 5400)
        #expect(CaffeinateDuration.parse("1h30m") == 5400)
        #expect(CaffeinateDuration.parse("1:30") == 5400)
        #expect(CaffeinateDuration.parse("0:45") == 2700)
        #expect(CaffeinateDuration.parse("1h 30m 15s") == 5415)
        #expect(CaffeinateDuration.parse("90s") == 90)
        #expect(CaffeinateDuration.parse("1d") == 86400)
        #expect(CaffeinateDuration.parse("2 hours 15 mins") == 8100)
    }

    @Test func parsesUntilClockTimes() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 9, hour: 14, minute: 0, second: 0))!
        #expect(CaffeinateDuration.parse("until 5pm", now: now, calendar: cal) == 3.0 * 3600)
        #expect(CaffeinateDuration.parse("5:30pm", now: now, calendar: cal) == 3.5 * 3600)
        #expect(CaffeinateDuration.parse("until 17:15", now: now, calendar: cal) == 3.25 * 3600)
        // Earlier than now wraps to tomorrow
        #expect(CaffeinateDuration.parse("until 1pm", now: now, calendar: cal) == 23.0 * 3600)
    }

    @Test func rejectsEmptyZeroNegativeAndInvalidInput() {
        #expect(CaffeinateDuration.parse("") == nil)
        #expect(CaffeinateDuration.parse("   ") == nil)
        #expect(CaffeinateDuration.parse("0") == nil)
        #expect(CaffeinateDuration.parse("0m") == nil)
        #expect(CaffeinateDuration.parse("-10m") == nil)
        #expect(CaffeinateDuration.parse("-0:30") == nil)
        #expect(CaffeinateDuration.parse("abc") == nil)
        #expect(CaffeinateDuration.parse("10x") == nil)
        #expect(CaffeinateDuration.parse("inf") == nil)
        #expect(CaffeinateDuration.parse("infinity") == nil)
        #expect(CaffeinateDuration.parse("nan") == nil)
        #expect(CaffeinateDuration.parse("0x10") == nil)
        #expect(CaffeinateDuration.parse("1e20") == nil)
        #expect(CaffeinateDuration.parse("99999999999999999") == nil)
    }

    @Test func formatsCompactCountdowns() {
        #expect(CaffeinateDuration.format(45) == "45s")
        #expect(CaffeinateDuration.format(90) == "1m 30s")
        #expect(CaffeinateDuration.format(900) == "15m")
        #expect(CaffeinateDuration.format(3600) == "1h")
        #expect(CaffeinateDuration.format(5400) == "1h 30m")
        #expect(CaffeinateDuration.format(90000) == "1d 1h")
        #expect(CaffeinateDuration.format(.infinity) == "Indefinitely")
    }

    @Test func recognisesIndefiniteKeywords() {
        #expect(CaffeinateDuration.isIndefinite("0"))
        #expect(CaffeinateDuration.isIndefinite("inf"))
        #expect(CaffeinateDuration.isIndefinite("INF"))
        #expect(CaffeinateDuration.isIndefinite("infinity"))
        #expect(CaffeinateDuration.isIndefinite("indef"))
        #expect(CaffeinateDuration.isIndefinite("indefinitely"))
        #expect(CaffeinateDuration.isIndefinite("forever"))
        #expect(CaffeinateDuration.isIndefinite("∞"))
        #expect(!CaffeinateDuration.isIndefinite("in"))
        #expect(!CaffeinateDuration.isIndefinite("30m"))
        #expect(!CaffeinateDuration.isIndefinite(""))
    }

    @Test func batteryGuardStopsOnlyWhenUnpluggedAtOrBelowFloor() {
        // Desktop Mac (no internal battery)
        #expect(CaffeinateBatteryGuard.shouldStop(status: nil) == false)
        // Plugged into AC power, even at low percentage
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: false, percent: 5)) == false)
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: false, percent: 100)) == false)
        // Unplugged above floor
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: true, percent: 16)) == false)
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: true, percent: 80)) == false)
        // Unplugged at or below default floor (15%)
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: true, percent: 15)) == true)
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: true, percent: 10)) == true)
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: true, percent: 0)) == true)
        // Disabled floor (<= 0) never triggers
        #expect(CaffeinateBatteryGuard.shouldStop(status: .init(isOnBattery: true, percent: 5), floorPercent: 0) == false)
    }

    @Test func assertionPolicyDowngradesToSystemOnlyWhenLidClosed() {
        #expect(CaffeinateAssertionPolicy.effectiveMode(requestedSystemOnly: false, lidClosed: false) == .displayAndSystem)
        #expect(CaffeinateAssertionPolicy.effectiveMode(requestedSystemOnly: false, lidClosed: true) == .systemOnly)
        #expect(CaffeinateAssertionPolicy.effectiveMode(requestedSystemOnly: true, lidClosed: false) == .systemOnly)
        #expect(CaffeinateAssertionPolicy.effectiveMode(requestedSystemOnly: true, lidClosed: true) == .systemOnly)
    }

    @Test func thermalGuardStopsOnCriticalOrLidClosedSerious() {
        // Nominal and fair never stop
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .nominal, lidClosed: false) == false)
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .nominal, lidClosed: true) == false)
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .fair, lidClosed: false) == false)
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .fair, lidClosed: true) == false)
        // Serious only stops when the lid is closed
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .serious, lidClosed: false) == false)
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .serious, lidClosed: true) == true)
        // Critical always stops
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .critical, lidClosed: false) == true)
        #expect(CaffeinateThermalGuard.shouldStop(thermalState: .critical, lidClosed: true) == true)
    }
}
