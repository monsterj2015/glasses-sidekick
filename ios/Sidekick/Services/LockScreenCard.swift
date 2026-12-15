import ActivityKit
import Foundation

/// Puts a glance on the Lock Screen as a Live Activity. A trial, behind its own switch: it
/// needs the widget extension, which is a second signed target under free signing.
/// https://developer.apple.com/documentation/activitykit/displaying-live-data-with-live-activities
@MainActor
final class LockScreenCard {
  private var activity: Activity<GlanceAttributes>?

  /// Shows the card, or replaces the one that is up. Returns why it could not, or nil.
  func show(title: String, body: String) async -> String? {
    guard ActivityAuthorizationInfo().areActivitiesEnabled else {
      return "Live Activities are off for Sidekick. Turn them on in the iPhone's Settings > Sidekick."
    }
    let content = ActivityContent(
      state: GlanceAttributes.state(title: title, body: body),
      staleDate: Date().addingTimeInterval(GlanceAttributes.shownFor))
    if let activity, activity.activityState == .active {
      await activity.update(content)
      return nil
    }
    do {
      activity = try Activity.request(attributes: GlanceAttributes(), content: content, pushType: nil)
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  func clear() async {
    await activity?.end(nil, dismissalPolicy: .immediate)
    activity = nil
  }
}
