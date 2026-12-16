import AVFoundation
import Speech
import UIKit
import UserNotifications

/// The rules of pocket mode: Sidekick used with the iPhone locked in a pocket (SPEC section 3).
/// Pure, so they are unit tested.
enum PocketRules {
  /// Under this phone battery level only the wake word is kept.
  static let lowBattery: Float = 0.20
  /// The other inputs come back once the battery is above this, so they do not flicker.
  static let recovered: Float = 0.25
  /// How often the upkeep runs.
  static let tick: TimeInterval = 5
  /// The command ends this long after the last new word.
  static let settle: TimeInterval = 1.2

  /// The words after the last "Sidekick" in what was heard. Nil when the wake word was not
  /// said, and empty when nothing has followed it yet. Speech before the wake word is dropped.
  static func command(in heard: String) -> String? {
    var last: Range<String.Index>?
    var from = heard.startIndex
    while let match = heard.range(
      of: #"\b(?:sidekicks?|side kick)\b"#, options: [.regularExpression, .caseInsensitive], range: from..<heard.endIndex)
    {
      last = match
      from = match.upperBound
    }
    guard let last else { return nil }
    return heard[last.upperBound...].trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
  }

  /// `battery` is 0 to 1, or negative when the phone does not report one.
  static func wakeWordOnly(battery: Float, already: Bool) -> Bool {
    guard battery >= 0 else { return false }
    return already ? battery < recovered : battery < lowBattery
  }

  /// Percent of the phone's battery used per hour, or nil when the stretch is too short to say.
  static func drainPerHour(from start: Float, to end: Float, seconds: TimeInterval) -> Double? {
    guard start >= 0, end >= 0, seconds >= 600 else { return nil }
    return Double(start - end) * 100 / (seconds / 3600)
  }

  /// The upkeep runs every few seconds. A much longer gap means iOS had suspended the app.
  static func wasSuspended(gap: TimeInterval) -> Bool { gap > tick * 4 }
}

/// How the phone's audio is set up. In pocket mode the route is the glasses over Bluetooth
/// hands-free (HFP), and it is left alone once it is up so the microphone never drops out.
/// https://wearables.developer.meta.com/docs/develop/dat/microphones-and-speakers
enum AudioRoute {
  static var pocket = false

  static func apply(mode: AVAudioSession.Mode) throws {
    let session = AVAudioSession.sharedInstance()
    guard pocket else {
      try session.setCategory(.playAndRecord, mode: mode, options: [.defaultToSpeaker, .duckOthers])
      try session.setActive(true)
      return
    }
    // `.allowBluetooth` is the older name of `.allowBluetoothHFP`; Meta's page allows either.
    if session.category != .playAndRecord || !session.categoryOptions.contains(.allowBluetooth) {
      try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetooth, .defaultToSpeaker])
    }
    try session.setActive(true, options: .notifyOthersOnDeactivation)
    if let glasses = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) {
      try? session.setPreferredInput(glasses)
    }
  }

  static var text: String {
    let route = AVAudioSession.sharedInstance().currentRoute
    let input = route.inputs.first?.portName ?? "no microphone"
    let hfp = route.inputs.contains { $0.portType == .bluetoothHFP }
    return hfp ? "\(input) (glasses, hands-free)" : "\(input) (not the glasses)"
  }
}

/// Hands the audio buffers to whichever recognition request is current. The audio tap runs on
/// an audio thread, so this is the one place the two meet.
final class RequestBox: @unchecked Sendable {
  private let lock = NSLock()
  private var request: SFSpeechAudioBufferRecognitionRequest?

  func set(_ next: SFSpeechAudioBufferRecognitionRequest?) {
    lock.lock()
    let old = request
    request = next
    lock.unlock()
    old?.endAudio()
  }

  func append(_ buffer: AVAudioPCMBuffer) {
    lock.lock()
    let current = request
    lock.unlock()
    current?.append(buffer)
  }
}

/// Listens for "Sidekick" while pocket mode is on, and hands over the words that follow.
///
/// The privacy rules (SPEC section 6): the microphone's audio goes straight to Apple's
/// on-device recogniser and nowhere else. It is not kept, not written to disk and not
/// uploaded; if the phone cannot recognise speech on-device, listening is refused. Words said
/// before the wake word are dropped here and never leave this object.
@MainActor
final class PocketListener {
  /// The command spoken after the wake word (or after `armOnce`).
  var onCommand: ((String) -> Void)?
  /// The wake word was heard and a command is being listened for.
  var onWake: (() -> Void)?
  private(set) var running = false
  /// While Sidekick itself is speaking nothing is listened to, so it does not hear itself.
  var muted = false {
    didSet { if muted != oldValue, running { beginTask() } }
  }

