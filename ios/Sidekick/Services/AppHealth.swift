import Foundation
import MetricKit

/// The three numbers on the Status tab, and when the latest crash or hang was.
struct HealthCounts: Equatable {
  var crashes = 0
  var hangs = 0
  var errors = 0
  var latest: Date?

  /// "0 crashes, 0 hangs, 3 errors in the last 24 hours".
  var line: String {
    // No more error times are kept than `keepErrors`, so at that number there may be more.
    let errorText = errors >= HealthState.keepErrors ? "\(errors)+ errors" : Self.count(errors, "error", "errors")
    let crashText = Self.count(crashes, "crash", "crashes")
    let hangText = Self.count(hangs, "hang", "hangs")
    return "\(crashText), \(hangText), \(errorText) in the last 24 hours"
  }

  static func count(_ number: Int, _ one: String, _ many: String) -> String {
    "\(number) \(number == 1 ? one : many)"
  }
}

/// What App health keeps between launches: when each crash, hang and error was, and the
/// reports the PC has not taken yet. A value with no clock of its own, so it is unit tested.
struct HealthState: Codable, Equatable {
  var crashes: [Date] = []
  var hangs: [Date] = []
  var errors: [Date] = []
  /// The latest crash or hang ever counted, also after it has left the 24 hours.
  var latest: Date?
  /// Reports logged but not yet taken by the PC. The logger keeps its lines in memory only,
  /// and a crash report arrives at a launch, when the PC may well be off.
  var pending: [HealthReport] = []
  /// The names of the reports counted so far, so that none is counted twice.
  var seen: [String] = []

  static let window: TimeInterval = 24 * 60 * 60
  static let keepEvents = 200
  static let keepErrors = 500
  static let keepPending = 40
  static let keepSeen = 200

  func counts(now: Date) -> HealthCounts {
    let since = now.addingTimeInterval(-Self.window)
    return HealthCounts(
      crashes: crashes.filter { $0 > since }.count, hangs: hangs.filter { $0 > since }.count,
      errors: errors.filter { $0 > since }.count, latest: latest)
  }

  /// False for a report that was counted before.
  mutating func add(_ report: HealthReport, now: Date) -> Bool {
    let id = report.id
    guard !seen.contains(id) else { return false }
    seen = Array((seen + [id]).suffix(Self.keepSeen))
    if report.kind == .crash { crashes.append(report.when) }
    if report.kind == .hang { hangs.append(report.when) }
    if report.kind == .crash || report.kind == .hang {
      latest = max(latest ?? report.when, report.when)
    }
    pending = Array((pending + [report]).suffix(Self.keepPending))
    prune(now: now)
    return true
  }

  /// One ERROR line of the app's own log. Lines about health itself are not errors of the
  /// app, and counting them would make a failed save count itself.
  mutating func addError(source: String, now: Date) -> Bool {
    guard source != "health" else { return false }
    errors.append(now)
    prune(now: now)
    return true
  }

  /// The PC has these reports. True when that let go of any.
  mutating func sent(_ ids: Set<String>) -> Bool {
    let before = pending.count
    pending.removeAll { ids.contains($0.id) }
    return pending.count != before
  }

  /// Drops what is older than 24 hours, and keeps the lists short.
  mutating func prune(now: Date) {
    let since = now.addingTimeInterval(-Self.window)
    crashes = Array(crashes.filter { $0 > since }.suffix(Self.keepEvents))
    hangs = Array(hangs.filter { $0 > since }.suffix(Self.keepEvents))
    errors = Array(errors.filter { $0 > since }.suffix(Self.keepErrors))
  }
}

/// Where the state is kept: UserDefaults on the phone, memory in UI tests and unit tests.
struct HealthStore {
  var load: () -> Data?
  var save: (Data) -> Void

  static func defaults(_ defaults: UserDefaults = .standard, key: String = "health.state") -> HealthStore {
    HealthStore(load: { defaults.data(forKey: key) }, save: { defaults.set($0, forKey: key) })
  }

  static func memory() -> HealthStore {
    let box = HealthBox()
    return HealthStore(load: { box.data }, save: { box.data = $0 })
  }
}

private final class HealthBox {
  var data: Data?
}

/// Crash, hang and launch reports from MetricKit, and the count of the app's own errors.
///
/// Each report goes to the PC through the log upload as `health/crash`, `health/hang`,
/// `health/launch`, `health/exits` or `health/launch_times`, with no personal data (see
/// `HealthParser.build`). The Status tab shows crashes, hangs and errors in the last 24 hours.
@MainActor
final class AppHealth: ObservableObject {
  /// One for the whole app. A UI test starts with nothing kept, as its offline queue does.
  static let shared = AppHealth(
    store: LaunchOptions.fromProcess().uiTesting ? HealthStore.memory() : HealthStore.defaults())

