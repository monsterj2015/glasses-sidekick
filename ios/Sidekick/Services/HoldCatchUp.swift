import Foundation

/// After the talk button is let go, how long to wait for the recogniser's last words.
///
/// The recogniser lags behind speech by a few tenths of a second. In the phone test of Dec 18
/// a hold let go at 2.2 s had heard "What's 2" when "what's two plus two" was said: the old
/// rule returned at once when the words had stood still for 0.3 s before the release, and the
/// "plus two" came after. Now the wait starts at the release: at least `least`, until the
/// words have stood still for `quiet`, at most `most`. The three numbers are tuned from the
/// PC (hold_min_s, hold_quiet_s, hold_max_s). Pure, so it is unit tested.
struct HoldCatchUp: Equatable {
  var quiet: Double
  var least: Double
  var most: Double

  init(quiet: Double, least: Double, most: Double) {
    self.quiet = quiet
    self.least = least
    self.most = most
  }

  init(_ tune: Tuning) {
    self.init(quiet: tune.hold_quiet_s, least: tune.hold_min_s, most: tune.hold_max_s)
  }

  /// How long the words have stood, counted from the release at the earliest. This is the
  /// Dec 18 bug: words that stood still for 0.3 s before the release counted as caught up.
  static func still(heardAt: Date, released: Date, now: Date) -> Double {
    max(0, now.timeIntervalSince(max(heardAt, released)))
  }

  /// The next wait in seconds, or nil when the words are done. `elapsed` is the time since
  /// the button was let go; `still` is how long the words have stood, counted from the release
  /// at the earliest (words that stood still before the release say nothing about the lag).
  func nextWait(elapsed: Double, still: Double) -> Double? {
    if elapsed >= most { return nil }
    if elapsed >= least && still >= quiet { return nil }
    let wait = min(most - elapsed, max(least - elapsed, quiet - still))
    // Under a millisecond is done: 0.35 + 0.3 is 0.6499999999999999 in floating point, and a
    // wait of 5e-17 s cannot even be added to the clock (CI run 50377651711 hung on it).
    return wait < Self.leastWait ? nil : wait
  }

  /// The shortest wait worth taking.
  static let leastWait = 0.001

  /// Runs the rule against a timeline, for the tests and for reading: `updates` are the
  /// moments (seconds after the release) the words changed. Returns when the wait ends.
  func ends(updates: [Double]) -> Double {
    var now = 0.0
    var lastUpdate = 0.0
    while let wait = nextWait(elapsed: now, still: now - lastUpdate) {
      // The next update inside the wait cuts it short; otherwise the wait runs out.
      if let next = updates.first(where: { $0 > now && $0 < now + wait }) {
        now = next
        lastUpdate = next
      } else {
        now += wait
      }
    }
    return now
  }
}
