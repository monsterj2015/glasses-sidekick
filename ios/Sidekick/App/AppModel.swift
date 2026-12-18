import AVFoundation
import Combine
import Foundation
import MWDATCore
import MWDATMockDevice
import SwiftUI
import UIKit

@MainActor
final class AppModel: ObservableObject {
  /// One model for the whole app, so that a launch iOS makes in the background (the Action
  /// Button, a finished upload) finds the same Sidekick as the screen does.
  static let shared = AppModel()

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
  /// The mapping and the lists that go with it, from the backend. The copy kept on the phone is
  /// used until the backend answers.
  /// The December 2026 features. Each is off until switched on in Settings > New features.
  @Published var extras: ExtraFlags {
    didSet {
      guard extras != oldValue else { return }
      extras.save()
      if !extras.phoneCopy {
        phoneCopyStore.clear()
        phoneCopyNote = ""
      } else if !oldValue.phoneCopy {
        Task { await syncPhoneCopy() }
      }
    }
  }
  @Published var chips = QuickChip.load() {
    didSet { QuickChip.save(chips) }
  }
  /// True while a reply is being spoken.
  @Published private(set) var speaking = false
  /// A call, message or map link waiting for a tap on the phone.
  @Published private(set) var pendingTap: PendingTap?
  @Published private(set) var phoneCopyNote = ""
  @Published private(set) var directSpent = DirectMode.spentToday()
  private lazy var phoneActions = PhoneActionRunner()
  private let phoneCopyStore = PhoneCopyStore()
  /// Pocket mode is running (its switch is on).
  @Published private(set) var pocketOn = false
  @Published private(set) var pocketText = "off"
  /// The phone's battery use while pocket mode runs, once ten minutes have passed.
  @Published private(set) var pocketDrain = "not measured yet"
  /// Commands that were finished while the app was not on screen, and times it came back.
  @Published private(set) var pocketDone = 0
  @Published private(set) var pocketReturns = 0
  /// The microphone and the last two minutes as text (SPEC sections 3 and 6).
  let listener = Listener()
  /// The Listening switch in Settings: on unless switched off.
  @Published var listeningOn = false {
    didSet {
      guard listeningOn != oldValue else { return }
      if !options.uiTesting { ListeningSettings.setOn(listeningOn) }
      Task { await listenUpkeep() }
    }
  }
  /// For the Status tab: the listener's state, and how much text it holds.
  @Published private(set) var listeningText = "Off"
  @Published private(set) var listeningLive = false
  @Published private(set) var heardWords = 0
  @Published private(set) var heardSeconds = 0
  @Published private(set) var listeningEngine = "none"
  @Published private(set) var listeningModel = "not checked"
  /// The talk button is held while the listener has the microphone.
  @Published private(set) var holding = false
  /// The last ten commands' timings, numbers only.
  @Published private(set) var latency = LatencyLog.load()
  private var listenWatch: Task<Void, Never>?
  private var listenStarting = false
  private var listenWhy = ""
  private var micRetry = MicRetry()
  private var micAskedForTime = false
  private var micObservers: [NSObjectProtocol] = []
  /// The words of a command as they are said, for the lens.
  @Published private(set) var liveWords = ""
  /// The wake word was heard and Sidekick is taking down the command.
  @Published private(set) var hearing = false
  private var appActive = true
  private let pocketStatus = PocketStatus()
  let invocations = PocketInvocations()
  private var pocketWatch: Task<Void, Never>?
  private var pocketBusy = false
  private var pocketWakeOnly = false
  private var pocketLost = false
  private var pocketWasListening = false
  private var pocketHadGlasses = false
  private var pocketTick = Date()
  private var pocketBattery: (Float, Date) = (-1, Date())
  private var pocketDrainLogged = Date.distantPast
  var pocketLockScreen: String { pocketStatus.how }
  var pocketRoute: String { AudioRoute.text }

  /// "Camera on": the camera is running so hand signs can be read. Shown on the main screen.
  @Published private(set) var cameraOn = false
  /// Seconds until it switches itself off.
  @Published private(set) var cameraLeft = 0
  private var cameraDeadline = Date.distantPast
  private var cameraTask: Task<Void, Never>?
  private var cameraStarting = false
  private var cameraOnPhone = false
  private let phoneFeed = PhoneFrameFeed()
  @Published private(set) var controlsBundle = ControlsBundle.load()
  /// Where the tuning numbers come from, for Status.
  @Published private(set) var tuningText = TuningStore.source
  /// Why the last change to the mapping was not saved, if it wasn't.
  @Published private(set) var controlsError: String?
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
  private var savingControls = false
  private var undo = UndoTracker()
  private var watcher: HandSignWatcher?
  private let earcons = EarconPlayer()
  private let cityLocation = CityLocation()
  private var arming = false
  private var lastArmError = ""
  private var watchers = Set<AnyCancellable>()
  @Published private(set) var history: [HistoryItem] = []
  @Published private(set) var queued = 0
  @Published private(set) var busy = false
  /// When the app last left the screen; nil while it is in front.
  private var backgroundedAt: Date?
  @Published private(set) var backendOK: Bool?
  @Published private(set) var backendStatus: BackendStatus?
  @Published private(set) var lastError: String?
  @Published var attachPhoto = true
  /// Trial: show glance replies on the Lock Screen as a Live Activity. Off by default.
  @Published var lockScreenGlance = UserDefaults.standard.bool(forKey: "flag.lockScreenGlance") {
    didSet {
      UserDefaults.standard.set(lockScreenGlance, forKey: "flag.lockScreenGlance")
      if !lockScreenGlance { Task { await lockScreen.clear() } }
    }
  }
  /// Why the last Lock Screen card could not be shown, if it could not.
  @Published private(set) var lockScreenNote = ""
  private let lockScreen = LockScreenCard()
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
  /// Real glasses: photos through the same DAT camera as the mock (ready for Dec 25).
  private let glassesSource: GlassesSource
  /// Wi-Fi Aware pairing (DAT 1.2, the entitled build only, behind its switch).
  let wifiAware: WiFiAwarePairing
  private let speaker = Speaker()
  private let outbox: Outbox
  private var earlyInputs = EarlyInputs<HandReading?>()
  private let options: LaunchOptions
  private var timer: Timer?
  private var draining = false
  private var talkStart: Task<Bool, Never>?
  /// Timings of the command being spoken, from the moment the talk button went down.
  private var pressTimer: CommandTimer?
  /// The camera stream being started early, while the command is still being spoken.
  private var warmUp: Task<Void, Never>?
  /// The backend's rules for which commands need a photo. Nil until they have been fetched.
  private var photoRules = PhotoRules.load()
  private var rulesFetched = false
  /// The sentences of the reply that is arriving, kept so "repeat" can say them again.
  private var arriving: [Speaker.Piece] = []

  /// Text to put in the command field at launch. Only UI tests set it.
  var prefill: String { options.command ?? "" }
  /// The launch animation is skipped in UI tests, where it would swallow the first tap.
  var showsLaunch: Bool { !options.uiTesting }

  var sources: [SourceKind] { [.mockGlasses, .phoneCamera, .testImage, .glasses] }

