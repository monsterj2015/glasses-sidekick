import Combine
import Foundation

/// GET /v1/triggers, as the PC sends it: the "next time" reminders the phone watches for
/// (places and things), each with the words to say when it fires.
struct TriggerList: Codable, Equatable {
  struct Trigger: Codable, Equatable, Identifiable {
    var id: Int
    /// "place" or "object". A person trigger never leaves the PC: it waits for "I'm with Jake".
    var kind: String
    /// What it waits for, as it was said: "Costco", "pharmacy".
    var value: String
    var text: String
    var say: String
  }
  var triggers: [Trigger]
}

/// A point on the map. It lives on this phone only: it is never logged and never sent.
struct PlaceSpot: Equatable {
  var lat: Double
  var lon: Double
}

/// Where the phone is, and the places with a name near it. On the phone this is MapKit
/// (`MapPlaceFinder`); the tests use a list.
protocol PlaceFinder {
  func here() async -> PlaceSpot?
  func find(_ name: String, near: PlaceSpot) async -> [PlaceSpot]
}

/// Circles that iOS watches while the app sleeps. On the phone this is `CLMonitor`
/// (`GeofenceWatch`); the tests use a dictionary.
@MainActor
protocol RegionWatch: AnyObject {
  /// Called with a circle's name and whether the phone is now inside it.
  var onEvent: ((String, Bool) async -> Void)? { get set }
  func start() async
  func identifiers() async -> [String]
  func add(_ identifier: String, at spot: PlaceSpot, radius: Double) async
  func remove(_ identifier: String) async
  /// The switch went off: stop hearing events and give up what was held for them.
  func stop() async
}

/// Where the watcher keeps its list between launches. On the phone that is the keychain (this
/// device only, readable after the first unlock so a circle crossed in a pocket still has its
/// words): the list holds reminder words and place names. The tests keep it in memory.
struct TriggerKeep {
  var load: () -> Data?
  var save: (Data) -> Void

  static let onThisPhone = TriggerKeep(
    load: { DeviceSecrets.get("brain.triggers") }, save: { DeviceSecrets.set($0, for: "brain.triggers") })

  static func inMemory() -> TriggerKeep {
    final class Box { var data: Data? }
    let box = Box()
    return TriggerKeep(load: { box.data }, save: { box.data = $0 })
  }
}

/// Brain 2.0, feature 2: watches for the places and things of "next time" reminders.
///
/// The PC parses the words and keeps the reminder; this type finds the place near the phone,
/// asks iOS to watch a circle around it, and when one fires says the reminder and tells the PC
/// "trigger 12 fired". That is all the PC ever hears: no place, no coordinates, no photo labels.
@MainActor
final class TriggerWatcher: ObservableObject {
  nonisolated static let route = "Next time"
  /// iOS watches at most 20 circles for an app; one is the "moved away" circle.
  nonisolated static let maxRegions = 20
  nonisolated static let radius = 150.0
  /// Leaving this circle around the last search means the nearby places are stale.
  nonisolated static let areaRadius = 8_000.0
  nonisolated static let areaID = "area"
  /// A circle set while already standing in it reports "inside" at once. That is this visit,
  /// not the next one, so an "inside" this soon after the circle was set is not said.
  nonisolated static let settle: TimeInterval = 120

  /// What is kept between launches.
  private struct Kept: Codable {
    var list: [TriggerList.Trigger] = []
    var unsent: [Int] = []
    /// When each trigger's circles were set (seconds since 1970), for `settle`.
    var added: [String: Double] = [:]
  }

  let finder: PlaceFinder
  private let regions: RegionWatch
  private let keep: TriggerKeep
  private let now: () -> Date
  /// Says the reminder (AppModel: aloud, in Recent, and as a notification in the background).
  var onFire: ((TriggerList.Trigger) -> Void)?

  /// What is waited for. Kept, so a circle that fires with the PC off still has its words.
  @Published private(set) var list: [TriggerList.Trigger] = []
  /// Fired, and the PC has not been told yet (it was off).
  private(set) var unsent: [Int] = []
  private var added: [Int: Date] = [:]
  /// Place triggers already looked up around here, found or not, so a name Apple Maps does
  /// not know is asked once per area and not at every refresh.
  private var searched: Set<Int> = []
  /// The phone left the searched area and the new search has not succeeded yet.
  private var stale = false
  private var toldOff = false
  private var toldNoFix = false
  private var stopped = false
  private var refreshing = false
  private var wantsAnother = false
  /// Things seen in a command's photo, held until its answer has been said.
  private var held: [String] = []

