import XCTest

@testable import Sidekick

/// What a "think hard" is working on shows until its answer starts, and is no part of it.
final class ArrivingReplyTests: XCTestCase {
  func testATitleShowsUntilTheNextSentenceAndIsNotSaid() {
    var reply = ArrivingReply()
    reply.hear(StreamEvent.Sentence(index: 0, text: "Thinking hard, this takes a bit."))
    reply.working(on: "Comparing the monthly payments")
    reply.working(on: "Checking the fee")
    XCTAssertEqual(reply.title, "Checking the fee")
    XCTAssertEqual(reply.text, "Thinking hard, this takes a bit.")
    reply.hear(StreamEvent.Sentence(index: 1, text: "Below."))
    XCTAssertEqual(reply.title, "")
    XCTAssertEqual(reply.pieces.map(\.text), ["Thinking hard, this takes a bit.", "Below."])
  }

  func testATitleLineIsReadAndAnEmptyOneIsNot() {
    XCTAssertEqual(StreamEvent.parse(#"{"event": "title", "text": "Weighing it"}"#), .title("Weighing it"))
    XCTAssertNil(StreamEvent.parse(#"{"event": "title", "text": ""}"#))
  }
}
