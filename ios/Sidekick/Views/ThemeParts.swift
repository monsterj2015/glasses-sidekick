import SwiftUI
import UIKit

// The design's small pieces, built on the tokens in Theme.swift.

/// A panel. Layered glass at the full and calm effects levels, a plain opaque panel below
/// that. Either way it is 94% opaque or more, so text on it reads the same outdoors.
struct GlassCard<Content: View>: View {
  var tint: Color?
  var padding: CGFloat = 14
  @ViewBuilder var content: Content
  @EnvironmentObject private var effects: EffectsMonitor
  @Environment(\.colorSchemeContrast) private var contrast

  private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous) }
  private var glass: Bool { effects.level.glass && contrast != .increased }

  var body: some View {
    content
      .padding(padding)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background {
        if glass {
          shape.fill(.ultraThinMaterial)
          shape.fill(Theme.Palette.surface.opacity(0.94))
          shape.fill(
            LinearGradient(
              stops: [
                .init(color: .white.opacity(0.045), location: 0), .init(color: .white.opacity(0.01), location: 0.44),
              ], startPoint: .top, endPoint: .bottom))
        } else {
          shape.fill(Theme.Palette.surface)
        }
      }
      .overlay {
        shape.strokeBorder(
          tint?.opacity(0.5) ?? (contrast == .increased ? Theme.Palette.outline : Theme.Palette.glassEdge), lineWidth: 1)
      }
      .compositingGroup()
      .shadow(color: .black.opacity(glass ? 0.30 : 0), radius: 14, y: 10)
  }
}

struct Chip: View {
  let title: String
  let symbol: String
  var tint: Color = Theme.Palette.text2
  var showsMenuCaret = false

  var body: some View {
    HStack(spacing: 6) {
      Image(systemName: symbol).foregroundStyle(tint)
      Text(title).fontWeight(.medium).foregroundStyle(Theme.Palette.text)
        .multilineTextAlignment(.leading)
      if showsMenuCaret {
        Image(systemName: "chevron.down").font(.caption2).foregroundStyle(Theme.Palette.text3)
      }
    }
    .font(.subheadline)
    .padding(.horizontal, 12)
    .frame(minHeight: 36)
    .background(Theme.Palette.surface, in: Capsule())
    .overlay { Capsule().strokeBorder(Theme.Palette.hairline) }
    .frame(minHeight: 44)
    .contentShape(Rectangle())
  }
}

/// The large title at the top of a tab, drawn by the app so its width can be chosen.
struct ScreenTitle: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(Theme.Font.title)
      .foregroundStyle(Theme.Palette.text)
      // One line, shrinking rather than breaking: at the largest text with Bold Text the Dec 19
      // phone test saw "Side-" over "kick". Every tab's title is one word.
      .lineLimit(1)
      .minimumScaleFactor(0.5)
      .layoutPriority(1)
      .accessibilityAddTraits(.isHeader)
  }
}

struct SectionLabel: View {
  let text: String
  var tint: Color = Theme.Palette.text3
  init(_ text: String, tint: Color = Theme.Palette.text3) {
    self.text = text
    self.tint = tint
  }

  var body: some View {
    Text(text)
      .font(Theme.Font.label)
      .foregroundStyle(tint)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 4)
      .padding(.top, 8)
      .accessibilityAddTraits(.isHeader)
  }
}

struct StatRow: View {
  let label: String
  let value: String
  var mono = false
  var id: String?

  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(label).foregroundStyle(Theme.Palette.text2)
      Spacer(minLength: 12)
      Text(value)
        .font(mono ? Theme.Font.mono : .callout)
        .foregroundStyle(Theme.Palette.text)
        .multilineTextAlignment(.trailing)
    }
    .frame(minHeight: 44)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(id ?? label)
  }
}

struct StatTile: View {
  let title: String
  let symbol: String
  let value: String
  let detail: String
  var dot: Color?
  var id: String?

