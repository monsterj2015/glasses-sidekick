import Foundation

/// The backend's keyword rules (GET /v1/router), applied on the phone before a photo is taken.
/// Taking and uploading a photo is the slowest part of a command, so commands that clearly
/// don't need one skip it. Without the rules (never fetched yet) every command gets a photo.
struct PhotoRules: Codable, Equatable {
  struct Rule: Codable, Equatable {
    var pattern: String
    var mode: String
    var photo: Bool
    var camera: String?
    var no_photo: [String]
    /// "keep" or "expire": what the phone does with the command while the PC can't be reached.
    /// Missing in rules saved from a PC older than Round A.3.
    var offline: String? = nil
  }

  /// The modes that save something, for rules without `offline`. The backend's own list is
  /// each mode's `offline` (backend/tests/test_round_a3.py keeps the two the same).
  static let keptModes: Set<String> = [
    "note", "receipt", "find", "brain", "spend", "inventory", "pet", "plant", "rules", "forget",
  ]

  /// What to do with this command if the PC can't be reached. A command with a photo is kept:
  /// the photo was taken for a reason (a receipt, a plant, where something is), and it can't
  /// be taken again later (decided 2026-12-18). Otherwise the first rule that matches decides,
  /// as it does for the photo. With no match the PC would have picked the mode itself, most
  /// often a plain question, so the command expires.
  func offlineKind(for text: String, hasPhoto: Bool = false) -> OfflineKind {
    if hasPhoto { return .keep }
    guard let rule = rules.first(where: { Self.matches($0.pattern, text) }) else { return .expire }
    if let said = rule.offline.flatMap(OfflineKind.init(rawValue:)) { return said }
    return Self.keptModes.contains(rule.mode) ? .keep : .expire
  }

  /// What to do about the photo for one command.
  enum Plan: Equatable {
    /// No photo.
    case none
    /// A photo no longer than this on its long side. Nil means full size.
    case photo(maxSide: Int?)
  }

  /// A quick look: the backend shrinks these to 768 px anyway, so sending more is wasted time.
  static let quickSide = 1024
  /// No keyword rule matched, so the backend will choose the mode. Small enough to upload fast,
  /// large enough that a receipt can still be read.
  static let unsureSide = 1600

  var rules: [Rule]
  var visual: String

  static func matches(_ pattern: String, _ text: String) -> Bool {
    guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
      return false
    }
    return regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  /// The same decision the backend's `needs_photo` makes: the first rule that matches decides,
  /// and with no match a photo is taken only for words about something in view.
  func plan(for text: String) -> Plan {
    for rule in rules where Self.matches(rule.pattern, text) {
      if !rule.photo || rule.no_photo.contains(where: { Self.matches($0, text) }) { return .none }
      return .photo(maxSide: rule.camera == "quick" ? Self.quickSide : nil)
    }
    return Self.matches(visual, text) ? .photo(maxSide: Self.unsureSide) : .none
  }

  private static let key = "photoRules"

  static func load() -> PhotoRules? {
    guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
    return try? JSONDecoder().decode(PhotoRules.self, from: data)
  }

  func save() {
    if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key) }
  }
}

/// One line of a streamed reply (POST /v1/command/stream).
enum StreamEvent: Equatable {
  /// One sentence of the spoken reply, with its audio if the backend has a voice.
  struct Sentence: Codable, Equatable {
    var index: Int
    var text: String
    var audio: CommandReply.Audio?
    /// Set when the sentence is not English (a translation).
    var lang: String? = nil
    /// Milliseconds the backend had spent on the command when it sent this sentence.
    var server_ms: Int? = nil
    /// The backend's time split: "route" (picking the mode), "model", "voice".
    var server_split: [String: Int]? = nil
  }

  case sentence(Sentence)
  /// What a "think hard" is working on: shown until the answer starts, never spoken or kept.
  case title(String)
  case done(CommandReply)
  case failed(String)

  private struct Line: Decodable {
    var event: String
    var index: Int?
    var text: String?
    var audio: CommandReply.Audio?
    var lang: String?
    var server_ms: Int?
    var server_split: [String: Int]?
    var reply: CommandReply?
    var detail: String?
  }

  /// Nil for a line that is not an event, such as a blank one.
  static func parse(_ line: String) -> StreamEvent? {
    guard let data = line.data(using: .utf8), let parsed = try? JSONDecoder().decode(Line.self, from: data)
    else { return nil }
    switch parsed.event {
    case "sentence":
      guard let text = parsed.text else { return nil }
      return .sentence(
        Sentence(index: parsed.index ?? 0, text: text, audio: parsed.audio, lang: parsed.lang, server_ms: parsed.server_ms,
          server_split: parsed.server_split))
    case "title":
      guard let text = parsed.text, !text.isEmpty else { return nil }
      return .title(text)
    case "done":
      guard let reply = parsed.reply else { return nil }
      return .done(reply)
    case "error":
      return .failed(parsed.detail ?? "The backend could not finish the command.")
    default:
      return nil
    }
  }
}

/// How long each stage of one command took on the phone, in milliseconds since the button was
/// pressed. Sent with the logs (source "timing"), where the dashboard's Speed page reads them.
@MainActor
final class CommandTimer {
  /// In order: button down, button up, photo ready, request sent, first line of the reply
  /// back, first sound of the reply, last sound of the reply.
  static let stages = ["press", "release", "photo", "upload", "first_byte", "first_audio", "playback_done"]

