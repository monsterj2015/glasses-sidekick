import Foundation

/// The kinds of report App health sends to the PC's log, each as `health/<kind>`.
enum HealthKind: String, Codable, Sendable {
  /// The app crashed.
  case crash
  /// The app stopped answering touches for a while.
  case hang
  /// One launch that took too long.
  case launch
  /// The daily count of how the app ended: normally, or ended by iOS and why.
  case exits
  /// The daily count of launches, and the slowest of them.
  case launchTimes = "launch_times"
  /// The day's peak memory, and the average while suspended: what iOS weighs when it ends
  /// a background app for memory pressure.
  case memory
}

/// One report, cut down to what helps find a bug. Every field has been through
/// `HealthParser.build`, so nothing personal is in it: no region, no device name, no bundle
/// or file path, no words the app handled, and never MetricKit's own JSON.
struct HealthReport: Codable, Equatable, Sendable {
  var kind: HealthKind
  /// When it happened, as near as MetricKit says: the end of the payload's period.
  var when: Date
  /// The start of that period, when it is longer than a minute (a daily report).
  var from: Date?
  /// Its place among the reports of its kind in the payload, so two alike stay two.
  var slot = 0
  var version = ""
  var build = ""
  var system = ""
  var device = ""
  var exceptionType: Int?
  var exceptionCode: Int?
  var signal: Int?
  /// The termination reason, such as "Namespace SIGNAL, Code 0xb".
  var reason = ""
  /// The name of an uncaught Objective-C exception, such as "NSRangeException".
  var exception = ""
  /// How long a hang or a slow launch lasted; for `launch_times`, the slowest launch.
  var seconds: Double?
  /// The top of the stack, the latest call first, each as `binaryName+offset`.
  var frames: [String] = []
  /// The first frames that are in the app's own code.
  var ownFrames: [String] = []
  /// Counts by name, for `exits` and `launch_times`.
  var counts: [String: Int] = [:]

  /// What goes to the PC with the log line, apart from `report`.
  var data: [String: String] {
    var out = ["when": HealthParser.iso(when)]
    if let from { out["from"] = HealthParser.iso(from) }
    if !version.isEmpty { out["app"] = version }
    if !build.isEmpty { out["build"] = build }
    if !system.isEmpty { out["ios"] = system }
    if !device.isEmpty { out["device"] = device }
    if let exceptionType { out["exception_type"] = "\(exceptionType)" }
    if let exceptionCode { out["exception_code"] = "\(exceptionCode)" }
    if let signal {
      out["signal"] = "\(signal)"
      if let name = HealthParser.signalName(signal) { out["signal_name"] = name }
    }
    if !reason.isEmpty { out["reason"] = reason }
    if !exception.isEmpty { out["exception"] = exception }
    if let seconds { out["seconds"] = String(format: "%.1f", seconds) }
    if !frames.isEmpty { out["frames"] = frames.joined(separator: " ") }
    if !ownFrames.isEmpty { out["app_frames"] = ownFrames.joined(separator: " ") }
    for (name, count) in counts { out[name] = "\(count)" }
    return out
  }

  /// The same report always has the same name, so one that MetricKit delivers twice is
  /// counted and sent once, and the PC can tell a line that was sent again.
  var id: String {
    let sent = data
    let pairs = sent.keys.sorted().map { "\($0)=\(sent[$0] ?? "")" }.joined(separator: "&")
    return HealthParser.fingerprint("\(kind.rawValue)|\(slot)|\(pairs)")
  }

  /// `data` with the report's name. The key is `report`, not `id`: "forget that" drops log
  /// lines by a command's `id`, and a report is not about a command.
  var logData: [String: String] {
    var out = data
    out["report"] = id
    return out
  }

