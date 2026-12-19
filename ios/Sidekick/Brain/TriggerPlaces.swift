import CoreLocation
import MapKit
import UIKit
import UserNotifications
import Vision

/// The phone's side of place triggers: where it is, the named places near it, and the circles
/// iOS watches. Everything here stays on the phone. The place search goes to Apple Maps (the
/// name and the area searched), never to the PC.

/// One location fix, good to about a hundred metres, then stop. Not rounded, because it is
/// only used here, for the search and the circles; it is never written, logged or sent.
@MainActor
final class OneFix: NSObject, CLLocationManagerDelegate {
  private let manager = CLLocationManager()
  private var waiting: CheckedContinuation<PlaceSpot?, Never>?

  var status: CLAuthorizationStatus { manager.authorizationStatus }

  /// Nil when location is not allowed or no fix came. `requestLocation` always ends in one of
  /// the two delegate calls below (it gives up by itself), so nothing here waits on a clock.
  func find() async -> PlaceSpot? {
    guard status == .authorizedAlways || status == .authorizedWhenInUse else { return nil }
    // What iOS already knows is good enough when it is recent (it has just reported a circle
    // crossed, for one), and it needs no new request, which iOS may not serve in the background.
    if let last = manager.location, abs(last.timestamp.timeIntervalSinceNow) < Self.fresh {
      return PlaceSpot(lat: last.coordinate.latitude, lon: last.coordinate.longitude)
    }
    guard waiting == nil else { return nil }
    manager.delegate = self
    manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    return await withCheckedContinuation { continuation in
      waiting = continuation
      manager.requestLocation()
    }
  }

  /// Asked when place triggers are first switched on (Collan's choice, 2026-12-18): a circle
  /// can only wake the app with the phone in a pocket under "Always". iOS shows the "While
  /// Using" prompt first when nothing was chosen yet, and the "Always" one when it was.
  /// https://developer.apple.com/documentation/corelocation/cllocationmanager/requestalwaysauthorization()
  func askForAlways() {
    manager.delegate = self
    manager.requestAlwaysAuthorization()
  }

  /// How old iOS's last known location may be and still be used as "here".
  static let fresh: TimeInterval = 300

  private func finish(_ spot: PlaceSpot?) {
    waiting?.resume(returning: spot)
    waiting = nil
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
    let spot = locations.last.map { PlaceSpot(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude) }
    Task { @MainActor in self.finish(spot) }
  }

  nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
    Task { @MainActor in self.finish(nil) }
  }

  nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
    let words = Self.words(manager.authorizationStatus)
    Task { @MainActor in Log.info("brain", "triggers_location", words) }
  }

  nonisolated static func words(_ status: CLAuthorizationStatus) -> String {
    switch status {
    case .authorizedAlways: return "Always"
    case .authorizedWhenInUse: return "While Using"
    case .denied: return "Off"
    case .restricted: return "Restricted"
    case .notDetermined: return "Not asked yet"
    @unknown default: return "Unknown"
    }
  }
}

/// Named places near the phone, from Apple Maps, nearest first.
@MainActor
final class MapPlaceFinder: PlaceFinder {
  let fix = OneFix()
  /// How far "near" reaches, and how many places one trigger may take.
  static let reach = 30_000.0
  static let most = 3

  func here() async -> PlaceSpot? { await fix.find() }

  func find(_ name: String, near: PlaceSpot) async -> [PlaceSpot] {
    let centre = CLLocationCoordinate2D(latitude: near.lat, longitude: near.lon)
    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = name
    request.region = MKCoordinateRegion(center: centre, latitudinalMeters: Self.reach, longitudinalMeters: Self.reach)
    Outbound.shared.note(.maps)
    do {
      let response = try await MKLocalSearch(request: request).start()
      let from = CLLocation(latitude: near.lat, longitude: near.lon)
      let spots = response.mapItems.map { $0.placemark.coordinate }
        .map { (spot: PlaceSpot(lat: $0.latitude, lon: $0.longitude), metres: from.distance(from: CLLocation(latitude: $0.latitude, longitude: $0.longitude))) }
        .filter { $0.metres <= Self.reach }
        .sorted { $0.metres < $1.metres }
      return spots.prefix(Self.most).map { $0.spot }
    } catch {
      // Nothing by that name nearby is an error too (MKError.placemarkNotFound). The code
      // only: the error's words are Apple's and must never bring the name into the log.
      Log.info("brain", "trigger_place_not_found", "MapKit error \((error as NSError).code)")
      return []
    }
  }
}

