import XCTest

@testable import Sidekick

/// Round B.3 Part C, items 4 and 5: plain words on screen, raw values in the logs.
final class DisplayNamesTests: XCTestCase {
  func testVoicesAreNamedOnce() {
    XCTAssertEqual(DisplayNames.voice("Lee (Premium)"), "Lee")
    XCTAssertEqual(DisplayNames.voice("Samantha"), "Samantha")
    // Dec 19: the offline voice row read "Lee (Premium) (Premium)".
    XCTAssertEqual(DisplayNames.voice("Lee (Premium) (Premium)"), "Lee")
    XCTAssertEqual(DisplayNames.voice("Fred (standard)"), "Fred")
    let lee = LocalVoice(id: "lee", name: "Lee (Premium)", language: "en-US", quality: 2)
    XCTAssertEqual(DisplayNames.automaticVoice(lee), "Automatic: Lee")
    XCTAssertEqual(DisplayNames.automaticVoice(nil), "Automatic")
  }

  func testTwoVoicesWithOneNameSayTheirQuality() {
    let voices = [
      LocalVoice(id: "a", name: "Ava (Premium)", language: "en-US", quality: 2),
      LocalVoice(id: "b", name: "Ava (Enhanced)", language: "en-US", quality: 1),
      LocalVoice(id: "c", name: "Lee", language: "en-US", quality: 0),
    ]
    XCTAssertEqual(
      DisplayNames.voiceTitles(voices), ["a": "Ava \u{00B7} Premium", "b": "Ava \u{00B7} Enhanced", "c": "Lee"])
    // The same name and quality in two languages: the language tells them apart.
    let eddies = [
      LocalVoice(id: "gb", name: "Eddy", language: "en-GB", quality: 0),
      LocalVoice(id: "us", name: "Eddy", language: "en-US", quality: 0),
    ]
    XCTAssertEqual(DisplayNames.voiceTitles(eddies), ["gb": "Eddy \u{00B7} en-GB", "us": "Eddy \u{00B7} en-US"])
  }

  func testInternalsAreSaidInPlainWords() {
    XCTAssertEqual(DisplayNames.automaticEffects(now: .full), "Automatic \u{00B7} Full")
    XCTAssertEqual(DisplayNames.recogniser("SpeechAnalyzer"), "Apple (new)")
    XCTAssertEqual(DisplayNames.photoPath("stream"), "From video")
    XCTAssertEqual(DisplayNames.photoPath("high-quality"), "Photo mode")
    XCTAssertEqual(DisplayNames.input("touch_double"), "Double tap")
    XCTAssertEqual(DisplayNames.input("some_new_input"), "Some new input")
  }

  func testTheGlassesAreNamedOnce() {
    XCTAssertEqual(
      DisplayNames.glasses(name: "Simulated Ray-Ban Meta #1", model: "Ray-Ban Meta"), "Ray-Ban Meta (simulated)")
    XCTAssertEqual(DisplayNames.glasses(name: "Ray-Ban Meta 0F3A", model: "Ray-Ban Meta"), "Ray-Ban Meta 0F3A")
    XCTAssertEqual(DisplayNames.glasses(name: "", model: "Ray-Ban Meta"), "Ray-Ban Meta")
  }

  /// The Dec 18 bug: Status said "Microphone: collans pods (glasses, hands-free)". Before the
  /// fix every hands-free microphone was called the glasses.
  func testOnlyMetasGlassesAreCalledGlasses() {
    XCTAssertEqual(DisplayNames.microphone(name: "collans pods", handsFree: true), "collans pods (hands-free)")
    XCTAssertEqual(
      DisplayNames.microphone(name: "Ray-Ban Meta 0F3A", handsFree: true), "Ray-Ban Meta 0F3A (glasses, hands-free)")
    XCTAssertEqual(DisplayNames.microphone(name: "iPhone Microphone", handsFree: false), "iPhone Microphone")
    XCTAssertEqual(DisplayNames.microphone(name: nil, handsFree: false), "No microphone")
  }

  /// Round B.3 Part C, item 8: Status said "Today $0.0756".
  func testMoneyAlwaysHasTwoDecimals() {
    XCTAssertEqual(DisplayNames.money(0.0756), "$0.08")
    XCTAssertEqual(DisplayNames.money(0), "$0.00")
    XCTAssertEqual(DisplayNames.money(0.0031), "<$0.01")
    XCTAssertEqual(DisplayNames.money(12.5), "$12.50")
  }