  @Published private(set) var crashes = 0
  @Published private(set) var hangs = 0
  @Published private(set) var errors = 0
  /// When the latest crash or hang was.
  @Published private(set) var latest: Date?

  private(set) var state: HealthState
  private let store: HealthStore
  private let clock: () -> Date
  /// How a report leaves: as a line of the app's log. Tests put their own in.
  var send: @MainActor (HealthReport) -> Void = { report in
    Log.info("health", report.kind.rawValue, report.message, report.logData)
  }
  private var subscriber: HealthSubscriber?

  init(store: HealthStore, clock: @escaping () -> Date = { Date() }) {
    self.store = store
    self.clock = clock
    // A copy from an older build that no longer decodes starts the counts again; nothing else depends on it.
    state = store.load().flatMap { try? JSONDecoder().decode(HealthState.self, from: $0) } ?? HealthState()
    publish(now: clock())
  }

  /// Called once, at launch: counts the logger's errors, sends again what the PC never took,
  /// and subscribes to MetricKit.
  func start() {
    guard subscriber == nil else { return }
    let logger = RemoteLogger.shared
    logger.onError = { [weak self] entry in self?.noteError(source: entry.source) }
    logger.onSent = { [weak self] entries in self?.sent(entries) }
    // A crash report comes at the launch after the crash. If the PC was off for all of that
    // run, the report is still here, and is logged again now.
    for report in state.pending { send(report) }
    let app = Bundle.main.executableURL?.lastPathComponent ?? "Sidekick"
    let watcher = HealthSubscriber(app: app) { [weak self] reports, notes in
      Task { @MainActor [weak self] in self?.take(reports, notes: notes) }
    }
    subscriber = watcher
    // MetricKit keeps reports for the app from the first use of `shared`, and hands them to
    // a subscriber. Safe during launch. Nothing is delivered in the Simulator.
    // https://developer.apple.com/documentation/metrickit/mxmetricmanager
    MXMetricManager.shared.add(watcher)
    Log.info("health", "watching", state.counts(now: clock()).line, ["waiting": "\(state.pending.count)"])
  }

  /// Reports from MetricKit, already cut down. One that was counted before is not counted
  /// or sent again.
  func take(_ reports: [HealthReport], notes: [String] = []) {
    let now = clock()
    var fresh: [HealthReport] = []
    for report in reports {
      if state.add(report, now: now) { fresh.append(report) }
    }
    for note in notes { Log.info("health", "shape", note) }
    guard !fresh.isEmpty else { return }
    // Saved before it is logged: the log line lives in memory only.
    save()
    for report in fresh { send(report) }
    publish(now: now)
  }

  /// One ERROR line was logged. The logger calls this once per line; repeats that it
  /// collapses into one line are one error.
  func noteError(source: String) {
    let now = clock()
    guard state.addError(source: source, now: now) else { return }
    save()
    publish(now: now)
  }

  /// The PC has taken these log lines: the reports among them need not be kept any longer.
  func sent(_ entries: [LogEntry]) {
    let ids = Set(entries.filter { $0.source == "health" }.compactMap { $0.data["report"] })
    guard !ids.isEmpty, state.sent(ids) else { return }
    save()
  }

  /// The counts at a given moment. The 24 hours slide, so the Status tab asks again every minute.
  func counts(now: Date) -> HealthCounts {
    state.counts(now: now)
  }

  /// Works the published counts out again, as time passing changes them too.
  func refresh() {
    publish(now: clock())
  }

  private func publish(now: Date) {
    let counts = state.counts(now: now)
    if crashes != counts.crashes { crashes = counts.crashes }
    if hangs != counts.hangs { hangs = counts.hangs }
    if errors != counts.errors { errors = counts.errors }
    if latest != counts.latest { latest = counts.latest }
  }

  private func save() {
    do {
      store.save(try JSONEncoder().encode(state))
    } catch {
      // A `health` line, which is not counted as an error, so this cannot go round in a circle.
      Log.error("health", "save_failed", "\(error)")
    }
  }
}

/// The object MetricKit calls. MetricKit does not say on which thread, only that "it's safe
/// to process the payload on a separate thread", so this reads the payloads where it is
/// called and hands plain values on; `AppHealth` takes them on the main actor.
///
/// - Diagnostics (crash, hang, slow launch) are delivered "immediately in iOS 15 and later":
///   a hang while the app runs, a crash at the next launch. Metrics come "at most once per
///   day". https://developer.apple.com/documentation/metrickit/mxmetricmanager
/// - "Run your app on a physical device to receive metric reports and didReceive(_:)
///   callbacks": the Simulator delivers nothing, so CI never runs these two methods.
/// - `pastDiagnosticPayloads` is not read: it holds only what this run was already given.
///   https://developer.apple.com/documentation/metrickit/mxmetricmanager/pastdiagnosticpayloads
final class HealthSubscriber: NSObject, MXMetricManagerSubscriber {
  private let app: String
  private let deliver: @Sendable ([HealthReport], [String]) -> Void

