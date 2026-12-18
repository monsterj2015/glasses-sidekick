import AVFoundation
import CoreImage
import SwiftUI
import UIKit

/// Live frames from the phone's own camera, for reading hand signs when the phone is the camera
/// and for the "Try it" screen in Settings. Frames stay in memory; nothing is recorded.
final class PhoneFrameFeed: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
  let session = AVCaptureSession()
  private let queue = DispatchQueue(label: "sidekick.phonefeed")
  private let context = CIContext()
  private let lock = NSLock()
  private var latest: CGImage?
  private var watcher: HandSignWatcher?
  private var configuredFront: Bool?

  /// Starts the camera and hands its frames to `watcher`.
  func start(front: Bool = false, watcher: HandSignWatcher) async throws {
    guard await AVCaptureDevice.requestAccess(for: .video) else {
      throw CaptureError.unavailable("Camera access is off. Turn it on in Settings > Sidekick.")
    }
    let position: AVCaptureDevice.Position = front ? .front : .back
    guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) else {
      throw CaptureError.unavailable("This device has no camera.")
    }
    lock.lock()
    self.watcher = watcher
    latest = nil
    lock.unlock()
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
      queue.async { [self] in
        do {
          if configuredFront != front {
            session.beginConfiguration()
            session.inputs.forEach { session.removeInput($0) }
            session.outputs.forEach { session.removeOutput($0) }
            session.sessionPreset = .vga640x480
            let input = try AVCaptureDeviceInput(device: device)
            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: queue)
            guard session.canAddInput(input), session.canAddOutput(output) else {
              session.commitConfiguration()
              throw CaptureError.failed("The camera could not be set up.")
            }
            session.addInput(input)
            session.addOutput(output)
            // Upright frames, as the wearer holds the phone.
            if let connection = output.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
              connection.videoRotationAngle = 90
            }
            session.commitConfiguration()
            configuredFront = front
          }
          if !session.isRunning { session.startRunning() }
          done.resume()
        } catch {
          done.resume(throwing: error)
        }
      }
    }
  }

  func stop() {
    lock.lock()
    watcher = nil
    // The last frame is let go of too: it was held until the next start (Round B, memory).
    latest = nil
    lock.unlock()
    queue.async { [self] in
      if session.isRunning { session.stopRunning() }
    }
  }

  /// The most recent frame as a JPEG, used as the photo for a gesture's command.
  func latestJPEG() -> Data? {
    lock.lock()
    let image = latest
    lock.unlock()
    return image.flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.9) }
  }

  func captureOutput(
    _ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection
  ) {
    guard let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
    lock.lock()
    let watcher = self.watcher
    lock.unlock()
    watcher?.consider {
      let picture = CIImage(cvPixelBuffer: buffer)
      let made = context.createCGImage(picture, from: picture.extent)
      lock.lock()
      latest = made
      lock.unlock()
      return made
    }
  }
}

/// Shows what a `PhoneFrameFeed` sees.
struct CameraPreview: UIViewRepresentable {
  let session: AVCaptureSession

  final class PreviewView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
    var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
  }

  func makeUIView(context: Context) -> PreviewView {
    let view = PreviewView()
    view.previewLayer.session = session
    view.previewLayer.videoGravity = .resizeAspectFill
    return view
  }

  func updateUIView(_ view: PreviewView, context: Context) {}
}
