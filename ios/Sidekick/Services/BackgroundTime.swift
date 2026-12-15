import UIKit

/// The short extra time iOS allows an app that has just left the screen, used to finish
/// sending a command and the log. Held in one place so it is always ended exactly once.
/// https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask(withname:expirationhandler:)
@MainActor
enum BackgroundTime {
  /// How long to wait for a command in flight. iOS allows about 30 seconds in all.
  static let budget: TimeInterval = 25
  private static var task: UIBackgroundTaskIdentifier = .invalid

  static func begin() {
    end()
    task = UIApplication.shared.beginBackgroundTask(withName: "sidekick.finish") {
      // Out of time: iOS ends the app if the task is still open when this returns.
      Task { @MainActor in BackgroundTime.end() }
    }
  }

  static func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}
