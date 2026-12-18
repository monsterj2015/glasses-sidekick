import UIKit

/// What the app does differently in the UI tests (`--ui-testing`), all in one place. Nothing
/// here runs on a phone.
enum UITestMode {
  @MainActor static func prepare() {
    IdleProbe.shared.start()
    // XCTest waits for the app's animations to end before every tap, for up to 30 s. An
    // indeterminate spinner never ends: the photo placeholder in a Brain item held a test
    // for 31 s while the first photo came from a cold PC (run 50312494114). With animations
    // off, a spinner is a still picture and a tap goes through at once. The lens is a Canvas
    // drawing, not an animation, and keeps its own rate (the tests pin it "still").
    UIView.setAnimationsEnabled(false)
  }
}
