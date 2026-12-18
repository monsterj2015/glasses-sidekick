import SwiftUI
import UIKit

enum SourceKind: String, CaseIterable, Identifiable {
  case mockGlasses, phoneCamera, glasses, testImage

  var id: String { rawValue }

  var title: String {
    switch self {
    case .mockGlasses: return "Mock glasses"
    case .phoneCamera: return "Phone camera"
    case .glasses: return "Glasses"
    case .testImage: return "Test image"
    }
  }
}

enum CaptureError: LocalizedError {
  case unavailable(String)
  case timedOut(String)
  case failed(String)
  case cancelled

  var errorDescription: String? {
    switch self {
    case .unavailable(let why), .failed(let why): return why
    case .timedOut(let what): return "Timed out waiting for \(what)."
    case .cancelled: return "Cancelled."
    }
  }
}

/// Where a command's photo comes from. Everything above this is the same for every source.
@MainActor
protocol CaptureSource: AnyObject {
  var kind: SourceKind { get }
  /// Returns the photo's bytes (JPEG or PNG), before face blurring.
  func capturePhoto() async throws -> Data
}

/// Real glasses over DAT, through the same GlassesCamera the mock glasses use. Made without a
/// camera, it still refuses, as before Phase 3.
@MainActor
final class GlassesSource: CaptureSource {
  let kind = SourceKind.glasses
  private let camera: GlassesCamera?

  init(camera: GlassesCamera? = nil) {
    self.camera = camera
  }

  func capturePhoto() async throws -> Data {
    guard let camera else {
      throw CaptureError.unavailable("Real glasses arrive in Phase 3. Use mock glasses or the phone camera.")
    }
    return try await camera.capturePhoto()
  }
}

/// A picture bundled with the app. For the simulator, which has no camera.
@MainActor
final class TestImageSource: CaptureSource {
  let kind = SourceKind.testImage

  static var bundledReceipt: URL? {
    Bundle.main.url(forResource: "mock_receipt", withExtension: "png")
  }

  func capturePhoto() async throws -> Data {
    guard let url = Self.bundledReceipt, let data = try? Data(contentsOf: url) else {
      throw CaptureError.unavailable("The test image is missing from the app.")
    }
    return data
  }
}

/// The phone's own camera, as the fallback when no glasses are connected.
@MainActor
final class PhoneCameraSource: ObservableObject, CaptureSource {
  let kind = SourceKind.phoneCamera
  /// The main screen shows the camera while this is true.
  @Published var isPresenting = false
  private var waiting: CheckedContinuation<Data, Error>?

  func capturePhoto() async throws -> Data {
    guard UIImagePickerController.isSourceTypeAvailable(.camera) else {
      throw CaptureError.unavailable("This device has no camera.")
    }
    guard waiting == nil else { throw CaptureError.failed("The camera is already open.") }
    return try await withCheckedThrowingContinuation { cont in
      waiting = cont
      isPresenting = true
    }
  }

  func finish(_ image: UIImage?) {
    isPresenting = false
    let cont = waiting
    waiting = nil
    if let data = image?.jpegData(compressionQuality: 0.95) {
      cont?.resume(returning: data)
    } else {
      cont?.resume(throwing: CaptureError.cancelled)
    }
  }
}

/// Apple's camera screen, wrapped for SwiftUI.
struct CameraPicker: UIViewControllerRepresentable {
  let onFinish: (UIImage?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

  func makeUIViewController(context: Context) -> UIImagePickerController {
    let picker = UIImagePickerController()
    picker.sourceType = .camera
    picker.delegate = context.coordinator
    return picker
  }

  func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

  final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
    let onFinish: (UIImage?) -> Void
    init(onFinish: @escaping (UIImage?) -> Void) { self.onFinish = onFinish }

    func imagePickerController(
      _ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]
    ) {
      onFinish(info[.originalImage] as? UIImage)
    }

    func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onFinish(nil) }
  }
}
