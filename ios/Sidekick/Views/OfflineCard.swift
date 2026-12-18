import SwiftUI

/// The words of the PC-offline card: what waits on the phone, in the groups Recent shows.
/// Pure, so they are unit tested. The phone test of Dec 18 saw three cards say the same
/// thing in red ("Something went wrong", "1 waiting to send", "PC not reachable ... (502)");
/// now there is this one card, in the calm amber of the PC-offline state.
enum OfflineWords {
  static let title = "PC offline"

  /// One line per group that has something in it; one line about the rules when none has.
  static func lines(_ held: HeldCommands) -> [String] {
    var lines: [String] = []
    if held.kept > 0 {
      lines.append(held.kept == 1 ? "1 note waits here until the PC is back." : "\(held.kept) notes wait here until the PC is back.")
    }
    if held.trying > 0 {
      lines.append(
        held.trying == 1 ? "1 question is being tried for a minute." : "\(held.trying) questions are being tried for a minute.")
    }
    if held.unsent > 0 {
      lines.append(
        held.unsent == 1
          ? "1 question wasn\u{2019}t sent. Tap Send on it once the PC is back."
          : "\(held.unsent) questions weren\u{2019}t sent. Tap Send on each once the PC is back.")
    }
    if lines.isEmpty {
      lines.append("Notes wait here until it is back. Questions are tried for a minute, then wait for a tap on Send.")
    }
    return lines
  }

  static func text(_ held: HeldCommands) -> String { lines(held).joined(separator: " ") }
}

/// The one card Home shows while the PC can't be reached.
struct OfflineCard: View {
  let held: HeldCommands
  let tryNow: () -> Void

  var body: some View {
    Banner(
      symbol: SidekickState.offline.symbol, tint: SidekickState.offline.color, message: OfflineWords.text(held),
      actionTitle: "Try now", action: tryNow
    ) {
      Text(OfflineWords.title)
    }
    .accessibilityIdentifier("offline_card")
  }
}
