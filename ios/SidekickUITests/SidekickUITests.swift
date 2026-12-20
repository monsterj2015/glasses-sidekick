import MWDATMockDeviceTestClient
import XCTest

/// End-to-end tests on the simulator. CI runs the backend with `serve --fake` on the same
/// machine, so a command goes through the real upload path and costs nothing.
///
/// The mock-glasses setup follows Meta's CameraAccessUITests.
/// https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios
@MainActor
final class SidekickUITests: XCTestCase {
  private let portFilePath = NSTemporaryDirectory() + "mwdat_test_server_port_\(UUID().uuidString).txt"
  private let app = XCUIApplication()
  private var mockClient: MockDeviceTestClient!
  private var glasses: MockDeviceTestGlasses!

  private static let savedReply = "$10.41 at Corner Brew Cafe, dining. Saved."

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

  private func launch(source: String, backend: String = "http://localhost:8787", mockSelf: Bool = false) async {
    if mockSelf { app.launchEnvironment["SIDEKICK_MOCK_SELF"] = "1" }
    // The command is pre-filled so the test does not depend on the simulator's keyboard.
    app.launchEnvironment["SIDEKICK_COMMAND"] = "log this receipt"
    app.launchArguments = TestLaunch.arguments
    app.launchEnvironment["MWDAT_TEST_SERVER_PORT_FILE"] = portFilePath
    app.launchEnvironment["SIDEKICK_BACKEND_URL"] = backend
    app.launchEnvironment["SIDEKICK_TOKEN"] = "ci-token"
    app.launchEnvironment["SIDEKICK_SOURCE"] = source
    MockServer.forget(portFilePath)
    app.launch()
    // Create the client after launch so the app has had time to write the port file.
    mockClient = MockServer.client(portFile: portFilePath) ?? MockDeviceTestClient(portFilePath: portFilePath)
    let reachable = await mockClient.waitForServer(timeout: 15)
    XCTAssertTrue(reachable, "The mock device test server should be running")
  }

  private func send() {
    let button = app.buttons["send_button"]
    XCTAssertTrue(button.waitForExistence(timeout: 15), "The main screen should show the Send button")
    button.tap()
  }

  private func text(_ label: String) -> XCUIElement {
    app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
  }

  private func anyElement(containing part: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
  }

  /// Waits for the saved-receipt reply. On failure, reports what the screen showed instead.
  private func assertReceiptSaved(timeout: TimeInterval) {
    if text(Self.savedReply).waitForExistence(timeout: timeout) { return }
    let shown = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
    XCTFail("No saved-receipt reply. On screen: \(shown)")
  }

  /// The first stream brings up iOS's Local Network prompt, which blocks it until answered.
  /// SpringBoard owns that dialog, not the app.
  private func allowLocalNetworkIfAsked() {
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
    if allow.waitForExistence(timeout: 10) { allow.tap() }
  }

  func testReceiptFromTheTestImageIsLogged() async throws {
    await launch(source: "testImage")
    send()
    assertReceiptSaved(timeout: 30)
  }

  /// Quick-mode chips: with the switch on, one tap on "Log receipt" sends the command.
  func testAQuickModeChipSendsItsCommand() async throws {
    app.launchEnvironment["SIDEKICK_EXTRAS"] = "chips"
    await launch(source: "testImage")
    let chip = app.buttons["chip_Log receipt"]
    XCTAssertTrue(chip.waitForExistence(timeout: 15), "The chips row should be on the main screen")
    chip.tap()
    assertReceiptSaved(timeout: 30)
  }

  /// With every new switch off, as on a fresh install, there are no chips.
  func testChipsAreHiddenUntilSwitchedOn() async throws {
    await launch(source: "testImage")
    XCTAssertTrue(app.buttons["send_button"].waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["chip_Log receipt"].exists)
  }

