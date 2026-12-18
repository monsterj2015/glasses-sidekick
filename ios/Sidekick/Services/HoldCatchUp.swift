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
  /// The recogniser's final words for the hold end the wait at once. Set for a cold
  /// SpeechAnalyzer, which can finalize on request; the stillness rule still applies.
  var waitsForFinal = false

  init(quiet: Double, least: Double, most: Double, waitsForFinal: Bool = false) {
    self.quiet = quiet
    self.least = least
    self.most = most
    self.waitsForFinal = waitsForFinal
  }

  init(_ tune: Tuning) {
    self.init(quiet: tune.hold_quiet_s, least: tune.hold_min_s, most: tune.hold_max_s)
  }

  // MARK: A cold recogniser

  /// A recogniser that started under this many seconds ago is cold: its first results come
  /// late. In the phone test of Dec 18 the first hold after the app came to the front heard
  /// "What's 2" twice (released at 1.8 s and 2.2 s), and the next holds were whole.
  static let coldSeconds = 10.0
  /// While cold, a hold waits at least this long and at most this long, and the words must
  /// stand still for `coldQuiet` (a cold recogniser's partial results come over a second apart).
  static let coldLeast = 0.8
  static let coldMost = 2.5
  static let coldQuiet = 1.2
  /// The talk button's own recogniser: how long its final words are waited for after the
  /// audio ends, warm and cold.
  static let settle = 0.7
  static let coldSettle = 2.0

  static func isCold(startedAgo: Double) -> Bool { startedAgo < coldSeconds }

  /// This rule for a recogniser that started `startedAgo` seconds ago. Warm: unchanged. Cold:
  /// the quiet, least and most raised, and with a recogniser that can finalize
  /// (SpeechAnalyzer) the final words it was asked for end the wait at once.
  func cold(startedAgo: Double, canFinalize: Bool) -> HoldCatchUp {
    guard Self.isCold(startedAgo: startedAgo) else { return self }
    return HoldCatchUp(
      quiet: max(quiet, Self.coldQuiet), least: max(least, Self.coldLeast), most: max(most, Self.coldMost),
      waitsForFinal: canFinalize)
  }

  static func settleWait(startedAgo: Double) -> Double { isCold(startedAgo: startedAgo) ? coldSettle : settle }

  /// A final result's range ends at the last word, which may be up to a beat before the release.
  static let finalSlack = 1.0

  /// Whether a final result (its audio ending at `end` on the listener's clock, arriving at
  /// `at`) covers the hold: it came after the release, for audio up to about the release.
  static func finalCovers(end: Double, at: Date, releaseClock: Double, released: Date) -> Bool {
    at >= released && end >= releaseClock - finalSlack
  }

  /// How long the words have stood, counted from the release at the earliest. This is the
  /// Dec 18 bug: words that stood still for 0.3 s before the release counted as caught up.
  static func still(heardAt: Date, released: Date, now: Date) -> Double {
    max(0, now.timeIntervalSince(max(heardAt, released)))
  }

  /// The next wait in seconds, or nil when the words are done. `elapsed` is the time since
  /// the button was let go; `still` is how long the words have stood, counted from the release
  /// at the earliest (words that stood still before the release say nothing about the lag);
  /// `finalIn` says the recogniser has given its final words for the audio up to the release,
  /// which ends the wait at once when the rule `waitsForFinal` (a warm rule ignores it: a
  /// final for an earlier part of the speech says nothing about the last word).
  func nextWait(elapsed: Double, still: Double, finalIn: Bool = false) -> Double? {
    if elapsed >= most { return nil }
    if waitsForFinal && finalIn { return nil }
    if elapsed >= least && still >= quiet { return nil }
    let wait = min(most - elapsed, max(least - elapsed, quiet - still))
    // Under a millisecond is done: 0.35 + 0.3 is 0.6499999999999999 in floating point, and a
    // wait of 5e-17 s cannot even be added to the clock (CI run 50377651711 hung on it).
    return wait < Self.leastWait ? nil : wait
  }

  /// The shortest wait worth taking.
  static let leastWait = 0.001

  /// Runs the rule against a timeline, for the tests and for reading: `updates` are the
  /// moments (seconds after the release) the words changed, `finalAt` when the final words
  /// for the hold came, if they did. Returns when the wait ends.
  func ends(updates: [Double], finalAt: Double? = nil) -> Double {
    var now = 0.0
    var lastUpdate = 0.0
    while let wait = nextWait(elapsed: now, still: now - lastUpdate, finalIn: finalAt.map { now >= $0 } ?? false) {
      // The next update or the final inside the wait cuts it short; otherwise the wait runs out.
      let events = (updates + [finalAt].compactMap { $0 }).filter { $0 > now && $0 < now + wait }
      if let next = events.min() {
        if updates.contains(next) { lastUpdate = next }
        now = next
      } else {
        now += wait
      }
    }
    return now
  }
}
