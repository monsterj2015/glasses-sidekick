import Foundation

/// How the app was launched. UI tests pass the backend in the environment instead of the Keychain.
struct LaunchOptions {
  var uiTesting = false
  var backendURL: String?
  var token: String?
  var source: SourceKind?
  var mockPortFile: String?
  var command: String?
  /// The app pairs and sets up the mock glasses itself, as it does on a real phone.
  var mockSelf = false
  /// Feature flags to switch on for this launch, such as "inputs,headGestures".
  var flags: String?
  /// New features to switch on for this launch, such as "chips,codes".
  var extras: String?
  /// Brain 2.0 switches to turn on for this launch, such as "offlineBrain".
  var brain: String?

  static func fromProcess() -> LaunchOptions {
    let info = ProcessInfo.processInfo
    let env = info.environment
    return LaunchOptions(
      uiTesting: info.arguments.contains("--ui-testing"),
      backendURL: env["SIDEKICK_BACKEND_URL"],
      token: env["SIDEKICK_TOKEN"],
      source: env["SIDEKICK_SOURCE"].flatMap(SourceKind.init(rawValue:)),
      mockPortFile: env["MWDAT_TEST_SERVER_PORT_FILE"],
      command: env["SIDEKICK_COMMAND"],
      mockSelf: env["SIDEKICK_MOCK_SELF"] == "1",
      flags: env["SIDEKICK_FLAGS"],
      extras: env["SIDEKICK_EXTRAS"],
      brain: env["SIDEKICK_BRAIN"])
  }
}
