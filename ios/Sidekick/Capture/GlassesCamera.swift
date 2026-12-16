import Foundation
import MWDATCamera
import MWDATCore
import UIKit

/// Takes one photo through the DAT SDK: device session, then camera stream, then capture.
/// The same code drives mock glasses now and real glasses in Phase 3, because MockDeviceKit
/// swaps the SDK's device layer underneath it.
///
/// The call order follows Meta's CameraAccess sample (CameraViewModel.swift).
/// Lifecycle: https://wearables.developer.meta.com/docs/develop/dat/lifecycle-events
/// Streaming and capturePhoto: https://wearables.developer.meta.com/docs/develop/dat/streaming
@MainActor
final class GlassesCamera: ObservableObject {
  @Published private(set) var hasActiveDevice = false
  @Published private(set) var sessionText = "idle"
  @Published private(set) var streamText = "stopped"
  @Published private(set) var registrationText = "unknown"
  @Published private(set) var lastError: String?

  private let wearables: WearablesInterface
  private let deviceSelector: AutoDeviceSelector
  private var session: DeviceSession?
  private var camera: MWDATCamera.Camera?
  private var sessionState: DeviceSessionState = .idle
  private var streamState: StreamState = .stopped
  private var photo: Data?
  private var failure: String?
  private var frames = 0
  private let sessionTokens = ListenerTokenBag()
  private let streamTokens = ListenerTokenBag()
  private var monitors: [Task<Void, Never>] = []

  // Silent controls hang off the same session (see GlassesControls).
  /// The session reached the started state, at first start or after a pause.
  var onSessionStarted: ((DeviceSession) -> Void)?
  /// The glasses paused the session. A single tap on the touchpad does this on the glasses
  /// themselves; the app is never sent the tap, only this state change.
  /// https://wearables.developer.meta.com/docs/develop/dat/inputs (Interactions reserved by the device)
  var onSessionPaused: (() -> Void)?
  var onSessionEnded: (() -> Void)?
  /// True while the session is paused from the glasses. The app never pauses a session
  /// itself, so a pause is the wearer's doing (a tap on the touchpad) or the glasses' own.
  /// Either way the app does not undo it: only `resumeSession()`, called from a button the
  /// wearer presses, or another tap on the glasses brings the session back.
  @Published private(set) var pausedOnGlasses = false
  /// Offered every video frame while a stream runs for a photo. Nothing starts a stream for it.
  var handSigns: HandSignWatcher?
  /// "Camera on" is running: a photo leaves the stream open for the hand signs after it.
  var keepStreamOpen = false
  var isStreaming: Bool { streamState == .streaming }
  /// The glasses were put on (they went from "not worn" to "worn").
  /// https://wearables.developer.meta.com/docs/develop/dat/device-state
  var onDonned: (() -> Void)?
  @Published private(set) var wornText = "unknown"
  private var donState: DonState = .unknown
  private let deviceTokens = ListenerTokenBag()

  init(wearables: WearablesInterface) {
    self.wearables = wearables
    self.deviceSelector = AutoDeviceSelector(wearables: wearables)
    registrationText = String(describing: wearables.registrationState)
    monitors.append(
      Task { [weak self] in
        guard let selector = self?.deviceSelector else { return }
        for await device in selector.activeDeviceStream() {
          self?.hasActiveDevice = device != nil
          Log.info("dat", "active_device", device == nil ? "none" : "present")
          self?.watchWear(device)
        }
      })
    monitors.append(
      Task { [weak self] in
        guard let wearables = self?.wearables else { return }
        for await state in wearables.registrationStateStream() {
          self?.registrationText = String(describing: state)
          Log.info("dat", "registration_state", String(describing: state))
        }
      })
  }

  /// Starts whatever is not running yet, takes one photo, then stops the stream.
  /// The device session stays up so the next photo is quicker.
  func capturePhoto() async throws -> Data {
    lastError = nil
    do {
      try await ensureSession()
      try await ensureStream()
      let data = try await takePhoto()
      if !keepStreamOpen { stopStream() }
      return data
    } catch {
      lastError = error.localizedDescription
      Log.error("dat", "capture_failed", error.localizedDescription, ["frames": "\(frames)"])
      stopStream()
      throw error
    }
  }

  func endSession() {
    session?.stop()
  }

  /// Listens for the glasses being put on or taken off. This needs no session and no camera.
  private func watchWear(_ identifier: DeviceIdentifier?) {
    deviceTokens.clear()
    guard let identifier, let device = wearables.deviceForIdentifier(identifier) else { return }
    // The listener is called straight away with the current state, then on every change.
    device.addDeviceStateListener { [weak self] state in
      Task { @MainActor in self?.wearChanged(state.donState) }
    }.store(in: deviceTokens)
  }

