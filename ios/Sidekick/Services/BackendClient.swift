import Foundation

/// Where the backend is and how to prove who we are. Kept in the Keychain, never in the build.
struct BackendConfig: Equatable {
  var baseURL: URL
  var token: String

  /// Accepts what a person types: trims spaces and a trailing slash, and needs a scheme and host.
  static func parse(url: String, token: String) -> BackendConfig? {
    var text = url.trimmingCharacters(in: .whitespacesAndNewlines)
    while text.hasSuffix("/") { text.removeLast() }
    let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
    guard let parsed = URL(string: text), let scheme = parsed.scheme?.lowercased(),
      scheme == "https" || scheme == "http", parsed.host?.isEmpty == false, !token.isEmpty
    else { return nil }
    return BackendConfig(baseURL: parsed, token: token)
  }
}

/// The backend's answer to a command: {speech, display, data}.
struct CommandReply: Codable, Equatable {
  struct Budget: Codable, Equatable {
    var spent_usd: Double?
    var cap_usd: Double?
  }

  struct Info: Codable, Equatable {
    var mode: String?
    /// The backend ignored a fragment (a word or two overheard): nothing is said or buzzed.
    var ignored: Bool?
    /// This reply ended a game; its speech starts with "Game ended."
    var game_ended: Bool?
    var cost_usd: Double?
    var budget: Budget?
    var saved: Bool?
    var replayed: Bool?
    /// True while the backend is waiting for an answer, such as during a game.
    var awaiting_reply: Bool?
    /// Set by a forget command: the one capture deleted, and "last", "today" or "everything".
    var forgot_id: String?
    var forgot_scope: String?
    /// Which step answered: no model, the fast model or the smart one.
    struct Route: Codable, Equatable {
      var step: String?
      var label: String?
      /// Why this model (the PC's model policy, Round C): "reading a receipt", or "a quick
      /// answer; moved up because the quick model passed it up". Empty when no model ran.
      var reason: String?
    }
    var route: Route?
    /// A glance reply's cards, for the Glance tab.
    var cards: [GlanceCard]?
    /// BCP 47 code when the spoken reply is not English.
    var speech_lang: String?
    /// "Where are my keys?": the capture whose photo shows the spot.
    var photo_capture_id: String?
    /// The backend's own time on the command (the plain, unstreamed reply).
    var server_ms: Int?
    /// That time split: "route", "model", "voice".
    var server_split: [String: Int]?
    /// Autocorrect: a misheard command the PC put right ("thank card" → "think hard").
    var heard: Heard?
    /// The PC asks before a costly or risky guess ("Think hard about refinancing?").
    var asking: Bool?
    /// This command said the one before again with a word put right: that card's ID.
    var corrects: String?
  }

  /// Spoken reply made by the backend. Absent when the backend has no voice set up.
  struct Audio: Codable, Equatable {
    var format: String
    var base64: String

    var wav: Data? { format == "wav" ? Data(base64Encoded: base64) : nil }
  }

  var speech: String
  var display: String
  var data: Info
  var audio: Audio?
}

/// The voices the backend can speak with.
struct VoiceList: Codable, Equatable {
  struct Option: Codable, Equatable, Identifiable {
    var id: String
    var label: String
  }

  var available: Bool
  var `default`: String?
  var voices: [Option]
}

struct BackendStatus: Codable, Equatable {
  var version: String
  var spend_today_usd: Double
  var spend_month_usd: Double
  var budget_usd: Double
  /// Web searches for live answers today, and their daily limit.
  var live_today_usd: Double?
  var live_cap_usd: Double?
  /// "Think hard" answers today (the deep tier), and their daily limit.
  var deep_today_usd: Double?
  var deep_cap_usd: Double?
  /// Optional backend features and whether they are switched on in the PC's .env file.
  struct Features: Codable, Equatable {
    var cost_routing: Bool?
    var translator: Bool?
    var morning_brief: Bool?
    var deep: Bool?
    var promises: Bool?
    var stories: Bool?
    var triggers: Bool?
    var mcp: Bool?
    var review: Bool?
  }
  var features: Features?
}

struct LogEntry: Codable, Equatable {
  var ts: String
  var level: String
  var source: String
  var event: String
  var message: String
  var data: [String: String]
}

enum BackendError: LocalizedError {
  case unreachable(String)
  case badToken
  case rejected(Int, String)
  case server(Int)

