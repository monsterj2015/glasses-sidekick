import AppIntents
import Foundation

/// Where a press of the iPhone's Action Button waits until the app is ready for it.
@MainActor
final class IntentInbox {
  static let shared = IntentInbox()
  private var waiting = false
  /// Set by the app once it is running.
  var handler: (() -> Void)? {
    didSet {
      if waiting, let handler {
        waiting = false
        handler()
      }
    }
  }

  func fire() {
    if let handler { handler() } else { waiting = true }
  }
}

/// Lets the Action Button (or a Shortcut, or Siri) trigger Sidekick. What it does is whatever
/// the "Action Button" row in Settings > Controls says, and nothing unless its switch is on.
/// To use it: iPhone Settings > Action Button > Shortcut > Sidekick.
struct SidekickActionIntent: AppIntent {
  static var title: LocalizedStringResource = "Trigger Sidekick"
  static var description = IntentDescription("Does what Sidekick's Action Button control is set to.")
  // Sidekick needs to be in front to use the microphone and camera.
  static var openAppWhenRun = true

  @MainActor
  func perform() async throws -> some IntentResult {
    IntentInbox.shared.fire()
    return .result()
  }
}

struct SidekickShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(
      intent: SidekickActionIntent(),
      phrases: ["Trigger \(.applicationName)"],
      shortTitle: "Trigger Sidekick",
      systemImageName: "eyeglasses")
  }
}
