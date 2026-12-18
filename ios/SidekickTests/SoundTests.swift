import AVFoundation
import XCTest

@testable import Sidekick

/// The softer earcons, the sound-set setting, the phone-voice choice and the PC-voice wait.
/// All pure: nothing here plays a sound or calls the backend.
final class SoundTests: XCTestCase {
  private let audible: [SoundSet] = [.soft, .wood, .glass]
  private let main = ["listening", "done", "error", "press", "release", "camera_on", "camera_off"]

  /// The strongest frequency between 100 Hz and 5 kHz, by a plain DFT in 20 Hz steps.
  private func dominant(_ samples: [Float], rate: Double) -> Double {
    var best = (hz: 0.0, power: -1.0)
    for hz in stride(from: 100.0, through: 5000.0, by: 20.0) {
      var re = 0.0
      var im = 0.0
      let step = 2 * Double.pi * hz / rate
      for (index, sample) in samples.enumerated() {
        re += Double(sample) * cos(step * Double(index))
        im -= Double(sample) * sin(step * Double(index))
      }
      let power = re * re + im * im
      if power > best.power { best = (hz, power) }
    }
    return best.hz
  }

  func testTheMainEarconsAreShortSoftQuietAndMidPitched() {
    let rate = Double(EarconSynth.sampleRate)
    for set in audible {
      for name in main {
        let samples = EarconSynth.samples(for: name, set: set)
        let label = "\(set.rawValue)/\(name)"
        let seconds = Double(samples.count) / rate
        XCTAssertGreaterThanOrEqual(seconds, 0.12, label)
        XCTAssertLessThanOrEqual(seconds, 0.182, label)
        XCTAssertLessThan(abs(samples.first ?? 1), 0.001, "\(label) starts softly")
        XCTAssertLessThan(abs(samples.last ?? 1), 0.01, "\(label) fades to silence")
        let peak = samples.map { abs($0) }.max() ?? 0
        XCTAssertLessThanOrEqual(peak, 0.25, "\(label) is about 12 dB below full scale")
        XCTAssertGreaterThan(peak, 0.05, "\(label) is still audible")
        let hz = dominant(samples, rate: rate)
        XCTAssertTrue((500...1200).contains(hz), "\(label) peaks at \(hz) Hz")
      }
    }
  }

  func testTheAttackIsGradual() {
    // A click is a jump to full level in a sample or two. The first 2 ms stay well below the peak.
    for set in audible {
      let samples = EarconSynth.samples(for: "listening", set: set)
      let peak = samples.map { abs($0) }.max() ?? 0
      let opening = samples.prefix(44).map { abs($0) }.max() ?? 0
      XCTAssertLessThan(opening, peak * 0.3, set.rawValue)
    }
  }

  func testListeningDoneAndErrorAreClearlyDifferent() {
    let listening = EarconSynth.notes(for: "listening")
    let done = EarconSynth.notes(for: "done")
    let error = EarconSynth.notes(for: "error")
    XCTAssertNotEqual(listening, done)
    XCTAssertNotEqual(listening, error)
    XCTAssertNotEqual(done, error)
    XCTAssertLessThan(listening.first!.hz, listening.last!.hz, "listening rises")
    XCTAssertGreaterThan(done.first!.hz, done.last!.hz, "done settles down")
    XCTAssertGreaterThan(error.first!.hz, error.last!.hz, "error falls")
    XCTAssertEqual(error.count, 2)
    XCTAssertLessThan(error.map(\.hz).max()!, listening.map(\.hz).min()!, "error is the low one")
    for set in audible {
      let sounds = ["listening", "done", "error"].map { EarconSynth.samples(for: $0, set: set) }
      XCTAssertNotEqual(sounds[0], sounds[1])
      XCTAssertNotEqual(sounds[0], sounds[2])
      XCTAssertNotEqual(sounds[1], sounds[2])
    }
    XCTAssertEqual(EarconSynth.notes(for: "release"), done, "the talk button's release is the done sound")
  }

  func testEveryOlderEarconNameStillHasASound() {
    var names = HandSign.allCases.map(\.rawValue)
    names += ["press", "release", "listening", "camera_on", "camera_off", "something new"]
    for name in names {
      XCTAssertFalse(EarconSynth.samples(for: name, set: .soft).isEmpty, name)
    }
    let signs = HandSign.allCases.map { EarconSynth.notes(for: $0.rawValue) }
    for (index, notes) in signs.enumerated() {
      XCTAssertFalse(signs[..<index].contains(notes), "\(HandSign.allCases[index]) sounds like another sign")
    }
    XCTAssertEqual(EarconSynth.notes(for: "finger_3").count, 3)
  }

  func testTheSetsSoundDifferentAndGlassIsTheQuietest() {
    let soft = EarconSynth.samples(for: "listening", set: .soft)
    let wood = EarconSynth.samples(for: "listening", set: .wood)
    let glass = EarconSynth.samples(for: "listening", set: .glass)
    XCTAssertNotEqual(soft, wood)
    XCTAssertNotEqual(soft, glass)
    XCTAssertNotEqual(wood, glass)
    XCTAssertLessThan(glass.map { abs($0) }.max()!, soft.map { abs($0) }.max()!)
  }

