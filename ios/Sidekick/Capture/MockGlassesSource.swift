import AVFoundation
import Foundation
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

  init(camera: GlassesCamera, drivenByTest: Bool) {
    self.camera = camera
    self.drivenByTest = drivenByTest
  }

  func setCustomPhoto(_ data: Data?) {
    guard let data else {
      customPhoto = nil
      applyPhoto()
      return
    }
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("mock_photo.jpg")
    do {
      try data.write(to: url, options: .atomic)
      customPhoto = url
      applyPhoto()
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
      await applyFeed()
      applyPhoto()
    }
  }

  /// The stream needs a video feed: the phone's back camera, or a bundled clip without one.
  private func applyFeed() async {
    guard let device else { return }
    if AVCaptureDevice.default(for: .video) != nil, await AVCaptureDevice.requestAccess(for: .video) {
      device.services.camera.setCameraFeed(cameraFacing: .back)
      Log.info("mock", "feed", "phone back camera")
    } else if let clip = Bundle.main.url(forResource: "plant", withExtension: "mp4") {
      device.services.camera.setCameraFeed(fileURL: clip)
      Log.info("mock", "feed", "bundled clip")
    } else {
      Log.error("mock", "feed", "no camera and no bundled clip")
    }
  }

  private func applyPhoto() {
    guard let device, let url = customPhoto ?? TestImageSource.bundledReceipt else { return }
    device.services.camera.setCapturedImage(fileURL: url)
    Log.info("mock", "captured_image", url.lastPathComponent)
  }
}
