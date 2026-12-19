import AVFoundation
import Foundation

/// The Dec 25 hardware test, one step at a time, from one button on the Status tab. Each
/// step is said aloud and logged to the PC with source "glasses_check", where
/// `sidekick logs --check` prints the last run as a table.
///
/// Nothing here identifies anyone: the photo is checked for size only and is not kept or sent.
enum CheckResult: String, Equatable {
  case waiting, running, pass, fail, skipped

  var word: String {
    switch self {
    case .waiting: return "Waiting"
    case .running: return "Running"
    case .pass: return "Passed"
    case .fail: return "Failed"
    case .skipped: return "Skipped"
    }
  }
}

struct CheckStep: Identifiable, Equatable {
  /// The log event: registration, permissions, photo, stream, capture_button, touchpad,
  /// motion, mic_route, speaker.
  var id: String
  var title: String
  /// What the wearer is asked to do, said before the step.
  var ask: String
  var result: CheckResult = .waiting
  var detail = ""
  var seconds: Double = 0

  static let all: [CheckStep] = [
    CheckStep(id: "registration", title: "Registration", ask: "Checking that the glasses are registered."),
    CheckStep(id: "permissions", title: "Camera permission", ask: "Checking camera permission."),
    CheckStep(id: "photo", title: "Photo", ask: "Taking a photo."),
    CheckStep(id: "stream", title: "Ten second stream", ask: "Streaming video for ten seconds."),
    CheckStep(id: "capture_button", title: "Capture button", ask: "Press the capture button once."),
    CheckStep(id: "touchpad", title: "Touchpad", ask: "Double tap the touchpad."),
    CheckStep(id: "motion", title: "Head motion", ask: "Nod your head a few times."),
    CheckStep(id: "mic_route", title: "Glasses microphone", ask: "Checking the glasses microphone."),
    CheckStep(id: "speaker", title: "Glasses speaker", ask: "If you hear this on the glasses, press the capture button."),
    CheckStep(id: "hey_meta", title: "Hey Meta", ask: "Say: Hey Meta, start Sidekick."),
  ]

  /// One mock button: what it says, and the mock input it makes.
  struct MockInput: Hashable {
    var label: String
    var input: String
  }

  /// On mock glasses, the inputs a step waits for, as buttons on its card.
  static func mockInputs(for id: String) -> [MockInput] {
    switch id {
    case "capture_button", "speaker": return [MockInput(label: "Press capture", input: "capture_short")]
    case "touchpad":
      return [MockInput(label: "Double tap", input: "touch_double"), MockInput(label: "Swipe", input: "swipe_up")]
    case "motion": return [MockInput(label: "Nod", input: "nod")]
    case "hey_meta": return [MockInput(label: "Hey Meta", input: "hey_meta")]
    default: return []
    }
  }
}

/// The outcome of a run in words. Pure, so it is unit tested.
enum CheckSummary {
  static func line(_ steps: [CheckStep]) -> String {
    let passed = steps.filter { $0.result == .pass }.count
    let failed = steps.filter { $0.result == .fail }.count
    let skipped = steps.filter { $0.result == .skipped }.count
    var parts = ["\(passed) passed"]
    if failed > 0 { parts.append("\(failed) failed") }
    if skipped > 0 { parts.append("\(skipped) skipped") }
    return parts.joined(separator: ", ")
  }

  /// Said at the end: the count, and the first failure if there was one.
  static func spoken(_ steps: [CheckStep]) -> String {
    let base = "Glasses check done. " + line(steps) + "."
    guard let first = steps.first(where: { $0.result == .fail }) else { return base }
    return base + " \(first.title) failed: \(first.detail)"
  }

  /// Steps whose failure is about the setup, not the app: the phone is not using the glasses'
  /// microphone or speaker, which mock glasses never offer. Logged as warnings, so App health
  /// counts the app's own errors only.
  static let setupSteps: Set<String> = ["mic_route", "speaker"]

