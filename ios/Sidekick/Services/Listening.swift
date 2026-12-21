import AVFoundation
import Speech

// Listening, the middle ground (SPEC sections 3 and 6).
//
// The microphone (the glasses over Bluetooth hands-free when they are connected, otherwise the
// phone) feeds Apple's on-device recogniser. Audio is passed straight through and never kept:
// not in memory past the recogniser, not on disk, not uploaded. What is kept is text, in RAM,
// for two minutes. Only two things ever leave the phone: the words of a command, and, when the
// wearer says "Sidekick, save that", the text of those two minutes.

/// The rules of listening. Pure, so they are unit tested.
enum ListeningRules {
  /// How long heard text is kept.
  static let window: TimeInterval = 120

  /// A command said without the button ends after this much silence, so slow or quiet
  /// speech is not cut off. Tuned from the PC (Tuning.end_silence_s).
  static var endSilence: TimeInterval { TuningStore.current.end_silence_s }

  /// The words of `text`, lowercased, without punctuation.
  private static func words(_ text: String) -> [String] {
    text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
  }

  /// What becomes of the words of one press of the talk button, once the microphone is off.
  enum Release: Equatable { case send, paused, nothing, fragment }

  static func release(_ heard: String, paused: Bool, fragment: Bool) -> Release {
    // Pause means the microphone is off, and that includes what it heard just before.
    if paused { return .paused }
    if heard.isEmpty { return .nothing }
    return fragment ? .fragment : .send
  }

  /// Heard text too short to be a command: under `fragment_min_words` words (three) and not a
  /// known short command. An answer Sidekick is waiting for ("Paris", "yes") is never a
  /// fragment. Both numbers and the list are tuned from the PC.
  static func isFragment(_ text: String, awaitingAnswer: Bool, tuning: Tuning = TuningStore.current) -> Bool {
    guard !awaitingAnswer else { return false }
    let all = words(text)
    let bare = all.first == "sidekick" ? Array(all.dropFirst()) : all
    if bare.isEmpty { return true }
    if bare.count >= tuning.fragment_min_words { return false }
    let known = Set(tuning.short_commands.map { words($0).joined(separator: " ") })
    return !known.contains(bare.joined(separator: " "))
  }

  /// "Sidekick, save that", "keep that", "save what I just said": the same rule as the
  /// backend's note mode (backend/sidekick/modes/note.py), so the buffer goes only with these.
  static func isSaveThat(_ text: String) -> Bool {
    text.range(
      of: #"^\W*(?:sidekick\W+)?(?:(?:save|keep)\s+that\b|save\s+what\s+i\s+just\s+said\b)"#,
      options: [.regularExpression, .caseInsensitive]) != nil
  }

  /// True for "pause" (or "stop listening"), false for "resume" (or "start listening"), nil for
  /// anything else. A whole command only: "pause the music" is not a pause.
  static func pauseCommand(_ text: String) -> Bool? {
    let words = text.lowercased()
      .components(separatedBy: CharacterSet.letters.inverted)
      .filter { !$0.isEmpty }
      .joined(separator: " ")
    let bare = words.hasPrefix("sidekick ") ? String(words.dropFirst("sidekick ".count)) : words
    if ["pause", "privacy pause", "stop listening", "pause listening"].contains(bare) { return true }
    if ["resume", "unpause", "start listening", "resume listening"].contains(bare) { return false }
    return nil
  }

  /// The words before the last "Sidekick" in `text`, or nil if it has no wake word.
  static func beforeWake(_ text: String) -> String? {
    var last: Range<String.Index>?
    var from = text.startIndex
    while let match = text.range(
      of: #"\b(?:sidekicks?|side kick)\b"#, options: [.regularExpression, .caseInsensitive],
      range: from..<text.endIndex)
    {
      last = match
      from = match.upperBound
    }
    guard let last else { return nil }
    return text[..<last.lowerBound].trimmingCharacters(in: CharacterSet(charactersIn: " ,."))
  }

  /// One line of the saved text: "[12:03:41] what was said".
  static func line(_ date: Date, _ text: String, zone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
    let stamp = String(format: "%02d:%02d:%02d", parts.hour ?? 0, parts.minute ?? 0, parts.second ?? 0)
    return "[\(stamp)] \(text)"
  }

  /// "1 min 40 s", "35 s".
  static func duration(_ seconds: Int) -> String {
    seconds >= 60 ? "\(seconds / 60) min \(seconds % 60) s" : "\(seconds) s"
  }
}

/// Everything heard in the last two minutes, as text, and the wake-word logic on top of it.
///
/// A recogniser reports pieces of text for stretches of audio. A piece may first come as a
/// guess (volatile) and later as final text. Times are seconds on the listener's own clock.
/// Pure, so it is unit tested.
struct Heard: Equatable {
  struct Piece: Equatable {
    var start: Double
    var end: Double
    var text: String
    /// When it was heard, by the phone's clock. Pieces older than the window are dropped.
    var at: Date
  }

