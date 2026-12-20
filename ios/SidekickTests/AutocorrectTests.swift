import XCTest

@testable import Sidekick

/// Autocorrect on the phone (Round C finish): the recognisers' word list and the card's
/// "Heard:" line. The corrections themselves are made on the PC (backend/tests/test_heard.py).
final class AutocorrectTests: XCTestCase {
  private var before = VocabularyStore.current

  override func tearDown() {
    VocabularyStore.adopt(before, persist: false)
    super.tearDown()
  }

  func testHintsPutNamesFirstOnceEachAndStopAtTheLimit() {
    let many = (0..<150).map { "phrase \($0)" }
    let words = Vocabulary(version: "v1", phrases: ["save that", "Priya"] + many, names: ["Priya", "Hammond"])
    XCTAssertEqual(Array(words.hints.prefix(3)), ["Priya", "Hammond", "save that"])
    XCTAssertEqual(words.hints.count, Vocabulary.most)
    XCTAssertEqual(Set(words.hints).count, words.hints.count, "No word twice")
  }

  func testANewVersionIsFetchedAndTheSameOneIsNot() {
    VocabularyStore.adopt(Vocabulary(version: "abc", phrases: [], names: []), persist: false)
    XCTAssertFalse(VocabularyStore.isStale("abc"))
    XCTAssertTrue(VocabularyStore.isStale("def"))
    // An older PC sends no version: keep what the phone has.
    XCTAssertFalse(VocabularyStore.isStale(nil))
    XCTAssertFalse(VocabularyStore.isStale(""))
  }

  func testTheBuiltInListHasThePhoneTestsMishearings() {
    XCTAssertTrue(Vocabulary.builtIn.hints.contains("think hard"))
    XCTAssertTrue(Vocabulary.builtIn.hints.contains("next face"))
  }

  func testTheCardSaysWhatWasHeardOnlyWhenSomethingWasPutRight() {
    var card = HistoryItem(id: "a", transcript: "remind me to call Priya", state: .done)
    card.apply(heard: CommandReply.Info.Heard(said: "Bria", meant: "Priya", how: "name"))
    XCTAssertEqual(card.heard, "Bria → Priya")
    card.apply(heard: nil)
    XCTAssertNil(card.heard)
  }
}
