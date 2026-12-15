import AVFoundation
import Foundation
import UIKit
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
    return try await camera.capturePhoto()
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
    Log.info("mock", "captured_image", still.lastPathComponent)
  }
}
