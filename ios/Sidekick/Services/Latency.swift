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
  }

  case sentence(Sentence)
  case done(CommandReply)
  case failed(String)

  private struct Line: Decodable {
    var event: String
    var index: Int?
    var text: String?
    var audio: CommandReply.Audio?
    var lang: String?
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
      return .sentence(Sentence(index: parsed.index ?? 0, text: text, audio: parsed.audio, lang: parsed.lang))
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
