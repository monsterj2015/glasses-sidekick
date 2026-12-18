import XCTest

@testable import Sidekick

/// App health: MetricKit's reports cut down to what is safe to send, the counts for the last
/// 24 hours, and what is kept across a restart. The payloads here are made up, in the shape
/// `jsonRepresentation()` gives; the Simulator never delivers a real one.
final class AppHealthTests: XCTestCase {
  // MARK: - Sample payloads

  /// A crash. The stack is as a crash has it: the latest call is the root frame, and real
  /// payloads put the binary's load address in `offsetIntoBinaryTextSegment`. Things that
  /// must never be sent are planted in it: a region, a device name, paths, a bundle ID and
  /// words the app was handling.
  private static let crashJSON = Data(
    #"""
    {
      "timeStampBegin": "2026-12-17 23:02:00 +0000",
      "timeStampEnd": "2026-12-17 23:02:00 +0000",
      "crashDiagnostics": [
        {
          "version": "1.0.0",
          "callStackTree": {
            "callStackPerThread": true,
            "callStacks": [
              {
                "threadAttributed": false,
                "callStackRootFrames": [
                  {
                    "binaryUUID": "00000000-0000-0000-0000-000000000002",
                    "offsetIntoBinaryTextSegment": 8038408192,
                    "sampleCount": 1,
                    "binaryName": "libsystem_pthread.dylib",
                    "address": 8038414632
                  }
                ]
              },
              {
                "threadAttributed": true,
                "callStackRootFrames": [
                  {
                    "binaryUUID": "00000000-0000-0000-0000-000000000001",
                    "offsetIntoBinaryTextSegment": 7501512704,
                    "sampleCount": 1,
                    "binaryName": "libsystem_kernel.dylib",
                    "address": 7501539928,
                    "subFrames": [
                      {
                        "offsetIntoBinaryTextSegment": 4340776960,
                        "binaryName": "/private/var/containers/Bundle/Application/5F1C/Sidekick.app/Sidekick",
                        "address": 4340942264,
                        "subFrames": [
                          {"offsetIntoBinaryTextSegment": 6948, "binaryName": "libdyld.dylib", "address": 7170808612}
                        ]
                      }
                    ]
                  }
                ]
              }
            ]
          },
          "diagnosticMetaData": {
            "appBuildVersion": "412",
            "appVersion": "0.2.0",
            "regionFormat": "QX",
            "deviceName": "Zed's Phone",
            "exceptionType": 10,
            "exceptionCode": 0,
            "signal": 6,
            "terminationReason": "Namespace SIGNAL, Code 6 Abort trap: 6 | /private/var/mobile/hidden.txt",
            "virtualMemoryRegionInfo": "0 is not in any region. REGION DETAIL /private/var/containers/Bundle/Application/5F1C/Sidekick.app/Sidekick",
            "objectiveCexceptionReason": {
              "composedMessage": "note text: buy oat milk",
              "formatString": "%@",
              "arguments": ["buy oat milk"],
              "exceptionName": "NSRangeException",
              "className": "NSException"
            },
            "osVersion": "iPhone OS 26.2 (23C55)",
            "deviceType": "iPhone17,1",
            "bundleIdentifier": "com.example.bait",
            "platformArchitecture": "arm64e"
          }
        }
      ]
    }
    """#.utf8)

  /// A hang. Its stack is a tree from where the thread began; the branch seen most often is
  /// where the time went.
  private static let hangJSON = Data(
    #"""
    {
      "timeStampBegin": "2026-12-18 06:40:10 +0000",
      "timeStampEnd": "2026-12-18 06:40:10 +0000",
      "hangDiagnostics": [
        {
          "version": "1.0.0",
          "callStackTree": {
            "callStackPerThread": false,
            "callStacks": [
              {
                "callStackRootFrames": [
                  {
                    "binaryName": "dyld",
                    "offsetIntoBinaryTextSegment": 24000,
                    "address": 7600024000,
                    "sampleCount": 20,
                    "subFrames": [
                      {
                        "binaryName": "Sidekick",
                        "offsetIntoBinaryTextSegment": 4300000000,
                        "address": 4300011000,
                        "sampleCount": 20,
                        "subFrames": [
                          {"binaryName": "UIKitCore", "offsetIntoBinaryTextSegment": 512, "address": 6800000512, "sampleCount": 2},
                          {
                            "binaryName": "Sidekick",
                            "offsetIntoBinaryTextSegment": 4300000000,
                            "address": 4300098765,
                            "sampleCount": 18,
                            "subFrames": [
                              {
                                "binaryName": "libsystem_kernel.dylib",
                                "offsetIntoBinaryTextSegment": 7501512704,
                                "address": 7501516800,
                                "sampleCount": 18
                              }
                            ]
                          }
                        ]
                      }
                    ]
                  }
                ]
              }
            ]
          },
          "diagnosticMetaData": {
            "appBuildVersion": "412",
            "appVersion": "0.2.0",
            "regionFormat": "QX",
            "osVersion": "iPhone OS 26.2 (23C55)",
            "deviceType": "iPhone17,1",
            "bundleIdentifier": "com.example.bait",
            "hangDuration": "2,400 ms",
            "platformArchitecture": "arm64e"
          }
        }
      ]
    }
    """#.utf8)

  /// The daily report: how the app ended, and how long its launches took.
  private static let metricJSON = Data(
    #"""
    {
      "timeStampBegin": "2026-12-17 08:00:00 +0000",
      "timeStampEnd": "2026-12-18 07:59:00 +0000",
      "appVersion": "0.2.0",
      "metaData": {
        "appBuildVersion": "412",
        "osVersion": "iPhone OS 26.2 (23C55)",
        "regionFormat": "QX",
        "deviceType": "iPhone17,1"
      },
      "applicationExitMetrics": {
        "foregroundExitData": {
          "cumulativeNormalAppExitCount": 5,
          "cumulativeBadAccessExitCount": 1,
          "cumulativeAppWatchdogExitCount": 0
        },
        "backgroundExitData": {
          "cumulativeNormalAppExitCount": 9,
          "cumulativeMemoryPressureExitCount": 2,
          "cumulativeCPUResourceLimitExitCount": 1
        }
      },
      "applicationLaunchMetrics": {
        "histogrammedTimeToFirstDrawKey": {
          "histogramNumBuckets": 2,
          "histogramValue": {
            "0": {"bucketCount": 7, "bucketStart": "400 ms", "bucketEnd": "410 ms"},
            "1": {"bucketCount": 1, "bucketStart": "1,000 ms", "bucketEnd": "1,010 ms"}
          }
        }
      }
    }
    """#.utf8)

  private static func time(_ text: String) -> Date {
    HealthParser.date(text) ?? .distantPast
  }

  /// The morning after the crash, when the phone hands its report over.
  private static let morning = AppHealthTests.time("2026-12-18 08:00:00 +0000")

  /// A clock a test can move, and the reports a test saw leave.
  private final class Fixture {
    var now: Date
    var sent: [HealthReport] = []

    init(now: Date) {
      self.now = now
    }

    @MainActor
    func health(_ store: HealthStore) -> AppHealth {
      let health = AppHealth(store: store, clock: { self.now })
      health.send = { self.sent.append($0) }
      return health
    }
  }

  // MARK: - Reading a payload

  func testACrashPayloadBecomesOneCrashReport() throws {
    let reports = HealthParser.diagnostics(Self.crashJSON, received: Self.morning)
    XCTAssertEqual(reports.count, 1)
    let crash = try XCTUnwrap(reports.first)
    XCTAssertEqual(crash.kind, .crash)
    XCTAssertEqual(crash.when, Self.time("2026-12-17 23:02:00 +0000"))
    XCTAssertNil(crash.from, "The period is a moment, not a day")
    XCTAssertEqual(crash.version, "0.2.0")
    XCTAssertEqual(crash.build, "412")
    XCTAssertEqual(crash.system, "iPhone OS 26.2 (23C55)")
    XCTAssertEqual(crash.device, "iPhone17,1")
    XCTAssertEqual(crash.exceptionType, 10)
    XCTAssertEqual(crash.exceptionCode, 0)
    XCTAssertEqual(crash.signal, 6)
    XCTAssertEqual(crash.reason, "Namespace SIGNAL, Code 6 Abort trap: 6")
    XCTAssertEqual(crash.exception, "NSRangeException")
    // The thread that crashed, the latest call first; the offset is the address minus where
    // the binary was loaded, and a path is cut to the binary's name.
    XCTAssertEqual(crash.frames, ["libsystem_kernel.dylib+27224", "Sidekick+165304", "libdyld.dylib+6948"])
    XCTAssertEqual(crash.ownFrames, ["Sidekick+165304"])
  }

  /// The log line a crash makes, as the PC's log shows it: `health/crash`, this message and
  /// this data, plus `report`.
  func testTheLogLineOfACrash() throws {
    let crash = try XCTUnwrap(HealthParser.diagnostics(Self.crashJSON, received: Self.morning).first)
    XCTAssertEqual(crash.kind.rawValue, "crash")
    XCTAssertEqual(crash.message, "Crashed with SIGABRT at Sidekick+165304")
    XCTAssertEqual(
      crash.data,
      [
        "when": "2026-12-17T23:02:00Z", "app": "0.2.0", "build": "412", "ios": "iPhone OS 26.2 (23C55)",
        "device": "iPhone17,1", "exception_type": "10", "exception_code": "0", "signal": "6",
        "signal_name": "SIGABRT", "reason": "Namespace SIGNAL, Code 6 Abort trap: 6",
        "exception": "NSRangeException",
        "frames": "libsystem_kernel.dylib+27224 Sidekick+165304 libdyld.dylib+6948",
        "app_frames": "Sidekick+165304",
      ])
    var expected = crash.data
    expected["report"] = crash.id
    XCTAssertEqual(crash.logData, expected)
    XCTAssertNotNil(crash.id.range(of: "^[0-9a-f]{1,16}$", options: .regularExpression))
    // The same payload gives the same name on every launch.
    XCTAssertEqual(HealthParser.diagnostics(Self.crashJSON, received: Self.morning.addingTimeInterval(500)).first?.id, crash.id)
  }

  func testAHangPayloadBecomesOneHangReport() throws {
    let reports = HealthParser.diagnostics(Self.hangJSON, received: Self.morning)
    XCTAssertEqual(reports.count, 1)
    let hang = try XCTUnwrap(reports.first)
    XCTAssertEqual(hang.kind, .hang)
    XCTAssertEqual(hang.when, Self.time("2026-12-18 06:40:10 +0000"))
    XCTAssertEqual(hang.seconds ?? 0, 2.4, accuracy: 0.001)
    // The tree is followed along its busiest branch, then turned round: latest call first.
    XCTAssertEqual(hang.frames, ["libsystem_kernel.dylib+4096", "Sidekick+98765", "Sidekick+11000", "dyld+24000"])
    XCTAssertEqual(hang.ownFrames, ["Sidekick+98765", "Sidekick+11000"])
    XCTAssertEqual(hang.message, "Stopped responding for 2.4 s at Sidekick+98765")
    XCTAssertEqual(
      hang.data,
      [
        "when": "2026-12-18T06:40:10Z", "app": "0.2.0", "build": "412", "ios": "iPhone OS 26.2 (23C55)",
        "device": "iPhone17,1", "seconds": "2.4",
        "frames": "libsystem_kernel.dylib+4096 Sidekick+98765 Sidekick+11000 dyld+24000",
        "app_frames": "Sidekick+98765 Sidekick+11000",
      ])
  }

  func testASlowLaunchIsReportedWithItsLength() throws {
    let json = Data(
      #"{"timeStampEnd": "2026-12-18 07:00:00 +0000", "appLaunchDiagnostics": [{"diagnosticMetaData": {"launchDuration": "6 sec"}}]}"#.utf8)
    let launch = try XCTUnwrap(HealthParser.diagnostics(json, received: Self.morning).first)
    XCTAssertEqual(launch.kind, .launch)
    XCTAssertEqual(launch.seconds, 6)
    XCTAssertEqual(launch.message, "Slow launch: 6.0 s")
  }

  func testTheDailyReportGivesExitCountsAndLaunchTimes() throws {
    let reports = HealthParser.metrics(Self.metricJSON, received: Self.morning)
    XCTAssertEqual(reports.map(\.kind), [.exits, .launchTimes])
    let exits = try XCTUnwrap(reports.first)
    // Only the counts that are not zero, named in small letters.
    XCTAssertEqual(
      exits.counts,
      ["fg_normal_app": 5, "fg_bad_access": 1, "bg_normal_app": 9, "bg_memory_pressure": 2, "bg_cpu_resource_limit": 1])
    XCTAssertEqual(exits.message, "Exits in this report: 14 normal, 4 not normal")
    XCTAssertEqual(exits.data["from"], "2026-12-17T08:00:00Z")
    XCTAssertEqual(exits.data["when"], "2026-12-18T07:59:00Z")
    XCTAssertEqual(exits.data["bg_memory_pressure"], "2")
    let launches = try XCTUnwrap(reports.last)
    XCTAssertEqual(launches.counts, ["launches": 8])
    XCTAssertEqual(launches.seconds ?? 0, 1.01, accuracy: 0.001)
    XCTAssertEqual(launches.message, "Launches in this report: 8, the slowest about 1.0 s")
  }

  func testLengthsOfTimeAreReadAsMetricKitWritesThem() {
    XCTAssertEqual(HealthParser.seconds("20 sec"), 20)
    XCTAssertEqual(HealthParser.seconds("1,010 ms") ?? 0, 1.01, accuracy: 0.0001)
    XCTAssertEqual(HealthParser.seconds("2.5 sec"), 2.5)
    XCTAssertEqual(HealthParser.seconds("1.234,5 ms") ?? 0, 1.2345, accuracy: 0.0001)
    XCTAssertEqual(HealthParser.seconds(NSNumber(value: 3)), 3)
    XCTAssertNil(HealthParser.seconds("soon"))
    XCTAssertNil(HealthParser.seconds("12 parsecs"))
    XCTAssertNil(HealthParser.seconds(nil))
  }

  func testExitCountsAreNamedInSmallLetters() {
    XCTAssertEqual(HealthParser.exitName("cumulativeBadAccessExitCount"), "bad_access")
    XCTAssertEqual(HealthParser.exitName("cumulativeCPUResourceLimitExitCount"), "cpu_resource_limit")
    XCTAssertEqual(
      HealthParser.exitName("cumulativeBackgroundURLSessionCompletionTimeoutExitCount"),
      "background_url_session_completion_timeout")
    XCTAssertNil(HealthParser.exitName("somethingElse"))
    XCTAssertNil(HealthParser.exitName("cumulative/etc/passwdExitCount"))
  }

  // MARK: - Nothing personal

  func testNothingPersonalIsSent() {
    let reports =
      HealthParser.diagnostics(Self.crashJSON, received: Self.morning)
      + HealthParser.diagnostics(Self.hangJSON, received: Self.morning)
      + HealthParser.metrics(Self.metricJSON, received: Self.morning)
    XCTAssertEqual(reports.count, 4)
    // Letters, digits and the few marks a version, a model, a frame and a time are made of.
    let allowed = CharacterSet(
      charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ._,():-+_")
    let baits: [String] = [
      "QX", "Zed", "/", "private", "containers", "Application", "5F1C", "hidden", "com.example", "bait", "oat milk",
      "note text", "arm64e", "not in any region", "{",
    ]
    for report in reports {
      // Everything that leaves the phone for this report: the event, the message and the data.
      var sent: [String] = [report.kind.rawValue, report.message]
      sent.append(contentsOf: report.logData.keys)
      sent.append(contentsOf: report.logData.values)
      for text in sent {
        XCTAssertTrue(text.unicodeScalars.allSatisfy { allowed.contains($0) }, "Unexpected characters in: \(text)")
        XCTAssertLessThanOrEqual(text.count, 400)
      }
      // The planted values. (`report`, a hash, is left out: by chance it could hold "5F1C".)
      var plain: [String] = [report.message]
      plain.append(contentsOf: report.data.keys)
      plain.append(contentsOf: report.data.values)
      let all = plain.joined(separator: "\n")
      for bait in baits {
        XCTAssertFalse(all.contains(bait), "\(bait) must not be sent: \(all)")
      }
      XCTAssertNil(report.data["region"])
      XCTAssertNil(report.data["regionFormat"])
    }
  }

  func testAValueThatIsNotWhatItShouldBeIsDropped() {
    var raw = HealthRaw(kind: .crash, when: Self.morning)
    raw.version = "0.2.0 /Users/zed/Documents"
    raw.build = "412; rm -rf"
    raw.system = "iPhone OS 26.2 (23C55)"
    raw.device = String(repeating: "x", count: 200)
    raw.reason = "<RBSTerminateContext| domain:10 code:0x8BADF00D explanation:application<com.example.bait>>"
    raw.exception = "NSRangeException: index 5 beyond bounds of \"buy oat milk\""
    raw.seconds = .infinity
    let report = HealthParser.build(raw)
    XCTAssertEqual(report.version, "")
    XCTAssertEqual(report.build, "")
    XCTAssertEqual(report.system, "iPhone OS 26.2 (23C55)")
    XCTAssertEqual(report.device, "")
    XCTAssertEqual(report.reason, "")
    XCTAssertEqual(report.exception, "")
    XCTAssertNil(report.seconds)
    XCTAssertEqual(HealthParser.phrase("Namespace DYLD, Code 1 Library missing @rpath/Thing"), "Namespace DYLD, Code 1 Library missing")
    XCTAssertEqual(HealthParser.binary("/var/mobile/My App"), "My_App")
    // The names in a payload may be logged, to learn its shape; its values may not.
    let shape = HealthParser.shape(Self.crashJSON)
    XCTAssertTrue(shape.contains("crashDiagnostics"))
    XCTAssertTrue(shape.contains("terminationReason"))
    XCTAssertFalse(shape.contains("QX"))
    XCTAssertFalse(shape.contains("/"))
  }

  // MARK: - Payloads that are not payloads

  func testAMalformedPayloadIsIgnored() {
    let junk: [String] = [
      "", "not json", "[1, 2, 3]", "{\"crashDiagnostics\": \"oops\"}", "{\"hangDiagnostics\": [7, null, \"x\"]}",
      "{\"timeStampEnd\": 12, \"crashDiagnostics\": {\"a\": 1}}", "{\"crashDiagnostics\": [",
    ]
    for text in junk {
      XCTAssertEqual(HealthParser.diagnostics(Data(text.utf8), received: Self.morning), [], text)
      XCTAssertEqual(HealthParser.metrics(Data(text.utf8), received: Self.morning), [], text)
      XCTAssertEqual(HealthParser.frames(treeJSON: Data(text.utf8), app: "Sidekick").top, [], text)
    }
    // A crash with nothing usable in it is still a crash, with what little is known.
    let bare = Data(#"{"crashDiagnostics": [{"diagnosticMetaData": 3, "callStackTree": [1], "extra": {"a": [1]}}]}"#.utf8)
    let reports = HealthParser.diagnostics(bare, received: Self.morning)
    XCTAssertEqual(reports.map(\.kind), [.crash])
    XCTAssertEqual(reports.first?.when, Self.morning, "With no time in the payload, the time it arrived")
    XCTAssertEqual(reports.first?.frames, [])
    XCTAssertEqual(reports.first?.message, "Crashed")
  }

  func testAVeryDeepStackIsReadWithoutRecursion() {
    // 300 frames deep, built from the innermost call outwards.
    var frame: [String: Any] = ["binaryName": "libdyld.dylib", "offsetIntoBinaryTextSegment": 1]
    for depth in 0..<300 {
      frame = ["binaryName": "Sidekick", "offsetIntoBinaryTextSegment": 1000 + depth, "subFrames": [frame]]
    }
    let thread: [String: Any] = ["threadAttributed": true, "callStackRootFrames": [frame]]
    let tree: [String: Any] = ["callStackPerThread": true, "callStacks": [thread]]
    let stack = HealthParser.frames(tree, app: "Sidekick")
    XCTAssertEqual(stack.top.count, 8, "Only the top of the stack is sent")
    XCTAssertEqual(stack.top.first, "Sidekick+1299")
    XCTAssertEqual(stack.own, ["Sidekick+1299", "Sidekick+1298", "Sidekick+1297"])
  }

  // MARK: - The last 24 hours

  func testTheLineOnTheStatusTab() {
    XCTAssertEqual(HealthCounts().line, "0 crashes, 0 hangs, 0 errors in the last 24 hours")
    XCTAssertEqual(HealthCounts(crashes: 1, hangs: 1, errors: 1).line, "1 crash, 1 hang, 1 error in the last 24 hours")
    XCTAssertEqual(HealthCounts(crashes: 0, hangs: 2, errors: 3).line, "0 crashes, 2 hangs, 3 errors in the last 24 hours")
    XCTAssertEqual(
      HealthCounts(errors: HealthState.keepErrors).line, "0 crashes, 0 hangs, \(HealthState.keepErrors)+ errors in the last 24 hours")
  }

  @MainActor
  func testCountsCoverTheLast24HoursOnly() {
    let fixture = Fixture(now: Self.morning)
    let health = fixture.health(.memory())
    // The crash was at 11:02 PM the evening before; the error is logged now, at 8 AM.
    health.take(HealthParser.diagnostics(Self.crashJSON, received: fixture.now))
    health.noteError(source: "upload")
    XCTAssertEqual([health.crashes, health.hangs, health.errors], [1, 0, 1])
    XCTAssertEqual(health.counts(now: fixture.now).line, "1 crash, 0 hangs, 1 error in the last 24 hours")
    XCTAssertEqual(health.latest, Self.time("2026-12-17 23:02:00 +0000"))

    fixture.now = Self.time("2026-12-18 23:01:00 +0000")
    health.refresh()
    XCTAssertEqual([health.crashes, health.errors], [1, 1], "One minute short of 24 hours since the crash")

    fixture.now = Self.time("2026-12-18 23:03:00 +0000")
    health.refresh()
    XCTAssertEqual([health.crashes, health.errors], [0, 1], "The crash is older than 24 hours; the error is not")
    XCTAssertEqual(health.counts(now: fixture.now).line, "0 crashes, 0 hangs, 1 error in the last 24 hours")

    fixture.now = Self.time("2026-12-19 08:00:01 +0000")
    health.refresh()
    XCTAssertEqual([health.crashes, health.errors], [0, 0])
    XCTAssertEqual(health.latest, Self.time("2026-12-17 23:02:00 +0000"), "When the latest crash was is still known")
  }

  func testOnlyTheNewestTimesAreKept() {
    var state = HealthState()
    for index in 0..<(HealthState.keepErrors + 50) {
      let counted = state.addError(source: "upload", now: Self.morning.addingTimeInterval(Double(index)))
      XCTAssertTrue(counted)
    }
    let ignored = state.addError(source: "health", now: Self.morning.addingTimeInterval(600))
    XCTAssertFalse(ignored, "A line about health itself is not an error of the app")
    XCTAssertEqual(state.errors.count, HealthState.keepErrors)
    XCTAssertEqual(state.errors.last, Self.morning.addingTimeInterval(Double(HealthState.keepErrors + 49)))
  }

  // MARK: - Errors

  @MainActor
  func testErrorLinesAreCountedOnceAndHealthLinesAreNot() {
    let fixture = Fixture(now: Self.morning)
    let health = fixture.health(.memory())
    let logger = RemoteLogger()
    logger.onError = { health.noteError(source: $0.source) }
    logger.log("error", "upload", "failed", "timed out")
    // The same line again inside the minute: the logger only counts it, so it is one error.
    logger.log("error", "upload", "failed", "timed out")
    logger.log("error", "dat", "stream_failed")
    logger.log("info", "app", "launch")
    // Health's own trouble is not an error of the app.
    logger.log("error", "health", "save_failed")
    // Expected events are warnings (Round B): the PC off, a mock-only check step, a suspension.
    logger.log("warning", "command", "queued", "PC not reachable.")
    logger.log("warning", "pocket", "was_suspended", "40 s")
    XCTAssertEqual(health.errors, 2)
    XCTAssertEqual(health.counts(now: fixture.now).line, "0 crashes, 0 hangs, 2 errors in the last 24 hours")
  }

  // MARK: - Kept across a restart

  @MainActor
  func testCountsAndUnsentReportsSurviveARestart() throws {
    let store = HealthStore.memory()
    let fixture = Fixture(now: Self.morning)
    let crash = try XCTUnwrap(HealthParser.diagnostics(Self.crashJSON, received: fixture.now).first)
    let hang = try XCTUnwrap(HealthParser.diagnostics(Self.hangJSON, received: fixture.now).first)

    let first = fixture.health(store)
    first.take([crash, hang])
    first.noteError(source: "dat")
    XCTAssertEqual(fixture.sent, [crash, hang])

    // The app starts again: the same counts, and both reports still waiting for the PC.
    let second = fixture.health(store)
    XCTAssertEqual([second.crashes, second.hangs, second.errors], [1, 1, 1])
    XCTAssertEqual(second.state, first.state)
    XCTAssertEqual(second.state.pending, [crash, hang])

    // MetricKit hands the same payload over again: not counted and not sent a second time.
    fixture.sent = []
    second.take([crash])
    XCTAssertEqual(second.crashes, 1)
    XCTAssertEqual(fixture.sent, [])

    // The PC takes the crash's line. Other lines, and lines from other sources, change nothing.
    second.sent([
      LogEntry(ts: "", level: "info", source: "app", event: "launch", message: "", data: ["report": hang.id]),
      LogEntry(ts: "", level: "info", source: "health", event: "crash", message: crash.message, data: crash.logData),
    ])
    let third = fixture.health(store)
    XCTAssertEqual(third.state.pending, [hang], "Only the hang is still to be sent")
    XCTAssertEqual([third.crashes, third.hangs, third.errors], [1, 1, 1], "Sending a report does not change the counts")
  }

  @MainActor
  func testAStoreThatCannotBeReadStartsEmpty() {
    let store = HealthStore.memory()
    store.save(Data("not a saved state".utf8))
    let health = Fixture(now: Self.morning).health(store)
    XCTAssertEqual(health.state, HealthState())
    XCTAssertEqual([health.crashes, health.hangs, health.errors], [0, 0, 0])
  }

  // MARK: - Round A.3 review fixes

  func testABareBundleIDInTheReasonIsCutOff() {
    XCTAssertEqual(HealthParser.phrase("Namespace SIGNAL, Code 6 Abort trap: 6"), "Namespace SIGNAL, Code 6 Abort trap: 6")
    XCTAssertEqual(HealthParser.phrase("Namespace SIGNAL, Code 6 com.example.bait"), "Namespace SIGNAL, Code 6")
    XCTAssertEqual(HealthParser.phrase("Namespace SIGNAL, Code 6 <com.example.bait>"), "Namespace SIGNAL, Code 6")
    XCTAssertEqual(HealthParser.phrase("notes.txt was open"), "")
  }

  func testTwoReportsWithTheSameContentHaveDifferentNamesWhenTheirSlotsDiffer() {
    var one = HealthReport(kind: .crash, when: Date(timeIntervalSince1970: 0), from: nil, slot: 0)
    one.signal = 6
    var two = one
    XCTAssertEqual(one.id, two.id)
    two.slot += 1000
    XCTAssertNotEqual(one.id, two.id)
  }
}