  init(finder: PlaceFinder, regions: RegionWatch, keep: TriggerKeep = .onThisPhone, now: @escaping () -> Date = Date.init) {
    self.finder = finder
    self.regions = regions
    self.keep = keep
    self.now = now
    // A copy that can't be read is the same as none: the next refresh fetches it again.
    if let kept = keep.load().flatMap({ try? JSONDecoder().decode(Kept.self, from: $0) }) {
      list = kept.list
      unsent = kept.unsent
      for (id, seconds) in kept.added {
        if let id = Int(id) { added[id] = Date(timeIntervalSince1970: seconds) }
      }
    }
    regions.onEvent = { [weak self] identifier, inside in await self?.event(identifier, inside: inside) }
  }

  private func save() {
    var times: [String: Double] = [:]
    for (id, date) in added { times["\(id)"] = date.timeIntervalSince1970 }
    do { keep.save(try JSONEncoder().encode(Kept(list: list, unsent: unsent, added: times))) } catch {
      Log.warn("brain", "triggers_not_kept", error.localizedDescription)
    }
  }

  /// At launch, also a launch by iOS because a circle fired: start hearing its events.
  func start() async {
    stopped = false
    await regions.start()
  }

  /// The switch went off: nothing is watched and nothing is waited for. What fired and is
  /// not yet told is kept for when the switch comes back.
  func stop() async {
    stopped = true
    for identifier in await regions.identifiers() { await regions.remove(identifier) }
    await regions.stop()
    list = []
    added = [:]
    searched = []
    held = []
    save()
  }

  /// The PC answered: tell it what fired while it was away, take its list, set the circles.
  /// `fetch` and `sent` are the two calls to the PC; a PC that can't be reached keeps the
  /// phone's copy as it is. One at a time: a call that arrives during another makes that one
  /// go round once more, so an older answer never overwrites a newer state.
  func refresh(fetch: @escaping () async throws -> TriggerList, sent: @escaping (Int) async throws -> Void) async {
    if refreshing {
      wantsAnother = true
      return
    }
    refreshing = true
    stopped = false
    defer { refreshing = false }
    repeat {
      wantsAnother = false
      await once(fetch, sent)
    } while wantsAnother && !stopped
  }

  private func once(_ fetch: () async throws -> TriggerList, _ sent: (Int) async throws -> Void) async {
    await tell(sent)
    do {
      let fresh = try await fetch().triggers
      guard !stopped else { return }
      // What fired here and is not yet told is not watched for again.
      list = fresh.filter { !unsent.contains($0.id) }
      save()
    } catch BackendError.rejected(404, _) {
      if !toldOff { Log.info("brain", "triggers_off", "SIDEKICK_TRIGGERS is off on the PC") }
      toldOff = true
      guard !stopped else { return }
      list = []
      save()
    } catch {
      Log.warn("brain", "triggers_not_fetched", error.localizedDescription)
    }
    guard !stopped else { return }
    await sync(research: stale)
  }

  private func tell(_ sent: (Int) async throws -> Void) async {
    for id in unsent {
      do {
        try await sent(id)
        unsent.removeAll { $0 == id }
      } catch BackendError.rejected(404, _) {
        // Forgotten or ticked on the PC meanwhile: nothing left to tell.
        unsent.removeAll { $0 == id }
      } catch {
        Log.warn("brain", "trigger_not_told", error.localizedDescription, ["trigger": "\(id)"])
        break
      }
    }
    save()
  }

  /// Sets a circle for every place trigger that has none and was not looked up here yet.
  /// `research`: the phone has left the area, so "the nearest Costco" is a different one and
  /// every place is looked up again. The old circles go only once the phone knows where it
  /// is: with no fix they stay, and the search is tried again at the next refresh.
  private func sync(research: Bool) async {
    let places = list.filter { $0.kind == "place" }
    var have = Set(await regions.identifiers())
    for identifier in have {
      let wanted = Self.triggerID(identifier).map { id in places.contains { $0.id == id } } ?? (identifier == Self.areaID)
      if !wanted || places.isEmpty {
        await regions.remove(identifier)
        have.remove(identifier)
      }
    }
    searched.formIntersection(places.map(\.id))
    guard !places.isEmpty else { return }
    let watched = Set(have.compactMap(Self.triggerID))
    let missing = research ? places : places.filter { !watched.contains($0.id) && !searched.contains($0.id) }
    guard !missing.isEmpty else { return }
    guard let here = await finder.here() else {
      if !toldNoFix {
        Log.warn("brain", "triggers_no_fix", "no location: \(missing.count) place triggers wait for the next try")
      }
      toldNoFix = true
      return
    }
    toldNoFix = false
    guard !stopped else { return }
    if research {
      for identifier in have { await regions.remove(identifier) }
      have = []
    }
    var found: [(Int, [PlaceSpot])] = []
    for trigger in missing {
      found.append((trigger.id, await finder.find(trigger.value, near: here)))
      searched.insert(trigger.id)
    }
    guard !stopped else { return }
    let room = Self.maxRegions - 1 - have.filter { $0 != Self.areaID }.count
    let circles = Self.allot(found, room: room)
    for (identifier, spot) in circles {
      await regions.add(identifier, at: spot, radius: Self.radius)
      if let id = Self.triggerID(identifier) { added[id] = now() }
    }
    if !have.contains(Self.areaID) { await regions.add(Self.areaID, at: here, radius: Self.areaRadius) }
    stale = false
    save()
    // Counts only: which places, and where, stays here.
    Log.info("brain", "triggers_watching", "\(circles.count) circles for \(missing.count) place triggers")
  }