/// The circles, kept and watched by iOS (`CLMonitor`, iOS 17). iOS relaunches the app in the
/// background when one is crossed; the app must open the monitor again and read its events at
/// every launch ("Meet Core Location Monitor", WWDC23:
/// https://developer.apple.com/videos/play/wwdc2023/10147/).
@MainActor
final class GeofenceWatch: RegionWatch {
  var onEvent: ((String, Bool) async -> Void)?
  private var monitor: CLMonitor?
  private var listening: Task<Void, Never>?
  /// Held while the feature is on. Since iOS 18, "Always" only counts while the app holds a
  /// session that says so, started in the foreground ("What's new in location authorization",
  /// WWDC24: https://developer.apple.com/videos/play/wwdc2024/10212/).
  private var session: Any?

  func start() async {
    if #available(iOS 18.0, *), session == nil {
      session = CLServiceSession(authorization: .always)
    }
    guard monitor == nil else { return }
    // Only one monitor with a given name may be open at a time, so it is opened once.
    let opened = await CLMonitor("sidekickTriggers")
    monitor = opened
    listening = Task { [weak self] in
      do {
        for try await event in await opened.events {
          let identifier = event.identifier
          // A circle crossed in a pocket wakes the app for a few seconds; this asks iOS for
          // enough time to say the reminder or to search the new area.
          let time = CommandTime.begin()
          switch event.state {
          case .satisfied: await self?.onEvent?(identifier, true)
          case .unsatisfied: await self?.onEvent?(identifier, false)
          default: break
          }
          CommandTime.end(time)
        }
      } catch {
        Log.warn("brain", "triggers_events_ended", error.localizedDescription)
      }
    }
  }

  func identifiers() async -> [String] {
    await start()
    guard let monitor else { return [] }
    return await monitor.identifiers
  }

  func add(_ identifier: String, at spot: PlaceSpot, radius: Double) async {
    await start()
    let centre = CLLocationCoordinate2D(latitude: spot.lat, longitude: spot.lon)
    await monitor?.add(CLMonitor.CircularGeographicCondition(center: centre, radius: radius), identifier: identifier)
  }

  func remove(_ identifier: String) async {
    await monitor?.remove(identifier)
  }

  func stop() async {
    listening?.cancel()
    listening = nil
    monitor = nil
    // Letting go of the session ends it.
    session = nil
  }
}

/// The things Apple's on-device classifier sees in a photo ("dog", "bicycle"). It names kinds
/// of things, never people, and runs on the copy whose faces are already blurred.
enum PhotoLabels {
  static let floor: Float = 0.3
  /// Set once the classifier has run in this launch, for the background log: Vision keeps its
  /// model loaded (about 47 MB in the simulator, MemoryProbeTests, Round B.3).
  @MainActor static private(set) var used = false

  static func labels(in jpeg: Data) async -> [String] {
    await MainActor.run { used = true }
    let found = await Task.detached(priority: .utility) { () -> Result<[String], Error> in
      // Vision's objects are let go when the pool drains here, not whenever the thread's pool
      // happens to; whether that also frees the model, MemoryProbeTests measures.
      autoreleasepool {
        let request = VNClassifyImageRequest()
        request.preferBackgroundProcessing = true
        do {
          try VNImageRequestHandler(data: jpeg, options: [:]).perform([request])
          return .success((request.results ?? []).filter { $0.confidence >= Self.floor }.map(\.identifier))
        } catch {
          return .failure(error)
        }
      }
    }.value
    switch found {
    case .success(let labels): return labels
    case .failure(let error):
      let why = error.localizedDescription
      await MainActor.run { Log.warn("brain", "photo_labels_failed", why) }
      return []
    }
  }
}

/// A fired trigger as a notification, for when the app is not on screen.
@MainActor
enum TriggerNotice {
  /// Asked when the switch is turned on, with the app on screen: iOS shows no prompt to an
  /// app in the background, so asking at the first firing would lose that one.
  @discardableResult
  static func allowed() async -> Bool {
    do {
      return try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
    } catch {
      Log.warn("brain", "trigger_notice_failed", error.localizedDescription)
      return false
    }
  }

  static func post(_ trigger: TriggerList.Trigger) async {
    let center = UNUserNotificationCenter.current()
    do {
      guard await allowed() else {
        Log.info("brain", "trigger_notice_off", "notifications are off for Sidekick")
        return
      }
      let content = UNMutableNotificationContent()
      content.title = "Sidekick"
      content.body = trigger.say
      content.sound = .default
      try await center.add(UNNotificationRequest(identifier: "trigger.\(trigger.id)", content: content, trigger: nil))
    } catch {
      Log.warn("brain", "trigger_notice_failed", error.localizedDescription)
    }
  }
}
