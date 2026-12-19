import XCTest

@testable import Sidekick

/// Brain 2.0, "next time" triggers on the phone: which circles are set, what fires, and what
/// the PC is told. The map and iOS's circles are stand-ins here; nothing asks for a location.
@MainActor
final class TriggerTests: XCTestCase {
  /// A map with a few named places.
  final class Places: PlaceFinder {
    var at: PlaceSpot?
    var named: [String: [PlaceSpot]]
    /// Every name looked up, in order: a search goes to Apple Maps, so each one counts.
    var asked: [String] = []
    init(at: PlaceSpot? = PlaceSpot(lat: 10, lon: 20), named: [String: [PlaceSpot]] = [:]) {
      self.at = at
      self.named = named
    }
    func here() async -> PlaceSpot? { at }
    func find(_ name: String, near: PlaceSpot) async -> [PlaceSpot] {
      asked.append(name)
      return named[name] ?? []
    }
  }

  /// iOS's circles as a dictionary.
  final class Circles: RegionWatch {
    var onEvent: ((String, Bool) async -> Void)?
    var set: [String: PlaceSpot] = [:]
    var radius: [String: Double] = [:]
    var started = 0
    func start() async { started += 1 }
    func identifiers() async -> [String] { Array(set.keys) }
    func add(_ identifier: String, at spot: PlaceSpot, radius: Double) async {
      set[identifier] = spot
      self.radius[identifier] = radius
    }
    func remove(_ identifier: String) async { set[identifier] = nil }
    var stopped = 0
    func stop() async { stopped += 1 }
  }

  final class Clock {
    var now = Date(timeIntervalSince1970: 1_800_000_000)
  }


  private let costco = TriggerList.Trigger(id: 12, kind: "place", value: "Costco", text: "Buy batteries", say: "You're at Costco: Buy batteries.")
  private let bike = TriggerList.Trigger(id: 13, kind: "object", value: "bicycle", text: "Pump the tires", say: "There's a bicycle: Pump the tires.")
  private let spot = PlaceSpot(lat: 10.01, lon: 20.01)

  private func make(
    _ places: PlaceFinder, _ circles: Circles, _ keep: TriggerKeep = .inMemory(), _ clock: Clock = Clock()
  ) -> TriggerWatcher {
    TriggerWatcher(finder: places, regions: circles, keep: keep, now: { clock.now })
  }

  // MARK: - Pure rules

  func testTheBrainSwitchForTriggersIsOffAndIsSaved() {
    let store = UserDefaults(suiteName: "triggers-\(UUID().uuidString)")!
    XCTAssertFalse(BrainFlags.load(from: store).triggers)
    var flags = BrainFlags()
    flags.triggers = true
    flags.save(to: store)
    XCTAssertTrue(BrainFlags.load(from: store).triggers)
    XCTAssertTrue(BrainFlags.load(from: store, launch: "triggers").triggers)
    XCTAssertFalse(BrainFlags.load(from: store, launch: "morningBrief").triggers)
  }

  func testACirclesNameCarriesItsTrigger() {
    XCTAssertEqual(TriggerWatcher.identifier(12, 0), "t12.0")
    XCTAssertEqual(TriggerWatcher.triggerID("t12.0"), 12)
    XCTAssertEqual(TriggerWatcher.triggerID("t7.2"), 7)
    XCTAssertNil(TriggerWatcher.triggerID(TriggerWatcher.areaID))
    XCTAssertNil(TriggerWatcher.triggerID("pocket"))
  }

  func testEveryTriggerGetsItsNearestPlaceBeforeAnyGetsASecond() {
    let a = [PlaceSpot(lat: 1, lon: 1), PlaceSpot(lat: 2, lon: 2), PlaceSpot(lat: 3, lon: 3)]
    let b = [PlaceSpot(lat: 4, lon: 4)]
    XCTAssertEqual(TriggerWatcher.allot([(1, a), (2, b)], room: 3).map { $0.0 }, ["t1.0", "t2.0", "t1.1"])
    XCTAssertEqual(TriggerWatcher.allot([(1, a), (2, b)], room: 1).map { $0.0 }, ["t1.0"])
    XCTAssertEqual(TriggerWatcher.allot([(1, a), (2, b)], room: 10).count, 4)
    XCTAssertTrue(TriggerWatcher.allot([(1, []), (2, [])], room: 5).isEmpty)
    XCTAssertTrue(TriggerWatcher.allot([(1, a)], room: 0).isEmpty)
  }

