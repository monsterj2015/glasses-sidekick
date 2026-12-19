import MWDATMockDeviceTestClient
import XCTest

/// DAT 1.2.0 on mock glasses: a lossy video link, the high-quality photo and its fallback, and
/// the battery and heat warnings. CI runs the backend with `serve --fake`, so nothing costs.
///
/// MockDeviceTestClient 1.2.0 has no call for the lossy link (`MockCameraKit.setFrameDropProbability`
/// and `setFrameJitter` exist only in the app's process), so the test asks the app for it with
/// SIDEKICK_MOCK_LINK and the app sets it on the paired mock (MockGlassesSource).
/// https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios
@MainActor
final class GlassesUITests: XCTestCase {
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

  // MARK: - Helpers (as in SidekickUITests)

  private func launch(flags: String? = nil, link: String? = nil) async {
    if let flags { app.launchEnvironment["SIDEKICK_FLAGS"] = flags }
    if let link { app.launchEnvironment["SIDEKICK_MOCK_LINK"] = link }
    app.launchEnvironment["SIDEKICK_COMMAND"] = "log this receipt"
    app.launchArguments = TestLaunch.arguments
    app.launchEnvironment["MWDAT_TEST_SERVER_PORT_FILE"] = portFilePath
    app.launchEnvironment["SIDEKICK_BACKEND_URL"] = "http://localhost:8787"
    app.launchEnvironment["SIDEKICK_TOKEN"] = "ci-token"
    app.launchEnvironment["SIDEKICK_SOURCE"] = "mockGlasses"
    MockServer.forget(portFilePath)
    app.launch()
    mockClient = MockServer.client(portFile: portFilePath) ?? MockDeviceTestClient(portFilePath: portFilePath)
    let reachable = await mockClient.waitForServer(timeout: 15)
    XCTAssertTrue(reachable, "The mock device test server should be running")
  }

  /// Pairs Ray-Ban Meta, powers it on, puts it on, and feeds it the sample clip and receipt.
  private func pairWornGlasses() async throws {
    glasses = try await mockClient.kit.pairGlasses()
    try await glasses.powerOn()
    try await glasses.don()
    try await glasses.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await glasses.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")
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

  /// Each test here sends one command, so a Failed label ends the wait at once: CI then runs
  /// the test again sooner than the full timeout.
  private func assertReceiptSaved(timeout: TimeInterval) {
    let reply = app.staticTexts.matching(NSPredicate(format: "label == %@", Self.savedReply)).firstMatch
    let failed = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Failed")).firstMatch
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
      if reply.waitForExistence(timeout: 3) { return }
      if failed.exists { break }
    }
    let shown = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
    XCTFail("No saved-receipt reply. On screen: \(shown)")
  }

  private var warningBanner: XCUIElement {
    app.descendants(matching: .any).matching(identifier: "glasses_warning").firstMatch
  }

  /// The Status row that says which path the last glasses photo took ("Photo mode" or "From video").
  private func lastPhotoPath() -> String? {
    app.openTab("Status")
    let row = app.descendants(matching: .any).matching(identifier: "last_photo_path").firstMatch
    for _ in 0..<8 where !row.exists { app.swipeUp() }
    return row.waitForExistence(timeout: 5) ? row.label : nil
  }

  // MARK: - Tests

  /// A link that drops 30% of frames and delays each by up to 200 ms still gets the receipt in.
  func testAReceiptIsLoggedOverALossyVideoLink() async throws {
    await launch(link: "drop=0.3,jitter=200")
    try await pairWornGlasses()
    send()
    allowLocalNetworkIfAsked()
    assertReceiptSaved(timeout: 120)
  }

  /// hqPhoto on, and the glasses' high-quality capture fails: the photo comes from the stream
  /// instead and the receipt is still logged.
  func testAFailedHighQualityPhotoFallsBackToTheStream() async throws {
    await launch(flags: "hqPhoto")
    try await pairWornGlasses()
    try await glasses.services.cameraCapture.simulateCaptureFailure()
    send()
    allowLocalNetworkIfAsked()
    assertReceiptSaved(timeout: 150)
    XCTAssertEqual(lastPhotoPath().map { $0.contains("From video") }, true, "The photo should say it came from the video")
  }

  /// hqPhoto on and a working capture: the receipt comes from Camera.photo.
  func testAHighQualityPhotoIsUsedWhenItWorks() async throws {
    await launch(flags: "hqPhoto")
    try await pairWornGlasses()
    try await glasses.services.cameraCapture.setCapturedPhoto(resourceName: "mock_receipt", ext: "png")
    send()
    allowLocalNetworkIfAsked()
    assertReceiptSaved(timeout: 150)
    XCTAssertEqual(
      lastPhotoPath().map { $0.contains("Photo mode") }, true, "The photo should come from Camera.photo")
  }

  /// A low glasses battery shows a warning on the main screen, without any command.
  func testALowGlassesBatteryShowsAWarning() async throws {
    await launch()
    try await pairWornGlasses()
    XCTAssertTrue(app.buttons["send_button"].waitForExistence(timeout: 15))
    try await glasses.setBatteryLevel(10)
    XCTAssertTrue(warningBanner.waitForExistence(timeout: 30), "A battery warning should be shown")
    XCTAssertTrue(warningBanner.label.contains("battery"), "The warning should be about the battery: \(warningBanner.label)")
  }

  /// Glasses at a critical heat level show the too-hot warning.
  func testHotGlassesShowAWarning() async throws {
    await launch()
    try await pairWornGlasses()
    XCTAssertTrue(app.buttons["send_button"].waitForExistence(timeout: 15))
    try await glasses.setThermalLevel(.critical)
    XCTAssertTrue(warningBanner.waitForExistence(timeout: 30), "A heat warning should be shown")
    XCTAssertTrue(warningBanner.label.contains("too hot"), "The warning should be about heat: \(warningBanner.label)")
  }
}
