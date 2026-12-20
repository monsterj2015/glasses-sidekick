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
  private var whenQuiet = Waiters()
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

  /// The phone voice for English replies: the one picked in Settings if it is still installed,
  /// else the best installed one (see `automaticVoice`).
  static func bestBuiltInVoice() -> AVSpeechSynthesisVoice? {
    let chosen = UserDefaults.standard.string(forKey: LocalVoice.key) ?? ""
    if !chosen.isEmpty, let voice = AVSpeechSynthesisVoice(identifier: chosen) { return voice }
    return automaticVoice()
  }

  /// The best English voice on this phone: Premium, then Enhanced, in the phone's own English
  /// first, else the system default for that English. Better voices are a free download in
  /// the iPhone's Settings.
  static func automaticVoice() -> AVSpeechSynthesisVoice? {
    let preferred = LocalVoice.preferredLanguage()
    if let best = LocalVoice.automatic(LocalVoice.installed(), preferred: preferred),
      let voice = AVSpeechSynthesisVoice(identifier: best.id)
    {
      return voice
    }
    return AVSpeechSynthesisVoice(language: preferred) ?? AVSpeechSynthesisVoice(language: "en-US")
  }

  /// What the Settings preview says.
  static let previewLine = "Hi, this is how I sound."
  /// How long a local answer waits for the PC's voice before the phone speaks it itself.
  /// Tuned from the PC (Tuning.pc_voice_wait_s).
  static var pcVoiceWait: TimeInterval { TuningStore.current.pc_voice_wait_s }
  /// Counts `stop()` calls, so a local answer that was waiting for the PC is dropped when
  /// something else was said or stopped in the meantime.
  private(set) var stops = 0

  /// A voice on this phone for another language: the exact region, else any region of it.
  static func voice(for lang: String) -> AVSpeechSynthesisVoice? {
    if let exact = AVSpeechSynthesisVoice(language: lang) { return exact }
    let family = lang.split(separator: "-").first.map(String.init) ?? lang
    return AVSpeechSynthesisVoice.speechVoices().first { $0.language.hasPrefix(family + "-") }
  }

  static var builtInVoiceName: String {
    guard let voice = bestBuiltInVoice() else { return "none" }
    // For the logs and the voice hint. iOS already writes the quality into a better voice's
    // name ("Lee (Premium)"), so it is taken off before the mark is added once.
    let name = DisplayNames.voice(voice.name)
    switch voice.quality {
    case .premium: return "\(name) (Premium)"
    case .enhanced: return "\(name) (Enhanced)"
    default: return "\(name) (standard)"
    }
  }

  private func activate() {
    try? AudioRoute.apply(mode: .default)
  }

  func stop() {
    stops += 1
    waiting.removeAll()
    whenQuiet.drop()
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
      let done = whenQuiet.take()
      onSpeaking?(false)
      for each in done { each() }
      return
    }
    let piece = waiting.removeFirst()
    _ = start(piece.player, piece.text, piece.lang)
  }

  /// Runs `done` once everything queued has been said, or now if nothing is being said.
  /// It is dropped, not run, if the speech is cut off first.
  func afterSpeech(_ done: @escaping () -> Void) {
    if isQuiet { done() } else { whenQuiet.add(done) }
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

  /// Says `pieces` one after another from kept audio in the PC's voice (the time, in
  /// `StockPhrases.timePieces`). False, and nothing said, when any piece is missing, so the
  /// caller speaks the whole sentence another way. Anything being said is cut off.
  @discardableResult
  func sayKept(_ pieces: [String], remember: Bool = false) -> Bool {
    let clips = pieces.map { PhraseCache.load($0, voice: voice) }
    guard !pieces.isEmpty, clips.allSatisfy({ $0 != nil }) else { return false }
    stop()
    if remember { lastReply = zip(clips, pieces).map { Piece(wav: $0, text: $1) } }
    for (clip, text) in zip(clips, pieces) { enqueue(clip, text: text) }
    return true
  }

  /// Says an answer the phone worked out itself (the time, a saved note) in the PC's voice when
  /// the PC answers within `pcVoiceWait`, else at once in the phone's chosen voice. `fetch`
  /// asks the PC for the audio (POST /v1/speak) and returns nil on any failure; it runs off
  /// the main actor and is abandoned, and cancelled, after the wait. Kept audio for the app's
  /// own phrases is used without asking; when the PC does not answer, `pieces` (the time's
  /// kept clips) are said in its voice before the phone's voice is used. Anything being said is
  /// cut off, as with `play`. Returns roughly how long it will take, or 0 if it was dropped
  /// because something else was said or stopped while waiting for the PC.
  @discardableResult
  func speakLocal(
    _ text: String, remember: Bool = false, pieces: [String]? = nil,
    fetch: @escaping @Sendable (String) async -> Data?
  ) async -> TimeInterval {
    let mark = stops
    var wav = PhraseCache.load(text, voice: voice)
    if wav == nil, !voice.isEmpty, !text.isEmpty {
      wav = await Deadline.first(within: Self.pcVoiceWait) { await fetch(text) }
    }
    guard mark == stops else { return 0 }
    if wav == nil, let pieces, sayKept(pieces, remember: remember) { return remaining }
    return play(wav, text: text, remember: remember)
  }

  /// Says the preview line with an installed phone voice. An empty or missing identifier
  /// previews the automatic choice.
  func preview(voiceID: String) {
    stop()
    activate()
    let utterance = AVSpeechUtterance(string: Self.previewLine)
    utterance.voice = (voiceID.isEmpty ? nil : AVSpeechSynthesisVoice(identifier: voiceID)) ?? Self.automaticVoice()
    utterance.volume = volume
    onSpeaking?(true)
    current = ObjectIdentifier(utterance)
    currentText = Self.previewLine
    synth.speak(utterance)
  }
}

