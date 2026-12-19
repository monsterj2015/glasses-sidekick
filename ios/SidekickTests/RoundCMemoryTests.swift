import UIKit
import XCTest

@testable import Sidekick

/// Round C, Part 0: the Dec 19 memory test (78-102 MB in the background after use).
final class RoundCMemoryTests: XCTestCase {
  /// Recent only ever grew. It keeps its newest 25 cards, and never a card whose command is
  /// not finished, however old.
  func testRecentKeepsItsNewest25CardsAndEveryUnfinishedOne() {
    var items = (0..<30).map { HistoryItem(id: "c\($0)", transcript: "what's the time", state: .done) }
    items[28].state = .queued
    let capped = MemoryTrim.capped(items)
    XCTAssertEqual(capped.dropped, 4)
    XCTAssertEqual(capped.items.map(\.id), (0..<25).map { "c\($0)" } + ["c28"])
    XCTAssertEqual(MemoryTrim.capped(Array(items.prefix(25))).dropped, 0)
  }

  /// Glance and a Brain item decoded a glasses photo whole (about 17 MB at 2,400 pixels); they
  /// now decode it at screen size.
  func testAFullWidthPhotoIsDecodedAtScreenSize() throws {
    let size = CGSize(width: 2400, height: 1800)
    let big = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
      .jpegData(withCompressionQuality: 0.5) { context in
        UIColor.gray.setFill()
        context.fill(CGRect(origin: .zero, size: size))
      }
    let image = try XCTUnwrap(ThumbCache.downsample(big, side: PhotoSize.screen))
    let pixels = max(image.size.width * image.scale, image.size.height * image.scale)
    XCTAssertLessThanOrEqual(pixels, PhotoSize.screen)
    XCTAssertGreaterThan(pixels, 1000, "Still sharp on a phone screen")
  }

  /// The background line splits the footprint by what the kernel tags it as, so the holders
  /// show in `sidekick report` without a profiler.
  func testTheMemoryLineSaysWhatKindOfMemoryItIs() {
    let data = MemoryUse.logData()
    for key in ["footprint_mb", "graphics_mb", "media_mb", "neural_mb", "limit_left_mb"] {
      XCTAssertNotNil(data[key].flatMap(Int.init), key)
    }
  }
}