  var body: some View {
    GlassCard(padding: 12) {
      VStack(alignment: .leading, spacing: 6) {
        Label(title, systemImage: symbol).font(.footnote.weight(.medium)).foregroundStyle(Theme.Palette.text2)
        HStack(spacing: 7) {
          if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
          Text(value).font(.headline).foregroundStyle(Theme.Palette.text)
        }
        Text(detail).font(.footnote).foregroundStyle(Theme.Palette.text3).lineLimit(2)
      }
    }
    .accessibilityElement(children: .ignore)
    // The value is spoken in lower case ("Backend connected"), as a sentence would have it.
    .accessibilityLabel("\(title) \(value.lowercased()). \(detail)")
    .accessibilityIdentifier(id ?? title)
  }
}

/// How much of the monthly budget is spent. Aqua, amber from 80%, red at 100%.
/// The month's spending as a ring: aqua, amber from 80% of the budget, red when it is used
/// up. A short amber tick marks 80%. The percent is written in the middle, so the colour is
/// never the only sign.
struct RingGauge: View {
  let fraction: Double
  var side: CGFloat = 112
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var shown: Double = 0

  nonisolated static var warnAt: Double { 0.8 }

  /// Where the 80% tick starts and ends, as offsets from the centre of a ring of this radius.
  nonisolated static func tick(radius: Double, length: Double = 15) -> (from: CGPoint, to: CGPoint) {
    let angle = (warnAt * 360 - 90) * Double.pi / 180
    let near = radius - length / 2
    let far = radius + length / 2
    return (
      CGPoint(x: cos(angle) * near, y: sin(angle) * near), CGPoint(x: cos(angle) * far, y: sin(angle) * far)
    )
  }

  var body: some View {
    let color = BudgetBar.color(fraction: fraction)
    let radius = Double(side) / 2 - 9
    ZStack {
      // Forty fine marks around the outside.
      ForEach(0..<40, id: \.self) { index in
        Rectangle().fill(Theme.Palette.hairline).frame(width: 1, height: 4)
          .offset(y: -side / 2 + 2)
          .rotationEffect(.degrees(Double(index) * 9))
      }
      Circle().stroke(Theme.Palette.raised, lineWidth: 9).padding(9)
      Circle().trim(from: 0, to: max(shown, shown > 0 ? 0.012 : 0))
        .stroke(color, style: StrokeStyle(lineWidth: 9, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .padding(9)
        .shadow(color: color.opacity(0.5), radius: 6)
      Path { path in
        let mark = Self.tick(radius: radius)
        let middle = Double(side) / 2
        path.move(to: CGPoint(x: middle + mark.from.x, y: middle + mark.from.y))
        path.addLine(to: CGPoint(x: middle + mark.to.x, y: middle + mark.to.y))
      }
      .stroke(Theme.Palette.warn, style: StrokeStyle(lineWidth: 2, lineCap: .round))
      VStack(spacing: 0) {
        Text("\(Int((fraction * 100).rounded()))%")
          .font(.system(size: 26, weight: .bold).width(.expanded)).monospacedDigit()
          .foregroundStyle(fraction >= Self.warnAt ? color : Theme.Palette.text)
          .contentTransition(.numericText())
        // The ring stays one size, so at the largest text the caption would be cut off: the
        // card's own words ("of $15.00") say it there, and VoiceOver reads the whole label.
        if !typeSize.isAccessibilitySize {
          Text("of budget").font(.caption2).foregroundStyle(Theme.Palette.text3)
        }
      }
    }
    .frame(width: side, height: side)
    .onAppear { sweep() }
    .onChange(of: fraction) { _, _ in sweep() }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("\(Int((fraction * 100).rounded())) percent of budget used")
  }

  private func sweep() {
    if reduceMotion {
      shown = fraction
    } else {
      withAnimation(.easeOut(duration: 1.2)) { shown = fraction }
    }
  }
}

struct BudgetBar: View {
  let spent: Double
  let cap: Double
  var warnAt = 0.8

  nonisolated static func fraction(spent: Double, cap: Double) -> Double {
    guard cap > 0 else { return 0 }
    return min(1, max(0, spent / cap))
  }

  nonisolated static func color(fraction: Double, warnAt: Double = 0.8) -> Color {
    if fraction >= 1 { return Theme.Palette.bad }
    return fraction >= warnAt ? Theme.Palette.warn : Theme.Palette.accent
  }

  var body: some View {
    let fraction = Self.fraction(spent: spent, cap: cap)
    GeometryReader { box in
      ZStack(alignment: .leading) {
        Capsule().fill(Theme.Palette.raised)
        Capsule().fill(Self.color(fraction: fraction, warnAt: warnAt))
          .frame(width: max(CGFloat(fraction > 0 ? 10 : 0), box.size.width * CGFloat(fraction)))
        Rectangle().fill(Theme.Palette.warn).frame(width: 2, height: 18)
          .offset(x: box.size.width * CGFloat(warnAt) - 1)
      }
    }
    .frame(height: 10)
    .padding(.vertical, 4)
    .accessibilityElement()
    .accessibilityLabel("\(Int((fraction * 100).rounded())) percent of budget used")
  }
}

/// The days left on a 7-day signature, one segment a day.
struct DaysBar: View {
  let left: Int?
  var of = 7

  nonisolated static func color(left: Int?) -> Color {
    guard let left else { return Theme.Palette.raised }
    if left <= 0 { return Theme.Palette.bad }
    return left <= 2 ? Theme.Palette.warn : Theme.Palette.accent
  }

  var body: some View {
    HStack(spacing: 5) {
      ForEach(0..<of, id: \.self) { index in
        Capsule().fill(index < (left ?? 0) ? Self.color(left: left) : Theme.Palette.raised).frame(height: 8)
      }
    }
    .accessibilityElement()
    .accessibilityLabel(left.map { "\($0) of \(of) days left" } ?? "No signing profile")
  }
}

/// The offline and error card: what happened, what to do, and one action.
struct Banner<Title: View>: View {
  let symbol: String
  let tint: Color
  var message: String
  var actionTitle: String?
  var action: (() -> Void)?
  @ViewBuilder var title: Title

  var body: some View {
    GlassCard(tint: tint) {
      VStack(alignment: .leading, spacing: 8) {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
          Image(systemName: symbol).foregroundStyle(tint)
          title.font(.headline).foregroundStyle(Theme.Palette.text)
        }
        Text(message).font(.subheadline).foregroundStyle(Theme.Palette.text2)
        if let actionTitle, let action {
          Button(actionTitle, action: action)
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
      }
    }
  }
}

/// A text field in the design's style. The caller supplies the field so that it can be a
/// plain or a secure one and keep its own identifier.
struct ThemedField<Field: View>: View {
  let label: String
  var focused = false
  @ViewBuilder var field: Field

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(label).font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
      field
        .foregroundStyle(Theme.Palette.text)
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous)
            .strokeBorder(focused ? Theme.Palette.accent : Theme.Palette.hairline, lineWidth: 1)
        }
    }
  }
}