  var errorDescription: String? {
    switch self {
    case .unreachable(let why): return "PC not reachable. \(why)"
    case .badToken: return "The backend rejected the token."
    case .rejected(let code, let detail): return "The backend refused the command (\(code)). \(detail)"
    case .server(let code): return "The backend had an error (\(code))."
    }
  }

  /// What a status code outside 200 to 499 means. 502, 503 and 504 come from the Tailscale
  /// proxy on the PC when `sidekick serve` isn't running behind it: the PC is not reachable,
  /// which is not an error in the backend. Shown as such since the phone test of Dec 17, when
  /// a stopped PC read "The backend had an error (502)". The code itself is not shown: the
  /// three mean the same thing, and "(502)" on the card read like a fault (phone test of Dec 18).
  static func failed(_ code: Int) -> BackendError {
    switch code {
    case 502, 503, 504: return .unreachable("Sidekick isn't running on it.")
    default: return .server(code)
    }
  }

  /// Worth trying again later: the command itself was fine.
  var shouldRetry: Bool {
    switch self {
    case .unreachable, .server, .badToken: return true
    case .rejected: return false
    }
  }
}

/// A command waiting to be sent. The image, if any, is already face-blurred.
struct PendingCommand: Codable, Equatable, Identifiable {
  var id: String
  var transcript: String
  var time: String
  var hasImage: Bool
  /// A shop barcode read from the photo on the phone, for a price check.
  var barcode: String? = nil
  /// Where the wearer roughly is, to a tenth of a degree, and only for a question that needs
  /// it ("what's the weather", "near me"). Left out of `CodingKeys` on purpose: the offline
  /// queue is written to disk, and a location must never be.
  var lat: Double? = nil
  var lon: Double? = nil
  /// "Save that": the last two minutes heard, as text. Also left out of `CodingKeys`: what was
  /// heard is never written to disk, so a "save that" is not kept in the offline queue.
  var buffer: String? = nil
  /// Spoken (the talk button, the wake word, a glasses button): the backend may drop it as a
  /// fragment. Typed text is always run.
  var heard: Bool? = nil
  /// What to do with it while the PC can't be reached. Set when it is first sent, from the
  /// PC's routing rules. Not sent to the PC: it is only read from the offline queue.
  var offline: OfflineKind? = nil

  enum CodingKeys: String, CodingKey { case id, transcript, time, hasImage, barcode, heard, offline }
}

struct BackendClient {
  let config: BackendConfig
  var session: URLSession = .shared

  static func isoNow() -> String {
    ISO8601DateFormatter().string(from: Date())
  }

  /// Builds a multipart/form-data body. Pure, so it can be unit tested.
  static func multipartBody(fields: [(String, String)], jpeg: Data?, boundary: String) -> Data {
    var body = Data()
    for (name, value) in fields {
      body.append("--\(boundary)\r\n".data(using: .utf8)!)
      body.append("Content-Disposition: form-data; name=\"\(name)\"\r\n\r\n".data(using: .utf8)!)
      body.append("\(value)\r\n".data(using: .utf8)!)
    }
    if let jpeg {
      body.append("--\(boundary)\r\n".data(using: .utf8)!)
      body.append(
        "Content-Disposition: form-data; name=\"images\"; filename=\"photo.jpg\"\r\n".data(using: .utf8)!)
      body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
      body.append(jpeg)
      body.append("\r\n".data(using: .utf8)!)
    }
    body.append("--\(boundary)--\r\n".data(using: .utf8)!)
    return body
  }

  private func request(_ path: String, method: String, timeout: TimeInterval) -> URLRequest {
    var req = URLRequest(url: config.baseURL.appendingPathComponent(path))
    req.httpMethod = method
    req.timeoutInterval = timeout
    req.setValue("Bearer \(config.token)", forHTTPHeaderField: "Authorization")
    return req
  }