  /// The line's message, in plain words.
  var message: String {
    var place = ""
    if let top = ownFrames.first ?? frames.first { place = " at " + top }
    var time = ""
    if let seconds { time = String(format: "%.1f s", seconds) }
    switch kind {
    case .crash:
      let what = signal.flatMap { HealthParser.signalName($0) } ?? exception
      return "Crashed" + (what.isEmpty ? "" : " with " + what) + place
    case .hang:
      return "Stopped responding" + (time.isEmpty ? "" : " for " + time) + place
    case .launch:
      return "Slow launch" + (time.isEmpty ? "" : ": " + time)
    case .exits:
      let normal = counts.filter { $0.key.hasSuffix("_normal_app") }.values.reduce(0, +)
      let all = counts.values.reduce(0, +)
      return "Exits in this report: \(normal) normal, \(all - normal) not normal"
    case .launchTimes:
      let launches = counts["launches"] ?? 0
      return "Launches in this report: \(launches)" + (time.isEmpty ? "" : ", the slowest about " + time)
    case .memory:
      var parts: [String] = []
      if let peak = counts["peak_mb"] { parts.append("peak \(peak) MB") }
      if let suspended = counts["suspended_mb"] { parts.append("\(suspended) MB on average while suspended") }
      return "Memory in this report: " + parts.joined(separator: ", ")
    }
  }
}

/// A report as MetricKit gave it, before anything is cut out.
struct HealthRaw {
  var kind: HealthKind
  var when: Date
  var from: Date?
  var slot = 0
  var version: String?
  var build: String?
  var system: String?
  var device: String?
  var exceptionType: Int?
  var exceptionCode: Int?
  var signal: Int?
  var reason: String?
  var exception: String?
  var seconds: Double?
  /// Already through `HealthParser.frames`.
  var frames: [String] = []
  var ownFrames: [String] = []
  var counts: [String: Int] = [:]
}

/// Turns MetricKit's JSON into reports. Pure, so it is unit tested with sample JSON; it also
/// runs on MetricKit's own queue, so it touches nothing shared.
///
/// The shape of the JSON:
/// - a diagnostic payload has `timeStampBegin`, `timeStampEnd` and one list per kind, named
///   as the properties are (`crashDiagnostics`, `hangDiagnostics`, `appLaunchDiagnostics`):
///   https://developer.apple.com/documentation/metrickit/mxdiagnosticpayload
/// - each entry has `diagnosticMetaData` and `callStackTree`. Apple documents the tree
///   (see `frames`) but not the metadata's key names; those are as real payloads show them:
///   https://developer.apple.com/forums/content/attachment/302a19df-147a-45b3-837a-93c5e731eab4
/// - the daily metric payload has `applicationExitMetrics` and `applicationLaunchMetrics`:
///   https://developer.apple.com/documentation/metrickit/mxmetricpayload
enum HealthParser {
  // MARK: Payloads

  /// The crashes, hangs and slow launches in one diagnostic payload. JSON that is not a
  /// payload gives nothing. `app` is the name of the app's own binary.
  static func diagnostics(_ json: Data, received: Date, app: String = "Sidekick") -> [HealthReport] {
    // Not JSON: nothing to report here. The caller compares with MetricKit's own count and logs a shortfall.
    guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return [] }
    let span = period(root, received: received)
    let kinds: [(String, HealthKind)] = [
      ("crashDiagnostics", .crash), ("hangDiagnostics", .hang), ("appLaunchDiagnostics", .launch),
    ]
    var out: [HealthReport] = []
    for (key, kind) in kinds {
      let list = (root[key] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
      for (slot, item) in list.enumerated() {
        let meta = item["diagnosticMetaData"] as? [String: Any] ?? [:]
        var raw = HealthRaw(kind: kind, when: span.when, from: span.from, slot: slot)
        raw.version = meta["appVersion"] as? String
        raw.build = meta["appBuildVersion"] as? String
        raw.system = meta["osVersion"] as? String
        raw.device = meta["deviceType"] as? String
        switch kind {
        case .crash:
          raw.exceptionType = number(meta["exceptionType"])
          raw.exceptionCode = number(meta["exceptionCode"])
          raw.signal = number(meta["signal"])
          raw.reason = meta["terminationReason"] as? String
          // An uncaught Objective-C exception (iOS 17): only its name is read, never its
          // message, which can hold whatever the app was handling.
          // https://developer.apple.com/documentation/metrickit/mxcrashdiagnosticobjectivecexceptionreason
          let thrown = meta.first { $0.key.lowercased().contains("exceptionreason") }?.value as? [String: Any]
          raw.exception = (thrown?["exceptionName"] ?? thrown?["name"]) as? String
        case .hang:
          raw.seconds = seconds(meta["hangDuration"] ?? item["hangDuration"])
        default:
          raw.seconds = seconds(meta["launchDuration"] ?? item["launchDuration"])
        }
        let stack = frames(item["callStackTree"] as? [String: Any] ?? [:], app: app)
        raw.frames = stack.top
        raw.ownFrames = stack.own
        out.append(build(raw))
      }
    }
    return out
  }

