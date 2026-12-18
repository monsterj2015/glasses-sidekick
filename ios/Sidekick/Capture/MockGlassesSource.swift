import AVFoundation
import Foundation
import UIKit
import MWDATCore
import MWDATMockDevice

/// Simulated glasses from Meta's MockDeviceKit. The photo travels the same DAT path that
/// real glasses will use, so this exercises session, stream and capture without hardware.
/// https://wearables.developer.meta.com/docs/develop/dat/mock-device-kit
@MainActor
final class MockGlassesSource: ObservableObject, CaptureSource {
  let kind = SourceKind.mockGlasses
  let camera: GlassesCamera
  /// In UI tests the test process pairs and configures the mock device itself.
  private let drivenByTest: Bool
  private var device: MockGlasses?
  /// The mock device the lossy-link settings were last applied to.
  private var linkAppliedTo: String?
  /// A photo picked in Settings to be "what the glasses see". Nil means the bundled receipt.
  @Published private(set) var customPhoto: URL?
  /// When on, the mock "sees" through the phone's back camera instead of a still picture.
  @Published var liveCamera = UserDefaults.standard.bool(forKey: "mockLiveCamera") {
    didSet {
      UserDefaults.standard.set(liveCamera, forKey: "mockLiveCamera")
      Task { await configure() }
    }
  }

  init(camera: GlassesCamera, drivenByTest: Bool) {
    self.camera = camera
    self.drivenByTest = drivenByTest
  }