  /// `left` is called once the PC has answered at all, whatever it answered: the request's
  /// content has left the phone then, and not before (the "What left my phone" card).
  private func send(_ req: URLRequest, left: (() -> Void)? = nil) async throws -> Data {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: req)
    } catch {
      throw BackendError.unreachable(error.localizedDescription)
    }
    left?()
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    switch code {
    case 200..<300: return data
    case 401: throw BackendError.badToken
    case 400..<500:
      throw BackendError.rejected(code, String(data: data.prefix(300), encoding: .utf8) ?? "")
    default: throw BackendError.failed(code)
    }
  }

  private func commandRequest(_ path: String, _ command: PendingCommand, jpeg: Data?, voice: String?) -> URLRequest {
    let boundary = "sidekick-\(UUID().uuidString)"
    var req = request(path, method: "POST", timeout: 45)
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    var fields: [(String, String)] = [
      ("id", command.id), ("transcript", command.transcript), ("time", command.time), ("audio", "true"),
    ]
    if let voice { fields.append(("voice", voice)) }
    if let barcode = command.barcode { fields.append(("barcode", barcode)) }
    if let buffer = command.buffer { fields.append(("buffer", buffer)) }
    if command.heard == true { fields.append(("heard", "true")) }
    if let lat = command.lat, let lon = command.lon {
      fields.append(("lat", String(lat)))
      fields.append(("lon", String(lon)))
    }
    req.httpBody = Self.multipartBody(fields: fields, jpeg: jpeg, boundary: boundary)
    return req
  }

  /// The "What left my phone" card: a command reached the PC. Sizes only.
  private func noteLeft(_ command: PendingCommand, jpeg: Data?) {
    let words = command.transcript.utf8.count + (command.buffer?.utf8.count ?? 0) + (command.barcode?.utf8.count ?? 0)
    Outbound.shared.note(.words, bytes: words)
    if let jpeg { Outbound.shared.note(.photo, bytes: jpeg.count) }
    if command.lat != nil { Outbound.shared.note(.location) }
  }

  /// POST /v1/command. The id makes a retry safe: the backend never runs one id twice.
  func sendCommand(_ command: PendingCommand, jpeg: Data?, voice: String? = nil) async throws -> CommandReply {
    let data = try await send(commandRequest("v1/command", command, jpeg: jpeg, voice: voice)) {
      noteLeft(command, jpeg: jpeg)
    }
    return try JSONDecoder().decode(CommandReply.self, from: data)
  }

  /// POST /v1/command through a background upload, for a photo sent while the phone is locked:
  /// iOS finishes it even if it suspends the app. The reply arrives whole, not by sentence.
  func sendCommandInBackground(_ command: PendingCommand, jpeg: Data?, voice: String? = nil) async throws -> CommandReply {
    let req = commandRequest("v1/command", command, jpeg: jpeg, voice: voice)
    let data: Data
    let code: Int
    do {
      (data, code) = try await PocketUploader.shared.upload(req, body: req.httpBody ?? Data())
    } catch {
      throw BackendError.unreachable(error.localizedDescription)
    }
    if code != 0 { noteLeft(command, jpeg: jpeg) }
    switch code {
    case 200..<300: return try JSONDecoder().decode(CommandReply.self, from: data)
    case 401: throw BackendError.badToken
    case 400..<500:
      throw BackendError.rejected(code, String(data: data.prefix(300), encoding: .utf8) ?? "")
    case 0: throw BackendError.unreachable("No answer from the backend.")
    default: throw BackendError.failed(code)
    }
  }

  /// POST /v1/command/stream: the same command, but each sentence of the spoken reply is
  /// handed to `onSentence` as soon as the backend has it, before the reply is complete.
  /// `onTitle` gets what a "think hard" is working on meanwhile.
  /// The same id rule applies, so a retry after a broken connection runs nothing twice.
  func streamCommand(
    _ command: PendingCommand, jpeg: Data?, voice: String? = nil,
    onTitle: @MainActor @Sendable (String) -> Void,
    onSentence: @MainActor @Sendable (StreamEvent.Sentence) -> Void
  ) async throws -> CommandReply {
    let req = commandRequest("v1/command/stream", command, jpeg: jpeg, voice: voice)
    let bytes: URLSession.AsyncBytes
    let response: URLResponse
    do {
      (bytes, response) = try await session.bytes(for: req)
    } catch {
      throw BackendError.unreachable(error.localizedDescription)
    }
    noteLeft(command, jpeg: jpeg)
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    guard (200..<300).contains(code) else {
      var detail = Data()
      do {
        for try await byte in bytes {
          detail.append(byte)
          if detail.count >= 300 { break }
        }
      } catch {
        // The status code is enough to go on.
      }
      switch code {
      case 401: throw BackendError.badToken
      case 400..<500: throw BackendError.rejected(code, String(data: detail, encoding: .utf8) ?? "")
      default: throw BackendError.failed(code)
      }
    }
    do {
      for try await line in bytes.lines {
        guard let event = StreamEvent.parse(line) else { continue }
        switch event {
        case .sentence(let sentence): await onSentence(sentence)
        case .title(let title): await onTitle(title)
        case .done(let reply): return reply
        case .failed(let detail): throw BackendError.rejected(422, detail)
        }
      }
    } catch let error as BackendError {
      throw error
    } catch {
      throw BackendError.unreachable(error.localizedDescription)
    }
    throw BackendError.unreachable("The reply stopped before it was complete.")
  }

  /// GET /v1/router: the rules for deciding on the phone whether a command needs a photo.
  func photoRules() async throws -> PhotoRules {
    let data = try await send(request("v1/router", method: "GET", timeout: 10))
    return try JSONDecoder().decode(PhotoRules.self, from: data)
  }

  /// GET /v1/vocabulary: the words the recognisers are told to expect (autocorrect).
  func vocabulary() async throws -> Vocabulary {
    let data = try await send(request("v1/vocabulary", method: "GET", timeout: 10))
    return try JSONDecoder().decode(Vocabulary.self, from: data)
  }

  /// GET /v1/controls: the silent-controls mapping and the lists an editor needs.
  func controls() async throws -> ControlsBundle {
    let data = try await send(request("v1/controls", method: "GET", timeout: 10))
    return try JSONDecoder().decode(ControlsBundle.self, from: data)
  }

  /// PUT /v1/controls. The backend checks the mapping and answers with the stored one.
  func saveControls(_ mapping: ControlsMapping) async throws -> ControlsBundle {
    var req = request("v1/controls", method: "PUT", timeout: 10)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(mapping)
    return try JSONDecoder().decode(ControlsBundle.self, from: try await send(req))
  }

  func resetControls() async throws -> ControlsBundle {
    let data = try await send(request("v1/controls/reset", method: "POST", timeout: 10))
    return try JSONDecoder().decode(ControlsBundle.self, from: data)
  }

  /// POST /v1/frames: keeps a photo in memory without asking a model anything.
  func sendFrame(_ jpeg: Data, labels: String) async throws {
    let boundary = "sidekick-\(UUID().uuidString)"
    var req = request("v1/frames", method: "POST", timeout: 30)
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    var body = Self.multipartBody(
      fields: [("labels", labels), ("time", Self.isoNow())], jpeg: nil, boundary: boundary)
    // Put the picture in front of the closing line that multipartBody wrote.
    let closing = "--\(boundary)--\r\n".data(using: .utf8)!
    body.removeLast(closing.count)
    body.append("--\(boundary)\r\n".data(using: .utf8)!)
    body.append("Content-Disposition: form-data; name=\"image\"; filename=\"photo.jpg\"\r\n".data(using: .utf8)!)
    body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
    body.append(jpeg)
    body.append("\r\n".data(using: .utf8)!)
    body.append(closing)
    req.httpBody = body
    _ = try await send(req) { Outbound.shared.note(.frame, bytes: jpeg.count + labels.utf8.count) }
  }

  func voices() async throws -> VoiceList {
    let data = try await send(request("v1/voices", method: "GET", timeout: 10))
    return try JSONDecoder().decode(VoiceList.self, from: data)
  }

  /// Audio for a fixed phrase, in the chosen voice.
  func speak(_ text: String, voice: String?) async throws -> Data {
    struct Body: Encodable {
      var text: String
      var voice: String?
    }
    struct Answer: Decodable { var audio: CommandReply.Audio }
    var req = request("v1/speak", method: "POST", timeout: 30)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(Body(text: text, voice: voice))
    let data = try await send(req) { Outbound.shared.note(.speech, bytes: text.utf8.count) }
    let answer = try JSONDecoder().decode(Answer.self, from: data)
    guard let wav = answer.audio.wav else { throw BackendError.server(0) }
    return wav
  }

  func sendLogs(_ entries: [LogEntry]) async throws {
    var req = request("v1/logs", method: "POST", timeout: 15)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(["entries": entries])
    _ = try await send(req) { Outbound.shared.note(.logs, times: entries.count) }
  }

  /// GET /v1/phone-copy: spots, open reminders and the shopping list, to keep for offline use.
  func phoneCopy() async throws -> PhoneCopy {
    let data = try await send(request("v1/phone-copy", method: "GET", timeout: 10))
    return try JSONDecoder().decode(PhoneCopy.self, from: data)
  }

  func status() async throws -> BackendStatus {
    let data = try await send(request("v1/status", method: "GET", timeout: 10))
    return try JSONDecoder().decode(BackendStatus.self, from: data)
  }

  // The Brain and Glance tabs. All of these read saved data on the PC; no model is called.

  private func get<T: Decodable>(_ path: String, query: [URLQueryItem] = [], as type: T.Type) async throws -> T {
    var req = request(path, method: "GET", timeout: 10)
    if !query.isEmpty, let url = req.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) {
      parts.queryItems = query
      req.url = parts.url
    }
    return try JSONDecoder().decode(type, from: try await send(req))
  }

  func timeline(search: String = "", everything: Bool = false) async throws -> BrainTimeline {
    var query = search.isEmpty ? [] : [URLQueryItem(name: "q", value: search)]
    if everything { query.append(URLQueryItem(name: "all", value: "true")) }
    let found = try await get("v1/brain/timeline", query: query, as: BrainTimeline.self)
    // Words typed into the Brain tab's search are words that left the phone too.
    if !search.isEmpty { Outbound.shared.note(.words, bytes: search.utf8.count) }
    return found
  }

  func reminders() async throws -> BrainReminders {
    try await get("v1/brain/reminders", as: BrainReminders.self)
  }

  /// Ticks a reminder off, or puts it back. Returns the reminders as they are afterwards.
  func setReminder(_ id: Int, done: Bool) async throws -> BrainReminders {
    let boundary = "sidekick-\(UUID().uuidString)"
    var req = request("v1/brain/reminders/\(id)", method: "POST", timeout: 10)
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    req.httpBody = Self.multipartBody(fields: [("done", done ? "true" : "false")], jpeg: nil, boundary: boundary)
    return try JSONDecoder().decode(BrainReminders.self, from: try await send(req))
  }

  func dayStats(days: Int = 14) async throws -> DayStats {
    try await get("v1/stats/days", query: [URLQueryItem(name: "days", value: String(days))], as: DayStats.self)
  }

  /// The Visual Coach: one square of the cube fixed on Glance (`index` 0-53, the PC's order).
  func fixSticker(index: Int, colour: String) async throws -> StickerFixReply {
    struct Body: Encodable {
      var index: Int
      var colour: String
    }
    var req = request("v1/coach/sticker", method: "POST", timeout: 15)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(Body(index: index, colour: colour))
    let data = try await send(req) { Outbound.shared.note(.coachFix, bytes: req.httpBody?.count ?? 0) }
    return try JSONDecoder().decode(StickerFixReply.self, from: data)
  }

  func nowDeck() async throws -> NowDeck {
    try await get("v1/glance/now", as: NowDeck.self)
  }

  /// Brain 2.0: the morning brief. 404 (`BackendError.rejected`) while the PC's switch is off.
  func morningBrief() async throws -> MorningBriefReply {
    try await get("v1/brief/morning", as: MorningBriefReply.self)
  }

  /// Status > Phone test: the current round's steps (Round B.3, Part B).
  func phoneTest() async throws -> PhoneTestPlan {
    try await get("v1/phone-test", as: PhoneTestPlan.self)
  }

  /// Brain 2.0: the "next time" triggers the phone watches for. 404 while the PC's switch is off.
  func triggers() async throws -> TriggerList {
    try await get("v1/triggers", as: TriggerList.self)
  }

  /// Tells the PC a trigger fired. The request has no body: the PC learns which, not where.
  func triggerFired(_ id: Int) async throws {
    _ = try await send(request("v1/triggers/\(id)/fired", method: "POST", timeout: 10)) {
      Outbound.shared.note(.trigger)
    }
  }

  /// Brain 2.0: the quiz that is due, if one is. 404 while the PC's switch is off.
  func reviewDue() async throws -> ReviewDue {
    try await get("v1/review/due", as: ReviewDue.self)
  }

  /// The quiz was said aloud: the PC moves it to its next interval.
  func reviewAsked(_ id: Int) async throws -> ReviewAsked {
    let data = try await send(request("v1/review/\(id)/asked", method: "POST", timeout: 10))
    return try JSONDecoder().decode(ReviewAsked.self, from: data)
  }

  /// "Forget this": deletes one capture on the PC, with its photo and everything read from it.
  func forget(_ id: String) async throws {
    _ = try await send(request("v1/captures/\(id)", method: "DELETE", timeout: 10))
  }

  /// The stored photo of a capture, already face-blurred when it was taken.
  func captureImage(_ id: String) async throws -> Data {
    try await send(request("v1/captures/\(id)/image", method: "GET", timeout: 15))
  }
}
