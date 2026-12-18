import Foundation

/// What the glasses check (`GlassesCheck`) asks of the app: say a step, wait for an input, a
/// Hey Meta answer or the controls, press a mock button. The waits live in `CheckWaits`.
extension AppModel {
  var checkIsUITest: Bool { options.uiTesting }

  /// The glasses check's Hey Meta step: starts the voice invocation stream if pocket mode has
  /// not, asks (`ask`), and waits for a LaunchApp invocation answered with sendSuccess.
  /// "answered", "not delivered", or nil after `seconds`; `problem` says why the stream could
  /// not start. The stream stops after, unless pocket mode uses it.
  /// https://wearables.developer.meta.com/docs/develop/dat/voice-invocations
  func checkHeyMeta(seconds: Double, ask: () async -> Void) async -> (answer: String?, problem: String?) {
    // An answer that comes while the step is still being said is kept; after that, the wait
    // ends the moment it arrives.
    var early: Bool?
    let answered = Pending<Bool>()
    invocations.onAnswered = {
      early = $0
      answered.resolve($0)
    }
    defer {
      invocations.onAnswered = nil
      if !pocketOn { invocations.stop() }
    }
    invocations.startIfPossible()
    guard invocations.running else {
      return (nil, invocations.text == "off" ? "no glasses connected" : invocations.text)
    }
    await ask()
    var answer = early
    if answer == nil { answer = await answered.wait(upTo: seconds, for: "Hey Meta in the glasses check") }
    return (answer.map { $0 ? "answered" : "not delivered" }, nil)
  }

  /// The glasses check on mock glasses: a step's input, pressed from the step's card.
  func checkMockInput(_ input: String) {
    guard selectedSource == .mockGlasses else { return }
    // Logged so a test log shows whether a tap on the card's button reached the app at all.
    Log.info("glasses_check", "mock_input", input)
    _ = mockSource.simulate(input, nodAxis: nodAxis, shakeAxis: shakeAxis)
  }

  /// Says a step of the glasses check and waits until it has been said. Quiet in UI tests,
  /// where nothing listens.
  func checkSay(_ text: String) async {
    guard !text.isEmpty, !options.uiTesting else { return }
    if silent {
      buzz(1)
      return
    }
    speaker.say(text)
    guard !speaker.isQuiet else { return }
    _ = await checkWaits.speakerQuiet.wait(upTo: 20, for: "the glasses check's sentence to end")
  }

  /// Cuts the sentence being said: Turn on or Skip was tapped while the question was still
  /// being spoken. Stopping the speaker resolves `checkWaits.speakerQuiet`, so `checkSay` returns.
  func checkStopSaying() {
    speaker.stop()
  }

  /// Waits until the controls for the switches that are on are connected, up to `seconds`.
  func checkWaitForControls(_ seconds: Double) async -> Bool {
    await armControls()
    if controlsAttached { return true }
    return await checkWaits.controlsReady.wait(upTo: seconds, for: "the glasses controls to connect") ?? false
  }

  /// Waits for a glasses input that `matches`, which is then not acted on. Nil after `seconds`.
  func checkWaitForInput(_ seconds: Double, matches: @escaping (String) -> Bool) async -> String? {
    await checkWaits.waitForInput(seconds, matches: matches)
  }
}
