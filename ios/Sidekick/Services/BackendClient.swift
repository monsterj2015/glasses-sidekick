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
    var cost_usd: Double?
    var budget: Budget?
    var saved: Bool?
    var replayed: Bool?
  }

  var speech: String
  var display: String
  var data: Info
}

struct BackendStatus: Codable, Equatable {
  var version: String
  var spend_today_usd: Double
  var spend_month_usd: Double
  var budget_usd: Double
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
    case .unreachable(let why): return "Can't reach the backend. \(why)"
    case .badToken: return "The backend rejected the token."
    case .rejected(let code, let detail): return "The backend refused the command (\(code)). \(detail)"
    case .server(let code): return "The backend had an error (\(code))."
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

  private func send(_ req: URLRequest) async throws -> Data {
    let data: Data
    let response: URLResponse
    do {
      (data, response) = try await session.data(for: req)
    } catch {
      throw BackendError.unreachable(error.localizedDescription)
    }
    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
    switch code {
    case 200..<300: return data
    case 401: throw BackendError.badToken
    case 400..<500:
      throw BackendError.rejected(code, String(data: data.prefix(300), encoding: .utf8) ?? "")
    default: throw BackendError.server(code)
    }
  }

  /// POST /v1/command. The id makes a retry safe: the backend never runs one id twice.
  func sendCommand(_ command: PendingCommand, jpeg: Data?) async throws -> CommandReply {
    let boundary = "sidekick-\(UUID().uuidString)"
    var req = request("v1/command", method: "POST", timeout: 45)
    req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
    req.httpBody = Self.multipartBody(
      fields: [("id", command.id), ("transcript", command.transcript), ("time", command.time)],
      jpeg: jpeg,
      boundary: boundary)
    let data = try await send(req)
    return try JSONDecoder().decode(CommandReply.self, from: data)
  }

  func sendLogs(_ entries: [LogEntry]) async throws {
    var req = request("v1/logs", method: "POST", timeout: 15)
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONEncoder().encode(["entries": entries])
    _ = try await send(req)
  }

  func status() async throws -> BackendStatus {
    let data = try await send(request("v1/status", method: "GET", timeout: 10))
    return try JSONDecoder().decode(BackendStatus.self, from: data)
  }
}
