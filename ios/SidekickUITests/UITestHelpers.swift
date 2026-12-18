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
