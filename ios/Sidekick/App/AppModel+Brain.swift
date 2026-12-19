import UIKit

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

  // MARK: - "Next time" triggers

  /// At launch, which may be iOS waking the app because a circle was crossed: hear its events.
  func startTriggers() {
    triggerWatcher.onFire = { [weak self] trigger in self?.triggerFired(trigger) }
    guard brain.triggers else { return }
    Task { await triggerWatcher.start() }
  }

  /// The switch in Settings > Brain 2.0. On: ask iOS for "Always" location, then watch. Off:
  /// every circle is removed.
  func triggersSwitched() {
    if brain.triggers {
      (triggerWatcher.finder as? MapPlaceFinder)?.fix.askForAlways()
      Task {
        await TriggerNotice.allowed()
        await triggerWatcher.start()
        await refreshTriggers()
      }
    } else {
      Task { await triggerWatcher.stop() }
    }
  }

  /// The PC answered: its list of triggers, and what fired while it was away.
  func refreshTriggers() async {
    guard brain.triggers, let client else { return }
    await triggerWatcher.refresh(fetch: { try await client.triggers() }, sent: { try await client.triggerFired($0) })
  }

  /// A photo was taken for a command anyway: does it show a thing a reminder waits for? Only
  /// when a thing trigger is waiting, and never in the way of the command.
  func lookForThings(in jpeg: Data) {
    guard brain.triggers, triggerWatcher.list.contains(where: { $0.kind == "object" }) else { return }
    Task { triggerWatcher.hold(labels: await PhotoLabels.labels(in: jpeg)) }
  }

  /// A command's answer is being said: a thing its photo showed is brought up after it.
  func thingsAfterReply() {
    guard brain.triggers else { return }
    speaker.afterSpeech { [weak self] in Task { await self?.triggerWatcher.releaseHeld() } }
  }

  /// Said aloud and put in Recent; as a notification too when the app is not on screen. A
  /// trigger is said at once: "you're at Costco" is no use later.
  private func triggerFired(_ trigger: TriggerList.Trigger) {
    showLocal(LocalReply(speech: trigger.say, display: trigger.say, route: TriggerWatcher.route), for: TriggerWatcher.route)
    if UIApplication.shared.applicationState != .active { Task { await TriggerNotice.post(trigger) } }
    // The PC is told now if it answers; otherwise at the next refresh.
    Task { await refreshTriggers() }
  }
}

extension AppModel {
  /// "Always", "While Using", "Off": what iOS allows, for Settings > Brain 2.0.
  var triggerLocationWords: String {
    guard let finder = triggerWatcher.finder as? MapPlaceFinder else { return "unknown" }
    return OneFix.words(finder.fix.status)
  }
}
