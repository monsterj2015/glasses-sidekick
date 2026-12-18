import SwiftUI

/// A glasses warning (battery low, too hot, power limit) as a banner. Shown while the warning
/// is recent; GlassesCamera decides what is worth saying (WarningGate).
struct GlassesWarningBanner: View {
  let warning: GlassesWarning

  private var symbol: String {
    switch warning.kind {
    case .batteryLow, .batteryCritical, .cameraBattery: return "battery.25"
    case .hot, .tooHot: return "thermometer.sun"
    case .powerLimit: return "bolt.trianglebadge.exclamationmark"
    }
  }

  var body: some View {
    HStack(alignment: .top, spacing: 10) {
      Image(systemName: symbol)
        .foregroundStyle(Theme.Palette.warn)
      Text(warning.text)
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: 0)
    }
    .padding(12)
    .foregroundStyle(Theme.Palette.text)
    .background(Theme.Palette.warn.opacity(0.15), in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
    .accessibilityElement(children: .combine)
    .accessibilityLabel(warning.text)
    .accessibilityIdentifier("glasses_warning")
  }
}

/// The banner on Home, while the latest warning is under ten minutes old.
struct GlassesWarningSlot: View {
  @ObservedObject var glasses: GlassesCamera

  var body: some View {
    // Checked again every minute, so the banner goes once it is ten minutes old.
    TimelineView(.periodic(from: .now, by: 60)) { context in
      if let warning = glasses.warning, context.date.timeIntervalSince(warning.at) < 600 {
        GlassesWarningBanner(warning: warning)
      }
    }
  }
}

/// Shows the Wi-Fi Aware pairing code while the glasses wait for it to be confirmed.
struct WiFiAwareHost: ViewModifier {
  @ObservedObject var pairing: WiFiAwarePairing

  func body(content: Content) -> some View {
    content.sheet(
      isPresented: Binding(
        get: { pairing.isAwaitingConfirmation },
        set: { shown in if !shown, pairing.isAwaitingConfirmation { pairing.cancel() } })
    ) {
      WiFiAwareSheet(pairing: pairing)
    }
  }
}
