import Foundation
import MWDATCore
import MWDATInputs
import MWDATMotion

/// Listens to the glasses for silent controls: the capture button and touchpad through DAT
/// Inputs, and nods and head shakes through DAT Motion. Both are experimental capabilities, so
/// each sits behind its own feature flag and nothing here runs with the flags off.
///
/// Inputs: https://wearables.developer.meta.com/docs/develop/dat/inputs
/// Motion: https://wearables.developer.meta.com/docs/develop/dat/motion
@MainActor
final class GlassesControls: ObservableObject {
  @Published private(set) var inputsText = "off"
  @Published private(set) var motionText = "off"
  @Published private(set) var lastGesture = "none yet"

  /// Called on the main actor with the name of every input seen, such as "capture_double".
  /// The names are the backend's (sidekick/controls.py).
  var onInput: ((String) -> Void)?
  /// Called after the inputs or motion capability changes state, so a waiter can look again.
  var onStateChange: (() -> Void)?
  /// Input names to titles, for the "last gesture" line.
  var titles: [String: String] = [:]
  var detector = HeadGestureDetector()

  private var session: DeviceSession?
  private var inputs: Inputs?
  private var motion: Motion?
  private var inputTask: Task<Void, Never>?
  private var motionTask: Task<Void, Never>?
  private var shortPressTask: Task<Void, Never>?
  private var presses = PressResolver()
  private let tokens = ListenerTokenBag()
  /// Inputs' own listeners, so Inputs can be re-added without touching Motion.
  private let inputTokens = ListenerTokenBag()
  private var watchingHead = false
  private var attachedNeeds = InputNeeds.none
  private var calibration: [(x: Float, y: Float, z: Float)]?

  /// True when the attached capabilities are healthy and still match what is assigned, or
  /// when there is nothing to attach.
  func healthy(for flags: FeatureFlags, needs: InputNeeds) -> Bool {
    if flags.inputs {
      if needs != attachedNeeds { return false }
      if needs.any, inputs == nil || inputs?.state == .inactive { return false }
    }
    if flags.headGestures, motion == nil { return false }
    return true
  }

  /// Adds the capabilities the flags ask for to a session that has started.
  /// Both `addInputs` and `addMotion` return nil unless the session is in the started state.
  func attach(to session: DeviceSession, flags: FeatureFlags, needs: InputNeeds) {
    detach()
    self.session = session
    attachedNeeds = needs
    if flags.inputs { attachInputs(session, needs: needs) }
    if flags.headGestures { attachMotion(session) }
  }

  private func attachInputs(_ session: DeviceSession, needs: InputNeeds) {
    do {
      // Only the surfaces something is assigned to are asked for. An input Sidekick does not
      // ask for stays with the glasses and keeps doing what it does there.
      // https://wearables.developer.meta.com/docs/develop/dat/inputs
      let wanted: InputsConfiguration
      if needs.touchpad && needs.captureButton {
        wanted = InputsConfiguration(sources: [.captouch, .captureButton], consumeBack: false)
      } else if needs.touchpad {
        wanted = InputsConfiguration(sources: [.captouch], consumeBack: false)
      } else if needs.captureButton {
        wanted = InputsConfiguration(sources: [.captureButton], consumeBack: false)
      } else {
        inputsText = "nothing is assigned to the button or touchpad"
        return
      }
      guard let added = try session.addInputs(configuration: wanted) else {
        inputsText = "waiting for the session"
        return
      }
      inputs = added
      inputsText = String(describing: added.state)
      added.statePublisher.listen { [weak self] state in
        Task { @MainActor in
          self?.inputsText = String(describing: state)
          Log.info("controls", "inputs_state", String(describing: state))
          self?.onStateChange?()
        }
      }.store(in: inputTokens)
      added.errorPublisher.listen { [weak self] error in
        Task { @MainActor in
          // permissionDenied means Inputs is not switched on for the app in Meta's Developer
          // Center. There is no runtime permission to ask for.
          self?.inputsText = "error: \(error.description)"
          Log.error("controls", "inputs_error", error.description)
        }
      }.store(in: inputTokens)
      let events = added.events
      inputTask = Task { [weak self] in
        for await event in events { self?.handle(event) }
      }
    } catch {
      inputsText = "couldn't start: \(error.localizedDescription)"
      Log.error("controls", "inputs_add_failed", error.localizedDescription)
    }
  }

  private func attachMotion(_ session: DeviceSession) {
    do {
      // 30 Hz is Meta's suggestion for responsive head-motion input. Motion comes back stopped
      // and is only started while a nod or shake could mean something, to save the battery.
      guard let added = try session.addMotion(configuration: MotionConfiguration(samplingRate: .hz30)) else {
        motionText = "waiting for the session"
        return
      }
      motion = added
      onStateChange?()
      motionText = "ready"
      added.errorPublisher.listen { [weak self] error in
        Task { @MainActor in
          self?.motionText = "error: \(error.description)"
          Log.error("controls", "motion_error", error.description)
        }
      }.store(in: tokens)
      let samples = added.samples
      motionTask = Task { [weak self] in
        for await sample in samples {
          guard let gyro = sample.gyroscope else { continue }
          self?.handleGyro(timestampNs: sample.timestampNs, x: gyro.x, y: gyro.y, z: gyro.z)
        }
      }
      if watchingHead { added.start() }
    } catch {
      motionText = "couldn't start: \(error.localizedDescription)"
      Log.error("controls", "motion_add_failed", error.localizedDescription)
    }
  }