  private(set) var finals: [Piece] = []
  private(set) var volatile: Piece?
  /// Text before this time has been used: by a command, or skipped when listening was armed.
  private(set) var consumed: Double = -1
  /// Stretches that were commands. Their words are not part of what "save that" saves.
  private(set) var commands: [ClosedRange<Double>] = []
  var window = ListeningRules.window
  /// SpeechAnalyzer reports a stretch of speech as one piece that grows. When listening is
  /// armed or a command is taken in the middle of one, its first words are old and the rest
  /// are new: this many words of the piece that starts at `start` are skipped.
  struct Cut: Equatable {
    var start: Double
    var words: Int
  }
  private(set) var cut: Cut?
  /// "Save that" has sent everything heard up to this time. A second save sends only what was
  /// heard after it (Dec 19 phone test: a second save a minute later re-read a promise that was
  /// already saved, and the PC listed it twice). -1: nothing saved yet.
  private(set) var savedUpTo: Double = -1

  /// What was heard up to `mark` (a time on the listener's clock) has been saved.
  mutating func markSaved(upTo mark: Double) { savedUpTo = max(savedUpTo, mark) }

  /// True when "save that" has nothing to send because everything heard was saved already.
  func nothingNewSinceSave(now: Date) -> Bool {
    savedUpTo >= 0 && kept(now: now).isEmpty
      && all.contains { now.timeIntervalSince($0.at) <= window }
  }

  /// Takes one result from the recogniser.
  mutating func take(_ text: String, start: Double, end: Double, final: Bool, at: Date) {
    let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
    let piece = Piece(start: start, end: max(start, end), text: words, at: at)
    if final {
      if !words.isEmpty { finals.append(piece) }
      // The guess for this stretch is replaced by the final text (a guess that began after
      // the final text ended belongs to the next stretch and stays).
      if let guess = volatile, guess.start < piece.end || guess.end <= piece.end + 0.05 { volatile = nil }
    } else {
      volatile = words.isEmpty ? nil : piece
    }
    prune(now: at)
  }

  /// The current guess becomes final as it stands (the older recogniser restarts every
  /// minute, and its last guess would otherwise be lost).
  mutating func settle() {
    if let guess = volatile { finals.append(guess) }
    volatile = nil
  }

  mutating func prune(now: Date) {
    finals.removeAll { now.timeIntervalSince($0.at) > window }
    if let guess = volatile, now.timeIntervalSince(guess.at) > window { volatile = nil }
    let oldest = finals.first?.start ?? volatile?.start ?? .infinity
    commands.removeAll { $0.upperBound < oldest }
  }

  /// Drops everything: listening was paused or stopped.
  mutating func clear() {
    finals = []
    volatile = nil
    commands = []
    cut = nil
  }

  private var all: [Piece] { finals + (volatile.map { [$0] } ?? []) }

  /// The latest time heard so far.
  var latest: Double { max(all.map(\.end).max() ?? 0, consumed) }

  /// Pieces said since the last command.
  private var fresh: [Piece] {
    all.compactMap { piece in
      if piece.start >= consumed { return piece }
      // The rest of a piece that was under way when the last command was taken.
      guard let cut, abs(piece.start - cut.start) < 0.01, piece.end > consumed else { return nil }
      let rest = piece.text.split(whereSeparator: \.isWhitespace).dropFirst(cut.words)
      guard !rest.isEmpty else { return nil }
      var newer = piece
      newer.text = rest.joined(separator: " ")
      return newer
    }
  }

  /// Marks the piece under way, if any, so only its words from now on count.
  private mutating func cutHere(at time: Double) {
    if let guess = volatile, guess.start < time {
      cut = Cut(start: guess.start, words: guess.text.split(whereSeparator: \.isWhitespace).count)
    } else {
      cut = nil
    }
  }

  /// What has been said since the last command, as one string.
  var current: String { fresh.map(\.text).joined(separator: " ") }

  /// The command so far: the words after the wake word, or everything said since listening
  /// was armed (`open`). Nil when neither applies.
  func command(open: Bool) -> String? {
    if let after = PocketRules.command(in: current) { return after }
    return open ? current.trimmingCharacters(in: .whitespacesAndNewlines) : nil
  }

  /// Ignore what was said before now: the next words are a command on their own.
  mutating func skipToNow() {
    let now = latest
    cutHere(at: now)
    consumed = now
  }