  private func wearChanged(_ state: DonState) {
    let before = donState
    guard state != before else { return }
    donState = state
    wornText = String(describing: state)
    Log.info("dat", "don_state", wornText)
    // Only a real change from "not worn" counts, not the first report after connecting.
    if before == .doffed, state == .donned { onDonned?() }
  }

  // MARK: - A stream started ahead of a photo

  /// Starts the camera stream and leaves it running, so the photo that follows is ready sooner.
  /// The glasses' capture LED is on for as long as the stream runs, as for any capture.
  func openStream() async throws {
    lastError = nil
    do {
      try await ensureSession()
      try await ensureStream()
    } catch {
      lastError = error.localizedDescription
      Log.error("dat", "open_stream_failed", error.localizedDescription)
      stopStream()
      throw error
    }
  }

  /// A photo from the stream that `openStream` started.
  func photoFromOpenStream() async throws -> Data {
    try await takePhoto()
  }

  func closeStream() {
    // While "camera on" runs, the stream belongs to it and is closed only when it ends.
    if keepStreamOpen { return }
    stopStream()
  }

  /// The session, but only while it is started and can take capabilities.
  var startedSession: DeviceSession? { sessionState == .started ? session : nil }

  /// Brings the device session up without touching the camera, so the capture button and
  /// touchpad can be listened to between photos.
  func startSession() async throws {
    try await ensureSession()
  }

  /// Un-pauses a session that was paused from the glasses. Only ever called from a button the
  /// wearer presses. `resume()` sends the request; the state changes when the glasses confirm.
  /// https://wearables.developer.meta.com/docs/develop/dat/lifecycle-events (Pause and resume)
  func resumeSession() {
    if let session, sessionState == .paused {
      Log.info("dat", "resume_requested", "by the wearer, in the app")
      session.resume()
    } else if streamState == .paused {
      // Only the camera stream was paused. The app has no call that un-pauses a stream, so
      // the paused stream is ended; the next photo starts a fresh one.
      Log.info("dat", "paused_stream_ended", "by the wearer, in the app")
      stopStream()
    }
  }

  // MARK: - Steps

  private func ensureSession() async throws {
    if session != nil, sessionState == .started { return }
    if session != nil, pausedOnGlasses {
      // Paused from the glasses. The wearer paused it, so the app must not quietly switch the
      // camera back on. https://wearables.developer.meta.com/docs/develop/dat/lifecycle-events
      throw CaptureError.unavailable(
        "The glasses are paused. Tap the touchpad once, or press Resume on the Status tab.")
    }
    try await wait(10, for: "the glasses to become active") { self.hasActiveDevice }
    if session == nil {
      failure = nil
      do {
        let created = try wearables.createSession(deviceSelector: deviceSelector)
        session = created
        // Listen before start() so no early state change is missed.
        created.statePublisher.listen { [weak self] state in
          Task { @MainActor in self?.sessionChanged(state) }
        }.store(in: sessionTokens)
        created.errorPublisher.listen { [weak self] error in
          Task { @MainActor in self?.fail("session", error.localizedDescription) }
        }.store(in: sessionTokens)
        setSession(.starting)
        try created.start()
      } catch {
        dropSession()
        throw CaptureError.failed("Couldn't start a glasses session. \(error.localizedDescription)")
      }
    }
    try await wait(20, for: "the glasses session to start") { self.sessionState == .started }
  }