  func detach() {
    inputTask?.cancel()
    motionTask?.cancel()
    shortPressTask?.cancel()
    inputTask = nil
    motionTask = nil
    shortPressTask = nil
    tokens.clear()
    inputTokens.clear()
    if inputs != nil { try? session?.removeInputs() }
    if motion != nil { try? session?.removeMotion() }
    inputs = nil
    motion = nil
    session = nil
    attachedNeeds = .none
    inputsText = "off"
    motionText = "off"
  }

  /// The glasses were put back on. Known issue in DAT 1.2: "If users remove their glasses and
  /// then don them again while Wear Detection is on, inputs stop working. Re-add the capability."
  /// So Inputs alone is removed and added again on the same session, with the same surfaces.
  /// Motion is left as it is. https://wearables.developer.meta.com/docs/develop/dat/knownissues
  func glassesPutBackOn() {
    guard let session, inputs != nil else { return }
    let needs = attachedNeeds
    inputTask?.cancel()
    inputTask = nil
    shortPressTask?.cancel()
    shortPressTask = nil
    inputTokens.clear()
    try? session.removeInputs()
    inputs = nil
    Log.info("controls", "inputs_readded", "the glasses were put back on")
    attachInputs(session, needs: needs)
  }

  /// Turns head-gesture watching on or off. Samples only flow while it is on.
  func watchHead(_ on: Bool) {
    guard on != watchingHead else { return }
    watchingHead = on
    detector.reset()
    guard let motion else { return }
    if on {
      motion.start()
      motionText = "watching"
    } else {
      motion.stop()
      motionText = "ready"
    }
  }

  /// Records head movement for a few seconds and reports the axis that moved most.
  func learnAxis(seconds: Double = 4) async -> GyroAxis? {
    guard let motion else { return nil }
    calibration = []
    let wasWatching = watchingHead
    if !wasWatching { motion.start() }
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    if !wasWatching { motion.stop() }
    let readings = calibration ?? []
    calibration = nil
    return HeadGestureDetector.busiestAxis(readings)
  }

  // MARK: - Events

  private func handle(_ event: InputEvent) {
    switch event {
    case .capture(let press, _, let timestampMs):
      handlePress(press, at: timestampMs)
    case .select:
      // A double tap on the touchpad arrives as Select. A single tap and a tap-and-hold never
      // arrive: the glasses keep them, to pause and to stop the session (see GlassesCamera).
      Log.info("controls", "touch", "doubleTap")
      report("touch_double")
    case .nav(let direction, _, _):
      // A swipe. On Ray-Ban Meta a swipe also changes the glasses' own volume and Meta's docs
      // do not promise it reaches an app, so every one that does arrive is logged: real
      // glasses will show whether they can be relied on.
      let way = String(describing: direction).lowercased()
      Log.info("controls", "swipe_seen", way)
      if ["up", "down", "left", "right"].contains(way) { report("swipe_\(way)") }
    case .button, .back, .drag:
      // Ray-Ban Meta has no action button, Back is not delivered by real glasses yet, and
      // drag belongs to the Neural Band.
      break
    @unknown default:
      break
    }
  }

  private func handlePress(_ press: CapturePressType, at timestampMs: Int64) {
    let kind: PressResolver.Press
    switch press {
    case .shortPress: kind = .short
    case .doublePress: kind = .double
    case .hold: kind = .hold
    }
    // Logged as it arrives from the glasses, before anything can drop it: in CI runs
    // 49696726403 and 49737300543 a press vanished and no line said where.
    Log.info("controls", "press", String(describing: press))
    shortPressTask?.cancel()
    if let now = presses.press(kind, at: timestampMs) {
      report(now)
      return
    }
    // A short press waits a moment in case it is the first half of a double press.
    let window = presses.window
    shortPressTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(window) * 1_000_000)
      guard !Task.isCancelled, let self else { return }
      if let input = self.presses.due(at: timestampMs + window) { self.report(input) }
    }
  }

  private func handleGyro(timestampNs: Int64, x: Float, y: Float, z: Float) {
    if calibration != nil {
      calibration?.append((x, y, z))
      return
    }
    guard watchingHead, let gesture = detector.add(timestampNs: timestampNs, x: x, y: y, z: z) else { return }
    report(gesture == .nod ? "nod" : "shake")
  }

  /// Also used for inputs that come from elsewhere: a session pause, a hand sign, the glasses
  /// being put on, the iPhone's Action Button.
  func report(_ input: String) {
    show(input)
    onInput?(input)
  }

  /// Shows an input as the last one seen, without acting on it.
  func show(_ input: String) {
    lastGesture = titles[input] ?? input
  }
}
