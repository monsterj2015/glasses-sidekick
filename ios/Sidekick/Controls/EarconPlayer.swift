import AVFoundation

/// The order earcons are played in. Pure, so it is unit tested.
///
/// Before this existed there was one player, and a new sound replaced the one playing. An open
/// palm makes two sounds at the same instant (the sign's own, then "camera off"), so one of
/// them was always lost. Now each sound is played to its end, one after another.
struct EarconQueue: Equatable {
  /// At most this many sounds wait. A burst beyond that drops its oldest waiting sound.
  static let limit = 3
  private(set) var playing: String?
  private(set) var waiting: [String] = []

  var isQuiet: Bool { playing == nil }

  /// Adds a sound. Returns it if it should start now, or nil if it waits its turn.
  mutating func add(_ name: String) -> String? {
    guard playing != nil else {
      playing = name
      return name
    }
    waiting.append(name)
    if waiting.count > Self.limit { waiting.removeFirst() }
    return nil
  }

  /// The sound that was playing has ended. Returns the next one to start, or nil when quiet.
  mutating func finished() -> String? {
    playing = waiting.isEmpty ? nil : waiting.removeFirst()
    return playing
  }
}

/// Plays earcons one after another and can say when the last one has ended, so that something
/// which might cut a sound short (stopping the camera) can wait for it.
@MainActor
final class EarconPlayer: NSObject, AVAudioPlayerDelegate {
  private var queue = EarconQueue()
  private var player: AVAudioPlayer?
  private var turn = 0
  private var volume: Float = 1
  private var whenQuiet: [() -> Void] = []

  func play(_ name: String, volume: Float) {
    self.volume = volume
    if let now = queue.add(name) { start(now) }
  }

  /// Runs `done` once every sound asked for so far has been played: at once if none is.
  func afterSounds(_ done: @escaping () -> Void) {
    if queue.isQuiet { done() } else { whenQuiet.append(done) }
  }

  private func start(_ name: String) {
    turn += 1
    let mine = turn
    let tones = Earcon.pattern(for: name)
    let made = try? AVAudioPlayer(data: Earcon.wav(tones))
    made?.volume = volume
    made?.delegate = self
    player = made
    let started = made?.play() ?? false
    // The camera's two sounds are logged, so the log shows whether they were played.
    if name.hasPrefix("camera_") {
      if started { Log.info("earcon", "played", name) } else { Log.error("earcon", "not_played", name) }
    }
    // The player normally reports its own end. This is the fallback, so a sound that never
    // reports can not hold up the sounds, or the camera, waiting behind it.
    let wait = started ? Earcon.seconds(tones) + 0.3 : 0
    Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
      self?.ended(mine)
    }
  }

  private func ended(_ which: Int) {
    guard which == turn else { return }
    turn += 1
    if let next = queue.finished() {
      start(next)
      return
    }
    player = nil
    let waiting = whenQuiet
    whenQuiet = []
    for done in waiting { done() }
  }

  nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
    let id = ObjectIdentifier(player)
    Task { @MainActor in
      guard let current = self.player, ObjectIdentifier(current) == id else { return }
      self.ended(self.turn)
    }
  }
}
