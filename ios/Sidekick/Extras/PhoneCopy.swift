import CryptoKit
import Foundation
import Security

/// Small secrets that stay on this phone only: they are not synced and not in a backup that
/// is restored to another device. Used for the phone copy's key and the direct-mode API key.
enum DeviceSecrets {
  private static let service = "com.collan.sidekick.extras"

  private static func base(_ account: String) -> [String: Any] {
    [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
  }

  static func set(_ value: Data?, for account: String) {
    SecItemDelete(base(account) as CFDictionary)
    guard let value else { return }
    var add = base(account)
    add[kSecValueData as String] = value
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    SecItemAdd(add as CFDictionary, nil)
  }

  static func get(_ account: String) -> Data? {
    var query = base(account)
    query[kSecReturnData as String] = true
    query[kSecMatchLimit as String] = kSecMatchLimitOne
    var out: AnyObject?
    guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess else { return nil }
    return out as? Data
  }
}

/// What the backend's GET /v1/phone-copy returns: where things are, open reminders and the
/// shopping list. Nothing else is kept on the phone.
struct PhoneCopy: Codable, Equatable {
  struct Spot: Codable, Equatable {
    var item: String
    var key: String
    var place: String
    var saved_at: String
  }

  struct Reminder: Codable, Equatable {
    var text: String
    var due: String?
    var kind: String?
  }

  var made_at: String
  var spots: [Spot]
  var reminders: [Reminder]
  var shopping: [String]

  var madeAt: Date? {
    // The backend writes microseconds, which the system's parser does not take.
    let whole = made_at.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
    return ISO8601DateFormatter().date(from: whole)
  }
}

/// The copy on disk, encrypted with AES-GCM. The key lives in the Keychain, on this phone only.
struct PhoneCopyStore {
  var file: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("phone-copy.bin")
  var keyAccount = "phone-copy-key"

  private func key(create: Bool) -> SymmetricKey? {
    if let saved = DeviceSecrets.get(keyAccount), saved.count == 32 { return SymmetricKey(data: saved) }
    guard create else { return nil }
    let made = SymmetricKey(size: .bits256)
    DeviceSecrets.set(made.withUnsafeBytes { Data($0) }, for: keyAccount)
    return made
  }

  static func seal(_ copy: PhoneCopy, with key: SymmetricKey) throws -> Data {
    let plain = try JSONEncoder().encode(copy)
    guard let sealed = try AES.GCM.seal(plain, using: key).combined else {
      throw CocoaError(.coderInvalidValue)
    }
    return sealed
  }

  static func open(_ sealed: Data, with key: SymmetricKey) throws -> PhoneCopy {
    let plain = try AES.GCM.open(AES.GCM.SealedBox(combined: sealed), using: key)
    return try JSONDecoder().decode(PhoneCopy.self, from: plain)
  }

  func save(_ copy: PhoneCopy) throws {
    guard let key = key(create: true) else { throw CocoaError(.fileWriteNoPermission) }
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    // Readable after the first unlock, so it still answers with the phone locked in a pocket.
    try Self.seal(copy, with: key).write(
      to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
  }

  func load() -> PhoneCopy? {
    guard let key = key(create: false), let sealed = try? Data(contentsOf: file) else { return nil }
    return try? Self.open(sealed, with: key)
  }

  /// Deletes the copy and its key.
  func clear() {
    try? FileManager.default.removeItem(at: file)
    DeviceSecrets.set(nil, for: keyAccount)
  }
}

/// Answers from the phone's copy, for when the PC can't be reached. Pure, so it is unit tested.
enum PhoneCopyAnswers {
  private static let filler: Set<String> = ["my", "the", "our", "a", "an", "some", "this", "that", "these", "those"]

  /// The backend's loose matching key: "My Keys" and "the key" both become "key".
  static func key(_ name: String) -> String {
    let lower = name.lowercased()
    var words: [String] = []
    var word = ""
    for character in lower {
      if character.isASCII, character.isLetter || character.isNumber {
        word.append(character)
      } else if !word.isEmpty {
        words.append(word)
        word = ""
      }
    }
    if !word.isEmpty { words.append(word) }
    return words.filter { !filler.contains($0) }
      .map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 }
      .joined(separator: " ")
  }

  /// "2 hours ago", for saying how old the copy is.
  static func age(_ made: Date?, now: Date) -> String {
    guard let made else { return "at an unknown time" }
    let minutes = Int(now.timeIntervalSince(made) / 60)
    if minutes < 2 { return "just now" }
    if minutes < 90 { return "\(minutes) minutes ago" }
    let hours = minutes / 60
    if hours < 36 { return "\(hours) hours ago" }
    return "\(hours / 24) days ago"
  }

  static func answer(_ said: String, from copy: PhoneCopy, now: Date = Date()) -> LocalReply? {
    let text = said.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?")))
    let lower = text.lowercased()
    let note = "From the phone's copy, made \(age(copy.madeAt, now: now)). The PC can't be reached."
    let route = "Phone copy (offline)"

    if let found = PhoneActionParser.groups(
      #"^where(?:'s| is| are| did i (?:put|leave))\s+(.+)$"#, text)
    {
      let wanted = key(found[1])
      guard !wanted.isEmpty else { return nil }
      guard let spot = copy.spots.first(where: { $0.key == wanted }) else {
        let none = "I don't have a spot for \(found[1]) in the phone's copy."
        return LocalReply(speech: none, display: "\(none)\n\(note)", route: route, ok: false)
      }
      let name = spot.item.prefix(1).uppercased() + spot.item.dropFirst()
      return LocalReply(
        speech: "\(name): \(spot.place). That's from the phone's copy.",
        display: "\(name)\nWhere: \(spot.place)\n\(note)", route: route)
    }
    if lower.contains("shopping list"), !PhotoRules.matches(#"\b(?:add|put|remove|delete|take|cross|clear)\b"#, lower) {
      if copy.shopping.isEmpty {
        return LocalReply(
          speech: "Your shopping list was empty in the phone's copy.", display: "Shopping list: empty\n\(note)",
          route: route)
      }
      let spoken = copy.shopping.prefix(8).joined(separator: ", ")
      let more = copy.shopping.count > 8 ? ", and \(copy.shopping.count - 8) more" : ""
      return LocalReply(
        speech: "On your list: \(spoken)\(more).",
        display: "Shopping list\n" + copy.shopping.map { "• \($0)" }.joined(separator: "\n") + "\n\(note)",
        route: route)
    }
    if PhotoRules.matches(#"\b(?:my reminders|what do i (?:need|have) to do|what(?:'s| is) due)\b"#, lower) {
      if copy.reminders.isEmpty {
        return LocalReply(
          speech: "No open reminders in the phone's copy.", display: "Reminders: none\n\(note)", route: route)
      }
      let lines = copy.reminders.map { reminder -> String in
        if let due = reminder.due { return "• \(reminder.text) (due \(due))" }
        return "• \(reminder.text)"
      }
      let spoken = copy.reminders.prefix(4).map(\.text).joined(separator: ". ")
      let more = copy.reminders.count > 4 ? " And \(copy.reminders.count - 4) more on your phone." : ""
      return LocalReply(
        speech: "\(copy.reminders.count) open. \(spoken).\(more)",
        display: "Reminders\n" + lines.joined(separator: "\n") + "\n\(note)", route: route)
    }
    return nil
  }
}
