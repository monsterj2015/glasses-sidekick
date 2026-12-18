import AVFoundation
import XCTest

@testable import Sidekick

/// The four follow-ups from the Round B part 1 phone test (build 50383390261).
final class RoundBFollowUpTests: XCTestCase {
  // MARK: - 1. The first hold after the app comes to the front

  private let warm = HoldCatchUp(quiet: 0.3, least: 0.4, most: 1.2)

  func testAColdRecogniserGetsALongerRuleAndAWarmOneIsLeftAlone() {
    XCTAssertEqual(warm.cold(startedAgo: 30, canFinalize: true), warm)
    XCTAssertEqual(warm.cold(startedAgo: 10, canFinalize: true), warm, "Ten seconds is warm")
    // SpeechAnalyzer, just started: the quiet, least and most raised, and its final words end the wait.
    let analyzer = warm.cold(startedAgo: 3, canFinalize: true)
    XCTAssertEqual(analyzer, HoldCatchUp(quiet: 1.2, least: 0.8, most: 2.5, waitsForFinal: true))
    // The older recogniser has no finalize: the raised stillness rule alone.
    let older = warm.cold(startedAgo: 3, canFinalize: false)
    XCTAssertEqual(older, HoldCatchUp(quiet: 1.2, least: 0.8, most: 2.5, waitsForFinal: false))
    // Tuning already longer than the cold values stays.
    let long = HoldCatchUp(quiet: 1.5, least: 1.0, most: 3.0)
    XCTAssertEqual(long.cold(startedAgo: 1, canFinalize: false), long)
  }

  /// The Dec 18 timeline, as the cold recogniser gives it: a partial result 0.5 s after the
  /// release, the final words at 1.6 s. The warm rule ended at 0.4 s and the command was cut.
  func testAColdHoldWaitsForTheFinalWordsWhereTheWarmRuleCutThem() {
    XCTAssertEqual(warm.ends(updates: [0.5], finalAt: 1.6), 0.4, accuracy: 0.001)
    let cold = warm.cold(startedAgo: 2, canFinalize: true)
    XCTAssertEqual(cold.ends(updates: [0.5], finalAt: 1.6), 1.6, accuracy: 0.001)
    XCTAssertEqual(cold.ends(updates: [0.5, 1.6], finalAt: 1.7), 1.7, accuracy: 0.001)
    // No final: the words standing still for 1.2 s ends the wait (a hold released a beat after
    // the last word gets a final for audio before the release, which does not count).
    XCTAssertEqual(cold.ends(updates: []), 1.2, accuracy: 0.001)
    XCTAssertEqual(cold.ends(updates: [0.3, 0.9]), 2.1, accuracy: 0.001)
    // Partial results keep coming: the cap.
    XCTAssertEqual(cold.ends(updates: [0.5, 1.0, 1.5, 2.0]), 2.5, accuracy: 0.001)
    // A warm hold ignores finals: one for an earlier part of the speech would cut the last word.
    XCTAssertEqual(warm.ends(updates: [], finalAt: 0.2), 0.4, accuracy: 0.001)
    // The older recogniser, cold: the raised stillness rule.
    let older = warm.cold(startedAgo: 2, canFinalize: false)
    XCTAssertEqual(older.ends(updates: []), 1.2, accuracy: 0.001)
    XCTAssertEqual(older.ends(updates: [0.7]), 1.9, accuracy: 0.001)
    XCTAssertEqual(older.ends(updates: [0.7], finalAt: 0.8), 1.9, accuracy: 0.001, "No finalize, no early end")
  }

  func testAFinalCountsOnlyWhenItCameAfterTheReleaseForAudioUpToIt() {
    let released = Date(timeIntervalSince1970: 1_000)
    let releaseClock = 50.0
    XCTAssertTrue(HoldCatchUp.finalCovers(end: 50.0, at: released, releaseClock: releaseClock, released: released))
    XCTAssertTrue(HoldCatchUp.finalCovers(end: 49.2, at: released.addingTimeInterval(0.3), releaseClock: releaseClock, released: released))
    // A final from before the release says nothing about the words still on their way.
    XCTAssertFalse(HoldCatchUp.finalCovers(end: 50.0, at: released.addingTimeInterval(-0.1), releaseClock: releaseClock, released: released))
    // A final for audio well before the release leaves the end of the hold open.
    XCTAssertFalse(HoldCatchUp.finalCovers(end: 48.5, at: released.addingTimeInterval(0.3), releaseClock: releaseClock, released: released))
  }

  func testTheTalkButtonsRecogniserIsGivenLongerToSettleWhileNew() {
    XCTAssertEqual(HoldCatchUp.settleWait(startedAgo: 1), 2.0)
    XCTAssertEqual(HoldCatchUp.settleWait(startedAgo: 60), 0.7)
    XCTAssertTrue(HoldCatchUp.isCold(startedAgo: 9.9))
    XCTAssertFalse(HoldCatchUp.isCold(startedAgo: 10))
  }

  // MARK: - 2. The check's microphone and speaker steps name the device

  private func port(_ type: AVAudioSession.Port, _ name: String) -> RouteCheck.Port {
    RouteCheck.Port(type: type, name: name)
  }

