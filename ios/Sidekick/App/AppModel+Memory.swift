import Foundation

/// What the app lets go of in the background (Round B, part 1, item 4). The rule for Recent
/// is `MemoryTrim`; this only applies it to the app's holders.
extension AppModel {
  /// Drops what pocket mode does not need: photo bytes on older Recent cards, the
  /// thumbnails, the phone camera's last frame, the talk button's spare recogniser and the
  /// listener's spare one. Returns how many Recent photos were dropped, how many were kept
  /// because their command is not finished, and what each step gave back in MB.
  @discardableResult
  func trimMemory() -> (dropped: Int, held: Int, steps: String) {
    // Round B.3, item 4: 132-139 MB in the background on Dec 19, against 36 MB after Round B
    // part 1. What each step gave back goes in the log line, so the biggest holders show.
    var steps = MemorySteps()
    let trimmed = MemoryTrim.trimmed(history)
    if trimmed.dropped > 0 { history = trimmed.items }
    steps.mark("recent_photos")
    ThumbCache.shared.clear()
    steps.mark("thumbs")
    talk.release()
    listener.releaseSpare()
    steps.mark("recognisers")
    return (trimmed.dropped, trimmed.held, steps.words)
  }

  /// Trims, and says for the log what the footprint was before and after, what each step gave
  /// back and what Recent still holds. Sizes and counts only.
  func trimAndMeasure() -> [String: String] {
    let before = MemoryUse.logData()
    let freed = trimMemory()
    var data = MemoryUse.logData()
    data["before_mb"] = before["footprint_mb"] ?? "?"
    data["photos_dropped"] = "\(freed.dropped)"
    data["photos_kept_queued"] = "\(freed.held)"
    data["freed"] = freed.steps
    data.merge(MemoryTrim.holders(history)) { first, _ in first }
    data.merge(thingSpotter.logData(waiting: thingsWaited)) { first, _ in first }
    return data
  }

  /// iOS warned about memory: trim, and log the footprint, so the PC log shows how close the
  /// app came to being ended.
  func memoryWarned() {
    Log.warn("app", "memory_warning", "", trimAndMeasure())
  }
}
