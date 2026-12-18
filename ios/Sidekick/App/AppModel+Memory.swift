import Foundation

/// What the app lets go of in the background (Round B, part 1, item 4). The rule for Recent
/// is `MemoryTrim`; this only applies it to the app's holders.
extension AppModel {
  /// Drops what pocket mode does not need: photo bytes on older Recent cards, the
  /// thumbnails, the phone camera's last frame, the talk button's spare recogniser and the
  /// listener's spare one. Returns how many Recent photos were dropped.
  @discardableResult
  func trimMemory() -> Int {
    let trimmed = MemoryTrim.trimmed(history)
    if trimmed.dropped > 0 { history = trimmed.items }
    ThumbCache.shared.clear()
    talk.release()
    listener.releaseSpare()
    return trimmed.dropped
  }

  /// iOS warned about memory: trim, and log the footprint, so the PC log shows how close the
  /// app came to being ended.
  func memoryWarned() {
    let before = MemoryUse.logData()
    let freed = trimMemory()
    var data = MemoryUse.logData()
    data["before_mb"] = before["footprint_mb"] ?? "?"
    data["photos_dropped"] = "\(freed)"
    Log.warn("app", "memory_warning", "", data)
  }
}
