import XCTest

@testable import Sidekick

/// The glasses warnings (battery, heat, power limit): what is said, and how often. Pure logic.
final class GlassesWarningsTests: XCTestCase {
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

  func testAFullOrUnknownBatterySaysNothing() {
    var gate = WarningGate()
    XCTAssertNil(gate.consider(.battery(percent: 80, charging: false), at: at(0)))
    XCTAssertNil(gate.consider(.battery(percent: 16, charging: false), at: at(1)))
    XCTAssertNil(gate.consider(.battery(percent: nil, charging: false), at: at(2)))
  }

  func testBatteryAtFifteenPercentIsSaidWithTheNumber() {
    var gate = WarningGate()
    let warning = gate.consider(.battery(percent: 15, charging: false), at: at(0))
    XCTAssertEqual(warning?.kind, .batteryLow)
    XCTAssertEqual(warning?.text, "Your glasses battery is at 15 percent.")
    XCTAssertEqual(warning?.at, at(0))
  }

  func testEachKindIsSaidAtMostOnceEveryTenMinutes() {
    var gate = WarningGate()
    XCTAssertNotNil(gate.consider(.battery(percent: 12, charging: false), at: at(0)))
    XCTAssertNil(gate.consider(.battery(percent: 11, charging: false), at: at(60)))
    XCTAssertNil(gate.consider(.battery(percent: 10, charging: false), at: at(599)))
    let again = gate.consider(.battery(percent: 9, charging: false), at: at(600))
    XCTAssertEqual(again?.text, "Your glasses battery is at 9 percent.")
  }

  func testFivePercentIsItsOwnLevelSoItIsSaidSoonAfterFifteen() {
    var gate = WarningGate()
    XCTAssertEqual(gate.consider(.battery(percent: 14, charging: false), at: at(0))?.kind, .batteryLow)
    let critical = gate.consider(.battery(percent: 5, charging: false), at: at(120))
    XCTAssertEqual(critical?.kind, .batteryCritical)
    XCTAssertTrue(critical?.text.hasPrefix("Your glasses battery is down to 5 percent.") ?? false)
    XCTAssertNil(gate.consider(.battery(percent: 4, charging: false), at: at(180)))
  }

  func testNothingIsSaidWhileCharging() {
    var gate = WarningGate()
    XCTAssertNil(gate.consider(.battery(percent: 3, charging: true), at: at(0)))
    // Unplugged, it is said straight away: charging did not use up the ten minutes.
    XCTAssertEqual(gate.consider(.battery(percent: 3, charging: false), at: at(1))?.kind, .batteryCritical)
  }

  func testHeatSteps() {
    var gate = WarningGate()
    XCTAssertNil(gate.consider(.thermal(.normal), at: at(0)))
    XCTAssertEqual(gate.consider(.thermal(.severe), at: at(1))?.kind, .hot)
    let tooHot = gate.consider(.thermal(.critical), at: at(2))
    XCTAssertEqual(tooHot?.kind, .tooHot)
    XCTAssertEqual(tooHot?.text, "Your glasses are too hot. The camera's off till they cool down.")
  }

  func testACameraStoppedForHeatAfterTheCriticalLevelIsNotSaidTwice() {
    var gate = WarningGate()
    XCTAssertNotNil(gate.consider(.thermal(.critical), at: at(0)))
    XCTAssertNil(gate.consider(.cameraStoppedTooHot, at: at(5)), "Same kind, within ten minutes")
  }

  func testPowerLimitAndCameraBatteryHaveTheirOwnWords() {
    var gate = WarningGate()
    let power = gate.consider(.cameraStoppedPowerLimit, at: at(0))
    XCTAssertEqual(power?.kind, .powerLimit)
    XCTAssertTrue(power?.text.contains("power limit") ?? false)
    let battery = gate.consider(.cameraStoppedBatteryLow, at: at(1))
    XCTAssertEqual(battery?.kind, .cameraBattery)
    XCTAssertTrue(battery?.text.contains("battery") ?? false)
  }

  func testEveryWarningSaysGlassesAndIsShort() {
    let events: [GlassesEvent] = [
      .battery(percent: 10, charging: false), .battery(percent: 2, charging: false), .thermal(.severe),
      .thermal(.critical), .cameraStoppedTooHot, .cameraStoppedBatteryLow, .cameraStoppedPowerLimit,
    ]
    for event in events {
      guard let said = WarningGate.words(for: event) else { return XCTFail("\(event) should be said") }
      XCTAssertTrue(said.1.contains("glasses"), said.1)
      XCTAssertLessThan(said.1.count, 110, said.1)
    }
  }

  // MARK: - The mock's lossy link (UI tests)

  func testMockLinkParsing() {
    XCTAssertEqual(MockLink.parse("drop=0.3,jitter=200"), MockLink(dropProbability: 0.3, jitterMs: 200))
    XCTAssertEqual(MockLink.parse(" jitter = 50 "), MockLink(dropProbability: 0, jitterMs: 50))
    XCTAssertNil(MockLink.parse(nil))
    XCTAssertNil(MockLink.parse(""))
    XCTAssertNil(MockLink.parse("drop=2"), "A probability above 1 is refused")
    XCTAssertNil(MockLink.parse("jitter=-1"))
    XCTAssertNil(MockLink.parse("nonsense"))
  }
}
