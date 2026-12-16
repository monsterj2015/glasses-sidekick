import AVFoundation
import Speech

/// Tells the speaker when one piece of speech has ended, so the next can start.
@MainActor
private final class PlaybackEnds: NSObject, AVAudioPlayerDelegate, AVSpeechSynthesizerDelegate {
  var finished: ((ObjectIdentifier) -> Void)?

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    let id = ObjectIdentifier(player)
    Task { @MainActor in self.finished?(id) }
  }

  nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
    let id = ObjectIdentifier(utterance)
    Task { @MainActor in self.finished?(id) }
  }
}

/// Plays replies. The backend makes the audio (Kokoro, on the PC); when there is none,
/// for example offline, the phone's own best voice speaks the text instead.
/// Sound comes from the phone speaker for now; routing to the glasses comes in Phase 3.
@MainActor
final class Speaker {
  /// Phrases the app says on its own. Their audio is fetched once per voice and kept.
  static let stockPhrases = ["On it", "I can't reach the backend. I'll send it when I can."]

  /// One piece of speech: the backend's audio, or just the words for the phone's own voice.
  struct Piece {
    var wav: Data?
    var text: String
    /// BCP 47 code when the words are not English, so the phone picks a voice for them.
    var lang: String? = nil
  }

  private let synth = AVSpeechSynthesizer()
  private var player: AVAudioPlayer?
  private let ends = PlaybackEnds()
  /// Pieces waiting for the one that is playing to end. A reply arrives a sentence at a time.
  private var waiting: [(player: AVAudioPlayer?, text: String, lang: String?)] = []
  /// The piece that is playing now.
  private var current: ObjectIdentifier?
  private var currentText = ""
  private var whenQuiet: (() -> Void)?
  /// Told whenever speech starts or stops, so the screen can offer "interrupt".
  var onSpeaking: ((Bool) -> Void)?

  init() {
    synth.delegate = ends
    ends.finished = { [weak self] id in self?.ended(id) }
  }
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
  private var lastReply: [Piece] = []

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

  /// A voice on this phone for another language: the exact region, else any region of it.
  static func voice(for lang: String) -> AVSpeechSynthesisVoice? {
    if let exact = AVSpeechSynthesisVoice(language: lang) { return exact }
    let family = lang.split(separator: "-").first.map(String.init) ?? lang
    return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(family + "-") }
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
    waiting.removeAll()
    whenQuiet = nil
    current = nil
    player?.stop()
    player = nil
    if synth.isSpeaking { synth.stopSpeaking(at: .immediate) }
    onSpeaking?(false)
  }

  var isQuiet: Bool { current == nil && waiting.isEmpty }

  /// Roughly how many seconds of speech are still to come.
  var remaining: TimeInterval {
    var seconds = 0.0
    if let player, current != nil {
      seconds += max(0, player.duration - player.currentTime)
    } else if current != nil {
      seconds += Self.guess(currentText)
    }
    for piece in waiting { seconds += piece.player?.duration ?? Self.guess(piece.text) }
    return seconds
  }

  /// The phone's own voice says about 15 characters a second at the default rate.
  private static func guess(_ text: String) -> TimeInterval { Double(text.count) / 15 }

  /// Plays the backend's audio, or speaks the text with the phone's voice when there is none.
  /// Anything being said is cut off. Returns roughly how long it will take, in seconds.
  @discardableResult
  func play(_ wav: Data?, text: String, remember: Bool = false, lang: String? = nil) -> TimeInterval {
    stop()
    if remember { lastReply = [Piece(wav: wav, text: text, lang: lang)] }
    return enqueue(wav, text: text, lang: lang)
  }

  /// Says this after whatever is being said now, or at once if nothing is. A streamed reply
  /// is played this way, one sentence after another with no gap for the next to be made.
  /// Returns roughly how long this piece lasts, in seconds.
  @discardableResult
  func enqueue(_ wav: Data?, text: String, lang: String? = nil) -> TimeInterval {
    let made = wav.flatMap { try? AVAudioPlayer(data: $0) }
    made?.prepareToPlay()
    if isQuiet {
      activate()
      return start(made, text, lang)
    }
    waiting.append((made, text, lang))
    return made?.duration ?? Self.guess(text)
  }

  private func start(_ made: AVAudioPlayer?, _ text: String, _ lang: String? = nil) -> TimeInterval {
    onSpeaking?(true)
    if let made {
      made.volume = volume
      made.delegate = ends
      if made.play() {
        player = made
        current = ObjectIdentifier(made)
        currentText = text
        return made.duration
      }
    }
    player = nil
    guard !text.isEmpty else {
      current = nil
      next()
      return 0
    }
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = lang.flatMap(Self.voice(for:)) ?? Self.bestBuiltInVoice()
    utterance.volume = volume
    current = ObjectIdentifier(utterance)
    currentText = text
    synth.speak(utterance)
    return Self.guess(text)
  }

  /// A piece ended. Ends of pieces that were cut off are ignored.
  private func ended(_ id: ObjectIdentifier) {
    guard id == current else { return }
    current = nil
    player = nil
    next()
  }

  private func next() {
    if waiting.isEmpty {
      let done = whenQuiet
      whenQuiet = nil
      onSpeaking?(false)
      done?()
      return
    }
    let piece = waiting.removeFirst()
    _ = start(piece.player, piece.text, piece.lang)
  }

  /// Runs `done` once everything queued has been said, or now if nothing is being said.
  /// It is dropped, not run, if the speech is cut off first.
  func afterSpeech(_ done: @escaping () -> Void) {
    if isQuiet { done() } else { whenQuiet = done }
  }

  /// Keeps a reply for "repeat" without saying it now.
  func remember(_ pieces: [Piece]) {
    lastReply = pieces
  }

  /// Says the last reply again. Returns false if there is none yet.
  func repeatLast() -> Bool {
    guard !lastReply.isEmpty else { return false }
    stop()
    for piece in lastReply { enqueue(piece.wav, text: piece.text, lang: piece.lang) }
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
  private var settled = false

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
    settled = false

    let input = engine.inputNode
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      request.append(buffer)
    }
    engine.prepare()
    try engine.start()
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString
      let last = result?.isFinal == true || error != nil
      Task { @MainActor in
        if let text {
          self?.latest = text
          self?.partial = text
        }
        if last { self?.settled = true }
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
    // Wait for the recognizer to settle on its final words: usually a fraction of a second,
    // and never more than 0.7 s.
    var waited = 0
    while !settled, waited < 700 {
      try? await Task.sleep(nanoseconds: 50_000_000)
      waited += 50
    }
    task?.cancel()
    task = nil
    request = nil
    isListening = false
    partial = ""
    return latest.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
