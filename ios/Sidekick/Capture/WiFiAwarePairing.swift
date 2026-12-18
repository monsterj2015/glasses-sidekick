import Foundation
import MWDATCore

/// Wi-Fi Aware pairing (experimental in DAT 1.2.0, iOS 26.5 and later). With it, camera streams
/// use Wi-Fi Aware, so the phone stays on its own Wi-Fi instead of joining the glasses' hotspot.
/// The first stream with a pair of glasses asks the wearer to compare a pairing code; until they
/// confirm or cancel (or 60 seconds pass, which cancels) the SDK waits. Cancelling falls back to
/// the glasses' hotspot (SoftAP).
///
/// Only the Sidekick-entitled.ipa declares Wi-Fi Aware (Info.plist WiFiAwareServices and the
/// com.apple.developer.wifi-aware entitlement, added in CI). Without them this never sees a
/// pairing request. Behind the wifiAware feature flag.
/// https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.2/mwdatcore_wifiawarepairinghandle
@MainActor
final class WiFiAwarePairing: ObservableObject {
  /// The code to show while a pairing waits for the wearer. Nil when nothing is waiting.
  @Published private(set) var pairingCode: String?
  /// How the last pairing ended, in plain words, such as "Paired over Wi-Fi Aware."
  @Published private(set) var resultText: String?
  /// True while a pairing waits for Confirm or Cancel; drives the sheet.
  var isAwaitingConfirmation: Bool { pairingCode != nil }

  private let wearables: WearablesInterface
  private var handle: WiFiAwarePairingHandle?
  private var task: Task<Void, Never>?

  init(wearables: WearablesInterface) {
    self.wearables = wearables
  }

  /// The build declares Wi-Fi Aware (only Sidekick-entitled.ipa does).
  static var declaredInBuild: Bool {
    Bundle.main.object(forInfoDictionaryKey: "WiFiAwareServices") != nil
  }

  /// Requests are declined at once (flag off in a build that declares Wi-Fi Aware), so a stream
  /// does not wait 60 seconds for an answer nobody will give before using the hotspot.
  private var declining = false

  /// Follows the wifiAware flag. On: pairing requests are shown. Off: in the entitled build they
  /// are declined straight away; in the ordinary build nothing listens.
  func setEnabled(_ on: Bool) {
    declining = !on
    if !on {
      // A request already waiting is declined too.
      handle?.cancel()
      handle = nil
      pairingCode = nil
    }
    let listen = on || Self.declaredInBuild
    if listen, task == nil {
      let updates = wearables.wiFiAwarePairingUpdates
      task = Task { [weak self] in
        for await update in updates {
          self?.received(update)
        }
      }
      Log.info("dat", "wifi_aware", on ? "listening" : "declining requests (flag off)")
    } else if !listen {
      task?.cancel()
      task = nil
    }
  }

  /// The wearer saw the same code on both sides and accepted. Launches the system pairing flow.
  func confirm() {
    guard let handle else { return }
    Log.info("dat", "wifi_aware", "confirmed")
    handle.confirm()
    self.handle = nil
    pairingCode = nil
  }

  /// The wearer declined. The stream falls back to the glasses' hotspot.
  func cancel() {
    guard let handle else { return }
    Log.info("dat", "wifi_aware", "cancelled by the wearer")
    handle.cancel()
    self.handle = nil
    pairingCode = nil
  }

  private func received(_ update: WiFiAwarePairingState) {
    switch update {
    case .awaitingConfirmation(let waiting):
      if declining {
        Log.info("dat", "wifi_aware", "declined: the wifiAware flag is off")
        waiting.cancel()
        return
      }
      handle = waiting
      pairingCode = waiting.pairingCode
      resultText = nil
      Log.info("dat", "wifi_aware", "awaiting confirmation")
    case .finished(let result):
      handle = nil
      pairingCode = nil
      resultText = Self.words(for: result)
      Log.info("dat", "wifi_aware", "finished", ["result": resultText ?? ""])
    @unknown default:
      break
    }
  }

  nonisolated static func words(for result: WiFiAwarePairingResult) -> String {
    switch result {
    case .succeeded: return "Paired over Wi-Fi Aware."
    case .failed: return "Wi-Fi Aware pairing failed; the glasses' own Wi-Fi is used instead."
    case .cancelled: return "Wi-Fi Aware pairing was cancelled; the glasses' own Wi-Fi is used instead."
    @unknown default: return "Wi-Fi Aware pairing ended."
    }
  }
}
