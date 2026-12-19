import MWDATMockDeviceTestClient
import XCTest

@MainActor
extension XCUIApplication {
  /// Opens a tab and waits until it is the chosen one. On a slow runner a tab tap was lost once
  /// and the test went on reading the Home screen (run 50238764571), so it taps up to three times.
  func openTab(_ name: String) {
    let tab = tabBars.buttons[name]
    // `exists` first: reading a property of an element that isn't there fails the test.
    let chosen = NSPredicate(format: "exists == true AND isSelected == true")
    for _ in 0..<3 {
      tab.tap()
      if XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: chosen, object: tab)], timeout: 5) == .completed {
        return
      }
    }
    // Not a failure here: the test's next wait says what is missing. This line shows in the log
    // if `isSelected` ever stops working, which would cost three taps on every tab.
    XCTContext.runActivity(named: "The \(name) tab was not chosen after three taps") { _ in }
  }
}

@MainActor
extension XCTestCase {
  /// Keeps a picture of the screen when the test has failed: CI uploads it with the logs, and
  /// XCTest took none of its own in these tests. The whole screen, so it works whatever state
  /// the app is in.
  func keepScreenIfFailed() {
    guard let run = testRun, run.totalFailureCount > 0 else { return }
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = "Screen after the failure"
    shot.lifetime = .keepAlways
    add(shot)
  }
}

/// The app's mock-glasses test server, as the tests reach it.
@MainActor
enum MockServer {
  /// A client for the server once the app has written its port. `MockDeviceTestClient` reads
  /// the port file once, when it is made: made before the app wrote it (run 50519316627, after
  /// a 60-second idle stall at launch) it kept port 0 and could never connect, however long it
  /// waited. So the port is read here, and the client is made with it. Nil, with a line in the
  /// test's log, when no port came within the time limit.
  static func client(portFile: String, timeout: TimeInterval = 30) -> MockDeviceTestClient? {
    let written = XCTNSPredicateExpectation(
      predicate: NSPredicate { _, _ in MockServer.port(in: portFile) != nil }, object: nil)
    guard XCTWaiter().wait(for: [written], timeout: timeout) == .completed, let port = port(in: portFile) else {
      XCTContext.runActivity(named: "The app wrote no server port in \(Int(timeout)) s") { _ in }
      return nil
    }
    return MockDeviceTestClient(port: port)
  }

  /// Removes the last app's port before a launch: a test that launches the app again (the
  /// tour does, four times) would otherwise read a server that has gone.
  nonisolated static func forget(_ file: String) {
    // No file is the usual case, and nothing to do.
    try? FileManager.default.removeItem(atPath: file)
  }

  /// The port in the file, once there is one (not 0, and not a file caught half-written).
  nonisolated static func port(in file: String) -> UInt16? {
    // No file yet is the normal case before the app has started its server.
    guard let text = try? String(contentsOfFile: file, encoding: .utf8) else { return nil }
    guard let port = UInt16(text.trimmingCharacters(in: .whitespacesAndNewlines)), port > 0 else { return nil }
    return port
  }
}

/// What every UI test launches the app with.
enum TestLaunch {
  /// `--ui-testing`, plus the effects level, through the switch Settings > Developer already
  /// has (`effects.pin`, for this process only). The tests run with the lens "still", drawn 4
  /// times a second instead of 30 to 60: XCTest waits for the app's run loop to go idle before
  /// every tap, and a lens redrawn 60 times a second while a command runs keeps it awake (the
  /// probe saw 9 to 11 s of that during a reply in run 50293808411). No test looks at the lens
  /// move; the phone test does. A run started by hand with `-f effects=full` has it back.
  static var arguments: [String] {
    let level = ProcessInfo.processInfo.environment["SIDEKICK_EFFECTS"] ?? ""
    return ["--ui-testing", "-effects.pin", level.isEmpty ? "still" : level]
  }
}

/// The backend the tests run against, asked directly. For the moments XCTest can't see the app:
/// while it is off the screen.
enum TestBackend {
  /// An address, not a host name: App Transport Security leaves plain HTTP to an address alone.
  static let base = "http://127.0.0.1:8787"

  /// How many commands the PC has answered (All activity on the Brain tab), or why that
  /// couldn't be read.
  static func answered() async -> Result<Int, Error> {
    do {
      guard let url = URL(string: "\(base)/v1/brain/timeline?days=2&all=true") else { throw URLError(.badURL) }
      var request = URLRequest(url: url, timeoutInterval: 10)
      request.setValue("Bearer ci-token", forHTTPHeaderField: "Authorization")
      let (data, _) = try await URLSession.shared.data(for: request)
      let body = try JSONSerialization.jsonObject(with: data) as? [String: Any]
      let days = body?["days"] as? [[String: Any]] ?? []
      let items = days.flatMap { ($0["items"] as? [[String: Any]]) ?? [] }
      return .success(items.reduce(0) { $0 + max(1, ($1["repeats"] as? Int) ?? 1) })
    } catch {
      return .failure(error)
    }
  }

  /// Sets how long "camera on" stays on without a hand sign, as a user can in the controls
  /// (`camera_seconds`, 10 to 120). True if the PC took it.
  static func setCameraSeconds(_ seconds: Int) async -> Bool {
    guard let url = URL(string: "\(base)/v1/controls") else { return false }
    var request = URLRequest(url: url, timeoutInterval: 10)
    request.httpMethod = "PUT"
    request.setValue("Bearer ci-token", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data("{\"camera_seconds\": \(seconds)}".utf8)
    do {
      let (_, response) = try await URLSession.shared.data(for: request)
      return (response as? HTTPURLResponse)?.statusCode == 200
    } catch {
      return false
    }
  }

  /// How many commands the PC has answered in the last two days. The timeline folds repeats
  /// of the same thing on one day into one row with a `repeats` count, so the rows are not
  /// counted, the repeats are: the fifth "what is this?" of the day is a new answer too
  /// (run 50302559171, where the second to fifth runs of a test saw the count stand still).
  /// Waits until the PC has answered more commands than `before`. Returns nil when it has, or
  /// what was last seen when `limit` seconds ran out.
  static func waitForAnswer(after before: Int, limit: TimeInterval) async -> String? {
    let deadline = Date().addingTimeInterval(limit)
    var last = "nothing read yet"
    while Date() < deadline {
      switch await answered() {
      case .success(let count) where count > before: return nil
      case .success(let count): last = "\(count) answered, as before"
      case .failure(let error): last = "the backend couldn't be asked: \(error.localizedDescription)"
      }
      // The backend has no way to tell the test, so it is asked again once a second.
      try? await Task.sleep(nanoseconds: 1_000_000_000)
    }
    return last
  }
}
