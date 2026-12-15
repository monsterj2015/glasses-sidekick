import AVFoundation
import Speech

/// Plays replies. The backend makes the audio (Kokoro, on the PC); when there is none,
/// for example offline, the phone's own best voice speaks the text instead.
/// Sound comes from the phone speaker for now; routing to the glasses comes in Phase 3.
@MainActor
final class Speaker {
  /// Phrases the app says on its own. Their audio is fetched once per voice and kept.
  static let stockPhrases = ["On it", "I can't reach the backend. I'll send it when I can."]

  private let synth = AVSpeechSynthesizer()
  private var player: AVAudioPlayer?
  /// The backend voice in use, which names the folder of kept phrases.
  var voice = ""
  /// How loud Sidekick's own speech is, 0.1 to 1. This scales Sidekick's audio only; the
  /// system volume of the phone and the glasses is left alone.
  var volume: Float = SpeechVolume.load() {
    didSet {
      volume = SpeechVolume.clamp(volume)
      UserDefaults.standard.set(volume, forKey: SpeechVolume.key)
      player?.volume = volume
    }
  }
  /// The last reply, kept in memory so it can be said again.
  private var lastReply: (wav: Data?, text: String)?

  /// The best US English voice on this phone: Premium, then Enhanced, then the system default.
  /// Better voices are a free download in the iPhone's Settings.
  static func bestBuiltInVoice() -> AVSpeechSynthesisVoice? {
    func rank(_ voice: AVSpeechSynthesisVoice) -> Int {
      switch voice.quality {
      case .premium: return 2
      case .enhanced: return 1
      default: return 0
      }
    }
    let best = AVSpeechSynthesisVoice.speechVoices()
      .filter { $0.language == "en-US" && rank($0) > 0 }
      .max { rank($0) < rank($1) }
    return best ?? AVSpeechSynthesisVoice(language: "en-US")
  }

  static var builtInVoiceName: String {
    guard let voice = bestBuiltInVoice() else { return "none" }
    switch voice.quality {
    case .premium: return "\(voice.name) (Premium)"
    case .enhanced: return "\(voice.name) (Enhanced)"
    default: return "\(voice.name) (standard)"
    }
  }

  private func activate() {
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
    try? session.setActive(true)
  }

  func stop() {
    player?.stop()
    player = nil
    if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
  }

  /// Plays the backend's audio, or speaks the text with the phone's voice when there is none.
  /// Returns roughly how long it will take, in seconds.
  @discardableResult
  func play(_ wav: Data?, text: String, remember: Bool = false) -> TimeInterval {
    stop()
    activate()
    if remember { lastReply = (wav, text) }
    if let wav, let made = try? AVAudioPlayer(data: wav) {
      made.volume = volume
      if made.play() {
        player = made
        return made.duration
      }
    }
    guard !text.isEmpty else { return 0 }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = Self.bestBuiltInVoice()
    utterance.volume = volume
    synth.speak(utterance)
    // About 15 characters a second at the default rate.
    return Double(text.count) / 15
  }

  /// Keeps a reply for "repeat" without saying it now (silent mode).
  func remember(_ wav: Data?, text: String) {
    lastReply = (wav, text)
  }

  /// Says the last reply again. Returns false if there is none yet.
  func repeatLast() -> Bool {
    guard let lastReply else { return false }
    play(lastReply.wav, text: lastReply.text)
    return true
  }

  /// Says something the app decided on its own, using kept backend audio if there is any.
  func say(_ text: String) {
    play(PhraseCache.load(text, voice: voice), text: text)
  }
}

/// Backend-made audio for the app's own fixed phrases, kept on disk per voice.
enum PhraseCache {
  private static var folder: URL {
    FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("phrases")
  }

  /// A file name that is the same on every launch (Swift's own hashes are not).
  static func fileName(_ text: String, voice: String) -> String {
    var hash: UInt64 = 5381
    for byte in "\(voice)|\(text)".utf8 { hash = (hash &* 33) ^ UInt64(byte) }
    return String(hash, radix: 16) + ".wav"
  }

  static func load(_ text: String, voice: String) -> Data? {
    guard !voice.isEmpty else { return nil }
    return try? Data(contentsOf: folder.appendingPathComponent(fileName(text, voice: voice)))
  }

  static func store(_ wav: Data, text: String, voice: String) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try? wav.write(to: folder.appendingPathComponent(fileName(text, voice: voice)), options: .atomic)
  }
}

/// Push-to-talk: listens only while the button is held, and transcribes on the phone.
/// Audio is never stored, and it is never sent anywhere: recognition is on-device only.
@MainActor
final class PushToTalk: ObservableObject {
  @Published private(set) var isListening = false
  @Published private(set) var partial = ""

  enum TalkError: LocalizedError {
    case notAllowed(String)
    case unavailable

    var errorDescription: String? {
      switch self {
      case .notAllowed(let what): return "\(what) access is off. Turn it on in Settings > Sidekick."
      case .unavailable: return "On-device speech recognition isn't available on this phone right now."
      }
    }
  }

  private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private let engine = AVAudioEngine()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var latest = ""

  func start() async throws {
    guard !isListening else { return }
    let speechOK = await withCheckedContinuation { cont in
      SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
    }
    guard speechOK else { throw TalkError.notAllowed("Speech recognition") }
    guard await AVAudioApplication.requestRecordPermission() else { throw TalkError.notAllowed("Microphone") }
    // On-device only: if the phone can't do that, refuse instead of sending audio to a server.
    guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      throw TalkError.unavailable
    }

    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
    try session.setActive(true)

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    self.request = request
    latest = ""
    partial = ""

    let input = engine.inputNode
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      request.append(buffer)
    }
    engine.prepare()
    try engine.start()
    task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
      guard let text = result?.bestTranscription.formattedString else { return }
      Task { @MainActor in
        self?.latest = text
        self?.partial = text
      }
    }
    isListening = true
  }

  /// Stops listening and returns what was heard.
  func stop() async -> String {
    guard isListening else { return "" }
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    // Give the recognizer a moment to settle on its final words.
    try? await Task.sleep(nanoseconds: 700_000_000)
    task?.cancel()
    task = nil
    request = nil
    isListening = false
    partial = ""
    return latest.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
