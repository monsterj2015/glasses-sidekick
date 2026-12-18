import UIKit
import XCTest

@testable import Sidekick

/// Round A.2: the switches the glasses check restores, log lines with different data, the
/// signing profile's Team ID, the release variant's callback, and the check's mock buttons.
final class RoundA2Tests: XCTestCase {
  // MARK: - The check's switches

  func testBothSwitchesTheCheckTurnedOnGoBackOff() {
    let during = FeatureFlags(inputs: true, headGestures: true, pocketMode: true)
    let after = GlassesCheck.restored(during, turnedOn: ["inputs", "head"])
    XCTAssertFalse(after.inputs)
    XCTAssertFalse(after.headGestures)
    XCTAssertTrue(after.pocketMode, "Other switches are left alone")
  }

  func testASwitchThatWasAlreadyOnStaysOn() {
    let during = FeatureFlags(inputs: true, headGestures: true)
    let after = GlassesCheck.restored(during, turnedOn: ["head"])
    XCTAssertTrue(after.inputs, "Glasses buttons were on before the check")
    XCTAssertFalse(after.headGestures)
  }

  // MARK: - Log lines

  func testTwoFlagsLinesWithDifferentSwitchesAreNotMerged() {
    let first = RepeatGate.key("info", "controls", "flags", "", ["inputs": "false", "head": "true"])
    let second = RepeatGate.key("info", "controls", "flags", "", ["inputs": "false", "head": "false"])
    XCTAssertNotEqual(first, second)
    var gate = RepeatGate()
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    XCTAssertTrue(gate.admit(first, now: t0).log)
    XCTAssertTrue(gate.admit(second, now: t0.addingTimeInterval(0.1)).log, "The second line is logged, not counted")
  }

  func testTheSameDataInAnyOrderIsTheSameLine() {
    XCTAssertEqual(
      RepeatGate.key("info", "a", "b", "", ["x": "1", "y": "2"]),
      RepeatGate.key("info", "a", "b", "", ["y": "2", "x": "1"]))
  }

  // MARK: - Signing profile

  private func profile(_ body: String) -> Data {
    // A provisioning profile is a signed blob with an XML plist inside; junk on both sides.
    var data = Data([0x30, 0x82, 0x01, 0x02])
    data.append(Data("""
      <?xml version="1.0" encoding="UTF-8"?>
      <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
      <plist version="1.0"><dict>\(body)</dict></plist>
      """.utf8))
    data.append(Data([0x00, 0xA0, 0x82]))
    return data
  }

  func testTheTeamIDComesFromTheProfile() {
    let data = profile("<key>TeamIdentifier</key><array><string>ABCDE12345</string></array>")
    XCTAssertEqual(SigningInfo.teamID(fromProfile: data), "ABCDE12345")
  }

  func testTheTeamIDFallsBackToTheApplicationIdentifier() {
    let data = profile(
      "<key>Entitlements</key><dict><key>application-identifier</key><string>ZYXWV98765.com.example.app</string></dict>")
    XCTAssertEqual(SigningInfo.teamID(fromProfile: data), "ZYXWV98765")
  }

  func testNoProfileNoTeamID() {
    XCTAssertNil(SigningInfo.teamID(fromProfile: Data("not a profile".utf8)))
  }

  // MARK: - Release variant callback

  func testTheRedirectedCallbackIsRebuiltAsTheHTTPSAddress() {
    let link = "https://example.github.io/glasses-sidekick/meta/"
    let came = URL(string: "sidekick://meta/?metaWearablesAction=register&state=abc%20d")!
    XCTAssertEqual(
      SigningInfo.httpsCallback(for: came, appLink: link)?.absoluteString,
      "https://example.github.io/glasses-sidekick/meta/?metaWearablesAction=register&state=abc%20d")
    let deeper = URL(string: "sidekick://meta/callback/x?a=1")!
    XCTAssertEqual(
      SigningInfo.httpsCallback(for: deeper, appLink: link)?.absoluteString,
      "https://example.github.io/glasses-sidekick/meta/callback/x?a=1")
  }

