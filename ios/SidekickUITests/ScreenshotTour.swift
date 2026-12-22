import MWDATMockDeviceTestClient
import XCTest

/// The screenshot tour (Round B.3 Part C): every screen and state, photographed on mock glasses
/// against a backend of its own, seeded with a made-up fortnight (scripts/tour_seed.py, port
/// 8788), so that each design change can be reviewed from pictures. CI collects the pictures
/// into the run's `screenshots` artifact (scripts/ci_screenshots.py). Tests 5 to 8 do it again
/// at the largest text size with Bold Text on.
///
/// It fails only when a screen can't be reached. What a screen looks like is for the pictures.
///
/// Two limits, so a difference between runs is read with care: it runs after RoundAUITests on
/// the same simulator, so saved replies and settings from those tests can show; and Bold Text
/// is simulated with SwiftUI's legibility weight, which leaves UIKit's tab and navigation bar
/// titles regular.
@MainActor
final class ScreenshotTour: XCTestCase {
  private let portFilePath = NSTemporaryDirectory() + "mwdat_test_server_port_\(UUID().uuidString).txt"
  private let app = XCUIApplication()
  private var mockClient: MockDeviceTestClient!
  private var glasses: MockDeviceTestGlasses?
  /// At the largest text size a screen is two or three times as long.
  private var pageScale = 1
  /// Swipes up since the current screen was at its top, so going back up takes as many swipes
  /// down and never one more: one more at the top pulls Brain and Status to refresh.
  private var depth = 0
  /// The large-text tests also audit each screen's first page for missing VoiceOver labels
  /// and clipped text.
  private var auditing = false

