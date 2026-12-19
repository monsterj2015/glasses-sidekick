import MWDATMockDevice
import UIKit

/// What the app does differently in the UI tests (`--ui-testing`), all in one place. Nothing
/// here runs on a phone.
enum UITestMode {
  /// True in the UI tests, once `prepare` ran.
  @MainActor private(set) static var active = false

  /// A state the screenshot tour shows without being able to cause it, such as "listening"
  /// (a test can't hold the talk button and take a picture at once): SIDEKICK_PIN_STATE.
  static let pinnedState: SidekickState? = testValue("SIDEKICK_PIN_STATE").flatMap(SidekickState.init(rawValue:))

  /// Bold Text for the tour's large-text pass: SIDEKICK_BOLD=1. iOS has no launch argument
  /// for it, unlike the text size.
  static let boldText = testValue("SIDEKICK_BOLD") == "1"

  /// An environment value, in the UI tests only.
  private static func testValue(_ name: String) -> String? {
    let info = ProcessInfo.processInfo
    guard info.arguments.contains("--ui-testing") else { return nil }
    return info.environment[name]
  }

  /// The UI tests drive a simulated device from the test process over a loopback test server.
  /// https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios
  @MainActor static func startMockGlasses(portFile: String?) {
    MockDeviceKit.shared.enable()
    Task {
      do {
        _ = try await MockDeviceKit.shared.startTestServer(portFilePath: portFile)
      } catch {
        Log.error("mock", "test_server_failed", "\(error)")
      }
    }
  }

  @MainActor static func prepare() {
    active = true
    IdleProbe.shared.start()
    // XCTest waits for the app's animations to end before every tap, for up to 30 s. An
    // indeterminate spinner never ends: the photo placeholder in a Brain item held a test
    // for 31 s while the first photo came from a cold PC (run 50312494114). `Spinner` shows a
    // still mark in the tests instead, and this turns off UIKit's view animations as well
    // (it may not reach every animation, so the idle probe stays on to show what is left).
    // The lens is a Canvas drawing, not an animation, and keeps its own rate (the tests pin
    // it "still").
    UIView.setAnimationsEnabled(false)
  }
}
