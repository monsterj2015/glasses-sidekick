import Foundation
import Security

/// Backend URL and token in the iOS Keychain (SPEC section 3: no secrets compiled into the app).
enum Keychain {
  private static let service = "com.collan.sidekick.backend"

  static func set(_ value: String, for account: String) {
    let base: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    SecItemDelete(base as CFDictionary)
    var add = base
    add[kSecValueData as String] = Data(value.utf8)
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
    SecItemAdd(add as CFDictionary, nil)
  }

  static func get(_ account: String) -> String? {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
      kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var out: AnyObject?
    guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess,
      let data = out as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }

  static func loadConfig() -> BackendConfig? {
    guard let url = get("url"), let token = get("token") else { return nil }
    return BackendConfig.parse(url: url, token: token)
  }

  static func save(_ config: BackendConfig) {
    set(config.baseURL.absoluteString, for: "url")
    set(config.token, for: "token")
  }
}

/// Commands that could not be sent yet, kept on disk until the backend answers.
/// One folder per command: meta.json plus photo.jpg (already face-blurred).
struct OfflineQueue {
  let folder: URL

  init(folder: URL? = nil) {
    let base =
      folder
      ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("queue", isDirectory: true)
    self.folder = base
    try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
  }

  private func dir(_ id: String) -> URL { folder.appendingPathComponent(id, isDirectory: true) }

  func add(_ command: PendingCommand, jpeg: Data?) throws {
    let target = dir(command.id)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    if let jpeg {
      try jpeg.write(to: target.appendingPathComponent("photo.jpg"), options: .atomic)
    }
    // meta.json goes last: a folder without it is an unfinished write and is ignored.
    try JSONEncoder().encode(command).write(
      to: target.appendingPathComponent("meta.json"), options: .atomic)
  }

  /// Oldest first.
  func pending() -> [PendingCommand] {
    let dirs = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
    return dirs.compactMap { url -> PendingCommand? in
      guard let data = try? Data(contentsOf: url.appendingPathComponent("meta.json")) else { return nil }
      return try? JSONDecoder().decode(PendingCommand.self, from: data)
    }
    .sorted { $0.time < $1.time }
  }

  func photo(for id: String) -> Data? {
    try? Data(contentsOf: dir(id).appendingPathComponent("photo.jpg"))
  }

  func remove(_ id: String) {
    try? FileManager.default.removeItem(at: dir(id))
  }
}

/// When the sideloaded signature runs out, read from the provisioning profile inside the app.
enum SigningInfo {
  /// Pulls ExpirationDate out of an embedded.mobileprovision file's bytes.
  static func expiry(fromProfile data: Data) -> Date? {
    // The profile is a signed blob with a plain XML plist in the middle.
    guard let start = data.range(of: Data("<?xml".utf8)),
      let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex)
    else { return nil }
    let xml = data.subdata(in: start.lowerBound..<end.upperBound)
    let plist = try? PropertyListSerialization.propertyList(from: xml, format: nil)
    return (plist as? [String: Any])?["ExpirationDate"] as? Date
  }

  static func expiry() -> Date? {
    guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
      let data = try? Data(contentsOf: url)
    else { return nil }  // simulator builds have no profile
    return expiry(fromProfile: data)
  }

  static func daysLeft(now: Date = Date()) -> Int? {
    guard let date = expiry() else { return nil }
    return max(0, Int(date.timeIntervalSince(now) / 86_400))
  }
}