  func testAThingMatchesAWholeLabelWord() {
    XCTAssertTrue(TriggerWatcher.matches("bicycle", labels: ["outdoor", "bicycle"]))
    XCTAssertTrue(TriggerWatcher.matches("Gas station", labels: ["gas_station"]))
    XCTAssertTrue(TriggerWatcher.matches("dogs", labels: ["dog"]))
    XCTAssertTrue(TriggerWatcher.matches("dog", labels: ["hunting_dog"]))
    XCTAssertFalse(TriggerWatcher.matches("cat", labels: ["caterpillar"]))
    XCTAssertFalse(TriggerWatcher.matches("gas station", labels: ["gas", "train_station"]))
    XCTAssertFalse(TriggerWatcher.matches("", labels: ["dog"]))
    XCTAssertFalse(TriggerWatcher.matches("bicycle", labels: []))
  }

  /// The speaker kept one waiter, so a held reminder would have replaced the reply's timing
  /// mark (found while wiring `thingsAfterReply`).
  func testEveryoneWaitingForTheEndOfSpeechIsCalledInOrder() {
    var waiters = Waiters()
    var called: [Int] = []
    waiters.add { called.append(1) }
    waiters.add { called.append(2) }
    for each in waiters.take() { each() }
    XCTAssertEqual(called, [1, 2])
    XCTAssertTrue(waiters.take().isEmpty, "once only")
    waiters.add { called.append(3) }
    waiters.drop()
    XCTAssertTrue(waiters.take().isEmpty, "cut off: nobody is called")
  }

  // MARK: - Places

