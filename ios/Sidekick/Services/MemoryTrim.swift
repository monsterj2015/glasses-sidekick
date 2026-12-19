import Foundation
import UIKit

/// How much memory the app uses, as iOS counts it. The first MetricKit report (Dec 17) showed
/// two background exits for memory pressure, and pocket mode logged a 475-second suspension
/// the next morning, so the footprint is logged when the app leaves the screen, comes back,
/// and in the pocket lines, to show what iOS saw. (iOS's remaining allowance,
/// `os_proc_available_memory`, is a C function Swift cannot call without a bridging header.)
enum MemoryUse {
  /// The app's footprint in MB: the number iOS holds against its limit (`phys_footprint`, the
  /// same figure as Xcode's memory gauge).
  static func footprintMB() -> Int? {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) {
      $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    guard result == KERN_SUCCESS else { return nil }
    return Int(info.phys_footprint / 1_048_576)
  }

  /// The footprint for a log line; empty when the kernel did not answer.
  static func logData() -> [String: String] {
    guard let footprint = footprintMB() else { return [:] }
    return ["footprint_mb": "\(footprint)"]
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

  /// What the app itself holds in Recent, for the log: how many cards, and the photo bytes
  /// still on them. Sizes only.
  @MainActor static func holders(_ history: [HistoryItem]) -> [String: String] {
    let photos = history.compactMap(\.photo)
    let bytes = photos.reduce(0) { $0 + $1.count }
    return [
      "recent_cards": "\(history.count)", "recent_photos": "\(photos.count)",
      "recent_photo_kb": "\(bytes / 1024)", "image_classifier": PhotoLabels.used ? "loaded" : "no",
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