  func testAnEncodedPathSurvivesTheRebuild() {
    let came = URL(string: "sidekick://meta/a%20b?x=1")!
    XCTAssertEqual(
      SigningInfo.httpsCallback(for: came, appLink: "https://example.github.io/glasses-sidekick/meta/")?.absoluteString,
      "https://example.github.io/glasses-sidekick/meta/a%20b?x=1")
  }

  func testTheDeveloperModeBuildLeavesTheURLAlone() {
    let came = URL(string: "sidekick://meta/?metaWearablesAction=register")!
    XCTAssertNil(SigningInfo.httpsCallback(for: came, appLink: "sidekick://"))
    XCTAssertNil(SigningInfo.httpsCallback(for: URL(string: "sidekick://other?a=1")!, appLink: "https://x.io/meta/"))
  }

  // MARK: - Tuning from the PC

  func testTheBuiltInTuningMatchesTheOldFixedNumbers() {
    let tuning = Tuning()
    XCTAssertEqual(tuning.end_silence_s, 1.0)
    XCTAssertEqual([tuning.hold_quiet_s, tuning.hold_min_s, tuning.hold_max_s], [0.3, 0.4, 1.2])
    XCTAssertEqual(tuning.wake_alone_s, 6.0)
    XCTAssertEqual(tuning.fragment_min_words, 3)
    XCTAssertEqual(tuning.pc_voice_wait_s, 0.8)
    XCTAssertEqual(tuning.mic_retry_s, [1, 5, 15, 30])
    XCTAssertEqual(tuning.earcon_gain, 1.0)
  }

  func testThePCsTuningIsReadFromTheControlsAnswer() throws {
    let json = """
      {"inputs": [], "actions": [], "conflicts": [],
       "mapping": {"bindings": {}, "hold_seconds": 1.0},
       "tuning": {"end_silence_s": 1.4, "hold_quiet_s": 0.25, "hold_min_s": 0.5, "hold_max_s": 1.5,
                  "wake_alone_s": 8, "fragment_min_words": 2, "short_commands": ["Go!", "what's up"],
                  "pc_voice_wait_s": 0.6, "mic_retry_s": [2, 4.5], "earcon_gain": 1.5,
                  "quick_ask_max_words": 12, "something_new": true}}
      """
    let tuning = try XCTUnwrap(try JSONDecoder().decode(TuningOnly.self, from: Data(json.utf8)).tuning)
    XCTAssertEqual(tuning.end_silence_s, 1.4)
    XCTAssertEqual(tuning.hold_max_s, 1.5)
    XCTAssertEqual(tuning.wake_alone_s, 8)
    XCTAssertEqual(tuning.fragment_min_words, 2)
    XCTAssertEqual(tuning.short_commands, ["Go!", "what's up"])
    XCTAssertEqual(tuning.mic_retry_s, [2, 4.5])
    XCTAssertEqual(tuning.earcon_gain, 1.5)
  }

  /// Only the tuning block of a controls answer, so the test does not depend on the mapping's shape.
  private struct TuningOnly: Decodable { var tuning: Tuning? }

  func testMissingOrSillyValuesKeepTheBuiltInOnes() throws {
    let json = #"{"end_silence_s": -1, "fragment_min_words": 99, "mic_retry_s": [], "short_commands": [], "earcon_gain": "loud"}"#
    let tuning = try JSONDecoder().decode(Tuning.self, from: Data(json.utf8))
    XCTAssertEqual(tuning, Tuning(), "Out of range, empty or the wrong type: the built-in values")
    let older = try JSONDecoder().decode(Tuning.self, from: Data("{}".utf8))
    XCTAssertEqual(older, Tuning(), "A PC that sends nothing")
  }

  func testThePhoneKeepsTheLastValuesItGot() throws {
    let store = try XCTUnwrap(UserDefaults(suiteName: "RoundA2Tests.tuning"))
    store.removePersistentDomain(forName: "RoundA2Tests.tuning")
    XCTAssertEqual(TuningStore.load(from: store), Tuning(), "Built in until the PC has sent some")
    var fromPC = Tuning()
    fromPC.end_silence_s = 1.6
    fromPC.short_commands = ["lights"]
    TuningStore.keep(fromPC, at: Date(), in: store)
    XCTAssertEqual(TuningStore.load(from: store), fromPC, "The PC's values, with the PC out of reach")
    store.removePersistentDomain(forName: "RoundA2Tests.tuning")
  }