  private let engine = AVAudioEngine()
  private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private let box = RequestBox()
  private var task: SFSpeechRecognitionTask?
  private var generation = 0
  private var heard = ""
  private var heardAt = Date()
  private var taskBegan = Date()
  private var woke = false
  private var open = false
  private var openUntil = Date.distantPast
  private var ticker: Task<Void, Never>?
  private var observers: [NSObjectProtocol] = []

  /// Starts listening. Returns why it could not, or nil.
  func start() async -> String? {
    guard !running else { return nil }
    let speechOK = await withCheckedContinuation { cont in
      SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
    }
    guard speechOK else { return "Speech recognition is not allowed for Sidekick." }
    guard await AVAudioApplication.requestRecordPermission() else { return "The microphone is not allowed for Sidekick." }
    guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      return "This phone cannot recognise speech on-device, so Sidekick will not listen."
    }
    do {
      try AudioRoute.apply(mode: .default)
      try startEngine()
    } catch {
      return error.localizedDescription
    }
    running = true
    beginTask()
    watch()
    ticker = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(nanoseconds: 300_000_000)
        self?.check()
      }
    }
    return nil
  }

  func stop() {
    guard running else { return }
    running = false
    ticker?.cancel()
    ticker = nil
    for observer in observers { NotificationCenter.default.removeObserver(observer) }
    observers = []
    generation += 1
    task?.cancel()
    task = nil
    box.set(nil)
    engine.inputNode.removeTap(onBus: 0)
    engine.stop()
  }

  /// The next thing said counts as a command without the wake word: push-to-talk from a
  /// button on the glasses, or "Hey Meta, start Sidekick".
  func armOnce() {
    guard running else { return }
    open = true
    openUntil = Date().addingTimeInterval(8)
    beginTask()
  }

  private func startEngine() throws {
    let input = engine.inputNode
    input.removeTap(onBus: 0)
    let box = self.box
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      box.append(buffer)
      LevelMeter.shared.take(buffer)
    }
    engine.prepare()
    try engine.start()
  }

  /// A change of route (the glasses connect or drop) or the end of a phone call stops the
  /// engine. It is started again with the new format.
  private func watch() {
    let center = NotificationCenter.default
    let restart: (Notification) -> Void = { [weak self] _ in
      Task { @MainActor in self?.recover() }
    }
    observers = [
      center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main, using: restart),
      center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
        let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
        guard raw == AVAudioSession.InterruptionType.ended.rawValue else { return }
        Task { @MainActor in self?.recover() }
      },
      center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: restart),
    ]
  }

  /// Brings the microphone back after iOS stopped it. If that fails the listener reports
  /// itself as stopped, and pocket mode's upkeep tries again.
  func recover() {
    guard running else { return }
    do {
      try AudioRoute.apply(mode: .default)
      if !engine.isRunning { try startEngine() }
      beginTask()
    } catch {
      Log.error("pocket", "microphone_lost", error.localizedDescription)
      stop()
    }
  }

  var healthy: Bool { running && engine.isRunning }

  private func beginTask() {
    generation += 1
    let mine = generation
    task?.cancel()
    task = nil
    heard = ""
    woke = false
    taskBegan = Date()
    guard !muted, let recognizer else {
      box.set(nil)
      return
    }
    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    box.set(request)
    task = recognizer.recognitionTask(with: request) { [weak self] result, error in
      let text = result?.bestTranscription.formattedString
      let ended = result?.isFinal == true || error != nil
      Task { @MainActor in
        guard let self, self.generation == mine, self.running else { return }
        if let text, text != self.heard {
          self.heard = text
          self.heardAt = Date()
        }
        if ended { self.finish() }
      }
    }
  }

  /// What counts as the command so far: everything after the wake word, or everything when
  /// one utterance was asked for.
  private var pending: String? {
    if let after = PocketRules.command(in: heard) { return after }
    return open ? heard.trimmingCharacters(in: .whitespacesAndNewlines) : nil
  }

  private func check() {
    guard running, !muted else { return }
    let now = Date()
    if open, heard.isEmpty, now > openUntil {
      open = false
    }
    if let command = pending {
      if !woke, !open {
        woke = true
        onWake?()
      }
      // Done when the words have stopped, or when the wake word stood alone for a while.
      let quiet = now.timeIntervalSince(heardAt)
      if (!command.isEmpty && quiet >= PocketRules.settle) || (command.isEmpty && quiet >= 6) { finish() }
    } else if now.timeIntervalSince(taskBegan) > 45, now.timeIntervalSince(heardAt) > 2 {
      // Nothing for Sidekick. Start afresh so what was overheard is dropped and not kept.
      beginTask()
    }
  }

  private func finish() {
    let command = pending ?? ""
    open = false
    beginTask()
    if !command.isEmpty { onCommand?(command) }
  }
}