  func setCustomPhoto(_ data: Data?) {
    guard let data else {
      customPhoto = nil
      Task { await configure() }
      return
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mock_photo.jpg")
    do {
      try data.write(to: url, options: .atomic)
      customPhoto = url
      Task { await configure() }
    } catch {
      Log.error("mock", "custom_photo_failed", error.localizedDescription)
    }
  }

  func capturePhoto() async throws -> Data {
    if !drivenByTest { try await prepare() }
    applyLinkConditions()
    return try await camera.capturePhoto()
  }

  /// Starts the camera stream ahead of the photo, while the command is still being spoken,
  /// so the photo itself takes no time once the button is let go.
  func warmUp() async {
    // Camera.photo and a stream share the camera, so with the hqPhoto flag on no stream is
    // opened ahead: the photo tries Camera.photo first.
    if camera.highQualityPhoto { return }
    do {
      if !drivenByTest { try await prepare() }
      applyLinkConditions()
      try await camera.openStream()
    } catch {
      // The photo is taken the slow way instead, and reports its own error if that fails too.
    }
  }

  /// Sets the mock glasses up ahead of the first photo, so silent controls can be tried first.
  func prepareIfNeeded() async throws {
    if !drivenByTest { try await prepare() }
  }

  /// Makes the mock glasses do a gesture, so the mapping can be tried without real glasses.
  /// Returns false for inputs the mock can't make. Hand signs need a real hand in view.
  /// https://wearables.developer.meta.com/docs/develop/dat/testing-mdk-ios
  func simulate(_ input: String, nodAxis: GyroAxis, shakeAxis: GyroAxis) -> Bool {
    // When a UI test paired the glasses, the app did not, so look the pair up.
    let found = device ?? MockDeviceKit.shared.pairedDevices.compactMap { $0 as? MockGlasses }.first
    guard let device = found else { return false }
    let buttons = device.services.input
    switch input {
    case "capture_short": buttons.capture(pressType: .shortPress)
    case "capture_double":
      // Sent the way real glasses send it in DAT 1.1: a short press, then the double press.
      buttons.capture(pressType: .shortPress)
      buttons.capture(pressType: .doublePress)
    case "capture_hold": buttons.capture(pressType: .hold)
    // Not an input Sidekick can be given: a single tap makes the glasses pause their session.
    case "touch_tap": device.services.captouch.tap()
    case "touch_double": buttons.select()
    case "swipe_up": buttons.navUp()
    case "swipe_down": buttons.navDown()
    case "swipe_left": buttons.navLeft()
    case "swipe_right": buttons.navRight()
    case "donned":
      device.doff()
      device.don()
    // "Hey Meta, start Sidekick", as Meta AI would send it. Logged with whether an app was
    // listening, so a check that saw nothing can tell why.
    // https://wearables.developer.meta.com/docs/develop/dat/voice-invocations
    case "hey_meta":
      let kit = device.services.voiceInvocation
      let listening = kit.hasConnectedApps
      // The request's ID, or nil when no app was listening.
      let sent = kit.simulateLaunchAppAction()
      Log.info("mock", "hey_meta", sent.map { "sent \($0)" } ?? "no app listening", ["connected": "\(listening)"])
    // Warnings, for the phone test: Settings > Developer > Mock glasses.
    case "battery_low": device.setBatteryLevel(10)
    case "battery_ok": device.setBatteryLevel(80)
    case "too_hot": device.setThermalLevel(.critical)
    case "cool": device.setThermalLevel(.none)
    case "nod", "shake":
      let readings = HeadGestureDetector.sample(
        input == "nod" ? .nod : .shake, nodAxis: nodAxis, shakeAxis: shakeAxis,
        startNs: Int64(DispatchTime.now().uptimeNanoseconds))
      device.services.motion.setMotionFeed(
        readings.map {
          MotionSample(
            timestampNs: $0.timestampNs, gyroscope: Vector3(x: $0.x, y: $0.y, z: $0.z), source: .glasses)
        })
    default:
      return false
    }
    Log.info("mock", "input", input)
    return true
  }

  /// UI tests can ask for a lossy video link with SIDEKICK_MOCK_LINK, such as
  /// "drop=0.3,jitter=200". MockDeviceTestClient (1.2.0) has no call for it, so the app applies it
  /// to the paired mock itself, once per device.
  /// https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.2/mwdatmockdevice_mockcamerakit
  private func applyLinkConditions() {
    guard let link = MockLink.parse(ProcessInfo.processInfo.environment["SIDEKICK_MOCK_LINK"]) else { return }
    let paired = device ?? MockDeviceKit.shared.pairedDevices.compactMap { $0 as? MockGlasses }.first
    guard let found = paired else { return }
    let id = String(describing: found.deviceIdentifier)
    guard id != linkAppliedTo else { return }
    do {
      try found.services.camera.setFrameDropProbability(link.dropProbability)
      try found.services.camera.setFrameJitter(maxDelayMs: link.jitterMs)
      linkAppliedTo = id
      Log.info("mock", "lossy_link", "", ["drop": "\(link.dropProbability)", "jitter_ms": "\(link.jitterMs)"])
    } catch {
      Log.error("mock", "lossy_link_failed", error.localizedDescription)
    }
  }

  /// Pairs one simulated Ray-Ban Meta, powers it on and puts it "on", once.
  private func prepare() async throws {
    let kit = MockDeviceKit.shared
    if !kit.isEnabled {
      kit.enable()
      Log.info("mock", "enabled")
    }
    if device == nil {
      device = kit.pairedDevices.compactMap { $0 as? MockGlasses }.first
    }
    if device == nil {
      do {
        let paired = try kit.pairGlasses(model: .rayBanMeta)
        paired.powerOn()
        paired.unfold()
        paired.don()
        device = paired
        Log.info("mock", "paired", "Ray-Ban Meta, powered on and worn")
      } catch {
        throw CaptureError.failed("Couldn't pair the mock glasses. \(error.localizedDescription)")
      }
      await configure()
    }
  }

  /// Tells the mock what it sees. A still picture (the sample receipt or a chosen photo) is
  /// played as a video clip, because a captured photo is only the still when the feed is a file:
  /// with the phone camera as the feed, MockDeviceKit hands back a live camera frame instead.
  private func configure() async {
    guard let device else { return }
    let camera = device.services.camera
    if liveCamera {
      if AVCaptureDevice.default(for: .video) != nil, await AVCaptureDevice.requestAccess(for: .video) {
        camera.setCameraFeed(cameraFacing: .back)
        Log.info("mock", "feed", "phone back camera, live")
        return
      }
      Log.error("mock", "feed", "No camera access, so the still picture is used instead.")
    }
    guard let still = customPhoto ?? TestImageSource.bundledReceipt else {
      Log.error("mock", "feed", "no picture to show")
      return
    }
    let clip = FileManager.default.temporaryDirectory.appendingPathComponent("mock_feed.mp4")
    do {
      guard let image = UIImage(contentsOfFile: still.path) else {
        throw CaptureError.failed("The picture can't be read.")
      }
      try await MockClip.make(from: image, at: clip)
      camera.setCameraFeed(fileURL: clip)
      Log.info("mock", "feed", "clip of \(still.lastPathComponent)")
    } catch {
      // Without a file feed the photo would be a camera frame, so say so instead of hiding it.
      Log.error("mock", "feed_failed", error.localizedDescription)
      if let bundled = Bundle.main.url(forResource: "plant", withExtension: "mp4") {
        camera.setCameraFeed(fileURL: bundled)
        Log.info("mock", "feed", "bundled clip")
      }
    }
    camera.setCapturedImage(fileURL: still)
    // The same picture for Camera.photo (hqPhoto flag).
    device.services.cameraCapture.setCapturedPhoto(fileURL: still)
    Log.info("mock", "captured_image", still.lastPathComponent)
  }
}

/// Lossy-link settings for the mock camera, parsed from "drop=0.3,jitter=200".
struct MockLink: Equatable {
  var dropProbability: Double
  var jitterMs: Int

  /// Nil when the text is missing or names nothing valid. Drop is 0...1, jitter is 0 or more.
  static func parse(_ text: String?) -> MockLink? {
    guard let text, !text.isEmpty else { return nil }
    var link = MockLink(dropProbability: 0, jitterMs: 0)
    var any = false
    for part in text.split(separator: ",") {
      let pair = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
      guard pair.count == 2 else { continue }
      switch pair[0] {
      case "drop":
        if let value = Double(pair[1]), (0...1).contains(value) {
          link.dropProbability = value
          any = true
        }
      case "jitter":
        if let value = Int(pair[1]), value >= 0 {
          link.jitterMs = value
          any = true
        }
      default:
        continue
      }
    }
    return any ? link : nil
  }
}