  /// The command has been taken. Its words are marked, so they are not saved as conversation.
  mutating func consume(openedAt: Double?) {
    let pieces = fresh
    let end = latest
    let wake = pieces.last { PocketRules.command(in: $0.text) != nil }
    let start = wake?.start ?? openedAt ?? pieces.first?.start
    if let start, start <= end { commands.append(start...end) }
    cutHere(at: end)
    consumed = end
  }

  private func inCommand(_ piece: Piece) -> Bool {
    commands.contains { piece.start >= $0.lowerBound - 0.01 && piece.start <= $0.upperBound }
  }

  /// The pieces "save that" would keep, oldest first. A piece that held a command keeps only
  /// the words before its wake word.
  func kept(now: Date) -> [Piece] {
    all.compactMap { piece in
      guard now.timeIntervalSince(piece.at) <= window, piece.end > savedUpTo else { return nil }
      guard inCommand(piece) else { return piece }
      guard let before = ListeningRules.beforeWake(piece.text), !before.isEmpty else { return nil }
      var cut = piece
      cut.text = before
      return cut
    }
  }

  /// The text "save that" sends: one line per piece, with the time it was heard.
  func text(now: Date, zone: TimeZone = .current) -> String {
    kept(now: now).map { ListeningRules.line($0.at, $0.text, zone: zone) }.joined(separator: "\n")
  }

  func words(now: Date) -> Int {
    kept(now: now).reduce(0) { $0 + $1.text.split(whereSeparator: \.isWhitespace).count }
  }

  /// How far back the kept text reaches, in whole seconds, at most the window.
  func seconds(now: Date) -> Int {
    guard let oldest = kept(now: now).map(\.at).min() else { return 0 }
    return Int(min(window, max(0, now.timeIntervalSince(oldest))))
  }
}

/// When to try the microphone again after iOS refused it (a lock, a call, another app). Pure,
/// so it is unit tested. The end of an interruption or a route change tries at once.
struct MicRetry: Equatable {
  /// Tuned from the PC (Tuning.mic_retry_s); the last one repeats.
  static var delays: [TimeInterval] { TuningStore.current.mic_retry_s }

  private(set) var failures = 0
  private(set) var next = Date.distantPast
  private(set) var since: Date?

  func due(now: Date) -> Bool { now >= next }

  /// A failed try. True for the first failure of an outage: the one that is logged.
  mutating func failed(now: Date) -> Bool {
    if failures == 0 { since = now }
    failures += 1
    next = now.addingTimeInterval(Self.delays[min(failures - 1, Self.delays.count - 1)])
    return failures == 1
  }

  /// The microphone is back. The outage's tries and length, if there was one.
  mutating func succeeded(now: Date) -> (tries: Int, seconds: Int)? {
    defer { self = MicRetry() }
    guard failures > 0, let since else { return nil }
    return (failures, Int(now.timeIntervalSince(since).rounded()))
  }

  /// iOS says the interruption is over, or the route changed: try at the next upkeep.
  mutating func retryNow() { next = .distantPast }
}

/// Whether the microphone should be on now (AppModel.listenUpkeep). Pure, so it is unit tested.
struct MicWant: Equatable {
  var listeningOn = false
  var pocketOn = false
  var micPaused = false
  var uiTesting = false
  /// The app is on screen.
  var appActive = false
  /// The app has been on screen since it was launched. iOS gives the microphone only to an
  /// app that has: one it launched in the background (a finished upload, an App Intent) is
  /// refused ("Session activation failed", the phone test of Dec 18) until it comes to the
  /// front, so pocket mode does not ask before then.
  var everActive = false
  /// The talk button's own recogniser has the microphone.
  var talkHasMic = false

  var yes: Bool {
    (listeningOn || pocketOn) && !micPaused && !uiTesting && (appActive || (pocketOn && everActive)) && !talkHasMic
  }

  /// The log level of a start that failed: an error on screen, where the microphone should be
  /// the app's; a warning off screen, where iOS may keep it.
  static func failureLevel(appActive: Bool) -> String { appActive ? "error" : "warning" }
}

/// The listening settings, kept on the phone.
enum ListeningSettings {
  enum Engine: String, CaseIterable, Identifiable {
    /// Apple's SpeechAnalyzer (iOS 26) when its model is installed, otherwise the older one.
    case automatic
    /// SFSpeechRecognizer on-device, as before. For comparing speed.
    case older
    var id: String { rawValue }
    var title: String { self == .automatic ? "Apple (new)" : "Apple (older)" }
  }

  private static let onKey = "listening.on"
  private static let engineKey = "listening.engine"

  /// On unless switched off. UI tests run without a microphone, so there it is off unless
  /// SIDEKICK_LISTENING=1.
  static func isOn(uiTesting: Bool, env: [String: String] = ProcessInfo.processInfo.environment) -> Bool {
    if uiTesting { return env["SIDEKICK_LISTENING"] == "1" }
    return UserDefaults.standard.object(forKey: onKey) as? Bool ?? true
  }