  private let start: UInt64
  private(set) var marks: [String: Int] = ["press": 0]
  /// The backend's share, from the first sentence of the reply (or the whole reply).
  var serverMs: Int?
  /// The backend's split of `serverMs`: route, model, voice.
  var serverSplit: [String: Int]?
  /// How the command was given: "hold", "wake word", "typed", "gesture".
  var kind = "typed"
  /// Time before this timer started that the wearer was already waiting: for the wake word,
  /// from the last word heard to the command being taken.
  var leadMs = 0
  private var unsent: [String] = []
  /// The command these timings belong to. Stages marked before it is known are logged once
  /// it is set.
  var id = "" {
    didSet { flush() }
  }

  init(now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
    start = now
  }

  /// The first mark of a stage counts: "first_audio" is the first sentence, not the last.
  func mark(_ stage: String, now: UInt64 = DispatchTime.now().uptimeNanoseconds) {
    guard marks[stage] == nil else { return }
    marks[stage] = Int((max(now, start) - start) / 1_000_000)
    unsent.append(stage)
    flush()
  }

  private func flush() {
    guard !id.isEmpty else { return }
    for stage in unsent {
      Log.info("timing", stage, id, ["ms": "\(marks[stage] ?? 0)"])
    }
    unsent.removeAll()
  }
}

/// The phone's share of one command, for the Status tab: how long the photo took, the upload,
/// the backend and the first sound. Numbers only; no words.
struct LatencyRecord: Codable, Equatable, Identifiable {
  var id: String
  var at: Date
  var kind: String
  /// Release to the request leaving: photo, face blur, preparing the upload.
  var capture: Int?
  /// The request and the reply's first line on the network, the backend's own time taken out.
  var upload: Int?
  var server: Int?
  /// The reply's first line arriving to its first sound.
  var firstAudio: Int?
  /// Release (or, for the wake word, the last word heard) to the first sound.
  var total: Int?
  /// The wake word only: the last word heard to the command being taken (the silence wait).
  var lead: Int?
  /// The backend's share split: picking the mode, the model's first sentence, the voice.
  var pcRoute: Int?
  var pcModel: Int?
  var pcVoice: Int?

  /// "PC: pick 0.9 s, model 2.0 s, voice 0.3 s", or nil when the backend did not say.
  var pcLine: String? {
    let parts = [("pick", pcRoute), ("model", pcModel), ("voice", pcVoice)].compactMap { name, ms in
      ms.map { "\(name) \(Self.seconds($0))" }
    }
    var line = parts.isEmpty ? "" : "PC: " + parts.joined(separator: ", ")
    if let lead, lead > 0 { line = "end of speech \(Self.seconds(lead))" + (line.isEmpty ? "" : "; " + line) }
    return line.isEmpty ? nil : line
  }

  /// Nil when the command never reached the backend.
  static func make(
    id: String, at: Date, kind: String, marks: [String: Int], serverMs: Int?, leadMs: Int = 0,
    split: [String: Int]? = nil
  ) -> LatencyRecord? {
    guard let sent = marks["upload"], let back = marks["first_byte"] else { return nil }
    let release = marks["release"] ?? 0
    let network = max(0, back - sent)
    let server = serverMs.map { min(max(0, $0), network) }
    return LatencyRecord(
      id: id, at: at, kind: kind,
      capture: max(0, sent - release),
      upload: server.map { network - $0 } ?? network,
      server: server,
      firstAudio: marks["first_audio"].map { max(0, $0 - back) },
      total: marks["first_audio"].map { max(0, $0 - release) + max(0, leadMs) },
      lead: leadMs > 0 ? leadMs : nil,
      pcRoute: split?["route"], pcModel: split?["model"], pcVoice: split?["voice"])
  }

  /// "1.2 s", or a dash when not measured.
  static func seconds(_ ms: Int?) -> String {
    guard let ms else { return "\u{2014}" }
    return String(format: "%.1f s", Double(ms) / 1000)
  }
}

/// The last ten commands' timings, kept on the phone (numbers only).
enum LatencyLog {
  static let keep = 10
  private static let key = "latency.recent"

  static func load(from store: UserDefaults = .standard) -> [LatencyRecord] {
    guard let data = store.data(forKey: key) else { return [] }
    return (try? JSONDecoder().decode([LatencyRecord].self, from: data)) ?? []
  }

  /// Newest first, at most ten.
  static func adding(_ record: LatencyRecord, to list: [LatencyRecord]) -> [LatencyRecord] {
    Array(([record] + list.filter { $0.id != record.id }).prefix(keep))
  }

  static func save(_ list: [LatencyRecord], to store: UserDefaults = .standard) {
    if let data = try? JSONEncoder().encode(list) { store.set(data, forKey: key) }
  }

  /// The middle value of the wake-word answers, in milliseconds.
  static func wakeMedian(_ list: [LatencyRecord]) -> Int? {
    let times = list.filter { $0.kind == "wake word" }.compactMap(\.total).sorted()
    guard !times.isEmpty else { return nil }
    return times[times.count / 2]
  }
}
