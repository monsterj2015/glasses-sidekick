import AVFoundation
import UIKit
import XCTest

@testable import Sidekick

final class SidekickTests: XCTestCase {
  // MARK: - Backend client

  func testConfigAcceptsWhatAPersonTypes() {
    let config = BackendConfig.parse(url: " https://pc.example.ts.net/ ", token: " abc ")
    XCTAssertEqual(config?.baseURL.absoluteString, "https://pc.example.ts.net")
    XCTAssertEqual(config?.token, "abc")
  }

  func testConfigRejectsMissingParts() {
    XCTAssertNil(BackendConfig.parse(url: "pc.example.ts.net", token: "abc"))
    XCTAssertNil(BackendConfig.parse(url: "ftp://pc.example.ts.net", token: "abc"))
    XCTAssertNil(BackendConfig.parse(url: "https://pc.example.ts.net", token: "  "))
  }

  func testMultipartBodyCarriesFieldsAndThePhoto() {
    let jpeg = Data([0xFF, 0xD8, 0xFF, 0xD9])
    let body = BackendClient.multipartBody(
      fields: [("id", "abc-123"), ("transcript", "log this receipt")], jpeg: jpeg, boundary: "B")
    let text = String(decoding: body, as: UTF8.self)
    XCTAssertTrue(text.contains("--B\r\nContent-Disposition: form-data; name=\"id\"\r\n\r\nabc-123\r\n"))
    XCTAssertTrue(text.contains("name=\"transcript\"\r\n\r\nlog this receipt\r\n"))
    XCTAssertTrue(text.contains("name=\"images\"; filename=\"photo.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"))
    XCTAssertNotNil(body.range(of: jpeg))
    XCTAssertTrue(text.hasSuffix("--B--\r\n"))
  }

