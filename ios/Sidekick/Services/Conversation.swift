import Foundation

/// Conversation mode (Round C fixes, item 5). "Sidekick", the glasses' button or the talk
/// button starts a conversation; after each reply the microphone stays open for a follow-up
/// window (`followup_s` in tuning.json, 8 s), shown by a soft earcon and the lens's listening
/// ring, and speech that starts inside it is a follow-up, with no wake word.
///
/// The conversation ends on silence past the window, on "thanks", "that's all" or "stop", or
/// when the wake word starts a new one. Outside a conversation nothing changes: only speech
/// after the wake word or a trigger is acted on.
///
/// Speech not meant for Sidekick (another voice, the TV) shouldn't count. Apple's recogniser
/// can't tell speakers apart, so a follow-up must (1) start inside the window and (2) be about
/// as loud as the command that started the conversation: the wearer's voice is close to the
/// microphone, a TV or someone across the room is quieter. Only a level in decibels is kept,
/// never the audio (SPEC section 6).
enum ConversationRules {
  /// A follow-up this many decibels quieter than the conversation's first command is taken
  /// for someone else.
  static let quieterBy: Float = 12

  private static let endings: Set<String> = [
    "thanks", "thank you", "thanks sidekick", "thank you sidekick", "thats all", "that is all",
    "thats it", "stop", "were done", "we are done", "done", "goodbye", "bye", "never mind",
    "nevermind", "no thanks", "nothing else", "thats everything",
  ]

  /// "Thanks", "that's all", "stop": said on their own (a few words at most), they end the
  /// conversation; inside a longer command ("stop the timer") they don't.
  static func isEnding(_ text: String) -> Bool {
    let plain = text.lowercased()
      .replacingOccurrences(of: "\u{2019}", with: "")
      .replacingOccurrences(of: "'", with: "")
      .components(separatedBy: CharacterSet.letters.union(.whitespaces).inverted).joined()
      .split(separator: " ").joined(separator: " ")
    return endings.contains(plain)
  }

  /// A follow-up loud enough to be the wearer's. Unknown levels count (no level, no test).
  static func sameSpeaker(started: Float?, followUp: Float?) -> Bool {
    guard let started, let followUp else { return true }
    return followUp >= started - quieterBy
  }
}

@MainActor
final class Conversation {
  enum Decision: Equatable {
    /// Act on it as a command.
    case command
    /// "Thanks", "that's all": the conversation is over.
    case end
    /// Not the wearer (too quiet): dropped without a sound, and the conversation is over (a
    /// TV talking on would otherwise keep it open for ever).
    case ignore
  }

  private(set) var active = false
  /// How loud the command that started the conversation was, in decibels.
  private(set) var startLevel: Float?
  private(set) var turns = 0
  /// The mic is open for a follow-up right now.
  private(set) var windowOpen = false
  /// A command of this conversation was sent and its reply hasn't had its window yet. Only a
  /// reply to the wearer opens a window: the phone's own lines ("I'm listening again.", a
  /// reminder) never do, so nothing is acted on without the wake word or a trigger.
  private var replyPending = false

  /// Whether what was just heard is a follow-up (the window was open and no wake word was
  /// said). The window closes either way: one utterance per window.
  func isFollowUp(woken: Bool) -> Bool {
    let followUp = windowOpen && !woken
    windowOpen = false
    return followUp
  }

  /// Opens the window for the reply that just finished, once. False when there's nothing to
  /// open it for.
  func takeWindow() -> Bool {
    guard active, replyPending, !windowOpen else { return false }
    replyPending = false
    windowOpen = true
    return true
  }

  /// The window ran out with nothing said.
  func windowExpired() {
    guard windowOpen else { return }
    windowOpen = false
    end("silence")
  }

  /// A button arms the mic for a fresh command: whatever comes is a new start, not a follow-up.
  func closeWindow() { windowOpen = false }

  /// A command by the wake word or a button: a new conversation (a wake word mid-conversation
  /// starts afresh, with its own level).
  func start(level: Float?) {
    if active { Log.info("conversation", "restarted", "", ["turns": "\(turns)"]) }
    active = true
    startLevel = level
    turns = 1
    replyPending = true
    windowOpen = false
  }

  /// Something said inside a follow-up window.
  func followUp(_ text: String, level: Float?) -> Decision {
    guard active else { return .ignore }
    if ConversationRules.isEnding(text) {
      end("said")
      return .end
    }
    guard ConversationRules.sameSpeaker(started: startLevel, followUp: level) else {
      let drop = String(format: "%.0f dB", (startLevel ?? 0) - (level ?? 0))
      Log.info("conversation", "not_the_wearer", drop)
      end("other_voice")
      return .ignore
    }
    turns += 1
    replyPending = true
    return .command
  }

  /// The window ran out with nothing said, or the wearer ended it.
  func end(_ why: String) {
    windowOpen = false
    replyPending = false
    guard active else { return }
    Log.info("conversation", "ended", why, ["turns": "\(turns)"])
    active = false
    startLevel = nil
    turns = 0
    windowOpen = false
    replyPending = false
  }
}
