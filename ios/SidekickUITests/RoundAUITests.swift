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
    // Keep going after a failure, so a failed test shows all its errors; the first one in the
    // log is the one to read. A failure still restarted the test runner in run 50244104273,
    // which drops xcodebuild's own retry (a known issue in Xcode 26:
    // https://developer.apple.com/forums/thread/809989), so CI runs failed tests again itself.
    continueAfterFailure = true
    addTeardownBlock { [portFilePath] in try? FileManager.default.removeItem(atPath: portFilePath) }
  }

  override func tearDown() async throws {
    keepScreenIfFailed()
    if let glasses { try? await mockClient.kit.unpairDevice(glasses) }
    glasses = nil
    app.terminate()
  }

  private func launch(command: String, source: String, heard: String? = nil) async {
    app.launchEnvironment["SIDEKICK_COMMAND"] = command
    if let heard { app.launchEnvironment["SIDEKICK_HEARD"] = heard }
    app.launchArguments = TestLaunch.arguments
    app.launchEnvironment["MWDAT_TEST_SERVER_PORT_FILE"] = portFilePath
    app.launchEnvironment["SIDEKICK_BACKEND_URL"] = "http://localhost:8787"
    app.launchEnvironment["SIDEKICK_TOKEN"] = "ci-token"
    app.launchEnvironment["SIDEKICK_SOURCE"] = source
    MockServer.forget(portFilePath)
    app.launch()
    mockClient = MockServer.client(portFile: portFilePath) ?? MockDeviceTestClient(portFilePath: portFilePath)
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
    app.openTab("Status")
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
    // Each wait ends the test when it fails: the steps after it would only wait out their own
    // time, and a test that runs past its time allowance can't be run again.
    let run = onStatus("glasses_check_run")
    guard run.waitForExistence(timeout: 10) else {
      XCTFail("Status should have the glasses check button")
      return
    }
    run.tap()
    allowLocalNetworkIfAsked()
    // The button and head steps offer their switches: Skip both (the touchpad is not asked
    // again once the glasses buttons were skipped).
    for _ in 0..<2 {
      let skip = element("check_offer_skip")
      guard skip.waitForExistence(timeout: 120) else {
        XCTFail("The check should offer a switch. On screen: \(onScreen())")
        return
      }
      skip.tap()
      _ = waitUntilGone(skip, timeout: 5)
    }
    // The Hey Meta step: the mock's LaunchApp, from the step's own card.
    guard tapMock("check_mock_hey_meta", until: "check_hey_meta") else { return }
    let summary = element("glasses_check_summary")
    guard summary.waitForExistence(timeout: 180) else {
      XCTFail("The check should finish. On screen: \(onScreen())")
      return
    }
    XCTAssertTrue(summary.label.contains("5 passed"), "Summary was: \(summary.label). On screen: \(onScreen())")
    XCTAssertTrue(summary.label.contains("5 skipped"), "Summary was: \(summary.label)")
    showCheckSteps()
    XCTAssertTrue(element("check_photo").label.contains("Passed"), element("check_photo").label)
    XCTAssertTrue(element("check_stream").label.contains("frames"), element("check_stream").label)
  }

  /// Turn on: the check switches glasses buttons and head gestures on for the run; the button,
  /// touchpad and Hey Meta steps pass with the mock buttons on their own cards; and both switches
  /// are off again after.
  func testTheGlassesCheckTurnsOnTheSwitchesItNeedsAndTurnsThemOffAfter() async throws {
    await launch(command: "log this receipt", source: "mockGlasses")
    try await pairWornGlasses()
    // Each wait ends the test when it fails, as in the test above.
    let run = onStatus("glasses_check_run")
    guard run.waitForExistence(timeout: 10) else {
      XCTFail("Status should have the glasses check button")
      return
    }
    run.tap()
    allowLocalNetworkIfAsked()
    let turnOn = element("check_offer_on")
    guard turnOn.waitForExistence(timeout: 120) else {
      XCTFail("The check should offer glasses buttons. On screen: \(onScreen())")
      return
    }
    XCTAssertTrue(element("check_offer_question").label.contains("glasses buttons"), element("check_offer_question").label)
    turnOn.tap()
    guard tapMock("check_mock_capture_short", until: "check_capture_button"),
      tapMock("check_mock_touch_double", until: "check_touchpad")
    else { return }
    let turnOnHead = element("check_offer_on")
    guard turnOnHead.waitForExistence(timeout: 60) else {
      XCTFail("The check should offer head gestures. On screen: \(onScreen())")
      return
    }
    XCTAssertTrue(element("check_offer_question").label.contains("head gestures"), element("check_offer_question").label)
    turnOnHead.tap()
    // The nod is learned over four seconds, less than a tap took on a slow runner: the Nod
    // button went away mid-tap in run 50233943642, and the step never learned the mock nod in
    // any run. So the step finishes on its own; RoundA2Tests checks Nod is its card's button.
    guard waitForResult("check_motion"),
      tapMock("check_mock_hey_meta", until: "check_hey_meta")
    else { return }
    let summary = element("glasses_check_summary")
    guard summary.waitForExistence(timeout: 120) else {
      XCTFail("The check should finish. On screen: \(onScreen())")
      return
    }
    XCTAssertTrue(summary.label.contains("passed"), "Summary was: \(summary.label)")
    showCheckSteps()
    XCTAssertTrue(element("check_capture_button").label.contains("Passed"), element("check_capture_button").label)
    XCTAssertTrue(element("check_touchpad").label.contains("Passed"), element("check_touchpad").label)
    XCTAssertTrue(element("check_hey_meta").label.contains("Passed"), element("check_hey_meta").label)
    // Both switches the check turned on are off again.
    app.openTab("Settings")
    let link = app.buttons["silent_controls_link"]
    for _ in 0..<6 where !(link.exists && link.isHittable) { app.swipeUp() }
    XCTAssertTrue(link.exists, "Settings should link to the controls. On screen: \(onScreen())")
    link.tap()
    for flag in ["flag_inputs", "flag_head"] {
      let toggle = app.switches[flag]
      for _ in 0..<4 where !toggle.exists { app.swipeUp() }
      XCTAssertTrue(toggle.exists, "\(flag) should be on the Controls screen")
      XCTAssertEqual(toggle.value as? String, "0", "\(flag) should be off again after the check")
    }
  }

  /// Taps a step's mock button whenever it shows, until the step passes. The button only shows
  /// while its step is running. Short drags bring it between the screen's header and the tab
  /// bar, then it is tapped by its place on screen. Neither step records a failure when the
  /// button goes away as its step ends, as an element tap would (run 50233943642). Returns
  /// whether the step passed.
  ///
  /// Drags, not swipes: a swipe scrolls a whole screen, and when the button sat just below the
  /// tab bar a swipe up put it under the header, a swipe down then scrolled it clean off the
  /// list (which drops rows that leave the screen), and the test never found it again: the
  /// touchpad step failed five times out of five in run 50293808411, after fifteen earlier
  /// tests had left Status with more rows above the check. A drag of 250 pt can't overshoot.
  private func tapMock(_ button: String, until step: String) -> Bool {
    let row = element(step)
    let mock = element(button)
    guard mock.waitForExistence(timeout: 120) else {
      XCTFail("\(button) should show on the step's card. On screen: \(onScreen())")
      return false
    }
    // Which way the list was last moved, so a button that left the screen is looked for by
    // moving back the other way.
    var lastDrag: CGFloat = 250
    // Capped in time, not in turns: a turn in which the button can't be found takes XCTest
    // about 7 s of its own retries, and 20 such turns ran a test past its 7-minute allowance
    // (run 50302559171). The step itself gives up after 45 s in UI tests, so a minute is plenty.
    let deadline = Date().addingTimeInterval(60)
    var lastFrame: CGRect?
    var moved = false
    while Date() < deadline {
      // A check where every step passed folds its steps away the moment it ends.
      if !row.exists, element("glasses_check_summary").exists {
        showCheckSteps()
        _ = row.waitForExistence(timeout: 5)
      }
      if row.exists {
        let label = row.label
        if label.contains("Passed") { return true }
        // Failed or skipped: the button is gone with the step, so there is nothing to tap.
        if label.contains("Failed") || label.contains("Skipped") { break }
      }
      let screen = app.frame
      // A snapshot throws, instead of failing the test, when the button has just gone.
      if let frame = try? mock.snapshot().frame {
        if frame.minY < screen.minY + 140 {
          lastDrag = 250
          drag(by: lastDrag)
          lastFrame = nil
          moved = true
        } else if frame.maxY > screen.maxY - 160 {
          lastDrag = -250
          drag(by: lastDrag)
          lastFrame = nil
          moved = true
        } else if !moved || frame == lastFrame {
          // The same place twice in a row: the list has stopped moving, so the tap lands
          // where the button is. A tap on a still-settling list missed it (run 50302559171).
          app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
          lastFrame = nil
          moved = false
        } else {
          lastFrame = frame
          Thread.sleep(forTimeInterval: 0.5)
          continue
        }
      } else if !mock.exists {
        lastDrag = -lastDrag
        drag(by: lastDrag)
        lastFrame = nil
        moved = true
      }
      Thread.sleep(forTimeInterval: 1.5)
    }
    let label = row.exists ? row.label : "not on screen"
    XCTAssertTrue(label.contains("Passed"), "\(step) should pass. It was: \(label). On screen: \(onScreen())")
    return label.contains("Passed")
  }

  /// A check where every step passed folds to its summary (Round B.3 Part C): opens it.
  private func showCheckSteps() {
    let show = element("glasses_check_steps")
    if show.exists, show.label.hasPrefix("Show") { show.tap() }
  }

  /// Moves the content on screen by `dy` points (positive: down, so what is above comes into
  /// view) with a slow drag from the middle of the screen, which does not fling.
  private func drag(by dy: CGFloat) {
    let screen = app.frame
    let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.midX, dy: screen.midY))
    let to = from.withOffset(CGVector(dx: 0, dy: dy))
    from.press(forDuration: 0.1, thenDragTo: to)
  }

  /// Waits until a check step has a result: passed, failed or skipped. Returns whether it has one.
  private func waitForResult(_ step: String, timeout: TimeInterval = 60) -> Bool {
    let row = element(step)
    // `exists` first: reading the label of a row that isn't there would fail the test.
    let finished = NSPredicate(
      format: "exists == true AND (label CONTAINS 'Passed' OR label CONTAINS 'Failed' OR label CONTAINS 'Skipped')")
    let waited = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: finished, object: row)], timeout: timeout)
    let label = row.exists ? row.label : "not on screen"
    XCTAssertEqual(waited, .completed, "\(step) should finish. It was: \(label)")
    return waited == .completed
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

  /// Brain 2.0: with its switch on, the first time the glasses go on Sidekick says the morning
  /// brief from the PC (on at any hour in UI tests; 5 AM to noon on the phone). The CI backend
  /// has SIDEKICK_MORNING_BRIEF=1 and an empty database, so the brief says nothing is due.
  func testTheMorningBriefIsSaidWhenTheGlassesGoOn() async throws {
    app.launchEnvironment["SIDEKICK_BRAIN"] = "morningBrief"
    await launch(command: "log this receipt", source: "mockGlasses")
    try await pairWornGlasses()
    guard let glasses else { return XCTFail("No mock glasses") }
    // The first "worn" after pairing is not a don; taking them off and on is.
    // https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios ("Control device state mid-test")
    try await glasses.doff()
    try await glasses.don()
    let route = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", "Nothing is due")).firstMatch
    XCTAssertTrue(route.waitForExistence(timeout: 60), "The brief should be in Recent. On screen: \(onScreen())")
    XCTAssertTrue(element("reply_route").label.contains("Morning brief"), element("reply_route").label)
  }

  /// Brain 2.0, the deep tier: "think hard" is told it will take a bit before the answer comes,
  /// and Recent names the route. The CI backend has SIDEKICK_DEEP=1 and a canned deep answer.
  func testThinkHardSaysItIsThinkingFirst() async throws {
    await launch(command: "think hard about whether I should refinance", source: "testImage")
    send()
    let answer = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", "thinking it through")).firstMatch
    XCTAssertTrue(answer.waitForExistence(timeout: 60), "The deep answer should arrive. On screen: \(onScreen())")
    XCTAssertFalse(element("thinking_title").exists, "The title goes once the answer is in.")
    XCTAssertTrue(element("reply_route").label.contains("Thought hard"), element("reply_route").label)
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