  static func setOn(_ on: Bool) { UserDefaults.standard.set(on, forKey: onKey) }

  static var engine: Engine {
    get { Engine(rawValue: UserDefaults.standard.string(forKey: engineKey) ?? "") ?? .automatic }
    set { UserDefaults.standard.set(newValue.rawValue, forKey: engineKey) }
  }
}

/// Hands audio from the microphone's tap (an audio thread) to whichever recogniser is current.
/// Nothing is kept here: each buffer is passed on, or dropped while muted.
final class AudioFeed: @unchecked Sendable {
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var sink: ((AVAudioPCMBuffer) -> Void)?
  private var muted = false

  func use(request next: SFSpeechAudioBufferRecognitionRequest?) {
    lock.lock()
    let old = request
    request = next
    lock.unlock()
    old?.endAudio()
  }

  func use(sink next: ((AVAudioPCMBuffer) -> Void)?) {
    lock.lock()
    sink = next
    lock.unlock()
  }

  func mute(_ on: Bool) {
    lock.lock()
    muted = on
    lock.unlock()
  }

  func append(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    let current = request
    let pass = sink
    let quiet = muted
    lock.unlock()
    guard !quiet else { return }
    current?.append(buffer)
    pass?(buffer)
  }
}

/// Converts microphone buffers to the recogniser's format. Used on the audio thread only.
final class FormatConverter: @unchecked Sendable {
  private let target: AVAudioFormat
  private var converter: AVAudioConverter?

  init(to target: AVAudioFormat) {
    self.target = target
  }

  func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    if buffer.format == target { return buffer }
    if converter == nil || converter?.inputFormat != buffer.format {
      converter = AVAudioConverter(from: buffer.format, to: target)
    }
    guard let converter, buffer.format.sampleRate > 0 else { return nil }
    let ratio = target.sampleRate / buffer.format.sampleRate
    let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 32
    guard let out = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return nil }
    var given = false
    var problem: NSError?
    let status = converter.convert(to: out, error: &problem) { _, state in
      if given {
        state.pointee = .noDataNow
        return nil
      }
      given = true
      state.pointee = .haveData
      return buffer
    }
    guard status != .error, problem == nil, out.frameLength > 0 else { return nil }
    return out
  }
}

/// Apple's SpeechAnalyzer with a SpeechTranscriber (iOS 26), fed from the microphone's tap.
/// https://developer.apple.com/documentation/speech/speechanalyzer
@available(iOS 26.0, *)
final class AnalyzerSession {
  private var analyzer: SpeechAnalyzer?
  private var input: AsyncStream<AnalyzerInput>.Continuation?
  private var results: Task<Void, Never>?

  static let wanted = Locale(identifier: "en-US")

  /// The transcriber's language, if SpeechAnalyzer can transcribe it on this phone.
  static func locale() async -> Locale? {
    guard SpeechTranscriber.isAvailable else { return nil }
    return await SpeechTranscriber.supportedLocale(equivalentTo: wanted)
  }