  func testMultipartBodyWithoutAPhoto() {
    let body = BackendClient.multipartBody(fields: [("transcript", "hi")], jpeg: nil, boundary: "B")
    XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("images"))
  }

  func testReplyDecodesAndIgnoresExtraFields() throws {
    let json = """
      {"speech": "$10.41 at Corner Brew Cafe, dining. Saved.", "display": "full text",
       "data": {"mode": "receipt", "cost_usd": 0.0036, "saved": true, "items": [{"name": "Latte"}],
                "budget": {"spent_usd": 0.05, "cap_usd": 15.0}}}
      """
    let reply = try JSONDecoder().decode(CommandReply.self, from: Data(json.utf8))
    XCTAssertEqual(reply.speech, "$10.41 at Corner Brew Cafe, dining. Saved.")
    XCTAssertEqual(reply.data.mode, "receipt")
    XCTAssertEqual(reply.data.cost_usd, 0.0036)
    XCTAssertEqual(reply.data.budget?.cap_usd, 15.0)
  }

  func testOnlySomeErrorsAreRetried() {
    XCTAssertTrue(BackendError.unreachable("offline").shouldRetry)
    XCTAssertTrue(BackendError.server(500).shouldRetry)
    XCTAssertTrue(BackendError.badToken.shouldRetry)
    XCTAssertFalse(BackendError.rejected(422, "bad").shouldRetry)
  }

  // MARK: - Offline queue

  private func tempQueue() -> OfflineQueue {
    OfflineQueue(folder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
  }

  func testQueueKeepsCommandsOldestFirstAndRemovesThem() throws {
    let queue = tempQueue()
    let later = PendingCommand(id: "b", transcript: "second", time: "2026-12-14T10:00:05Z", hasImage: false)
    let first = PendingCommand(id: "a", transcript: "first", time: "2026-12-14T10:00:00Z", hasImage: true)
    try queue.add(later, jpeg: nil)
    try queue.add(first, jpeg: Data([1, 2, 3]))

    XCTAssertEqual(queue.pending().map(\.id), ["a", "b"])
    XCTAssertEqual(queue.photo(for: "a"), Data([1, 2, 3]))
    XCTAssertNil(queue.photo(for: "b"))

    queue.remove("a")
    XCTAssertEqual(queue.pending().map(\.id), ["b"])
  }

  func testQueueSurvivesBeingReopened() throws {
    let queue = tempQueue()
    try queue.add(PendingCommand(id: "a", transcript: "kept", time: "t", hasImage: false), jpeg: nil)
    XCTAssertEqual(OfflineQueue(folder: queue.folder).pending().first?.transcript, "kept")
  }

  // MARK: - Signature expiry

  func testExpiryIsReadFromAProvisioningProfile() {
    let profile = """
      junk-before<?xml version="1.0" encoding="UTF-8"?>
      <plist version="1.0"><dict>
      <key>ExpirationDate</key><date>2026-12-21T10:00:00Z</date>
      </dict></plist>junk-after
      """
    let expiry = SigningInfo.expiry(fromProfile: Data(profile.utf8))
    XCTAssertEqual(expiry, ISO8601DateFormatter().date(from: "2026-12-21T10:00:00Z"))
    XCTAssertNil(SigningInfo.expiry(fromProfile: Data("not a profile".utf8)))
  }

  // MARK: - Face blur

  func testFaceBoxIsFlippedGrownAndClipped() {
    // Vision: origin bottom-left, 0...1. A box in the top-left quarter of a 1000x1000 image.
    let rect = FaceBlur.pixelRect(for: CGRect(x: 0.0, y: 0.75, width: 0.2, height: 0.2), width: 1000, height: 1000)
    XCTAssertEqual(rect.minX, 0, accuracy: 0.5)  // clipped at the left edge
    XCTAssertEqual(rect.minY, 0, accuracy: 0.5)  // 50 - 50 after growing
    XCTAssertEqual(rect.maxX, 250, accuracy: 0.5)
    XCTAssertEqual(rect.maxY, 300, accuracy: 0.5)
  }

  func testPhotoWithNoFacesComesBackAsAJPEGWithinTheSizeLimit() throws {
    let size = CGSize(width: 3000, height: 1500)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let plain = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
      UIColor.white.setFill()
      ctx.fill(CGRect(origin: .zero, size: size))
    }
    let result = try FaceBlur.process(try XCTUnwrap(plain.pngData()))
    XCTAssertEqual(result.faces, 0)
    let out = try XCTUnwrap(UIImage(data: result.jpeg))
    XCTAssertEqual(max(out.size.width, out.size.height), FaceBlur.maxSide)
    XCTAssertEqual(Array(result.jpeg.prefix(2)), [0xFF, 0xD8])
  }

  func testUnreadablePhotoIsRefused() {
    XCTAssertThrowsError(try FaceBlur.process(Data("not an image".utf8)))
  }

  func testReplyAudioDecodesToWavBytes() throws {
    let json = #"{"speech":"Hi","display":"Hi","data":{},"audio":{"format":"wav","base64":"UklGRg=="}}"#
    let reply = try JSONDecoder().decode(CommandReply.self, from: Data(json.utf8))
    XCTAssertEqual(reply.audio?.wav, Data("RIFF".utf8))
    let silent = #"{"speech":"Hi","display":"Hi","data":{},"audio":null}"#
    XCTAssertNil(try JSONDecoder().decode(CommandReply.self, from: Data(silent.utf8)).audio)
  }

  func testVoiceListDecodes() throws {
    let json = #"{"available":true,"default":"af_heart","voices":[{"id":"af_heart","label":"Heart (US, female)"}]}"#
    let list = try JSONDecoder().decode(VoiceList.self, from: Data(json.utf8))
    XCTAssertEqual(list.default, "af_heart")
    XCTAssertEqual(list.voices.first?.label, "Heart (US, female)")
  }

  func testPhraseFileNamesAreStableAndPerVoice() {
    XCTAssertEqual(PhraseCache.fileName("On it", voice: "af_heart"), PhraseCache.fileName("On it", voice: "af_heart"))
    XCTAssertNotEqual(PhraseCache.fileName("On it", voice: "af_heart"), PhraseCache.fileName("On it", voice: "bm_george"))
    XCTAssertNil(PhraseCache.load("On it", voice: ""))
  }

  func testMockClipIsWrittenAsAPlayableVideo() async throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("clip-\(UUID().uuidString).mp4")
    defer { try? FileManager.default.removeItem(at: url) }
    let picture = UIGraphicsImageRenderer(size: CGSize(width: 300, height: 400)).image { context in
      UIColor.white.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 300, height: 400))
    }
    try await MockClip.make(from: picture, at: url)
    let duration = try await AVURLAsset(url: url).load(.duration)
    XCTAssertEqual(duration.seconds, Double(MockClip.seconds), accuracy: 0.5)
  }
}