/// Waits for some work, but not for long. Pure enough to be unit tested.
enum Deadline {
  /// The work's result if it comes within `seconds`, else nil. Returns at the deadline even if
  /// the work ignores cancellation; the work is cancelled then.
  static func first<T: Sendable>(
    within seconds: TimeInterval, _ work: @escaping @Sendable () async -> T?
  ) async -> T? {
    let gate = OnceGate()
    return await withCheckedContinuation { (done: CheckedContinuation<T?, Never>) in
      let job = Task {
        let value = await work()
        if gate.open() { done.resume(returning: value) }
      }
      Task {
        try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
        if gate.open() {
          job.cancel()
          done.resume(returning: nil)
        }
      }
    }
  }
}

/// Lets exactly one of several callers through.
private final class OnceGate: @unchecked Sendable {
  private let lock = NSLock()
  private var used = false

  /// True for the first caller only.
  func open() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !used else { return false }
    used = true
    return true
  }
}

/// An installed phone voice, as the Settings picker lists it. Built from AVSpeechSynthesisVoice
/// or from plain values in tests.
struct LocalVoice: Identifiable, Equatable, Sendable {
  /// The voice picked in Settings, by identifier. Empty is automatic.
  static let key = "voice.local"

  let id: String
  let name: String
  let language: String
  /// 0 standard, 1 enhanced, 2 premium.
  let quality: Int

  init(id: String, name: String, language: String, quality: Int) {
    self.id = id
    self.name = name
    self.language = language
    self.quality = quality
  }

  init(_ voice: AVSpeechSynthesisVoice) {
    self.init(id: voice.identifier, name: voice.name, language: voice.language, quality: Self.rank(voice.quality))
  }

  static func rank(_ quality: AVSpeechSynthesisVoiceQuality) -> Int {
    switch quality {
    case .premium: return 2
    case .enhanced: return 1
    default: return 0
    }
  }

  var qualityLabel: String {
    switch quality {
    case 2: return "Premium"
    case 1: return "Enhanced"
    default: return "Standard"
    }
  }

  /// "Ava (en-US, Premium)".
  var title: String { "\(name) (\(language), \(qualityLabel))" }

  /// Joke voices (Bells, Bubbles...) and the old Eloquence ones are never offered.
  static func isNovelty(_ id: String) -> Bool {
    id.hasPrefix("com.apple.speech.synthesis.voice.") || id.contains(".eloquence.")
  }

  /// Every voice installed on the phone.
  static func installed() -> [LocalVoice] {
    AVSpeechSynthesisVoice.speechVoices().map { LocalVoice($0) }
  }

  /// The phone's own English, such as "en-GB"; "en-US" when the phone is not set to English or
  /// names no region.
  static func preferredLanguage(_ languages: [String] = Locale.preferredLanguages) -> String {
    guard let english = languages.first(where: { $0.lowercased().hasPrefix("en") }) else { return "en-US" }
    let parts = english.split(separator: "-").map(String.init)
    guard parts.count >= 2, let region = parts.last, region.count == 2 else { return "en-US" }
    return "en-\(region.uppercased())"
  }