  private func ensureStream() async throws {
    // "Camera on" already has a stream running: the photo is taken from it.
    if camera != nil, streamState == .streaming { return }
    // A previous stream may still be shutting down.
    try await wait(10, for: "the previous stream to stop") { self.camera == nil }
    guard let session, sessionState == .started else {
      throw CaptureError.failed("The glasses session stopped.")
    }
    // Permissions: https://wearables.developer.meta.com/docs/develop/dat/permissions-requests
    do {
      if try await wearables.checkPermissionStatus(.camera) != .granted {
        // With real glasses this opens the Meta AI app; the mock grants it directly.
        guard try await wearables.requestPermission(.camera) == .granted else {
          throw CaptureError.unavailable("Camera permission for the glasses was denied.")
        }
      }
    } catch let error as CaptureError {
      throw error
    } catch {
      throw CaptureError.failed("Couldn't check camera permission. \(error.localizedDescription)")
    }

    failure = nil
    frames = 0
    photo = nil
    let config = StreamConfiguration(
      videoCodec: VideoCodec.hvc1, resolution: StreamingResolution.low, frameRate: 24)
    do {
      guard let created = try session.addCamera(config: config) else {
        throw CaptureError.failed("The glasses camera could not be created.")
      }
      camera = created
      let stream = created.stream
      stream.statePublisher.listen { [weak self] state in
        Task { @MainActor in self?.streamChanged(state) }
      }.store(in: streamTokens)
      stream.errorPublisher.listen { [weak self] error in
        Task { @MainActor in self?.fail("stream", error.localizedDescription) }
      }.store(in: streamTokens)
      stream.photoDataPublisher.listen { [weak self] data in
        Task { @MainActor in self?.photoArrived(data.data) }
      }.store(in: streamTokens)
      let watcher = handSigns
      stream.videoFramePublisher.listen { [weak self] frame in
        watcher?.consider { frame.makeUIImage()?.cgImage }
        Task { @MainActor in self?.frameArrived() }
      }.store(in: streamTokens)
      setStream(.starting)
      stream.start()
    } catch let error as CaptureError {
      throw error
    } catch {
      camera = nil
      throw CaptureError.failed("Couldn't start the camera stream. \(error.localizedDescription)")
    }
    try await wait(25, for: "the camera stream to start") { self.streamState == .streaming }
  }

  private func takePhoto() async throws -> Data {
    guard let camera else { throw CaptureError.failed("The camera stream stopped.") }
    photo = nil
    Log.info("dat", "capture_photo", "requested", ["frames": "\(frames)"])
    guard camera.stream.capturePhoto(format: .jpeg) else {
      throw CaptureError.failed("The glasses refused the photo. Another capture may be in progress.")
    }
    try await wait(20, for: "the photo from the glasses") { self.photo != nil }
    guard let photo else { throw CaptureError.failed("No photo arrived.") }
    return photo
  }

  private func stopStream() {
    guard let camera, streamState != .stopped, streamState != .stopping else { return }
    setStream(.stopping)
    // Stopping the camera also stops its stream and detaches it from the session.
    camera.stop()
  }

  // MARK: - SDK callbacks

  private func sessionChanged(_ state: DeviceSessionState) {
    let before = sessionState
    setSession(state)
    switch state {
    case .started:
      pausedOnGlasses = before != .paused && streamState == .paused
      if before != .started, let session { onSessionStarted?(session) }
    case .paused:
      let already = pausedOnGlasses
      pausedOnGlasses = true
      if before == .started, !already { onSessionPaused?() }
    case .stopped:
      onSessionEnded?()
      dropSession()
    default:
      break
    }
  }

  private func streamChanged(_ state: StreamState) {
    setStream(state)
    if state == .streaming { handSigns?.streamBegan() }
    // A tap on the touchpad while the camera is on pauses the stream ("paused by the device",
    // https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.1/mwdatcamera_streamstate).
    // That is the wearer's pause as much as a paused session is, and is kept the same way.
    if state == .paused {
      let already = pausedOnGlasses
      pausedOnGlasses = true
      if !already { onSessionPaused?() }
    } else if state == .streaming || state == .stopped {
      pausedOnGlasses = sessionState == .paused
    }
    if state == .stopped {
      streamTokens.clear()
      camera?.stop()
      camera = nil
    }
  }

  private func photoArrived(_ data: Data) {
    Log.info("dat", "photo_data", "\(data.count) bytes")
    photo = data
  }

  private func frameArrived() {
    frames += 1
    if frames == 1 { Log.info("dat", "first_video_frame") }
  }

  private func fail(_ where_: String, _ message: String) {
    failure = message
    lastError = message
    Log.error("dat", "\(where_)_error", message)
  }

  private func setSession(_ state: DeviceSessionState) {
    sessionState = state
    sessionText = String(describing: state)
    Log.info("dat", "session_state", sessionText)
  }

  private func setStream(_ state: StreamState) {
    streamState = state
    streamText = String(describing: state)
    Log.info("dat", "stream_state", streamText)
  }

  private func dropSession() {
    sessionTokens.clear()
    streamTokens.clear()
    session = nil
    camera = nil
    pausedOnGlasses = false
    sessionState = .idle
    streamState = .stopped
    sessionText = "idle"
    streamText = "stopped"
  }

  /// Polls a condition on the main actor. Ends early if the SDK reports an error.
  private func wait(_ seconds: Double, for what: String, until done: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(seconds)
    while !done() {
      if let failure { throw CaptureError.failed(failure) }
      if Date() > deadline { throw CaptureError.timedOut(what) }
      try await Task.sleep(nanoseconds: 100_000_000)
    }
  }
}
