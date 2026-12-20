import Foundation

/// What the phone does with a command while the PC can't be reached. The PC's routing rules say
/// which, per mode (`offline` in each rule of GET /v1/router).
enum OfflineKind: String, Codable, Equatable {
  /// It saves something (a receipt, where the keys are, a reminder): held on the phone and sent
  /// when the PC is back.
  case keep
  /// It needs an answer now (a question, a game): not sent by itself once it is a minute old.
  /// An answer to an old question, or a game started on an old photo, helps nobody. Two
  /// "let's play trivia" commands were sent four minutes late in the phone test of Dec 17.
  case expire
}

/// What waits on the phone while the PC can't be reached, in the groups the PC-offline card
/// names.
struct HeldCommands: Equatable {
  /// Notes and other saving commands: sent by themselves when the PC is back.
  var kept = 0
  /// Questions in their first minute, still being tried.
  var trying = 0
  /// Questions that waited a minute: each has a Send button in Recent.
  var unsent = 0
}

/// What a command the PC didn't get means for the screen and the log. A PC that can't be
/// reached is the offline state and a warning: nothing in the app went wrong, and App health
/// counts errors. A PC that answered with an error is an error.
struct HoldOutcome: Equatable {
  /// The log level of the `command/queued` line.
  var level: String
  /// What the error card shows, or nil when there is no error to show.
  var error: String?
}

/// The commands the PC hasn't answered yet: the ones waiting to be sent when it is back, the
/// ones that went stale, and the ones on their way right now. `AppModel` asks it what to do and
/// shows the result; the rules live here so they can be unit tested.
final class Outbox {
  /// A command that needs a live answer is not sent by itself once it is this old, in seconds.
  static let liveSeconds: TimeInterval = 60
  /// A command nobody sent is taken off the phone, with its photo, after a day.
  static let dropSeconds: TimeInterval = 24 * 60 * 60

  /// How a command that wasn't sent is shown in Recent.
  struct Row: Equatable {
    /// True once it will not be sent by itself: Recent shows "Not sent" and a Send button.
    var unsent: Bool
    var speech: String
    var display: String
  }

  private let queue: OfflineQueue
  private let now: () -> Date
  private var sending: Set<String> = []

  init(queue: OfflineQueue = OfflineQueue(), now: @escaping () -> Date = { Date() }) {
    self.queue = queue
    self.now = now
  }

  // MARK: One send at a time

  /// True if this command may be sent now; false while an earlier send of it is still under
  /// way. A command sent with the phone locked sits in the queue until its reply is in, and the
  /// queue must not send it a second time meanwhile: the reply would be spoken twice (CI run
  /// 49826401261 counted two finished commands for one press).
  func begin(_ id: String) -> Bool { sending.insert(id).inserted }

  func end(_ id: String) { sending.remove(id) }

  func isSending(_ id: String) -> Bool { sending.contains(id) }

  // MARK: On disk

  func add(_ command: PendingCommand, jpeg: Data?) throws { try queue.add(command, jpeg: jpeg) }

  func remove(_ id: String) { queue.remove(id) }

  func photo(for id: String) -> Data? { queue.photo(for: id) }

  /// Everything not sent yet, oldest first.
  var all: [PendingCommand] { queue.pending() }

  func command(_ id: String) -> PendingCommand? { all.first { $0.id == id } }

  func contains(_ id: String) -> Bool { command(id) != nil }

  /// Sent by themselves when the PC is back, oldest first.
  var waiting: [PendingCommand] { all.filter { !isStale($0) } }

  /// Too old to be sent by themselves. Each one waits for a tap on Send.
  var stale: [PendingCommand] { all.filter { isStale($0) } }

  /// Everything here, counted in the groups the PC-offline card names.
  var held: HeldCommands {
    var held = HeldCommands()
    for command in all {
      if isStale(command) {
        held.unsent += 1
      } else if command.offline == .expire {
        held.trying += 1
      } else {
        held.kept += 1
      }
    }
    return held
  }

  /// See `HoldOutcome`. `unreachable` is true when the PC could not be reached at all
  /// (connection refused, or Tailscale's 502 for a PC on which Sidekick isn't running).
  static func outcome(why: String, unreachable: Bool) -> HoldOutcome {
    unreachable ? HoldOutcome(level: "warning", error: nil) : HoldOutcome(level: "error", error: why)
  }

  // MARK: Rules

  /// How long ago the command was given, if its time can be read.
  func age(_ command: PendingCommand) -> TimeInterval? {
    ISO8601DateFormatter().date(from: command.time).map { now().timeIntervalSince($0) }
  }

  /// A command that needs a live answer and is more than a minute old. A command without a
  /// kind was queued by an older build, which kept everything, so it is kept too.
  func isStale(_ command: PendingCommand) -> Bool {
    guard command.offline == .expire else { return false }
    // A time that can't be read counts as old: a tap on Send is better than a late answer.
    guard let age = age(command) else { return true }
    return age > Self.liveSeconds
  }

  /// Takes commands nobody sent for a day off the phone, photo included. Returns their ids.
  func dropOld() -> [String] {
    let old = stale.filter { (age($0) ?? 0) > Self.dropSeconds }
    for command in old { queue.remove(command.id) }
    return old.map(\.id)
  }

  /// How a command that is still here is shown in Recent. `why` is what went wrong.
  func row(for command: PendingCommand, why: String) -> Row {
    if isStale(command) {
      return Row(
        unsent: true, speech: "Not sent: \(why)",
        display: "Tap Send to send it now.")
    }
    // The card above Recent says why the PC can't be reached; the row says what becomes of
    // this command (Round B: three cards once said the same thing).
    if command.offline == .expire {
      return Row(
        unsent: false, speech: "PC not reachable. Trying for a minute.",
        display: "Tried for a minute, then it waits for a tap on Send.")
    }
    return Row(
      unsent: false, speech: "Saved on this phone. It is sent when your PC is back.",
      display: "Sent by itself when the PC is back.")
  }

  /// What the phone says when a command couldn't be sent.
  static func spoken(_ kind: OfflineKind) -> String {
    switch kind {
    case .keep: return "Got it. I'll send it once your PC's back."
    case .expire: return "I can't reach your PC right now."
    }
  }
}

/// Inputs from the glasses that arrived before the controls were downloaded from the PC. The
/// first one starts a download; all of them are acted on once it is in, in order. Before this
/// such a press was dropped without a word.
struct EarlyInputs<Extra> {
  private(set) var waiting: [(input: String, extra: Extra)] = []

  /// Holds the input. True if a download should be started (nothing was waiting yet).
  mutating func hold(_ input: String, _ extra: Extra) -> Bool {
    waiting.append((input, extra))
    return waiting.count == 1
  }

  /// Everything that was held, oldest first. Nothing is held afterwards.
  mutating func release() -> [(input: String, extra: Extra)] {
    defer { waiting = [] }
    return waiting
  }
}
