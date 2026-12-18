import Foundation
import MWDATCore

/// "Hey Meta, start Sidekick": Meta AI launches or foregrounds the app and sends it a voice
/// invocation, which must be answered exactly once. Experimental in DAT 1.1, and it needs
/// Voice Invocation switched on for Sidekick in Meta's Developer Center.
/// https://wearables.developer.meta.com/docs/develop/dat/voice-invocations
@MainActor
final class PocketInvocations {
  /// Called when the wearer asked for Sidekick by voice.
  var onLaunch: (() -> Void)?
  /// Called after each invocation was answered with sendSuccess: true if it was delivered.
  var onAnswered: ((Bool) -> Void)?
  /// True once the stream started for a device.
  var running: Bool { stream != nil && !device.isEmpty }
  private(set) var text = "off"
  private var stream: VoiceInvocationsStream?
  private var tokens: [Any] = []
  private var device = ""

  /// Starts the stream for the first device, once there is one. Safe to call repeatedly.
  func startIfPossible() {
    guard let first = Wearables.shared.devices.first else { return }
    let name = String(describing: first)
    if stream != nil, device == name { return }
    do {
      let made = try stream ?? VoiceInvocationsStream(wearables: Wearables.shared)
      if stream == nil {
        tokens = [
          made.invocationsPublisher.listen { [weak self] invocation in
            guard let launch = invocation as? LaunchApp else { return }
            Task { @MainActor in
              self?.onLaunch?()
              let delivered = await launch.responseHandle.sendSuccess(actionOutput: nil)
              Log.info("pocket", "hey_meta", delivered ? "answered" : "answer not delivered")
              self?.onAnswered?(delivered)
            }
          },
          made.errorPublisher.listen { error in
            let why = String(describing: error)
            Task { @MainActor in Log.error("pocket", "hey_meta_error", why) }
          },
        ]
        stream = made
      }
      try made.start(deviceIdentifier: first)
      device = name
      text = "waiting for \u{201C}Hey Meta, start Sidekick\u{201D}"
    } catch {
      let why = error.localizedDescription
      if text != why { Log.error("pocket", "hey_meta_failed", why) }
      text = why
    }
  }

  func stop() {
    stream?.stop()
    stream = nil
    tokens = []
    device = ""
    text = "off"
  }
}
