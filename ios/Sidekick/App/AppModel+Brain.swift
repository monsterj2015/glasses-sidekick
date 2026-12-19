import Foundation

extension AppModel {
  /// Settings > Brain 2.0 asks each time it appears: Apple Intelligence can be turned on, or
  /// the model finish downloading, while the app runs.
  func refreshOfflineBrainState() {
    offlineBrainState = offlineBrain.model.availability.words
  }

  /// The glasses went on: the morning brief, if it is due and both switches are on. Said and
  /// shown like a local reply, so it is in Recent and uses the PC's voice when it is quick.
  func glassesPutOnForBrief() async {
    guard brain.morningBrief, let client else { return }
    guard let reply = await morningBrief.deliver(fetch: { try await client.morningBrief() }) else { return }
    showLocal(
      LocalReply(speech: reply.speech, display: MorningBrief.display(reply), route: MorningBrief.route),
      for: MorningBrief.route)
  }
}