  /// The log level of a step's line: "info" unless it failed; "warning" for a setup step, and
  /// on mock glasses for the motion step too (mock glasses move only while the Nod button is
  /// tapped in time, which is the tester's doing, not the app's).
  static func level(of step: CheckStep, mock: Bool = false) -> String {
    guard step.result == .fail else { return "info" }
    if mock, step.id == "motion" { return "warning" }
    return setupSteps.contains(step.id) ? "warning" : "error"
  }

  /// The log level of the summary line: "error" only when a step that is not about the setup failed.
  static func level(_ steps: [CheckStep], mock: Bool = false) -> String {
    let levels = steps.map { level(of: $0, mock: mock) }
    if levels.contains("error") { return "error" }
    return levels.contains("warning") ? "warning" : "info"
  }

  /// "4.2" seconds, as the log line carries it.
  static func seconds(_ value: Double) -> String { String(format: "%.1f", value) }

  /// Frames per second over a stretch, one decimal.
  static func fps(frames: Int, seconds: Double) -> String {
    guard seconds > 0 else { return "0" }
    return String(format: "%.1f", Double(frames) / seconds)
  }
}

/// A switch a step needs, and the question asked before turning it on for the check.
struct SwitchOffer: Equatable {
  /// "inputs" or "head".
  var key: String
  var name: String
  var question: String { "Turn on \(name) for this test?" }

  static let inputs = SwitchOffer(key: "inputs", name: "glasses buttons")
  static let head = SwitchOffer(key: "head", name: "head gestures")
}

@MainActor
final class GlassesCheck: ObservableObject {
  @Published private(set) var steps = CheckStep.all
  @Published private(set) var running = false
  @Published private(set) var summary = ""
  /// Facts about the glasses, shown under the steps and sent with the "facts" line.
  @Published private(set) var facts: [(String, String)] = []
  /// A switch the next step needs, waiting for Turn on or Skip.
  @Published private(set) var offer: SwitchOffer?

  /// How long an offer waits before the step is skipped, so a check left alone still ends.
  /// UI tests wait longer: on a slow runner XCTest took 24 s to come back from one tap, and the
  /// check skipped its next question before the test could answer it (run 50248447495).
  nonisolated static func offerWait(uiTesting: Bool) -> TimeInterval { uiTesting ? 120 : 20 }
  /// How long a step waits for a press, a tap or a swipe. For a wearer, 15 s is plenty. The UI
  /// tests press the mock buttons through XCTest, which on a slow runner spends a second or
  /// two on each look at the screen and 5 s on a drag: the touchpad step's 15 s ran out with
  /// the tap on its way in runs 50302559171 and 50312494129, and passed once with 14.1 s.
  nonisolated static func inputWait(uiTesting: Bool) -> TimeInterval { uiTesting ? 45 : 15 }
  /// The waits for this app: see `offerWait` and `inputWait`.
  let offerSeconds: TimeInterval
  let inputSeconds: TimeInterval

  private let answer = Pending<Bool>()
  /// Switches turned on for this run, turned off again at the end.
  private var turnedOn: Set<String> = []
  /// Switches the wearer said no to: not asked again in this run.
  private var declined: Set<String> = []

  private weak var model: AppModel?
  private var task: Task<Void, Never>?
  private var run = ""
  /// The run is on mock glasses: some failures are the mock's, not the app's.
  private var onMock = false

  init(model: AppModel) {
    self.model = model
    offerSeconds = GlassesCheck.offerWait(uiTesting: model.checkIsUITest)
    inputSeconds = GlassesCheck.inputWait(uiTesting: model.checkIsUITest)
  }

  func start() {
    guard !running, let model else { return }
    running = true
    steps = CheckStep.all
    summary = ""
    facts = []
    run = String(UUID().uuidString.prefix(8)).lowercased()
    onMock = model.selectedSource == .mockGlasses
    Log.info("glasses_check", "start", "", ["run": run, "mock": "\(onMock)"])
    task = Task { [weak self] in
      await self?.runAll(model)
    }
  }