  func testAPlaceTriggerGetsACircleAndTheAreaCircle() async {
    let circles = Circles()
    let watcher = make(Places(named: ["Costco": [spot]]), circles)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco, self.bike]) }, sent: { _ in })
    XCTAssertEqual(circles.set["t12.0"], spot)
    XCTAssertEqual(circles.radius["t12.0"], TriggerWatcher.radius)
    XCTAssertEqual(circles.set[TriggerWatcher.areaID], PlaceSpot(lat: 10, lon: 20), "around where the search was made")
    XCTAssertEqual(circles.set.count, 2, "a thing has no circle")
    // The same list again: nothing is set twice (the search count has its own test).
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco, self.bike]) }, sent: { _ in })
    XCTAssertEqual(circles.set.count, 2)
  }

  func testNeverMoreCirclesThanIOSAllows() async {
    let circles = Circles()
    var named: [String: [PlaceSpot]] = [:]
    var list: [TriggerList.Trigger] = []
    for n in 1...30 {
      named["Shop \(n)"] = [PlaceSpot(lat: Double(n), lon: 0), PlaceSpot(lat: Double(n), lon: 1)]
      list.append(.init(id: n, kind: "place", value: "Shop \(n)", text: "x", say: "x"))
    }
    let all = list
    let watcher = make(Places(named: named), circles)
    await watcher.refresh(fetch: { TriggerList(triggers: all) }, sent: { _ in })
    XCTAssertEqual(circles.set.count, TriggerWatcher.maxRegions)
    XCTAssertNotNil(circles.set[TriggerWatcher.areaID])
  }

  func testArrivingSaysItOnceAndThePCIsToldOnlyWhichTrigger() async {
    let circles = Circles()
    let clock = Clock()
    let watcher = make(Places(named: ["Costco": [spot]]), circles, .inMemory(), clock)
    var said: [String] = []
    watcher.onFire = { said.append($0.say) }
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    clock.now += 3_600

    await circles.onEvent?("t12.0", true)
    XCTAssertEqual(said, ["You're at Costco: Buy batteries."])
    XCTAssertNil(circles.set["t12.0"], "its circle is gone")
    XCTAssertEqual(watcher.unsent, [12])
    XCTAssertTrue(watcher.list.isEmpty)
    await circles.onEvent?("t12.0", true)
    XCTAssertEqual(said.count, 1, "next time is one time")

    // The PC was off. When it answers, it hears the number and nothing else, and its list
    // (which still has the trigger until then) does not bring the circle back.
    var told: [Int] = []
    await watcher.refresh(fetch: { TriggerList(triggers: []) }, sent: { told.append($0) })
    XCTAssertEqual(told, [12])
    XCTAssertTrue(watcher.unsent.isEmpty)
    XCTAssertNil(circles.set["t12.0"])
  }

  func testATriggerThatFiredWhileThePCWasOffIsNotWatchedAgainBeforeItIsTold() async {
    let circles = Circles()
    let clock = Clock()
    let watcher = make(Places(named: ["Costco": [spot]]), circles, .inMemory(), clock)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    clock.now += 3_600
    await circles.onEvent?("t12.0", true)
    // The PC answers the list but the "fired" call fails: the trigger must not come back.
    await watcher.refresh(
      fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in throw BackendError.unreachable("off") })
    XCTAssertEqual(watcher.unsent, [12])
    XCTAssertTrue(watcher.list.isEmpty)
    XCTAssertNil(circles.set["t12.0"])
  }

  func testACircleSetWhileStandingInItWaitsForTheNextVisit() async {
    let circles = Circles()
    let clock = Clock()
    let watcher = make(Places(named: ["Costco": [spot]]), circles, .inMemory(), clock)
    var said = 0
    watcher.onFire = { _ in said += 1 }
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    clock.now += 5
    await circles.onEvent?("t12.0", true)
    XCTAssertEqual(said, 0, "this visit is not the next time")
    XCTAssertNotNil(circles.set["t12.0"])
    clock.now += TriggerWatcher.settle
    await circles.onEvent?("t12.0", true)
    XCTAssertEqual(said, 1)
  }

  func testLeavingTheAreaFindsThePlacesAgainAroundTheNewSpot() async {
    let circles = Circles()
    let places = Places(named: ["Costco": [spot]])
    let watcher = make(places, circles)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })

    // A new town, minutes later (Dec 18 review: an exit soon after a search was dropped).
    let far = PlaceSpot(lat: 50.02, lon: 8.02)
    places.at = PlaceSpot(lat: 50, lon: 8)
    places.named = ["Costco": [far]]
    await circles.onEvent?(TriggerWatcher.areaID, false)
    XCTAssertEqual(circles.set["t12.0"], far)
    XCTAssertEqual(circles.set[TriggerWatcher.areaID], PlaceSpot(lat: 50, lon: 8))
    XCTAssertEqual(places.asked, ["Costco", "Costco"])
    await circles.onEvent?(TriggerWatcher.areaID, true)
    XCTAssertEqual(places.asked.count, 2, "coming into the area changes nothing")
  }

  func testLeavingTheAreaWithNoFixKeepsTheCirclesAndTriesAgainAtTheNextRefresh() async {
    let circles = Circles()
    let places = Places(named: ["Costco": [spot]])
    let watcher = make(places, circles)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    places.at = nil
    await circles.onEvent?(TriggerWatcher.areaID, false)
    XCTAssertEqual(circles.set["t12.0"], spot, "nothing is thrown away before the phone knows where it is")
    XCTAssertNotNil(circles.set[TriggerWatcher.areaID])

    let far = PlaceSpot(lat: 50.02, lon: 8.02)
    places.at = PlaceSpot(lat: 50, lon: 8)
    places.named = ["Costco": [far]]
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    XCTAssertEqual(circles.set["t12.0"], far)
  }

  func testAPlaceAppleMapsDoesNotKnowIsAskedOnceNotAtEveryRefresh() async {
    let circles = Circles()
    let places = Places(named: [:])
    let watcher = make(places, circles)
    for _ in 1...5 {
      await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    }
    XCTAssertEqual(places.asked, ["Costco"], "the app refreshes every 30 seconds: one search, not one each time")
    XCTAssertNil(circles.set["t12.0"])
    // A new area is a new chance.
    places.named = ["Costco": [spot]]
    await circles.onEvent?(TriggerWatcher.areaID, false)
    XCTAssertEqual(circles.set["t12.0"], spot)
  }

  func testACircleCrossedAfterARelaunchStillHasItsWords() async {
    let circles = Circles()
    let keep = TriggerKeep.inMemory()
    let clock = Clock()
    let first = make(Places(named: ["Costco": [spot]]), circles, keep, clock)
    await first.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })

    // iOS relaunches the app in the background: a new watcher, no refresh yet, the PC off.
    clock.now += 5
    let second = make(Places(), circles, keep, clock)
    var said: [String] = []
    second.onFire = { said.append($0.say) }
    XCTAssertEqual(second.list, [costco])
    await circles.onEvent?("t12.0", true)
    XCTAssertTrue(said.isEmpty, "the two minutes of grace are kept across a relaunch")
    clock.now += TriggerWatcher.settle
    await circles.onEvent?("t12.0", true)
    XCTAssertEqual(said, ["You're at Costco: Buy batteries."])
    XCTAssertEqual(make(Places(), circles, keep, clock).unsent, [12], "and so is what the PC must still be told")
  }

  func testAnAnswerThatWasOnItsWayWhenTheSwitchWentOffSetsNothing() async {
    let circles = Circles()
    let watcher = make(Places(named: ["Costco": [spot]]), circles)
    await watcher.refresh(
      fetch: {
        await watcher.stop()
        return TriggerList(triggers: [self.costco])
      }, sent: { _ in })
    XCTAssertTrue(circles.set.isEmpty)
    XCTAssertTrue(watcher.list.isEmpty)
    XCTAssertEqual(circles.stopped, 1)
  }

  func testARefreshAskedForDuringAnotherRunsAfterItNotBesideIt() async {
    let circles = Circles()
    let watcher = make(Places(named: ["Costco": [spot]]), circles)
    var fetches = 0
    let fetch: () async throws -> TriggerList = {
      fetches += 1
      if fetches == 1 {
        // A second refresh arrives while the first is waiting for the PC.
        await watcher.refresh(fetch: { XCTFail("ran beside the first"); return TriggerList(triggers: []) }, sent: { _ in })
      }
      return TriggerList(triggers: [self.costco])
    }
    await watcher.refresh(fetch: fetch, sent: { _ in })
    XCTAssertEqual(fetches, 2, "the first goes round once more instead")
    XCTAssertEqual(circles.set["t12.0"], spot)
  }

  func testWithNoLocationNothingIsSetAndTheListIsKept() async {
    let circles = Circles()
    let places = Places(at: nil, named: ["Costco": [spot]])
    let watcher = make(places, circles)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    XCTAssertTrue(circles.set.isEmpty)
    XCTAssertEqual(watcher.list, [costco])
    XCTAssertTrue(places.asked.isEmpty)
    // Location allowed later: the next refresh sets it.
    places.at = PlaceSpot(lat: 10, lon: 20)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    XCTAssertEqual(circles.set["t12.0"], spot)
  }

  func testATriggerGoneFromThePCLosesItsCircleAndAPCThatIsOffKeepsIt() async {
    let circles = Circles()
    let watcher = make(Places(named: ["Costco": [spot]]), circles)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    await watcher.refresh(fetch: { throw BackendError.unreachable("off") }, sent: { _ in })
    XCTAssertEqual(circles.set["t12.0"], spot, "the PC being off changes nothing")
    await watcher.refresh(fetch: { TriggerList(triggers: []) }, sent: { _ in })
    XCTAssertTrue(circles.set.isEmpty, "ticked or forgotten on the PC: no circle, and no area circle")
  }

  func testThePCsSwitchBeingOffClearsEverythingAndSoDoesThePhones() async {
    let circles = Circles()
    let watcher = make(Places(named: ["Costco": [spot]]), circles)
    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    await watcher.refresh(fetch: { throw BackendError.rejected(404, "off") }, sent: { _ in })
    XCTAssertTrue(circles.set.isEmpty)
    XCTAssertTrue(watcher.list.isEmpty)

    await watcher.refresh(fetch: { TriggerList(triggers: [self.costco]) }, sent: { _ in })
    XCTAssertFalse(circles.set.isEmpty)
    await watcher.stop()
    XCTAssertTrue(circles.set.isEmpty)
    XCTAssertTrue(watcher.list.isEmpty)
  }

  // MARK: - Things

  func testAThingInAPhotoFiresItsTriggerOnce() async {
    let circles = Circles()
    let watcher = make(Places(), circles)
    var said: [String] = []
    watcher.onFire = { said.append($0.say) }
    await watcher.refresh(fetch: { TriggerList(triggers: [self.bike, self.costco]) }, sent: { _ in })
    await watcher.seen(labels: ["tree", "sky"])
    XCTAssertTrue(said.isEmpty)
    await watcher.seen(labels: ["outdoor", "bicycle"])
    XCTAssertEqual(said, ["There's a bicycle: Pump the tires."])
    XCTAssertEqual(watcher.unsent, [13])
    await watcher.seen(labels: ["bicycle"])
    XCTAssertEqual(said.count, 1)
    // A place trigger is never fired by a photo, whatever it shows.
    await watcher.seen(labels: ["costco"])
    XCTAssertEqual(said.count, 1)
  }

  func testAThingSeenInACommandsPhotoWaitsUntilTheAnswerHasBeenSaid() async {
    let watcher = make(Places(), Circles())
    var said = 0
    watcher.onFire = { _ in said += 1 }
    await watcher.refresh(fetch: { TriggerList(triggers: [self.bike]) }, sent: { _ in })
    watcher.hold(labels: ["bicycle"])
    XCTAssertEqual(said, 0, "held, so it does not talk over the command's answer")
    await watcher.releaseHeld()
    XCTAssertEqual(said, 1)
    await watcher.releaseHeld()
    XCTAssertEqual(said, 1)
  }
}
