import AVFoundation
import UIKit

/// The order earcons are played in. Pure, so it is unit tested.
///
/// Before this existed there was one player, and a new sound replaced the one playing. An open
/// palm makes two sounds at the same instant (the sign's own, then "camera off"), so one of
/// them was always lost. Now each sound is played to its end, one after another.
struct EarconQueue: Equatable {
  /// At most this many sounds wait. A burst beyond that drops its oldest waiting sound.
  static let limit = 3
  private(set) var playing: String?
  private(set) var waiting: [String] = []

  var isQuiet: Bool { playing == nil }

  /// Adds a sound. Returns it if it should start now, or nil if it waits its turn.
  mutating func add(_ name: String) -> String? {
    guard playing != nil else {
      playing = name
      return name
    }
    waiting.append(name)
    if waiting.count > Self.limit { waiting.removeFirst() }
    return nil
  }

  /// The sound that was playing has ended. Returns the next one to start, or nil when quiet.
  mutating func finished() -> String? {
    playing = waiting.isEmpty ? nil : waiting.removeFirst()
    return playing
  }
}

/// The sound set chosen under Settings > Sounds. "Haptic only" plays no sound and taps the phone.
enum SoundSet: String, CaseIterable, Identifiable, Sendable {
  case soft, wood, glass, haptic

  static let key = "sound.set"
  var id: String { rawValue }

  var title: String {
    switch self {
    case .soft: return "Soft"
    case .wood: return "Wood"
    case .glass: return "Glass"
    case .haptic: return "Haptic only"
    }
  }

  var detail: String {
    switch self {
    case .soft: return "Round, gentle tones."
    case .wood: return "Short, warm marimba taps."
    case .glass: return "Faint bell tones."
    case .haptic: return "No sound: a light tap on the phone instead."
    }
  }

  static func load(from store: UserDefaults = .standard) -> SoundSet {
    store.string(forKey: key).flatMap(SoundSet.init(rawValue:)) ?? .soft
  }
}

/// Makes every earcon in memory: no audio files are bundled. Pure, so it is unit tested.
///
/// Designed for the glasses' open-ear speakers: 120 to 180 ms for the main sounds, a soft
/// raised-cosine attack and a fade to silence, fundamentals between 500 and 1,200 Hz, and a peak
/// about 12 dB below full scale, so every earcon is quieter than speech.
enum EarconSynth {
  /// One note: its pitch, when it starts and how long it lasts, in seconds.
  struct Note: Equatable {
    var hz: Double
    var at: Double
    var length: Double
    var level: Double = 1
  }

  static let sampleRate = 22050

  /// The three sounds that matter most, and the ones the Settings preview plays.
  static let previewOrder = ["listening", "done", "error"]

  /// The notes of each earcon. Every older name still works and has a place in the set:
  /// listening rises, done settles, error is two low notes falling.
  static func notes(for name: String) -> [Note] {
    switch name {
    // Inviting: a soft rising step.
    case "listening", "wake":
      return [Note(hz: 660, at: 0, length: 0.075), Note(hz: 880, at: 0.06, length: 0.10)]
    // Conversation mode: the mic stays open for a follow-up. One soft, short, high note.
    case "followup":
      return [Note(hz: 1047, at: 0, length: 0.07, level: 0.45)]
    // The talk button going down: one gentle note.
    case "press":
      return [Note(hz: 698, at: 0, length: 0.12)]
    // The command is on its way, or something finished: a short soft settle.
    case "release", "done":
      return [Note(hz: 880, at: 0, length: 0.06, level: 0.8), Note(hz: 698, at: 0.045, length: 0.095)]
    // Two low soft notes, falling, with a small gap between them.
    case "error":
      return [Note(hz: 587, at: 0, length: 0.07), Note(hz: 523, at: 0.085, length: 0.085)]
    case "camera_on":
      return [Note(hz: 523, at: 0, length: 0.07), Note(hz: 784, at: 0.06, length: 0.10)]
    case "camera_off":
      return [Note(hz: 784, at: 0, length: 0.07), Note(hz: 523, at: 0.06, length: 0.10)]
    // Hand signs: the count of fingers is the count of notes.
    case "finger_1":
      return [Note(hz: 988, at: 0, length: 0.12)]
    case "finger_2", "finger_3", "finger_4":
      let count = Int(name.suffix(1)) ?? 2
      return (0..<count).map { Note(hz: 988, at: Double($0) * 0.065, length: 0.06) }
    case "open_palm":
      return [Note(hz: 523, at: 0, length: 0.18)]
    case "thumbs_up":
      return [Note(hz: 784, at: 0, length: 0.07), Note(hz: 1175, at: 0.06, length: 0.10)]
    case "thumbs_down":
      return [Note(hz: 740, at: 0, length: 0.07), Note(hz: 554, at: 0.06, length: 0.10)]
    case "point":
      return [Note(hz: 1175, at: 0, length: 0.05), Note(hz: 1175, at: 0.08, length: 0.05)]
    case "frame":
      return [
        Note(hz: 523, at: 0, length: 0.06), Note(hz: 659, at: 0.05, length: 0.06), Note(hz: 784, at: 0.10, length: 0.08),
      ]
    default:
      return [Note(hz: 740, at: 0, length: 0.12)]
    }
  }

