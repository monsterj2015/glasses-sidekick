import SwiftUI

/// A spinner for "loading": the system one on a phone. In the UI tests a still mark instead:
/// XCTest waits for the app's animations to end before every tap, up to 30 s, and a spinner
/// never ends (the Brain item's photo placeholder held a test for 31 s in run 50312494114).
struct Spinner: View {
  var body: some View {
    if UITestMode.active {
      Image(systemName: "circle.dotted").foregroundStyle(Theme.Palette.text3)
        .accessibilityLabel("Loading")
    } else {
      ProgressView()
    }
  }
}
