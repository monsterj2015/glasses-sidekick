import Foundation

/// Leaving the screen and coming back, and what the app lets go of in the background (Round B,
/// part 1, item 4; moved out of AppModel.swift in Round C, Part 0). The rule for Recent is
/// `MemoryTrim`; this only applies it to the app's holders.
extension AppModel {
  /// The app left the screen: the phone was locked or another app was opened. Sidekick is
  /// meant to keep working like that, so nothing is stopped here. What is done: say so in the
  /// log, and ask iOS for its half minute of extra time so a command that is being sent and
  /// the log itself are finished, not cut off.
  func wentToBackground() {
    backgroundedAt = Date()
    appActive = false
    let run = BackgroundTime.begin()
    Task {
      // The microphone stops first (unless pocket mode keeps it), then the trim, then the
      // measure: on Dec 19 the line was taken before the listener had stopped and read 67 MB
      // for a launch that sat at 30 MB a minute later.
      await listenUpkeep()
      // Pocket mode's listener start can take a moment: back on screen by then, nothing is
      // trimmed and no background line is written after the foreground one.
      guard !appActive else {
        BackgroundTime.end(run: run)
        return
      }
      var data: [String: String] = [
        "session": glasses.sessionText, "stream": glasses.streamText, "busy": "\(busy)", "mic_paused": "\(micPaused)",
      ]
      data.merge(trimAndMeasure()) { first, _ in first }
      Log.info("app", "background", "", data)
      await RemoteLogger.shared.flush()
      // The command in hand gets the background time iOS gave; its end is waited for, not
      // looked for every half second.
      if busy { _ = await notBusy.wait(upTo: BackgroundTime.budget, for: "the command in hand before the background time ends") }
      await RemoteLogger.shared.flush()
      BackgroundTime.end(run: run)
    }
  }

  func cameToFront() {
    if let since = backgroundedAt {
      backgroundedAt = nil
      Log.info(
        "app", "foreground", "\(Int(Date().timeIntervalSince(since))) s away",
        ["session": glasses.sessionText, "stream": glasses.streamText].merging(MemoryUse.logData()) { first, _ in first })
    }
    BackgroundTime.end()
    appActive = true
    everActive = true
    micAskedForTime = false
    // On screen again: the microphone is tried now, not at the next step of its schedule.
    micRetry.retryNow()
    Task { await listenUpkeep() }
    Task { await refresh() }
  }

  /// Drops what pocket mode does not need: photo bytes on older Recent cards, the
  /// thumbnails, the phone camera's last frame, the talk button's spare recogniser and the
  /// listener's spare one. Returns how many Recent photos were dropped, how many were kept
  /// because their command is not finished, and what each step gave back in MB.
  @discardableResult
  func trimMemory() -> (dropped: Int, held: Int, cards: Int, steps: String) {
    // Round B.3, item 4: 132-139 MB in the background on Dec 19, against 36 MB after Round B
    // part 1. What each step gave back goes in the log line, so the biggest holders show.
    var steps = MemorySteps()
    let trimmed = MemoryTrim.trimmed(history)
    if trimmed.dropped > 0 { history = trimmed.items }
    let capped = MemoryTrim.capped(history)
    if capped.dropped > 0 { history = capped.items }
    steps.mark("recent_photos")
    // Replies and photos fetched from the PC: URLSession keeps a copy in memory as well.
    URLCache.shared.removeAllCachedResponses()
    steps.mark("url_cache")
    ThumbCache.shared.clear()
    steps.mark("thumbs")
    talk.release()
    listener.releaseSpare()
    steps.mark("recognisers")
    return (trimmed.dropped, trimmed.held, capped.dropped, steps.words)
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
    data["cards_dropped"] = "\(freed.cards)"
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
