import Foundation
import UIKit

/// How much memory the app uses, as iOS counts it. The first MetricKit report (Dec 17) showed
/// two background exits for memory pressure, and pocket mode logged a 475-second suspension
/// the next morning, so the footprint is logged when the app leaves the screen, comes back,
/// and in the pocket lines, to show what iOS saw. iOS's remaining allowance comes from the same
/// kernel call (`limit_bytes_remaining`).
enum MemoryUse {
  /// The app's footprint in MB: the number iOS holds against its limit (`phys_footprint`, the
  /// same figure as Xcode's memory gauge).
  static func footprintMB() -> Int? {
    vmInfo().map { Int($0.phys_footprint / 1_048_576) }
  }

  private static func vmInfo() -> task_vm_info_data_t? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? info : nil
  }

  /// The footprint for a log line, split by what the kernel tags memory as, so the holders
  /// show without a profiler (Dec 19: 78-102 MB in the background after use, and nothing the
  /// trim freed): `graphics_mb` (views, layers, the GPU), `media_mb` (camera and video
  /// buffers), `neural_mb` (models on the Neural Engine), and `limit_left_mb`, how far the app
  /// is from being ended. Empty when the kernel did not answer.
  static func logData() -> [String: String] {
    guard let info = vmInfo() else { return [:] }
    // The ledger tags are signed (int64_t) and the footprint and limit unsigned in the SDK.
    func mb<Bytes: BinaryInteger>(_ bytes: Bytes) -> String { "\(Int64(clamping: bytes) / 1_048_576)" }
    return [
      "footprint_mb": mb(info.phys_footprint),
      "graphics_mb": mb(info.ledger_tag_graphics_footprint + info.ledger_tag_graphics_footprint_compressed),
      "media_mb": mb(info.ledger_tag_media_footprint + info.ledger_tag_media_footprint_compressed),
      "neural_mb": mb(info.ledger_tag_neural_footprint + info.ledger_tag_neural_footprint_compressed),
      "limit_left_mb": mb(info.limit_bytes_remaining),
    ]
  }
}

/// The footprint after each step of a trim: "recent_photos:-12,thumbs:-1,recognisers:-40".
struct MemorySteps {
  private var last = MemoryUse.footprintMB()
  private var parts: [String] = []

  mutating func mark(_ step: String) {
    let now = MemoryUse.footprintMB()
    if let now, let last { parts.append("\(step):\(now - last)") }
    last = now
  }

  var words: String { parts.joined(separator: ",") }
}

/// What the app lets go of when it leaves the screen or iOS warns about memory. Pocket mode
/// needs the listener, its speech model and the glasses session; it does not need the photo
/// bytes on the Recent cards, the thumbnails of saved photos or the phone camera's last frame.
/// Pure, so it is unit tested.
enum MemoryTrim {
  /// Recent with the photo bytes dropped from older finished cards (answered or failed).
  /// Older cards never show their photo (only the newest card does), the PC has the photo of
  /// every answered command, and a failed one cannot be sent again. Never dropped: the newest
  /// card's, and the photo of a command still on its way, waiting in the queue or not sent
  /// (Dec 19 phone test: a held note's photo must never be the one let go; the queue has it on
  /// disk too). `held` counts the photos kept because their command is not finished.
  static func trimmed(_ history: [HistoryItem]) -> (items: [HistoryItem], dropped: Int, held: Int) {
    var items = history
    var dropped = 0
    var held = 0
    for index in items.indices where items[index].photo != nil {
      let finished = items[index].state == .done || items[index].state == .failed
      guard finished else {
        held += 1
        continue
      }
      guard index > 0 else { continue }
      items[index].photo = nil
      dropped += 1
    }
    return (items, dropped, held)
  }

  /// Recent keeps its newest `most` cards (Home shows 21); older finished ones go. A card
  /// whose command is not finished is never dropped. Before Dec 19 Recent only ever grew.
  static let most = 25

  static func capped(_ history: [HistoryItem], most: Int = MemoryTrim.most) -> (items: [HistoryItem], dropped: Int) {
    guard history.count > most else { return (history, 0) }
    var kept: [HistoryItem] = []
    var dropped = 0
    for (index, item) in history.enumerated() {
      let finished = item.state == .done || item.state == .failed
      if index < most || !finished { kept.append(item) } else { dropped += 1 }
    }
    return (kept, dropped)
  }

  /// What the app itself holds in Recent, for the log: how many cards, and the photo bytes
  /// still on them. Sizes only.
  static func holders(_ history: [HistoryItem]) -> [String: String] {
    let photos = history.compactMap(\.photo)
    let bytes = photos.reduce(0) { $0 + $1.count }
    return [
      "recent_cards": "\(history.count)", "recent_photos": "\(photos.count)",
      "recent_photo_kb": "\(bytes / 1024)",
    ]
  }
}

/// Calls `handler` when iOS warns the app about memory, so it can trim before iOS ends it.
@MainActor
final class MemoryWarning {
  private var observer: NSObjectProtocol?

  init(_ handler: @escaping @MainActor () -> Void) {
    observer = NotificationCenter.default.addObserver(
      forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main
    ) { _ in
      Task { @MainActor in handler() }
    }
  }
}