  func stop() {
    task?.cancel()
  }

  /// Turn on (true) or Skip (false) for the switch on offer.
  func answerOffer(_ yes: Bool) {
    guard offer != nil else { return }
    answer.resolve(yes)
  }

  /// Asks the question and waits for the answer. The sentence is spoken meanwhile; a tap ends
  /// it, so the step moves on at once (in the phone test of Dec 18 a tap took effect only when
  /// the sentence ended). Nil when nobody answered in `seconds`.
  static func askOffer(
    say: @escaping @MainActor () async -> Void, stopSaying: @escaping @MainActor () -> Void, answer: Pending<Bool>,
    seconds: TimeInterval, what: String
  ) async -> Bool? {
    async let said: Void = say()
    let tapped = await answer.wait(upTo: seconds, for: what)
    if tapped != nil { stopSaying() }
    await said
    return tapped
  }

  /// True when the switch is on, or was turned on for this run after asking.
  private func ensure(_ wanted: SwitchOffer, _ model: AppModel) async -> Bool {
    if isOn(wanted, model) { return true }
    guard !declined.contains(wanted.key), !Task.isCancelled else { return false }
    offer = wanted
    Log.info("glasses_check", "offer", wanted.name, ["run": run])
    let question = wanted.question + " Tap Turn on or Skip."
    let tapped = await Self.askOffer(
      say: { await model.checkSay(question) }, stopSaying: { model.checkStopSaying() }, answer: answer,
      seconds: offerSeconds, what: "glasses check offer: \(wanted.name)")
    let yes = tapped == true && !Task.isCancelled
    offer = nil
    guard yes else {
      declined.insert(wanted.key)
      return false
    }
    turnedOn.insert(wanted.key)
    set(wanted, on: true, model)
    // The switch connects the controls; wait for that before asking for a press.
    if await !model.checkWaitForControls(3) {
      Log.info("glasses_check", "controls_slow", wanted.name, ["run": run])
    }
    return true
  }

  /// The switches with every one the check turned on turned off again. Pure, so it is unit
  /// tested.
  nonisolated static func restored(_ flags: FeatureFlags, turnedOn: Set<String>) -> FeatureFlags {
    var flags = flags
    if turnedOn.contains(SwitchOffer.inputs.key) { flags.inputs = false }
    if turnedOn.contains(SwitchOffer.head.key) { flags.headGestures = false }
    return flags
  }

  private func isOn(_ wanted: SwitchOffer, _ model: AppModel) -> Bool {
    wanted.key == "inputs" ? model.flags.inputs : model.flags.headGestures
  }

  private func set(_ wanted: SwitchOffer, on: Bool, _ model: AppModel) {
    if wanted.key == "inputs" { model.flags.inputs = on } else { model.flags.headGestures = on }
  }

  /// The switches turned on for the check go back off, as they were before it.
  private func restoreSwitches(_ model: AppModel) {
    // One change for both switches, so the flags are applied and logged once.
    let restored = Self.restored(model.flags, turnedOn: turnedOn)
    if restored != model.flags { model.flags = restored }
    turnedOn = []
    declined = []
    offer = nil
  }

