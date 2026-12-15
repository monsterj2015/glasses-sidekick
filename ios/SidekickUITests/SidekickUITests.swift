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
    continueAfterFailure = false
    addTeardownBlock { [portFilePath] in try? FileManager.default.removeItem(atPath: portFilePath) }
  }

  override func tearDown() async throws {
    if let glasses { try? await mockClient.kit.unpairDevice(glasses) }
    glasses = nil
    app.terminate()
  }

  private func launch(source: String, backend: String = "http://localhost:8787", mockSelf: Bool = false) async {
    if mockSelf { app.launchEnvironment["SIDEKICK_MOCK_SELF"] = "1" }
    // The command is pre-filled so the test does not depend on the simulator's keyboard.
    app.launchEnvironment["SIDEKICK_COMMAND"] = "log this receipt"
    app.launchArguments = ["--ui-testing"]
    app.launchEnvironment["MWDAT_TEST_SERVER_PORT_FILE"] = portFilePath
    app.launchEnvironment["SIDEKICK_BACKEND_URL"] = backend
    app.launchEnvironment["SIDEKICK_TOKEN"] = "ci-token"
    app.launchEnvironment["SIDEKICK_SOURCE"] = source
    app.launch()
    // Create the client after launch so the app has had time to write the port file.
    mockClient = MockDeviceTestClient(portFilePath: portFilePath)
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

  func testSettingsListsTheBackendVoices() async throws {
    await launch(source: "testImage")
    app.tabBars.buttons["Settings"].tap()
    XCTAssertTrue(anyElement(containing: "Backend default").waitForExistence(timeout: 20), "The voice picker should appear")
  }

  func testUnreachableBackendQueuesTheCommand() async throws {
    // Nothing listens on this port.
    await launch(source: "testImage", backend: "http://localhost:9")
    send()
    XCTAssertTrue(text("1 waiting to send").waitForExistence(timeout: 60), "The command should be queued")
  }

  func testStatusScreenShowsBackendAndBuild() async throws {
    await launch(source: "testImage")
    app.tabBars.buttons["Status"].tap()
    // A row's label and value can be read out as one element, so match on part of the text.
    XCTAssertTrue(anyElement(containing: "connected").waitForExistence(timeout: 20), "Status should show the backend as connected")
    XCTAssertTrue(anyElement(containing: "Spent today").exists, "Status should show today's spend")
    // The build row is further down; a list only creates rows once they scroll into view.
    app.swipeUp()
    XCTAssertTrue(anyElement(containing: "0.2.0").waitForExistence(timeout: 10), "Status should show the build")
  }
}
