import CoreImage
import Foundation
import UIKit
import Vision

/// One QR code or barcode found in a photo.
struct ScannedCode: Equatable {
  /// What the code holds, exactly as printed. Untrusted: it is shown and read out, never
  /// opened, run or passed on as an instruction.
  var payload: String
  /// "qr", "ean13", "code128" and so on.
  var kind: String

  /// The digits of a shop barcode (EAN-8, UPC-A, EAN-13, ITF-14), or nil for anything else.
  var productDigits: String? {
    guard kind != "qr", [8, 12, 13, 14].contains(payload.count),
      payload.allSatisfy({ $0.isASCII && $0.isNumber })
    else { return nil }
    return payload
  }
}

/// Reads QR codes and barcodes on the phone with Apple Vision. Nothing leaves the phone.
enum CodeReader {
  /// "Scan this code", "read that QR code", "what does this barcode say".
  static let scanPattern =
    #"\b(?:scan|read)\b.{0,30}\b(?:code|qr|barcode)\b|\bwhat(?:'s| is| does)\b.{0,20}\b(?:qr ?code|bar ?code)\b"#

  static func isScanCommand(_ text: String) -> Bool {
    PhotoRules.matches(scanPattern, text)
  }

  static func kind(_ symbology: VNBarcodeSymbology) -> String {
    switch symbology {
    case .qr, .microQR: return "qr"
    case .ean13: return "ean13"
    case .ean8: return "ean8"
    case .upce: return "upce"
    case .code128: return "code128"
    case .code39: return "code39"
    case .itf14: return "itf14"
    case .pdf417: return "pdf417"
    case .aztec: return "aztec"
    case .dataMatrix: return "datamatrix"
    default: return "barcode"
    }
  }

  /// `read` on a background thread, so Vision doesn't hold up the screen.
  static func readOffMain(_ jpeg: Data) async -> [ScannedCode] {
    await Task.detached(priority: .userInitiated) { read(jpeg) }.value
  }

  /// Every code Vision can read in the photo, largest first.
  static func read(_ jpeg: Data) -> [ScannedCode] {
    guard let image = UIImage(data: jpeg)?.cgImage else { return [] }
    return read(image)
  }

  static func read(_ image: CGImage) -> [ScannedCode] {
    let request = VNDetectBarcodesRequest()
    let handler = VNImageRequestHandler(cgImage: image, options: [:])
    // A photo Vision cannot read is treated as one in which Vision found nothing.
    // Vision's barcode reader is not run in the iOS simulator: it finds nothing there, and the
    // video encoder stalled in every CI run after it was first called. On a phone it runs.
    #if !targetEnvironment(simulator)
      _ = try? handler.perform([request])
    #endif
    let found = (request.results ?? []).sorted {
      $0.boundingBox.width * $0.boundingBox.height > $1.boundingBox.width * $1.boundingBox.height
    }
    var out: [ScannedCode] = []
    for item in found {
      guard let payload = item.payloadStringValue, !payload.isEmpty else { continue }
      let code = ScannedCode(payload: payload, kind: kind(item.symbology))
      if !out.contains(code) { out.append(code) }
    }
    // Vision's barcode reader does not run everywhere (the iOS simulator is one such place).
    // Core Image has an older reader for QR codes only, also on the phone; it is the fallback.
    if out.isEmpty { out = qrCodes(image) }
    return out
  }

  /// QR codes found by Core Image's detector.
  static func qrCodes(_ image: CGImage) -> [ScannedCode] {
    let detector = CIDetector(
      ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh])
    var out: [ScannedCode] = []
    for feature in detector?.features(in: CIImage(cgImage: image)) ?? [] {
      guard let payload = (feature as? CIQRCodeFeature)?.messageString, !payload.isEmpty else { continue }
      let code = ScannedCode(payload: payload, kind: "qr")
      if !out.contains(code) { out.append(code) }
    }
    return out
  }
}

/// What to say and show for a scanned code. Pure, so it is unit tested.
enum CodeSummary {
  static let never = "Sidekick never opens a scanned code. Check it before you open it yourself."

