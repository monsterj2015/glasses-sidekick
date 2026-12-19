import Foundation
import Vision

/// Looks for the things a "when I see …" reminder waits for, in a photo the phone took anyway.
/// Apple's classifier costs about 47 MB the first time it runs (MemoryProbeTests, Round B.3), and
/// Vision keeps it for as long as the app runs: it has no call to let a built-in model go. So it
/// is never loaded unless such a reminder is waiting, is not used once the last one is done or
/// deleted, and the background log says what it cost.
@MainActor
final class ThingSpotter {
  enum State: String {
    /// Never loaded in this launch.
    case off = "no"
    /// Loaded, and a "when I see" reminder is waiting.
    case inUse = "in_use"
    /// Loaded earlier; no reminder waits now, so it is not used. Vision still holds it.
    case stopped
  }

  private(set) var state: State = .off
  /// The footprint change of the first run, in MB.
  private(set) var costMB: Int?
  private let label: (Data) async -> [String]

  init(label: @escaping (Data) async -> [String] = PhotoLabels.labels(in:)) {
    self.label = label
  }

  /// The things in `jpeg`, or nothing (and no model loaded) when no reminder waits for one.
  func things(in jpeg: Data, waiting: Bool) async -> [String] {
    update(waiting: waiting)
    guard waiting else { return [] }
    let before = state == .off ? MemoryUse.footprintMB() : nil
    let found = await label(jpeg)
    if let before, let after = MemoryUse.footprintMB() { costMB = after - before }
    state = .inUse
    return found
  }

  /// The trigger list changed: with no "when I see" reminder left, the classifier is not used.
  func update(waiting: Bool) {
    if !waiting, state == .inUse { state = .stopped }
  }

  /// For app/background: sizes and states only.
  func logData(waiting: Bool) -> [String: String] {
    update(waiting: waiting)
    var data = ["image_classifier": state.rawValue]
    if let costMB { data["image_classifier_mb"] = "\(costMB)" }
    return data
  }
}

/// The things Apple's on-device classifier sees in a photo ("dog", "bicycle"). It names kinds
/// of things, never people, and runs on the copy whose faces are already blurred.
enum PhotoLabels {
  static let floor: Float = 0.3

  static func labels(in jpeg: Data) async -> [String] {
    let found = await Task.detached(priority: .utility) { () -> Result<[String], Error> in
      // Vision's own objects go when this pool drains. Its model stays loaded regardless
      // (measured in MemoryProbeTests).
      autoreleasepool {
        let request = VNClassifyImageRequest()
        request.preferBackgroundProcessing = true
        do {
          try VNImageRequestHandler(data: jpeg, options: [:]).perform([request])
          return .success((request.results ?? []).filter { $0.confidence >= Self.floor }.map(\.identifier))
        } catch {
          return .failure(error)
        }
      }
    }.value
    switch found {
    case .success(let labels): return labels
    case .failure(let error):
      let why = error.localizedDescription
      await MainActor.run { Log.warn("brain", "photo_labels_failed", why) }
      return []
    }
  }
}
