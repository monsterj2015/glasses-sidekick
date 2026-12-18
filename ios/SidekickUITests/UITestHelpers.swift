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

/// What every UI test launches the app with.
enum TestLaunch {
  /// `--ui-testing`, plus an effects level when a CI run asks for one: a run started by hand
  /// with `-f effects=still` draws the home screen's lens 4 times a second instead of 30 to
  /// 60, to tell whether the drawing is what keeps XCTest waiting for the app to go idle.
  /// It uses the switch that Settings > Developer already has (`effects.pin`).
  static var arguments: [String] {
    var arguments = ["--ui-testing"]
    if let level = ProcessInfo.processInfo.environment["SIDEKICK_EFFECTS"], !level.isEmpty {
      arguments += ["-effects.pin", level]
    }
    return arguments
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