  init(app: String, deliver: @escaping @Sendable ([HealthReport], [String]) -> Void) {
    self.app = app
    self.deliver = deliver
    super.init()
  }

  /// https://developer.apple.com/documentation/metrickit/mxmetricmanagersubscriber/didreceive(_:)-9yd4u
  func didReceive(_ payloads: [MXDiagnosticPayload]) {
    let now = Date()
    var reports: [HealthReport] = []
    var notes: [String] = []
    for (index, payload) in payloads.enumerated() {
      // https://developer.apple.com/documentation/metrickit/mxdiagnosticpayload/jsonrepresentation()
      let json = payload.jsonRepresentation()
      var found = HealthParser.diagnostics(json, received: now, app: app)
      let had = [
        payload.crashDiagnostics?.count ?? 0, payload.hangDiagnostics?.count ?? 0,
        payload.appLaunchDiagnostics?.count ?? 0,
      ]
      let got = [HealthKind.crash, HealthKind.hang, HealthKind.launch].map { kind in
        found.filter { $0.kind == kind }.count
      }
      if had != got {
        // The JSON's names are not all documented, and a very deep stack can be more than
        // the JSON reader takes. No report is lost to that: MetricKit's own properties are
        // read instead, and one line says what the JSON looked like (names only).
        notes.append(
          "MetricKit had \(had) crashes, hangs and slow launches; its JSON gave \(got). Names: \(HealthParser.shape(json))")
        found = Self.typed(payload, received: now, app: app)
      }
      // Two payloads in one delivery can hold the same crash at the same minute (an app that
      // crashes at every launch). Numbered across the delivery, both are kept; a delivery
      // MetricKit repeats still gives the same names.
      for i in found.indices { found[i].slot += index * 1000 }
      reports += found
    }
    guard !reports.isEmpty || !notes.isEmpty else { return }
    deliver(reports, notes)
  }

  /// The daily report. https://developer.apple.com/documentation/metrickit/mxmetricmanagersubscriber/didreceive(_:)-3zq5g
  func didReceive(_ payloads: [MXMetricPayload]) {
    let now = Date()
    let reports = payloads.flatMap { HealthParser.metrics($0.jsonRepresentation(), received: now) }
    guard !reports.isEmpty else { return }
    deliver(reports, [])
  }

  /// The same reports from MetricKit's own properties, through the same `HealthParser.build`.
  /// https://developer.apple.com/documentation/metrickit/mxcrashdiagnostic
  /// https://developer.apple.com/documentation/metrickit/mxhangdiagnostic
  /// https://developer.apple.com/documentation/metrickit/mxapplaunchdiagnostic
  private static func typed(_ payload: MXDiagnosticPayload, received: Date, app: String) -> [HealthReport] {
    let when = min(payload.timeStampEnd, received)
    let from: Date? = when.timeIntervalSince(payload.timeStampBegin) > 60 ? payload.timeStampBegin : nil
    func base(_ kind: HealthKind, _ slot: Int, _ item: MXDiagnostic, _ tree: MXCallStackTree) -> HealthRaw {
      var raw = HealthRaw(kind: kind, when: when, from: from, slot: slot)
      raw.version = item.applicationVersion
      raw.build = item.metaData.applicationBuildVersion
      raw.system = item.metaData.osVersion
      raw.device = item.metaData.deviceType
      let stack = HealthParser.frames(treeJSON: tree.jsonRepresentation(), app: app)
      raw.frames = stack.top
      raw.ownFrames = stack.own
      return raw
    }
    var out: [HealthReport] = []
    for (slot, crash) in (payload.crashDiagnostics ?? []).enumerated() {
      var raw = base(.crash, slot, crash, crash.callStackTree)
      raw.exceptionType = crash.exceptionType?.intValue
      raw.exceptionCode = crash.exceptionCode?.intValue
      raw.signal = crash.signal?.intValue
      raw.reason = crash.terminationReason
      raw.exception = crash.exceptionReason?.exceptionName
      out.append(HealthParser.build(raw))
    }
    for (slot, hang) in (payload.hangDiagnostics ?? []).enumerated() {
      var raw = base(.hang, slot, hang, hang.callStackTree)
      raw.seconds = hang.hangDuration.converted(to: .seconds).value
      out.append(HealthParser.build(raw))
    }
    for (slot, launch) in (payload.appLaunchDiagnostics ?? []).enumerated() {
      var raw = base(.launch, slot, launch, launch.callStackTree)
      raw.seconds = launch.launchDuration.converted(to: .seconds).value
      out.append(HealthParser.build(raw))
    }
    return out
  }
}