  private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
    // Tentative results as soon as possible: the wake word must be answered quickly.
    SpeechTranscriber(
      locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults, .fastResults],
      attributeOptions: [.audioTimeRange])
  }

  /// "ready", "downloading", "to download" or "not supported".
  static func modelState() async -> String {
    guard let locale = await locale() else { return "not supported" }
    switch await AssetInventory.status(forModules: [transcriber(locale)]) {
    case .installed: return "ready"
    case .downloading: return "downloading"
    case .supported: return "to download"
    case .unsupported: return "not supported"
    @unknown default: return "unknown"
    }
  }

  /// Downloads the speech model if it is missing. Apple's download; no audio is involved.
  static func download() async throws {
    guard let locale = await locale() else { return }
    if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(locale)]) {
      try await request.downloadAndInstall()
    }
  }

  /// Starts analysing. Returns what the microphone's tap should call with each buffer.
  /// `onResult` gets the text, the start and end of its stretch (seconds from this session's
  /// start) and whether it is final.
  func start(
    onResult: @escaping @MainActor (String, Double, Double, Bool) -> Void,
    onEnd: @escaping @MainActor (String?) -> Void
  ) async throws -> (AVAudioPCMBuffer) -> Void {
    guard let locale = await Self.locale() else { throw ListenError.unsupported }
    let transcriber = Self.transcriber(locale)
    guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
      throw ListenError.unsupported
    }
    let analyzer = SpeechAnalyzer(modules: [transcriber])
    // Sidekick's words (autocorrect). Apple doesn't say whether SpeechTranscriber uses them
    // (reports say only DictationTranscriber does); the PC's autocorrect is the safety net.
    let context = AnalysisContext()
    context.contextualStrings[.general] = VocabularyStore.current.hints
    do {
      try await analyzer.setContext(context)
    } catch {
      // Listening matters more than the word list: carry on without it.
      let why = error.localizedDescription
      Task { @MainActor in Log.warn("listen", "vocabulary_not_set", why) }
    }
    // A small queue: if the analyzer falls behind, the oldest audio is dropped rather than
    // piling up in memory.
    let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(64))
    try await analyzer.prepareToAnalyze(in: format)
    try await analyzer.start(inputSequence: stream)
    self.analyzer = analyzer
    input = continuation
    results = Task {
      do {
        for try await result in transcriber.results {
          let text = String(result.text.characters)
          let start = result.range.start.seconds
          let end = result.range.end.seconds
          await onResult(
            text, start.isFinite ? start : 0, end.isFinite ? end : (start.isFinite ? start : 0), result.isFinal)
        }
        await onEnd(nil)
      } catch {
        await onEnd(error.localizedDescription)
      }
    }
    let converter = FormatConverter(to: format)
    return { buffer in
      guard let ready = converter.convert(buffer) else { return }
      continuation.yield(AnalyzerInput(buffer: ready))
    }
  }

  /// Asks for final results for everything heard up to `seconds` on the analyzer's clock,
  /// without stopping it. The talk button was let go: the final words come sooner this way
  /// than by waiting for a pause in speech.
  /// https://developer.apple.com/documentation/speech/speechanalyzer/finalize(through:)
  func finalize(through seconds: Double) {
    guard let analyzer, seconds.isFinite, seconds >= 0 else { return }
    // The listener's clock is wall time since the session started; the analyzer's is audio
    // time, which can lag behind it after a restart of the audio engine. A time ahead of the
    // audio only means the final words come when the audio reaches it; the hold's wait is
    // bounded either way.
    let time = CMTime(seconds: seconds, preferredTimescale: 1000)
    Task {
      do {
        try await analyzer.finalize(through: time)
      } catch {
        // The words then come at the recogniser's own pace; the hold's wait covers that.
        let why = error.localizedDescription
        await MainActor.run { Log.info("listen", "finalize_failed", why) }
      }
    }
  }

  func stop() {
    input?.finish()
    input = nil
    results?.cancel()
    results = nil
    if let analyzer {
      Task { await analyzer.cancelAndFinishNow() }
    }
    analyzer = nil
  }
}

enum ListenError: LocalizedError {
  case unsupported
  var errorDescription: String? { "SpeechAnalyzer cannot transcribe English on this phone." }
}

/// The microphone, the recogniser and the two-minute text. One instance, shared by everyday
/// listening and pocket mode.
///
/// Words before the wake word are kept as text for two minutes and then dropped; they leave the
/// phone only with "save that". Words after the wake word are the command and are sent.
@MainActor
final class Listener {
  enum Kind: String {
    case analyzer = "SpeechAnalyzer"
    case older = "older recogniser"
  }

  /// A command: the words, when the last of them was heard (for the answer time), and whether
  /// it came after the wake word (rather than after a button armed listening).
  var onCommand: ((String, Date, Bool) -> Void)?
  /// The wake word was heard and a command is being listened for.
  var onWake: (() -> Void)?
  /// A window opened by `armOnce` closed with nothing said (conversation mode's follow-up).
  var onOpenExpired: (() -> Void)?
  /// The listener stopped (paused, a call, the background).
  var onStopped: (() -> Void)?
  /// The level is measured from the first words of a command, so an earcon played as the
  /// window opens (or "Sidekick" itself) doesn't count.
  private var levelStarted = false
  /// How loud the last command was, in decibels: its loudest moment (a number, not audio).
  private(set) var lastLevel: Float?
  /// The words of the command so far, as they are said, for the lens. Empty when done.
  var onLive: ((String) -> Void)?
  private(set) var running = false
  private(set) var kind: Kind?
  /// "ready", "downloading", "to download", "not supported" or "not checked".
  private(set) var model = "not checked"
  private(set) var problem = ""
  /// While Sidekick itself is speaking nothing is listened to, so it does not hear itself.
  var muted = false {
    didSet {
      guard muted != oldValue else { return }
      feed.mute(muted)
      if running, kind == .older { beginTask() }
    }
  }