  /// Round B.3 Part C, item 8: one stacked bar per command, all to one scale.
  func testASpeedBarHasItsPartsInOrderAndOneScale() {
    let at = Date(timeIntervalSince1970: 0)
    let quick = LatencyRecord(
      id: "a", at: at, kind: "photo", capture: 400, upload: 300, server: 1200, firstAudio: 200, total: 2100)
    let slow = LatencyRecord(id: "b", at: at, kind: "voice", capture: 0, server: 3000, total: 3300)
    XCTAssertEqual(SpeedBars.parts(quick).map(\.kind), [.photo, .upload, .pc, .sound])
    XCTAssertEqual(SpeedBars.parts(slow).map(\.kind), [.pc], "A part that took nothing has no segment")
    XCTAssertEqual(SpeedBars.scale([quick, slow]), 3300)
    XCTAssertEqual(SpeedBars.scale([]), 1)
    XCTAssertEqual(SpeedBars.spoken(quick), "Photo 0.4 s, Upload 0.3 s, PC 1.2 s, Sound 0.2 s. Total 2.1 s")
  }

  /// Round B.3 Part C, item 12: folded, "Details" and the glasses check each say one line.
  func testFoldedSummariesSayAllGoodOrTheOneThing() {
    XCTAssertEqual(StatusView.detailsLine(queued: 0, lastError: nil).text, "All good")
    XCTAssertEqual(StatusView.detailsLine(queued: 2, lastError: nil).text, "2 waiting to send")
    XCTAssertEqual(StatusView.detailsLine(queued: 2, lastError: "Timed out").text, "Last error: Timed out")
    let passed = CheckStep(id: "photo", title: "Photo", ask: "", result: .pass)
    let skipped = CheckStep(id: "speaker", title: "Speaker", ask: "", result: .skipped)
    XCTAssertTrue(GlassesCheckCard.allPassed([passed], finished: true))
    XCTAssertFalse(GlassesCheckCard.allPassed([passed, skipped], finished: true))
    XCTAssertFalse(GlassesCheckCard.allPassed([passed], finished: false))
  }

  /// Round B.3 Part C, item 9: a reminder due Dec 16, seen on Dec 19, said "Due soon".
  func testAPastDueDateIsOverdueInItsOwnSection() throws {
    let list = """
      {"open": [
        {"id": 1, "text": "Retake the stained receipt photo", "why": "The total can't be read.",
         "due": "2026-12-16", "due_words": "3 days ago", "days_left": -3, "found": true, "done": false},
        {"id": 2, "text": "Return the Best Buy headphones", "due": "2026-12-21", "due_words": "on Monday",
         "days_left": 2, "found": true, "done": false}],
       "done": []}
      """
    let reminders = try JSONDecoder().decode(BrainReminders.self, from: Data(list.utf8))
    XCTAssertEqual(reminders.open(in: .overdue).map(\.id), [1])
    XCTAssertEqual(reminders.open(in: .soon).map(\.id), [2])
    XCTAssertEqual(BrainReminders.Group.allCases.first, .overdue, "Overdue is listed first")
    let overdue = try XCTUnwrap(BrainReminders.dueLine(reminders.open[0]))
    XCTAssertEqual(overdue.text, "Overdue \u{00B7} Dec 16")
    XCTAssertTrue(overdue.warn)
    XCTAssertEqual(BrainReminders.dueLine(reminders.open[1])?.text, "Due on Monday")
    XCTAssertEqual(reminders.open[0].why, "The total can't be read.")
  }

  /// Round B.3 Part C, items 10 and 11: each kind has its own colour and icon; "deep" reads
  /// "Thought hard"; every quick chip has an icon.
  func testKindsTagsAndChipsLookAlikeEverywhere() {
    XCTAssertEqual(ItemKind(mode: "find"), .spot)
    XCTAssertEqual(ItemKind(mode: "brain"), .reminder)
    XCTAssertEqual(ItemKind(mode: "ask"), .other)
    XCTAssertEqual(Set(ItemKind.allCases.map(\.symbol)).count, ItemKind.allCases.count, "Each kind has its own icon")
    XCTAssertEqual(ModeTag.title(for: "deep"), "Thought hard")
    XCTAssertEqual(ModeTag.title(for: "receipt"), "Receipt")
    XCTAssertEqual(QuickChip.defaults.map(\.symbol).filter { $0 == "camera" || $0 == "text.bubble" }, [])
    XCTAssertEqual(QuickChip(title: "Mine", say: "how tall is this", photo: true).symbol, "camera")
  }
}
