import MWDATMockDeviceTestClient
import XCTest

/// Round A on the simulator: the glasses check against MockDeviceKit, "save that" with what
/// was heard, and the latency table. CI runs the backend with `serve --fake`, so nothing costs.
/// The simulator has no microphone: the app is handed what was "heard" with SIDEKICK_HEARD.
@MainActor
final class RoundAUITests: XCTestCase {
  private let portFilePath = NSTemporaryDirectory() + "mwdat_test_server_port_\(UUID().uuidString).txt"
  private let app = XCUIApplication()
  private var mockClient: MockDeviceTestClient!
  private var glasses: MockDeviceTestGlasses?

  override func setUp() async throws {
    continueAfterFailure = false
    addTeardownBlock { [portFilePath] in try? FileManager.default.removeItem(atPath: portFilePath) }
  }

  override func tearDown() async throws {
    if let glasses { try? await mockClient.kit.unpairDevice(glasses) }
    glasses = nil
    app.terminate()
  }

  private func launch(command: String, source: String, heard: String? = nil) async {
    app.launchEnvironment["SIDEKICK_COMMAND"] = command
    if let heard { app.launchEnvironment["SIDEKICK_HEARD"] = heard }
    app.launchArguments = ["--ui-testing"]
    app.launchEnvironment["MWDAT_TEST_SERVER_PORT_FILE"] = portFilePath
    app.launchEnvironment["SIDEKICK_BACKEND_URL"] = "http://localhost:8787"
    app.launchEnvironment["SIDEKICK_TOKEN"] = "ci-token"
    app.launchEnvironment["SIDEKICK_SOURCE"] = source
    app.launch()
    mockClient = MockDeviceTestClient(portFilePath: portFilePath)
    let reachable = await mockClient.waitForServer(timeout: 15)
    XCTAssertTrue(reachable, "The mock device test server should be running")
  }

  private func pairWornGlasses() async throws {
    let paired = try await mockClient.kit.pairGlasses()
    glasses = paired
    try await paired.powerOn()
    try await paired.don()
    try await paired.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await paired.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")
  }

  private func send() {
    let button = app.buttons["send_button"]
    XCTAssertTrue(button.waitForExistence(timeout: 15), "The main screen should show the Send button")
    button.tap()
  }

