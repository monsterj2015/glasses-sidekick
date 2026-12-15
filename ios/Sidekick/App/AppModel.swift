import Combine
import Foundation
import MWDATCore
import MWDATMockDevice
import SwiftUI

/// One command and what became of it, for the list on the main screen.
struct HistoryItem: Identifiable, Equatable {
  enum State: String { case working, queued, done, failed }

  let id: String
  var transcript: String
  var state: State
  var speech = ""
  var display = ""
  var cost: Double?
  var photo: Data?
}

/// How the app was launched. UI tests pass the backend in the environment instead of the Keychain.
struct LaunchOptions {
  var uiTesting = false
  var backendURL: String?
  var token: String?
  var source: SourceKind?
  var mockPortFile: String?
  var command: String?
  /// The app pairs and sets up the mock glasses itself, as it does on a real phone.
  var mockSelf = false
  /// Feature flags to switch on for this launch, such as "inputs,headGestures".
  var flags: String?

  static func fromProcess() -> LaunchOptions {
    let info = ProcessInfo.processInfo
    let env = info.environment
    return LaunchOptions(
      uiTesting: info.arguments.contains("--ui-testing"),
      backendURL: env["SIDEKICK_BACKEND_URL"],
      token: env["SIDEKICK_TOKEN"],
      source: env["SIDEKICK_SOURCE"].flatMap(SourceKind.init(rawValue:)),
      mockPortFile: env["MWDAT_TEST_SERVER_PORT_FILE"],
      command: env["SIDEKICK_COMMAND"],
      mockSelf: env["SIDEKICK_MOCK_SELF"] == "1",
      flags: env["SIDEKICK_FLAGS"])
  }
}

@MainActor
final class AppModel: ObservableObject {
  @Published var config: BackendConfig?
  @Published var selectedSource: SourceKind {
    didSet {
      UserDefaults.standard.set(selectedSource.rawValue, forKey: "source")
      Task { await armControls() }
    }
  }

  // MARK: Silent controls (SPEC section 3). Every part is behind a feature flag.
  @Published var flags: FeatureFlags {
    didSet {
      if !options.uiTesting { flags.save() }
      applyFlags()
    }
  }
  @Published var mapping = SilentMapping.load() {
    didSet { mapping.save() }
  }
  /// What a "take a photo and ask" gesture asks.
  @Published var snapQuestion = UserDefaults.standard.string(forKey: "snapQuestion") ?? "What am I looking at?" {
    didSet { UserDefaults.standard.set(snapQuestion, forKey: "snapQuestion") }
  }
  @Published var speechVolume = SpeechVolume.load() {
    didSet { speaker.volume = speechVolume }
  }
  @Published var nodAxis = GyroAxis(rawValue: UserDefaults.standard.string(forKey: "nodAxis") ?? "") ?? .x {
    didSet {
      UserDefaults.standard.set(nodAxis.rawValue, forKey: "nodAxis")
      controls.detector = HeadGestureDetector(nodAxis: nodAxis, shakeAxis: shakeAxis)
    }
  }
  @Published var shakeAxis = GyroAxis(rawValue: UserDefaults.standard.string(forKey: "shakeAxis") ?? "") ?? .y {
    didSet {
      UserDefaults.standard.set(shakeAxis.rawValue, forKey: "shakeAxis")
      controls.detector = HeadGestureDetector(nodAxis: nodAxis, shakeAxis: shakeAxis)
    }
  }
  /// "Pause": the microphone stays off until "resume".
  @Published private(set) var micPaused = false
  /// What the last gesture led to, shown in Settings.
  @Published private(set) var controlNote = ""
  let controls = GlassesControls()
  /// True for a short while after a reply that asked for an answer.
  private var awaitingReply = false
  private var awaitingTask: Task<Void, Never>?
  private var cancelRequested = false
  private var arming = false
  private var lastArmError = ""
  private var watchers = Set<AnyCancellable>()
  @Published private(set) var history: [HistoryItem] = []
  @Published private(set) var queued = 0
  @Published private(set) var busy = false
  @Published private(set) var backendOK: Bool?
  @Published private(set) var backendStatus: BackendStatus?
  @Published private(set) var lastError: String?
  @Published var attachPhoto = true
  /// Voices the backend can speak with. Empty when it has no voice set up.
  @Published private(set) var voices: [VoiceList.Option] = []
  /// The chosen backend voice. Empty means the backend's default.
  @Published var voiceID: String = UserDefaults.standard.string(forKey: "voice") ?? "" {
    didSet {
      UserDefaults.standard.set(voiceID, forKey: "voice")
      speaker.voice = voiceID.isEmpty ? defaultVoice : voiceID
      Task { await fetchPhrases() }
    }
  }
  private var defaultVoice = ""