/// Plain words for the Status tab. The SDK's own names for its states ("started",
/// "RegistrationState...") are never shown as they are.
enum StatusWords {
  /// The PC's short name: the first part of its address. The full address shows on a tap.
  static func pcName(host: String?) -> String {
    guard let host, !host.isEmpty else { return "Not set" }
    // An address made of numbers has no short form.
    if host.allSatisfy({ $0.isNumber || $0 == "." }) || host.contains(":") { return host }
    return host.split(separator: ".").first.map(String.init) ?? host
  }

  static func glasses(source: SourceKind, deviceActive: Bool) -> String {
    switch source {
    case .mockGlasses: return "Mock glasses"
    case .phoneCamera: return "Phone camera"
    case .testImage: return "Test image"
    case .glasses: return deviceActive ? "Ready" : "Not connected"
    }
  }

  static func session(_ raw: String) -> String {
    let text = raw.lowercased()
    if text.contains("starting") { return "Starting" }
    if text.contains("started") || text.contains("running") { return "Running" }
    if text.contains("paus") { return "Paused" }
    if text.contains("stopping") { return "Stopping" }
    if text.contains("stopped") { return "Stopped" }
    if text.contains("idle") { return "Not started" }
    return "Unknown"
  }

  static func stream(_ raw: String) -> String {
    let text = raw.lowercased()
    if text.contains("streaming") { return "Camera running" }
    if text.contains("waiting") { return "Waiting for the glasses" }
    if text.contains("starting") { return "Starting" }
    if text.contains("paus") { return "Paused" }
    if text.contains("stopping") { return "Stopping" }
    if text.contains("stopped") { return "Camera off" }
    return "Unknown"
  }