  private(set) var heard = Heard()
  private let engine = AVAudioEngine()
  private let feed = AudioFeed()
  /// The older recogniser, made when it is first needed and let go of by `releaseSpare()`
  /// while SpeechAnalyzer does the listening.
  private var recognizer: SFSpeechRecognizer?
  private var task: SFSpeechRecognitionTask?
  private var analyzer: AnyObject?
  private var generation = 0
  private let born = Date()
  /// The analyzer's clock restarts with each session; this keeps the listener's clock going.
  private var offset: Double = 0
  private var heardAt = Date()
  /// When words were last heard, whoever said them: speech activity, for quiet moments.
  var lastHeard: Date { heardAt }
  /// Resolved each time the words change, for the hold's wait after the talk button.
  private let wordsChanged = Pending<Bool>()
  /// When the recogniser in use started: a new one is cold for a while (HoldCatchUp).
  private var recogniserStartedAt = Date.distantPast
  /// The last final result: the end of its audio on the listener's clock, and when it came.
  private var lastFinal: (end: Double, at: Date)?
  private var taskBegan = Date()
  private var woke = false
  private var open = false
  private var openedAt: Double?
  private var openUntil = Date.distantPast
  private var holding = false
  private var ticker: Task<Void, Never>?
  private var downloading = false
  private var stopCount = 0
  private var observers: [NSObjectProtocol] = []

  private var clock: Double { Date().timeIntervalSince(born) }

  // MARK: Start and stop

