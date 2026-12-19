import SwiftUI
import UIKit

// More of the design's pieces: IDs, tags, empty lists, the PC's setup lines and the bars'
// backdrop (Round B.3 Part C).

/// An ID: one line in monospace, cut in the middle when it doesn't fit (never wrapped at a
/// hyphen), and a tap copies it. Copied, its icon turns into a check.
struct CopyableID: View {
  let label: String
  let value: String
  var id: String?
  @State private var copied = false
  /// Counts the taps, so a second copy buzzes again.
  @State private var copies = 0

  var body: some View {
    Button {
      UIPasteboard.general.string = value
      copied = true
      copies += 1
    } label: {
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        Text(label).foregroundStyle(Theme.Palette.text2).fixedSize()
        Spacer(minLength: 12)
        Text(value)
          .font(Theme.Font.mono)
          .foregroundStyle(Theme.Palette.text)
          .lineLimit(1)
          .truncationMode(.middle)
        Image(systemName: copied ? "checkmark" : "doc.on.doc")
          .font(.caption)
          .foregroundStyle(copied ? Theme.Palette.accent : Theme.Palette.text3)
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .sensoryFeedback(Haptics.saved, trigger: copies)
    .onDisappear { copied = false }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(label), \(value)")
    .accessibilityValue(copied ? "Copied" : "")
    .accessibilityHint("Double tap to copy")
    .accessibilityAddTraits(.isButton)
    .accessibilityIdentifier(id ?? label)
  }
}

/// A small coloured tag: "Untested", "Overdue". The word carries the meaning, the colour only
/// helps.
struct TagChip: View {
  let text: String
  var color: Color = Theme.Palette.warn
  var symbol: String?

  var body: some View {
    HStack(spacing: Theme.Space.xs) {
      if let symbol { Image(systemName: symbol).imageScale(.small) }
      Text(text)
    }
    .font(.caption.weight(.semibold))
    .foregroundStyle(color)
    .padding(.horizontal, Theme.Space.s)
    .padding(.vertical, 2)
    .background(color.opacity(Theme.tagFill), in: Capsule())
    .fixedSize()
  }
}

/// An input listed in Meta's docs that hasn't been seen arriving from real glasses.
struct UntestedChip: View {
  var body: some View {
    TagChip(text: "Untested", symbol: "questionmark.circle")
      .accessibilityElement(children: .ignore)
      .accessibilityLabel("Untested on real glasses")
  }
}

/// The PC's side of a feature, folded away: the lines its .env file needs. The everyday text
/// says what a feature does; this says how to switch it on, for whoever sets up the PC.
struct PCSetupRow: View {
  let switches: [String]

  var body: some View {
    DisclosureGroup {
      VStack(alignment: .leading, spacing: Theme.Space.xs) {
        Text("Add to the PC's .env file, then restart the backend:")
          .font(.footnote).foregroundStyle(Theme.Palette.text2)
        ForEach(switches, id: \.self) { line in
          Text(line).font(Theme.Font.mono).foregroundStyle(Theme.Palette.text).textSelection(.enabled)
        }
      }
      .padding(.vertical, Theme.Space.xs)
    } label: {
      Label("PC setup", systemImage: "desktopcomputer").foregroundStyle(Theme.Palette.text2)
    }
    .tint(Theme.Palette.text3)
  }
}

/// What sits behind a header or the tab bar: a blur under the night colour, fading out on its
/// inner edge. With the effects stepped down (Low Power Mode, a warm phone, Reduce Motion) it
/// is the plain night colour, which costs nothing to draw; iOS makes the blur opaque by itself
/// under Reduce Transparency.
struct BarBackdrop: View {
  enum Edge { case top, bottom }
  let softEdge: Edge
  var fade: CGFloat = Theme.Bar.fade
  @EnvironmentObject private var effects: EffectsMonitor

  var body: some View {
    GeometryReader { box in
      let solid = max(0, box.size.height - fade) / max(box.size.height, 1)
      ZStack {
        if effects.level.glass {
          Rectangle().fill(.ultraThinMaterial)
          Theme.Palette.void.opacity(Theme.Bar.tint)
        } else {
          Theme.Palette.void
        }
      }
      .mask { LinearGradient(stops: stops(solid: solid), startPoint: .top, endPoint: .bottom) }
    }
    .allowsHitTesting(false)
  }

  /// Opaque over the bar, fading to nothing over the last `fade` points on the inner edge.
  private func stops(solid: CGFloat) -> [Gradient.Stop] {
    switch softEdge {
    case .bottom:
      return [
        Gradient.Stop(color: .black, location: 0), Gradient.Stop(color: .black, location: solid),
        Gradient.Stop(color: .clear, location: 1),
      ]
    case .top:
      return [
        Gradient.Stop(color: .clear, location: 0), Gradient.Stop(color: .black, location: 1 - solid),
        Gradient.Stop(color: .black, location: 1),
      ]
    }
  }
}

/// What a list says while it has nothing in it: what will show up here, and how to start.
struct EmptyState<Action: View>: View {
  let symbol: String
  let title: String
  let hint: String
  @ViewBuilder var action: () -> Action

  var body: some View {
    VStack(spacing: Theme.Space.s) {
      Image(systemName: symbol)
        .font(.system(size: 26))
        .foregroundStyle(Theme.Palette.text2)
        .frame(width: 64, height: 64)
        .background(Theme.Palette.raised, in: Circle())
        .accessibilityHidden(true)
      Text(title).font(.headline).foregroundStyle(Theme.Palette.text)
      Text(hint)
        .font(.subheadline).foregroundStyle(Theme.Palette.text2).multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
      action()
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, Theme.Space.xxl)
    .accessibilityElement(children: .contain)
  }
}

extension EmptyState where Action == EmptyView {
  init(symbol: String, title: String, hint: String) {
    self.init(symbol: symbol, title: title, hint: hint) { EmptyView() }
  }
}