/// Sends a command's upload through a background URLSession, which iOS finishes even if it
/// suspends the app meanwhile.
/// https://developer.apple.com/documentation/foundation/downloading-files-in-the-background
final class PocketUploader: NSObject, URLSessionDataDelegate, @unchecked Sendable {
  static let shared = PocketUploader()
  static let identifier = "com.collan.sidekick.pocket-upload"

  private struct Waiting {
    var done: CheckedContinuation<(Data, Int), Error>
    var data = Data()
    var file: URL
  }

  private let lock = NSLock()
  private var waiting: [Int: Waiting] = [:]
  /// Given by iOS when it relaunches the app to hand over a finished upload.
  private var systemDone: (() -> Void)?

  private lazy var session: URLSession = {
    let config = URLSessionConfiguration.background(withIdentifier: Self.identifier)
    config.isDiscretionary = false
    config.sessionSendsLaunchEvents = true
    config.timeoutIntervalForResource = 120
    return URLSession(configuration: config, delegate: self, delegateQueue: nil)
  }()

  func adopt(_ completion: @escaping () -> Void) {
    lock.lock()
    systemDone = completion
    lock.unlock()
    _ = session
  }

  /// Uploads `body` and returns the reply and its status code. The body is written to a
  /// temporary file first (a background session only uploads files) and deleted afterwards.
  func upload(_ request: URLRequest, body: Data) async throws -> (Data, Int) {
    let file = FileManager.default.temporaryDirectory.appendingPathComponent("upload-\(UUID().uuidString)")
    try body.write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
    var request = request
    request.httpBody = nil
    let ready = request
    return try await withCheckedThrowingContinuation { done in
      let task = session.uploadTask(with: ready, fromFile: file)
      lock.lock()
      waiting[task.taskIdentifier] = Waiting(done: done, file: file)
      lock.unlock()
      task.resume()
    }
  }

  func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
    lock.lock()
    waiting[dataTask.taskIdentifier]?.data.append(data)
    lock.unlock()
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    lock.lock()
    let entry = waiting.removeValue(forKey: task.taskIdentifier)
    lock.unlock()
    // An upload finished for a launch that is gone has nobody waiting. The command is still
    // in the offline queue, and the backend answers a repeated id without running it twice.
    guard let entry else { return }
    try? FileManager.default.removeItem(at: entry.file)
    if let error {
      entry.done.resume(throwing: error)
    } else {
      entry.done.resume(returning: (entry.data, (task.response as? HTTPURLResponse)?.statusCode ?? 0))
    }
  }

  func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
    lock.lock()
    let done = systemDone
    systemDone = nil
    lock.unlock()
    DispatchQueue.main.async { done?() }
  }
}

/// "Sidekick is listening" or "paused", where it can be seen without unlocking: a Live
/// Activity when the widget is installed, and otherwise a quiet notification.
@MainActor
final class PocketStatus {
  private let card = LockScreenCard()
  private var shown = ""
  private var shownAt = Date.distantPast
  private(set) var how = "not shown yet"

  func show(_ text: String) async {
    // The Live Activity goes stale after a while, so it is renewed even when unchanged.
    guard text != shown || Date().timeIntervalSince(shownAt) > 300 else { return }
    shown = text
    shownAt = Date()
    if await card.show(title: "Sidekick", body: text) == nil {
      how = "Live Activity"
      return
    }
    let center = UNUserNotificationCenter.current()
    guard (try? await center.requestAuthorization(options: [.alert])) == true else {
      how = "not shown: Live Activities and notifications are both off for Sidekick"
      return
    }
    let content = UNMutableNotificationContent()
    content.title = "Sidekick"
    content.body = text
    // The same identifier every time: the new note replaces the old one.
    try? await center.add(UNNotificationRequest(identifier: "pocket.status", content: content, trigger: nil))
    how = "notification"
  }

  func clear() async {
    shown = ""
    await card.clear()
    UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["pocket.status"])
  }
}
