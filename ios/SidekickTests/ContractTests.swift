import XCTest

@testable import Sidekick

/// The contract with the PC. `fixtures/contract` at the repo root holds one example of each
/// main message. The backend's tests write the PC's messages there from what the real API
/// sends (backend/tests/test_contract_fixtures.py); these tests read the same files with the
/// app's own types.
///
/// Decoding alone would prove little: most fields are optional, so a renamed one would quietly
/// become nil. Each example is therefore decoded, encoded again, and compared with the file
/// both ways. Every field the app holds must be in the file with the same value, and every
/// field in the file must be held by the app or be listed in `unread`. So a field renamed on
/// the PC fails here, and a field renamed here fails on the PC's file.
final class ContractTests: XCTestCase {
  /// The fields the PC sends that the app does not read, for each example. Naming a field
  /// covers everything inside it; an item of a list is named without its number. For a
  /// stream, the list is for the `done` line. A field the PC stops sending, or the app
  /// starts reading, must come off its list: the test says so.
  private static let unread: [String: [String]] = [
    "command_reply_receipt.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.card_last4", "data.category", "data.date", "data.items", "data.merchant", "data.payment_type",
      "data.receipt_id", "data.return_by", "data.subtotal_cents", "data.tax_cents", "data.tip_cents",
      "data.total_cents",
    ],
    "command_reply_replayed.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.card_last4", "data.category", "data.date", "data.items", "data.merchant", "data.payment_type",
      "data.receipt_id", "data.return_by", "data.subtotal_cents", "data.tax_cents", "data.tip_cents",
      "data.total_cents",
    ],
    "command_reply_game.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.asked", "data.game", "data.game_over", "data.right",
    ],
    "command_reply_game_ended.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.item", "data.place",
    ],
    "command_reply_ignored.json": ["data.timings"],
    // The words are in `speech` and `display`; the lists are for the dashboard and the logs.
    "command_reply_note_already.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.note", "data.promises", "data.kept", "data.already",
    ],
    // The coach's own fields are for the dashboard and the logs; the phone shows the cards.
    "command_reply_coach.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.coach", "data.diagram",
    ],
    "command_reply_forget.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.forgot",
    ],
    "command_reply_glance.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.card_size", "data.cards.attribution",
    ],
    "command_reply_find.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.found", "data.item",
      "data.place", "data.saved_at",
    ],
    "command_stream.ndjson": [
      "server_ms", "server_split", "reply.data.capture_id", "reply.data.timings", "reply.data.route.calls",
      "reply.data.route.models", "reply.data.route.escalated",
    ],
    "command_stream_translate.ndjson": [
      "server_ms", "server_split", "reply.data.capture_id", "reply.data.timings", "reply.data.route.calls",
      "reply.data.route.models", "reply.data.route.escalated", "reply.data.language", "reply.data.translated",
      "reply.data.translating",
    ],
    "command_stream_error.ndjson": [],
    "command_stream_deep.ndjson": [
      "server_ms", "server_split", "reply.data.capture_id", "reply.data.timings", "reply.data.route.calls",
      "reply.data.route.models", "reply.data.route.escalated", "reply.data.deep_today_usd", "reply.data.deep_cap_usd",
    ],
    "controls.json": ["contexts", "defaults", "mapping.version"],
    "router_rules.json": [],
    "brief_morning.json": [],
    "brain_reminders.json": [],
    "triggers.json": [],
    "review_due.json": [],
    "review_asked.json": [],
    "phone_test.json": [],
    // The app writes this one (a log line's data), so it must match the example exactly.
    "phone_test_result.json": [],
    // The app writes this one, so it must match the example exactly.
    "logs_upload.json": [],
    "coach_sticker_reply.json": [],
    // Autocorrect (Round C finish): the card shows `heard`; the deep tier's spend is for Status.
    "command_reply_heard.json": [
      "data.capture_id", "data.timings", "data.route.calls", "data.route.models", "data.route.escalated",
      "data.deep_today_usd", "data.deep_cap_usd",
    ],
    "command_reply_heard_ask.json": ["data.timings"],
    "vocabulary.json": [],
  ]

  private static let replyExamples = [
    "command_reply_receipt.json", "command_reply_replayed.json", "command_reply_game.json",
    "command_reply_game_ended.json", "command_reply_ignored.json", "command_reply_forget.json",
    "command_reply_glance.json", "command_reply_find.json", "command_reply_note_already.json",
    "command_reply_coach.json", "command_reply_heard.json", "command_reply_heard_ask.json",
  ]
  private static let streamExamples = [
    "command_stream.ndjson", "command_stream_translate.ndjson", "command_stream_error.ndjson",
    "command_stream_deep.ndjson",
  ]

  // MARK: - Reading and comparing

  /// One example from the test bundle. XcodeGen copies the files in one by one, so they sit
  /// at the top of the bundle; a folder reference would keep them in "contract".
  private func example(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> Data {
    let bundle = Bundle(for: ContractTests.self)
    let stem = (name as NSString).deletingPathExtension
    let kind = (name as NSString).pathExtension
    let found =
      bundle.url(forResource: stem, withExtension: kind)
      ?? bundle.url(forResource: stem, withExtension: kind, subdirectory: "contract")
    let url = try XCTUnwrap(
      found, "\(name) is not in the test bundle; project.yml copies fixtures/contract into it", file: file, line: line)
    return try Data(contentsOf: url)
  }

  private static func tree(_ json: Data) throws -> Any {
    try JSONSerialization.jsonObject(with: json)
  }

  /// Every value in a JSON tree by its path: "data.budget.cap_usd", "rules[0].mode". An empty
  /// list or object counts as a value, so it is compared too.
  private static func leaves(_ value: Any, at path: String, into out: inout [String: Any]) {
    if let object = value as? [String: Any], !object.isEmpty {
      for (key, child) in object {
        leaves(child, at: path.isEmpty ? key : "\(path).\(key)", into: &out)
      }
    } else if let list = value as? [Any], !list.isEmpty {
      for (index, child) in list.enumerated() {
        leaves(child, at: "\(path)[\(index)]", into: &out)
      }
    } else {
      out[path] = value
    }
  }

  /// "data.cards[2].title" as "data.cards.title": the same field of every item in a list.
  private static func plain(_ path: String) -> String {
    path.replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression)
  }

  /// Whether two JSON values are the same. Numbers are compared as Doubles, so 15 and 15.0
  /// are equal, but true is not 1.
  private static func same(_ a: Any, _ b: Any) -> Bool {
    if a is NSNull || b is NSNull { return a is NSNull && b is NSNull }
    if let x = a as? String, let y = b as? String { return x == y }
    if let x = a as? NSNumber, let y = b as? NSNumber {
      let xIsBool = CFGetTypeID(x) == CFBooleanGetTypeID()
      let yIsBool = CFGetTypeID(y) == CFBooleanGetTypeID()
      if xIsBool || yIsBool { return xIsBool && yIsBool && x.boolValue == y.boolValue }
      let size = max(1, abs(x.doubleValue), abs(y.doubleValue))
      return abs(x.doubleValue - y.doubleValue) <= 1e-9 * size
    }
    // Only an empty list or object is ever a value here (see `leaves`).
    if let x = a as? [Any], let y = b as? [Any] { return x.isEmpty && y.isEmpty }
    if let x = a as? [String: Any], let y = b as? [String: Any] { return x.isEmpty && y.isEmpty }
    return false
  }

  /// Both directions for one message. `app` is what the app's type held after decoding,
  /// encoded again; `wire` is the example as it was sent.
  private func assertSameFields(
    app: Any, wire: Any, unread: [String], in name: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    var held: [String: Any] = [:]
    var sent: [String: Any] = [:]
    Self.leaves(app, at: "", into: &held)
    Self.leaves(wire, at: "", into: &sent)
    // One failure for a field, not one for each item of a list.
    var told: Set<String> = []
    for (path, value) in held.sorted(by: { $0.key < $1.key }) {
      let field = Self.plain(path)
      if let onWire = sent[path] {
        if !Self.same(value, onWire), told.insert(field).inserted {
          XCTFail("\(name): \(path) is \(onWire) in the message, but the app read \(value)", file: file, line: line)
        }
      } else if told.insert(field).inserted {
        XCTFail("\(name): the app reads \(field), which is not in the message", file: file, line: line)
      }
    }
    var used: Set<String> = []
    for (path, value) in sent.sorted(by: { $0.key < $1.key }) where held[path] == nil {
      let field = Self.plain(path)
      if let listed = unread.first(where: { field == $0 || field.hasPrefix($0 + ".") }) {
        used.insert(listed)
      } else if !(value is NSNull), told.insert(field).inserted {
        // A null is passed over: the app's optional field is nil either way.
        XCTFail(
          "\(name): the PC sends \(field), which the app does not read: add it to the app's type or to this "
            + "example's list in ContractTests.unread",
          file: file, line: line)
      }
    }
    for listed in unread where !used.contains(listed) {
      XCTFail(
        "\(name): \(listed) is in ContractTests.unread, but the PC no longer sends it or the app reads it now: "
          + "take it off the list",
        file: file, line: line)
    }
  }

  /// Decodes a command reply as `BackendClient.sendCommand` does, and compares it both ways.
  private func checkedReply(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> CommandReply {
    let json = try example(name, file: file, line: line)
    let reply = try JSONDecoder().decode(CommandReply.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(reply)), wire: try Self.tree(json), unread: Self.unread[name] ?? [],
      in: name, file: file, line: line)
    return reply
  }

  /// Parses a stream example line by line with `StreamEvent.parse`, as `streamCommand` does
  /// with the live stream, and compares each line both ways.
  private func checkedStream(_ name: String, file: StaticString = #filePath, line: UInt = #line) throws -> [StreamEvent] {
    let json = try example(name, file: file, line: line)
    let text = try XCTUnwrap(String(data: json, encoding: .utf8), "\(name) is not UTF-8", file: file, line: line)
    var events: [StreamEvent] = []
    for row in text.split(whereSeparator: { $0.isNewline }) {
      let sent = String(row)
      let place = "\(name), line \(events.count + 1)"
      let event = try XCTUnwrap(
        StreamEvent.parse(sent), "\(place): the app's stream parser does not take this line", file: file, line: line)
      var app: [String: Any]
      var unread: [String] = []
      switch event {
      case .sentence(let sentence):
        let fields = try Self.tree(JSONEncoder().encode(sentence)) as? [String: Any]
        app = try XCTUnwrap(fields, "\(place): a sentence is not a JSON object", file: file, line: line)
        app["event"] = "sentence"
      case .title(let title):
        app = ["event": "title", "text": title]
      case .done(let reply):
        let whole = try Self.tree(JSONEncoder().encode(reply))
        app = ["event": "done", "reply": whole]
        unread = Self.unread[name] ?? []
      case .failed(let detail):
        app = ["event": "error", "detail": detail]
      }
      assertSameFields(app: app, wire: try Self.tree(Data(sent.utf8)), unread: unread, in: place, file: file, line: line)
      events.append(event)
    }
    return events
  }

  // MARK: - Command replies (POST /v1/command)

  func testAReceiptReplyWithAudioCostAndBudget() throws {
    let reply = try checkedReply("command_reply_receipt.json")
    XCTAssertEqual(reply.speech, "$23.41 at Walmart, groceries. Saved.")
    XCTAssertEqual(reply.data.mode, "receipt")
    XCTAssertEqual(reply.data.saved, true)
    XCTAssertEqual(reply.data.route?.step, "smart")
    // The model policy's reason (Round C) reaches the card.
    XCTAssertEqual(reply.data.route?.reason, "reading a receipt")
    var card = HistoryItem(id: "r", transcript: "log this receipt", state: .done)
    card.apply(route: reply.data.route)
    XCTAssertEqual(card.routeReason, "reading a receipt")
    XCTAssertEqual(card.route, reply.data.route?.label)
    XCTAssertEqual(reply.data.budget?.cap_usd, 15)
    XCTAssertNotNil(reply.data.cost_usd)
    XCTAssertNotNil(reply.data.server_ms)
    XCTAssertEqual(reply.audio?.wav?.prefix(4), Data("RIFF".utf8), "The audio is a WAV file the app can play")
  }

  func testAReplySentAgainForTheSameID() throws {
    XCTAssertEqual(try checkedReply("command_reply_replayed.json").data.replayed, true)
  }

  func testAGameReplyThatWaitsForAnAnswer() throws {
    let reply = try checkedReply("command_reply_game.json")
    XCTAssertEqual(reply.data.awaiting_reply, true)
    XCTAssertEqual(reply.data.route?.step, "fast")
  }

  func testAReplyThatEndedAGame() throws {
    let reply = try checkedReply("command_reply_game_ended.json")
    XCTAssertEqual(reply.data.game_ended, true)
    XCTAssertEqual(reply.data.awaiting_reply, false)
    XCTAssertTrue(reply.speech.hasPrefix("Game ended."))
  }

  func testTheReplyToAFragmentThatWasIgnored() throws {
    let reply = try checkedReply("command_reply_ignored.json")
    XCTAssertEqual(reply.data.ignored, true)
    XCTAssertEqual(reply.speech, "")
    XCTAssertNil(reply.audio)
  }

  func testAForgetReplyNamesWhatWasDeleted() throws {
    let reply = try checkedReply("command_reply_forget.json")
    XCTAssertEqual(reply.data.forgot_id, "contract-spot-0001")
    XCTAssertEqual(reply.data.forgot_scope, "last")
  }

  func testAGlanceReplyWithCards() throws {
    let cards = try XCTUnwrap(try checkedReply("command_reply_glance.json").data.cards)
    XCTAssertEqual(cards.map { $0.type }, ["list", "map", "timer"])
    XCTAssertEqual(cards.first?.body, "Four steps")
    XCTAssertEqual(cards.first?.items?.count, 4)
    XCTAssertEqual(cards.dropFirst().first?.query, "chandlery near the harbour")
    XCTAssertEqual(cards.last?.seconds, 120)
  }

  /// Dec 19 phone test: a promise already on the list got only "Saved."
  func testASaveThatWhosePromiseIsAlreadyListedSaysSo() throws {
    let reply = try checkedReply("command_reply_note_already.json")
    XCTAssertEqual(reply.speech, "Saved. Already noted: Send the lab report (Priya).")
    XCTAssertEqual(reply.data.saved, true)
  }

  /// Round C's Visual Coach: its diagram is an image card loaded by ID like a photo, and the
  /// reply opens Glance by itself.
  func testACoachReplyBringsItsDiagramToGlance() throws {
    let reply = try checkedReply("command_reply_coach.json")
    let card = try XCTUnwrap(reply.data.cards?.first)
    XCTAssertEqual(card.type, "image")
    XCTAssertEqual(card.capture_id, "diagram-contract-coach-0001")
    XCTAssertTrue(GlanceDeck.opensItself(mode: reply.data.mode))
    XCTAssertFalse(GlanceDeck.opensItself(mode: "ask"))
  }

  func testAWhereIsReplyThatPointsAtAPhoto() throws {
    XCTAssertEqual(try checkedReply("command_reply_find.json").data.photo_capture_id, "contract-spot-0002")
  }

  // MARK: - The reply stream (POST /v1/command/stream)

  func testAStreamedReplySentenceBySentence() throws {
    let events = try checkedStream("command_stream.ndjson")
    guard events.count == 3, case .sentence(let first) = events[0], case .sentence(let second) = events[1],
      case .done(let reply) = events[2]
    else { return XCTFail("Expected two sentences and the whole reply, got \(events)") }
    XCTAssertEqual([first.index, second.index], [0, 1])
    XCTAssertEqual(first.text, "That's a monstera.")
    XCTAssertNotNil(first.audio?.wav)
    XCTAssertNotNil(first.server_ms)
    XCTAssertEqual(first.server_split?.keys.sorted(), ["model", "route", "voice"])
    XCTAssertEqual(reply.speech, "\(first.text) \(second.text)")
    XCTAssertEqual(reply.data.mode, "ask")
  }

  func testAStreamedTranslationNamesItsLanguage() throws {
    let events = try checkedStream("command_stream_translate.ndjson")
    guard events.count == 2, case .sentence(let sentence) = events[0], case .done(let reply) = events[1]
    else { return XCTFail("Expected one sentence and the whole reply, got \(events)") }
    XCTAssertEqual(sentence.lang, "es-ES")
    XCTAssertNil(sentence.audio, "The PC's voice is English; the phone says this one itself")
    XCTAssertEqual(reply.data.speech_lang, "es-ES")
  }

  /// Brain 2.0, the deep tier: "think hard" is answered with a warning first, then the answer,
  /// and the route names the deep step so the card can show what it cost.
  func testAStreamedDeepAnswerOpensWithAWarningThatItTakesABit() throws {
    let events = try checkedStream("command_stream_deep.ndjson")
    guard events.count == 5, case .sentence(let opening) = events[0], case .done(let reply) = events[4]
    else { return XCTFail("Expected an opening, a title, two sentences and the whole reply, got \(events)") }
    XCTAssertEqual(opening.text, "Thinking hard, this takes a bit.")
    XCTAssertEqual(events[1], .title("Comparing the monthly payments"), "shown while it thinks")
    XCTAssertNotNil(opening.audio?.wav, "said at once, before the model is asked")
    XCTAssertEqual(reply.data.mode, "deep")
    XCTAssertEqual(reply.data.route?.step, "deep")
    XCTAssertEqual(reply.data.route?.label, "Thought hard, Fable 5.2")
    XCTAssertFalse(reply.speech.hasPrefix("Thinking hard"), "the opening is not part of the answer")
    XCTAssertNotNil(reply.data.cost_usd, "the card shows what the answer cost")
  }

  func testAStreamThatFailsEndsWithAnErrorLine() throws {
    let events = try checkedStream("command_stream_error.ndjson")
    XCTAssertEqual(events, [StreamEvent.failed("The model client stopped unexpectedly.")])
  }

  /// Autocorrect: "thank card" was taken as "think hard", the card says so, and this command
  /// put the one before right, so that card is marked.
  func testAReplyToAMisheardCommandSaysWhatWasHeard() throws {
    let reply = try checkedReply("command_reply_heard.json")
    XCTAssertEqual(reply.data.heard, CommandReply.Info.Heard(said: "Thank card", meant: "think hard", how: "rule"))
    XCTAssertEqual(reply.data.corrects, "contract-heard-0001")
    var card = HistoryItem(id: "h", transcript: "Thank card about the lease", state: .done)
    card.apply(heard: reply.data.heard)
    XCTAssertEqual(card.heard, "Thank card → think hard")
  }

  /// A costly guess is asked about first, and the reply waits for the yes.
  func testACostlyGuessIsAskedAboutFirst() throws {
    let reply = try checkedReply("command_reply_heard_ask.json")
    XCTAssertEqual(reply.data.asking, true)
    XCTAssertEqual(reply.data.awaiting_reply, true)
    XCTAssertEqual(reply.speech, "Think hard about the lease?")
  }

  /// GET /v1/vocabulary: the recognisers get the Brain's names first, then the phrases.
  func testTheWordsTheRecognisersAreToldToExpect() throws {
    let json = try example("vocabulary.json")
    let words = try JSONDecoder().decode(Vocabulary.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(words)), wire: try Self.tree(json),
      unread: Self.unread["vocabulary.json"] ?? [], in: "vocabulary.json")
    XCTAssertEqual(words.hints.first, "Priya")
    XCTAssertTrue(words.hints.contains("save that"))
    XCTAssertLessThanOrEqual(words.hints.count, Vocabulary.most)
    XCTAssertFalse(words.version.isEmpty)
  }

  /// Every field of `CommandReply.Info` is set in at least one example. A field added to the
  /// app that the PC never sends (a misspelt name, say) fails here until an example has it.
  func testEveryFieldTheAppReadsFromAReplyIsInSomeExample() throws {
    var replies: [CommandReply] = []
    for name in Self.replyExamples {
      replies.append(try JSONDecoder().decode(CommandReply.self, from: try example(name)))
    }
    for name in Self.streamExamples {
      for event in try checkedStream(name) {
        if case .done(let reply) = event { replies.append(reply) }
      }
    }
    var fields: Set<String> = []
    var seen: Set<String> = []
    for reply in replies {
      fields.formUnion(Mirror(reflecting: reply.data).children.compactMap { $0.label })
      let encoded = try Self.tree(JSONEncoder().encode(reply.data)) as? [String: Any]
      seen.formUnion(try XCTUnwrap(encoded).keys)
    }
    XCTAssertGreaterThan(fields.count, 10, "Mirror names the fields of CommandReply.Info")
    XCTAssertEqual(
      fields.subtracting(seen).sorted(), [],
      "No example in fixtures/contract has these fields of CommandReply.Info; add one in "
        + "backend/tests/test_contract_fixtures.py")
  }

  // MARK: - Controls and photo rules

  func testTheControlsWithASavedMappingAndTheTuning() throws {
    let json = try example("controls.json")
    let controls = try JSONDecoder().decode(ControlsBundle.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(controls)), wire: try Self.tree(json),
      unread: Self.unread["controls.json"] ?? [], in: "controls.json")
    XCTAssertEqual(
      controls.mapping.binding("finger_2", .idle),
      ControlBinding(on: true, action: "say", text: "what am I looking at", photo: true))
    XCTAssertEqual(controls.mapping.hold_seconds, 0.6)
    XCTAssertNotNil(controls.mapping.updated_at)
    XCTAssertNotNil(controls.mapping.camera_seconds)
    XCTAssertEqual(controls.action("mode:ask")?.say, "What is this?")
    // Each action's short name for the pickers (Round B.3 Part C).
    XCTAssertEqual(controls.action("stop")?.short, "Stop")
    XCTAssertEqual(controls.action("mode:ask")?.short, "Ask")
    XCTAssertNotNil(controls.input("point")?.note)
    XCTAssertFalse(controls.conflicts.isEmpty)
    XCTAssertNotNil(controls.tuning, "The tuning comes with the controls")
  }

  /// The lens's "thinking hard" (Round B.3 Part C): the PC writes these phrases with its own
  /// verdict, so the phone's copy of the deep tier's rule (ThinkHard) can't drift from it.
  func testThinkHardAgreesWithThePCOnEveryPhrase() throws {
    struct Phrase: Decodable {
      let text: String
      let deep: Bool
    }
    let phrases = try JSONDecoder().decode([Phrase].self, from: try example("think_hard.json"))
    XCTAssertGreaterThan(phrases.count, 5)
    for phrase in phrases {
      XCTAssertEqual(ThinkHard.asked(phrase.text), phrase.deep, phrase.text)
    }
  }

  /// Brain 2.0, the commitment catcher: a promise caught in a saved note sits in the reminders
  /// list marked as one, with the person it was made to, next to an ordinary reminder.
  func testTheRemindersListMarksAPromise() throws {
    let json = try example("brain_reminders.json")
    let list = try JSONDecoder().decode(BrainReminders.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(list)), wire: try Self.tree(json),
      unread: Self.unread["brain_reminders.json"] ?? [], in: "brain_reminders.json")
    XCTAssertEqual(list.open.count, 3)
    XCTAssertEqual(list.open[0].promise, false)
    // A review's finding: a short title, and its reason for the line under it.
    XCTAssertEqual(list.open[2].text, "Save a spot for your passport")
    XCTAssertEqual(list.open[2].why, "You mentioned the top drawer.")
    XCTAssertNil(list.open[0].why)
    XCTAssertNil(list.open[0].promiseLabel)
    XCTAssertEqual(list.open[1].promiseLabel, "Promise to Priya")
    XCTAssertEqual(list.open[1].text, "Send the lab report (Priya)")
    // Story reminders: when, and in what words, each was made.
    XCTAssertEqual(list.open[0].story, "You asked today at 10:00 AM: \u{201C}remind me about the dentist form\u{201D}.")
    XCTAssertEqual(
      list.open[1].story,
      "You said that today at 10:00 AM, to Priya: \u{201C}I told Priya I'd send her the lab report\u{201D}.")
    XCTAssertNil(list.open[0].trigger, "an ordinary reminder waits for nothing")
    // The heads-up is what the nightly review found (the passport spot), never a promise.
    XCTAssertEqual(list.headsUp.map(\.text), ["Save a spot for your passport"])
    XCTAssertFalse(list.headsUp.contains { $0.promise == true }, "a promise is not something the nightly review found")
  }

  /// Brain 2.0, spaced review: the quiz that is due, and the PC's answer to "it was asked".
  func testTheQuizThatIsDueAndItsNextDate() throws {
    let json = try example("review_due.json")
    let due = try JSONDecoder().decode(ReviewDue.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(due)), wire: try Self.tree(json),
      unread: Self.unread["review_due.json"] ?? [], in: "review_due.json")
    XCTAssertEqual(due.waiting, 1)
    XCTAssertEqual(due.quiz?.question, "What's the wifi password at the cabin?")
    XCTAssertEqual(due.quiz?.answer, "trout42")
    XCTAssertEqual(due.quiz?.saved, "on Tuesday")
    let lines = try XCTUnwrap(due.quiz.map(SpacedReview.lines))
    XCTAssertEqual(lines.question, "Quick review. What's the wifi password at the cabin?")

    let askedJSON = try example("review_asked.json")
    let asked = try JSONDecoder().decode(ReviewAsked.self, from: askedJSON)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(asked)), wire: try Self.tree(askedJSON),
      unread: Self.unread["review_asked.json"] ?? [], in: "review_asked.json")
    XCTAssertTrue(asked.ok)
    XCTAssertEqual(asked.next, "in 3 days")
  }

  /// Round B.3: Status > Phone test's steps.
  func testThePhoneTestSteps() throws {
    let json = try example("phone_test.json")
    let plan = try JSONDecoder().decode(PhoneTestPlan.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(plan)), wire: try Self.tree(json),
      unread: Self.unread["phone_test.json"] ?? [], in: "phone_test.json")
    XCTAssertEqual(plan.round, "Round B.3")
    XCTAssertEqual(plan.steps.map(\.n), [1, 2])
  }

  /// Round B.3: a phone-test answer, as the app logs it and `sidekick report --test` reads it.
  @MainActor
  func testAPhoneTestAnswerIsLoggedAsTheExampleSays() throws {
    let json = try example("phone_test_result.json")
    let made = PhoneTest.logData(round: "Round B.3", step: 2, answer: .fail, note: " said it once ")
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(made)), wire: try Self.tree(json),
      unread: Self.unread["phone_test_result.json"] ?? [], in: "phone_test_result.json")
    XCTAssertEqual(made, try JSONDecoder().decode([String: String].self, from: json))
  }

  /// Brain 2.0, "next time" triggers: what the phone watches for, with the words to say.
  func testTheTriggersThePhoneWatchesFor() throws {
    let json = try example("triggers.json")
    let list = try JSONDecoder().decode(TriggerList.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(list)), wire: try Self.tree(json),
      unread: Self.unread["triggers.json"] ?? [], in: "triggers.json")
    XCTAssertEqual(list.triggers.map(\.kind), ["place", "object"])
    XCTAssertEqual(list.triggers[0].value, "Costco")
    XCTAssertEqual(list.triggers[0].say, "You're at Costco: Buy batteries.")
    XCTAssertEqual(list.triggers[1].say, "There's a bicycle: Pump the tires.")
    XCTAssertTrue(TriggerWatcher.matches(list.triggers[1].value, labels: ["bicycle"]))
  }

  func testACubeSquareFixedOnGlance() throws {
    let json = try example("coach_sticker_reply.json")
    let reply = try JSONDecoder().decode(StickerFixReply.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(reply)), wire: try Self.tree(json),
      unread: Self.unread["coach_sticker_reply.json"] ?? [], in: "coach_sticker_reply.json")
    let card = try XCTUnwrap(reply.cards.first)
    XCTAssertEqual(card.stickers?.count, 54)
    XCTAssertEqual(card.capture_id, "diagram-fix-contract")
    // The PC numbers squares as the app does: the front's first square is number 18.
    XCTAssertEqual(CubeFix.index(face: "F", square: 0), 18)
    XCTAssertEqual(CubeFix.index(face: "B", square: 8), 53)
    XCTAssertEqual(CubeFix.next(after: "green"), "white")
    XCTAssertFalse(CubeFix.canFix(square: 4))
    // A refusal shows the PC's reason; anything else says the PC couldn't be reached.
    XCTAssertEqual(
      CubeFix.problem(BackendError.rejected(409, #"{"detail":"No cube is being scanned."}"#)),
      "No cube is being scanned.")
    XCTAssertTrue(CubeFix.problem(BackendError.unreachable("off")).hasPrefix("Couldn't reach"))
  }

  func testTheMorningBrief() throws {
    let json = try example("brief_morning.json")
    let brief = try JSONDecoder().decode(MorningBriefReply.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(brief)), wire: try Self.tree(json),
      unread: Self.unread["brief_morning.json"] ?? [], in: "brief_morning.json")
    XCTAssertTrue(brief.speech.hasPrefix("Good morning. It's Friday, December 18."))
    XCTAssertEqual(brief.cards.first?.type, "brief")
    XCTAssertEqual(brief.cards.first?.lines?.count, 2)
    XCTAssertEqual(MorningBrief.display(brief), "Today: water the fern.\nNext up: renew the passport on Monday.")
  }

  func testThePhotoRules() throws {
    let json = try example("router_rules.json")
    let rules = try JSONDecoder().decode(PhotoRules.self, from: json)
    assertSameFields(
      app: try Self.tree(JSONEncoder().encode(rules)), wire: try Self.tree(json),
      unread: Self.unread["router_rules.json"] ?? [], in: "router_rules.json")
    XCTAssertEqual(rules.rules.map(\.mode), ["receipt", "games", "deep", "deep", "deep"])
    XCTAssertFalse(rules.visual.isEmpty)
  }

  /// The deep tier's rule, exactly as the PC sends it: a photo only when the question is about
  /// what is in view, or when the phrase stands alone. Its `no_photo` is a lookahead, which the
  /// phone's regex engine must take as the PC's does (Dec 18: "think hard about whether..."
  /// took a 56 KB photo it never used).
  func testThinkHardTakesAPhotoOnlyForAQuestionAboutWhatIsInView() throws {
    var rules = try JSONDecoder().decode(PhotoRules.self, from: try example("router_rules.json"))
    rules.rules = rules.rules.filter { $0.mode == "deep" }
    XCTAssertEqual(
      rules.rules.count, 3, "think hard anywhere, the recogniser's versions at the start, and \"think card\" (Round C)")
    XCTAssertEqual(rules.plan(for: "think hard about whether I should refinance"), PhotoRules.Plan.none)
    XCTAssertEqual(rules.plan(for: "Thank hard about whether I should take the job"), PhotoRules.Plan.none)
    XCTAssertEqual(rules.plan(for: "Think hard about whether I should buy it"), PhotoRules.Plan.none)
    XCTAssertEqual(rules.plan(for: "think hard about this contract"), .photo(maxSide: nil))
    XCTAssertEqual(rules.plan(for: "think hard about what I'm looking at"), .photo(maxSide: nil))
    XCTAssertEqual(rules.plan(for: "think hard"), .photo(maxSide: nil))
    XCTAssertEqual(rules.plan(for: "Sidekick, think hard."), .photo(maxSide: nil))
    XCTAssertNil(rules.mode(for: "I find these things hard to read"))
  }

  // MARK: - Phone to PC: the log upload (POST /v1/logs)

  /// The other direction: the example is what the PC's test posts to the real endpoint, and
  /// `sendLogs` must put exactly that on the wire for the same entries.
  func testTheLogUploadIsExactlyTheExample() async throws {
    let json = try example("logs_upload.json")
    let batch = try JSONDecoder().decode([String: [LogEntry]].self, from: json)
    let entries = try XCTUnwrap(batch["entries"])
    XCTAssertEqual(entries.count, 3)

    let setup = URLSessionConfiguration.ephemeral
    setup.protocolClasses = [UploadCatcher.self]
    UploadCatcher.caught = nil
    let session = URLSession(configuration: setup)
    defer { session.invalidateAndCancel() }
    let config = try XCTUnwrap(BackendConfig.parse(url: "https://pc.example.ts.net", token: "contract-test"))
    try await BackendClient(config: config, session: session).sendLogs(entries)

    let request = try XCTUnwrap(UploadCatcher.caught, "sendLogs made no request")
    XCTAssertEqual(request.path, "/v1/logs")
    XCTAssertEqual(request.method, "POST")
    assertSameFields(
      app: try Self.tree(request.body), wire: try Self.tree(json), unread: Self.unread["logs_upload.json"] ?? [],
      in: "logs_upload.json")
  }
}

/// Stands in for the PC in the log upload test: keeps the request the app made and answers 200.
private final class UploadCatcher: URLProtocol {
  struct Request {
    var path: String?
    var method: String?
    var body: Data
  }

  /// Written while the request is handled, read by the test once `sendLogs` has returned.
  nonisolated(unsafe) static var caught: Request?

  override class func canInit(with request: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    // URLSession hands a URLProtocol the body as a stream, not as `httpBody`.
    var body = request.httpBody ?? Data()
    if let stream = request.httpBodyStream {
      let size = 4096
      var buffer = [UInt8](repeating: 0, count: size)
      stream.open()
      while true {
        let count = stream.read(&buffer, maxLength: size)
        if count <= 0 { break }
        body.append(contentsOf: buffer.prefix(count))
      }
      stream.close()
    }
    UploadCatcher.caught = Request(path: request.url?.path, method: request.httpMethod, body: body)
    guard let url = request.url,
      let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)
    else {
      client?.urlProtocol(self, didFailWithError: URLError(.badURL))
      return
    }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: Data(#"{"stored": 3}"#.utf8))
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}
