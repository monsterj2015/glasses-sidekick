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

  // MARK: DAT 1.2.0 additions

  /// The newest warning about the glasses' battery, heat or power limit, at most one of each
  /// kind every ten minutes (WarningGate). AppModel speaks it and the screens show it.
  @Published private(set) var warning: GlassesWarning?
  private var warningGate = WarningGate()
  /// What DAT reports about the active glasses: name, model, compatibility, battery, heat.
  @Published private(set) var deviceInfo = GlassesDeviceInfo()
  /// Feature flag hqPhoto: try Camera.photo (experimental "Camera Capture") first, and fall back
  /// to a photo from the stream when it fails or sends nothing within 10 seconds.
  var highQualityPhoto = false
  /// Which path the last photo took: "high-quality" (Camera.photo), "stream" or "none".
  @Published private(set) var lastPhotoPath = "none"
  /// True while a stream that the glasses stopped with an error is being started again.
  @Published private(set) var isRestartingStream = false
  /// Why the glasses' camera stopped, once Sidekick has given up restarting it. Plain words.
  @Published private(set) var streamStopReason: String?
  /// The error a stream last stopped with, when it is one worth a restart (DAT 1.2.0).
  private var stopError: StreamError?
  /// The one restart a photo or a "camera on" run gets has been used.
  private var restartUsed = false
  /// A photo is being taken right now; it handles a stream stop itself.
  private var capturing = false
  // Camera.photo's progress, set from its publishers.
  private var hqStarted = false
  private var hqData: Data?
  private var hqError: String?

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
    failure = nil
    stopError = nil
    streamStopReason = nil
    restartUsed = false
    capturing = true
    defer { capturing = false }
    do {
      try await ensureSession()
      let data = try await photoWithOneRestart()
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

  /// Listens to the glasses' state: worn or not, battery, heat and compatibility. This needs no
  /// session and no camera. https://wearables.developer.meta.com/docs/develop/dat/device-state
  private func watchWear(_ identifier: DeviceIdentifier?) {
    deviceTokens.clear()
    guard let identifier, let device = wearables.deviceForIdentifier(identifier) else {
      deviceInfo = GlassesDeviceInfo()
      return
    }
    var info = GlassesDeviceInfo()
    info.name = device.name
    info.model = device.deviceType().rawValue
    info.compatibility = DATText.compatibility(device.compatibility())
    deviceInfo = info
    Log.info("dat", "device", info.model, ["compatibility": info.compatibility])
    // The listener is called straight away with the current state, then on every change.
    device.addDeviceStateListener { [weak self] state in
      Task { @MainActor in self?.deviceStateChanged(state) }
    }.store(in: deviceTokens)
  }

  private func deviceStateChanged(_ state: DeviceState) {
    wearChanged(state.donState)
    var info = deviceInfo
    info.battery = state.batteryLevel
    info.charging = state.chargingState == .charging
    info.thermal = DATText.thermal(state.thermalLevel)
    info.compatibility = DATText.compatibility(state.compatibility)
    // Compatibility.deviceUpdateRequired: the firmware is older than this SDK needs.
    // https://wearables.developer.meta.com/docs/develop/dat/version-dependencies
    info.firmwareUpdateRequired = state.compatibility == .deviceUpdateRequired
    info.sdkUpdateRequired = state.compatibility == .sdkUpdateRequired
    if info != deviceInfo {
      if info.compatibility != deviceInfo.compatibility || info.thermal != deviceInfo.thermal {
        Log.info("dat", "device_state", "", ["compatibility": info.compatibility, "thermal": info.thermal])
      }
      deviceInfo = info
    }
    warn(.battery(percent: state.batteryLevel, charging: info.charging))
    warn(.thermal(DATText.heat(state.thermalLevel)))
  }

  /// Passes a glasses-health event through the gate and publishes what is worth saying.
  private func warn(_ event: GlassesEvent) {
    guard let said = warningGate.consider(event, at: Date()) else { return }
    warning = said
    Log.info("dat", "glasses_warning", said.kind.rawValue, ["text": said.text])
  }

  /// Opens the Meta AI app's firmware update screen. Returns an error to show, or nil.
  /// https://wearables.developer.meta.com/docs/develop/dat/version-dependencies
  func openFirmwareUpdate() async -> String? {
    do {
      try await wearables.openFirmwareUpdate()
      return nil
    } catch {
      return error.localizedDescription
    }
  }

  /// Opens the Meta AI app's screen that updates the DAT app on the glasses. After it, the next
  /// command starts a new session. Returns an error to show, or nil.
  func openGlassesAppUpdate() async -> String? {
    do {
      try await wearables.openDATGlassesAppUpdate()
      deviceInfo.glassesAppUpdateRequired = false
      return nil
    } catch {
      return error.localizedDescription
    }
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
    failure = nil
    stopError = nil
    streamStopReason = nil
    // A new run ("camera on", or a warm-up) gets its own restart.
    restartUsed = false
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
    capturing = true
    defer { capturing = false }
    let data = try await takePhoto()
    lastPhotoPath = "stream"
    return data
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
          Task { @MainActor in self?.sessionFailed(error) }
        }.store(in: sessionTokens)
        setSession(.starting)
        try created.start()
      } catch let error as DeviceSessionError {
        dropSession()
        noteSessionError(error)
        // DAT 1.2.0: glasses that are not being worn give deviceNotWorn ("Put your glasses on")
        // instead of unexpectedError. The next try creates a new session, as the docs ask.
        let words = DATText.session(error)
        throw CaptureError.failed(
          words == error.localizedDescription ? "Couldn't start a glasses session. \(words)" : words)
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
    try await ensureCameraPermission()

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
        Task { @MainActor in self?.streamFailed(error) }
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

  /// Registered with the Meta AI app. For the glasses check.
  var isRegistered: Bool { wearables.registrationState == .registered }

  /// Video frames received since the current stream started. For the glasses check.
  var framesSeen: Int { frames }

  /// The glasses check: is the camera allowed? Asks if it was never asked.
  func checkCameraPermission() async throws {
    try await ensureCameraPermission()
  }

  /// Permissions: https://wearables.developer.meta.com/docs/develop/dat/permissions-requests
  private func ensureCameraPermission() async throws {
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
  }

  // MARK: - One restart after the glasses stop a stream (DAT 1.2.0)

  /// A photo, with one restart if the glasses stop the stream with an error on the way.
  /// A pause from the glasses is never undone here: a paused stream reports `.paused`, not an
  /// error, and `ensureSession` refuses to go on while `pausedOnGlasses` is set.
  private func photoWithOneRestart() async throws -> Data {
    do {
      return try await photoOnce()
    } catch {
      guard let first = stopError, !restartUsed, !pausedOnGlasses else { throw error }
      restartUsed = true
      do {
        try await restartStream()
        let data = try await takePhoto()
        lastPhotoPath = "stream"
        return data
      } catch {
        let why = Self.gaveUpText(error, startTimedOut: first == .timeout)
        streamStopReason = why
        throw CaptureError.failed(why)
      }
    }
  }

  /// Camera.photo first when the hqPhoto flag is on and no stream is open; the stream otherwise.
  private func photoOnce() async throws -> Data {
    let streamOpen = camera != nil && streamState == .streaming
    if highQualityPhoto, !streamOpen, let data = await highQualityPhotoOrNil() {
      lastPhotoPath = "high-quality"
      return data
    }
    try await ensureStream()
    let data = try await takePhoto()
    lastPhotoPath = "stream"
    Log.info("dat", "photo_path", "stream")
    return data
  }

  /// Starts the stream again after the glasses stopped it. The old camera is stopped once its
  /// stream stops (see streamChanged), so a new camera is added, as the docs say for a camera
  /// that is no longer started. A session that has ended is started again first.
  /// https://wearables.developer.meta.com/docs/develop/dat/streaming (Handle stream stops and errors)
  private func restartStream() async throws {
    let why = stopError.map(DATText.stream) ?? "The glasses stopped the camera."
    Log.info("dat", "stream_restart", why)
    stopError = nil
    stopStream()
    failure = nil
    try await ensureSession()
    try await ensureStream()
  }

  /// "Camera on" lost its stream with no photo in progress: one restart, then give up and say why.
  private func restartOpenStream() {
    guard !pausedOnGlasses, !isRestartingStream else { return }
    guard !restartUsed else {
      let why = Self.gaveUpText(nil, startTimedOut: false)
      streamStopReason = why
      lastError = why
      Log.error("dat", "stream_gave_up", why)
      return
    }
    restartUsed = true
    isRestartingStream = true
    let startTimedOut = stopError == .timeout
    Task { [weak self] in
      guard let self else { return }
      do {
        try await self.restartStream()
        // "Camera on" may have ended while the stream was coming back.
        if !self.keepStreamOpen, !self.capturing { self.stopStream() }
      } catch {
        let why = GlassesCamera.gaveUpText(error, startTimedOut: startTimedOut)
        self.streamStopReason = why
        self.lastError = why
        Log.error("dat", "stream_gave_up", why)
      }
      self.isRestartingStream = false
    }
  }

  /// Plain words for a stream that failed again after its one restart. A start that timed out
  /// never had the camera running, so the wearer doesn't hear that the glasses "stopped" it.
  nonisolated static func gaveUpText(_ error: Error?, startTimedOut: Bool) -> String {
    let why = error?.localizedDescription
    if startTimedOut {
      return "The glasses camera didn't start. \(why ?? DATText.stream(.timeout))"
    }
    if let why, why != DATText.stream(.videoStreamingError), why != DATText.stream(.audioStreamingError) {
      // The restart failed for a reason of its own, such as the glasses being taken off.
      return "The glasses stopped the camera and it didn't start again. \(why)"
    }
    return "The glasses stopped the camera twice, so Sidekick left it off. "
      + "Try again in a moment; if it keeps happening, restart the glasses."
  }

  // MARK: - Camera.photo (experimental "Camera Capture", hqPhoto flag)

  /// A standalone high-quality photo from Camera.photo, or nil when it fails or nothing arrives
  /// within 10 seconds; the caller then takes the photo from a stream. Since DAT 1.2.0 it asks for
  /// the same Wi-Fi link as streaming, so without that link (no Hotspot entitlement) it can be
  /// slow or fail, and the stream photo over Bluetooth Classic is the fallback.
  /// Stream and Photo share the camera, so this only runs when no stream is open.
  /// https://wearables.developer.meta.com/docs/develop/dat/camera-capture
  private func highQualityPhotoOrNil() async -> Data? {
    let deadline = Date().addingTimeInterval(10)
    do {
      try await ensureCameraPermission()
      try await wait(10, for: "the previous stream to stop") { self.camera == nil }
      guard let session, sessionState == .started else { return nil }
      guard let created = try session.addCamera(config: StreamConfiguration()) else {
        Log.info("dat", "photo_path", "stream", ["why": "no camera for Camera.photo"])
        return nil
      }
      let photo = created.photo
      let tokens = ListenerTokenBag()
      hqStarted = false
      hqData = nil
      hqError = nil
      // Listen before start() so nothing is missed.
      photo.statePublisher.listen { [weak self] state in
        Task { @MainActor in self?.hqStarted = state == .started }
      }.store(in: tokens)
      photo.photoDataPublisher.listen { [weak self] capture in
        Task { @MainActor in self?.hqData = capture.imageData }
      }.store(in: tokens)
      photo.errorPublisher.listen { [weak self] error in
        let text = error.description
        Task { @MainActor in self?.hqError = text }
      }.store(in: tokens)
      photo.start()
      // From here every wait is non-throwing, so Photo and its Camera are always stopped below.
      // Capturing before `.started` only gives PhotoError.notReady.
      while !hqStarted, hqError == nil, Date() < deadline {
        try? await Task.sleep(nanoseconds: 100_000_000)
      }
      if hqStarted, hqError == nil {
        Log.info("dat", "capture_photo", "Camera.photo requested")
        photo.capturePhoto(resolution: .large, quality: .high)
        while hqData == nil, hqError == nil, Date() < deadline {
          try? await Task.sleep(nanoseconds: 100_000_000)
        }
      }
      let data = hqData
      let why = hqError ?? (hqStarted ? "no photo within 10 s" : "Camera.photo did not start within 10 s")
      // Keep the listeners until delivery is over, then stop Photo and its Camera.
      photo.stop()
      tokens.clear()
      created.stop()
      // The stream that may follow needs the camera back.
      let released = Date().addingTimeInterval(3)
      while created.state != .stopped, Date() < released {
        try? await Task.sleep(nanoseconds: 100_000_000)
      }
      hqData = nil
      if let data {
        Log.info("dat", "photo_path", "high-quality", ["bytes": "\(data.count)"])
        return data
      }
      Log.info("dat", "photo_path", "stream", ["why": why])
      return nil
    } catch {
      Log.info("dat", "photo_path", "stream", ["why": error.localizedDescription])
      return nil
    }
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
    // Since DAT 1.2.0 a stream the glasses end for an error stops instead of pausing (see
    // streamFailed), so `.paused` is only ever the wearer's, and only that gets no restart.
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

  private func sessionFailed(_ error: DeviceSessionError) {
    noteSessionError(error)
    if error == .dwaOutOfStuRange {
      // "Not blocking": the session carries on. https://wearables.developer.meta.com/docs/develop/dat/version-dependencies
      Log.info("dat", "session_warning", error.description)
      return
    }
    fail("session", DATText.session(error))
  }

  /// Records what a session error says about the glasses: an update to install, or a warning.
  private func noteSessionError(_ error: DeviceSessionError) {
    if error == .datAppOnTheGlassesUpdateRequired { deviceInfo.glassesAppUpdateRequired = true }
    if let event = DATText.event(error) { warn(event) }
  }

  private func streamFailed(_ error: StreamError) {
    if let event = DATText.event(error) { warn(event) }
    Log.error("dat", "stream_error_raw", error.description)
    fail("stream", DATText.stream(error))
    guard DATText.worthARestart(error) else { return }
    // DAT 1.2.0: the glasses ended the stream; it stops instead of pausing. A photo in progress
    // restarts it itself (photoWithOneRestart); "camera on" with no photo running is restarted here.
    stopError = error
    if keepStreamOpen, !capturing { restartOpenStream() }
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