  private func allowLocalNetworkIfAsked() {
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
    if allow.waitForExistence(timeout: 10) { allow.tap() }
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  /// Scrolls the Status tab until `id` is on screen.
  private func onStatus(_ id: String) -> XCUIElement {
    app.tabBars.buttons["Status"].tap()
    let found = element(id)
    for _ in 0..<10 where !(found.exists && found.isHittable) { app.swipeUp() }
    return found
  }

  private func onScreen() -> String {
    app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
  }

  /// One button runs the check against mock glasses. Registration, permission, photo and a
  /// ten-second stream pass; the button, touchpad and motion steps are skipped with their
  /// switches off, and the microphone and speaker steps are skipped on the simulator.
  func testTheGlassesCheckRunsAgainstMockGlasses() async throws {
    await launch(command: "log this receipt", source: "mockGlasses")
    try await pairWornGlasses()
    let run = onStatus("glasses_check_run")
    XCTAssertTrue(run.waitForExistence(timeout: 10), "Status should have the glasses check button")
    run.tap()
    allowLocalNetworkIfAsked()
    // The button and head steps offer their switches: Skip both (the touchpad is not asked
    // again once the glasses buttons were skipped).
    for _ in 0..<2 {
      let skip = element("check_offer_skip")
      XCTAssertTrue(skip.waitForExistence(timeout: 120), "The check should offer a switch. On screen: \(onScreen())")
      skip.tap()
      _ = waitUntilGone(skip, timeout: 5)
    }
    let summary = element("glasses_check_summary")
    XCTAssertTrue(summary.waitForExistence(timeout: 180), "The check should finish. On screen: \(onScreen())")
    XCTAssertTrue(summary.label.contains("4 passed"), "Summary was: \(summary.label). On screen: \(onScreen())")
    XCTAssertTrue(summary.label.contains("5 skipped"), "Summary was: \(summary.label)")
    XCTAssertTrue(element("check_photo").label.contains("Passed"), element("check_photo").label)
    XCTAssertTrue(element("check_stream").label.contains("frames"), element("check_stream").label)
  }

  /// Turn on: the check switches glasses buttons on for the run, and the capture button and
  /// touchpad steps pass with presses from the mock glasses. Head gestures are skipped.
  func testTheGlassesCheckTurnsOnTheSwitchItNeeds() async throws {
    await launch(command: "log this receipt", source: "mockGlasses")
    try await pairWornGlasses()
    let run = onStatus("glasses_check_run")
    XCTAssertTrue(run.waitForExistence(timeout: 10), "Status should have the glasses check button")
    run.tap()
    allowLocalNetworkIfAsked()
    let turnOn = element("check_offer_on")
    XCTAssertTrue(turnOn.waitForExistence(timeout: 120), "The check should offer glasses buttons. On screen: \(onScreen())")
    XCTAssertTrue(element("check_offer_question").label.contains("glasses buttons"), element("check_offer_question").label)
    turnOn.tap()
    guard let glasses else { return XCTFail("Mock glasses should be paired") }
    // Press until the step has it: the press only counts once the step is waiting for it.
    try await pressUntilPassed("check_capture_button") { try await glasses.services.input.capture(pressType: .shortPress) }
    try await pressUntilPassed("check_touchpad") { try await glasses.services.input.select() }
    let skip = element("check_offer_skip")
    XCTAssertTrue(skip.waitForExistence(timeout: 60), "The check should offer head gestures. On screen: \(onScreen())")
    skip.tap()
    let summary = element("glasses_check_summary")
    XCTAssertTrue(summary.waitForExistence(timeout: 120), "The check should finish. On screen: \(onScreen())")
    XCTAssertTrue(summary.label.contains("6 passed"), "Summary was: \(summary.label). On screen: \(onScreen())")
  }

  private func pressUntilPassed(_ id: String, press: () async throws -> Void) async throws {
    let row = element(id)
    for _ in 0..<12 {
      try await Task.sleep(nanoseconds: 1_500_000_000)
      if row.exists, row.label.contains("Passed") { return }
      try await press()
    }
    XCTAssertTrue(row.label.contains("Passed"), "\(id) should pass. It was: \(row.label)")
  }

  private func waitUntilGone(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
    let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: item)
    return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
  }

  /// "Sidekick, save that" sends the last two minutes as text, and the note keeps them.
  func testSaveThatSendsWhatWasHeard() async throws {
    await launch(
      command: "Sidekick, save that", source: "testImage",
      heard: "We agreed the budget is four hundred dollars|Lunch moves to noon on Friday")
    send()
    let reply = element("reply_display")
    XCTAssertTrue(reply.waitForExistence(timeout: 60), "A reply should arrive. On screen: \(onScreen())")
    let shown = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", "budget is four hundred dollars")).firstMatch
    XCTAssertTrue(shown.waitForExistence(timeout: 10), "The note should hold what was heard. On screen: \(onScreen())")
  }

  /// After a command, Status shows its timings, split into the phone's part and the PC's.
  func testACommandsTimingsShowOnStatus() async throws {
    await launch(command: "log this receipt", source: "testImage")
    send()
    let reply = element("reply_speech")
    XCTAssertTrue(reply.waitForExistence(timeout: 60), "A reply should arrive. On screen: \(onScreen())")
    // The reply is in once its speech shows; the timings are recorded right after.
    sleep(2)
    let table = onStatus("latency_table")
    XCTAssertTrue(table.waitForExistence(timeout: 10), "Status should list the command's timings. On screen: \(onScreen())")
  }
}