  /// Starts listening. Returns why it could not, or nil.
  func start(engine wanted: ListeningSettings.Engine = ListeningSettings.engine) async -> String? {
    guard !running else { return nil }
    // A stop (a pause) while the permissions are being asked for wins: the microphone is
    // not started at all.
    let stops = stopCount
    let speechOK = await withCheckedContinuation { cont in
      SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
    }
    guard speechOK else { return fail("Speech recognition is not allowed for Sidekick.") }
    guard await AVAudioApplication.requestRecordPermission() else {
      return fail("The microphone is not allowed for Sidekick.")
    }
    guard stopCount == stops, !running else { return running ? nil : "Listening stopped." }
    do {
      AudioRoute.listening = true
      try AudioRoute.apply(mode: .default)
      try startEngine()
    } catch {
      AudioRoute.listening = false
      return fail(error.localizedDescription)
    }
    running = true
    problem = ""
    feed.mute(muted)
    await chooseRecogniser(wanted)
    guard running else { return problem.isEmpty ? "Listening stopped." : problem }
    watch()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 300_000_000)
        self?.check()
      }
    }
    Log.info("listen", "started", kind?.rawValue ?? "", ["model": model])
    return nil
  }

  private func fail(_ why: String) -> String {
    problem = why
    return why
  }

  /// SpeechAnalyzer when its model is installed; otherwise the older recogniser, while the
  /// model downloads for next time.
  private func chooseRecogniser(_ wanted: ListeningSettings.Engine) async {
    if #available(iOS 26.0, *), wanted == .automatic {
      model = await AnalyzerSession.modelState()
      if model == "ready" {
        if await startAnalyzer() { return }
      } else if model == "to download" || model == "downloading" {
        downloadModel()
      }
    } else {
      model = wanted == .older ? "not used" : "needs iOS 26"
    }
    startOlder()
  }

  @available(iOS 26.0, *)
  private func startAnalyzer() async -> Bool {
    let session = AnalyzerSession()
    generation += 1
    let mine = generation
    let base = clock
    do {
      let sink = try await session.start(
        onResult: { [weak self] text, start, end, final in
          guard let self, self.generation == mine, self.running else { return }
          self.take(text, start: base + start, end: base + end, final: final)
        },
        onEnd: { [weak self] why in
          guard let self, self.generation == mine, self.running else { return }
          Log.error("listen", "analyzer_ended", why ?? "finished")
          // Fall back rather than go deaf. The upkeep may try SpeechAnalyzer again later.
          self.feed.use(sink: nil)
          self.analyzer = nil
          self.startOlder()
        })
      guard running else {
        session.stop()
        return false
      }
      offset = base
      analyzer = session
      feed.use(sink: sink)
      kind = .analyzer
      recogniserStartedAt = Date()
      return true
    } catch {
      Log.error("listen", "analyzer_failed", error.localizedDescription)
      return false
    }
  }

  /// Lets go of the older recogniser while SpeechAnalyzer is listening (the app went to the
  /// background, or iOS warned about memory). It is made again if the analyzer ends.
  func releaseSpare() {
    guard kind != .older else { return }
    recognizer = nil
  }

  private func startOlder() {
    guard running else { return }
    if self.recognizer == nil { self.recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")) }
    guard let recognizer = self.recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      problem = "This phone cannot recognise speech on-device, so Sidekick will not listen."
      stop()
      return
    }
    kind = .older
    recogniserStartedAt = Date()
    beginTask()
  }

  @available(iOS 26.0, *)
  private func downloadModel() {
    guard !downloading else { return }
    downloading = true
    Task { [weak self] in
      do {
        try await AnalyzerSession.download()
        Log.info("listen", "model_installed", "")
      } catch {
        Log.error("listen", "model_download_failed", error.localizedDescription)
      }
      guard let self else { return }
      self.downloading = false
      self.model = await AnalyzerSession.modelState()
    }
  }

  /// Stops listening and drops everything heard.
  func stop() {
    stopCount += 1
    guard running else {
      heard.clear()
      return
    }
    running = false
    ticker?.cancel()
    ticker = nil
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    generation += 1
    task?.cancel()
    task = nil
    feed.use(request: nil)
    feed.use(sink: nil)
    if #available(iOS 26.0, *), let session = analyzer as? AnalyzerSession { session.stop() }
    analyzer = nil
    kind = nil
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
    // Lets the engine's nodes drop their buffers while it sits stopped in the background.
    engine.reset()
    AudioRoute.listening = false
    heard.clear()
    open = false
    holding = false
    woke = false
    Log.info("listen", "stopped", "")
    onStopped?()
  }

  private func startEngine() throws {
    let input = engine.inputNode
    input.removeTap(onBus: 0)
    let feed = self.feed
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      feed.append(buffer)
      LevelMeter.shared.take(buffer)
    }
    engine.prepare()
    try engine.start()
  }

  /// A change of route (the glasses connect or drop) or the end of a phone call stops the
  /// engine. It is started again with the new format.
  private func watch() {
    let center = NotificationCenter.default
    let restart: (Notification) -> Void = { [weak self] _ in
      Task { @MainActor in self?.recover() }
    }
    observers = [
      center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main, using: restart),
      center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
        Task { @MainActor in self?.recover() }
      },
      center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: restart),
    ]
  }

  /// Brings the microphone back after iOS stopped it. If that fails the listener reports
  /// itself as stopped, and the upkeep tries again.
  func recover() {
    guard running else { return }
    do {
      try AudioRoute.apply(mode: .default)
      if !engine.isRunning { try startEngine() }
      if kind == .older { beginTask() }
    } catch {
      // The model logs the outage once, with how long it lasted (AppModel.listenUpkeep).
      Log.info("listen", "microphone_lost", error.localizedDescription)
      problem = error.localizedDescription
      stop()
    }
  }

  var healthy: Bool { running && engine.isRunning }

  // MARK: Commands without the wake word

  /// The next thing said counts as a command without the wake word: a button on the glasses,
  /// or "Hey Meta, start Sidekick".
  func armOnce(for seconds: TimeInterval = 8) {
    guard running else { return }
    if kind == .older { beginTask() }
    heard.skipToNow()
    open = true
    openedAt = heard.latest
    openUntil = Date().addingTimeInterval(seconds)
    heardAt = Date()
    levelStarted = false
  }

  /// The talk button is held: what is said until it is let go is the command.
  func startHold() {
    guard running else { return }
    armOnce()
    holding = true
    openUntil = .distantFuture
  }

  /// The talk button is let go: the words said while it was held, once the recogniser has
  /// caught up (`HoldCatchUp`: at least 0.4 s, until the words stand still for 0.3 s, at most
  /// 1.2 s, all tuned from the PC). SpeechAnalyzer is asked for its final words up to now. The
  /// wait ends with each change of the words, not by looking every 50 ms.
  func stopHold() async -> String {
    guard holding else { return "" }
    holding = false
    let released = Date()
    let releaseClock = clock
    // A recogniser that started moments ago (the listener comes back with the app) is cold:
    // its first results lag more, so the rule waits longer, and the final words it is asked
    // for here end the wait early.
    let startedAgo = released.timeIntervalSince(recogniserStartedAt)
    var canFinalize = false
    if #available(iOS 26.0, *), let session = analyzer as? AnalyzerSession {
      session.finalize(through: clock - offset)
      canFinalize = true
    }
    let rule = HoldCatchUp(TuningStore.current).cold(startedAgo: startedAgo, canFinalize: canFinalize)
    if HoldCatchUp.isCold(startedAgo: startedAgo) {
      Log.info("talk", "cold_hold", String(format: "recogniser %.1f s old", startedAgo), ["path": kind?.rawValue ?? "none"])
    }
    func finalIn() -> Bool {
      guard canFinalize, let lastFinal else { return false }
      return HoldCatchUp.finalCovers(end: lastFinal.end, at: lastFinal.at, releaseClock: releaseClock, released: released)
    }
    var updates = 0
    while true {
      let now = Date()
      let elapsed = now.timeIntervalSince(released)
      let still = HoldCatchUp.still(heardAt: heardAt, released: released, now: now)
      guard let wait = rule.nextWait(elapsed: elapsed, still: still, finalIn: finalIn()) else { break }
      // The words standing still is the usual way out of this wait, so running out is not
      // logged here; the whole catch-up is bounded by `rule.most`, logged below when reached.
      if await wordsChanged.wait(upTo: wait, for: "the recogniser after the talk button", expected: true) != nil {
        updates += 1
      }
    }
    let waited = Date().timeIntervalSince(released)
    if waited >= rule.most {
      Log.info("talk", "catch_up_max", String(format: "%.1f s", waited), ["updates": "\(updates)"])
    } else if finalIn() {
      Log.info("talk", "hold_final", String(format: "%.2f s", waited), ["updates": "\(updates)"])
    }
    onLive?("")
    let words = heard.command(open: true) ?? ""
    heard.consume(openedAt: openedAt)
    open = false
    openedAt = nil
    woke = false
    if kind == .older { beginTask() }
    return words
  }

  /// "Forget today": what was heard goes as well.
  func forgetHeard() {
    heard.clear()
  }

  /// UI tests have no microphone: they hand in what was "heard".
  func inject(_ text: String, at date: Date = Date()) {
    let now = clock
    heard.take(text, start: now, end: now + 1, final: true, at: date)
  }

  /// What "save that" sends: the words heard since the last confirmed save (nil text when
  /// there are none), and the time they reach up to. Nothing is marked here: `markSaved` does
  /// that once the PC has the words.
  func saveText(now: Date = Date()) -> SaveThat.Taken {
    let text = heard.text(now: now)
    return SaveThat.Taken(text: text.isEmpty ? nil : text, words: heard.words(now: now), mark: heard.latest)
  }

  func markSaved(upTo mark: Double) { heard.markSaved(upTo: mark) }

  /// "Save that" when everything heard has been saved already.
  func nothingNewSinceSave(now: Date = Date()) -> Bool { heard.nothingNewSinceSave(now: now) }

  func words(now: Date = Date()) -> Int { heard.words(now: now) }
  func seconds(now: Date = Date()) -> Int { heard.seconds(now: now) }

  // MARK: The older recogniser

  private func beginTask() {
    generation += 1
    let mine = generation
    task?.cancel()
    task = nil
    heard.settle()
    taskBegan = Date()
    guard running, kind == .older, !muted, let recognizer else {
      feed.use(request: nil)
      return
    }
    let begun = clock
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    request.contextualStrings = VocabularyStore.current.hints
    feed.use(request: request)
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString
      let ended = result?.isFinal == true || error != nil
      Task { @MainActor in
        guard let self, self.generation == mine, self.running else { return }
        if let text { self.take(text, start: begun, end: self.clock, final: ended) }
        if ended { self.beginTask() }
      }
    }
  }

  // MARK: Results and the wake word

  private func take(_ text: String, start: Double, end: Double, final: Bool) {
    let now = Date()
    let before = heard.current
    heard.take(text, start: start, end: end, final: final, at: now)
    if final {
      // A final that changes no words still ends a hold's wait (HoldCatchUp.finalCovers).
      lastFinal = (end, now)
      wordsChanged.resolve(true)
    }
    guard heard.current != before else { return }
    heardAt = now
    wordsChanged.resolve(true)
    // While a command is being said, its words go to the lens as they come.
    if woke || open || holding, let live = heard.command(open: open || holding), !muted {
      onLive?(live)
    }
  }

  private func check() {
    guard running, !muted else { return }
    let now = Date()
    heard.prune(now: now)
    if holding { return }
    if open, heard.current.isEmpty, now > openUntil {
      open = false
      openedAt = nil
      onOpenExpired?()
    }
    if let command = heard.command(open: open) {
      if !woke, !open {
        woke = true
        onWake?()
      }
      if !command.isEmpty, !levelStarted {
        levelStarted = true
        _ = LevelMeter.shared.takePeak()  // the level counts from the first words
      }
      // Done when the words have stopped, or when the wake word stood alone for a while.
      let quiet = now.timeIntervalSince(heardAt)
      let alone = TuningStore.current.wake_alone_s
      if (!command.isEmpty && quiet >= ListeningRules.endSilence) || (command.isEmpty && quiet >= alone) { finish() }
    } else if kind == .older, now.timeIntervalSince(taskBegan) > 50, now.timeIntervalSince(heardAt) > 2 {
      // The older recogniser stops after about a minute; start afresh in a pause. What it
      // heard stays in the two-minute text.
      beginTask()
    }
  }

  private func finish() {
    let command = heard.command(open: open) ?? ""
    let lastWord = heardAt
    let woken = PocketRules.command(in: heard.current) != nil
    lastLevel = LevelMeter.shared.takePeak()
    levelStarted = false
    onLive?("")
    heard.consume(openedAt: open ? openedAt : nil)
    open = false
    openedAt = nil
    woke = false
    if kind == .older { beginTask() }
    if !command.isEmpty { onCommand?(command, lastWord, woken) }
  }
}
