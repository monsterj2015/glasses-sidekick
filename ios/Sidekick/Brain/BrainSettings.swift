import SwiftUI

/// Settings > Brain 2.0: one section per feature, each with its switch and what it does.
struct BrainSettingsView: View {
  @EnvironmentObject private var model: AppModel

  var body: some View {
    Form {
      Section {
        Toggle("Offline brain", isOn: $model.brain.offlineBrain).accessibilityIdentifier("brain_offline")
        LabeledContent("Apple\u{2019}s model", value: model.offlineBrainState)
          .accessibilityIdentifier("offline_brain_state")
      } footer: {
        Text(
          "When the PC can't be reached, Apple's on-device model answers plain questions, on this phone only. Nothing leaves the phone and nothing is saved. It can't see a photo, so questions about what's in view, receipts and reminders still wait for the PC. Needs Apple Intelligence on iOS 26."
        )
      }
    }
    .navigationTitle("Brain 2.0")
    .onAppear { model.refreshOfflineBrainState() }
  }
}