  func testTheFragmentRuleFollowsTheTuning() {
    var tuning = Tuning()
    XCTAssertTrue(ListeningRules.isFragment("lights", awaitingAnswer: false, tuning: tuning))
    tuning.short_commands.append("Lights!")
    XCTAssertFalse(ListeningRules.isFragment("lights", awaitingAnswer: false, tuning: tuning))
    XCTAssertTrue(ListeningRules.isFragment("hello there", awaitingAnswer: false, tuning: tuning))
    tuning.fragment_min_words = 2
    XCTAssertFalse(ListeningRules.isFragment("hello there", awaitingAnswer: false, tuning: tuning))
  }

  // MARK: - Mock buttons on the check's steps

  func testEachStepThatWaitsForAnInputHasMockButtons() {
    XCTAssertEqual(CheckStep.mockInputs(for: "capture_button").map(\.input), ["capture_short"])
    XCTAssertEqual(CheckStep.mockInputs(for: "touchpad").map(\.input), ["touch_double", "swipe_up"])
    XCTAssertEqual(CheckStep.mockInputs(for: "motion").map(\.input), ["nod"])
    XCTAssertEqual(CheckStep.mockInputs(for: "hey_meta").map(\.input), ["hey_meta"])
    XCTAssertTrue(CheckStep.mockInputs(for: "photo").isEmpty)
    XCTAssertEqual(CheckStep.all.last?.id, "hey_meta")
  }

  // MARK: - What the wearer hears when the camera gives up

  private func failure(_ text: String) -> NSError {
    NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: text])
  }

  func testAStartThatTimedOutTwiceSaysTheCameraDidNotStart() {
    XCTAssertEqual(
      GlassesCamera.gaveUpText(failure("The glasses took too long to answer."), startTimedOut: true),
      "The glasses camera didn't start. The glasses took too long to answer.")
    XCTAssertEqual(
      GlassesCamera.gaveUpText(nil, startTimedOut: true),
      "The glasses camera didn't start. The glasses took too long to answer.")
  }

  func testACameraThatStoppedAndDidNotComeBackSaysWhy() {
    XCTAssertEqual(
      GlassesCamera.gaveUpText(failure("The glasses were folded."), startTimedOut: false),
      "The glasses stopped the camera and it didn't start again. The glasses were folded.")
  }

  func testACameraStoppedTwiceIsLeftOff() {
    XCTAssertTrue(
      GlassesCamera.gaveUpText(nil, startTimedOut: false).hasPrefix("The glasses stopped the camera twice"))
  }

  /// Face blur on a background thread gives the same photo as on the main thread, and still
  /// refuses one it can't read, so nothing unchecked can be sent.
  @MainActor
  func testFaceBlurOffTheMainThreadGivesTheSamePhoto() async throws {
    let size = CGSize(width: 800, height: 600)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let plain = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
      UIColor.white.setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
    }
    let png = try XCTUnwrap(plain.pngData())
    let here = try FaceBlur.process(png)
    let there = try await FaceBlur.processOffMain(png)
    XCTAssertEqual(there.faces, here.faces)
    XCTAssertEqual(UIImage(data: there.jpeg)?.size, UIImage(data: here.jpeg)?.size)
    do {
      _ = try await FaceBlur.processOffMain(Data("not an image".utf8))
      XCTFail("A photo that can't be read must be refused")
    } catch FaceBlur.BlurError.unreadable {
    } catch {
      XCTFail("Expected the unreadable-photo error, got \(error)")
    }
  }

  /// The glasses check skips a question after 20 seconds; in UI tests it waits 120.
  func testTheCheckWaitsLongerForAnAnswerInUITests() {
    XCTAssertEqual(GlassesCheck.offerWait(uiTesting: false), 20)
    XCTAssertEqual(GlassesCheck.offerWait(uiTesting: true), 120)
    XCTAssertEqual(GlassesCheck.inputWait(uiTesting: false), 15)
    XCTAssertEqual(GlassesCheck.inputWait(uiTesting: true), 45)
  }
}
