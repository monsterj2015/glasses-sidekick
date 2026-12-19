import Foundation

/// "Sidekick, save that" on the phone. What was heard goes with the command as text; once the PC
/// has saved it, the next save starts after it (Dec 19 phone test: a second save a minute later
/// sent the same words again, and the PC listed a promise twice). A save the PC did not get
/// marks nothing, so "say save that again once your PC is back" still has the words.
@MainActor
enum SaveThat {
  static let nothingNew = "Nothing new since you last saved."

  /// What one save sends: the text (nil when nothing new was heard), its word count for the
  /// log, and the listener's time it reaches up to.
  struct Taken: Equatable {
    var text: String?
    var words: Int
    var mark: Double
  }

  /// The reply when this command is "save that" and everything heard was saved already; nil
  /// when the command should go to the PC as usual.
  static func nothingNewReply(_ transcript: String, listener: Listener) -> LocalReply? {
    guard ListeningRules.isSaveThat(transcript), listener.nothingNewSinceSave() else { return nil }
    return LocalReply(speech: nothingNew, display: nothingNew)
  }

  /// The words to send with "save that", or nil for any other command.
  static func take(_ transcript: String, listener: Listener) -> Taken? {
    guard ListeningRules.isSaveThat(transcript) else { return nil }
    return listener.saveText()
  }

  /// The command has ended: only a save the PC answered counts as saved.
  static func finished(_ taken: Taken?, state: HistoryItem.State?, listener: Listener) {
    guard let taken, state == .done else { return }
    listener.markSaved(upTo: taken.mark)
  }
}
