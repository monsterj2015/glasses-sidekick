import Foundation

extension AppModel {
  /// Settings > Brain 2.0 asks each time it appears: Apple Intelligence can be turned on, or
  /// the model finish downloading, while the app runs.
  func refreshOfflineBrainState() {
    offlineBrainState = offlineBrain.model.availability.words
  }
}