  static func registration(_ raw: String) -> String {
    let text = raw.lowercased()
    if text.contains("unregister") || text.contains("unavailable") || text.contains("unknown") {
      return "Not linked to the Meta AI app"
    }
    if text.contains("registering") { return "Linking to the Meta AI app" }
    if text.contains("registered") { return "Linked to the Meta AI app" }
    return "Not linked to the Meta AI app"
  }

  /// A line on how to get a better offline voice, when the phone only has a standard one.
  static func voiceHint(for name: String) -> String? {
    guard name.contains("(standard)") || name == "none" else { return nil }
    return "For a better offline voice, open iPhone Settings > Accessibility > Spoken Content (called Read & Speak on newer iOS) > Voices > English, and download a Premium voice."
  }
}

extension View {
  /// The title row at the top of a tab, the same height on every tab. It stays put while the
  /// content scrolls under it, and it replaces the system's navigation bar.
  func screenHeader<Trailing: View>(_ title: String, @ViewBuilder trailing: () -> Trailing) -> some View {
    safeAreaInset(edge: .top, spacing: 0) {
      HStack(spacing: 8) {
        ScreenTitle(title)
        Spacer()
        trailing()
      }
      .frame(minHeight: 52)
      .padding(.horizontal, 16)
      // The backdrop reaches a little below the header and fades out there.
      .background(alignment: .top) {
        BarBackdrop(softEdge: .bottom)
          .padding(.bottom, -Theme.Bar.fade)
          .ignoresSafeArea(edges: .top)
      }
    }
    .toolbar(.hidden, for: .navigationBar)
  }

  /// A pushed page's navigation bar: the same night-tinted blur as the tabs' headers
  /// (BarBackdrop), so text scrolling under the title and back button is blurred instead of
  /// showing through. The system's own material alone read as a grey bar on Phone test at the
  /// Dec 19 phone test; the system background is hidden and the backdrop drawn under the bar.
  func themedNavigationBar() -> some View {
    toolbarBackground(.hidden, for: .navigationBar)
      .overlay(alignment: .top) {
        GeometryReader { box in
          VStack(spacing: 0) {
            BarBackdrop(softEdge: .bottom)
              .frame(height: box.safeAreaInsets.top + Theme.Bar.fade)
            Spacer(minLength: 0)
          }
          .ignoresSafeArea(edges: .top)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
      }
  }

  /// Blurs the content behind the floating tab bar: a backdrop where the bar is, fading out
  /// above it. Give the scrolling content a bottom inset as well.
  func tabBarFade(_ fade: CGFloat = Theme.Bar.fade) -> some View {
    overlay(alignment: .bottom) {
      GeometryReader { box in
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          BarBackdrop(softEdge: .top, fade: fade)
            .frame(height: fade + box.safeAreaInsets.bottom)
        }
        .ignoresSafeArea(edges: .bottom)
      }
      .allowsHitTesting(false)
    }
  }

  /// A one-line text field's type stops growing at the first accessibility size: its
  /// placeholder and entry can't wrap, and at the largest sizes five of them were cut off
  /// (Round B.3's large-text audit, then the Dec 19 phone test).
  func fieldTextSize() -> some View {
    dynamicTypeSize(...DynamicTypeSize.accessibility1)
  }

  /// One line at ordinary sizes, wrapping at the accessibility sizes rather than being cut off
  /// (the tour fails on cut text at the largest size from Round C on).
  func oneLineUnlessLarge() -> some View {
    modifier(OneLineUnlessLarge())
  }

  /// Fades a sideways-scrolling row out at both edges, so nothing looks cut off.
  func fadedEdges(_ width: CGFloat = 16) -> some View {
    mask {
      HStack(spacing: 0) {
        LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: width)
        Color.black
        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: width)
      }
    }
  }

  /// A system list or form in the design's colours.
  func themedList() -> some View {
    scrollContentBackground(.hidden)
      .background(Theme.Palette.void)
      .listRowSeparatorTint(Theme.Palette.hairline)
  }
}

private struct OneLineUnlessLarge: ViewModifier {
  @Environment(\.dynamicTypeSize) private var textSize

  func body(content: Content) -> some View {
    content.lineLimit(textSize.isAccessibilitySize ? nil : 1)
  }
}
