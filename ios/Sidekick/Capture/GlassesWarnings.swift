import Foundation

/// A warning about the glasses themselves, to be spoken and shown: battery low, too hot, or at
/// their power limit. GlassesCamera publishes the newest one.
struct GlassesWarning: Equatable, Identifiable {
  enum Kind: String, CaseIterable {
    /// Battery at or below 15%.
    case batteryLow
    /// Battery at or below 5%.
    case batteryCritical
    /// The glasses refused or stopped the camera because the battery is too low.
    case cameraBattery
    /// Thermal level "severe": the glasses slow down.
    case hot
    /// Thermal level "critical" or above, or the camera refused or stopped for heat.
    case tooHot
    /// The glasses hit their peak power limit and the camera stopped.
    case powerLimit
  }

  let kind: Kind
  let text: String
  let at: Date

  var id: String { "\(kind.rawValue)-\(at.timeIntervalSince1970)" }
}

/// What the glasses reported, in Sidekick's own words so the rules below can be tested without
/// the DAT SDK. GlassesCamera turns DeviceState, StreamError and DeviceSessionError into these.
/// Device state: https://wearables.developer.meta.com/docs/develop/dat/device-state
enum GlassesEvent: Equatable {
  enum Heat: Equatable {
    /// unknown, none, light or moderate: nothing to say.
    case normal
    /// severe: "performance may be throttled".
    case severe
    /// critical, emergency or shutdown: "sessions may be denied or terminated".
    case critical
  }

  /// The battery level from DeviceState. Nil means not reported yet.
  case battery(percent: Int?, charging: Bool)
  case thermal(Heat)
  /// StreamError.thermalHot, or DeviceSessionError.thermalCritical / thermalEmergency.
  case cameraStoppedTooHot
  /// StreamError.batteryLow, or DeviceSessionError.batteryCritical.
  case cameraStoppedBatteryLow
  /// StreamError.peakPowerLimit, or DeviceSessionError.peakPowerShutdown.
  case cameraStoppedPowerLimit
}

/// Decides which glasses events are worth saying. Each kind of warning is said at most once
/// every ten minutes; battery at 15% and at 5% are separate kinds, so the second one is still
/// said soon after the first.
struct WarningGate {
  static let repeatAfter: TimeInterval = 10 * 60
  static let lowBattery = 15
  static let criticalBattery = 5

  private var lastSaid: [GlassesWarning.Kind: Date] = [:]

  init() {}

  /// The warning to say and show for this event, or nil when there is nothing new to say.
  mutating func consider(_ event: GlassesEvent, at now: Date) -> GlassesWarning? {
    guard let said = Self.words(for: event) else { return nil }
    let kind = said.0
    let text = said.1
    if let last = lastSaid[kind], now.timeIntervalSince(last) < Self.repeatAfter { return nil }
    lastSaid[kind] = now
    return GlassesWarning(kind: kind, text: text, at: now)
  }

  /// The plain words for an event, before the once-every-ten-minutes rule.
  static func words(for event: GlassesEvent) -> (GlassesWarning.Kind, String)? {
    switch event {
    case .battery(let percent, let charging):
      guard let percent, !charging else { return nil }
      if percent <= criticalBattery {
        return (.batteryCritical, "Your glasses battery is down to \(max(percent, 0)) percent. Charge them soon or the camera may cut out.")
      }
      if percent <= lowBattery {
        return (.batteryLow, "Your glasses battery is at \(percent) percent.")
      }
      return nil
    case .thermal(let heat):
      switch heat {
      case .normal: return nil
      case .severe: return (.hot, "Your glasses are getting warm, so they might slow down.")
      case .critical: return (.tooHot, "Your glasses are too hot. The camera's off till they cool down.")
      }
    case .cameraStoppedTooHot:
      return (.tooHot, "Your glasses are too hot. The camera's off till they cool down.")
    case .cameraStoppedBatteryLow:
      return (.cameraBattery, "Your glasses battery is too low for the camera. Charge them and try again.")
    case .cameraStoppedPowerLimit:
      return (.powerLimit, "Your glasses hit their power limit and the camera stopped. Try again in a moment.")
    }
  }
}
