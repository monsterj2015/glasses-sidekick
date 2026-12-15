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
  func play(_ wav: Data?, text: String) {
    stop()
    activate()
    if let wav, let made = try? AVAudioPlayer(data: wav), made.play() {
      player = made
      return
    }
    guard !text.isEmpty else { return }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = Self.bestBuiltInVoice()
    synth.speak(utterance)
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