  /// How long an earcon lasts, in seconds. Haptic only lasts as long as a tap.
  static func seconds(for name: String, set: SoundSet) -> Double {
    guard set != .haptic else { return 0.15 }
    return notes(for: name).map { $0.at + $0.length }.max() ?? 0
  }

  /// A partial of a note: its frequency as a multiple of the note's, its level, and how fast it
  /// dies away (per second; 0 holds it to the end of the note).
  private struct Partial {
    var ratio: Double
    var level: Double
    var decay: Double
  }

  private struct Timbre {
    var partials: [Partial]
    /// Seconds of soft raised-cosine attack.
    var attack: Double
    /// The share of each note that fades to silence at its end.
    var release: Double
    /// The loudest sample, as a share of full scale. 0.25 is 12 dB below it.
    var peak: Double
  }

  private static func timbre(_ set: SoundSet) -> Timbre {
    switch set {
    case .soft, .haptic:
      // Sine with a breath of second and third harmonic: round, never piercing.
      return Timbre(
        partials: [Partial(ratio: 1, level: 1, decay: 0), Partial(ratio: 2, level: 0.12, decay: 0),
                   Partial(ratio: 3, level: 0.04, decay: 0)],
        attack: 0.015, release: 0.6, peak: 0.22)
    case .wood:
      // A marimba bar: the fundamental and its tuned overtones, which die away fast.
      return Timbre(
        partials: [Partial(ratio: 1, level: 1, decay: 18), Partial(ratio: 3.93, level: 0.22, decay: 55),
                   Partial(ratio: 9.4, level: 0.05, decay: 110)],
        attack: 0.01, release: 0.4, peak: 0.22)
    case .glass:
      // A small bell: inharmonic partials, and quieter than the others.
      return Timbre(
        partials: [Partial(ratio: 1, level: 1, decay: 9), Partial(ratio: 2.76, level: 0.28, decay: 16),
                   Partial(ratio: 5.40, level: 0.09, decay: 30), Partial(ratio: 8.93, level: 0.03, decay: 45)],
        attack: 0.012, release: 0.45, peak: 0.16)
    }
  }

  /// The earcon as mono samples between -1 and 1. Empty for haptic only.
  static func samples(for name: String, set: SoundSet, sampleRate: Int = EarconSynth.sampleRate) -> [Float] {
    guard set != .haptic else { return [] }
    let parts = Self.notes(for: name)
    let timbre = Self.timbre(set)
    let rate = Double(sampleRate)
    let end = parts.map { $0.at + $0.length }.max() ?? 0
    var mix = [Double](repeating: 0, count: max(1, Int((end * rate).rounded(.up)) + 1))
    for note in parts {
      let first = Int((note.at * rate).rounded())
      let count = Int(note.length * rate)
      let releaseSeconds = max(0.001, note.length * timbre.release)
      for index in 0..<count where first + index < mix.count {
        let t = Double(index) / rate
        let attack: Double = t < timbre.attack ? 0.5 - 0.5 * cos(Double.pi * t / timbre.attack) : 1
        let left = note.length - t
        let release: Double = left < releaseSeconds ? 0.5 - 0.5 * cos(Double.pi * max(0, left) / releaseSeconds) : 1
        var value = 0.0
        for partial in timbre.partials {
          let hz = note.hz * partial.ratio
          // Partials near the top of the band would fold back as harsh noise: leave them out.
          guard hz < rate * 0.45 else { continue }
          value += partial.level * exp(-partial.decay * t) * sin(2 * Double.pi * hz * t)
        }
        mix[first + index] += note.level * attack * release * value
      }
    }
    let loudest = mix.reduce(0.0) { max($0, abs($1)) }
    let scale = loudest > 0 ? timbre.peak / loudest : 0
    return mix.map { Float($0 * scale) }
  }

