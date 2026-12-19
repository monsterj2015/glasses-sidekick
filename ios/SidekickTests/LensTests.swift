import SwiftUI
import XCTest

@testable import Sidekick

/// The lens's motion (Round B.3 Part C, item 13): the pulse when a reply lands, thinking hard,
/// and when it draws at all.
final class LensTests: XCTestCase {
  private let start = Date(timeIntervalSinceReferenceDate: 1000)

  func testAReplyLandingSendsOutOnePulseMintOrAmber() {
    XCTAssertEqual(OrbSim.pulse(from: .thinking, to: .speaking), .reply)
    XCTAssertEqual(OrbSim.pulse(from: .thinking, to: .idle), .reply)
    XCTAssertEqual(OrbSim.pulse(from: .thinking, to: .offline), .offline, "kept for the PC: amber")
    XCTAssertEqual(OrbSim.pulse(from: .listening, to: .offline), .offline)
    XCTAssertNil(OrbSim.pulse(from: .idle, to: .listening), "starting to listen is not a reply")
    XCTAssertNil(OrbSim.pulse(from: .speaking, to: .idle), "one pulse a reply, not a second when it ends")
    XCTAssertNil(OrbSim.pulse(from: .thinking, to: .error), "an error has its own broken ring")

    let sim = OrbSim()
    sim.step(to: .thinking, mic: 0, at: start)
    sim.pulse(.reply)
    sim.step(to: .speaking, mic: 0, at: start.addingTimeInterval(1.0 / 60))
    XCTAssertEqual(sim.pulseNow?.kind, .reply)
    XCTAssertEqual(sim.pulseNow?.progress ?? 1, 0, accuracy: 0.001, "it starts on the frame after the change")
    for frame in 2...70 { sim.step(to: .speaking, mic: 0, at: start.addingTimeInterval(Double(frame) / 60)) }
    XCTAssertNil(sim.pulseNow, "one pulse, over in under a second")
  }

  func testReduceMotionSendsNoPulse() {
    let sim = OrbSim()
    sim.step(to: .thinking, mic: 0, at: start, snap: true)
    sim.pulse(.offline)
    sim.step(to: .offline, mic: 0, at: start.addingTimeInterval(0.25), snap: true)
    XCTAssertNil(sim.pulseNow)
  }

  func testThinkingHardTurnsSlowerAndGlowsDeeper() {
    let plain = OrbSim()
    let hard = OrbSim()
    for frame in 0...120 {
      let date = start.addingTimeInterval(Double(frame) / 60)
      plain.step(to: .thinking, mic: 0, at: date)
      hard.step(to: .thinking, mic: 0, at: date, deep: true)
    }
    XCTAssertEqual(hard.depth, 1, accuracy: 0.01)
    XCTAssertEqual(plain.depth, 0)
    XCTAssertLessThan(hard.spin, plain.spin * 0.6, "about half the speed once it has blended in")
    // A reply ends it: the depth fades with the thinking state.
    for frame in 121...240 { hard.step(to: .speaking, mic: 0, at: start.addingTimeInterval(Double(frame) / 60), deep: true) }
    XCTAssertEqual(hard.depth, 0, accuracy: 0.01)
  }

  func testThinkHardIsTheSameRuleAsThePCs() {
    XCTAssertTrue(ThinkHard.asked("Sidekick, think hard about whether I should refinance"))
    XCTAssertTrue(ThinkHard.asked("think really harder about this contract"))
    XCTAssertTrue(ThinkHard.asked("Thank hard about whether to buy it"), "the recogniser's mishearing, at the start")
    XCTAssertTrue(ThinkHard.asked("what do you think? thinking hard here"))
    XCTAssertFalse(ThinkHard.asked("I find these things hard"), "a near-miss counts only at the start")
    XCTAssertFalse(ThinkHard.asked("what do you think about this"))
  }

  func testTheLensStopsDrawingOnceSettledUnlessItBreathes() {
    let busy = start.addingTimeInterval(1.5)
    let settled = LensSchedule(fast: 1.0 / 60, slow: nil, busyUntil: busy, paused: false)
    let frames = Array(settled.entries(from: start, mode: .normal).prefix(1000))
    XCTAssertLessThan(frames.count, 1000, "a lens that doesn't move stops")
    XCTAssertLessThanOrEqual(frames.last ?? .distantFuture, busy.addingTimeInterval(1.0 / 60))

    let breathing = LensSchedule(fast: 1.0 / 60, slow: 1.0 / 30, busyUntil: busy, paused: false)
    let more = Array(breathing.entries(from: start, mode: .normal).prefix(200))
    XCTAssertEqual(more.count, 200, "Ready breathes on")
    XCTAssertEqual(more[199].timeIntervalSince(more[198]), 1.0 / 30, accuracy: 0.0001, "at the slower rate")

    let hidden = LensSchedule(fast: 1.0 / 60, slow: 1.0 / 30, busyUntil: .distantFuture, paused: true)
    XCTAssertEqual(Array(hidden.entries(from: start, mode: .normal).prefix(10)).count, 1, "off screen: one frame")
    XCTAssertEqual(Array(breathing.entries(from: start, mode: .lowFrequency).prefix(10)).count, 1)
  }

  func testReadyBreathesOnlyAtFull() {
    XCTAssertTrue(Theme.Effects.full.breathes)
    XCTAssertFalse(Theme.Effects.calm.breathes, "Low Power Mode: a Ready lens costs nothing")
    XCTAssertFalse(Theme.Effects.lean.breathes)
    XCTAssertFalse(Theme.Effects.still.breathes)
  }
}
