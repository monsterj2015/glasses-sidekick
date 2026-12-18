import Foundation

/// UI tests only. XCTest waits for the app's main run loop to go idle around every tap, and
/// in some CI runs that wait took 20 to 60 seconds while the app's own log showed it doing
/// nothing (the glasses check in run 50248447495). This writes down every stretch of 3 seconds
/// or more in which the main run loop did not go to sleep in its default mode, with the mode it
/// was in, so the next such wait in a test log has a line here that names its cause.
final class IdleProbe {
  static let shared = IdleProbe()

  private let lock = NSLock()
  private var lastDefaultIdle = Date()
  private var lastAnyIdle = Date()
  private var lastMode = ""
  private var reported: TimeInterval = 0
  private var timer: DispatchSourceTimer?

  func start() {
    guard timer == nil else { return }
    let observer = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0) {
      [weak self] _, _ in
      let mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain()).map { $0.rawValue as String } ?? "none"
      self?.wentIdle(mode: mode)
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    let source = DispatchSource.makeTimerSource(queue: DispatchQueue(label: "sidekick.idle-probe", qos: .utility))
    source.schedule(deadline: .now() + 1, repeating: 1)
    source.setEventHandler { [weak self] in self?.check() }
    source.resume()
    timer = source
  }

  private func wentIdle(mode: String) {
    lock.lock()
    defer { lock.unlock() }
    let now = Date()
    lastAnyIdle = now
    lastMode = mode
    guard mode == CFRunLoopMode.defaultMode.rawValue as String else { return }
    let busy = now.timeIntervalSince(lastDefaultIdle)
    lastDefaultIdle = now
    if reported > 0 {
      reported = 0
      Self.log("idle_again", busy, mode, 0)
    }
  }

  /// Once a second, off the main thread. A sleeping run loop is idle, however long it sleeps,
  /// so only a loop that is awake or in another mode counts: `CFRunLoopIsWaiting` tells.
  private func check() {
    let waiting = CFRunLoopIsWaiting(CFRunLoopGetMain())
    lock.lock()
    defer { lock.unlock() }
    let now = Date()
    if waiting, lastMode == CFRunLoopMode.defaultMode.rawValue as String {
      lastDefaultIdle = now
      return
    }
    let busy = now.timeIntervalSince(lastDefaultIdle)
    guard busy >= 3, busy - reported >= 5 || reported == 0 else { return }
    reported = busy
    Self.log("not_idle", busy, lastMode, now.timeIntervalSince(lastAnyIdle))
  }

  private static func log(_ event: String, _ seconds: TimeInterval, _ mode: String, _ sinceAny: TimeInterval) {
    let data = [
      "seconds": String(format: "%.1f", seconds), "mode": mode,
      "since_any_mode_idle": String(format: "%.1f", sinceAny),
    ]
    Task { @MainActor in Log.info("idle_probe", event, "", data) }
  }
}