  /// A mono 16-bit WAV of the samples.
  static func wav(_ samples: [Float], sampleRate: Int = EarconSynth.sampleRate) -> Data {
    func bytes<T: FixedWidthInteger>(_ value: T) -> Data {
      withUnsafeBytes(of: value.littleEndian) { Data($0) }
    }
    let dataSize = UInt32(samples.count * 2)
    var out = Data("RIFF".utf8)
    out.append(bytes(36 + dataSize))
    out.append(Data("WAVEfmt ".utf8))
    out.append(bytes(UInt32(16)))
    out.append(bytes(UInt16(1)))  // PCM
    out.append(bytes(UInt16(1)))  // mono
    out.append(bytes(UInt32(sampleRate)))
    out.append(bytes(UInt32(sampleRate * 2)))
    out.append(bytes(UInt16(2)))
    out.append(bytes(UInt16(16)))
    out.append(Data("data".utf8))
    out.append(bytes(dataSize))
    out.reserveCapacity(out.count + samples.count * 2)
    for sample in samples {
      let clamped = max(-1, min(1, sample))
      out.append(bytes(Int16(clamped * Float(Int16.max))))
    }
    return out
  }
}

/// Plays earcons one after another and can say when the last one has ended, so that something
/// which might cut a sound short (stopping the camera) can wait for it.
@MainActor
final class EarconPlayer: NSObject, AVAudioPlayerDelegate {
  private var queue = EarconQueue()
  private var player: AVAudioPlayer?
  private var turn = 0
  private var volume: Float = 1
  private var whenQuiet: [() -> Void] = []
  /// Made once: a WAV for each earcon and set already played.
  private var cache: [String: Data] = [:]

  func play(_ name: String, volume: Float) {
    self.volume = volume
    if let now = queue.add(name) { start(now) }
  }

  /// Plays listening, done and error in the chosen set, for the preview button in Settings.
  func preview(volume: Float) {
    for name in EarconSynth.previewOrder { play(name, volume: volume) }
  }

  /// Runs `done` once every sound asked for so far has been played: at once if none is.
  func afterSounds(_ done: @escaping () -> Void) {
    if queue.isQuiet { done() } else { whenQuiet.append(done) }
  }

  private func wav(_ name: String, _ set: SoundSet) -> Data {
    let key = "\(set.rawValue)/\(name)"
    if let kept = cache[key] { return kept }
    let data = EarconSynth.wav(EarconSynth.samples(for: name, set: set))
    cache[key] = data
    return data
  }

  private func start(_ name: String) {
    turn += 1
    let mine = turn
    let set = SoundSet.load()
    var started = false
    if set == .haptic {
      player = nil
      if name == "error" {
        UINotificationFeedbackGenerator().notificationOccurred(.error)
      } else {
        UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8)
      }
      started = true
    } else {
      let made = try? AVAudioPlayer(data: wav(name, set))
      // The PC's earcon_gain scales the level; a player can't go above full.
      made?.volume = min(1, volume * Float(TuningStore.current.earcon_gain))
      made?.delegate = self
      player = made
      started = made?.play() ?? false
    }
    // The camera's two sounds are logged, so the log shows whether they were played.
    if name.hasPrefix("camera_") {
      if started { Log.info("earcon", "played", name) } else { Log.error("earcon", "not_played", name) }
    }
    // The player normally reports its own end. This is the fallback, so a sound that never
    // reports can not hold up the sounds, or the camera, waiting behind it. A haptic has no
    // player, so this is its only end; the wait keeps a run of taps apart.
    let wait = started ? EarconSynth.seconds(for: name, set: set) + (set == .haptic ? 0.05 : 0.3) : 0
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
      self?.ended(mine)
    }
  }

  private func ended(_ which: Int) {
    guard which == turn else { return }
    turn += 1
    if let next = queue.finished() {
      start(next)
      return
    }
    player = nil
    let waiting = whenQuiet
    whenQuiet = []
    for done in waiting { done() }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    let id = ObjectIdentifier(player)
    Task { @MainActor in
      guard let current = self.player, ObjectIdentifier(current) == id else { return }
      self.ended(self.turn)
    }
  }
}
