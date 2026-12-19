import Foundation

/// Brain 2.0, feature 4: a nudge that is not urgent waits until the wearer is not in the
/// middle of a conversation. Urgent ones ("you're at Costco") never come through here held.
///
/// "In a conversation" is speech activity on the phone: the listener's last heard words (it
/// hears on the device and keeps no audio). When the microphone is off nothing is known, and
/// a nudge is said at once, as before this feature. Nothing here runs a clock of its own: the
/// app's existing two-second upkeep calls `tick`.
@MainActor
final class QuietMoment {
  struct Rule: Equatable {
    /// No words heard for this long is a quiet moment.
    var quietFor: TimeInterval = 20
    /// A nudge is not held longer than this, whatever is going on; the log says when it ran out.
    var maxHold: TimeInterval = 20 * 60
    /// After something was handed over to be said, nothing else is for this long: its clip
    /// may still be on its way from the PC, and until it plays nothing looks busy.
    var settle: TimeInterval = 5
    /// A nudge held this long is stale (the app was asleep: a morning brief in the afternoon)
    /// and is dropped, not said.
    var dropAfter: TimeInterval = 2 * 60 * 60
  }

  /// What the glasses' motion sensor says, once DAT Motion works: a nudge then also waits for
  /// walking or standing still. Nothing sets it yet, so it is always `unknown`.
  enum Motion: Equatable {
    case unknown, walking, idle, busy
  }

  /// The moment a decision is made in.
  struct Now: Equatable {
    var date: Date
    /// When words were last heard; nil when the microphone is off (nothing is known).
    var lastHeard: Date?
    /// Sidekick is speaking, hearing a command or working on one.
    var busy: Bool
    var motion: Motion = .unknown
  }

  var rule = Rule()
  private var waiting: [(name: String, since: Date, deliver: () -> Void, drop: (() -> Void)?)] = []
  private var saidAt: Date?

  var count: Int { waiting.count }

  /// Pure: is this a moment to speak up in?
  nonisolated static func quiet(_ now: Now, rule: Rule) -> Bool {
    guard !now.busy, now.motion != .busy else { return false }
    guard let heard = now.lastHeard else { return true }
    return now.date.timeIntervalSince(heard) >= rule.quietFor
  }

  /// Says it now when it is urgent, the feature is off, or the moment is quiet and nothing is
  /// already waiting; otherwise keeps it for `tick`. The log has the nudge's kind, never words.
  /// `drop` is called instead of `deliver` if the nudge is given up unsaid.
  func offer(
    _ name: String, urgent: Bool = false, on: Bool, now: Now, drop: (() -> Void)? = nil,
    deliver: @escaping () -> Void
  ) {
    if urgent || !on || (waiting.isEmpty && !settling(now.date) && Self.quiet(now, rule: rule)) {
      saidAt = now.date
      deliver()
      return
    }
    waiting.append((name, now.date, deliver, drop))
    Log.info("brain", "nudge_waiting", name)
  }

  private func settling(_ date: Date) -> Bool {
    guard let saidAt else { return false }
    return date.timeIntervalSince(saidAt) < rule.settle
  }

  /// One nudge at most: the next one waits for the moment after this one has been said.
  func tick(_ now: Now) {
    guard let first = waiting.first, !settling(now.date) else { return }
    let held = now.date.timeIntervalSince(first.since)
    if held >= rule.dropAfter {
      waiting.removeFirst()
      Log.info("brain", "nudge_dropped", first.name, ["held_s": String(format: "%.0f", held)])
      first.drop?()
      return
    }
    let quiet = Self.quiet(now, rule: rule)
    // Never over Sidekick's own voice or a command, even at the time limit.
    guard quiet || (held >= rule.maxHold && !now.busy) else { return }
    waiting.removeFirst()
    if !quiet { Log.info("brain", "nudge_time_limit", first.name, ["held_s": String(format: "%.0f", held)]) }
    Log.info("brain", "nudge_said", first.name, ["held_s": String(format: "%.0f", held)])
    saidAt = now.date
    first.deliver()
  }

  /// The switch went off: the first one waiting is said now. Any others are given up (two at
  /// once would cut each other off); each comes round again from where it came.
  func flush(now: Date = Date()) {
    let all = waiting
    waiting = []
    guard let first = all.first else { return }
    saidAt = now
    first.deliver()
    for nudge in all.dropFirst() {
      Log.info("brain", "nudge_dropped", nudge.name)
      nudge.drop?()
    }
  }
}