  func testOnlyMetasGlassesPassTheMicrophoneStep() {
    XCTAssertTrue(RouteCheck.isGlasses("Ray-Ban Meta Wayfarer"))
    XCTAssertTrue(RouteCheck.isGlasses("Oakley Meta HSTN"))
    XCTAssertTrue(RouteCheck.isGlasses("Meta Ray-Ban Display"))
    XCTAssertFalse(RouteCheck.isGlasses("collans pods"))
    XCTAssertFalse(RouteCheck.isGlasses("iPhone Microphone"))

    let glasses = port(.bluetoothHFP, "Ray-Ban Meta")
    let pods = port(.bluetoothHFP, "collans pods")
    let phone = port(.builtInMic, "iPhone Microphone")
    XCTAssertEqual(RouteCheck.microphone(input: glasses, offered: [glasses, phone]).0, .pass)
    XCTAssertEqual(RouteCheck.microphone(input: glasses, offered: [glasses, phone]).1, "Ray-Ban Meta over hands-free")
    // The Dec 18 case: AirPods over hands-free passed as the glasses.
    let onPods = RouteCheck.microphone(input: pods, offered: [pods, phone])
    XCTAssertEqual(onPods.0, .fail)
    XCTAssertEqual(
      onPods.1, "The glasses' microphone is not offered (no hands-free connection); the phone is using collans pods (hands-free).")
    let glassesWaiting = RouteCheck.microphone(input: pods, offered: [pods, glasses, phone])
    XCTAssertEqual(glassesWaiting.0, .fail)
    XCTAssertEqual(glassesWaiting.1, "The glasses offer a microphone but the phone is using collans pods (hands-free). Turn Listening on.")
    XCTAssertEqual(
      RouteCheck.microphone(input: phone, offered: [phone]).1,
      "The glasses' microphone is not offered (no hands-free connection); the phone is using iPhone Microphone.")
    XCTAssertTrue(RouteCheck.microphone(input: nil, offered: []).1.hasSuffix("using no microphone."))
  }

  func testTheSpeakerStepPassesOnTheGlassesOnlyAndNamesWhatElsePlays() {
    let glasses = port(.bluetoothA2DP, "Ray-Ban Meta")
    let pods = port(.bluetoothA2DP, "collans pods")
    XCTAssertEqual(RouteCheck.speaker(output: glasses, pressed: true).0, .pass)
    XCTAssertEqual(RouteCheck.speaker(output: glasses, pressed: true).1, "Heard on Ray-Ban Meta")
    XCTAssertEqual(RouteCheck.speaker(output: glasses, pressed: false).1, "Sound goes to Ray-Ban Meta (not confirmed by a press)")
    // A press confirms nothing when the sound went to another device.
    let onPods = RouteCheck.speaker(output: pods, pressed: true)
    XCTAssertEqual(onPods.0, .fail)
    XCTAssertEqual(onPods.1, "Sound goes to collans pods, not the glasses, though the capture button was pressed")
    XCTAssertEqual(RouteCheck.speaker(output: port(.builtInSpeaker, "Speaker"), pressed: false).1, "Sound goes to Speaker, not the glasses")
    XCTAssertEqual(RouteCheck.speaker(output: nil, pressed: false).0, .fail)
  }

  // MARK: - 3. The motion step on mock glasses

  func testTheMotionStepFailingOnMockGlassesIsAWarning() {
    var steps = CheckStep.all
    let index = steps.firstIndex { $0.id == "motion" }!
    steps[index].result = .fail
    XCTAssertEqual(CheckSummary.level(of: steps[index]), "error", "On real glasses a missed nod is the app's to look at")
    XCTAssertEqual(CheckSummary.level(of: steps[index], mock: true), "warning")
    XCTAssertEqual(CheckSummary.level(steps), "error")
    XCTAssertEqual(CheckSummary.level(steps, mock: true), "warning")
    // Only the motion step gets this on mock glasses.
    let photo = steps.firstIndex { $0.id == "photo" }!
    steps[photo].result = .fail
    XCTAssertEqual(CheckSummary.level(of: steps[photo], mock: true), "error")
    XCTAssertEqual(CheckSummary.level(steps, mock: true), "error")
  }

  // MARK: - 4. The microphone at launch

  func testTheMicrophoneIsNotAskedForBeforeTheAppHasBeenOnScreen() {
    // iOS launched the app in the background with pocket mode on: no try, no error.
    var want = MicWant(listeningOn: true, pocketOn: true, appActive: false, everActive: false)
    XCTAssertFalse(want.yes)
    // On screen: yes. Off screen afterwards with pocket mode: still yes.
    want.appActive = true
    want.everActive = true
    XCTAssertTrue(want.yes)
    want.appActive = false
    XCTAssertTrue(want.yes)
    // Without pocket mode the microphone runs only on screen.
    want.pocketOn = false
    XCTAssertFalse(want.yes)
    want.appActive = true
    XCTAssertTrue(want.yes)
    // Paused, a UI test, or the talk button's own recogniser holding the microphone: no.
    XCTAssertFalse({ var w = want; w.micPaused = true; return w.yes }())
    XCTAssertFalse({ var w = want; w.uiTesting = true; return w.yes }())
    XCTAssertFalse({ var w = want; w.talkHasMic = true; return w.yes }())
    XCTAssertFalse(MicWant(listeningOn: false, pocketOn: false, appActive: true, everActive: true).yes)
  }

  func testAFailedStartOffScreenIsAWarningAndOnScreenAnError() {
    XCTAssertEqual(MicWant.failureLevel(appActive: false), "warning")
    XCTAssertEqual(MicWant.failureLevel(appActive: true), "error")
  }
}
