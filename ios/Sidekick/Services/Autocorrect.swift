import Foundation

/// Autocorrect on the phone (Round C finish). The PC puts misheard commands right; the phone
/// does two things: tells Apple's recognisers which words to expect, and shows on the reply
/// card what was heard and what it was taken as ("Heard: thank card → think hard").

/// GET /v1/vocabulary: Sidekick's command phrases, puzzle words, the names and places the
/// Brain holds and the mishearing fixes approved on the Tuning page.
struct Vocabulary: Codable, Equatable {
  var version: String
  var phrases: [String]
  var names: [String]

  /// Apple suggests about a hundred short phrases at most.
  static let most = 100

  /// What the recognisers are given: names first (the words most often misheard), then the
  /// phrases, each once, at most `most`.
  var hints: [String] {
    var out: [String] = []
    for word in names + phrases where !out.contains(word) {
      out.append(word)
      if out.count == Self.most { break }
    }
    return out
  }

  /// Used until the PC has sent its own, and when it can't be reached.
  static let builtIn = Vocabulary(
    version: "",
    phrases: [
      "think hard", "save that", "forget that", "forget today", "next face", "stop coaching", "start over",
      "check my cube", "give me a hint", "tell me more", "keep going", "stop translating", "sudoku", "Rubik's",
      "trivia",
    ],
    names: [])
}

/// The vocabulary in use. Set on the main actor when the PC sends a new one; read by the
/// recognisers from any thread (hence the lock). Kept on the phone for when the PC is off.
enum VocabularyStore {
  static let key = "vocabulary.last"

  private static let lock = NSLock()
  private static var kept: Vocabulary = load()

  static var current: Vocabulary {
    lock.lock()
    defer { lock.unlock() }
    return kept
  }

  static func load(from store: UserDefaults = .standard) -> Vocabulary {
    guard let data = store.data(forKey: key) else { return .builtIn }
    do {
      return try JSONDecoder().decode(Vocabulary.self, from: data)
    } catch {
      let why = error.localizedDescription
      Task { @MainActor in Log.warn("vocabulary", "unreadable", why) }
      return .builtIn
    }
  }

  /// True when the PC's list is newer than the one in use (its version differs).
  static func isStale(_ version: String?) -> Bool {
    guard let version, !version.isEmpty else { return false }
    return version != current.version
  }

  /// Fetches the PC's list when `version` (from GET /v1/controls) differs from the one in use.
  /// It is used from the next listening session; the words stay on the phone.
  @MainActor
  static func refresh(_ version: String?, from client: BackendClient, persist: Bool) async {
    guard isStale(version) else { return }
    do {
      let words = try await client.vocabulary()
      if adopt(words, persist: persist) {
        Log.info("vocabulary", "adopted", "", ["phrases": "\(words.phrases.count)", "names": "\(words.names.count)"])
      }
    } catch {
      Log.warn("vocabulary", "fetch_failed", error.localizedDescription)
    }
  }

  /// The PC's list: used from the next listening session on and, unless `persist` is false
  /// (UI tests), kept. True when it changed.
  @discardableResult
  static func adopt(_ vocabulary: Vocabulary, persist: Bool = true) -> Bool {
    lock.lock()
    let changed = vocabulary != kept
    kept = vocabulary
    lock.unlock()
    if changed, persist {
      do {
        UserDefaults.standard.set(try JSONEncoder().encode(vocabulary), forKey: key)
      } catch {
        let why = error.localizedDescription
        Task { @MainActor in Log.warn("vocabulary", "not_kept", why) }
      }
    }
    return changed
  }
}

extension CommandReply.Info {
  /// What the PC heard and what it took it as: "thank card" → "think hard".
  struct Heard: Codable, Equatable {
    var said: String
    var meant: String
    /// rule, context, name, learned, model, asked
    var how: String
  }
}

extension HistoryItem {
  /// The card's "Heard:" line, from a reply that corrected a mishearing.
  mutating func apply(heard: CommandReply.Info.Heard?) {
    self.heard = heard.map { "\($0.said) → \($0.meant)" }
  }
}