  static func describe(_ codes: [ScannedCode]) -> LocalReply {
    guard let first = codes.first else {
      let none = "I can't see a code in the photo."
      return LocalReply(speech: none, display: "\(none) Hold it closer and flatter, and try again.", ok: false)
    }
    var reply = describe(first)
    if codes.count > 1 {
      let rest = codes.dropFirst().map { "\($0.kind): \(clip($0.payload, 300))" }.joined(separator: "\n")
      reply.display += "\n\nAlso in the photo:\n\(rest)"
    }
    return reply
  }

  static func describe(_ code: ScannedCode) -> LocalReply {
    let text = code.payload.trimmingCharacters(in: .whitespacesAndNewlines)
    if let digits = code.productDigits {
      let said = "A product barcode ending \(spaced(String(digits.suffix(4))))."
      return LocalReply(
        speech: said,
        display: "Barcode (\(code.kind)): \(digits)\n\nSay \"price check\" while looking at it to compare prices.")
    }
    if let web = webLink(text) { return web }
    let upper = text.uppercased()
    if upper.hasPrefix("WIFI:") {
      let name = field("S", in: text) ?? "an unnamed network"
      // The password is shown on the phone and never read out.
      return LocalReply(
        speech: "Wi-Fi details for the network \(clip(name, 40)). The password is on your phone.",
        display: "Wi-Fi network: \(name)\nPassword: \(field("P", in: text) ?? "none")\n\nNot joined. \(never)")
    }
    for (prefix, what) in [
      ("MAILTO:", "An email address"), ("TEL:", "A phone number"), ("SMSTO:", "A text message"),
      ("SMS:", "A text message"), ("GEO:", "A map location"), ("BEGIN:VCARD", "A contact card"),
      ("BEGIN:VEVENT", "A calendar event"), ("MECARD:", "A contact card"),
    ] where upper.hasPrefix(prefix) {
      return LocalReply(
        speech: "\(what). It's on your phone.", display: "\(what) (not opened):\n\(clip(text, 600))\n\n\(never)")
    }
    return LocalReply(
      speech: "It says: \(clip(text, 120))", display: "Code (\(code.kind)) says:\n\(clip(text, 1200))\n\n\(never)")
  }

  /// A web link is described by its site, never opened. Anything odd about the address is said.
  static func webLink(_ text: String) -> LocalReply? {
    guard let url = URLComponents(string: text), let scheme = url.scheme?.lowercased(),
      scheme == "http" || scheme == "https", let host = url.host?.lowercased(), !host.isEmpty
    else { return nil }
    var warnings: [String] = []
    if scheme == "http" { warnings.append("It is not a secure link.") }
    if url.user != nil { warnings.append("The address hides its real site behind a name and an at sign.") }
    if host.contains("xn--") { warnings.append("The site name uses look-alike letters.") }
    if host.allSatisfy({ $0.isNumber || $0 == "." }) || host.contains(":") {
      warnings.append("It points at a bare number, not a named site.")
    }
    let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    let speech = (["A link to \(site)."] + warnings + ["I haven't opened it."]).joined(separator: " ")
    let display = (["Link (not opened):", clip(text, 600), ""] + warnings + [never]).joined(separator: "\n")
    return LocalReply(speech: speech, display: display)
  }

  /// "S" from "WIFI:T:WPA;S:Home;P:secret;;".
  static func field(_ name: String, in text: String) -> String? {
    let body = text.dropFirst(5)
    for part in body.split(separator: ";") where part.uppercased().hasPrefix("\(name):") {
      let value = String(part.dropFirst(name.count + 1))
      return value.isEmpty ? nil : value
    }
    return nil
  }

  static func clip(_ text: String, _ limit: Int) -> String {
    text.count <= limit ? text : String(text.prefix(limit)) + "…"
  }

  /// "1234" as "1 2 3 4", so a voice reads the digits one by one.
  static func spaced(_ digits: String) -> String {
    digits.map(String.init).joined(separator: " ")
  }
}