  /// "t12.0": trigger 12's first place. Pure.
  nonisolated static func identifier(_ trigger: Int, _ index: Int) -> String { "t\(trigger).\(index)" }

  nonisolated static func triggerID(_ identifier: String) -> Int? {
    guard identifier.hasPrefix("t"), let dot = identifier.firstIndex(of: ".") else { return nil }
    return Int(identifier[identifier.index(after: identifier.startIndex)..<dot])
  }

  /// Shares the circles out: every trigger gets its nearest place before any gets a second.
  /// `found` lists each trigger's places nearest first. Pure.
  nonisolated static func allot(_ found: [(Int, [PlaceSpot])], room: Int) -> [(String, PlaceSpot)] {
    var out: [(String, PlaceSpot)] = []
    var index = 0
    while out.count < room, found.contains(where: { $0.1.count > index }) {
      for (trigger, spots) in found where spots.count > index && out.count < room {
        out.append((identifier(trigger, index), spots[index]))
      }
      index += 1
    }
    return out
  }

  /// iOS says the phone went into or out of a circle.
  func event(_ identifier: String, inside: Bool) async {
    guard !stopped else { return }
    if identifier == Self.areaID {
      // Leaving the searched area: find the places again around where the phone is now. The
      // new area circle is centred there, so this cannot go round in a loop.
      if !inside {
        stale = true
        await sync(research: true)
      }
      return
    }
    guard inside, let id = Self.triggerID(identifier), let trigger = list.first(where: { $0.id == id }) else { return }
    if let set = added[id], now().timeIntervalSince(set) < Self.settle {
      Log.info("brain", "trigger_already_there", "set while inside its circle; it waits for the next visit", ["trigger": "\(id)"])
      return
    }
    await fire(trigger)
  }

  /// Things seen in a command's photo wait here until its answer has been said, so the
  /// reminder does not talk over it.
  func hold(labels: [String]) {
    held += labels
  }

  func releaseHeld() async {
    guard !held.isEmpty else { return }
    let labels = held
    held = []
    await seen(labels: labels)
  }

  /// The phone's own classifier named these things in a photo it was taking anyway.
  func seen(labels: [String]) async {
    for trigger in list where trigger.kind == "object" && Self.matches(trigger.value, labels: labels) {
      await fire(trigger)
    }
  }

  /// "gas station" matches the label "gas_station"; "dogs" matches "dog". Whole words only,
  /// so "cat" does not match "caterpillar". Pure.
  nonisolated static func matches(_ value: String, labels: [String]) -> Bool {
    let wanted = words(value)
    guard !wanted.isEmpty else { return false }
    return labels.contains { label in
      let have = words(label)
      guard have.count >= wanted.count else { return false }
      return (0...(have.count - wanted.count)).contains { Array(have[$0..<($0 + wanted.count)]) == wanted }
    }
  }

  private nonisolated static func words(_ text: String) -> [String] {
    text.lowercased().split { !$0.isLetter && !$0.isNumber }.map { word in
      word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : String(word)
    }
  }

  /// Once: "next time" is one time. Said now from the phone's copy; the PC is told when it
  /// next answers (`refresh`).
  private func fire(_ trigger: TriggerList.Trigger) async {
    list.removeAll { $0.id == trigger.id }
    unsent.append(trigger.id)
    added[trigger.id] = nil
    save()
    // The log has which trigger and of what kind, never the place or the words.
    Log.info("brain", "trigger_fired", trigger.kind, ["trigger": "\(trigger.id)"])
    onFire?(trigger)
    for identifier in await regions.identifiers() where Self.triggerID(identifier) == trigger.id {
      await regions.remove(identifier)
    }
  }
}
