import AVFoundation
import Foundation

/// GET /v1/review/due, as the PC sends it: the quiz that is due, if one is.
struct ReviewDue: Codable, Equatable {
  struct Quiz: Codable, Equatable, Identifiable {
    var id: Int
    var question: String
    var answer: String
    /// When the thing was saved, in words ("on Tuesday").
    var saved: String?
  }
  var quiz: Quiz?
  var waiting: Int
}

/// POST /v1/review/{id}/asked.
struct ReviewAsked: Codable, Equatable {
  var ok: Bool
  /// When it comes back, in words ("in 3 days").
  var next: String?
}

/// Brain 2.0, feature 5: things marked "keep" come back as short spoken quizzes at growing
/// intervals. The PC keeps the quizzes and the intervals; the phone asks now and then whether
/// one is due, says it in a quiet moment (question, a pause to think, the answer) and tells
/// the PC it was asked.
@MainActor
final class SpacedReview {
  nonisolated static let route = "Review"
  /// The pause between the question and the answer.
  nonisolated static let pause: TimeInterval = 6
  /// The PC is not asked more often than this.
  var every: TimeInterval = 10 * 60

  private var askedAt: Date?
  /// A quiz that was fetched and is waiting for its quiet moment, or being said.
  private(set) var inHand: Int?
  private var toldOff = false

  /// The quiz to say, or nil: asked recently, one is already in hand, nothing is due, the
  /// PC's switch is off (404, logged once), or the PC could not be reached.
  func due(now: Date = Date(), fetch: () async throws -> ReviewDue) async -> ReviewDue.Quiz? {
    guard inHand == nil else { return nil }
    if let askedAt, now.timeIntervalSince(askedAt) < every { return nil }
    askedAt = now
    do {
      let reply = try await fetch()
      inHand = reply.quiz?.id
      // The log has how many wait, never a question or an answer.
      if reply.quiz != nil { Log.info("brain", "review_due", "\(reply.waiting) waiting") }
      return reply.quiz
    } catch BackendError.rejected(404, _) {
      if !toldOff { Log.info("brain", "review_off", "SIDEKICK_REVIEW is off on the PC") }
      toldOff = true
      return nil
    } catch {
      Log.warn("brain", "review_not_fetched", error.localizedDescription)
      return nil
    }
  }

  /// The quiz has been said: the PC moves it to its next, longer interval. If the PC can't
  /// be told, the quiz stays due there and simply comes round again.
  func said(_ id: Int, tell: (Int) async throws -> ReviewAsked) async {
    defer { inHand = nil }
    do {
      let reply = try await tell(id)
      Log.info("brain", "review_asked", reply.next ?? "", ["quiz": "\(id)"])
    } catch {
      Log.warn("brain", "review_not_told", error.localizedDescription, ["quiz": "\(id)"])
    }
  }

  /// The quiz was given up unsaid (silent mode, cut off, held too long). The PC is not told,
  /// so it is still due and comes round again.
  func letGo() { inHand = nil }

  /// What is said, in two parts with the pause between them. Pure.
  nonisolated static func lines(_ quiz: ReviewDue.Quiz) -> (question: String, answer: String) {
    ("Quick review. \(quiz.question)", "The answer: \(quiz.answer)")
  }

  /// What the card shows. Pure.
  nonisolated static func display(_ quiz: ReviewDue.Quiz) -> String {
    let saved = quiz.saved.map { "\nSaved \($0)." } ?? ""
    return "\(quiz.question)\n\(quiz.answer)\(saved)"
  }
}

/// A WAV of nothing: the pause in a quiz is a clip in the speaker's queue like any other, so
/// nothing has to wait on a clock.
enum SilentClip {
  /// 16-bit mono PCM at 8 kHz. Pure.
  static func wav(seconds: TimeInterval) -> Data {
    let rate: UInt32 = 8_000
    let bytes = UInt32(max(0, seconds) * Double(rate)) * 2
    var data = Data()
    func put(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
    func put32(_ value: UInt32) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    func put16(_ value: UInt16) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
    put("RIFF")
    put32(36 + bytes)
    put("WAVE")
    put("fmt ")
    put32(16)
    put16(1)  // PCM
    put16(1)  // mono
    put32(rate)
    put32(rate * 2)  // bytes a second
    put16(2)  // bytes a sample
    put16(16)  // bits a sample
    put("data")
    put32(bytes)
    data.append(Data(count: Int(bytes)))
    return data
  }
}

extension Speaker {
  /// Says two lines with a pause between them (a review quiz: the question, time to think,
  /// the answer), each in the PC's voice when the PC has it within the usual wait (or kept),
  /// else in the phone voice. Both clips are made first, and at the same time, so the pause
  /// is the pause and not the time the second clip took to arrive. False, and nothing said,
  /// if the speaker was stopped or something else was said while the clips were made.
  func sayWithPause(
    _ first: String, pause: TimeInterval, then second: String, fetch: (@Sendable (String) async -> Data?)?
  ) async -> Bool {
    let mark = stops
    let voice = self.voice
    let wait = Self.pcVoiceWait
    let ask = voice.isEmpty ? nil : fetch
    async let one = Self.clip(first, voice: voice, wait: wait, fetch: ask)
    async let two = Self.clip(second, voice: voice, wait: wait, fetch: ask)
    let clips = await [one, two]
    guard mark == stops, isQuiet else { return false }
    play(clips[0], text: first)
    // The pause is a clip of silence in the queue like any other: nothing waits on a clock.
    enqueue(SilentClip.wav(seconds: pause), text: "")
    enqueue(clips[1], text: second)
    remember([Piece(wav: clips[0], text: first), Piece(wav: clips[1], text: second)])
    return true
  }

  private nonisolated static func clip(
    _ text: String, voice: String, wait: TimeInterval, fetch: (@Sendable (String) async -> Data?)?
  ) async -> Data? {
    if let kept = PhraseCache.load(text, voice: voice) { return kept }
    guard let fetch else { return nil }
    return await Deadline.first(within: wait) { await fetch(text) }
  }
}
