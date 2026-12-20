import Foundation

/// Numbers the PC can tune without a new app: GET /v1/controls carries them as `tuning`
/// (backend/sidekick/tuning.py, overridden by `data/tuning.json` on the PC, applied on a
/// server restart). The phone keeps the last values it got and uses them while the PC can't
/// be reached; the built-in values below are used only if it never got any.
struct Tuning: Codable, Equatable {
  /// A wake-word command ends after this much silence.
  var end_silence_s: Double = 1.0
  /// After the talk button is let go: done once the words stood still this long...
  var hold_quiet_s: Double = 0.3
  /// ...waiting at least this long (the recogniser lags behind speech)...
  var hold_min_s: Double = 0.4
  /// ...and at most this long.
  var hold_max_s: Double = 1.2
  /// The wake word said on its own: given up after this long.
  var wake_alone_s: Double = 6.0
  /// Heard text under this many words is a fragment unless it is a short command.
  var fragment_min_words: Int = 3
  var short_commands: [String] = Tuning.builtInShortCommands
  /// How long a phone-made answer waits for the PC's voice.
  var pc_voice_wait_s: Double = 0.8
  /// When the microphone is tried again after iOS refused it; the last value repeats.
  var mic_retry_s: [Double] = [1, 5, 15, 30]
  /// A multiplier on the earcons' level (0.25 to 2).
  var earcon_gain: Double = 1.0
  /// The PC's quick-question limit. Used on the PC only; kept here so Status can show it.
  var quick_ask_max_words: Int = 15
  /// The Visual Coach's idle time, in minutes. Used on the PC only; kept for Status.
  var coach_idle_minutes: Double = 10
  /// Conversation mode: after a reply, speech starting within this many seconds is a
  /// follow-up, with no wake word.
  var followup_s: Double = 8
  /// The most words in a spoken reply. Used on the PC only; kept for Status.
  var spoken_words: Int = 25
  /// A command said again this soon with a word changed corrects a mishearing. Used on the
  /// PC only; kept for Status.
  var repeat_s: Double = 10

  static let builtInShortCommands = [
    "again", "and then", "camera off", "camera on", "cancel", "continue", "forget that", "forget today", "go on",
    "help", "keep going", "keep that", "more", "more please", "never mind", "nevermind", "next", "no", "nope",
    "ok", "okay", "pause", "privacy pause", "read this", "repeat", "resume", "save that", "skip",
    "start listening", "stop", "stop listening", "stop talking", "sure", "tell me more", "the time", "translate this", "unpause", "what is",
    "want more", "what else", "what time", "what's this", "yeah", "yep", "yes", "yes please",
  ]

  init() {}

  enum CodingKeys: String, CodingKey {
    case end_silence_s, hold_quiet_s, hold_min_s, hold_max_s, wake_alone_s, fragment_min_words, short_commands
    case pc_voice_wait_s, mic_retry_s, earcon_gain, quick_ask_max_words
    case coach_idle_minutes, followup_s, spoken_words, repeat_s
  }

  /// A key the PC leaves out (an older or newer backend) keeps its built-in value, and a value
  /// out of a sane range is not taken, so a typo in tuning.json can't stop the microphone.
  init(from decoder: Decoder) throws {
    let box = try decoder.container(keyedBy: CodingKeys.self)
    let base = Tuning()
    func number(_ key: CodingKeys, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
      guard let value = try? box.decodeIfPresent(Double.self, forKey: key), range.contains(value) else { return fallback }
      return value
    }
    func whole(_ key: CodingKeys, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
      guard let value = try? box.decodeIfPresent(Int.self, forKey: key), range.contains(value) else { return fallback }
      return value
    }
    end_silence_s = number(.end_silence_s, base.end_silence_s, 0.2...5)
    hold_quiet_s = number(.hold_quiet_s, base.hold_quiet_s, 0.05...3)
    hold_min_s = number(.hold_min_s, base.hold_min_s, 0...5)
    hold_max_s = max(hold_min_s, number(.hold_max_s, base.hold_max_s, 0.1...10))
    wake_alone_s = number(.wake_alone_s, base.wake_alone_s, 1...30)
    fragment_min_words = whole(.fragment_min_words, base.fragment_min_words, 1...10)
    let commands = (try? box.decodeIfPresent([String].self, forKey: .short_commands)) ?? nil
    short_commands = (commands?.isEmpty == false ? commands : nil) ?? base.short_commands
    pc_voice_wait_s = number(.pc_voice_wait_s, base.pc_voice_wait_s, 0...5)
    let retries = ((try? box.decodeIfPresent([Double].self, forKey: .mic_retry_s)) ?? nil)?.filter { $0 >= 0.1 && $0 <= 600 }
    mic_retry_s = (retries?.isEmpty == false ? retries : nil) ?? base.mic_retry_s
    earcon_gain = number(.earcon_gain, base.earcon_gain, 0.25...2)
    quick_ask_max_words = whole(.quick_ask_max_words, base.quick_ask_max_words, 1...60)
    coach_idle_minutes = number(.coach_idle_minutes, base.coach_idle_minutes, 1...120)
    followup_s = number(.followup_s, base.followup_s, 2...30)
    spoken_words = whole(.spoken_words, base.spoken_words, 8...80)
    repeat_s = number(.repeat_s, base.repeat_s, 3...30)
  }
}

/// The tuning in use. Set from the PC's answer on the main actor; read by the listener, the
/// speaker, the earcons and the microphone retries, from any thread (hence the lock).
enum TuningStore {
  static let key = "tuning.last"
  static let atKey = "tuning.receivedAt"

  private static let lock = NSLock()
  private static var kept: Tuning = load()
  private static var keptAt: Date? = UserDefaults.standard.object(forKey: atKey) as? Date

  /// The last values the PC sent, or the built-in ones if it never sent any.
  static var current: Tuning {
    lock.lock()
    defer { lock.unlock() }
    return kept
  }

  /// When the PC's values were last received; nil while the built-in values are in use.
  static var receivedAt: Date? {
    lock.lock()
    defer { lock.unlock() }
    return keptAt
  }

  /// The values kept on the phone, or the built-in ones if there are none.
  static func load(from store: UserDefaults = .standard) -> Tuning {
    guard let data = store.data(forKey: key), let saved = try? JSONDecoder().decode(Tuning.self, from: data) else {
      return Tuning()
    }
    return saved
  }

  /// Writes the PC's values to the phone, for when the PC can't be reached.
  static func keep(_ tuning: Tuning, at now: Date, in store: UserDefaults) {
    if let data = try? JSONEncoder().encode(tuning) { store.set(data, forKey: key) }
    store.set(now, forKey: atKey)
  }

  /// The PC's values: used from now on and, unless `persist` is false (UI tests), kept. True
  /// when they differ from the ones in use.
  @discardableResult
  static func adopt(_ tuning: Tuning, now: Date = Date(), persist: Bool = true) -> Bool {
    lock.lock()
    let changed = tuning != kept || keptAt == nil
    kept = tuning
    keptAt = now
    lock.unlock()
    if changed, persist { keep(tuning, at: now, in: .standard) }
    return changed
  }

  /// "From the PC (Dec 18, 10:02 AM)" or "Built in", for Status.
  static var source: String {
    guard let at = receivedAt else { return "Built in (never received from the PC)" }
    return "From the PC (\(Clock.dated(at)))"
  }
}