  init(options: LaunchOptions = .fromProcess()) {
    self.options = options
    // Each UI test starts with an empty queue; normal launches keep theirs across restarts.
    outbox = Outbox(
      queue: options.uiTesting
        ? OfflineQueue(folder: FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString)"))
        : OfflineQueue())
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
    glassesSource = GlassesSource(camera: glasses)
    wifiAware = WiFiAwarePairing(wearables: Wearables.shared)
    mockSource = MockGlassesSource(camera: glasses, drivenByTest: options.uiTesting && !options.mockSelf)
    flags = FeatureFlags.load(launch: options.flags)
    extras = ExtraFlags.load(launch: options.extras)

    let saved = UserDefaults.standard.string(forKey: "source").flatMap(SourceKind.init(rawValue:))
    selectedSource = options.source ?? saved ?? .mockGlasses
    if let url = options.backendURL, let token = options.token {
      config = BackendConfig.parse(url: url, token: token)
    } else {
      config = Keychain.loadConfig()
    }
    restoreOutbox()
    if options.uiTesting {
      IdleProbe.shared.start()
      // XCTest waits for the app's animations to end before every tap, for up to 30 s. An
      // indeterminate spinner never ends: the photo placeholder in a Brain item held a test
      // for 31 s while the first photo came from a cold PC (run 50312494114). With animations
      // off, a spinner is a still picture and a tap goes through at once. The phone is not
      // affected; the lens is a Canvas drawing, not an animation, and keeps its own rate.
      UIView.setAnimationsEnabled(false)
    }
    applyConfig()
    Log.info("app", "launch", "build \(Self.build)", ["source": selectedSource.rawValue])
    // What the Developer Center needs, as the phone really has it: Sideloadly can change the
    // bundle ID when it signs, and the Team ID is the signing account's.
    Log.info(
      "app", "identity", SigningInfo.bundleID,
      [
        "bundle_id": SigningInfo.bundleID, "team_id": SigningInfo.teamID() ?? "none",
        "built_team_id": SigningInfo.builtTeamID, "app_link": SigningInfo.appLink,
        "variant": SigningInfo.isReleaseVariant ? "release" : "developer_mode",
      ])

    controls.onInput = { [weak self] input in self?.handle(input) }
    controls.onStateChange = { [weak self] in
      guard let self, self.controlsAttached else { return }
      self.controlsReady.resolve(true)
    }
    // The talk button's listening is part of the one app state, so a change in it is a
    // change in the model. Only this flag is forwarded, not every word as it is heard.
    talk.$isListening.removeDuplicates()
      .sink { [weak self] _ in self?.objectWillChange.send() }
      .store(in: &watchers)
    speaker.onSpeaking = { [weak self] talking in
      if self?.speaking != talking { self?.speaking = talking }
      if !talking, self?.speaker.isQuiet == true { self?.speakerQuiet.resolve(true) }
      // Sidekick does not listen to its own voice.
      self?.listener.muted = talking
    }
    controls.titles = Dictionary(
      (controlsBundle?.inputs ?? []).map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    setUpListening()
    // A reminder the day before the signature runs out (none in the simulator: no profile).
    if !options.uiTesting { Task { await SigningReminder.schedule() } }
    glasses.onSessionStarted = { [weak self] session in
      guard let self, self.flags.inputs || self.flags.headGestures else { return }
      // Known issue in DAT 1.1: experimental capabilities do not come back by themselves after
      // a pause, so they are added again every time the session starts.
      // https://wearables.developer.meta.com/docs/develop/dat/knownissues
      self.controls.attach(to: session, flags: self.flags, needs: self.inputNeeds)
    }
    glasses.onSessionPaused = { [weak self] in
      // A single tap on the touchpad pauses the session on the glasses. That gesture belongs
      // to the glasses, so nothing is bound to it. The pause is respected: Sidekick says so
      // and leaves the session paused until the wearer brings it back.
      self?.controlNote =
        "The glasses are paused (a tap on the touchpad). Tap again, or press Resume on the Status tab."
    }
    glasses.onDonned = { [weak self] in
      guard let self else { return }
      // DAT 1.2 known issue: Inputs stop after the glasses come off and go back on.
      // https://wearables.developer.meta.com/docs/develop/dat/knownissues
      self.controls.glassesPutBackOn()
      guard self.flags.wearBrief else { return }
      self.controls.report("donned")
    }
    // Battery low, too hot, power limit: said once (at most every ten minutes per kind) and
    // shown on Home. Silent mode buzzes twice instead.
    glasses.$warning.compactMap { $0 }.removeDuplicates()
      .sink { [weak self] warning in
        guard let self, !self.micPaused else { return }
        if self.silent { self.buzz(2) } else { self.speaker.say(warning.text) }
        Log.info("app", "glasses_warning_spoken", warning.kind.rawValue)
      }
      .store(in: &watchers)
    // The Action Button's App Intent lands here, including one that launched the app.
    IntentInbox.shared.handler = { [weak self] in
      guard let self else { return }
      guard self.flags.actionButton else {
        self.controlNote = "Action Button: its switch is off in Settings > Controls."
        return
      }
      self.controls.report("action_button")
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
  /// For the tabs that read saved data from the PC (Brain, Glance, the Status chart).
  var backend: BackendClient? { client }

  // MARK: Tabs and the glance deck

  enum Tab: Hashable { case home, brain, glance, status, settings }

  @Published var tab: Tab = .home
  /// The newest "show me" reply. The Glance tab shows it until another one arrives.
  @Published private(set) var deck: GlanceDeck?
  /// The last deck shown, so the Glance tab can show it again after it was closed.
  @Published private(set) var lastDeck: GlanceDeck?
  private var tabBeforeDeck: Tab = .home

  /// A new deck opens the Glance tab by itself; "Done" goes back to where the wearer was.
  func show(_ deck: GlanceDeck) {
    // Asked for from the Glance tab itself, "Done" stays there.
    tabBeforeDeck = tab
    self.deck = deck
    lastDeck = deck
    tab = .glance
  }

  /// Shows the last deck again, from the start (a timer counts afresh).
  func reopenDeck() {
    guard var again = lastDeck else { return }
    again.started = Date()
    show(again)
  }

  func showOnGlance(_ item: HistoryItem) {
    if let deck = item.glanceDeck { show(deck) }
  }

  func closeDeck() {
    deck = nil
    tab = tabBeforeDeck
  }

  func sayAgain(_ text: String) {
    guard !text.isEmpty, !silent else { return }
    _ = speaker.play(nil, text: text)
  }

  /// Opens the main tab with a command typed in, ready to send.
  @Published var draft = ""

  func startCommand(_ text: String) {
    draft = text
    tab = .home
  }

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
    if let since = backgroundedAt {
      // Proof of life for the "phone locked in a pocket" test: this line every 30 seconds
      // shows how long iOS kept the app running, and what the glasses session did meanwhile.
      Log.info(
        "app", "background_alive", "\(Int(Date().timeIntervalSince(since))) s",
        ["session": glasses.sessionText, "stream": glasses.streamText])
    }
    sweepOutbox()
    guard let client else { return }
    do {
      backendStatus = try await client.status()
      backendOK = true
    } catch {
      backendOK = false
    }
    if backendOK == true {
      await loadPhotoRules()
      await loadControls()
      await loadVoices()
      await syncPhoneCopy()
      await drainQueue()
    }
    await armControls()
    await RemoteLogger.shared.flush()
  }

  // MARK: Background

  /// The app left the screen: the phone was locked or another app was opened. Sidekick is
  /// meant to keep working like that, so nothing is stopped here. What is done: say so in the
  /// log, and ask iOS for its half minute of extra time so a command that is being sent and
  /// the log itself are finished, not cut off.
  func wentToBackground() {
    backgroundedAt = Date()
    appActive = false
    Task { await listenUpkeep() }
    Log.info(
      "app", "background", "",
      [
        "session": glasses.sessionText, "stream": glasses.streamText, "busy": "\(busy)",
        "mic_paused": "\(micPaused)",
      ])
    BackgroundTime.begin()
    Task {
      await RemoteLogger.shared.flush()
      let deadline = Date().addingTimeInterval(BackgroundTime.budget)
      while busy, Date() < deadline {
        try? await Task.sleep(nanoseconds: 500_000_000)
      }
      await RemoteLogger.shared.flush()
      BackgroundTime.end()
    }
  }

  func cameToFront() {
    if let since = backgroundedAt {
      backgroundedAt = nil
      Log.info(
        "app", "foreground", "\(Int(Date().timeIntervalSince(since))) s away",
        ["session": glasses.sessionText, "stream": glasses.streamText])
    }
    BackgroundTime.end()
    appActive = true
    micAskedForTime = false
    Task { await listenUpkeep() }
    Task { await refresh() }
  }

  /// Once per launch: the rules for deciding here whether a command needs a photo.
  private func loadPhotoRules() async {
    guard !rulesFetched, let client, let rules = try? await client.photoRules() else { return }
    rulesFetched = true
    photoRules = rules
    rules.save()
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
    if silent {
      buzz(2)
    } else {
      playEarcon("error")
      speaker.play(nil, text: message)
    }
  }

  /// Whether this command gets a photo, and how large. `asked` is what the caller wants (the
  /// "take a photo with each command" switch, or a gesture that says so outright); the
  /// backend's rules then drop the photo for commands that clearly don't need one.
  func photoPlan(_ transcript: String, asked: Bool, decided: Bool) -> PhotoRules.Plan {
    guard asked else { return .none }
    // A gesture that names its photo, or a photo with no words, is not second-guessed.
    guard !decided, !transcript.isEmpty, let photoRules else { return .photo(maxSide: nil) }
    return photoRules.plan(for: transcript)
  }

  /// Stops a camera stream that was started early and turned out not to be needed.
  private func dropWarmUp() {
    guard let warm = warmUp else { return }
    warmUp = nil
    Task {
      await warm.value
      if warmUp == nil, !busy { glasses.closeStream() }
    }
  }

  /// A full command: acknowledge, take the photo, blur faces, send, speak the reply.
  /// `photo` overrides the "take a photo with each command" switch for this one command.
  /// `taken` is a photo that already exists.
  /// `timer` carries the timings from a talk-button press; without it the clock starts here.
  func send(_ text: String, photo: Bool? = nil, taken: Data? = nil, timer: CommandTimer? = nil) async {
    let transcript = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let asked = photo ?? self.attachPhoto
    guard !busy, !(transcript.isEmpty && !asked) else {
      dropWarmUp()
      return
    }
    busy = true
    defer { busy = false }
    // Time from iOS to finish this command even if the phone is locked meanwhile.
    let hold = CommandTime.begin()
    defer { CommandTime.end(hold) }
    lastError = nil
    cancelRequested = false
    pendingTap = nil
    // "Pause", however it was said: the microphone goes off until "resume".
    if ListeningRules.pauseCommand(transcript) == true {
      setPaused(true)
      return
    }
    // Things the phone does by itself, with no model and no backend: a phone action, or
    // reading a QR code or barcode. Each only when its switch is on.
    if await answeredOnPhone(transcript, taken: taken, earcon: timer == nil) { return }
    let plan: PhotoRules.Plan =
      taken != nil ? .photo(maxSide: nil) : photoPlan(transcript, asked: asked, decided: photo != nil)
    let attachPhoto = plan != .none
    var command = PendingCommand(
      id: UUID().uuidString, transcript: transcript, time: BackendClient.isoNow(), hasImage: attachPhoto)
    history.insert(HistoryItem(id: command.id, transcript: transcript, state: .working), at: 0)
    // A location goes with a question that cannot be answered without one ("what's the
    // weather", "near me") and with nothing else. It is city-sized and is not kept.
    // "Remind me to bring an umbrella" has a weather word in it and is not a question.
    if isLiveQuestion(transcript), LiveRules.needsLocation(transcript), let spot = await cityLocation.find() {
      command.lat = spot.lat
      command.lon = spot.lon
    }
    if let timer, timer.kind != "typed" { command.heard = true }
    // "Sidekick, save that": the text of the last two minutes goes with it, and nothing else
    // ever does. Without listening there is nothing, and the backend says so.
    if ListeningRules.isSaveThat(transcript) {
      command.buffer = listener.saved()
      Log.info("listen", "save_that", "\(listener.words()) words", ["id": command.id])
    }
    // A tick says "heard you" at once. The spoken reply follows so closely that saying
    // "On it" first would only delay it. The talk button has already made its own sound.
    if timer == nil, !silent { playEarcon("release") }
    let clock = timer ?? CommandTimer()
    clock.mark("release")
    clock.id = command.id
    // Logs carry the command's ID and sizes, never the words, so "forget" has nothing to chase.
    Log.info(
      "command", "start", "\(transcript.count) characters",
      ["id": command.id, "source": selectedSource.rawValue])

    // A camera stream started when the button went down is either used now or closed.
    let warm = warmUp
    warmUp = nil
    if let warm { await warm.value }
    var jpeg: Data?
    if case .photo(let maxSide) = plan {
      do {
        let raw: Data
        if let taken { raw = taken } else { raw = try await source(for: selectedSource).capturePhoto() }
        let checked = try await FaceBlur.processOffMain(raw, maxSide: maxSide)
        jpeg = checked.jpeg
        update(command.id) { $0.photo = checked.jpeg }
        if photoRules?.mode(for: transcript) == "compare" {
          // A price check: a barcode read here saves the model from guessing the product.
          command.barcode = await CodeReader.readOffMain(raw).compactMap(\.productDigits).first
        }
        clock.mark("photo")
        Log.info("command", "photo", "\(checked.jpeg.count) bytes", ["id": command.id, "faces_blurred": "\(checked.faces)"])
      } catch CaptureError.cancelled {
        // Cancelled on purpose (a "no" gesture, a stop): not a failure.
        update(command.id) {
          $0.state = .failed
          $0.speech = "Cancelled."
          $0.display = "Cancelled before it was sent."
        }
        Log.info("command", "cancelled", "while taking the photo", ["id": command.id])
        return
      } catch {
        fail(command.id, error.localizedDescription, event: "capture_failed")
        return
      }
    } else {
      if warm != nil { glasses.closeStream() }
      if asked { Log.info("command", "photo_skipped", "this command doesn't need one", ["id": command.id]) }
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
    await deliver(command, jpeg: jpeg, speak: true, timer: clock)
  }

  /// One sentence of a reply has arrived, ahead of the rest. It is said straight away, or
  /// after the sentence before it.
  private func hear(_ sentence: StreamEvent.Sentence, id: String, speak: Bool, timer: CommandTimer?) {
    timer?.mark("first_byte")
    if timer?.serverMs == nil {
      timer?.serverMs = sentence.server_ms
      timer?.serverSplit = sentence.server_split
    }
    let wav = sentence.audio?.wav
    if arriving.isEmpty, speak, !silent, !cancelRequested {
      // A new reply cuts off whatever was still being said.
      speaker.stop()
    }
    arriving.append(Speaker.Piece(wav: wav, text: sentence.text, lang: sentence.lang))
    let soFar = arriving.map(\.text).joined(separator: " ")
    update(id) { $0.speech = soFar }
    // Silent mode buzzes instead, and after a cancel the reply is shown but not spoken.
    guard speak, !silent, !cancelRequested else { return }
    speaker.enqueue(wav, text: sentence.text, lang: sentence.lang)
    timer?.mark("first_audio")
  }

  /// Sends one command and shows and says the reply. `byHand` is a tap on Send for a command
  /// that was not sent. One send at a time per command: see `Outbox.begin`.
  private func deliver(
    _ command: PendingCommand, jpeg: Data?, speak: Bool, timer: CommandTimer? = nil, byHand: Bool = false
  ) async {
    guard outbox.begin(command.id) else { return }
    defer { outbox.end(command.id) }
    let command = withOfflineKind(command, hasPhoto: jpeg != nil)
    guard let client else {
      hold(command, jpeg: jpeg, why: "The backend isn't set up yet.", byHand: byHand)
      return
    }
    do {
      arriving = []
      timer?.mark("upload")
      let id = command.id
      let voice = speaker.voice.isEmpty ? nil : speaker.voice
      let away = UIApplication.shared.applicationState != .active
      let reply: CommandReply
      if flags.pocketMode, away, jpeg != nil, command.buffer == nil {
        // Locked, with a photo to send: saved in the queue first, then sent by an upload that
        // iOS finishes even if it suspends the app. If the app is gone by then, a kept command
        // is sent again later with the same id and the backend answers without running it
        // twice; one that needs a live answer waits in Recent for a tap on Send instead.
        let saved = !outbox.contains(id)
        if saved {
          do {
            try outbox.add(command, jpeg: jpeg)
          } catch {
            // Sent anyway. Without the saved copy, only a reply lost to a suspended app is at risk.
            Log.error("command", "presave_failed", error.localizedDescription, ["id": id])
          }
        }
        do {
          reply = try await client.sendCommandInBackground(command, jpeg: jpeg, voice: voice)
        } catch {
          // Handled below like any failed send, which queues it again and says so.
          if saved { outbox.remove(id) }
          throw error
        }
        hear(
          StreamEvent.Sentence(index: 0, text: reply.speech, audio: reply.audio, lang: reply.data.speech_lang),
          id: id, speak: speak, timer: timer)
        timer?.serverMs = reply.data.server_ms
        timer?.serverSplit = reply.data.server_split
      } else {
        reply = try await client.streamCommand(command, jpeg: jpeg, voice: voice) { sentence in
          self.hear(sentence, id: id, speak: speak, timer: timer)
        }
      }
      if away { pocketDone += 1 }
      timer?.mark("first_byte")
      outbox.remove(command.id)
      queued = outbox.waiting.count
      backendOK = true
      if history.contains(where: { $0.id == command.id }) == false {
        history.insert(HistoryItem(id: command.id, transcript: command.transcript, state: .working, photo: jpeg), at: 0)
      }
      update(command.id) {
        $0.state = .done
        $0.speech = reply.speech
        $0.display = reply.display
        $0.cost = reply.data.cost_usd
        $0.route = reply.data.route?.label
        $0.mode = reply.data.mode
        $0.saved = reply.data.saved
        $0.seconds = Date().timeIntervalSince($0.date)
        $0.photoID = reply.data.photo_capture_id
        $0.cards = reply.data.cards
      }
      Log.info(
        "command", "reply", "\(reply.speech.count) characters",
        ["id": command.id, "mode": reply.data.mode ?? ""])
      forgetOnPhone(reply.data, keeping: command.id)
      if reply.data.mode == "glance", let cards = reply.data.cards, !cards.isEmpty {
        show(GlanceDeck(asked: command.transcript, speech: reply.speech, cards: cards))
      }
      if extras.phoneCopy { Task { await syncPhoneCopy() } }
      if lockScreenGlance, reply.data.mode == "glance" {
        let why = await lockScreen.show(title: command.transcript, body: reply.display)
        lockScreenNote = why ?? "Shown on the Lock Screen."
        if let why {
          Log.error("glance", "lock_screen_failed", why, ["id": command.id])
        } else {
          Log.info("glance", "lock_screen_shown", "", ["id": command.id])
        }
      }
      // The sentences were said as they arrived. They are kept so "repeat" can say them again.
      let pieces =
        arriving.isEmpty ? [Speaker.Piece(wav: nil, text: reply.speech, lang: reply.data.speech_lang)] : arriving
      let unsaid = arriving.isEmpty
      arriving = []
      speaker.remember(pieces)
      var seconds: TimeInterval = 0
      if reply.data.ignored == true {
        // A fragment the backend let go: no sound, no buzz.
        Log.info("command", "fragment_ignored", "by the PC", ["id": command.id])
      } else if silent {
        // Silent mode: one buzz for yes or done, two for no or nothing saved.
        buzz(reply.data.saved == false ? 2 : 1)
      } else if speak && !cancelRequested {
        // After a cancel the reply is still shown, but not spoken.
        if unsaid, !reply.speech.isEmpty {
          speaker.play(nil, text: reply.speech, lang: reply.data.speech_lang)
          timer?.mark("first_audio")
        }
        seconds = speaker.remaining
        if let timer { speaker.afterSpeech { timer.mark("playback_done") } }
      }
      recordLatency(timer)
      expectAnswer(reply.data.awaiting_reply == true, speechSeconds: seconds)
    } catch let error as BackendError where error.shouldRetry {
      if case .unreachable = error { backendOK = false }
      // A command that is tried for the first time may be answered by the phone itself.
      // One already in the queue is left there, so it is not answered again on every retry.
      let fresh = !outbox.contains(command.id)
      // Nil when the PC cannot be reached at all; otherwise what it answered with.
      var problem: String? = error.localizedDescription
      if case .unreachable = error { problem = nil }
      if fresh, speak, await answeredOffline(command, jpeg: jpeg, problem: problem) { return }
      hold(command, jpeg: jpeg, why: error.localizedDescription, byHand: byHand)
    } catch {
      outbox.remove(command.id)
      queued = outbox.waiting.count
      fail(command.id, error.localizedDescription, event: "rejected")
    }
  }

  /// A forget command also clears what the phone itself holds: the history on screen, the
  /// log lines and anything waiting in the offline queue. The backend deletes its own copies.
  /// True when a question needs current information and no narrower mode claims it. The
  /// backend's own keyword rules decide, in its order; until they are downloaded, the live
  /// rules alone do.
  private func isLiveQuestion(_ transcript: String) -> Bool {
    LiveRules.isLiveQuestion(transcript, mode: photoRules?.mode(for: transcript))
  }

  /// "Forget this" on the Brain tab: the PC has deleted these, so the phone lets go of its
  /// own copies too (the reply on the main screen with its photo, the queue, the log lines).
  func forgetLocally(_ ids: [String]) {
    history.removeAll { ids.contains($0.id) }
    for id in ids { outbox.remove(id) }
    RemoteLogger.shared.forget(ids: Set(ids))
    queued = outbox.waiting.count
  }

  private func forgetOnPhone(_ info: CommandReply.Info, keeping current: String) {
    if info.forgot_scope != nil { lastDeck = nil }
    switch info.forgot_scope {
    case "last":
      guard let id = info.forgot_id else { return }
      history.removeAll { $0.id == id }
      outbox.remove(id)
      RemoteLogger.shared.forget(ids: [id])
    case "today", "everything":
      history.removeAll { $0.id != current }
      for waiting in outbox.all where waiting.id != current { outbox.remove(waiting.id) }
      RemoteLogger.shared.forgetAll()
      // What was heard in the last two minutes goes too.
      listener.forgetHeard()
    default:
      return
    }
    queued = outbox.waiting.count
  }

  // MARK: - Extras: answered by the phone

  /// Puts a reply the phone made by itself on screen and says it.
  private func showLocal(_ reply: LocalReply, for transcript: String, id known: String? = nil, photo: Data? = nil) {
    let id = known ?? UUID().uuidString
    if !history.contains(where: { $0.id == id }) {
      history.insert(HistoryItem(id: id, transcript: transcript, state: .working), at: 0)
    }
    update(id) {
      $0.state = reply.ok ? .done : .failed
      $0.speech = reply.speech
      $0.display = reply.display
      $0.route = reply.route
      if let photo { $0.photo = photo }
    }
    // The log has the kind of reply, never its words or what a scanned code held.
    Log.info("extras", "local_reply", reply.route, ["id": id])
    if silent {
      buzz(reply.ok ? 1 : 2)
    } else if reply.lang == nil, backendOK != false, let client {
      // The PC's voice when it answers within 0.8 s; otherwise the chosen iOS voice.
      let voice = speaker.voice
      Task {
        await speaker.speakLocal(reply.speech, remember: true) { text in
          try? await client.speak(text, voice: voice)
        }
      }
    } else {
      speaker.play(nil, text: reply.speech, remember: true, lang: reply.lang)
    }
  }

  /// Settings: the chosen sound set, listening then done then error. Not muted while paused.
  func previewSounds() { earcons.preview(volume: speechVolume) }

  /// Settings: a sentence in the chosen phone voice (empty: the automatic one).
  func previewPhoneVoice(_ id: String) { speaker.preview(voiceID: id) }

  /// A phone action or a code scan, when its switch is on. True if the command was handled.
  private func answeredOnPhone(_ transcript: String, taken: Data?, earcon: Bool) async -> Bool {
    if flags.cameraOn, let wanted = CameraOnRules.command(transcript) {
      dropWarmUp()
      var said = wanted ? "Camera on." : "Camera off."
      var ok = true
      if wanted {
        if let why = await startCamera() {
          said = "I couldn't turn the camera on: \(why)."
          ok = false
        }
      } else {
        stopCamera("you said camera off", force: true)
      }
      showLocal(LocalReply(speech: said, display: said, ok: ok), for: transcript)
      return true
    }
    if extras.phoneActions, let action = PhoneActionParser.parse(transcript) {
      dropWarmUp()
      if earcon, !silent { playEarcon("release") }
      let (reply, tap) = await phoneActions.run(action)
      pendingTap = tap
      showLocal(reply, for: transcript)
      return true
    }
    // The time and date here come from the phone's own clock: no network and no model.
    if LiveRules.kind(transcript) == .time, LiveRules.place(in: transcript) == nil, isLiveQuestion(transcript) {
      dropWarmUp()
      if earcon, !silent { playEarcon("release") }
      let said = LiveRules.localTime()
      var reply = LocalReply(speech: said, display: said)
      reply.route = "The phone's clock"
      showLocal(reply, for: transcript)
      return true
    }
    guard extras.codes, CodeReader.isScanCommand(transcript) else { return false }
    if earcon, !silent { playEarcon("release") }
    let warm = warmUp
    warmUp = nil
    if let warm { await warm.value }
    do {
      let raw: Data
      if let taken { raw = taken } else { raw = try await source(for: selectedSource).capturePhoto() }
      // The code is read here, on the phone. Only the face-blurred copy is shown and kept.
      let codes = await CodeReader.readOffMain(raw)
      let kept = try await FaceBlur.processOffMain(raw, maxSide: PhotoRules.unsureSide)
      Log.info("extras", "codes_read", "\(codes.count) found")
      showLocal(CodeSummary.describe(codes), for: transcript, photo: kept.jpeg)
    } catch {
      let why = error.localizedDescription
      showLocal(LocalReply(speech: why, display: why, ok: false), for: transcript)
    }
    return true
  }

  /// The PC can't be reached. The phone's encrypted copy answers what it can; after that,
  /// direct mode may answer a plain question. True if the command was answered.
  private func answeredOffline(_ command: PendingCommand, jpeg: Data?, problem: String?) async -> Bool {
    // A live question is not worth queueing: by the time the PC is back the answer is old.
    // Weather and the time are asked for by the phone itself; anything else says so plainly.
    // A command that only mentions the weather ("remind me to bring an umbrella") is not a
    // question, and waits in the queue like any other.
    if let live = LiveRules.kind(command.transcript), isLiveQuestion(command.transcript) {
      if let problem {
        // The PC is there and answered with an error. The phone does not go to the weather
        // service behind its back; it says what happened.
        showLocal(LocalReply(speech: problem, display: problem, ok: false), for: command.transcript, id: command.id)
      } else {
        showLocal(await PhoneWeather.answerWithoutPC(live, command, near: cityLocation), for: command.transcript, id: command.id)
      }
      return true
    }
    if extras.phoneCopy, let copy = phoneCopyStore.load(),
      let reply = PhoneCopyAnswers.answer(command.transcript, from: copy)
    {
      showLocal(reply, for: command.transcript, id: command.id)
      return true
    }
    // Direct mode takes questions only. Anything a keyword rule gives to another mode (a
    // receipt, a reminder) must be saved by the PC, so it waits in the queue as before.
    guard extras.directMode, DirectMode.key != nil, let rules = photoRules else { return false }
    let mode = rules.mode(for: command.transcript)
    guard mode == nil || mode == "ask" else { return false }
    do {
      let answer = try await DirectMode.ask(command.transcript, jpeg: jpeg)
      var reply = LocalReply(speech: answer.text, display: answer.text)
      reply.route = String(format: "Direct to Claude, $%.4f, not saved", answer.cost)
      directSpent = DirectMode.spentToday()
      showLocal(reply, for: command.transcript, id: command.id)
      return true
    } catch {
      Log.error("extras", "direct_failed", error.localizedDescription, ["id": command.id])
      return false
    }
  }

  /// Fetches the copy of spots, reminders and the shopping list and stores it encrypted.
  func syncPhoneCopy() async {
    guard extras.phoneCopy, let client else { return }
    do {
      let copy = try await client.phoneCopy()
      try phoneCopyStore.save(copy)
      phoneCopyNote =
        "\(copy.spots.count) spots, \(copy.reminders.count) reminders, \(copy.shopping.count) shopping items. Updated \(Date().formatted(date: .omitted, time: .shortened))."
    } catch {
      if phoneCopyNote.isEmpty { phoneCopyNote = "Not updated yet: \(error.localizedDescription)" }
    }
  }

  /// The tap that confirms a call, a message or opening Maps.
  func confirmTap() {
    guard let tap = pendingTap else { return }
    pendingTap = nil
    Log.info("extras", "tap_confirmed", tap.url.scheme ?? "")
    UIApplication.shared.open(tap.url)
  }

  func dismissTap() {
    pendingTap = nil
  }

  /// Stops whatever is being said at once and listens for the next command.
  func interrupt() {
    guard extras.interrupt else { return }
    speaker.stop()
    if busy { cancelRequested = true }
    Log.info("extras", "interrupt", "")
    Task {
      try? await Task.sleep(nanoseconds: 300_000_000)
      // A reply that is still arriving finishes unspoken before the microphone opens.
      var waited = 0.0
      while busy, waited < 4 {
        try? await Task.sleep(nanoseconds: 100_000_000)
        waited += 0.1
      }
      listenOnce()
    }
  }

  /// The command with what to do while the PC can't be reached. Decided once, when it is first
  /// sent; one read back from the queue keeps what it was queued with. Before any rules have
  /// come from the PC, everything is kept.
  private func withOfflineKind(_ command: PendingCommand, hasPhoto: Bool) -> PendingCommand {
    guard command.offline == nil, !outbox.contains(command.id) else { return command }
    var kinded = command
    kinded.offline = photoRules?.offlineKind(for: command.transcript, hasPhoto: hasPhoto) ?? .keep
    return kinded
  }

  /// A command the PC didn't get. One that saves something waits in the offline queue until the
  /// PC is back. One that needs a live answer is tried for a minute, then shown as not sent,
  /// with a Send button. Says which, once.
  private func hold(_ command: PendingCommand, jpeg: Data?, why: String, byHand: Bool = false) {
    if command.buffer != nil {
      // What was heard is never written to disk, so a "save that" cannot wait in the queue.
      // The text stays on the phone for two minutes: say it again once the PC is back.
      fail(command.id, "\(why) The last two minutes were not saved. Say \u{201C}save that\u{201D} again once your PC is back.", event: "save_that_unsent")
      if silent { buzz(2) } else { speaker.say("I can't reach your PC, so that wasn't saved.") }
      return
    }
    let kind = command.offline ?? .keep
    let alreadyHeld = outbox.contains(command.id)
    if !alreadyHeld {
      do {
        try outbox.add(command, jpeg: jpeg)
      } catch {
        fail(command.id, "Couldn't save the command for later. \(error.localizedDescription)", event: "queue_failed")
        return
      }
      Log.error("command", "queued", why, ["id": command.id, "offline": kind.rawValue])
    }
    // Said when it is first held, and again for a tap on Send that didn't get through.
    if !alreadyHeld || byHand {
      if silent { buzz(2) } else { speaker.say(Outbox.spoken(kind)) }
    }
    queued = outbox.waiting.count
    lastError = why
    showHeld(command, why: why)
  }

  /// Shows a command that is still on the phone: waiting, or not sent once it has gone stale.
  private func showHeld(_ command: PendingCommand, why: String) {
    let row = outbox.row(for: command, why: why)
    update(command.id) {
      $0.state = row.unsent ? .unsent : .queued
      $0.speech = row.speech
      $0.display = row.display
    }
  }

  /// At launch the commands still on the phone get their cards in Recent back, so that one
  /// which was not sent can still be sent with a tap.
  private func restoreOutbox() {
    for command in outbox.all where !history.contains(where: { $0.id == command.id }) {
      var item = HistoryItem(
        id: command.id, transcript: command.transcript, state: .queued, photo: outbox.photo(for: command.id))
      if let date = ISO8601DateFormatter().date(from: command.time) { item.date = date }
      history.insert(item, at: 0)
      showHeld(command, why: "No reply reached the phone.")
    }
    sweepOutbox()
  }

  /// Marks the commands that waited too long for a live answer as not sent, and takes the ones
  /// nobody sent for a day off the phone. Runs with every refresh, whether or not the PC answers.
  private func sweepOutbox() {
    let dropped = outbox.dropOld()
    if !dropped.isEmpty {
      history.removeAll { dropped.contains($0.id) }
      Log.info("command", "unsent_dropped", "\(dropped.count) not sent for a day")
    }
    for command in outbox.stale where !outbox.isSending(command.id) {
      guard let shown = history.first(where: { $0.id == command.id }), shown.state == .queued else { continue }
      showHeld(command, why: "Your PC wasn\u{2019}t reachable for a minute.")
      Log.info("command", "expired", "not sent within \(Int(Outbox.liveSeconds)) s", ["id": command.id])
    }
    queued = outbox.waiting.count
  }

  /// The Send button on a command that was not sent: one more try, now.
  func sendUnsent(_ id: String) {
    guard let command = outbox.command(id), !outbox.isSending(id) else { return }
    // One reply at a time: a second command in flight would cut the first one off and have
    // its own reply read out twice (the sentences arriving are shared). The button is off
    // while busy; this is the same rule for a tap that slips through.
    guard !busy else {
      Log.info("command", "send_by_hand_busy", "", ["id": id])
      return
    }
    Log.info("command", "send_by_hand", "", ["id": id])
    update(id) {
      $0.state = .working
      $0.speech = ""
      $0.display = ""
    }
    Task { await deliver(command, jpeg: outbox.photo(for: id), speak: true, byHand: true) }
  }

  func drainQueue() async {
    guard !draining, client != nil else { return }
    draining = true
    defer { draining = false }
    sweepOutbox()
    for command in outbox.waiting {
      // It may have gone stale while an earlier one was being sent.
      guard !outbox.isStale(command) else { continue }
      await deliver(command, jpeg: outbox.photo(for: command.id), speak: true)
      // Stop at the first one that is still stuck; the rest would fail the same way.
      if outbox.contains(command.id) { break }
    }
    sweepOutbox()
  }

  // MARK: - Push to talk

  /// `earcon` is false when the caller has already made its own sound.
  func talkPressed(earcon: Bool = true) {
    guard !micPaused else {
      lastError = "Listening is paused. Use your resume gesture, or the switch in Settings."
      return
    }
    guard talkStart == nil, !talk.isListening, !busy else { return }
    speaker.stop()
    lastError = nil
    pressTimer = CommandTimer()
    if earcon { playEarcon("press") }
    // Use the time it takes to say the command: open the connection to the backend, and start
    // the glasses' camera so the photo is ready the moment the button is let go. The capture
    // LED is on from here, as for any capture; the stream is closed again if the command
    // turns out not to need a photo.
    if let client { Task { _ = try? await client.status() } }
    if attachPhoto, selectedSource == .mockGlasses, warmUp == nil {
      warmUp = Task { await mockSource.warmUp() }
    }
    pressTimer?.kind = "hold"
    if listener.running {
      // The listener already has the microphone: what is said while the button is held is
      // the command. A second recogniser would fight it for the microphone.
      listener.startHold()
      holding = true
      talkStart = Task { true }
      return
    }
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
      let timer = pressTimer
      pressTimer = nil
      timer?.mark("release")
      if started, !silent { playEarcon("release") }
      let heard: String
      if holding {
        heard = await listener.stopHold()
        holding = false
        hearing = false
        liveWords = ""
      } else {
        heard = await talk.stop()
      }
      talkStart = nil
      guard started else {
        dropWarmUp()
        return
      }
      // Only the words are kept. Nothing heard means nothing is sent.
      guard !heard.isEmpty else {
        lastError = "I didn't catch that. Keep holding the button while you speak."
        Log.info("talk", "nothing_heard")
        dropWarmUp()
        return
      }
      if isFragment(heard) {
        lastError = "That was too short to send: \u{201C}\(heard)\u{201D}. Say a little more."
        Log.info("talk", "fragment_ignored", "\(heard.count) characters")
        dropWarmUp()
        return
      }
      Log.info("talk", "heard", "\(heard.count) characters")
      await send(heard, timer: timer)
    }
  }

  /// Push-to-talk from a gesture. The glasses report a held capture button once, when it is let
  /// go, so there is no "while held": listening starts here and stops when the words stop.
  func listenOnce() {
    if micPaused {
      resumeByVoice()
      return
    }
    guard talkStart == nil, !talk.isListening, !holding, !busy else { return }
    playEarcon("listening")
    if listener.running {
      // The listener already has the microphone: the next thing said is the command.
      listener.armOnce()
      return
    }
    talkPressed(earcon: false)
    pressTimer?.kind = "gesture"
    Task {
      var last = ""
      var quiet = 0.0
      var total = 0.0
      // Stop 1.5 seconds after the last new word, after 5 seconds of nothing, or at 15 seconds.
      while total < 15 {
        try? await Task.sleep(nanoseconds: 250_000_000)
        total += 0.25
        let heard = talk.partial
        if heard == last { quiet += 0.25 } else { quiet = 0 }
        last = heard
        if (!last.isEmpty && quiet >= 1.5) || (last.isEmpty && total >= 5) { break }
      }
      talkReleased()
    }
  }

  /// Paused, and a glasses button or "Hey Meta, start Sidekick" asks to listen: the
  /// microphone opens for five seconds for "resume" only. Anything else is dropped.
  private func resumeByVoice() {
    guard talkStart == nil, !talk.isListening else { return }
    playEarcon("listening")
    talkStart = Task {
      do {
        try await talk.start()
        return true
      } catch {
        Log.error("talk", "resume_listen_failed", error.localizedDescription)
        return false
      }
    }
    Task {
      let started = await talkStart?.value ?? false
      var waited = 0.0
      while started, waited < 5, ListeningRules.pauseCommand(talk.partial) != false {
        try? await Task.sleep(nanoseconds: 250_000_000)
        waited += 0.25
      }
      let heard = started ? await talk.stop() : ""
      talkStart = nil
      if ListeningRules.pauseCommand(heard) == false || ListeningRules.pauseCommand(talk.partial) == false {
        setPaused(false)
      } else {
        Log.info("talk", "still_paused", "")
      }
    }
  }

  // MARK: - Silent controls

  private var silent: Bool { controlsBundle?.mapping.silent_mode == true }

  /// Sidekick is "answering" for a short while after a reply that asked something.
  var context: ControlContext { awaitingReply ? .answering : .idle }

  private func applyFlags() {
    glasses.highQualityPhoto = flags.hqPhoto
    wifiAware.setEnabled(flags.wifiAware)
    if !flags.cameraOn, cameraOn { stopCamera("its switch was turned off", force: true) }
    if flags.pocketMode != pocketOn {
      if flags.pocketMode { startPocket() } else { stopPocket() }
    }
    armWatcher()
    assignCameraButtonOnce()
    controls.detector = HeadGestureDetector(nodAxis: nodAxis, shakeAxis: shakeAxis)
    if !(flags.inputs || flags.headGestures) { controls.detach() }
    Log.info(
      "controls", "flags", "",
      [
        "inputs": "\(flags.inputs)", "head": "\(flags.headGestures)", "hands": "\(flags.handSigns)",
        "wear": "\(flags.wearBrief)", "action_button": "\(flags.actionButton)",
        "camera_on": "\(flags.cameraOn)", "pocket": "\(flags.pocketMode)",
      ])
    Task { await armControls() }
  }

  /// Keeps a glasses session open and the listeners attached while a flag needs them.
  /// Runs at launch, when the glasses appear, when a flag or the source changes, and on the
  /// 30-second refresh, which also repairs listeners that stopped (DAT 1.1 known issue: inputs
  /// stop after the glasses are taken off and put back on).
  func armControls() async {
    guard flags.inputs || flags.headGestures, !arming else { return }
    // Pocket mode on a low battery keeps the wake word only.
    guard !pocketWakeOnly else { return }
    // A session paused from the glasses stays paused until the wearer brings it back.
    guard !glasses.pausedOnGlasses else { return }
    guard selectedSource == .mockGlasses || selectedSource == .glasses else { return }
    arming = true
    defer { arming = false }
    do {
      if selectedSource == .mockGlasses { try await mockSource.prepareIfNeeded() }
      try await glasses.startSession()
      if let session = glasses.startedSession, !controls.healthy(for: flags, needs: inputNeeds) {
        controls.attach(to: session, flags: flags, needs: inputNeeds)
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

  // MARK: The mapping, kept on the backend

  /// The parts of the glasses that have something assigned. Everything, until the mapping
  /// has been downloaded.
  private var inputNeeds: InputNeeds { controlsBundle?.mapping.inputNeeds ?? .all }

  private func adopt(_ bundle: ControlsBundle) {
    controlsBundle = bundle
    if flags.handSigns || cameraOn { watcher?.arm(holdSeconds: bundle.mapping.hold_seconds, repeats: cameraOn) }
    assignCameraButtonOnce()
    // The list comes from the backend; a repeated id must not be able to stop the app.
    controls.titles = Dictionary(bundle.inputs.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
    if !options.uiTesting { bundle.save() }
  }

  /// Downloads the mapping. Runs on the 30-second refresh, so a change made on the dashboard
  /// reaches the phone within half a minute.
  private func loadControls() async {
    guard !savingControls, let client, let bundle = try? await client.controls() else { return }
    if let tuning = bundle.tuning { adoptTuning(tuning) }
    if bundle != controlsBundle { adopt(bundle) }
  }

  /// The PC's tuning: used from now on and kept on the phone for when the PC can't be reached.
  private func adoptTuning(_ tuning: Tuning) {
    let before = TuningStore.current
    guard TuningStore.adopt(tuning, persist: !options.uiTesting) else {
      tuningText = TuningStore.source
      return
    }
    tuningText = TuningStore.source
    if tuning != before {
      Log.info(
        "tuning", "adopted", "",
        [
          "end_silence_s": "\(tuning.end_silence_s)", "hold_s": "\(tuning.hold_quiet_s)/\(tuning.hold_min_s)/\(tuning.hold_max_s)",
          "wake_alone_s": "\(tuning.wake_alone_s)", "fragment_min_words": "\(tuning.fragment_min_words)",
          "pc_voice_wait_s": "\(tuning.pc_voice_wait_s)", "earcon_gain": "\(tuning.earcon_gain)",
        ])
    }
  }

  /// Changes the mapping and sends it to the backend, which checks it and reports conflicts.
  func editControls(_ change: (inout ControlsMapping) -> Void) {
    guard var bundle = controlsBundle else { return }
    let before = bundle
    change(&bundle.mapping)
    guard bundle != before else { return }
    controlsBundle = bundle
    let mapping = bundle.mapping
    savingControls = true
    Task {
      defer { savingControls = false }
      guard let client else {
        controlsError = "The backend isn't set up yet, so the change was not saved."
        controlsBundle = before
        return
      }
      do {
        adopt(try await client.saveControls(mapping))
        controlsError = nil
      } catch {
        controlsError = "Not saved. \(error.localizedDescription)"
        controlsBundle = before
      }
    }
  }

  func editBinding(_ input: String, _ context: ControlContext, _ change: (inout ControlBinding) -> Void) {
    editControls { mapping in
      var binding = mapping.binding(input, context)
      change(&binding)
      mapping.set(binding, for: input, context)
    }
  }

  func resetControls() async {
    guard let client else { return }
    do {
      adopt(try await client.resetControls())
      controlsError = nil
    } catch {
      controlsError = "Not reset. \(error.localizedDescription)"
    }
  }

  // MARK: Inputs and actions

  /// Every recognised input arrives here, whatever it came from.
  private func handle(_ input: String, reading: HandReading? = nil, retried: Bool = false) {
    // The glasses check is waiting for this press: it is the check's, not a command.
    if let waiter = checkWaiter, waiter(input) {
      checkWaiter = nil
      Log.info("glasses_check", "input", input)
      return
    }
    // During the check every other input is the check's too: a press that comes early or late
    // must not start a command in the middle of it.
    if glassesCheck.running {
      Log.info("glasses_check", "input_ignored", input)
      return
    }
    // Interrupt: while Sidekick is talking, a capture press or a double tap cuts it off and
    // listens, whatever those inputs are otherwise assigned to.
    if extras.interrupt, speaking, input == "capture_short" || input == "touch_double" {
      controlNote = "Interrupted. Listening."
      interrupt()
      return
    }
    guard let bundle = controlsBundle else {
      controlNote = "The controls mapping hasn't been downloaded from the backend yet."
      // Right after launch the mapping may not be here yet. Fetch it now and act on every
      // input held meanwhile, instead of dropping a press the wearer made on purpose.
      guard !retried else {
        Log.error("controls", "input_dropped", input, ["why": "no mapping from the PC"])
        return
      }
      Log.info("controls", "input_before_mapping", input)
      if earlyInputs.hold(input, reading) {
        Task {
          await loadControls()
          for held in earlyInputs.release() { handle(held.input, reading: held.extra, retried: true) }
        }
      }
      return
    }
    let context = self.context
    let title = bundle.title(input)
    guard let binding = bundle.mapping.active(input, context) else {
      controlNote = "\(title): nothing is assigned while \(context == .idle ? "idle" : "answering")."
      Log.info("controls", "unassigned", input, ["context": context.rawValue])
      return
    }
    // The backend counts these to work out how often an input fires by mistake.
    Log.info("controls", "input", input, ["context": context.rawValue, "action": binding.action])
    if let undone = undo.acted(input, action: binding.action, at: Date().timeIntervalSinceReferenceDate) {
      Log.info("controls", "undone", undone, ["by": input])
    }
    perform(binding, input: input, title: title, reading: reading)
  }

  private func perform(_ binding: ControlBinding, input: String, title: String, reading: HandReading?) {
    func note(_ text: String) { controlNote = "\(title): \(text)" }
    switch binding.action {
    case "stop":
      speaker.stop()
      if busy { cancelRequested = true }
      note("stopped")
    case "repeat":
      note(speaker.repeatLast() ? "said it again" : "nothing to repeat yet")
    case "pause_resume":
      setPaused(!micPaused)
      note(micPaused ? "paused" : "resumed")
    case "privacy_pause":
      // Camera off and microphone off, until "resume".
      if busy { cancelRequested = true }
      stopCamera("privacy pause", force: true)
      glasses.closeStream()
      setPaused(true)
      note("privacy pause: camera and microphone off")
    case "save_that":
      note("save that")
      run("save that", photo: false)
    case "volume_up", "volume_down":
      let step = binding.action == "volume_up" ? SpeechVolume.step : -SpeechVolume.step
      speechVolume = SpeechVolume.clamp(speechVolume + step)
      note("speech volume \(Int(speechVolume * 100))%")
    case "hq_photo":
      note("photo to memory")
      keepPhoto()
    case "push_to_talk":
      note("listening")
      listenOnce()
    case "camera_toggle":
      toggleCamera()
    case "point_ask":
      note("asking about what you're pointing at")
      run("What is this I'm pointing at?", photo: true)
    case "brief":
      if input == "donned" {
        // At most one brief every few hours, however often the glasses come off and on.
        let last = UserDefaults.standard.object(forKey: "lastBrief") as? Date
        let hours = controlsBundle?.mapping.brief_hours ?? 4
        guard BriefLimiter.due(last: last, now: Date(), hours: hours) else {
          return note("already briefed in the last \(String(format: "%g", hours)) hours")
        }
        UserDefaults.standard.set(Date(), forKey: "lastBrief")
      }
      note("what did I miss")
      run("what did I miss?", photo: false)
    case "yes", "no":
      if binding.action == "no" { speaker.stop() }
      note(binding.action)
      run(binding.action, photo: false)
    case "say":
      note("\"\(binding.text)\"")
      run(binding.text, photo: binding.photo)
    default:
      if binding.action.hasPrefix("option_"), let number = binding.action.split(separator: "_").last {
        note("option \(number)")
        run("option \(number)", photo: false)
      } else if let action = controlsBundle?.action(binding.action), let words = action.say {
        // A mode. The words and whether it wants a photo come from the backend.
        note("\"\(words)\"")
        run(words, photo: action.photo ?? false)
      } else {
        note("this app version doesn't know the action \"\(binding.action)\"")
      }
    }
  }

  /// Sends a gesture's command, as if it had been spoken.
  private func run(_ text: String, photo: Bool) {
    guard !busy else {
      // Typically a hand sign seen while a photo is being taken for another command.
      controlNote = "\"\(text)\" was ignored: a command is already running."
      Log.info("controls", "ignored_busy", "")
      return
    }
    // In "camera on" with the phone as the camera, the photo is the frame the sign was seen in.
    let taken = photo && cameraOnPhone ? phoneFeed.latestJPEG() : nil
    Task { await send(text, photo: photo, taken: taken) }
  }

  // MARK: The one app state

  /// What Sidekick is doing right now, as one value. When several things are true at once the
  /// order is: listening, thinking, speaking, paused, error, offline, idle.
  var state: SidekickState {
    SidekickState.resolve(
      listening: talk.isListening || holding || hearing, busy: busy, speaking: speaking, paused: micPaused,
      error: lastError != nil, offline: backendOK == false || queued > 0)
  }

  /// Stops whatever Sidekick is saying. A tap on the lens does this.
  func stopSpeaking() {
    speaker.stop()
  }

  func clearError() {
    lastError = nil
  }

  // MARK: Pocket mode (SPEC section 3)

  /// Pocket mode keeps Sidekick usable with the phone locked: it listens for the wake word,
  /// which also keeps iOS from suspending the app, brings the glasses and the microphone back
  /// after a drop, shows its state on the Lock Screen and watches the battery.
  private func startPocket() {
    guard !pocketOn else { return }
    pocketOn = true
    AudioRoute.pocket = true
    pocketTick = Date()
    pocketLost = false
    UIDevice.current.isBatteryMonitoringEnabled = true
    pocketBattery = (UIDevice.current.batteryLevel, Date())
    invocations.onLaunch = { [weak self] in
      // During the glasses check, Hey Meta is the check's own step, not a command.
      guard let self, self.pocketOn, !self.glassesCheck.running else { return }
      // "Hey Meta, start Sidekick": the next thing said is the command (or, while paused,
      // only "resume").
      self.listenOnce()
    }
    Log.info("pocket", "started", "")
    pocketWatch = Task { [weak self] in
      while !Task.isCancelled {
        await self?.pocketUpkeep()
        try? await Task.sleep(nanoseconds: UInt64(PocketRules.tick * 1_000_000_000))
      }
    }
  }

  private func stopPocket() {
    guard pocketOn else { return }
    pocketOn = false
    pocketWatch?.cancel()
    pocketWatch = nil
    invocations.stop()
    AudioRoute.pocket = false
    pocketWakeOnly = false
    pocketText = "off"
    // Listening goes on only if its own switch is on and the app is on screen.
    Task { await listenUpkeep() }
    Task { await pocketStatus.clear() }
    Log.info("pocket", "stopped", "")
  }

  /// "Start listening" from the Action Button or a Shortcut, without unlocking the phone.
  func pocketWake() {
    guard flags.pocketMode else {
      controlNote = "Pocket mode: its switch is off in Settings > Controls."
      return
    }
    if !pocketOn { startPocket() }
    Task {
      await pocketUpkeep()
      listenOnce()
    }
  }

  /// Runs every few seconds while pocket mode is on. Everything here is safe to repeat.
  private func pocketUpkeep() async {
    guard pocketOn, !pocketBusy else { return }
    pocketBusy = true
    defer { pocketBusy = false }
    let now = Date()
    // A long gap between two runs means iOS had suspended the app.
    let gap = now.timeIntervalSince(pocketTick)
    pocketTick = now
    if PocketRules.wasSuspended(gap: gap) {
      pocketLost = true
      Log.error("pocket", "was_suspended", "\(Int(gap)) s")
    }

    // The microphone. UI tests run without it: the simulator has no on-device recogniser,
    // and its permission prompts would block the test.
    var listening = listener.healthy
    if !micPaused, !options.uiTesting {
      if !listener.running { pocketLost = pocketLost || pocketWasListening }
      await listenUpkeep()
      listening = listener.healthy
      pocketWasListening = pocketWasListening || listening
    }

    // The battery. Under 20% everything but the wake word is let go.
    let level = UIDevice.current.batteryLevel
    let wakeOnly = PocketRules.wakeWordOnly(battery: level, already: pocketWakeOnly)
    if wakeOnly != pocketWakeOnly {
      pocketWakeOnly = wakeOnly
      Log.info("pocket", wakeOnly ? "wake_word_only" : "all_inputs_back", "battery \(Int(level * 100))%")
      if wakeOnly {
        stopCamera("the phone's battery is under 20%", force: true)
        controls.detach()
        glasses.closeStream()
        if !silent, !micPaused { speaker.say("Battery low. Only the wake word is on.") }
      }
    }
    logPocketDrain(level: level, now: now)

    // The glasses: buttons, touchpad and head movement are attached again after a drop.
    var glassesOK = true
    if !wakeOnly, flags.inputs || flags.headGestures, selectedSource == .mockGlasses || selectedSource == .glasses {
      if !controls.healthy(for: flags, needs: inputNeeds) {
        pocketLost = pocketLost || pocketHadGlasses
        await armControls()
      }
      glassesOK = controls.healthy(for: flags, needs: inputNeeds)
      pocketHadGlasses = pocketHadGlasses || glassesOK
    }
    invocations.startIfPossible()

    // Back after a drop or a suspension: say so, once.
    let ready = glassesOK && (listening || micPaused || options.uiTesting)
    if pocketLost, ready {
      pocketLost = false
      pocketReturns += 1
      Log.info("pocket", "back", "")
      if !micPaused {
        if silent { buzz(1) } else { speaker.say("Sidekick is back") }
      }
    }

    let state: String
    if micPaused {
      state = "Paused"
    } else if !listening {
      state = options.uiTesting ? "On (no microphone in tests)" : "Not listening: \(listenWhy.isEmpty ? "starting" : listenWhy)"
    } else if wakeOnly {
      state = "Listening for \u{201C}Sidekick\u{201D} only (battery low)"
    } else {
      state = "Listening"
    }
    if pocketText != state { pocketText = state }
    if !options.uiTesting { await pocketStatus.show("Sidekick: \(state)") }
  }

  /// Every ten minutes on battery: how fast the phone's battery is going, in the log and on
  /// the Status tab. Charging starts the measurement again.
  private func logPocketDrain(level: Float, now: Date) {
    guard UIDevice.current.batteryState == .unplugged, pocketBattery.0 >= 0 else {
      pocketBattery = (level, now)
      return
    }
    let seconds = now.timeIntervalSince(pocketBattery.1)
    guard now.timeIntervalSince(pocketDrainLogged) >= 600,
      let rate = PocketRules.drainPerHour(from: pocketBattery.0, to: level, seconds: seconds)
    else { return }
    pocketDrainLogged = now
    pocketDrain = String(format: "%.1f%% an hour over %d min", rate, Int(seconds / 60))
    Log.info(
      "pocket", "battery", pocketDrain,
      ["from": "\(Int(pocketBattery.0 * 100))", "to": "\(Int(level * 100))", "listening": "\(listener.healthy)"])
  }

  // MARK: The glasses check

  private(set) lazy var glassesCheck = GlassesCheck(model: self)
  private var checkWaiter: ((String) -> Bool)?
  private let checkHeard = Pending<String>()

  var checkIsUITest: Bool { options.uiTesting }

  /// A word or two that is not a command: not a short command, not an answer Sidekick is
  /// waiting for, and no keyword rule from the PC ("weather", "read this", "quiz me").
  private func isFragment(_ text: String) -> Bool {
    guard ListeningRules.isFragment(text, awaitingAnswer: awaitingReply) else { return false }
    if let rules = photoRules?.rules, rules.contains(where: { PhotoRules.matches($0.pattern, text) }) { return false }
    return true
  }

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

  /// The glasses controls are connected for the switches that are on.
  var controlsAttached: Bool { controls.healthy(for: flags, needs: inputNeeds) }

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
    _ = await speakerQuiet.wait(upTo: 20, for: "the glasses check's sentence to end")
  }

  /// The glasses check waits for its sentence to be said: resolved by `speaker.onSpeaking`.
  private let speakerQuiet = Pending<Bool>()
  /// The glasses check waits for a switch it turned on to connect its controls.
  private let controlsReady = Pending<Bool>()

  /// Waits until the controls for the switches that are on are connected, up to `seconds`.
  func checkWaitForControls(_ seconds: Double) async -> Bool {
    await armControls()
    if controlsAttached { return true }
    return await controlsReady.wait(upTo: seconds, for: "the glasses controls to connect") ?? false
  }

  /// Waits for a glasses input that `matches`, which is then not acted on. Nil after `seconds`.
  func checkWaitForInput(_ seconds: Double, matches: @escaping (String) -> Bool) async -> String? {
    checkWaiter = { [weak self] input in
      guard matches(input) else { return false }
      self?.checkHeard.resolve(input)
      return true
    }
    let heard = await checkHeard.wait(upTo: seconds, for: "an input in the glasses check")
    checkWaiter = nil
    return heard
  }

  // MARK: Listening (SPEC sections 3 and 6)

  private func setUpListening() {
    // A launch in the background (an App Intent, a finished upload) must not start the
    // microphone: outside pocket mode it runs only while Sidekick is on screen.
    appActive = UIApplication.shared.applicationState == .active
    listeningOn = ListeningSettings.isOn(uiTesting: options.uiTesting)
    listener.onCommand = { [weak self] words, lastWord, woken in
      self?.heardCommand(words, lastWord: lastWord, woken: woken)
    }
    listener.onWake = { [weak self] in
      self?.hearing = true
      self?.playEarcon("listening")
    }
    listener.onLive = { [weak self] words in
      guard let self else { return }
      if self.liveWords != words { self.liveWords = words }
      if words.isEmpty, !self.holding { self.hearing = false }
    }
    watchMicrophone()
    // UI tests have no microphone. They hand in what was "heard", one piece per line.
    if options.uiTesting, let heard = ProcessInfo.processInfo.environment["SIDEKICK_HEARD"] {
      for line in heard.split(separator: "|") { listener.inject(String(line)) }
    }
    listenWatch = Task { [weak self] in
      while !Task.isCancelled {
        await self?.listenUpkeep()
        try? await Task.sleep(nanoseconds: 2_000_000_000)
      }
    }
  }

  /// iOS ends an interruption (a call, Siri, another app) or the route changes (glasses
  /// connect): the microphone is tried again now instead of at the next backoff step.
  private func watchMicrophone() {
    let center = NotificationCenter.default
    let retry: (Notification) -> Void = { [weak self] note in
      if note.name == AVAudioSession.interruptionNotification {
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
      }
      if note.name == AVAudioSession.routeChangeNotification {
        // A device came or went. Sidekick's own category changes (a reply, the listener
        // starting) are not a reason to skip the schedule.
        let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
        let reasons: [AVAudioSession.RouteChangeReason] = [.newDeviceAvailable, .oldDeviceUnavailable, .wakeFromSleep]
        guard let raw, reasons.map(\.rawValue).contains(raw) else { return }
      }
      Task { @MainActor in
        guard let self, !self.listener.running else { return }
        self.micRetry.retryNow()
        await self.listenUpkeep()
      }
    }
    micObservers = [
      center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main, using: retry),
      center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main, using: retry),
      center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: retry),
    ]
  }

  /// The microphone is on while listening is switched on (or pocket mode is), nothing is
  /// paused, and the app is on screen or pocket mode keeps it going. Safe to repeat.
  private func listenUpkeep() async {
    func wanted() -> Bool {
      (listeningOn || pocketOn) && !micPaused && !options.uiTesting && (appActive || pocketOn)
        // The talk button's own recogniser has the microphone: wait until it lets go. A hold
        // through the listener (`holding`) is the listener's own and never stops it.
        && (talkStart == nil || holding) && !talk.isListening
    }
    if wanted() {
      if listener.running, !listener.healthy { listener.recover() }
      if !listener.running, !listenStarting, micRetry.due(now: Date()) {
        listenStarting = true
        let why = await listener.start() ?? ""
        listenStarting = false
        let now = Date()
        if why.isEmpty {
          listenWhy = ""
          if let outage = micRetry.succeeded(now: now) {
            Log.info("listen", "microphone_back", "after \(outage.seconds) s", ["tries": "\(outage.tries)"])
            if micAskedForTime, !busy { BackgroundTime.end() }
            micAskedForTime = false
          }
        } else {
          // One error per outage; the retries are counted, not logged one by one.
          let first = micRetry.failed(now: now)
          if first || why != listenWhy {
            Log.error("listen", "start_failed", why, ["retry_in": "\(Int(micRetry.next.timeIntervalSince(now)))"])
          }
          listenWhy = why
          // Locked in a pocket: ask iOS for time to retry, so it does not suspend the app at once.
          // Not while a command is finishing: begin() would end that command's own time.
          if pocketOn, !appActive, !busy, !micAskedForTime {
            BackgroundTime.begin()
            micAskedForTime = true
          }
        }
        // Paused or switched off while starting: off again at once.
        if !wanted() { listener.stop() }
      }
    } else if listener.running {
      listener.stop()
    }
    refreshListening()
  }

  private func refreshListening() {
    let now = Date()
    let words = listener.words(now: now)
    let seconds = listener.seconds(now: now)
    if heardWords != words { heardWords = words }
    if heardSeconds != seconds { heardSeconds = seconds }
    let live = listener.healthy
    if listeningLive != live { listeningLive = live }
    if !listener.running {
      if hearing { hearing = false }
      if !liveWords.isEmpty { liveWords = "" }
    }
    let text: String
    if micPaused {
      text = "Paused until you resume"
    } else if !listeningOn, !pocketOn {
      text = "Off"
    } else if options.uiTesting {
      text = "Off in tests (no microphone)"
    } else if live {
      text = "Listening"
    } else if !appActive, !pocketOn {
      text = "Stopped while Sidekick is in the background"
    } else {
      text = listenWhy.isEmpty ? "Starting" : "Not listening: \(listenWhy)"
    }
    if listeningText != text { listeningText = text }
    let engine = listener.kind?.rawValue ?? "none"
    if listeningEngine != engine { listeningEngine = engine }
    if listeningModel != listener.model { listeningModel = listener.model }
  }

  /// A command heard by the listener: after the wake word, or after a button armed it.
  private func heardCommand(_ words: String, lastWord: Date, woken: Bool) {
    guard !micPaused else { return }
    // "Sidekick, pause" is handled here: the microphone goes off until "resume".
    if let pause = ListeningRules.pauseCommand(words) {
      if pause { setPaused(true) }
      return
    }
    // A word or two overheard ("game", "or") is not a command. Dropped without a sound.
    if isFragment(words) {
      Log.info("listen", "fragment_ignored", "\(words.count) characters")
      return
    }
    guard !busy else {
      // One command at a time. Said, so a "save that" is not lost without a word.
      Log.info("listen", "busy_dropped", "\(words.count) characters")
      if silent { buzz(2) } else { speaker.say("Still working on the last one. Say it again in a moment.") }
      return
    }
    Log.info("listen", woken ? "wake_command" : "armed_command", "\(words.count) characters")
    let timer = CommandTimer()
    timer.kind = woken ? "wake word" : "gesture"
    timer.leadMs = max(0, Int(Date().timeIntervalSince(lastWord) * 1000))
    if !silent { playEarcon("release") }
    Task { await send(words, timer: timer) }
  }

  /// The phone's share of a command that reached the backend, for the Status tab.
  private func recordLatency(_ timer: CommandTimer?) {
    guard let timer,
      let record = LatencyRecord.make(
        id: timer.id, at: Date(), kind: timer.kind, marks: timer.marks, serverMs: timer.serverMs, leadMs: timer.leadMs,
        split: timer.serverSplit)
    else { return }
    latency = LatencyLog.adding(record, to: latency)
    LatencyLog.save(latency)
  }

  // MARK: Camera on (SPEC section 3)

  private var cameraSeconds: Double { CameraOnRules.seconds(controlsBundle?.mapping.camera_seconds) }

  /// The watcher exists while hand signs or "camera on" need it. In "camera on" a sign can
  /// count more than once.
  private func armWatcher() {
    if flags.handSigns || cameraOn {
      if watcher == nil {
        watcher = HandSignWatcher { [weak self] sign, reading in
          Task { @MainActor in self?.signSeen(sign, reading) }
        }
      }
      watcher?.arm(holdSeconds: controlsBundle?.mapping.hold_seconds ?? 0.5, repeats: cameraOn)
    } else {
      watcher?.disarm()
      watcher = nil
    }
    glasses.handSigns = watcher
  }

  /// The first time the "Camera on" switch is turned on, the capture button's short press is
  /// given to it, if it still has its factory setting. After that the Controls screen decides.
  private func assignCameraButtonOnce() {
    let key = "cameraOn.assigned"
    guard flags.cameraOn, !options.uiTesting, !UserDefaults.standard.bool(forKey: key),
      let mapping = controlsBundle?.mapping
    else { return }
    UserDefaults.standard.set(true, forKey: key)
    guard mapping.binding("capture_short", .idle).action == "mode:ask" else { return }
    editBinding("capture_short", .idle) {
      $0.on = true
      $0.action = "camera_toggle"
    }
    controlNote = "Camera on: a short press of the capture button now starts and stops it. Change it below."
  }

  private func cameraBlocked() -> String? {
    UIDevice.current.isBatteryMonitoringEnabled = true
    return CameraOnRules.blocked(
      battery: UIDevice.current.batteryLevel, lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
      thermal: ProcessInfo.processInfo.thermalState)
  }

  func toggleCamera() {
    if cameraOn {
      stopCamera("you turned it off")
    } else {
      Task { await startCamera() }
    }
  }

  /// Turns the camera on so hand signs can be read. Only ever called because the wearer asked:
  /// a button, the Action Button, a chip or the words "camera on". Returns why it could not.
  @discardableResult
  func startCamera() async -> String? {
    guard !cameraOn, !cameraStarting else { return nil }
    func refuse(_ why: String) -> String {
      controlNote = "Camera on: \(why)."
      Log.info("camera_on", "refused", why)
      return why
    }
    guard flags.cameraOn else { return refuse("its switch is off in Settings > Controls") }
    guard !micPaused else { return refuse("Sidekick is paused") }
    if let why = cameraBlocked() { return refuse("not started, \(why)") }
    cameraStarting = true
    defer { cameraStarting = false }
    cameraOn = true
    armWatcher()
    do {
      switch selectedSource {
      case .mockGlasses:
        try await mockSource.prepareIfNeeded()
        try await glasses.openStream()
      case .glasses:
        try await glasses.openStream()
      case .phoneCamera, .testImage:
        guard let watcher else { throw CaptureError.failed("Hand signs could not be started.") }
        try await phoneFeed.start(watcher: watcher)
        cameraOnPhone = true
      }
    } catch {
      cameraOn = false
      armWatcher()
      return refuse(error.localizedDescription)
    }
    glasses.keepStreamOpen = !cameraOnPhone
    cameraDeadline = Date().addingTimeInterval(cameraSeconds)
    cameraLeft = Int(cameraSeconds)
    playEarcon("camera_on")
    controlNote = "Camera on for hand signs."
    Log.info("camera_on", "started", "\(Int(cameraSeconds)) s", ["source": selectedSource.rawValue])
    cameraTask = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 500_000_000)
        guard let self, self.cameraOn, !Task.isCancelled else { return }
        let left = self.cameraDeadline.timeIntervalSinceNow
        self.cameraLeft = max(0, Int(left.rounded(.up)))
        if let why = self.cameraBlocked() {
          self.stopCamera(why, force: true)
        } else if !self.cameraOnPhone, !self.glasses.isStreaming, !self.glasses.isRestartingStream, !self.busy {
          // Paused on the glasses, taken off, or ended by the glasses themselves.
          self.stopCamera("the glasses' camera stopped", force: true)
        } else if left <= 0, !self.busy {
          self.stopCamera("no hand sign for \(Int(self.cameraSeconds)) seconds")
        }
      }
    }
    return nil
  }

  /// Turns "camera on" off. `force` also closes the stream while a command is running.
  func stopCamera(_ why: String, force: Bool = false) {
    guard cameraOn else { return }
    cameraOn = false
    cameraLeft = 0
    cameraTask?.cancel()
    cameraTask = nil
    glasses.keepStreamOpen = false
    let phone = cameraOnPhone
    cameraOnPhone = false
    // No more frames are read from here on, whatever the camera itself is still doing.
    armWatcher()
    // The sound first, the camera after it. Stopping the camera at the same instant cut the
    // sound off (phone test, 2026-12-16). An open palm has also just made its own sound; the
    // two are played one after the other.
    playEarcon("camera_off")
    let tearDown = { [weak self] in
      guard let self, !self.cameraOn else { return }  // turned on again meanwhile
      if phone {
        self.phoneFeed.stop()
      } else if force || !self.busy {
        // A command that is taking its photo right now closes the stream itself when done.
        self.glasses.closeStream()
      }
    }
    // Privacy pause and safety stops do not wait for a sound.
    if force { tearDown() } else { earcons.afterSounds(tearDown) }
    controlNote = "Camera off: \(why)."
    Log.info("camera_on", "stopped", why)
  }

  /// "Photo to memory": keeps a photo on the backend without asking a model anything.
  private func keepPhoto() {
    Task {
      do {
        let photo = try await source(for: selectedSource).capturePhoto()
        guard let client else { throw CaptureError.failed("The backend isn't set up yet.") }
        let checked = try await FaceBlur.processOffMain(photo)
        try await client.sendFrame(checked.jpeg, labels: "gesture")
        if silent { buzz(1) } else { speaker.say("Saved the photo.") }
        Log.info("controls", "photo_kept", "\(checked.jpeg.count) bytes", ["faces_blurred": "\(checked.faces)"])
      } catch {
        controlNote = "Photo to memory failed. \(error.localizedDescription)"
        Log.error("controls", "photo_failed", error.localizedDescription)
        if silent { buzz(2) } else { speaker.say("I couldn't save the photo.") }
      }
    }
  }

  // MARK: Hand signs

  /// A hand sign was held in front of the camera. Frames only reach the watcher while the
  /// camera is running: for a photo, or because the wearer turned "camera on". Sidekick never
  /// switches the camera on by itself to look for a sign.
  private func signSeen(_ sign: HandSign, _ reading: HandReading) {
    guard flags.handSigns || cameraOn, !micPaused else { return }
    playEarcon(sign.rawValue)
    controls.show(sign.rawValue)
    if cameraOn {
      // Each sign gives the camera its full time again.
      cameraDeadline = Date().addingTimeInterval(cameraSeconds)
      // An open palm while idle is "camera off". While Sidekick is answering it keeps
      // whatever the mapping gives it (by default: stop talking).
      if sign == .openPalm, context == .idle {
        stopCamera("open palm")
        return
      }
    }
    handle(sign.rawValue, reading: reading)
  }

  private func playEarcon(_ name: String) {
    guard !micPaused else { return }
    earcons.play(name, volume: speechVolume)
  }

  /// Silent mode's replies: one buzz for yes or done, two for no or an error.
  private func buzz(_ times: Int) {
    Task {
      let generator = UIImpactFeedbackGenerator(style: .heavy)
      for index in 0..<times {
        if index > 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
        generator.impactOccurred()
      }
    }
  }

  func setPaused(_ paused: Bool) {
    guard paused != micPaused else { return }
    micPaused = paused
    if paused, talkStart != nil { talkReleased() }
    // "Pause" turns the microphone off, pocket mode included, until "resume".
    if paused {
      listener.stop()
      pocketWasListening = false
    }
    Task { await listenUpkeep() }
    if pocketOn { Task { await pocketUpkeep() } }
    if silent { buzz(1) } else { speaker.say(paused ? "Paused." : "Listening again.") }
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
    guard flags.headGestures, controls.healthy(for: flags, needs: inputNeeds) else {
      return "Head gestures aren't running. Turn the switch on and connect the glasses first."
    }
    guard let axis = await controls.learnAxis() else {
      return "I didn't see enough movement. Try again and keep going for the full four seconds."
    }
    if gesture == .nod { nodAxis = axis } else { shakeAxis = axis }
    return "Learned: a \(gesture == .nod ? "nod" : "head shake") moves the \(axis.rawValue) axis."
  }

  /// Settings: make the mock glasses do an input, to try the mapping without real glasses.
  func tryOnMock(_ input: String) async {
    guard selectedSource == .mockGlasses else {
      controlNote = "Set \"Photo from\" to Mock glasses first."
      return
    }
    await armControls()
    if input == "nod" || input == "shake" {
      // Watch for a few seconds, as after a reply.
      expectAnswer(awaitingReply, speechSeconds: 4)
    }
    if input == "touch_tap" {
      // The mock glasses pause on a tap only while their camera is running, so run it first.
      do {
        try await mockSource.prepareIfNeeded()
        try await glasses.openStream()
      } catch {
        controlNote = "The mock camera couldn't start. \(error.localizedDescription)"
        return
      }
    }
    if !mockSource.simulate(input, nodAxis: nodAxis, shakeAxis: shakeAxis) {
      controlNote = "\(controlsBundle?.title(input) ?? input): the mock glasses can't do this one."
    }
  }
}