  private func runAll(_ model: AppModel) async {
    defer {
      running = false
      task = nil
    }
    await model.checkSay("Starting the glasses check. \(steps.count) steps.")
    for index in steps.indices {
      if Task.isCancelled { break }
      steps[index].result = .running
      // Steps that need a switch ask once the switch is settled; Hey Meta asks once it listens.
      if !Self.asksItself.contains(steps[index].id) { await model.checkSay(steps[index].ask) }
      let began = Date()
      heard = nil
      var (result, detail) = await perform(steps[index].id, model)
      if Task.isCancelled {
        // Stopped during the step: it did not fail, it was not finished.
        (result, detail) = (.skipped, "Stopped")
      }
      steps[index].result = result
      steps[index].detail = detail
      steps[index].seconds = Date().timeIntervalSince(began)
      report(steps[index])
      await model.checkSay(result == .fail ? "Failed. \(detail)" : result.word + ".")
    }
    restoreSwitches(model)
    if Task.isCancelled {
      for index in steps.indices where steps[index].result == .waiting || steps[index].result == .running {
        steps[index].result = .skipped
        steps[index].detail = "Stopped"
      }
    }
    sendFacts(model)
    summary = CheckSummary.line(steps)
    let failed = steps.contains { $0.result == .fail }
    let data = ["result": failed ? "fail" : "pass", "run": run]
    RemoteLogger.shared.log(CheckSummary.level(steps, mock: onMock), "glasses_check", "summary", summary, data)
    await model.checkSay(CheckSummary.spoken(steps))
    await RemoteLogger.shared.flush()
  }

  private static let asksItself: Set<String> = ["capture_button", "touchpad", "motion", "hey_meta"]

  /// The step running now, for its mock buttons.
  var current: CheckStep? { steps.first { $0.result == .running } }

  private func askFor(_ id: String, _ model: AppModel) async {
    guard let step = steps.first(where: { $0.id == id }) else { return }
    await model.checkSay(step.ask)
  }

  /// The input a step received, by its id: the screen says "Double tap received", the log
  /// keeps "touch_double".
  private var heard: String?

  private func report(_ step: CheckStep) {
    var data = ["result": step.result.rawValue, "run": run, "seconds": CheckSummary.seconds(step.seconds)]
    if let heard { data["input"] = heard }
    RemoteLogger.shared.log(CheckSummary.level(of: step, mock: onMock), "glasses_check", step.id, step.detail, data)
  }

  /// What DAT tells about the glasses. DAT does not give the firmware or Meta AI app version
  /// numbers, so the minimums this build needs are sent for checking by hand.
  private func sendFacts(_ model: AppModel) {
    let info = model.glasses.deviceInfo
    var list: [(String, String)] = [
      ("device", [info.name, info.model].filter { !$0.isEmpty }.joined(separator: ", ")),
      ("compatibility", info.compatibility),
      ("sdk", DATVersions.sdk),
      ("min_app", DATVersions.metaAIApp),
      ("min_firmware", DATVersions.rayBanFirmware),
      ("photo_path", model.glasses.lastPhotoPath),
    ]
    if info.firmwareUpdateRequired { list.append(("firmware", "update required")) }
    if info.glassesAppUpdateRequired { list.append(("glasses_app", "update required")) }
    if let battery = info.battery { list.append(("battery", "\(battery)%")) }
    list.append(("thermal", info.thermal))
    facts = list
    var data = Dictionary(list, uniquingKeysWith: { first, _ in first })
    data["result"] = "pass"
    data["run"] = run
    Log.info("glasses_check", "facts", "", data)
  }

  // MARK: The steps