  let glasses: GlassesCamera
  let mockSource: MockGlassesSource
  let phoneSource = PhoneCameraSource()
  let talk = PushToTalk()
  private let testSource = TestImageSource()
  private let glassesSource = GlassesSource()
  private let speaker = Speaker()
  private let queue: OfflineQueue
  private let options: LaunchOptions
  private var timer: Timer?
  private var draining = false
  private var talkStart: Task<Bool, Never>?

  /// Text to put in the command field at launch. Only UI tests set it.
  var prefill: String { options.command ?? "" }

  var sources: [SourceKind] { [.mockGlasses, .phoneCamera, .testImage, .glasses] }

  init(options: LaunchOptions = .fromProcess()) {
    self.options = options
    // Each UI test starts with an empty queue; normal launches keep theirs across restarts.
    queue = options.uiTesting
      ? OfflineQueue(folder: FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)"))
      : OfflineQueue()
    // Registration and setup: https://wearables.developer.meta.com/docs/develop/dat/getting-started-toolkit
    do {
      try Wearables.configure()
    } catch {
      NSLog("[Sidekick] Wearables.configure failed: \(error)")
    }
    if options.uiTesting {
      // UI tests drive a simulated device from the test process over a loopback test server.
      // https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios
      MockDeviceKit.shared.enable()
      let portFile = options.mockPortFile
      Task {
        do {
          _ = try await MockDeviceKit.shared.startTestServer(portFilePath: portFile)
        } catch {
          Log.error("mock", "test_server_failed", "\(error)")
        }
      }
    }
    glasses = GlassesCamera(wearables: Wearables.shared)
    mockSource = MockGlassesSource(camera: glasses, drivenByTest: options.uiTesting && !options.mockSelf)
    flags = FeatureFlags.load(launch: options.flags)

    let saved = UserDefaults.standard.string(forKey: "source").flatMap(SourceKind.init(rawValue:))
    selectedSource = options.source ?? saved ?? .mockGlasses
    if let url = options.backendURL, let token = options.token {
      config = BackendConfig.parse(url: url, token: token)
    } else {
      config = Keychain.loadConfig()
    }
    queued = queue.pending().count
    applyConfig()
    Log.info("app", "launch", "build \(Self.build)", ["source": selectedSource.rawValue])

    controls.onGesture = { [weak self] gesture in self?.handle(gesture) }
    glasses.onSessionStarted = { [weak self] session in
      guard let self, self.flags.inputs || self.flags.headGestures else { return }
      // Known issue in DAT 1.1: experimental capabilities do not come back by themselves after
      // a pause, so they are added again every time the session starts.
      // https://wearables.developer.meta.com/docs/develop/dat/knownissues
      self.controls.attach(to: session, flags: self.flags)
    }
    glasses.onSessionPaused = { [weak self] in
      guard let self, self.flags.inputs else { return }
      self.controls.report(.touchTap)
    }
    glasses.onSessionEnded = { [weak self] in self?.controls.detach() }
    glasses.$hasActiveDevice.removeDuplicates()
      .sink { [weak self] active in
        if active { Task { await self?.armControls() } }
      }
      .store(in: &watchers)
    applyFlags()

    timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
      Task { @MainActor in await self?.refresh() }
    }
    Task { await refresh() }
  }

  static var build: String {
    let info = Bundle.main.infoDictionary
    let version = info?["CFBundleShortVersionString"] as? String ?? "?"
    let number = info?["CFBundleVersion"] as? String ?? "?"
    return "\(version) (\(number))"
  }

  private var client: BackendClient? { config.map { BackendClient(config: $0) } }

  private func applyConfig() {
    RemoteLogger.shared.configure(client)
  }

  /// Saves the backend address and token, then checks them against the backend.
  func saveConfig(url: String, token: String) async -> String? {
    guard let parsed = BackendConfig.parse(url: url, token: token) else {
      return "Enter an address starting with https:// and the token."
    }
    do {
      backendStatus = try await BackendClient(config: parsed).status()
    } catch {
      return error.localizedDescription
    }
    Keychain.save(parsed)
    config = parsed
    backendOK = true
    applyConfig()
    Log.info("app", "backend_configured", parsed.baseURL.host ?? "")
    await drainQueue()
    return nil
  }

  /// Checks the backend, sends queued commands and pushes logs. Runs on a timer and on foreground.
  func refresh() async {
    guard let client else { return }
    do {
      backendStatus = try await client.status()
      backendOK = true
    } catch {
      backendOK = false
    }
    if backendOK == true {
      await loadVoices()
      await drainQueue()
    }
    await armControls()
    await RemoteLogger.shared.flush()
  }

  /// Asks the backend which voices it has, then keeps audio for the app's own phrases.
  private func loadVoices() async {
    guard let client, let list = try? await client.voices() else { return }
    voices = list.available ? list.voices : []
    defaultVoice = list.default ?? ""
    if !voiceID.isEmpty, !voices.contains(where: { $0.id == voiceID }) {
      voiceID = ""
    }
    speaker.voice = list.available ? (voiceID.isEmpty ? defaultVoice : voiceID) : ""
    await fetchPhrases()
  }

  private func fetchPhrases() async {
    let voice = speaker.voice
    guard let client, !voice.isEmpty else { return }
    for phrase in Speaker.stockPhrases where PhraseCache.load(phrase, voice: voice) == nil {
      guard let wav = try? await client.speak(phrase, voice: voice) else { return }
      PhraseCache.store(wav, text: phrase, voice: voice)
    }
  }

  /// Plays a short sample of the chosen voice. Returns a message if it couldn't.
  func playVoiceSample() async -> String? {
    guard let client else { return "The backend isn't set up yet." }
    do {
      let wav = try await client.speak("Hi, I'm Sidekick. This is how I sound.", voice: speaker.voice)
      speaker.play(wav, text: "")
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  var builtInVoiceName: String { Speaker.builtInVoiceName }

  private func source(for kind: SourceKind) -> CaptureSource {
    switch kind {
    case .mockGlasses: return mockSource
    case .phoneCamera: return phoneSource
    case .glasses: return glassesSource
    case .testImage: return testSource
    }
  }

  private func update(_ id: String, _ change: (inout HistoryItem) -> Void) {
    guard let index = history.firstIndex(where: { $0.id == id }) else { return }
    change(&history[index])
  }

  private func fail(_ id: String, _ message: String, event: String) {
    lastError = message
    update(id) {
      $0.state = .failed
      $0.speech = message
      $0.display = message
    }
    Log.error("command", event, message, ["id": id])
    speaker.play(nil, text: message)
  }

  /// A full command: acknowledge, take the photo, blur faces, send, speak the reply.
  /// `photo` overrides the "take a photo with each command" switch for this one command.
  func send(_ text: String, photo: Bool? = nil) async {
    let transcript = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let attachPhoto = photo ?? self.attachPhoto
    guard !busy, !(transcript.isEmpty && !attachPhoto) else { return }
    busy = true
    defer { busy = false }
    lastError = nil
    cancelRequested = false
    let command = PendingCommand(
      id: UUID().uuidString, transcript: transcript, time: BackendClient.isoNow(), hasImage: attachPhoto)
    history.insert(HistoryItem(id: command.id, transcript: transcript, state: .working), at: 0)
    speaker.say("On it")
    Log.info("command", "start", transcript, ["id": command.id, "source": selectedSource.rawValue])

    var jpeg: Data?
    if attachPhoto {
      do {
        let raw = try await source(for: selectedSource).capturePhoto()
        let checked = try FaceBlur.process(raw)
        jpeg = checked.jpeg
        update(command.id) { $0.photo = checked.jpeg }
        Log.info("command", "photo", "\(checked.jpeg.count) bytes", ["id": command.id, "faces_blurred": "\(checked.faces)"])
      } catch {
        fail(command.id, error.localizedDescription, event: "capture_failed")
        return
      }
    }
    if cancelRequested {
      // A "no / cancel" gesture arrived while the photo was being taken. Nothing is sent.
      update(command.id) {
        $0.state = .failed
        $0.speech = "Cancelled."
        $0.display = "Cancelled before it was sent."
      }
      Log.info("command", "cancelled", "", ["id": command.id])
      return
    }
    await deliver(command, jpeg: jpeg, speak: true)
  }

  private func deliver(_ command: PendingCommand, jpeg: Data?, speak: Bool) async {
    guard let client else {
      keep(command, jpeg: jpeg, why: "The backend isn't set up yet.")
      return
    }
    do {
      let reply = try await client.sendCommand(
        command, jpeg: jpeg, voice: speaker.voice.isEmpty ? nil : speaker.voice)
      queue.remove(command.id)
      queued = queue.pending().count
      backendOK = true
      if history.contains(where: { $0.id == command.id }) == false {
        history.insert(HistoryItem(id: command.id, transcript: command.transcript, state: .working, photo: jpeg), at: 0)
      }
      update(command.id) {
        $0.state = .done
        $0.speech = reply.speech
        $0.display = reply.display
        $0.cost = reply.data.cost_usd
      }
      Log.info("command", "reply", reply.speech, ["id": command.id, "mode": reply.data.mode ?? ""])
      // After a cancel the reply is still shown, but not spoken.
      let seconds = speak && !cancelRequested
        ? speaker.play(reply.audio?.wav, text: reply.speech, remember: true) : 0
      expectAnswer(reply.data.awaiting_reply == true, speechSeconds: seconds)
    } catch let error as BackendError where error.shouldRetry {
      if case .unreachable = error { backendOK = false }
      keep(command, jpeg: jpeg, why: error.localizedDescription)
    } catch {
      queue.remove(command.id)
      queued = queue.pending().count
      fail(command.id, error.localizedDescription, event: "rejected")
    }
  }

  /// Puts a command in the offline queue (or leaves it there) and says so once.
  private func keep(_ command: PendingCommand, jpeg: Data?, why: String) {
    let alreadyQueued = queue.pending().contains { $0.id == command.id }
    if !alreadyQueued {
      do {
        try queue.add(command, jpeg: jpeg)
      } catch {
        fail(command.id, "Couldn't save the command for later. \(error.localizedDescription)", event: "queue_failed")
        return
      }
      speaker.say("I can't reach the backend. I'll send it when I can.")
      Log.error("command", "queued", why, ["id": command.id])
    }
    queued = queue.pending().count
    lastError = why
    update(command.id) {
      $0.state = .queued
      $0.speech = "Waiting to send"
      $0.display = why
    }
  }

  func drainQueue() async {
    guard !draining, client != nil else { return }
    draining = true
    defer { draining = false }
    for command in queue.pending() {
      await deliver(command, jpeg: queue.photo(for: command.id), speak: true)
      // Stop at the first one that is still stuck; the rest would fail the same way.
      if queue.pending().contains(where: { $0.id == command.id }) { break }
    }
    queued = queue.pending().count
  }

  // MARK: - Push to talk

  func talkPressed() {
    guard !micPaused else {
      lastError = "Listening is paused. Use your resume gesture, or the switch in Settings."
      return
    }
    guard talkStart == nil, !talk.isListening, !busy else { return }
    speaker.stop()
    lastError = nil
    talkStart = Task {
      do {
        try await talk.start()
        return true
      } catch {
        lastError = error.localizedDescription
        Log.error("talk", "start_failed", error.localizedDescription)
        return false
      }
    }
  }

  func talkReleased() {
    guard let start = talkStart else { return }
    Task {
      // Starting the microphone takes a moment, longest on the first use. Wait for it before
      // stopping, so a quick release can never leave the microphone running.
      let started = await start.value
      let heard = await talk.stop()
      talkStart = nil
      guard started else { return }
      // Only the words are kept. Nothing heard means nothing is sent.
      guard !heard.isEmpty else {
        lastError = "I didn't catch that. Keep holding the button while you speak."
        Log.info("talk", "nothing_heard")
        return
      }
      Log.info("talk", "heard", "\(heard.count) characters")
      await send(heard)
    }
  }

  // MARK: - Silent controls

  private func applyFlags() {
    if flags.handSigns {
      glasses.handSigns = HandSignWatcher { [weak self] sign in
        Task { @MainActor in self?.controls.report(sign == .thumbsUp ? .thumbsUp : .openPalm) }
      }
    } else {
      glasses.handSigns = nil
    }
    controls.detector = HeadGestureDetector(nodAxis: nodAxis, shakeAxis: shakeAxis)
    if !(flags.inputs || flags.headGestures) { controls.detach() }
    Log.info(
      "controls", "flags", "",
      ["inputs": "\(flags.inputs)", "head": "\(flags.headGestures)", "hands": "\(flags.handSigns)"])
    Task { await armControls() }
  }

  /// Keeps a glasses session open and the listeners attached while a flag needs them.
  /// Runs at launch, when the glasses appear, when a flag or the source changes, and on the
  /// 30-second refresh, which also repairs listeners that stopped (DAT 1.1 known issue: inputs
  /// stop after the glasses are taken off and put back on).
  func armControls() async {
    guard flags.inputs || flags.headGestures, !arming else { return }
    guard selectedSource == .mockGlasses || selectedSource == .glasses else { return }
    arming = true
    defer { arming = false }
    do {
      if selectedSource == .mockGlasses { try await mockSource.prepareIfNeeded() }
      try await glasses.startSession()
      if let session = glasses.startedSession, !controls.healthy(for: flags) {
        controls.attach(to: session, flags: flags)
      }
      lastArmError = ""
    } catch {
      // The same failure every 30 seconds is logged once.
      if error.localizedDescription != lastArmError {
        lastArmError = error.localizedDescription
        Log.error("controls", "arm_failed", lastArmError)
      }
    }
  }

  private func handle(_ gesture: SilentGesture) {
    perform(mapping[gesture], from: gesture)
  }

  /// Carries out one action. Gestures arrive here; Settings can call it too.
  func perform(_ action: SilentAction, from gesture: SilentGesture? = nil) {
    let name = gesture?.title ?? "Button"
    func note(_ text: String) {
      controlNote = "\(name): \(text)"
      Log.info("controls", "action", text, ["action": action.rawValue, "gesture": gesture?.rawValue ?? ""])
    }
    switch action {
    case .none:
      note("nothing is assigned")
    case .snapAndAsk:
      note("photo and \"\(snapQuestion)\"")
      Task { await send(snapQuestion, photo: true) }
    case .saveThat:
      note("save that")
      Task { await send("save that", photo: false) }
    case .pauseResume:
      setPaused(!micPaused)
      note(micPaused ? "paused" : "resumed")
    case .stopTalking:
      speaker.stop()
      note("stopped talking")
    case .yes:
      // A nod only means yes when something was asked. Otherwise it is just a nod.
      guard awaitingReply else { return note("ignored, nothing is waiting for a yes or no") }
      note("yes")
      Task { await send("yes", photo: false) }
    case .no:
      speaker.stop()
      if busy { cancelRequested = true }
      guard awaitingReply else { return note(busy ? "cancelled" : "stopped talking") }
      note("no")
      Task { await send("no", photo: false) }
    case .volumeUp:
      speechVolume = SpeechVolume.clamp(speechVolume + SpeechVolume.step)
      note("speech volume \(Int(speechVolume * 100))%")
    case .volumeDown:
      speechVolume = SpeechVolume.clamp(speechVolume - SpeechVolume.step)
      note("speech volume \(Int(speechVolume * 100))%")
    case .repeatLast:
      note(speaker.repeatLast() ? "said it again" : "nothing to repeat yet")
    }
  }

  func setPaused(_ paused: Bool) {
    guard paused != micPaused else { return }
    micPaused = paused
    if paused, talkStart != nil { talkReleased() }
    speaker.say(paused ? "Paused." : "Listening again.")
    Log.info("talk", paused ? "paused" : "resumed")
  }

  /// After a reply: remember whether an answer is expected, and watch for a nod or shake while
  /// the reply plays (a shake stops it) and, if an answer is expected, for 30 seconds after.
  private func expectAnswer(_ expected: Bool, speechSeconds: TimeInterval) {
    awaitingTask?.cancel()
    awaitingReply = expected
    let window = speechSeconds + (expected ? 30 : 1.5)
    if flags.headGestures { controls.watchHead(true) }
    awaitingTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(window * 1_000_000_000))
      guard !Task.isCancelled, let self else { return }
      self.awaitingReply = false
      self.controls.watchHead(false)
    }
  }

  /// Settings: learn which gyroscope axis a nod or a shake moves, by watching one.
  func learnAxis(for gesture: HeadGesture) async -> String {
    guard flags.headGestures, controls.healthy(for: flags) else {
      return "Head gestures aren't running. Turn the switch on and connect the glasses first."
    }
    guard let axis = await controls.learnAxis() else {
      return "I didn't see enough movement. Try again and keep going for the full four seconds."
    }
    if gesture == .nod { nodAxis = axis } else { shakeAxis = axis }
    return "Learned: a \(gesture == .nod ? "nod" : "head shake") moves the \(axis.rawValue) axis."
  }

  /// Settings: make the mock glasses do a gesture, to try the mapping without real glasses.
  func tryOnMock(_ gesture: SilentGesture) async {
    guard selectedSource == .mockGlasses else {
      controlNote = "Set \"Photo from\" to Mock glasses first."
      return
    }
    await armControls()
    if gesture == .nod || gesture == .shake {
      // Watch for a few seconds, as after a reply.
      expectAnswer(awaitingReply, speechSeconds: 4)
    }
    if !mockSource.simulate(gesture, nodAxis: nodAxis, shakeAxis: shakeAxis) {
      controlNote = "\(gesture.title): the mock glasses can't do this one."
    }
  }
}
