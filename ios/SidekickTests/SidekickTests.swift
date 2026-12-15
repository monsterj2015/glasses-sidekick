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

  func testABoxFoundInAQuarterIsPlacedInTheWholePhoto() {
    // The bottom-right quarter of a 1000x1000 photo; a face in the middle of that quarter.
    let tile = CGRect(x: 400, y: 400, width: 600, height: 600)
    let rect = FaceBlur.pixelRect(
      for: CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), inTile: tile, width: 1000, height: 1000)
    // 120 px wide in the quarter, grown by a quarter on each side: 180 px, centred on 700,700.
    XCTAssertEqual(rect.midX, 700, accuracy: 0.5)
    XCTAssertEqual(rect.midY, 700, accuracy: 0.5)
    XCTAssertEqual(rect.width, 180, accuracy: 0.5)
  }

  func testQuartersOverlapAndCoverTheWholePhoto() {
    let tiles = FaceBlur.tiles(width: 2000, height: 1000)
    XCTAssertEqual(tiles.count, 4)
    let whole = tiles.reduce(CGRect.null) { $0.union($1) }
    XCTAssertEqual(whole, CGRect(x: 0, y: 0, width: 2000, height: 1000))
    // The middle of the photo is inside every quarter, so a face there is never cut in two.
    XCTAssertTrue(tiles.allSatisfy { $0.contains(CGPoint(x: 1000, y: 500)) })
    XCTAssertTrue(tiles.allSatisfy { $0.width == 1200 && $0.height == 600 })
    XCTAssertTrue(FaceBlur.tiles(width: 500, height: 2000).isEmpty)  // too small to be worth it
  }

  func testTheHeadAreaOfAPersonIsTheTopMiddleOfTheirBox() {
    let head = FaceBlur.headRect(forUpperBody: CGRect(x: 100, y: 200, width: 200, height: 400))
    XCTAssertEqual(head, CGRect(x: 130, y: 200, width: 140, height: 200))
  }

  func testTheSameFaceFoundTwiceIsBlurredOnce() {
    let big = CGRect(x: 100, y: 100, width: 200, height: 200)
    let again = CGRect(x: 150, y: 140, width: 180, height: 180)  // centre inside `big`
    let other = CGRect(x: 600, y: 600, width: 50, height: 50)
    let merged = FaceBlur.merged([other, again, big, CGRect(x: 5, y: 5, width: 0.5, height: 0.5)])
    XCTAssertEqual(merged.count, 2)
    XCTAssertEqual(merged[0], big.union(again))
    XCTAssertEqual(merged[1], other)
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

  // MARK: - Silent controls

  /// A cut-down copy of what GET /v1/controls returns.
  private static let bundleJSON = #"""
    {"inputs":[
       {"id":"finger_1","group":"Hand signs","title":"One finger up","via":"phone"},
       {"id":"swipe_up","group":"Touchpad","title":"Swipe up","via":"unverified","note":"May not arrive."},
       {"id":"nod","group":"Head","title":"Nod","via":"exposed"}],
     "actions":[
       {"id":"none","title":"Nothing"},
       {"id":"yes","title":"Yes"},
       {"id":"mode:ask","title":"Ask","say":"What is this?","photo":true}],
     "contexts":["idle","answering"],
     "defaults":{"something":"the app ignores"},
     "conflicts":["Example warning"],
     "mapping":{"version":1,"updated_at":null,"hold_seconds":0.5,
       "brief_hours":4.0,"silent_mode":false,
       "bindings":{
         "finger_1":{"idle":{"on":true,"action":"mode:ask","text":"","photo":false},
                     "answering":{"on":true,"action":"yes","text":"","photo":false}},
         "nod":{"idle":{"on":false,"action":"none","text":"","photo":false},
                "answering":{"on":true,"action":"yes","text":"","photo":false}}}}}
    """#

  private func sampleBundle() throws -> ControlsBundle {
    try JSONDecoder().decode(ControlsBundle.self, from: Data(Self.bundleJSON.utf8))
  }

  func testTheBackendsMappingIsReadAndDependsOnContext() throws {
    let bundle = try sampleBundle()
    XCTAssertEqual(bundle.groups, ["Hand signs", "Touchpad", "Head"])
    XCTAssertEqual(bundle.title("swipe_up"), "Swipe up")
    XCTAssertEqual(bundle.action("mode:ask")?.say, "What is this?")
    XCTAssertEqual(bundle.mapping.active("finger_1", .idle)?.action, "mode:ask")
    XCTAssertEqual(bundle.mapping.active("finger_1", .answering)?.action, "yes")
    XCTAssertNil(bundle.mapping.active("nod", .idle), "A nod means nothing while idle")
    XCTAssertEqual(bundle.mapping.active("nod", .answering)?.action, "yes")
    XCTAssertNil(bundle.mapping.active("swipe_up", .idle), "An input with no binding does nothing")
  }

  func testOnlyThePartsOfTheGlassesWithSomethingAssignedAreAskedFor() throws {
    var mapping = try sampleBundle().mapping
    XCTAssertEqual(mapping.inputNeeds, .none, "Hand signs and nods need neither the button nor the touchpad")
    let yes = ControlBinding(on: true, action: "yes", text: "", photo: false)
    mapping.set(yes, for: "swipe_up", .answering)
    XCTAssertEqual(mapping.inputNeeds, InputNeeds(touchpad: true, captureButton: false))
    mapping.set(yes, for: "capture_hold", .idle)
    XCTAssertEqual(mapping.inputNeeds, .all)
    mapping.set(ControlBinding(on: false, action: "yes", text: "", photo: false), for: "swipe_up", .answering)
    XCTAssertEqual(mapping.inputNeeds, InputNeeds(touchpad: false, captureButton: true), "Switched off is not assigned")
  }

  func testThereIsNoSignForAHandOverTheLens() {
    // Covering the lens also covers the capture LED, which Meta's rules forbid.
    XCTAssertNil(HandSign(rawValue: "lens_cover"))
    XCTAssertEqual(HandSign.allCases.count, 9)
  }

  func testMappingEditsSurviveEncodingAndTheCopyOnThePhone() throws {
    var bundle = try sampleBundle()
    bundle.mapping.set(ControlBinding(on: true, action: "yes", text: "", photo: false), for: "swipe_up", .idle)
    bundle.mapping.hold_seconds = 0.8
    let sent = try JSONDecoder().decode(ControlsMapping.self, from: JSONEncoder().encode(bundle.mapping))
    XCTAssertEqual(sent, bundle.mapping)
    let store = UserDefaults(suiteName: "controls-\(UUID().uuidString)")!
    XCTAssertNil(ControlsBundle.load(from: store))
    bundle.save(to: store)
    XCTAssertEqual(ControlsBundle.load(from: store), bundle)
  }

  func testEveryFlagIsOffUntilTurnedOn() {
    let store = UserDefaults(suiteName: "flags-\(UUID().uuidString)")!
    XCTAssertEqual(FeatureFlags.load(from: store), FeatureFlags())
    XCTAssertFalse(FeatureFlags.load(from: store).anyOn)
    let some = FeatureFlags(inputs: true, handSigns: true, actionButton: true)
    some.save(to: store)
    XCTAssertEqual(FeatureFlags.load(from: store), some)
    XCTAssertEqual(FeatureFlags.load(from: store, launch: "headGestures, wearBrief"), FeatureFlags(headGestures: true, wearBrief: true))
  }

  func testAShortPressWaitsForAPossibleDoublePress() {
    var presses = PressResolver()
    XCTAssertNil(presses.press(.short, at: 1000), "A short press is held back at first")
    XCTAssertNil(presses.due(at: 1200), "Too early to call it a short press")
    XCTAssertEqual(presses.due(at: 1450), "capture_short")
    XCTAssertNil(presses.due(at: 2000), "It is reported once")
  }

  func testADoublePressReplacesTheShortPressSentBeforeIt() {
    // DAT 1.1 sends a double press as a short press and then a double press.
    var presses = PressResolver()
    XCTAssertNil(presses.press(.short, at: 1000))
    XCTAssertEqual(presses.press(.double, at: 1250), "capture_double")
    XCTAssertNil(presses.due(at: 1500), "The held short press is dropped")
    XCTAssertEqual(presses.press(.hold, at: 3000), "capture_hold")
  }

  private func feed(
    _ detector: inout HeadGestureDetector, _ readings: [(timestampNs: Int64, x: Float, y: Float, z: Float)]
  ) -> [HeadGesture] {
    readings.compactMap { detector.add(timestampNs: $0.timestampNs, x: $0.x, y: $0.y, z: $0.z) }
  }

  func testNodAndShakeAreToldApart() {
    var detector = HeadGestureDetector()
    XCTAssertEqual(feed(&detector, HeadGestureDetector.sample(.nod)), [.nod])
    XCTAssertEqual(feed(&detector, HeadGestureDetector.sample(.shake, startNs: 5_000_000_000)), [.shake])
  }

  func testAxesCanBeSwapped() {
    // What DAT 1.1 does on glasses without a display: the readings arrive turned by 90 degrees.
    var detector = HeadGestureDetector(nodAxis: .y, shakeAxis: .x)
    XCTAssertEqual(feed(&detector, HeadGestureDetector.sample(.nod, nodAxis: .y, shakeAxis: .x)), [.nod])
    XCTAssertEqual(feed(&detector, HeadGestureDetector.sample(.nod, startNs: 5_000_000_000)), [.shake])
  }

  func testOrdinaryHeadMovementIsNotAGesture() {
    var detector = HeadGestureDetector()
    // Walking: small, regular movement.
    XCTAssertEqual(feed(&detector, HeadGestureDetector.sample(.nod, seconds: 4, peak: 0.5)), [])
    // Looking down and back up once: strong, but only two swings.
    var glance: [(timestampNs: Int64, x: Float, y: Float, z: Float)] = []
    for index in 0..<30 {
      let x: Float = index < 10 ? 2.5 : (index < 20 ? -2.5 : 0)
      glance.append((timestampNs: Int64(index) * 33_000_000, x: x, y: 0, z: 0))
    }
    XCTAssertEqual(feed(&detector, glance), [])
    // Rolling the head around: both axes busy at once.
    var rolling: [(timestampNs: Int64, x: Float, y: Float, z: Float)] = []
    for reading in HeadGestureDetector.sample(.nod, startNs: 9_000_000_000) {
      rolling.append((timestampNs: reading.timestampNs, x: reading.x, y: reading.x, z: 0))
    }
    XCTAssertEqual(feed(&detector, rolling), [])
  }

  func testALongNodCountsOnce() {
    var detector = HeadGestureDetector()
    XCTAssertEqual(feed(&detector, HeadGestureDetector.sample(.nod, seconds: 2.5)), [.nod])
  }

  func testTheBusiestAxisIsLearned() {
    var nod: [(x: Float, y: Float, z: Float)] = []
    for reading in HeadGestureDetector.sample(.nod, nodAxis: .z) {
      nod.append((x: reading.x, y: reading.y, z: reading.z))
    }
    XCTAssertEqual(HeadGestureDetector.busiestAxis(nod), .z)
    let still = [(x: Float, y: Float, z: Float)](repeating: (x: 0.01, y: 0, z: 0), count: 60)
    XCTAssertNil(HeadGestureDetector.busiestAxis(still))
  }

  /// A made-up hand seen from behind: wrist at the bottom, straight fingers pointing up.
  /// `up` is thumb, index, middle, ring, little.
  private func hand(
    _ up: [Bool], indexTip: CGPoint? = nil, thumbTip: CGPoint? = nil, shiftX: CGFloat = 0
  ) -> HandSignClassifier.Hand {
    let xs: [CGFloat] = [0.40, 0.46, 0.50, 0.54, 0.58]
    var tips: [CGPoint] = []
    var middles: [CGPoint] = []
    for (index, x) in xs.enumerated() {
      middles.append(CGPoint(x: x + shiftX, y: 0.40))
      // A curled finger's tip comes back down towards the palm.
      tips.append(CGPoint(x: x + shiftX, y: up[index] ? 0.58 : 0.36))
    }
    if let indexTip { tips[1] = indexTip }
    if let thumbTip { tips[0] = thumbTip }
    return .init(
      wrist: CGPoint(x: 0.5 + shiftX, y: 0.2), tips: tips, middles: middles,
      indexBase: CGPoint(x: 0.46 + shiftX, y: 0.34))
  }

  func testFingerCountsAreRead() {
    XCTAssertEqual(HandSignClassifier.classify(hand([false, true, false, false, false])), .finger1)
    XCTAssertEqual(HandSignClassifier.classify(hand([false, true, true, false, false])), .finger2)
    XCTAssertEqual(HandSignClassifier.classify(hand([false, true, true, true, false])), .finger3)
    XCTAssertEqual(HandSignClassifier.classify(hand([false, true, true, true, true])), .finger4)
    XCTAssertEqual(HandSignClassifier.classify(hand([true, true, true, true, true])), .openPalm)
    // The thumb is ignored for one to three, because people hold it differently.
    XCTAssertEqual(HandSignClassifier.classify(hand([true, true, true, false, false])), .finger2)
  }

  func testAFistAndOddShapesAreNotSigns() {
    XCTAssertNil(HandSignClassifier.classify(hand([false, false, false, false, false])), "A fist")
    XCTAssertNil(HandSignClassifier.classify(hand([false, false, true, false, false])), "Middle finger alone")
    XCTAssertNil(HandSignClassifier.classify(hand([false, true, false, false, true])), "Index and little finger")
    XCTAssertNil(HandSignClassifier.classify(hand([false, false, true, true, true])), "Three without the index")
  }

  func testThumbsUpAndDownAreToldApart() {
    XCTAssertEqual(HandSignClassifier.classify(hand([true, false, false, false, false])), .thumbsUp)
    // Thumb straight but pointing below the wrist.
    let down = hand([false, false, false, false, false], thumbTip: CGPoint(x: 0.28, y: 0.0))
    XCTAssertEqual(HandSignClassifier.classify(down), .thumbsDown)
    // Thumb straight out sideways, level with the wrist: neither.
    let sideways = hand([false, false, false, false, false], thumbTip: CGPoint(x: 0.10, y: 0.22))
    XCTAssertNil(HandSignClassifier.classify(sideways))
  }

  func testPointingIsNotOneFingerUp() {
    // The index finger aimed to the side.
    let sideways = hand([false, true, false, false, false], indexTip: CGPoint(x: 0.80, y: 0.36))
    XCTAssertEqual(HandSignClassifier.classify(sideways), .point)
    XCTAssertGreaterThan(HandSignClassifier.pointing(sideways).dx, 0.9)
    // Aimed away from the camera: it points up in the picture but looks short.
    let away = hand([false, true, false, false, false], indexTip: CGPoint(x: 0.46, y: 0.455))
    XCTAssertEqual(HandSignClassifier.classify(away), .point)
  }

  func testTwoCornersMakeAFrame() {
    let corner: [Bool] = [true, true, false, false, false]
    XCTAssertEqual(HandSignClassifier.classify([hand(corner, shiftX: -0.2), hand(corner, shiftX: 0.2)]), .frame)
    // One corner alone is just a finger.
    XCTAssertEqual(HandSignClassifier.classify([hand(corner)]), .finger1)
    // Two hands that are not corners: the first hand decides.
    let palm: [Bool] = [true, true, true, true, true]
    XCTAssertEqual(HandSignClassifier.classify([hand(palm, shiftX: -0.2), hand(corner, shiftX: 0.2)]), .openPalm)
    XCTAssertNil(HandSignClassifier.classify([HandSignClassifier.Hand]()))
  }

  func testASignMustBeHeldAndIsReportedOnce() {
    var hold = SignHold(seconds: 0.5)
    XCTAssertNil(hold.add("finger_2", at: 0.0))
    XCTAssertNil(hold.add("finger_2", at: 0.25))
    XCTAssertNil(hold.add(nil, at: 0.375), "One lost frame does not start the count again")
    XCTAssertEqual(hold.add("finger_2", at: 0.5), "finger_2")
    XCTAssertNil(hold.add("finger_2", at: 0.75), "Reported once while it stays up")
    // A different sign starts its own count.
    XCTAssertNil(hold.add("open_palm", at: 1.0))
    XCTAssertNil(hold.add("open_palm", at: 1.25))
    XCTAssertEqual(hold.add("open_palm", at: 1.5), "open_palm")
    // A sign that flickers never gets there.
    var flicker = SignHold(seconds: 0.5)
    let seen: [String?] = ["finger_1", "finger_2", "finger_1", "finger_2", "finger_1", "finger_2"]
    let reported = seen.enumerated().compactMap { flicker.add($0.element, at: Double($0.offset) * 0.125) }
    XCTAssertEqual(reported, [])
  }

  func testThePointingCropSitsBeyondTheFingertipAndInsideThePhoto() {
    let size = CGSize(width: 1000, height: 2000)
    // Fingertip in the middle, pointing right: the square is centred to the right of it.
    let right = PointCrop.rect(fingertip: CGPoint(x: 0.5, y: 0.5), direction: CGVector(dx: 1, dy: 0), size: size)
    XCTAssertEqual(right.width, 450)
    XCTAssertEqual(right.midX, 680, accuracy: 1)
    XCTAssertEqual(right.midY, 1000, accuracy: 1)
    // Pointing up in Vision's coordinates is towards the top of the picture, where y is small.
    let up = PointCrop.rect(fingertip: CGPoint(x: 0.5, y: 0.5), direction: CGVector(dx: 0, dy: 1), size: size)
    XCTAssertEqual(up.midY, 820, accuracy: 1)
    // Near a corner the square is pushed back inside.
    let corner = PointCrop.rect(fingertip: CGPoint(x: 0.98, y: 0.99), direction: CGVector(dx: 1, dy: 1), size: size)
    XCTAssertTrue(CGRect(origin: .zero, size: size).contains(corner))
  }

  func testEveryHandSignHasItsOwnSound() {
    let patterns = HandSign.allCases.map { Earcon.pattern(for: $0.rawValue) }
    for (index, pattern) in patterns.enumerated() {
      XCTAssertFalse(pattern.isEmpty)
      XCTAssertFalse(patterns[..<index].contains(pattern), "\(HandSign.allCases[index]) sounds like another sign")
    }
    let wav = Earcon.wav(Earcon.pattern(for: "finger_3"))
    XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
    XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
    // Three beeps of 0.07 s and two gaps of 0.05 s at 22,050 samples a second, 2 bytes each.
    let samples = 3 * Int(0.07 * 22050) + 2 * Int(0.05 * 22050)
    XCTAssertEqual(wav.count, 44 + samples * 2)
  }

  func testThePutOnBriefIsLimited() {
    let now = Date()
    XCTAssertTrue(BriefLimiter.due(last: nil, now: now, hours: 4))
    XCTAssertFalse(BriefLimiter.due(last: now.addingTimeInterval(-3 * 3600), now: now, hours: 4))
    XCTAssertTrue(BriefLimiter.due(last: now.addingTimeInterval(-4 * 3600 - 1), now: now, hours: 4))
  }

  func testAQuickStopCountsAsAFalseTrigger() {
    var undo = UndoTracker()
    XCTAssertNil(undo.acted("finger_1", action: "mode:ask", at: 0))
    XCTAssertEqual(undo.acted("open_palm", action: "stop", at: 3), "finger_1")
    XCTAssertNil(undo.acted("open_palm", action: "stop", at: 4), "It is counted once")
    XCTAssertNil(undo.acted("finger_1", action: "mode:ask", at: 10))
    XCTAssertNil(undo.acted("open_palm", action: "stop", at: 20), "Stopping much later is not an undo")
  }

  func testSpeechVolumeStaysInRange() {
    XCTAssertEqual(SpeechVolume.clamp(1.4), 1)
    XCTAssertEqual(SpeechVolume.clamp(-1), SpeechVolume.lowest)
    let store = UserDefaults(suiteName: "volume-\(UUID().uuidString)")!
    XCTAssertEqual(SpeechVolume.load(from: store), 1, "Full volume until it is changed")
  }

  func testReplySaysWhenAnAnswerIsExpected() throws {
    let json = #"{"speech":"Is it alive?","display":"","data":{"mode":"games","awaiting_reply":true}}"#
    let reply = try JSONDecoder().decode(CommandReply.self, from: Data(json.utf8))
    XCTAssertEqual(reply.data.awaiting_reply, true)
  }

  // MARK: - Latency pass

  private func sampleRules() -> PhotoRules {
    PhotoRules(
      rules: [
        .init(pattern: #"\breceipt\b"#, mode: "receipt", photo: true, camera: "hq", no_photo: []),
        .init(pattern: #"\bsave that\b"#, mode: "note", photo: false, camera: "none", no_photo: []),
        .init(
          pattern: #"\bwhere (?:are|is) my\b|\bremember\b"#, mode: "find", photo: true, camera: "quick",
          no_photo: [#"\bwhere (?:are|is)\b"#]),
      ],
      visual: #"\b(?:this|that|these|those)\b"#)
  }

  func testPhotoRulesDecideOnThePhoneWhetherACommandNeedsAPhoto() {
    let rules = sampleRules()
    // A mode that reads fine print gets the full photo.
    XCTAssertEqual(rules.plan(for: "Log this receipt"), .photo(maxSide: nil))
    // A mode that never uses the camera gets none, even with "that" in the words.
    XCTAssertEqual(rules.plan(for: "save that"), PhotoRules.Plan.none)
    // One mode, two kinds of command: asking where something is needs no photo.
    XCTAssertEqual(rules.plan(for: "where are my keys?"), PhotoRules.Plan.none)
    XCTAssertEqual(rules.plan(for: "remember my keys are here"), .photo(maxSide: PhotoRules.quickSide))
    // No rule: a photo only if the words are about something in view, and a smaller one.
    XCTAssertEqual(rules.plan(for: "what is this?"), .photo(maxSide: PhotoRules.unsureSide))
    XCTAssertEqual(rules.plan(for: "how many calories are in a banana?"), PhotoRules.Plan.none)
  }

  func testPhotoRulesDecodeWhatTheBackendSends() throws {
    let json = #"""
      {"rules": [{"pattern": "\\breceipt\\b", "mode": "receipt", "photo": true, "camera": "hq", "no_photo": []}],
       "visual": "\\bthis\\b"}
      """#
    let rules = try JSONDecoder().decode(PhotoRules.self, from: Data(json.utf8))
    XCTAssertEqual(rules.rules.first?.mode, "receipt")
    XCTAssertEqual(rules.plan(for: "log the receipt"), .photo(maxSide: nil))
    // A pattern this phone cannot read never matches, and never crashes.
    XCTAssertFalse(PhotoRules.matches("(unclosed", "anything"))
  }

  func testAStreamedReplyIsReadLineByLine() {
    let sentence = StreamEvent.parse(
      #"{"event": "sentence", "index": 1, "text": "It needs water.", "audio": {"format": "wav", "base64": "AAAA"}}"#)
    guard case .sentence(let piece)? = sentence else { return XCTFail("not a sentence") }
    XCTAssertEqual(piece.index, 1)
    XCTAssertEqual(piece.text, "It needs water.")
    XCTAssertEqual(piece.audio?.wav?.count, 3)

    let silent = StreamEvent.parse(#"{"event": "sentence", "index": 0, "text": "Saved.", "audio": null}"#)
    guard case .sentence(let quiet)? = silent else { return XCTFail("not a sentence") }
    XCTAssertNil(quiet.audio)

    let done = StreamEvent.parse(
      #"{"event": "done", "reply": {"speech": "Saved.", "display": "Saved.", "data": {"mode": "note", "timings": {"routed": 3}}}}"#)
    guard case .done(let reply)? = done else { return XCTFail("not the end") }
    XCTAssertEqual(reply.speech, "Saved.")
    XCTAssertEqual(reply.data.mode, "note")

    XCTAssertEqual(StreamEvent.parse(#"{"event": "error", "detail": "That image can't be read."}"#), StreamEvent.failed("That image can't be read."))
    XCTAssertNil(StreamEvent.parse(""))
    XCTAssertNil(StreamEvent.parse(#"{"event": "something new"}"#))
  }

  @MainActor
  func testCommandTimerCountsFromThePressAndKeepsTheFirstMark() {
    let timer = CommandTimer(now: 1_000_000_000)
    timer.mark("release", now: 1_900_000_000)
    timer.mark("first_audio", now: 2_400_000_000)
    timer.mark("first_audio", now: 3_000_000_000)
    XCTAssertEqual(timer.marks["press"], 0)
    XCTAssertEqual(timer.marks["release"], 900)
    XCTAssertEqual(timer.marks["first_audio"], 1400)
    XCTAssertTrue(CommandTimer.stages.contains("playback_done"))
  }

  func testTheTalkButtonHasItsOwnTwoSounds() {
    let press = Earcon.pattern(for: "press")
    let release = Earcon.pattern(for: "release")
    XCTAssertNotEqual(press, release)
    // Short enough to be over before any speech starts.
    XCTAssertLessThan(press.reduce(0) { $0 + $1.seconds }, 0.1)
    XCTAssertLessThan(release.reduce(0) { $0 + $1.seconds }, 0.15)
  }

  // MARK: - Lock Screen card

  func testLockScreenCardTextIsCutToFit() {
    let state = GlanceAttributes.state(title: "  show me my shopping list ", body: String(repeating: "milk, ", count: 100))
    XCTAssertEqual(state.title, "show me my shopping list")
    XCTAssertEqual(state.body.count, 300)
    XCTAssertTrue(state.body.hasSuffix("\u{2026}"))
    XCTAssertEqual(GlanceAttributes.cut("short", to: 60), "short")
  }

  // MARK: - Forgetting on the phone

  @MainActor
  func testForgetRemovesAPhoneLogLineByCommandID() {
    let logger = RemoteLogger()
    logger.log("info", "command", "start", "12 characters", ["id": "abc-123"])
    logger.log("info", "timing", "release", "abc-123", ["ms": "900"])
    logger.log("info", "command", "start", "5 characters", ["id": "other-9"])
    logger.forget(ids: ["abc-123"])
    XCTAssertEqual(logger.recent.map { $0.data["id"] ?? $0.message }, ["other-9"])
    logger.forgetAll()
    XCTAssertTrue(logger.recent.isEmpty)
  }

  func testAForgetReplySaysWhatToClearOnThePhone() throws {
    let json = #"{"speech": "Forgot the note from 2:14 PM.", "display": "", "data": {"mode": "forget", "forgot_id": "abc-123", "forgot_scope": "last"}}"#
    let reply = try JSONDecoder().decode(CommandReply.self, from: Data(json.utf8))
    XCTAssertEqual(reply.data.forgot_id, "abc-123")
    XCTAssertEqual(reply.data.forgot_scope, "last")
  }
}
