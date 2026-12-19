import Foundation

/// The PC can't be reached: what on the phone may answer a command, and in which order.
/// 1. A live question (weather, the time) is asked for by the phone itself.
/// 2. The phone's encrypted copy answers what it holds (keys, reminders, the shopping list).
/// 3. The offline brain (Apple's on-device model) takes a plain question.
/// 4. Direct mode asks Claude straight from the phone.
/// Anything else gets no answer here and waits in the queue for the PC, which must save it.
///
/// The parts are handed in, so the order can be tested without a network or a model.
@MainActor
struct OfflineAnswers {
  struct On: Equatable {
    var phoneCopy = false
    var offlineBrain = false
    var directMode = false
  }

  var on: On
  /// The mode a keyword rule gives the words to. Nil while the PC's rules are not known.
  var mode: ((String) -> String?)?
  /// The phone's own answer to a live question.
  var live: (LiveRules.Kind, PendingCommand) async -> LocalReply
  var copy: (String) -> LocalReply?
  var brain: (PendingCommand) async -> LocalReply?
  /// Nil when direct mode failed (the caller logs why).
  var direct: (PendingCommand, Data?) async -> LocalReply?

  /// The answer, or nil when the command has to wait for the PC. `problem` is the error the
  /// PC itself answered with, if it did answer.
  func reply(to command: PendingCommand, jpeg: Data?, problem: String?) async -> LocalReply? {
    let words = command.transcript
    let mode = self.mode?(words)
    // A live question is not worth queueing: by the time the PC is back the answer is old.
    // A command that only mentions the weather ("remind me to bring an umbrella") is not a
    // question, and waits in the queue like any other.
    if let kind = LiveRules.kind(words), LiveRules.isLiveQuestion(words, mode: mode) {
      // If the PC is there and answered with an error, the phone does not go to the weather
      // service behind its back; it says what happened.
      if let problem { return LocalReply(speech: problem, display: problem, ok: false) }
      return await live(kind, command)
    }
    if on.phoneCopy, let reply = copy(words) { return reply }
    // The offline brain, then direct mode, take questions only. Anything a keyword rule gives
    // to another mode (a receipt, a reminder) must be saved by the PC, so it waits in the queue.
    guard self.mode != nil else { return nil }
    if on.offlineBrain, OfflineBrain.takes(words, mode: mode, hasPhoto: jpeg != nil),
      let reply = await brain(command)
    {
      return reply
    }
    guard on.directMode, mode == nil || mode == "ask" else { return nil }
    return await direct(command, jpeg)
  }
}
