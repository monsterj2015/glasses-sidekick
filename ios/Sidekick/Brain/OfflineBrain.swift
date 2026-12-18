import Foundation

#if canImport(FoundationModels)
  import FoundationModels
#endif

/// What the phone's own model says about itself.
enum OnDeviceAvailability: Equatable {
  case available
  case appleIntelligenceOff
  case deviceNotEligible
  case modelNotReady
  case needsIOS26
  case other(String)

  var ready: Bool { self == .available }

  /// One line for Settings.
  var words: String {
    switch self {
    case .available: return "Ready"
    case .appleIntelligenceOff: return "Turn on Apple Intelligence in the phone\u{2019}s Settings"
    case .deviceNotEligible: return "Not on this phone"
    case .modelNotReady: return "Still downloading, try again in a while"
    case .needsIOS26: return "Needs iOS 26"
    case .other(let why): return "Not available: \(why)"
    }
  }
}

/// Why the model gave no answer.
enum OnDeviceModelError: Error, Equatable {
  /// The model's own safety rules declined the question.
  case declined(String)
  case failed(String)
}

/// The on-device model, behind a protocol so the tests use a fake and the app needs no model.
protocol OnDeviceModel: Sendable {
  var availability: OnDeviceAvailability { get }
  /// One answer to one question, under the standing instructions. No memory between calls.
  func answer(_ question: String, instructions: String) async throws -> String
}

/// The offline brain (SPEC section 3, Brain 2.0): when the PC can't be reached, Apple's model on
/// the phone answers plain questions. Text only, no photo, no memory, nothing leaves the phone
/// and nothing is saved. Off until its switch in Settings > Brain 2.0 is on.
struct OfflineBrain {
  static let route = "On this phone, Apple\u{2019}s model"
  /// Spoken replies stay short: the model's words are cut at a sentence end past this.
  static let mostWords = 60

  static let instructions = """
    You are Sidekick, a voice assistant in a pair of smart glasses, answering on the wearer's \
    phone while their home computer is unreachable. Reply in one or two short spoken sentences \
    of plain text, with no lists, headings, markdown or symbols. You cannot see anything, and \
    you cannot save, remind, search or look anything up; if asked to, say it will have to wait \
    until the computer is back. Never say or guess who a person is.
    """

  var model: any OnDeviceModel

  /// The model on this phone, or a stand-in that says what is missing.
  static func onThisPhone() -> OfflineBrain {
    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) { return OfflineBrain(model: AppleOnDeviceModel()) }
    #endif
    return OfflineBrain(model: NoOnDeviceModel())
  }

  /// Whether this command is one the offline brain takes: a question with no photo. A receipt
  /// or a reminder must be saved by the PC, so it waits in the queue; a question about what is
  /// in view needs eyes the text-only model doesn't have, so it goes on to direct mode or the
  /// queue. `mode` is what the phone's copy of the PC's keyword rules names, nil when the PC
  /// would choose.
  static func takes(_ transcript: String, mode: String?, hasPhoto: Bool) -> Bool {
    let words = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !words.isEmpty, !hasPhoto else { return false }
    return mode == nil || mode == "ask"
  }

  /// The model's words made fit for speech: markdown and list marks dropped, one space between
  /// words, cut at the first sentence end once `mostWords` is passed.
  static func tidy(_ text: String) -> String {
    var plain = text.replacingOccurrences(of: "[*#`_~]", with: "", options: .regularExpression)
    plain = plain.replacingOccurrences(of: "(?m)^\\s*(?:[-•]|\\d+[.)])\\s+", with: "", options: .regularExpression)
    let words = plain.split(whereSeparator: \.isWhitespace).map(String.init)
    var kept: [String] = []
    for word in words {
      kept.append(word)
      if kept.count >= mostWords, let last = word.last, ".!?".contains(last) { break }
    }
    return kept.joined(separator: " ")
  }

  /// Asks the model. The reply to show, or nil when the command should go on to direct mode or
  /// the queue (no model, a decline, a failure, an empty answer); what happened is logged.
  @MainActor
  func reply(to question: String, id: String) async -> LocalReply? {
    let state = model.availability
    guard state.ready else {
      Log.info("brain", "offline_unavailable", state.words, ["id": id])
      return nil
    }
    do {
      let words = Self.tidy(try await model.answer(question, instructions: Self.instructions))
      guard !words.isEmpty else {
        Log.warn("brain", "offline_failed", "The model answered with nothing", ["id": id])
        return nil
      }
      Log.info("brain", "offline_answered", "\(words.count) characters", ["id": id])
      return LocalReply(speech: words, display: words, route: Self.route)
    } catch OnDeviceModelError.declined(let why) {
      // Apple's guardrails decline benign questions at times; handed on, so Claude can answer.
      Log.info("brain", "offline_declined", why, ["id": id])
      return nil
    } catch OnDeviceModelError.failed(let why) {
      Log.warn("brain", "offline_failed", why, ["id": id])
      return nil
    } catch {
      Log.warn("brain", "offline_failed", error.localizedDescription, ["id": id])
      return nil
    }
  }
}

/// Stands in on a phone without the framework (before iOS 26).
struct NoOnDeviceModel: OnDeviceModel {
  var availability: OnDeviceAvailability { .needsIOS26 }
  func answer(_ question: String, instructions: String) async throws -> String {
    throw OnDeviceModelError.failed(availability.words)
  }
}

#if canImport(FoundationModels)
  /// Apple's on-device model. A new session for every question: the brain has no memory.
  /// https://developer.apple.com/documentation/foundationmodels/languagemodelsession
  @available(iOS 26.0, *)
  struct AppleOnDeviceModel: OnDeviceModel {
    var availability: OnDeviceAvailability {
      switch SystemLanguageModel.default.availability {
      case .available:
        return .available
      case .unavailable(let reason):
        switch reason {
        case .appleIntelligenceNotEnabled: return .appleIntelligenceOff
        case .deviceNotEligible: return .deviceNotEligible
        case .modelNotReady: return .modelNotReady
        @unknown default: return .other("\(reason)")
        }
      }
    }

    func answer(_ question: String, instructions: String) async throws -> String {
      let session = LanguageModelSession { instructions }
      // The documented initialiser; the sampling mode is the model's default.
      let options = GenerationOptions(sampling: nil, temperature: nil, maximumResponseTokens: 160)
      do {
        let response = try await session.respond(options: options) { question }
        return response.content
      } catch let error as LanguageModelSession.GenerationError {
        switch error {
        case .guardrailViolation, .refusal:
          throw OnDeviceModelError.declined(error.localizedDescription)
        default:
          throw OnDeviceModelError.failed(error.localizedDescription)
        }
      }
    }
  }
#endif