  private func perform(_ id: String, _ model: AppModel) async -> (CheckResult, String) {
    let glasses = model.glasses
    switch id {
    case "registration":
      if model.selectedSource == .mockGlasses {
        do { try await model.mockSource.prepareIfNeeded() } catch { return (.fail, error.localizedDescription) }
      }
      let ok = await waitFor(10) { glasses.hasActiveDevice && glasses.isRegistered }
      return ok
        ? (.pass, "Registered, glasses connected")
        : (.fail, "Registration is \(glasses.registrationText), glasses \(glasses.hasActiveDevice ? "connected" : "not connected")")

    case "permissions":
      do {
        try await glasses.checkCameraPermission()
        return (.pass, "Camera allowed")
      } catch {
        return (.fail, error.localizedDescription)
      }

    case "photo":
      do {
        let data = try await glasses.capturePhoto()
        return (.pass, "\(data.count / 1024) KB, \(DisplayNames.photoPath(glasses.lastPhotoPath).lowercased())")
      } catch {
        return (.fail, error.localizedDescription)
      }

    case "stream":
      guard !model.cameraOn else { return (.skipped, "Camera on is running; stop it first") }
      do {
        try await glasses.openStream()
      } catch {
        return (.fail, error.localizedDescription)
      }
      let began = Date()
      let first = glasses.framesSeen
      try? await Task.sleep(nanoseconds: 10_000_000_000)
      let frames = glasses.framesSeen - first
      let seconds = Date().timeIntervalSince(began)
      let stopped = glasses.streamStopReason
      glasses.closeStream()
      if let stopped { return (.fail, "Stopped: \(stopped)") }
      let rate = CheckSummary.fps(frames: frames, seconds: seconds)
      return frames > 0 ? (.pass, "\(frames) frames in 10 s (\(rate) fps)") : (.fail, "No video frames in 10 s")

    case "capture_button":
      guard await ensure(.inputs, model) else { return (.skipped, "Glasses buttons left off") }
      await model.armControls()
      await askFor(id, model)
      let input = await model.checkWaitForInput(inputSeconds) { $0.hasPrefix("capture") }
      heard = input
      return input.map { (.pass, "\(DisplayNames.input($0)) received") } ?? (.fail, "No capture press in \(Int(inputSeconds)) s")

    case "touchpad":
      guard await ensure(.inputs, model) else { return (.skipped, "Glasses buttons left off") }
      await askFor(id, model)
      let input = await model.checkWaitForInput(inputSeconds) { $0 == "touch_double" || $0.hasPrefix("swipe") }
      heard = input
      return input.map { (.pass, "\(DisplayNames.input($0)) received") } ?? (.fail, "No double tap or swipe in \(Int(inputSeconds)) s")

    case "motion":
      guard await ensure(.head, model) else { return (.skipped, "Head gestures left off") }
      await model.armControls()
      await askFor(id, model)
      let said = await model.learnAxis(for: .nod)
      return said.hasPrefix("Learned") ? (.pass, said) : (.fail, said)

    case "mic_route":
      guard !model.checkIsUITest else { return (.skipped, "No microphone in the simulator") }
      let session = AVAudioSession.sharedInstance()
      return RouteCheck.microphone(
        input: RouteCheck.Port(session.currentRoute.inputs.first),
        offered: (session.availableInputs ?? []).compactMap { RouteCheck.Port($0) })

    case "speaker":
      guard !model.checkIsUITest else { return (.skipped, "No speaker in the simulator") }
      let output = RouteCheck.Port(AVAudioSession.sharedInstance().currentRoute.outputs.first)
      var pressed = false
      if model.flags.inputs {
        pressed = await model.checkWaitForInput(10) { $0.hasPrefix("capture") } != nil
      }
      return RouteCheck.speaker(output: output, pressed: pressed)

    case "hey_meta":
      // Pass: a LaunchApp invocation arrived and was answered with sendSuccess.
      // https://wearables.developer.meta.com/docs/develop/dat/voice-invocations
      let (answer, problem) = await model.checkHeyMeta(seconds: 30) { await self.askFor(id, model) }
      if let problem { return (.fail, "Voice invocations could not start: \(problem)") }
      guard let reply = answer else {
        return (.fail, "No LaunchApp in 30 s. Check Voice Invocation is in the version on your channel, or try the release variant.")
      }
      return reply == "answered"
        ? (.pass, "LaunchApp arrived and was answered")
        : (.fail, "LaunchApp arrived but the answer was \(reply)")

    default:
      return (.skipped, "Unknown step")
    }
  }

  private func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
      if condition() { return true }
      try? await Task.sleep(nanoseconds: 250_000_000)
    }
    return condition()
  }
}
