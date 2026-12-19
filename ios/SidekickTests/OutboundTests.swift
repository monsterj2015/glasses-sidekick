import XCTest

@testable import Sidekick

/// Brain 2.0, the "What left my phone" card: the ledger behind it.
final class OutboundTests: XCTestCase {
  final class Clock: @unchecked Sendable {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
  }

  private func make(_ clock: Clock, on: Bool = true, store: UserDefaults? = nil) -> (Outbound, UserDefaults) {
    let store = store ?? UserDefaults(suiteName: "outbound-\(UUID().uuidString)")!
    let made = Outbound(store: store, now: { clock.now })
    made.turn(on: on)
    return (made, store)
  }

  func testNothingIsCountedUntilTheSwitchIsOn() {
    let (ledger, _) = make(Clock(), on: false)
    ledger.note(.photo, bytes: 50_000)
    XCTAssertTrue(ledger.today().isEmpty)
    XCTAssertTrue(ledger.week().isEmpty)
  }

  func testEachSendIsCountedByKindWithItsSize() {
    let (ledger, _) = make(Clock())
    ledger.note(.words, bytes: 30)
    ledger.note(.words, bytes: 12)
    ledger.note(.photo, bytes: 56_000)
    ledger.note(.logs, times: 40)
    ledger.note(.logs, times: 0)
    XCTAssertEqual(ledger.today()["words"], Outbound.Count(times: 2, bytes: 42))
    XCTAssertEqual(ledger.today()["photo"], Outbound.Count(times: 1, bytes: 56_000))
    XCTAssertEqual(ledger.today()["logs"], Outbound.Count(times: 40, bytes: 0))
    XCTAssertNil(ledger.today()["direct"])
  }

  func testTodayStartsEmptyAndSevenDaysAreKeptAcrossLaunches() {
    let clock = Clock()
    let (first, store) = make(clock)
    for _ in 1...9 {
      first.note(.photo, bytes: 1_000)
      clock.now += 86_400
    }
    XCTAssertTrue(first.today().isEmpty, "a new day")
    XCTAssertEqual(first.week()["photo"], Outbound.Count(times: 7, bytes: 7_000), "the two oldest days are gone")
    // A new launch reads what was kept.
    let (second, _) = make(clock, store: store)
    XCTAssertEqual(second.week()["photo"]?.times, 7)
  }

  func testSwitchingItOffClearsTheCounts() {
    let clock = Clock()
    let (ledger, store) = make(clock)
    ledger.note(.direct, bytes: 80)
    ledger.turn(on: false)
    XCTAssertTrue(ledger.week().isEmpty)
    XCTAssertNil(store.data(forKey: "brain.outbound"))
    let (again, _) = make(clock, on: true, store: store)
    XCTAssertTrue(again.week().isEmpty)
  }

  func testTheCardHasARowForEveryKindAlsoWhenNothingWasSent() {
    let today: Outbound.Day = ["words": .init(times: 12, bytes: 1_400), "photo": .init(times: 3, bytes: 160_000)]
    let week: Outbound.Day = ["words": .init(times: 40, bytes: 5_200), "photo": .init(times: 9, bytes: 2_300_000), "maps": .init(times: 2, bytes: 0)]
    let lines = Outbound.lines(today: today, week: week)
    XCTAssertEqual(Set(lines.map(\.id)), Set(Outbound.Kind.allCases.map(\.rawValue)), "nothing that can leave is missing from the card")
    let words = lines.first { $0.id == "words" }
    XCTAssertEqual(words?.today, "12 (1.4 KB)")
    XCTAssertEqual(words?.week, "40 (5.2 KB)")
    XCTAssertEqual(words?.to, "your PC")
    let photo = lines.first { $0.id == "photo" }
    XCTAssertEqual(photo?.today, "3 (160 KB)")
    XCTAssertEqual(photo?.week, "9 (2.3 MB)")
    let maps = lines.first { $0.id == "maps" }
    XCTAssertEqual(maps?.today, "0")
    XCTAssertEqual(maps?.week, "2")
    XCTAssertEqual(maps?.to, "Apple Maps")
    XCTAssertEqual(lines.first { $0.id == "direct" }?.to, "Anthropic")
  }

  func testSizesInWords() {
    XCTAssertEqual(Outbound.size(0), "0 bytes")
    XCTAssertEqual(Outbound.size(999), "999 bytes")
    XCTAssertEqual(Outbound.size(1_400), "1.4 KB")
    XCTAssertEqual(Outbound.size(160_000), "160 KB")
    XCTAssertEqual(Outbound.size(2_300_000), "2.3 MB")
  }

  func testCountingFromManyThreadsLosesNothing() {
    let (ledger, _) = make(Clock())
    DispatchQueue.concurrentPerform(iterations: 200) { _ in ledger.note(.speech, bytes: 10) }
    XCTAssertEqual(ledger.today()["speech"], Outbound.Count(times: 200, bytes: 2_000))
  }
}
