import Testing
import Foundation
@testable import Herdie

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

    @Test func spokenAgesAreWords() {
        #expect(CompactAge.spoken(since: now - 30, now: now) == "now")
        #expect(CompactAge.spoken(since: now - 3 * 60 - 20, now: now) == "3 minutes ago")
        #expect(CompactAge.spoken(since: now - 2 * 3600 - 100, now: now) == "2 hours ago")
        #expect(CompactAge.spoken(since: now - 86400, now: now) == "1 day ago")
    }
}