  /// "Camera on" on mock glasses: the chip starts it, the screen says so, a photo taken
  /// meanwhile leaves it running, and the button ends it.
  func testCameraOnStartsStaysOnThroughAPhotoAndStops() async throws {
    // This test is about the Off button, not the timer that turns the camera off after 30
    // seconds without a hand sign: on a slow runner the photo command alone took longer than
    // that, and the camera was off before the test could tap (run 50244104273). So the PC is
    // set to the longest time it allows before the app reads its controls, and put back after.
    let longer = await TestBackend.setCameraSeconds(120)
    XCTAssertTrue(longer, "The PC should take a longer camera-on time")
    addTeardownBlock { _ = await TestBackend.setCameraSeconds(30) }
    app.launchEnvironment["SIDEKICK_FLAGS"] = "cameraOn"
    await launch(source: "mockGlasses")
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()
    try await glasses.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await glasses.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")

    let chip = app.buttons["chip_camera"]
    XCTAssertTrue(chip.waitForExistence(timeout: 15), "The camera chip should show while its switch is on")
    let off = app.buttons["camera_off_button"]
    XCTAssertFalse(off.exists, "The camera must be off until it is asked for")
    chip.tap()
    allowLocalNetworkIfAsked()
    XCTAssertTrue(off.waitForExistence(timeout: 120), "The screen should say the camera is on")

    send()
    assertReceiptSaved(timeout: 120)
    XCTAssertTrue(off.exists, "A photo should leave camera on running")

    off.tap()
    XCTAssertTrue(off.waitForNonExistence(timeout: 10), "The indicator should go when the camera is off")
  }

  /// With its switch off, as on a fresh install, there is no camera chip and no indicator.
  func testCameraOnIsAbsentUntilSwitchedOn() async throws {
    await launch(source: "testImage")
    XCTAssertTrue(app.buttons["send_button"].waitForExistence(timeout: 15))
    XCTAssertFalse(app.buttons["chip_camera"].exists)
    XCTAssertFalse(app.buttons["camera_off_button"].exists)
  }

  func testReceiptFromMockGlassesIsLogged() async throws {
    await launch(source: "mockGlasses")
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()
    try await glasses.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await glasses.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")

    send()
    allowLocalNetworkIfAsked()
    assertReceiptSaved(timeout: 120)
  }

  /// The way it runs on a real phone: the app pairs the mock itself and feeds it a clip it
  /// makes from the sample receipt, so the photo is the receipt and not a camera frame.
  func testMockGlassesSetUpByTheAppLogTheReceipt() async throws {
    await launch(source: "mockGlasses", mockSelf: true)
    send()
    allowLocalNetworkIfAsked()
    assertReceiptSaved(timeout: 120)
  }

  /// Silent controls end to end on mock glasses: with the Inputs flag on, a double press of the
  /// capture button sends "save that" without anyone touching the phone. The mapping that says
  /// so is downloaded from the backend.
  func testDoublePressOnMockGlassesSendsSaveThat() async throws {
    app.launchEnvironment["SIDEKICK_FLAGS"] = "inputs"
    await launch(source: "mockGlasses")
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()

    // Events sent before Inputs is active are dropped, so wait for it.
    XCTAssertTrue(
      anyElement(containing: "Silent controls: active").waitForExistence(timeout: 90),
      "Inputs should become active once the mock glasses are on")
    // Real glasses send a double press as a short press followed by a double press.
    try await glasses.services.input.capture(pressType: .shortPress)
    try await glasses.services.input.capture(pressType: .doublePress)

    XCTAssertTrue(text("save that").waitForExistence(timeout: 30), "The double press should send \"save that\"")
    XCTAssertTrue(text("I didn't catch anything to save.").waitForExistence(timeout: 30), "The backend's reply should be shown")
    XCTAssertFalse(
      text("What is this?").exists,
      "The short press inside the double press must not be acted on as a short press")
  }

