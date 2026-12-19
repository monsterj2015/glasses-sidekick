import XCTest

@testable import Sidekick

/// Every time shown is US Central, 12-hour (Dec 19 phone test).
final class ClockTests: XCTestCase {
  /// 21:13 UTC on Dec 19 is 3:13 PM in Chicago (CST, six hours behind).
  private let afternoon = Date(timeIntervalSince1970: 1_797_714_780)

  func testTimesAreCentralAndTwelveHourWhateverThePhonesZone() {
    XCTAssertEqual(ISO8601DateFormatter().string(from: afternoon), "2026-12-19T21:13:00Z")
    XCTAssertEqual(Clock.short(afternoon), "3:13 PM")
    XCTAssertEqual(Clock.dated(afternoon), "Dec 19, 3:13 PM")
  }

  func testNearLeavesOutTheDayOnlyForTodayInCentralTime() {
    XCTAssertEqual(Clock.near(afternoon, now: afternoon.addingTimeInterval(3600)), "3:13 PM")
    XCTAssertEqual(Clock.near(afternoon, now: afternoon.addingTimeInterval(86_400)), "Dec 19, 3:13 PM")
  }

  func testTheSpokenTimeHereAndTheGlanceClockAreCentralToo() {
    XCTAssertEqual(LiveRules.localTime(afternoon), "It's 3:13 PM on Saturday, December 19.")
    let parts = NowClock.parts(afternoon)
    XCTAssertEqual([parts.time, parts.ampm], ["3:13", "PM"])
    XCTAssertEqual(parts.hour, 15)
  }
}
