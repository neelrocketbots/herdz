import Testing
import Foundation
@testable import Herdle

struct CompactAgeTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func underAMinuteIsNow() {
        #expect(CompactAge.text(since: now, now: now) == "now")
        #expect(CompactAge.text(since: now - 59, now: now) == "now")
        #expect(CompactAge.text(since: now + 5, now: now) == "now")   // clock skew with the Mac
    }

    @Test func minutesHoursDays() {
        #expect(CompactAge.text(since: now - 60, now: now) == "1m")
        #expect(CompactAge.text(since: now - 20 * 60 - 59, now: now) == "20m")
        #expect(CompactAge.text(since: now - 2 * 3600, now: now) == "2h")
        #expect(CompactAge.text(since: now - 23 * 3600 - 3599, now: now) == "23h")
        #expect(CompactAge.text(since: now - 3 * 86400, now: now) == "3d")
    }
}