  /// English voices for the picker, best first: Enhanced or Premium in the phone's own English,
  /// then Enhanced or Premium in other English, then standard ones; by name within each.
  static func choices(_ voices: [LocalVoice], preferred: String) -> [LocalVoice] {
    let english = voices.filter { $0.language.lowercased().hasPrefix("en") && !isNovelty($0.id) }
    func key(_ voice: LocalVoice) -> (Int, Int, Int) {
      let good = voice.quality > 0 ? 1 : 0
      let home = voice.language.caseInsensitiveCompare(preferred) == .orderedSame ? 1 : 0
      return (good, home, voice.quality)
    }
    return english.sorted { a, b in
      let ka = key(a)
      let kb = key(b)
      if ka != kb { return ka > kb }
      return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
    }
  }

  /// The best Enhanced or Premium English voice, or nil when only standard ones are installed
  /// (the system default for the phone's English is used then).
  static func automatic(_ voices: [LocalVoice], preferred: String) -> LocalVoice? {
    choices(voices, preferred: preferred).first { $0.quality > 0 }
  }

  /// True when no Enhanced or Premium English voice is installed, so Settings shows how to get one.
  static func needsTip(_ voices: [LocalVoice]) -> Bool {
    automatic(voices, preferred: "en-US") == nil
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

  /// Whether the clip is on disk, without reading it.
  static func has(_ text: String, voice: String) -> Bool {
    !voice.isEmpty && FileManager.default.fileExists(atPath: folder.appendingPathComponent(fileName(text, voice: voice)).path)
  }

  static func remove(_ text: String, voice: String) {
    // Ignored error: a clip that is already gone is what was wanted.
    try? FileManager.default.removeItem(at: folder.appendingPathComponent(fileName(text, voice: voice)))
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

  /// Made when the button is first held and let go of by `release()`: this is the fallback
  /// for when the listener (which has its own recogniser) is not running.
  private var recognizer: SFSpeechRecognizer?
  private var engine: AVAudioEngine?
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var latest = ""
  private var isSettled = false
  /// Resolved when the recogniser gives its final words (or an error).
  private let settled = Pending<Bool>()
  /// When the recogniser was made: a new one is cold for a while (HoldCatchUp).
  private var madeAt = Date.distantPast

  /// Lets go of the recogniser and the audio engine while the button is not held: the app
  /// is in the background, or iOS warned about memory. They are made again on the next hold.
  func release() {
    guard !isListening else { return }
    engine = nil
    recognizer = nil
  }

  func start() async throws {
    guard !isListening else { return }
    let speechOK = await withCheckedContinuation { cont in
      SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
    }
    guard speechOK else { throw TalkError.notAllowed("Speech recognition") }
    guard await AVAudioApplication.requestRecordPermission() else { throw TalkError.notAllowed("Microphone") }
    // On-device only: if the phone can't do that, refuse instead of sending audio to a server.
    if self.recognizer == nil {
      self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
      madeAt = Date()
    }
    guard let recognizer = self.recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      throw TalkError.unavailable
    }
    if self.engine == nil { self.engine = AVAudioEngine() }
    guard let engine = self.engine else { throw TalkError.unavailable }

    try AudioRoute.apply(mode: .measurement)

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    request.contextualStrings = VocabularyStore.current.hints
    self.request = request
    latest = ""
    partial = ""
    isSettled = false

    let input = engine.inputNode
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      request.append(buffer)
      LevelMeter.shared.take(buffer)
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
        if last {
          self?.isSettled = true
          self?.settled.resolve(true)
        }
      }
    }
    isListening = true
  }

  /// Stops listening and returns what was heard.
  func stop() async -> String {
    guard isListening else { return "" }
    engine?.stop()
    engine?.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    // The recogniser's final words: usually a fraction of a second after the audio ends, and
    // waited for up to 0.7 s, or 2 s while the recogniser is new (logged when that runs out).
    let startedAgo = Date().timeIntervalSince(madeAt)
    if HoldCatchUp.isCold(startedAgo: startedAgo) {
      Log.info("talk", "cold_hold", String(format: "recogniser %.1f s old", startedAgo), ["path": "talk button"])
    }
    if !isSettled {
      _ = await settled.wait(
        upTo: HoldCatchUp.settleWait(startedAgo: startedAgo), for: "the talk button's recogniser to settle")
    }
    task?.cancel()
    task = nil
    request = nil
    isListening = false
    partial = ""
    LevelMeter.shared.mic = 0
    return latest.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}

/// Everyone waiting for the end of speech. More than one may wait at a time: the reply's
/// timing and a "next time" reminder held until the answer is over both do.
struct Waiters {
  private var waiting: [() -> Void] = []

  mutating func add(_ done: @escaping () -> Void) { waiting.append(done) }

  /// Everyone waiting, in the order they asked; nobody waits afterwards.
  mutating func take() -> [() -> Void] {
    defer { waiting = [] }
    return waiting
  }

  /// The speech was cut off: nobody is called.
  mutating func drop() { waiting = [] }
}