  /// The tour's own seeded backend. 8799 has nothing on it: the PC is "offline" there.
  private static let backend = "http://127.0.0.1:8788"
  private static let nobody = "http://127.0.0.1:8799"
  private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]

  override func setUp() async throws {
    continueAfterFailure = true
    addTeardownBlock { [portFilePath] in try? FileManager.default.removeItem(atPath: portFilePath) }
  }

  override func tearDown() async throws {
    keepScreenIfFailed()
    await unpair()
    app.terminate()
  }

  // MARK: - The tours

  /// Each part is its own test, so that each stays well inside XCTest's 420 s allowance and a
  /// part that fails is run again by itself.
  func testTour1TheMainScreensStates() async throws {
    // States the main screen can only be photographed in from a fresh launch.
    await launch(source: "testImage", command: "log this receipt")
    send()
    if element("reply_speech").waitForExistence(timeout: 90) {
      keep("02 Home reply card")
    } else {
      XCTFail("No reply to photograph. On screen: \(onScreen())")
    }
    app.terminate()
    await launch(
      source: "testImage", command: "think hard about whether I should refinance", env: ["SIDEKICK_BRAIN": "whatLeft"])
    // Not `send()`: its look for the "Allow" question outlasted the title. The launch above answered it.
    let button = element("send_button")
    XCTAssertTrue(button.waitForExistence(timeout: 15), "The main screen should show the Send button")
    button.tap()
    if element("thinking_title").waitForExistence(timeout: 60) { keep("03 Home thinking hard, what about") }
    let deep = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "thinking it through"))
    if deep.firstMatch.waitForExistence(timeout: 90) { keep("03 Home reply, thought hard") }
    // The card is off by default, so the Status pages of the other tours don't have it.
    // Its id covers everything in it, so this stops at its top; one more screenful has its end.
    if scrolledTo("what_left_card", tab: "Status").exists {
      keep("03 Status, what left my phone")
      swipeUp()
      keep("03 Status, what left my phone, end")
    }
    app.terminate()
    await launch(env: ["SIDEKICK_PIN_STATE": "listening"])
    if element("send_button").waitForExistence(timeout: 15) { keep("04 Home listening") }
    app.terminate()
    await launch(backend: Self.nobody)
    let offline = element("state_word")
    _ = offline.waitForExistence(timeout: 15)
    if !waitFor(offline, "label == 'PC offline'", timeout: 30) {
      XCTFail("The main screen should say the PC is offline: \(offline.label)")
    }
    keep("05 Home PC offline")
  }

  func testTour2BrainGlanceAndStatus() async throws {
    guard await launchOnGlasses() else { return }
    keep("01 Home ready")
    brain(prefix: "1")
    glance(prefix: "2")
    status(prefix: "3")
  }

  func testTour3Settings() async throws {
    guard await launchOnGlasses() else { return }
    settings(prefix: "4")
  }

  func testTour4TheGlassesCheck() async throws {
    guard await launchOnGlasses() else { return }
    glassesCheck()
  }

  func testTour5LargestTextAndBoldHomeAndBrain() async throws {
    guard await launchOnGlasses(large: true) else { return }
    // A reply card of its own, so the Recent card is seen at this size whatever ran before.
    send()
    if !element("reply_said").waitForExistence(timeout: 90) {
      XCTFail("No reply card at the largest text. On screen: \(onScreen())")
    }
    largeHomeChecks()
    pages("L01 Home", most: 3)
    backToTop()
    brain(prefix: "L1")
  }

  func testTour6LargestTextAndBoldGlanceAndStatus() async throws {
    guard await launchOnGlasses(large: true) else { return }
    glance(prefix: "L2")
    status(prefix: "L3")
  }

  func testTour7LargestTextAndBoldSettings() async throws {
    guard await launchOnGlasses(large: true) else { return }
    settings(prefix: "L4", part: 0)
  }

  func testTour8LargestTextAndBoldMoreSettings() async throws {
    guard await launchOnGlasses(large: true) else { return }
    settings(prefix: "L4", part: 1)
  }

  // MARK: - The tabs

  private func brain(prefix: String) {
    app.openTab("Brain")
    guard element("brain_heads_up").waitForExistence(timeout: 20) else {
      XCTFail("The Brain tab should load the seeded timeline. On screen: \(onScreen())")
      return
    }
    pages("\(prefix)0 Brain timeline", most: 4)
    backToTop()
    let receipt = element("brain_item_receipt")
    if receipt.waitForExistence(timeout: 5) {
      receipt.tap()
      if element("brain_forget").waitForExistence(timeout: 10) { keep("\(prefix)5 Brain item sheet") }
      app.buttons["Done"].firstMatch.tap()
    } else {
      XCTFail("The seeded timeline should have a receipt")
    }
    let reminders = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reminders'")).firstMatch
    guard reminders.waitForExistence(timeout: 5) else {
      XCTFail("The Brain tab should have a Reminders segment")
      return
    }
    reminders.tap()
    pages("\(prefix)6 Brain reminders", most: 3)
    backToTop()
    app.buttons["Timeline"].firstMatch.tap()
  }

  private func glance(prefix: String) {
    app.openTab("Glance")
    _ = element("glance_card_now").waitForExistence(timeout: 15)
    if auditing {
      // Dec 19: a Try chip ran off the screen's edge at the largest text.
      let window = app.windows.firstMatch.frame
      for chip in app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'glance_example_'")).allElementsBoundByIndex
      where chip.exists {
        XCTAssertLessThanOrEqual(chip.frame.maxX, window.maxX + 1, "A Try chip runs off the screen: \(chip.label)")
      }
      pages("\(prefix)0 Glance", most: 3)
      backToTop()
    } else {
      keep("\(prefix)0 Glance")
    }
  }

  /// The Dec 19 phone test's large-text faults on Home, each checked so the tour fails if it
  /// comes back: the title broke as "Side-" over "kick", and "You said" sat beside the words
  /// in two narrow columns.
  private func largeHomeChecks() {
    let title = app.staticTexts.matching(NSPredicate(format: "label == 'Sidekick'")).firstMatch
    if title.waitForExistence(timeout: 5) {
      XCTAssertGreaterThan(title.frame.width, title.frame.height * 2, "The title should be on one line")
    } else {
      XCTFail("The title should show")
    }
    let label = element("reply_you_said")
    let said = element("reply_said")
    if label.exists, said.exists {
      XCTAssertGreaterThanOrEqual(
        said.frame.minY, label.frame.maxY - 1, "\"You said\" should be above the words at this size")
    }
  }

  private func status(prefix: String) {
    app.openTab("Status")
    _ = element("status_spend_today").waitForExistence(timeout: 15)
    pages("\(prefix)0 Status", most: 10)
    // The link is near the top.
    backToTop()
    let link = scrolledTo("phone_test_link")
    if link.exists {
      let parent = depth
      link.tap()
      depth = 0
      _ = element("phone_test_summary").waitForExistence(timeout: 15)
      pages("\(prefix)8 Phone test", most: 3)
      goBack()
      depth = parent
    } else {
      XCTFail("Status should link to the phone test")
    }
    backToTop()
  }

  /// Settings and each page under it. `part` 0 or 1 does half of them (the large-text pass is
  /// too long for one test); nil does all.
  private func settings(prefix: String, part: Int? = nil) {
    app.openTab("Settings")
    if part != 1 { pages("\(prefix)0 Settings", most: 6) }
    let subPages: [(link: String, name: String, most: Int)] = [
      ("backend_link", "Backend", 2),
      ("silent_controls_link", "Silent controls", 14),
      ("extras_link", "New features", 5),
      ("brain_link", "Brain 2.0", 8),
      ("Mock glasses", "Mock glasses", 2),
      ("Log", "Log", 1),
    ]
    for (index, page) in subPages.enumerated() where part == nil || (index < 2) == (part == 0) {
      backToTop()
      let link = scrolledTo(page.link)
      guard link.exists else {
        XCTFail("Settings should link to \(page.name). On screen: \(onScreen())")
        continue
      }
      let parent = depth
      // `isHittable` said yes for a row at the largest text that then had no point to tap
      // (run 50519316627, testTour7): it was partly under a bar. This drags it clear first. A
      // check of its own in `scrolledTo` (run 50523782053) made whole swipes skip past rows.
      tapWhenInView(link)
      depth = 0
      pages("\(prefix)\(index + 1) \(page.name)", most: page.most)
      goBack()
      // The drags moved the list a little further down; Settings has no pull-to-refresh, so
      // one swipe too many on the way back up costs nothing.
      depth = parent + 1
    }
    backToTop()
  }

  /// The glasses check mid-run and finished, as RoundAUITests runs it.
  private func glassesCheck() {
    let run = scrolledTo("glasses_check_run", tab: "Status")
    guard run.exists else {
      XCTFail("Status should have the glasses check")
      return
    }
    run.tap()
    allowLocalNetworkIfAsked()
    let skip = element("check_offer_skip")
    if skip.waitForExistence(timeout: 120) {
      keep("50 Glasses check, mid-run")
    }
    for _ in 0..<2 where skip.waitForExistence(timeout: 120) {
      skip.tap()
      _ = waitUntilGone(skip, timeout: 5)
    }
    tapWhenInView(element("check_mock_hey_meta"))
    let summary = element("glasses_check_summary")
    guard summary.waitForExistence(timeout: 180) else {
      XCTFail("The glasses check should finish. On screen: \(onScreen())")
      return
    }
    keep("51 Glasses check, finished")
    swipeUp()
    keep("52 Glasses check, finished 2")
  }

  // MARK: - Helpers

  private func launch(
    source: String = "mockGlasses", backend: String = ScreenshotTour.backend, command: String = "log this receipt",
    env: [String: String] = [:], arguments: [String] = []
  ) async {
    app.launchArguments = TestLaunch.arguments + arguments
    app.launchEnvironment = [
      "SIDEKICK_COMMAND": command,
      "MWDAT_TEST_SERVER_PORT_FILE": portFilePath,
      "SIDEKICK_BACKEND_URL": backend,
      "SIDEKICK_TOKEN": "ci-token",
      "SIDEKICK_SOURCE": source,
    ].merging(env) { _, new in new }
    MockServer.forget(portFilePath)
    app.launch()
    mockClient = MockServer.client(portFile: portFilePath) ?? MockDeviceTestClient(portFilePath: portFilePath)
    let reachable = await mockClient.waitForServer(timeout: 15)
    XCTAssertTrue(reachable, "The mock device test server should be running")
  }

  /// Launches on paired, worn mock glasses against the seeded backend. False (and a failure)
  /// when the main screen doesn't come up.
  private func launchOnGlasses(large: Bool = false) async -> Bool {
    if large {
      pageScale = 3
      auditing = true
      await launch(env: ["SIDEKICK_BOLD": "1"], arguments: Self.largest)
    } else {
      await launch()
    }
    do {
      try await pairWornGlasses()
    } catch {
      XCTFail("The mock glasses couldn't be paired: \(error)")
      return false
    }
    guard element("send_button").waitForExistence(timeout: 15) else {
      XCTFail("The main screen should show. On screen: \(onScreen())")
      return false
    }
    return true
  }

  private func pairWornGlasses() async throws {
    let paired = try await mockClient.kit.pairGlasses()
    glasses = paired
    try await paired.powerOn()
    try await paired.don()
    try await paired.services.camera.setCameraFeed(resourceName: "plant", ext: "mp4")
    try await paired.services.camera.setCapturedImage(resourceName: "mock_receipt", ext: "png")
  }

  private func unpair() async {
    if let glasses { try? await mockClient.kit.unpairDevice(glasses) }
    glasses = nil
  }

  private func element(_ id: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: id).firstMatch
  }

  private func onScreen() -> String {
    app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
  }

  private func send() {
    let button = element("send_button")
    XCTAssertTrue(button.waitForExistence(timeout: 15), "The main screen should show the Send button")
    button.tap()
    allowLocalNetworkIfAsked()
  }

  private func allowLocalNetworkIfAsked() {
    let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
    if allow.waitForExistence(timeout: 3) { allow.tap() }
  }

  /// One picture of the whole screen, kept with the run.
  private func keep(_ name: String, _ screen: XCUIScreenshot? = nil) {
    let picture = XCTAttachment(screenshot: screen ?? XCUIScreen.main.screenshot())
    picture.name = name
    picture.lifetime = .keepAlways
    add(picture)
  }

  /// A scrolling screen from the top down, a picture a screenful, until it stops moving or
  /// `most` pictures. XCTest waits for the app to settle after each swipe.
  private func pages(_ name: String, most: Int) {
    var last: Data?
    let most = most * pageScale
    for page in 1...most {
      let screen = XCUIScreen.main.screenshot()
      let png = screen.pngRepresentation
      if png == last {
        // The last swipe didn't move it: it was already at the bottom.
        depth = max(0, depth - 1)
        return
      }
      last = png
      keep(page == 1 ? name : "\(name) \(page)", screen)
      if page == 1 { audit(name) }
      if page < most { swipeUp() }
    }
  }

  /// Apple's accessibility audit: every control has a label a VoiceOver user can act on, and
  /// no text is cut off at the largest size. Text cut off fails the tour (the Dec 19 phone test
  /// found cut text the old print-only audit had listed and nobody fixed); a weak label is
  /// still an "AUDIT" line in the log. The picture is kept either way, so the failure shows
  /// what was cut.
  private func audit(_ screen: String) {
    guard auditing else { return }
    // A box, not a captured var: the handler may be treated as concurrent code.
    let clipped = NSMutableArray()
    // What the screen shows: the window above the tab bar. Text that runs past it is where the
    // list was scrolled to, not cut by its layout (Round C: two runs failed on rows half under
    // the tab bar while the screenshot showed nothing cut), so it is printed, not counted.
    let window = app.windows.firstMatch.frame
    let tabBar = app.tabBars.firstMatch
    let bottom = tabBar.exists ? min(window.maxY, tabBar.frame.minY) : window.maxY
    let shown = CGRect(x: window.minX, y: window.minY, width: window.width, height: bottom - window.minY)
    do {
      try app.performAccessibilityAudit(for: [.sufficientElementDescription, .textClipped]) { issue in
        let label = issue.element?.label ?? ""
        let id = issue.element?.identifier ?? ""
        // An item the audit names no element for can't be placed; it is printed, not counted
        // (real cut text has its element and label). Reading a frame needs the element to exist.
        let frame = issue.element.flatMap { $0.exists ? $0.frame : nil } ?? .null
        let atEdge = frame.isNull || !shown.insetBy(dx: -1, dy: -1).contains(frame)
        print("AUDIT \(screen) | \(issue.compactDescription) | \(label) | \(id)\(atEdge ? " | at the edge or unplaced, not counted" : "")")
        if issue.auditType == .textClipped, !atEdge { clipped.add("\(label) [\(id)] at \(frame)") }
        return true
      }
    } catch {
      print("AUDIT \(screen) | the audit couldn't run: \(error)")
    }
    if clipped.count > 0 {
      let names = clipped.compactMap { $0 as? String }
      XCTFail("\(screen): text cut off at the largest size: \(names.joined(separator: "; "))")
    }
  }

  private func swipeUp() {
    app.swipeUp()
    depth += 1
  }

  /// Back to the top of the current screen, by as many swipes as took it down.
  private func backToTop() {
    for _ in 0..<depth { app.swipeDown() }
    depth = 0
  }

  /// Finds an element by identifier, or by label for a plain link, scrolling down for it.
  private func scrolledTo(_ id: String, tab: String? = nil) -> XCUIElement {
    if let tab { app.openTab(tab) }
    let byID = element(id)
    let byLabel = app.buttons.matching(NSPredicate(format: "label == %@", id)).firstMatch
    for _ in 0..<12 {
      if byID.exists, byID.isHittable { return byID }
      if byLabel.exists, byLabel.isHittable { return byLabel }
      swipeUp()
    }
    return byID.exists ? byID : byLabel
  }

  /// Goes back and waits for the page to have gone, so the next look at the list isn't taken
  /// in the middle of the slide back.
  private func goBack() {
    let back = app.navigationBars.buttons.element(boundBy: 0)
    guard back.waitForExistence(timeout: 5) else { return }
    back.tap()
    if !waitUntilGone(back, timeout: 5) {
      XCTContext.runActivity(named: "The page was still there 5 s after Back") { _ in }
    }
  }

  private func waitUntilGone(_ item: XCUIElement, timeout: TimeInterval) -> Bool {
    waitFor(item, "exists == false", timeout: timeout)
  }

  /// Waits for a condition on an element. Not async, because XCTWaiter's wait isn't allowed
  /// in an async context.
  private func waitFor(_ item: XCUIElement, _ condition: String, timeout: TimeInterval) -> Bool {
    let met = XCTNSPredicateExpectation(predicate: NSPredicate(format: condition), object: item)
    return XCTWaiter().wait(for: [met], timeout: timeout) == .completed
  }

  /// Taps a button that may be below the screen or under the tab bar: drags the list a little
  /// at a time until the button sits clear of both edges.
  private func tapWhenInView(_ button: XCUIElement) {
    guard button.waitForExistence(timeout: 120) else { return }
    let screen = app.frame
    for _ in 0..<8 {
      // A snapshot throws, instead of failing the test, when the button has just gone.
      guard let frame = try? button.snapshot().frame else { return }
      if frame.maxY > screen.maxY - 160 {
        drag(by: -250)
      } else if frame.minY < screen.minY + 140 {
        drag(by: 250)
      } else {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
        return
      }
    }
  }

  private func drag(by dy: CGFloat) {
    let screen = app.frame
    let from = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: screen.midX, dy: screen.midY))
    from.press(forDuration: 0.1, thenDragTo: from.withOffset(CGVector(dx: 0, dy: dy)))
  }
}
