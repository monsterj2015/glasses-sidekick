import AVFoundation
import CoreLocation
import MapKit
import Speech
import UIKit
import XCTest

#if canImport(FoundationModels)
  import FoundationModels
#endif

@testable import Sidekick

/// Round B.3, item 4: the app sat at 132-139 MB in the background on Dec 19, against 36 MB after
/// Round B part 1. Most of what was added in part 2 loads a system framework (Vision's image
/// classifier, MapKit, CoreLocation's monitor, Apple's on-device model), and a framework's
/// memory cannot be counted from inside the app, only seen in the footprint. This loads each in
/// turn in the test host and prints the footprint change, one "MEMORY|" line each; the CI
/// summary lists them. A measurement, not a check: the simulator's numbers are not the
/// phone's, but which part costs most shows. The map search is a made-up query about a
/// shop near Apple Park; nothing of the wearer's is involved.
final class MemoryProbeTests: XCTestCase {
  private func step(_ name: String, _ last: inout Int?) {
    let now = MemoryUse.footprintMB()
    let delta = (now ?? 0) - (last ?? now ?? 0)
    print("MEMORY|\(name)|\(delta)|\(now ?? -1)")
    // A crash later in the run must not lose the lines still buffered.
    fflush(stdout)
    last = now
  }

  private func picture() -> Data {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: CGSize(width: 640, height: 480), format: format).image { context in
      UIColor.systemTeal.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
      UIColor.brown.setFill()
      context.fill(CGRect(x: 200, y: 150, width: 240, height: 180))
    }
    return image.jpegData(compressionQuality: 0.8) ?? Data()
  }

  @MainActor
  func testWhatEachPartCostsInMemory() async {
    var last = MemoryUse.footprintMB()
    XCTAssertNotNil(last, "the kernel gives the footprint")
    step("baseline", &last)

    let jpeg = picture()
    _ = await PhotoLabels.labels(in: jpeg)
    step("vision_classifier", &last)
    _ = await PhotoLabels.labels(in: jpeg)
    step("vision_classifier_again", &last)

    let request = MKLocalSearch.Request()
    request.naturalLanguageQuery = "coffee"
    request.region = MKCoordinateRegion(
      center: CLLocationCoordinate2D(latitude: 37.33, longitude: -122.03), latitudinalMeters: 5_000,
      longitudinalMeters: 5_000)
    // Ignored error: the runner may have no network; MapKit is loaded either way.
    _ = await Deadline.first(within: 10) { try? await MKLocalSearch(request: request).start().mapItems.count }
    step("mapkit_search", &last)

    _ = await Deadline.first(within: 10) { () async -> Bool? in
      let monitor = await CLMonitor("memoryProbe")
      return await monitor.identifiers.isEmpty
    }
    step("location_monitor", &last)

    _ = AVSpeechSynthesisVoice.speechVoices().count
    step("speech_voices", &last)

    _ = SFSpeechRecognizer(locale: Locale(identifier: "en-US"))?.supportsOnDeviceRecognition
    step("speech_recogniser", &last)

    #if canImport(FoundationModels)
      if #available(iOS 26.0, *) {
        _ = SystemLanguageModel.default.availability
        step("on_device_model", &last)
      }
    #endif

    // Recent with twenty photo replies, each its own bytes, then trimmed as in the background.
    var items = (0..<20).map { index -> HistoryItem in
      var bytes = Data(repeating: 7, count: 300_000)
      bytes[0] = UInt8(index)
      return HistoryItem(id: "\(index)", transcript: "what is this", state: .done, photo: bytes)
    }
    step("recent_twenty_photos", &last)
    items = MemoryTrim.trimmed(items).items
    step("recent_trimmed", &last)
    XCTAssertEqual(items.compactMap(\.photo).count, 1)
  }
}
