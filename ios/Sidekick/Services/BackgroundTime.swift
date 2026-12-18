import UIKit

/// Extra time for one command, so that it is finished even if iOS would otherwise suspend the
/// app half way through. One per command, each ended exactly once.
@MainActor
enum CommandTime {
  static func begin() -> UIBackgroundTaskIdentifier {
    var id = UIBackgroundTaskIdentifier.invalid
    id = UIApplication.shared.beginBackgroundTask(withName: "sidekick.command") {
      UIApplication.shared.endBackgroundTask(id)
    }
    return id
  }

  static func end(_ id: UIBackgroundTaskIdentifier) {
    if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
  }
}

/// The short extra time iOS allows an app that has just left the screen, used to finish
/// sending a command and the log. Held in one place so it is always ended exactly once.
/// https://developer.apple.com/documentation/uikit/uiapplication/beginbackgroundtask(withname:expirationhandler:)
@MainActor
enum BackgroundTime {
  /// How long to wait for a command in flight. iOS allows about 30 seconds in all.
  static let budget: TimeInterval = 25
  private static var task: UIBackgroundTaskIdentifier = .invalid
  /// Counts the times the app left the screen, so the wait of an older stay in the background
  /// does not end the time of a newer one (back on screen and away again meanwhile).
  private(set) static var run = 0

  /// Returns this stay's number, for `end(run:)`.
  @discardableResult
  static func begin() -> Int {
    end()
    run += 1
    task = UIApplication.shared.beginBackgroundTask(withName: "sidekick.finish") {
      // Out of time: iOS ends the app if the task is still open when this returns.
      Task { @MainActor in BackgroundTime.end() }
    }
    return run
  }

  /// Ends the time of stay `run` only; an older stay's wait does nothing.
  static func end(run: Int) {
    guard run == self.run else { return }
    end()
  }

  static func end() {
    guard task != .invalid else { return }
    UIApplication.shared.endBackgroundTask(task)
    task = .invalid
  }
}
