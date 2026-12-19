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
    nudge("morning_brief", drop: { [weak self] in self?.morningBrief.letGo() }) { [weak self] in
      guard let self else { return }
      self.morningBrief.said()
      self.showLocal(
        LocalReply(speech: reply.speech, display: MorningBrief.display(reply), route: MorningBrief.route),
        for: MorningBrief.route)
    }
  }

  // MARK: - Quiet moments and spaced review

  /// What is going on right now, for deciding whether a nudge may be said.
  var quietNow: QuietMoment.Now {
    QuietMoment.Now(
      date: Date(), lastHeard: listener.running ? listener.lastHeard : nil,
      busy: busy || talkHasMic || speaking || hearing || holding || history.contains { $0.state == .working })
  }

  /// Says something nobody asked for: at once when urgent or when quiet moments are off,
  /// otherwise at the next quiet moment.
  func nudge(_ name: String, urgent: Bool = false, drop: (() -> Void)? = nil, _ deliver: @escaping () -> Void) {
    quiet.offer(name, urgent: urgent, on: brain.quietMoments, now: quietNow, drop: drop, deliver: deliver)
  }

  /// The PC answered: is a quiz due? Asked at most every ten minutes, one quiz at a time, and
  /// not in silent mode (a quiz nobody heard must not count as asked) nor while the PC says
  /// its switch is off.
  func checkReview() async {
    guard brain.review, !silent, backendStatus?.features?.review != false, let client else { return }
    guard let quiz = await review.due(fetch: { try await client.reviewDue() }) else { return }
    nudge("review", drop: { [weak self] in self?.review.letGo() }) { [weak self] in self?.sayQuiz(quiz) }
  }

  /// The question, six seconds to think, the answer; then the PC is told it was asked. A quiz
  /// that could not be said (silent mode by now, or something else was being said) is let go
  /// and stays due.
  private func sayQuiz(_ quiz: ReviewDue.Quiz) {
    guard !silent else {
      review.letGo()
      return
    }
    let lines = SpacedReview.lines(quiz)
    let reply = LocalReply(
      speech: "\(lines.question) \(lines.answer)", display: SpacedReview.display(quiz), route: SpacedReview.route)
    let client = self.client
    let voice = speaker.voice
    // With the PC gone its voice is not waited for.
    var withPC: (@Sendable (String) async -> Data?)?
    if backendOK != false, let client {
      // Ignored error: without the PC's clip the line is said in the phone voice.
      withPC = { text in try? await client.speak(text, voice: voice) }
    }
    let fetch = withPC
    Task {
      let said = await speaker.sayWithPause(
        lines.question, pause: SpacedReview.pause, then: lines.answer, fetch: fetch)
      guard said else {
        Log.info("brain", "review_not_said", "something else was being said", ["quiz": "\(quiz.id)"])
        review.letGo()
        return
      }
      showLocal(reply, for: SpacedReview.route, say: false)
      await review.said(quiz.id) { id in
        guard let client else { throw BackendError.unreachable("The backend isn't set up yet.") }
        return try await client.reviewAsked(id)
      }
    }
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
  /// when a thing trigger is waiting (the classifier is not even loaded otherwise), and never in
  /// the way of the command.
  func lookForThings(in jpeg: Data) {
    let waiting = thingsWaited
    guard waiting else {
      thingSpotter.update(waiting: false)
      return
    }
    Task { triggerWatcher.hold(labels: await thingSpotter.things(in: jpeg, waiting: waiting)) }
  }

  /// A "when I see …" reminder is waiting.
  var thingsWaited: Bool {
    brain.triggers && triggerWatcher.list.contains { $0.kind == "object" }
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
