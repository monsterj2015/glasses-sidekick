import Foundation
import MWDATCamera
import MWDATCore

/// The versions DAT 1.2.0 needs on the phone and the glasses. Nothing in DAT reports the Meta AI
/// app's version or the glasses' firmware number: the app only sees the device's compatibility
/// (below) and the session error `datAppOnTheGlassesUpdateRequired`. These are the minimums to
/// check by hand in the Meta AI app.
/// https://wearables.developer.meta.com/docs/develop/dat/version-dependencies (table "1.2.0")
enum DATVersions {
  static let sdk = "1.2.0"
  /// Meta AI app on iOS.
  static let metaAIApp = "V302"
  /// Ray-Ban Meta glasses firmware.
  static let rayBanFirmware = "V130"
  static let page = "https://wearables.developer.meta.com/docs/develop/dat/version-dependencies"
}

/// What DAT says about the active glasses, for the Status tab and the glasses check.
/// Device state: https://wearables.developer.meta.com/docs/develop/dat/device-state
struct GlassesDeviceInfo: Equatable {
  var name = ""
  /// DeviceType's raw value, such as "rayBanMeta".
  var model = ""
  /// "compatible", "glasses update required", "Sidekick update required" or "unknown".
  var compatibility = "unknown"
  /// The glasses' firmware is older than this SDK needs (Compatibility.deviceUpdateRequired).
  /// Fixed with Wearables.openFirmwareUpdate().
  var firmwareUpdateRequired = false
  /// The SDK in this build is too old for the glasses (Compatibility.sdkUpdateRequired).
  var sdkUpdateRequired = false
  /// The DAT app on the glasses must be updated (DeviceSessionError.datAppOnTheGlassesUpdateRequired).
  /// Fixed with Wearables.openDATGlassesAppUpdate().
  var glassesAppUpdateRequired = false
  var battery: Int?
  var charging = false
  var thermal = "unknown"
}

/// Plain words for DAT's errors and states. Nothing here keeps state.
enum DATText {
  static func compatibility(_ value: Compatibility) -> String {
    switch value {
    case .compatible: return "compatible"
    case .deviceUpdateRequired: return "glasses update required"
    case .sdkUpdateRequired: return "Sidekick update required"
    default: return "unknown"
    }
  }

  static func thermal(_ level: ThermalLevel) -> String {
    switch level {
    case .unknown: return "unknown"
    case .none: return "normal"
    case .light: return "light"
    case .moderate: return "moderate"
    case .severe: return "severe"
    case .critical: return "critical"
    case .emergency: return "emergency"
    case .shutdown: return "shutdown"
    }
  }

  /// Thermal level to the warning steps. Severe throttles; critical and above may end sessions.
  /// https://wearables.developer.meta.com/docs/develop/dat/device-state (Respond to thermal level)
  static func heat(_ level: ThermalLevel) -> GlassesEvent.Heat {
    switch level {
    case .unknown, .none, .light, .moderate: return .normal
    case .severe: return .severe
    case .critical, .emergency, .shutdown: return .critical
    }
  }

  /// What a session error means to the wearer.
  /// https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.2/mwdatcore_devicesessionerror
  static func session(_ error: DeviceSessionError) -> String {
    switch error {
    case .deviceNotWorn:
      // New in DAT 1.2.0. The session is over; a new one is made on the next try.
      return "Put your glasses on, then try again."
    case .datAppOnTheGlassesUpdateRequired:
      return "Your glasses need an update. Open the Meta AI app to update them, then try again."
    case .notRegistered:
      return "Sidekick isn't registered with the Meta AI app yet. Register it, then try again."
    case .thermalCritical, .thermalEmergency:
      return "Your glasses are too hot. The camera is off until they cool down."
    case .batteryCritical:
      return "Your glasses battery is too low. Charge them, then try again."
    case .peakPowerShutdown:
      return "Your glasses hit their power limit. Try again in a moment."
    case .insufficientSDKVersion:
      return "This Sidekick build is too old for your glasses. Install a newer build."
    case .dwaUnavailable:
      return "The glasses didn't answer. Check them in the Meta AI app, then try again."
    default:
      return error.localizedDescription
    }
  }

  /// What a stream error means to the wearer.
  /// https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.2/mwdatcamera_streamerror
  static func stream(_ error: StreamError) -> String {
    switch error {
    case .localNetworkPermissionDenied:
      // New in DAT 1.2.0; before, this was reported as deviceNotConnected.
      return "Allow Local Network for Sidekick in Settings > Privacy & Security > Local Network."
    case .thermalHot:
      return "Your glasses are too hot. The camera is off until they cool down."
    case .batteryLow:
      return "Your glasses battery is too low for the camera. Charge them, then try again."
    case .peakPowerLimit:
      return "Your glasses hit their power limit; the camera stopped. Try again in a moment."
    case .hingesClosed:
      return "The glasses are folded. Unfold them, then try again."
    case .permissionDenied:
      return "Camera permission for the glasses was denied. Allow it in the Meta AI app."
    case .deviceNotConnected, .deviceNotFound:
      return "The glasses aren't connected. Check they're on and near the phone."
    case .timeout:
      return "The glasses took too long to answer."
    case .photoCaptureFailed:
      return "The glasses didn't send the photo. Their storage may be full, or another capture is running."
    case .videoStreamingError:
      return "The glasses stopped the camera."
    case .audioStreamingError:
      return "The glasses stopped the sound."
    default:
      return error.localizedDescription
    }
  }

  /// DAT 1.2.0: the stream stops (no longer pauses) with one of these when the glasses end it
  /// for a camera failure, another app taking the camera, inactivity and similar. Those are
  /// worth one restart, and so is a start that timed out (a slow first stream: seen on a freshly
  /// booted simulator, and possible over Bluetooth Classic). Never more than one.
  /// https://wearables.developer.meta.com/docs/develop/dat/streaming (Handle stream stops and errors)
  static func worthARestart(_ error: StreamError) -> Bool {
    error == .videoStreamingError || error == .audioStreamingError || error == .timeout
  }

  /// The glasses-health event behind a stream error, if any.
  static func event(_ error: StreamError) -> GlassesEvent? {
    switch error {
    case .thermalHot: return .cameraStoppedTooHot
    case .batteryLow: return .cameraStoppedBatteryLow
    case .peakPowerLimit: return .cameraStoppedPowerLimit
    default: return nil
    }
  }

  /// The glasses-health event behind a session error, if any.
  static func event(_ error: DeviceSessionError) -> GlassesEvent? {
    switch error {
    case .thermalCritical, .thermalEmergency: return .cameraStoppedTooHot
    case .batteryCritical: return .cameraStoppedBatteryLow
    case .peakPowerShutdown: return .cameraStoppedPowerLimit
    default: return nil
    }
  }
}
