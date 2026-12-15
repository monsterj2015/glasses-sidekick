import AVFoundation
import Speech

/// Speaks replies. Phase 2 uses the phone speaker; routing to the glasses comes in Phase 3.
@MainActor
final class Speaker {
  private let synth = AVSpeechSynthesizer()

  func say(_ text: String) {
    guard !text.isEmpty else { return }
    let session = AVAudioSession.sharedInstance()
    try? session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .duckOthers])
    try? session.setActive(true)
    let utterance = AVSpeechUtterance(string: text)
    utterance.voice = AVSpeechSynthesisVoice(language: "en-US")
    synth.speak(utterance)
  }
}

/// Push-to-talk: listens only while the button is held, and transcribes on the phone.
/// Audio is never stored, and it is never sent anywhere: recognition is on-device only.
@MainActor
final class PushToTalk: ObservableObject {
  @Published private(set) var isListening = false
  @Published private(set) var partial = ""

  enum TalkError: LocalizedError {
    case notAllowed(String)
    case unavailable

    var errorDescription: String? {
      switch self {
      case .notAllowed(let what): return "\(what) access is off. Turn it on in Settings > Sidekick."
      case .unavailable: return "On-device speech recognition isn't available on this phone right now."
      }
    }
  }

  private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))
  private let engine = AVAudioEngine()
  private var request: SFSpeechAudioBufferRecognitionRequest?
  private var task: SFSpeechRecognitionTask?
  private var latest = ""

  func start() async throws {
    guard !isListening else { return }
    let speechOK = await withCheckedContinuation { cont in
      SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
    }
    guard speechOK else { throw TalkError.notAllowed("Speech recognition") }
    guard await AVAudioApplication.requestRecordPermission() else { throw TalkError.notAllowed("Microphone") }
    // On-device only: if the phone can't do that, refuse instead of sending audio to a server.
    guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
      throw TalkError.unavailable
    }

    let session = AVAudioSession.sharedInstance()
    try session.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .duckOthers])
    try session.setActive(true)

    let request = SFSpeechAudioBufferRecognitionRequest()
    request.shouldReportPartialResults = true
    request.requiresOnDeviceRecognition = true
    self.request = request
    latest = ""
    partial = ""

    let input = engine.inputNode
    input.removeTap(onBus: 0)
    input.installTap(onBus: 0, bufferSize: 1024, format: input.outputFormat(forBus: 0)) { buffer, _ in
      request.append(buffer)
    }
    engine.prepare()
    try engine.start()
    task = recognizer.recognitionTask(with: request) { [weak self] result, _ in
      guard let text = result?.bestTranscription.formattedString else { return }
      Task { @MainActor in
        self?.latest = text
        self?.partial = text
      }
    }
    isListening = true
  }

  /// Stops listening and returns what was heard.
  func stop() async -> String {
    guard isListening else { return "" }
    engine.stop()
    engine.inputNode.removeTap(onBus: 0)
    request?.endAudio()
    // Give the recognizer a moment to settle on its final words.
    try? await Task.sleep(nanoseconds: 700_000_000)
    task?.cancel()
    task = nil
    request = nil
    isListening = false
    return latest.trimmingCharacters(in: .whitespacesAndNewlines)
  }
}