  /// The daily counts in one metric payload: how the app ended, and how fast it launched.
  static func metrics(_ json: Data, received: Date) -> [HealthReport] {
    // Not JSON: nothing to report. A day's counts are not worth more than that.
    guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return [] }
    let span = period(root, received: received)
    let meta = root["metaData"] as? [String: Any] ?? [:]
    var base = HealthRaw(kind: .exits, when: span.when, from: span.from)
    base.version = (root["appVersion"] ?? meta["appVersion"]) as? String
    base.build = meta["appBuildVersion"] as? String
    base.system = meta["osVersion"] as? String
    base.device = meta["deviceType"] as? String
    var out: [HealthReport] = []
    // https://developer.apple.com/documentation/metrickit/mxappexitmetric
    if let exits = root["applicationExitMetrics"] as? [String: Any] {
      var raw = base
      for (side, prefix) in [("foregroundExitData", "fg"), ("backgroundExitData", "bg")] {
        for (key, value) in exits[side] as? [String: Any] ?? [:] {
          guard let name = exitName(key), let count = number(value), count > 0 else { continue }
          raw.counts["\(prefix)_\(name)"] = count
        }
      }
      out.append(build(raw))
    }
    // https://developer.apple.com/documentation/metrickit/mxapplaunchmetric
    let launch = (root["applicationLaunchMetrics"] as? [String: Any])?["histogrammedTimeToFirstDrawKey"] as? [String: Any]
    if let buckets = launch?["histogramValue"] as? [String: Any] {
      var launches = 0
      var slowest: Double?
      for bucket in buckets.values.compactMap({ $0 as? [String: Any] }) {
        guard let count = number(bucket["bucketCount"]), count > 0 else { continue }
        launches += count
        if let end = seconds(bucket["bucketEnd"]) { slowest = max(slowest ?? 0, end) }
      }
      if launches > 0 {
        var raw = base
        raw.kind = .launchTimes
        raw.counts = ["launches": launches]
        raw.seconds = slowest
        out.append(build(raw))
      }
    }
    // https://developer.apple.com/documentation/metrickit/mxmemorymetric
    if let memory = root["memoryMetrics"] as? [String: Any] {
      var raw = base
      raw.kind = .memory
      if let peak = megabytes(memory["peakMemoryUsage"]) { raw.counts["peak_mb"] = Int(peak.rounded()) }
      let suspended = (memory["averageSuspendedMemory"] as? [String: Any])?["averageValue"] ?? memory["averageSuspendedMemory"]
      if let average = megabytes(suspended) { raw.counts["suspended_mb"] = Int(average.rounded()) }
      if !raw.counts.isEmpty { out.append(build(raw)) }
    }
    return out
  }

  /// The names in a payload's JSON, and no values: logged when the JSON gave fewer reports
  /// than MetricKit's own lists hold, to show what a new iOS calls things.
  static func shape(_ json: Data) -> String {
    // Not JSON: that is the whole finding.
    guard let root = (try? JSONSerialization.jsonObject(with: json)) as? [String: Any] else { return "not JSON" }
    var names = Set(root.keys)
    for value in root.values {
      guard let first = (value as? [Any])?.first as? [String: Any] else { continue }
      names.formUnion(first.keys)
      names.formUnion((first["diagnosticMetaData"] as? [String: Any] ?? [:]).keys)
    }
    return names.map { word($0) }.filter { !$0.isEmpty }.sorted().prefix(40).joined(separator: ",")
  }

  // MARK: The call stack

  /// The top of the stack that crashed or hung, the latest call first, and the first frames
  /// in the app's own code.
  ///
  /// Apple documents the tree: `callStacks`, each with `threadAttributed` and
  /// `callStackRootFrames`; a frame has `binaryName`, `address`,
  /// `offsetIntoBinaryTextSegment` and `subFrames`.
  /// https://developer.apple.com/documentation/metrickit/mxcallstacktree/jsonrepresentation()
  /// Not documented, but seen in real payloads: with `callStackPerThread` (a crash) the root
  /// frame is the latest call and each sub-frame is its caller; without it (a hang) the
  /// root is where the thread began, and the sub-frames are what it called.
  static func frames(_ tree: [String: Any], app: String, limit: Int = 8) -> (top: [String], own: [String]) {
    let stacks = (tree["callStacks"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    guard let stack = stacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? stacks.first else {
      return ([], [])
    }
    let perThread = tree["callStackPerThread"] as? Bool ?? true
    // Where there is a choice, a hang follows the branch that was seen most often.
    let pick: ([[String: Any]]) -> [String: Any]? = { list in
      perThread ? list.first : list.max { (number($0["sampleCount"]) ?? 0) < (number($1["sampleCount"]) ?? 0) }
    }
    var chain: [[String: Any]] = []
    var next = pick((stack["callStackRootFrames"] as? [Any] ?? []).compactMap { $0 as? [String: Any] })
    // A loop, not recursion: a stack can be thousands of frames deep.
    while let frame = next, chain.count < 4000 {
      chain.append(frame)
      next = pick((frame["subFrames"] as? [Any] ?? []).compactMap { $0 as? [String: Any] })
    }
    if !perThread { chain.reverse() }
    let parts = chain.compactMap { self.frame($0) }
    let mine = binary(app) ?? "Sidekick"
    // A debug build keeps the app's code in "Sidekick.debug.dylib".
    let own = parts.filter { $0.name == mine || $0.name.hasPrefix(mine + ".") }
    return (parts.prefix(limit).map { $0.text }, own.prefix(3).map { $0.text })
  }

  /// The same, from the JSON of one `MXCallStackTree`, which has the tree under `callStackTree`.
  static func frames(treeJSON: Data, app: String) -> (top: [String], own: [String]) {
    // A tree too deep for the JSON reader: the report goes without frames.
    let root = (try? JSONSerialization.jsonObject(with: treeJSON)) as? [String: Any] ?? [:]
    return frames(root["callStackTree"] as? [String: Any] ?? root, app: app)
  }

  /// One frame as `binaryName+offset`. In real payloads `offsetIntoBinaryTextSegment` holds
  /// the address the binary was loaded at (above 4 GB on an iPhone), not an offset; the
  /// offset is then the frame's address minus it. Apple's own example has a true offset.
  static func frame(_ frame: [String: Any]) -> (name: String, text: String)? {
    guard let name = binary(frame["binaryName"] as? String) else { return nil }
    let address = number(frame["address"])
    var offset = number(frame["offsetIntoBinaryTextSegment"])
    if let base = offset, let address, base >= 0x1_0000_0000, address >= base { offset = address - base }
    guard let offset, offset >= 0 else { return (name, name) }
    return (name, "\(name)+\(offset)")
  }

  // MARK: What is kept

  /// Every text MetricKit gave goes through here, so that only what is known to be safe
  /// leaves the phone. A value that is not what it should be is dropped, not passed on.
  static func build(_ raw: HealthRaw) -> HealthReport {
    var report = HealthReport(kind: raw.kind, when: raw.when, from: raw.from, slot: raw.slot)
    report.version = plain(raw.version, max: 24)
    report.build = plain(raw.build, max: 24)
    report.system = plain(raw.system)
    report.device = plain(raw.device, max: 24)
    report.exceptionType = raw.exceptionType
    report.exceptionCode = raw.exceptionCode
    report.signal = raw.signal
    report.reason = phrase(raw.reason)
    report.exception = word(raw.exception ?? "")
    if let seconds = raw.seconds, seconds.isFinite, seconds >= 0 { report.seconds = seconds }
    report.frames = raw.frames
    report.ownFrames = raw.ownFrames
    report.counts = raw.counts
    return report
  }

  private static let letters = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"
  private static let plainSet = CharacterSet(charactersIn: letters + " ._,()-")
  private static let phraseSet = CharacterSet(charactersIn: letters + " ._,():-")
  private static let nameSet = CharacterSet(charactersIn: letters + "._-+")
  private static let wordSet = CharacterSet(charactersIn: letters + "_.")

  /// A version, a model or a system name ("iPhone OS 17.4 (21E219)", "iPhone15,2"): kept
  /// only when every character is one such a value is made of, and it is short.
  static func plain(_ text: String?, max: Int = 40) -> String {
    guard let text, text.count <= max, text.unicodeScalars.allSatisfy({ plainSet.contains($0) }) else { return "" }
    return text.trimmingCharacters(in: .whitespaces)
  }

  /// A system sentence such as "Namespace SIGNAL, Code 0xb Segmentation fault: 11": kept up
  /// to the first character that could start a path or a bundle ID in brackets, and also cut
  /// before the first word with a dot in it, so a bare bundle ID or file name never gets through.
  static func phrase(_ text: String?, max: Int = 80) -> String {
    var kept = ""
    for scalar in (text ?? "").unicodeScalars.prefix(max) {
      guard phraseSet.contains(scalar) else { break }
      kept.unicodeScalars.append(scalar)
    }
    let words = kept.split(separator: " ", omittingEmptySubsequences: false)
    let safe = words.prefix { !$0.contains(".") }
    return safe.joined(separator: " ").trimmingCharacters(in: .whitespaces)
  }

  /// One name, such as "NSRangeException" or a JSON key: kept only when it is nothing else.
  static func word(_ text: String, max: Int = 60) -> String {
    guard text.count <= max, text.unicodeScalars.allSatisfy({ wordSet.contains($0) }) else { return "" }
    return text
  }

  /// A binary's name. Of a path only the last part is kept, and a character that does not
  /// belong in a name becomes "_".
  static func binary(_ text: String?) -> String? {
    guard let last = text?.split(separator: "/").last else { return nil }
    var kept = ""
    for scalar in last.unicodeScalars.prefix(40) {
      kept.unicodeScalars.append(nameSet.contains(scalar) ? scalar : "_")
    }
    return kept.isEmpty ? nil : kept
  }

  /// "cumulativeBadAccessExitCount" is "bad_access"; anything else is not an exit count.
  static func exitName(_ key: String) -> String? {
    guard key.hasPrefix("cumulative"), key.hasSuffix("ExitCount") else { return nil }
    let middle = Array(key.dropFirst("cumulative".count).dropLast("ExitCount".count))
    guard !middle.isEmpty, middle.count <= 60, middle.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else {
      return nil
    }
    var out = ""
    for (index, character) in middle.enumerated() {
      let previousLower = index > 0 && !middle[index - 1].isUppercase
      let nextLower = index + 1 < middle.count && middle[index + 1].isLowercase
      // A new word starts at a capital after a small letter, and at the last capital of a run ("CPUResource").
      if character.isUppercase, index > 0, previousLower || nextLower { out.append("_") }
      out.append(contentsOf: character.lowercased())
    }
    return out
  }

  // MARK: Values

  /// The payload's period. `when` is its end, and never later than the moment it arrived.
  static func period(_ root: [String: Any], received: Date) -> (when: Date, from: Date?) {
    let when = min(date(root["timeStampEnd"]) ?? received, received)
    guard let begin = date(root["timeStampBegin"]), when.timeIntervalSince(begin) > 60 else { return (when, nil) }
    return (when, begin)
  }

  /// "2026-12-18 07:02:00 +0000", as MetricKit writes a time.
  static func date(_ value: Any?) -> Date? {
    guard let text = value as? String else { return nil }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = TimeZone(secondsFromGMT: 0)
    for format in ["yyyy-MM-dd HH:mm:ss Z", "yyyy-MM-dd HH:mm:ss"] {
      formatter.dateFormat = format
      if let date = formatter.date(from: text) { return date }
    }
    return ISO8601DateFormatter().date(from: text)
  }

  static func iso(_ date: Date) -> String {
    ISO8601DateFormatter().string(from: date)
  }

  static func number(_ value: Any?) -> Int? {
    if let number = value as? NSNumber { return number.intValue }
    if let text = value as? String { return Int(text) }
    return nil
  }

  /// A length of time as MetricKit writes it: "20 sec", "1,010 ms". A bare number is seconds.
  static func seconds(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue }
    guard let text = value as? String else { return nil }
    var digits = ""
    var unit = ""
    for character in text where !character.isWhitespace {
      if unit.isEmpty, character.isASCII, character.isNumber || character == "." || character == "," {
        digits.append(character)
      } else {
        unit.append(character)
      }
    }
    if let comma = digits.lastIndex(of: ",") {
      let dot = digits.lastIndex(of: ".")
      let after = digits.distance(from: comma, to: digits.endIndex) - 1
      if let dot, dot < comma {
        // "1.234,5": the comma is the decimal mark.
        digits = digits.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
      } else if dot != nil || after == 3 {
        // "1,234.5" and "1,010": the comma groups thousands.
        digits = digits.replacingOccurrences(of: ",", with: "")
      } else {
        digits = digits.replacingOccurrences(of: ",", with: ".")
      }
    }
    guard let amount = Double(digits) else { return nil }
    switch unit.lowercased() {
    case "", "s", "sec", "secs", "second", "seconds": return amount
    case "ms", "msec": return amount / 1000
    case "\u{00B5}s", "\u{03BC}s", "us": return amount / 1_000_000
    case "ns": return amount / 1_000_000_000
    case "min", "mins": return amount * 60
    case "h", "hr", "hrs": return amount * 3600
    default: return nil
    }
  }

  /// An amount of memory as MetricKit writes it ("184,320 kB", "1.2 GB"), in megabytes. A
  /// bare number is bytes.
  static func megabytes(_ value: Any?) -> Double? {
    if let number = value as? NSNumber { return number.doubleValue / 1_048_576 }
    guard let text = value as? String else { return nil }
    var digits = ""
    var unit = ""
    for character in text where !character.isWhitespace {
      if unit.isEmpty, character.isASCII, character.isNumber || character == "." || character == "," {
        digits.append(character)
      } else {
        unit.append(character)
      }
    }
    // The same reading of "," as `seconds`: a thousands mark unless it is the decimal mark.
    if let comma = digits.lastIndex(of: ",") {
      let dot = digits.lastIndex(of: ".")
      let after = digits.distance(from: comma, to: digits.endIndex) - 1
      if let dot, dot < comma {
        digits = digits.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
      } else if dot != nil || after == 3 {
        digits = digits.replacingOccurrences(of: ",", with: "")
      } else {
        digits = digits.replacingOccurrences(of: ",", with: ".")
      }
    }
    guard let amount = Double(digits), amount.isFinite, amount >= 0 else { return nil }
    switch unit.lowercased() {
    case "", "b", "bytes": return amount / 1_048_576
    case "kb", "kib": return amount / 1024
    case "mb", "mib": return amount
    case "gb", "gib": return amount * 1024
    default: return nil
    }
  }

  static func signalName(_ signal: Int) -> String? {
    switch signal {
    case 4: return "SIGILL"
    case 5: return "SIGTRAP"
    case 6: return "SIGABRT"
    case 8: return "SIGFPE"
    case 9: return "SIGKILL"
    case 10: return "SIGBUS"
    case 11: return "SIGSEGV"
    case 12: return "SIGSYS"
    case 13: return "SIGPIPE"
    case 15: return "SIGTERM"
    default: return nil
    }
  }

  /// FNV-1a, 64 bits: the same text gives the same name on every launch (`Hasher` does not).
  static func fingerprint(_ text: String) -> String {
    var hash: UInt64 = 0xcbf2_9ce4_8422_2325
    for byte in text.utf8 {
      hash ^= UInt64(byte)
      hash = hash &* 0x0000_0100_0000_01b3
    }
    return String(hash, radix: 16)
  }
}