  /// A short press alone asks "What is this?" with a photo from the glasses. Nothing switches
  /// the camera on just to look for a hand sign: there is no gesture window any more.
  func testShortPressAsksWhatThisIs() async throws {
    app.launchEnvironment["SIDEKICK_FLAGS"] = "inputs"
    await launch(source: "mockGlasses")
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()
    try await glasses.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await glasses.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")
    XCTAssertTrue(anyElement(containing: "Silent controls: active").waitForExistence(timeout: 90))
    try await glasses.services.input.capture(pressType: .shortPress)
    XCTAssertTrue(
      anyElement(containing: "Last input: Short press").waitForExistence(timeout: 30),
      "The short press should be recognised after the double-press wait")
    XCTAssertTrue(
      text("What is this?").waitForExistence(timeout: 60), "The short press should send \"What is this?\"")
    XCTAssertFalse(anyElement(containing: "Gesture window").exists)
  }

  /// Pocket mode: with the app off the screen, a press of the capture button still takes the
  /// photo, sends it (through the background upload) and gets its reply.
  func testACommandIsFinishedWhileTheAppIsInTheBackground() async throws {
    app.launchEnvironment["SIDEKICK_FLAGS"] = "inputs,pocketMode"
    await launch(source: "mockGlasses")
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()
    try await glasses.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await glasses.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")
    XCTAssertTrue(anyElement(containing: "Silent controls: active").waitForExistence(timeout: 90))

    guard case .success(let before) = await TestBackend.answered() else {
      return XCTFail("The test couldn't ask the backend what it has answered so far")
    }
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 15), "The app should be in the background")
    try await glasses.services.input.capture(pressType: .shortPress)
    // Waits for the PC to have answered the command, not for a guessed time: the double-press
    // wait, the photo, the upload and the reply take 10 seconds on a quick runner and far
    // longer on a slow one.
    if let seen = await TestBackend.waitForAnswer(after: before, limit: 120) {
      XCTFail("The PC never got the command sent with the app off the screen (\(seen)). The app's log says how far the press got.")
    }
    XCTAssertNotEqual(app.state, .runningForeground, "The app must still be off the screen")

    app.activate()
    XCTAssertTrue(app.buttons["send_button"].waitForExistence(timeout: 15))
    let home = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
    app.openTab("Status")
    // The row is further down the list. Its count goes up when the reply reaches the app,
    // which on a slow runner can be a moment after the PC sent it.
    let row = anyElement(containing: "Finished while locked:")
    for _ in 0..<4 where !row.exists { app.swipeUp() }
    let done = anyElement(containing: "Finished while locked: 1")
    if done.waitForExistence(timeout: 30) { return }
    let status = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
    XCTFail("The command was not finished in the background. Main screen: \(home) ### Status: \(status)")
  }

  /// A tap on the touchpad pauses the glasses' session. Sidekick must leave it paused: not the
  /// 30-second upkeep, and not a new command, may switch it back on. Only the wearer does.
  func testASessionPausedOnTheGlassesStaysPausedUntilTheWearerResumesIt() async throws {
    app.launchEnvironment["SIDEKICK_FLAGS"] = "inputs"
    await launch(source: "mockGlasses")
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()
    try await glasses.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await glasses.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")
    XCTAssertTrue(anyElement(containing: "Silent controls: active").waitForExistence(timeout: 90))

    app.openTab("Settings")
    app.buttons["silent_controls_link"].tap()
    let tap = app.buttons["try_pause_tap"]
    for _ in 0..<30 where !(tap.exists && tap.isHittable) { app.swipeUp() }
    XCTAssertTrue(tap.exists, "The mock single tap should be listed under \"Try it on the mock glasses\"")
    tap.tap()

    app.openTab("Status")
    let resume = app.buttons["resume_glasses"]
    XCTAssertTrue(resume.waitForExistence(timeout: 20), "A tap on the touchpad should pause the session")
    // Longer than the 30-second upkeep that used to switch the session back on.
    XCTAssertFalse(
      resume.waitForNonExistence(timeout: 40), "Nothing but the wearer may resume a paused session")
    resume.tap()
    XCTAssertTrue(resume.waitForNonExistence(timeout: 20), "Resume, pressed by the wearer, brings it back")
  }

  func testControlsAreOffByDefaultAndTheEditorListsTheBackendsInputs() async throws {
    await launch(source: "testImage")
    XCTAssertFalse(anyElement(containing: "Silent controls:").exists, "Nothing is shown with the flags off")
    app.openTab("Settings")
    app.buttons["silent_controls_link"].tap()
    XCTAssertTrue(anyElement(containing: "Experimental features").waitForExistence(timeout: 10))
    // The switches are in three groups, in this order down the screen.
    for flag in ["flag_inputs", "flag_head", "flag_wear", "flag_camera", "flag_hands", "flag_pocket", "flag_action"] {
      let toggle = app.switches[flag]
      for _ in 0..<4 where !toggle.exists { app.swipeUp() }
      XCTAssertEqual(toggle.value as? String, "0", "\(flag) should start off")
    }
    // The rows come from the backend's list of inputs.
    let row = app.staticTexts["input_finger_1"]
    // The list only builds the rows near the screen, so scroll until it is there.
    _ = row.waitForExistence(timeout: 40)
    for _ in 0..<10 where !row.exists { app.swipeUp() }
    if !row.waitForExistence(timeout: 10) {
      let shown = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
      XCTFail("The editor should list the backend's inputs. On screen: \(shown)")
      return
    }
    XCTAssertEqual(row.label, "One finger up")
    // One finger up does nothing yet, so its choices are hidden until its switch is on.
    let choices = app.descendants(matching: .any)["action_finger_1_answering"]
    XCTAssertFalse(choices.exists, "An input that is off should hide its choices")
    app.switches["on_finger_1"].tap()
    // An input's choices are in the list row under it, which can still be below the screen.
    if !choices.waitForExistence(timeout: 5) { app.swipeUp() }
    XCTAssertTrue(choices.waitForExistence(timeout: 10), "Each input should show its choices")
  }

  /// The two new tabs read saved data from the backend: the receipt just logged is on the
  /// Brain tab, and a "show me" example opens a deck on the Glance tab.
  func testBrainShowsWhatWasSavedAndGlanceOpensADeck() async throws {
    await launch(source: "testImage")
    send()
    assertReceiptSaved(timeout: 60)
    app.openTab("Brain")
    // Other tests log the same receipt on the same backend, and each saved photo is its own
    // row, so there may be several. This test works on the newest.
    let receipts = app.buttons.matching(identifier: "brain_item_receipt")
    let saved = receipts.firstMatch
    if !saved.waitForExistence(timeout: 20) {
      let shown = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
      XCTFail("The Brain tab should list the receipt. On screen: \(shown)")
    }
    XCTAssertTrue(app.buttons["brain_all_activity"].exists, "The Saved / All activity filter should be there")
    // "Forget this" on that one row: it goes, after a confirmation, and only it.
    let before = receipts.count
    saved.tap()
    let forget = app.buttons["brain_forget"]
    XCTAssertTrue(forget.waitForExistence(timeout: 10), "The detail sheet should offer Forget this")
    for _ in 0..<4 where !forget.isHittable { app.swipeUp() }
    forget.tap()
    // iOS lists a confirmation button twice in its tree; either one is the button.
    let confirm = app.buttons["brain_forget_confirm"].firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 10))
    confirm.tap()
    // The sheet closes once the PC has deleted it and the list has been read again.
    let closed = NSPredicate(format: "exists == false")
    await fulfillment(of: [expectation(for: closed, evaluatedWith: forget)], timeout: 20)
    var left = receipts.count
    for _ in 0..<20 where left != before - 1 {
      try await Task.sleep(nanoseconds: 500_000_000)
      left = receipts.count
    }
    XCTAssertEqual(left, before - 1, "Forgetting one receipt should remove that row and no other")

    app.openTab("Glance")
    let example = app.buttons["glance_example_my reminders"]
    XCTAssertTrue(example.waitForExistence(timeout: 15), "The Glance tab should offer examples")
    example.tap()
    let done = app.buttons["glance_done"]
    XCTAssertTrue(done.waitForExistence(timeout: 30), "A show-me reply should open as a deck")
    done.tap()
    XCTAssertTrue(example.waitForExistence(timeout: 10), "Done should close the deck")
  }

  func testSettingsListsTheBackendVoices() async throws {
    await launch(source: "testImage")
    app.openTab("Settings")
    // The picker appears only once the PC has listed its voices; its default reads "Automatic".
    let picker = app.descendants(matching: .any).matching(identifier: "voice_picker").firstMatch
    XCTAssertTrue(picker.waitForExistence(timeout: 20), "The voice picker should appear")
    let shown = [picker.label, picker.value as? String ?? ""].joined(separator: " ")
    XCTAssertTrue(shown.contains("Automatic"), "Its default is said plainly. It shows: \(shown)")
  }

  func testUnreachableBackendQueuesTheCommand() async throws {
    // Nothing listens on this port.
    await launch(source: "testImage", backend: "http://localhost:9")
    send()
    // One calm card (Round B): no rules have come from the PC, so the command is kept.
    XCTAssertTrue(text("1 note waits here until the PC is back.").waitForExistence(timeout: 60), "The command should be queued")
    XCTAssertFalse(app.staticTexts["last_error"].exists, "An unreachable PC is not an error")
    // The lens word, once "Got it. I'll send it once your PC's back." has been said.
    let calm = NSPredicate(format: "label == %@", "PC offline")
    await fulfillment(of: [expectation(for: calm, evaluatedWith: app.staticTexts["state_word"])], timeout: 30)
  }

  func testStatusScreenShowsBackendAndBuild() async throws {
    await launch(source: "testImage")
    app.openTab("Status")
    // A row's label and value can be read out as one element, so match on part of the text.
    XCTAssertTrue(anyElement(containing: "connected").waitForExistence(timeout: 20), "Status should show the backend as connected")
    XCTAssertTrue(anyElement(containing: "Spent today").exists, "Status should show today's spend")
    // The build row is further down; a list only creates rows once they scroll into view.
    app.swipeUp()
    XCTAssertTrue(anyElement(containing: "0.2.0").waitForExistence(timeout: 10), "Status should show the build")
    // App health sits lower still. The numbers depend on the run, so only the row is checked.
    let health = app.descendants(matching: .any).matching(identifier: "app_health_row").firstMatch
    for _ in 0..<4 where !health.exists { app.swipeUp() }
    XCTAssertTrue(health.waitForExistence(timeout: 10), "Status should have the App health row")
    XCTAssertTrue(health.label.contains("in the last 24 hours"), health.label)
  }

  /// Round B.3: Status > Phone test lists the PC's steps (PHONE_TEST.md, served by
  /// `serve --fake` from the repo) and takes a Pass.
  func testThePhoneTestScreenListsTheStepsAndTakesAnAnswer() async throws {
    await launch(source: "testImage")
    app.openTab("Status")
    let link = app.descendants(matching: .any).matching(identifier: "phone_test_link").firstMatch
    for _ in 0..<4 where !(link.exists && link.isHittable) { app.swipeUp() }
    XCTAssertTrue(link.waitForExistence(timeout: 20), "Status should have the Phone test row")
    link.tap()
    let pass = app.buttons["phone_test_pass_1"]
    XCTAssertTrue(pass.waitForExistence(timeout: 20), "The first step should have a Pass button")
    pass.tap()
    let summary = app.staticTexts["phone_test_summary"]
    let one = NSPredicate(format: "label BEGINSWITH %@", "1 of ")
    await fulfillment(of: [expectation(for: one, evaluatedWith: summary)], timeout: 10)
    // Round C: the answer is sent on its own at once, and the step says the PC has it.
    let byID = app.descendants(matching: .any).matching(identifier: "phone_test_sent_1").firstMatch
    let byText = app.staticTexts["On the PC"]
    let sent = NSPredicate { _, _ in byID.exists || byText.exists }
    await fulfillment(of: [XCTNSPredicateExpectation(predicate: sent, object: nil)], timeout: 20)
  }
}