  func testHapticOnlyIsSilentAndSoftIsTheDefault() {
    XCTAssertTrue(EarconSynth.samples(for: "listening", set: .haptic).isEmpty)
    XCTAssertGreaterThan(EarconSynth.seconds(for: "error", set: .haptic), 0)
    let store = UserDefaults(suiteName: "sounds-\(UUID().uuidString)")!
    XCTAssertEqual(SoundSet.load(from: store), .soft)
    store.set("glass", forKey: SoundSet.key)
    XCTAssertEqual(SoundSet.load(from: store), .glass)
    store.set("haptic", forKey: SoundSet.key)
    XCTAssertEqual(SoundSet.load(from: store), .haptic)
    store.set("trumpet", forKey: SoundSet.key)
    XCTAssertEqual(SoundSet.load(from: store), .soft)
    XCTAssertEqual(SoundSet.allCases.map(\.title), ["Soft", "Wood", "Glass", "Haptic only"])
  }

  func testTheWavHasAHeaderAndTwoBytesASample() {
    let samples = EarconSynth.samples(for: "done", set: .soft)
    let wav = EarconSynth.wav(samples)
    XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
    XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
    XCTAssertEqual(wav.count, 44 + samples.count * 2)
  }

  // MARK: - Phone voice

  private let installed = [
    LocalVoice(id: "com.apple.voice.compact.en-US.Samantha", name: "Samantha", language: "en-US", quality: 0),
    LocalVoice(id: "com.apple.voice.enhanced.en-GB.Serena", name: "Serena", language: "en-GB", quality: 1),
    LocalVoice(id: "com.apple.voice.premium.en-US.Zoe", name: "Zoe", language: "en-US", quality: 2),
    LocalVoice(id: "com.apple.voice.enhanced.en-US.Evan", name: "Evan", language: "en-US", quality: 1),
    LocalVoice(id: "com.apple.voice.premium.fr-FR.Amelie", name: "Amélie", language: "fr-FR", quality: 2),
    LocalVoice(id: "com.apple.speech.synthesis.voice.Bells", name: "Bells", language: "en-US", quality: 0),
    LocalVoice(id: "com.apple.eloquence.en-US.Rocko", name: "Rocko", language: "en-US", quality: 0),
  ]

  func testTheVoiceListIsEnglishAndBestFirst() {
    let list = LocalVoice.choices(installed, preferred: "en-US")
    XCTAssertEqual(list.map(\.name), ["Zoe", "Evan", "Serena", "Samantha"])
    XCTAssertEqual(list.map(\.qualityLabel), ["Premium", "Enhanced", "Enhanced", "Standard"])
    XCTAssertEqual(list[0].title, "Zoe (en-US, Premium)")
    // A British phone hears its own English first.
    XCTAssertEqual(LocalVoice.choices(installed, preferred: "en-GB").first?.name, "Serena")
  }

  func testAutomaticPicksTheBestAndATipShowsWhenOnlyStandardVoicesAreInstalled() {
    XCTAssertEqual(LocalVoice.automatic(installed, preferred: "en-US")?.name, "Zoe")
    XCTAssertFalse(LocalVoice.needsTip(installed))
    let plain = installed.filter { $0.quality == 0 || !$0.language.hasPrefix("en") }
    XCTAssertNil(LocalVoice.automatic(plain, preferred: "en-US"), "the system default is used then")
    XCTAssertTrue(LocalVoice.needsTip(plain), "a French premium voice does not count")
    XCTAssertTrue(LocalVoice.needsTip([]))
  }

  func testThePhonesEnglishIsUsedAndUSEnglishOtherwise() {
    XCTAssertEqual(LocalVoice.preferredLanguage(["en-GB", "fr-FR"]), "en-GB")
    XCTAssertEqual(LocalVoice.preferredLanguage(["fr-FR", "en-AU"]), "en-AU")
    XCTAssertEqual(LocalVoice.preferredLanguage(["en"]), "en-US")
    XCTAssertEqual(LocalVoice.preferredLanguage(["de-DE"]), "en-US")
    XCTAssertEqual(LocalVoice.preferredLanguage([]), "en-US")
  }

  func testQualityRanks() {
    XCTAssertEqual(LocalVoice.rank(.premium), 2)
    XCTAssertEqual(LocalVoice.rank(.enhanced), 1)
    XCTAssertEqual(LocalVoice.rank(.default), 0)
  }

  // MARK: - Waiting for the PC's voice

  func testAnAnswerWithinTheWaitIsUsed() async {
    let value = await Deadline.first(within: 1) { () async -> Data? in Data([1, 2, 3]) }
    XCTAssertEqual(value, Data([1, 2, 3]))
  }

  func testASlowPCIsNotWaitedFor() async {
    let start = Date()
    let value = await Deadline.first(within: 0.1) { () async -> Data? in
      try? await Task.sleep(nanoseconds: 3_000_000_000)
      return Data([9])
    }
    XCTAssertNil(value)
    XCTAssertLessThan(Date().timeIntervalSince(start), 1.5)
  }
}
