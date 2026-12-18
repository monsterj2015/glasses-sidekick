import SwiftUI

/// Shown while a Wi-Fi Aware pairing waits for the wearer (wifiAware flag, entitled build only):
/// the code to compare, then Confirm or Cancel. Cancel, or 60 seconds with no answer, keeps the
/// glasses' own Wi-Fi hotspot.
/// https://wearables.developer.meta.com/docs/reference/ios_swift/dat/1.2/mwdatcore_wifiawarepairinghandle
struct WiFiAwareSheet: View {
  @ObservedObject var pairing: WiFiAwarePairing

  var body: some View {
    VStack(spacing: 20) {
      Text("Pair your glasses over Wi-Fi Aware")
        .font(.headline)
        .multilineTextAlignment(.center)
      Text("Note this code, press Confirm, then use it when iOS asks for it.")
        .font(.subheadline)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
      Text(pairing.pairingCode ?? "")
        .font(.system(size: 44, weight: .bold, design: .monospaced))
        .accessibilityIdentifier("wifi_aware_code")
      HStack(spacing: 16) {
        Button("Cancel", role: .cancel) { pairing.cancel() }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("wifi_aware_cancel")
        Button("Confirm") { pairing.confirm() }
          .buttonStyle(.borderedProminent)
          .accessibilityIdentifier("wifi_aware_confirm")
      }
      Text("Without pairing, the camera uses the glasses' own Wi-Fi.")
        .font(.footnote)
        .foregroundStyle(.secondary)
        .multilineTextAlignment(.center)
    }
    .padding(24)
    .presentationDetents([.medium])
    .interactiveDismissDisabled()
  }
}
