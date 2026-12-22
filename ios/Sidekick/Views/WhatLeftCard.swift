import SwiftUI

/// Status: what left this phone today and in the last seven days, by kind and by where it
/// went (Brain 2.0, the "What left my phone" card). Counts and sizes, read when the card shows.
struct WhatLeftCard: View {
  /// The model changes whenever a command is sent or answered, which redraws the counts.
  @EnvironmentObject private var model: AppModel

  var body: some View {
    let lines = Outbound.lines(today: Outbound.shared.today(), week: Outbound.shared.week())
    return GlassCard {
      VStack(alignment: .leading, spacing: 0) {
        Text("What left my phone").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        HStack {
          Spacer()
          Text("Today").frame(width: 96, alignment: .trailing)
          Text("7 days").frame(width: 96, alignment: .trailing)
        }
        .font(.footnote).foregroundStyle(Theme.Palette.text3).padding(.top, 6)
        ForEach(lines) { line in
          HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 1) {
              Text(line.title).font(.subheadline)
              Text("to \(line.to)").font(.footnote).foregroundStyle(Theme.Palette.text3)
            }
            Spacer(minLength: 8)
            Text(line.today).font(.subheadline.monospacedDigit()).frame(width: 96, alignment: .trailing)
              .accessibilityIdentifier("left_\(line.id)_today")
            Text(line.week).font(.subheadline.monospacedDigit()).frame(width: 96, alignment: .trailing)
              .foregroundStyle(Theme.Palette.text3)
          }
          .padding(.vertical, 5)
        }
        Text(
          "Audio: never. It is turned into words on this phone and stays in a two-minute buffer in memory. Everything to your PC goes over Tailscale. Photos are counted after faces are blurred."
        )
        .font(.footnote).foregroundStyle(Theme.Palette.text3).padding(.vertical, 6)
        .accessibilityIdentifier("left_audio")
        Text(
          "Think hard, plans, the overnight jobs (review, brief and tuning) and a second look at a coach photo that didn\u{2019}t add up: your PC sends what they need, that photo included, to Anthropic, which keeps it for 30 days. \u{201C}Forget that\u{201D} deletes the copies on your PC and phone, not that one."
        )
        .font(.footnote).foregroundStyle(Theme.Palette.text3).padding(.bottom, 6)
        .accessibilityIdentifier("left_kept")
      }
    }
    .accessibilityIdentifier("what_left_card")
  }
}
