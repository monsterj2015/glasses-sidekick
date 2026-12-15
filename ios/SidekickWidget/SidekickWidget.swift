import ActivityKit
import SwiftUI
import WidgetKit

/// The widget extension. Its only job is to draw the glance card on the Lock Screen and in the
/// Dynamic Island. It has no network access and reads nothing but the text the app hands it.
@main
struct SidekickWidgets: WidgetBundle {
  var body: some Widget {
    GlanceLiveActivity()
  }
}

struct GlanceLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: GlanceAttributes.self) { context in
      VStack(alignment: .leading, spacing: 4) {
        Text(context.state.title).font(.headline).lineLimit(1)
        Text(context.state.body).font(.subheadline).lineLimit(5)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.center) {
          Text(context.state.title).font(.headline).lineLimit(1)
        }
        DynamicIslandExpandedRegion(.bottom) {
          Text(context.state.body).font(.subheadline).lineLimit(3)
        }
      } compactLeading: {
        Image(systemName: "eyeglasses")
      } compactTrailing: {
        Text(context.state.title).lineLimit(1)
      } minimal: {
        Image(systemName: "eyeglasses")
      }
    }
  }
}
