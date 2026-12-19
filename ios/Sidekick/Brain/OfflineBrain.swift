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

  /// The phone test of Dec 18: "what's the capital of Australia" got "that will have to wait
  /// until the computer is back", because the old instructions said the model "cannot look
  /// anything up" and it took a fact for a lookup. Now general knowledge is its job, and only
  /// the wearer's own data, the camera, the internet and actions wait for the PC.
  static let instructions = """
    You are Sidekick, a voice assistant in a pair of smart glasses, answering on the wearer's \
    phone while their home computer is unreachable. Answer general-knowledge questions yourself, \
    from what you know: facts, places, history, words and their meanings, science, arithmetic, \
    unit conversions, recipes and how-to advice. Reply in one or two short spoken sentences of \
    plain text, with no lists, headings, markdown or symbols. You cannot see anything, and you \
    have no access to the wearer's saved notes, receipts or reminders, nor to the internet, \
    today's news, prices or the weather; only for those say it will have to wait until the \
    computer is back. Never say or guess who a person is.
    """

  /// The second try, after the model put a plain question off: said firmly, and without the
  /// sentence about waiting for the computer. The Dec 19 phone test: "what's the capital of
  /// Australia" was put off on both tries, the second in the instructions' own words ("wait
  /// until the computer is back"), so the model was copying them.
  static let retryInstructions = """
    You are Sidekick, a voice assistant in a pair of smart glasses, answering on the wearer's \
    phone. This question is general knowledge, so it is yours to answer: answer it from what \
    you know, in one or two short spoken sentences of plain text, with no lists, headings, \
    markdown or symbols. Never say or guess who a person is.
    """

  /// How the model puts a question off, each with the code the log gives as the reason. Only the
  /// model speaking of itself counts ("I can't answer", not "scientists cannot answer").
  static let deferrals: [(code: String, pattern: String)] = [
    ("wait_for_computer", #"\bwait (?:until|till|for) (?:the|your) computer\b"#),
    ("computer_back", #"\bcomputer is back\b"#),
    ("cant_answer", #"\bI (?:can['’]?t|cannot) (?:answer|help with|provide)\b"#),
    ("no_access", #"\bI (?:have no|don['’]?t have|do not have) access to\b"#),
    ("unable", #"\bI(?:['’]m| am) (?:not able|unable) to (?:answer|help|provide)\b"#),
    ("no_live_data", #"\bI (?:don['’]?t|do not) have (?:real[- ]time|current|up[- ]to[- ]date|live)\b"#),
  ]

  /// Why the model's words are a deferral, or nil when they are an answer.
  static func deferralReason(_ text: String) -> String? {
    deferrals.first { text.range(of: $0.pattern, options: [.regularExpression, .caseInsensitive]) != nil }?.code
  }

  /// True when the model put a question off to the computer instead of answering it.
  static func isDeferral(_ text: String) -> Bool { deferralReason(text) != nil }

  /// Questions only the PC can answer (the wearer's own things, the news, prices, the weather,
  /// what is in view, an action). Decided by these rules, not by the model, so the same
  /// question is put off every time and a plain fact never is.
  static let needsPCWords =
    #"\b(?:where (?:are|is|did I (?:put|leave)) my|"#
    + #"my (?:keys|wallet|car|phone|glasses|notes?|receipts?|reminders?|list|shopping|calendar|schedule|appointments?|spending|budget|promises?|blood type|password|code)|"#
    + #"what did I (?:say|save|tell|buy|spend|promise)|did I (?:save|say|promise)|I saved|"#
    + #"news|headlines?|weather (?:today|tomorrow|now|this week|right now|outside|here)|forecast|"#
    + #"stock price|share price|price of|latest (?:news|score|scores|headlines)|score of the|"#
    + #"right now|today|tonight|tomorrow|this week|near me|nearby|this|these|that one)\b"#

  static func needsPC(_ question: String) -> Bool {
    question.range(of: needsPCWords, options: [.regularExpression, .caseInsensitive]) != nil
  }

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

  /// What came of one question.
  enum Outcome: Equatable {
    case answered(String)
    /// The model put the question off to the computer instead of answering it.
    case deferred
    /// No model, a decline, a failure or an empty answer.
    case nothing
  }

  /// Asks the model. The reply to show, or nil when the command should go on to direct mode or
  /// the queue (no model, a decline, a deferral, a failure, an empty answer); what happened is
  /// logged.
  @MainActor
  func reply(to question: String, id: String) async -> LocalReply? {
    guard case .answered(let words) = await ask(question, id: id) else { return nil }
    return LocalReply(speech: words, display: words, route: Self.route)
  }

  /// The Dec 19 phone test: "what's the capital of Australia" was answered once and put off the
  /// next time. The model now picks its most likely words (greedy sampling, the same answer for
  /// the same question), the questions only the PC can answer are decided by rules first, and a
  /// plain question the model puts off gets one firmer second try. Every deferral logs its reason
  /// as a code; the model's words and the question are never logged.
  @MainActor
  func ask(_ question: String, id: String) async -> Outcome {
    let state = model.availability
    guard state.ready else {
      Log.info("brain", "offline_unavailable", state.words, ["id": id])
      return .nothing
    }
    if Self.needsPC(question) {
      Log.info("brain", "offline_deferred", "needs_pc_rule", ["id": id])
      return .deferred
    }
    do {
      var words = Self.tidy(try await model.answer(question, instructions: Self.instructions))
      var tries = 1
      if let first = Self.deferralReason(words) {
        // Put off, though the rules say it is the model's to answer: once more, firmly.
        words = Self.tidy(try await model.answer(question, instructions: Self.retryInstructions))
        tries = 2
        // Handed on like a decline, so direct mode or the queue can have it, and logged apart
        // from an answer (Dec 18: a deferral was logged as 39 answered characters).
        if let second = Self.deferralReason(words) {
          Log.info("brain", "offline_deferred", "model_twice", ["id": id, "first": first, "second": second])
          return .deferred
        }
      }
      guard !words.isEmpty else {
        Log.warn("brain", "offline_failed", "The model answered with nothing", ["id": id])
        return .nothing
      }
      Log.info("brain", "offline_answered", "\(words.count) characters", ["id": id, "tries": "\(tries)"])
      return .answered(words)
    } catch OnDeviceModelError.declined(let why) {
      // Apple's guardrails decline benign questions at times; handed on, so Claude can answer.
      Log.info("brain", "offline_declined", why, ["id": id])
      return .nothing
    } catch OnDeviceModelError.failed(let why) {
      Log.warn("brain", "offline_failed", why, ["id": id])
      return .nothing
    } catch {
      Log.warn("brain", "offline_failed", error.localizedDescription, ["id": id])
      return .nothing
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
      // Greedy: "always produces the same output for a given input", for a given version of
      // the model. The `sampling:` label is the one this SDK is known to build with (Apple now
      // also documents `samplingMode:`).
      // https://developer.apple.com/documentation/foundationmodels/generationoptions/samplingmode-swift.struct/greedy
      let options = GenerationOptions(sampling: .greedy, temperature: nil, maximumResponseTokens: 160)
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
