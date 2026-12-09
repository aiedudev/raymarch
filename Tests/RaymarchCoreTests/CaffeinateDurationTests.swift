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
        #expect(CaffeinateDuration.parse("1h 30m 15s") == 5415)
        #expect(CaffeinateDuration.parse("90s") == 90)
        #expect(CaffeinateDuration.parse("1d") == 86400)
        #expect(CaffeinateDuration.parse("2 hours 15 mins") == 8100)
    }

    @Test func rejectsEmptyZeroNegativeAndInvalidInput() {
        #expect(CaffeinateDuration.parse("") == nil)
        #expect(CaffeinateDuration.parse("   ") == nil)
        #expect(CaffeinateDuration.parse("0") == nil)
        #expect(CaffeinateDuration.parse("0m") == nil)
        #expect(CaffeinateDuration.parse("-10m") == nil)
        #expect(CaffeinateDuration.parse("abc") == nil)
        #expect(CaffeinateDuration.parse("10x") == nil)
    }

    @Test func formatsCompactCountdowns() {
        #expect(CaffeinateDuration.format(45) == "45s")
        #expect(CaffeinateDuration.format(900) == "15m")
        #expect(CaffeinateDuration.format(3600) == "1h")
        #expect(CaffeinateDuration.format(5400) == "1h 30m")
        #expect(CaffeinateDuration.format(90000) == "1d 1h")
    }
}
