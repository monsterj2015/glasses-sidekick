import AVFoundation
import SwiftUI
import UIKit

/// The design's tokens: colours, spacing, radii, motion and type. Dark only, system fonts only,
/// no image assets. One accent (aqua) for anything Sidekick owns or that can be pressed; the
/// other colours only name a state.
enum Theme {
  enum Palette {
    static let void = Color(hex: 0x070B14)
    static let surface = Color(hex: 0x0F1522)
    static let raised = Color(hex: 0x172033)
    static let hairline = Color(hex: 0x26324A)
    static let outline = Color(hex: 0x5A6A8C)
    static let text = Color(hex: 0xEEF2F8)
    static let text2 = Color(hex: 0xA9B4C8)
    static let text3 = Color(hex: 0x7F8BA3)
    static let accent = Color(hex: 0x4FE3D2)
    static let accentInk = Color(hex: 0x04121A)
    static let ok = Color(hex: 0xB8F26B)
    static let warn = Color(hex: 0xFFB547)
    static let bad = Color(hex: 0xFF7070)
    static let glassEdge = Color(red: 0.51, green: 0.59, blue: 0.75).opacity(0.20)
  }

  enum Space {
    static let xs: CGFloat = 4
    static let s: CGFloat = 8
    static let m: CGFloat = 12
    static let l: CGFloat = 16
    static let xl: CGFloat = 20
    static let xxl: CGFloat = 24
  }

  enum Radius {
    static let xs: CGFloat = 8
    static let s: CGFloat = 14
    static let m: CGFloat = 22
    static let l: CGFloat = 32
  }

  enum Motion {
    static let fast = Animation.easeOut(duration: 0.15)
    static let base = Animation.smooth(duration: 0.30)
  }

  enum Font {
    static let title = SwiftUI.Font.system(.title, weight: .bold).width(.expanded)
    static let state = SwiftUI.Font.system(.title2, weight: .bold).width(.expanded)
    static let label = SwiftUI.Font.footnote.weight(.semibold)
    static let mono = SwiftUI.Font.system(.footnote, design: .monospaced)
  }

  /// How much visual effect to spend. It steps down by itself when the phone is short of
  /// power or warm, and all the way when Reduce Motion is on. The lens's level meter is the
  /// last thing to go, because it shows that the microphone hears you.
  enum Effects: String, CaseIterable, Identifiable, Comparable {
    case full, calm, lean, still

    var id: String { rawValue }
    private var rank: Int { Self.allCases.firstIndex(of: self) ?? 0 }
    static func < (a: Effects, b: Effects) -> Bool { a.rank < b.rank }

    var title: String {
      switch self {
      case .full: return "Full"
      case .calm: return "Calm"
      case .lean: return "Lean"
      case .still: return "Still"
      }
    }

    /// Cards are see-through glass with a shadow, or plain panels.
    var glass: Bool { self < .lean }
    /// The lens's glow, which is the costliest part of drawing it.
    var glow: Bool { self < .lean }
    /// Frames a second for the lens: more while something is happening.
    func lensRate(active: Bool) -> Double {
      switch self {
      case .full: return active ? 60 : 30
      case .calm: return active ? 30 : 15
      case .lean: return active ? 30 : 4
      case .still: return 4
      }
    }

    /// The level the phone's condition calls for. `battery` is 0 to 1, or negative if unknown.
    static func resolve(
      lowPower: Bool, thermal: ProcessInfo.ThermalState, battery: Float, reduceMotion: Bool, pinned: Effects? = nil
    ) -> Effects {
      // Reduce Motion is an accessibility setting: a pinned level never overrides it.
      if reduceMotion { return .still }
      if let pinned { return pinned }
      if thermal == .critical { return .still }
      if thermal == .serious || (battery >= 0 && battery < 0.15) { return .lean }
      if lowPower || thermal == .fair { return .calm }
      return .full
    }
  }
}

extension Color {
  init(hex: UInt32) {
    self.init(
      .sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
      blue: Double(hex & 0xFF) / 255, opacity: 1)
  }
}

/// What Sidekick is doing, as one value. The lens, the state word and the talk button all
/// read this. Each state has its own colour, symbol, ring shape and word, so that the state
/// is never told by colour alone.
enum SidekickState: String, CaseIterable {
  case idle, listening, thinking, speaking, paused, error, offline

  /// The one state to show when several things are true at once:
  /// listening > thinking > speaking > paused > error > offline > idle.
  static func resolve(
    listening: Bool, busy: Bool, speaking: Bool, paused: Bool, error: Bool, offline: Bool
  ) -> SidekickState {
    if listening { return .listening }
    if busy { return .thinking }
    if speaking { return .speaking }
    if paused { return .paused }
    if error { return .error }
    if offline { return .offline }
    return .idle
  }

  var hex: UInt32 {
    switch self {
    // Ready is a pale aqua, so that idle looks awake and not switched off.
    case .idle: return 0xA6E4DC
    // A calm amber: the PC being off is ordinary, not a fault. Paused has the brighter amber.
    case .offline: return 0xE0B06A
    case .listening: return 0x4FE3D2
    case .thinking: return 0xA990FF
    case .speaking: return 0xB8F26B
    case .paused: return 0xFFB547
    case .error: return 0xFF7070
    }
  }

  var color: Color { Color(hex: hex) }

  /// The colour of the state word. Ready is written in the ordinary text colour.
  var wordColor: Color { self == .idle ? Theme.Palette.text : color }

  var symbol: String {
    switch self {
    case .idle: return "eyeglasses"
    case .listening: return "mic.fill"
    case .thinking: return "ellipsis"
    case .speaking: return "waveform"
    case .paused: return "mic.slash.fill"
    case .error: return "exclamationmark.triangle"
    case .offline: return "desktopcomputer.trianglebadge.exclamationmark"
    }
  }

  var word: String {
    switch self {
    case .idle: return "Ready"
    case .listening: return "Listening"
    case .thinking: return "On it"
    case .speaking: return "Speaking"
    case .paused: return "Paused"
    case .error: return "Something went wrong"
    case .offline: return "PC offline"
    }
  }

  /// Listening, thinking and speaking move; the lens is drawn more often for them.
  var isActive: Bool { self == .listening || self == .thinking || self == .speaking }
}

/// The microphone's loudness, 0 to 1, for the lens's meter. Written from the audio thread and
/// read by the lens when it draws; it is one number, so nothing is published and no screen is
/// redrawn because of it. It is a loudness, not audio: nothing can be recovered from it.
final class LevelMeter: @unchecked Sendable {
  static let shared = LevelMeter()
  private let lock = NSLock()
  private var value = 0.0

  var mic: Double {
    get {
      lock.lock()
      defer { lock.unlock() }
      return value
    }
    set {
      lock.lock()
      value = newValue
      lock.unlock()
    }
  }

  /// Loudness from the root mean square of a block of samples: silence (-50 dB and below) is
  /// 0 and a raised voice (-10 dB) is 1.
  static func level(rms: Double) -> Double {
    guard rms > 0 else { return 0 }
    return min(1, max(0, (20 * log10(rms) + 50) / 40))
  }

  /// The loudness of one block from the microphone. Only this one number is kept.
  func take(_ buffer: AVAudioPCMBuffer) {
    guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
    let samples = UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
    mic = Self.level(rms: Self.rms(samples))
  }

  static func rms(_ samples: UnsafeBufferPointer<Float>) -> Double {
    guard !samples.isEmpty else { return 0 }
    var sum = 0.0
    for sample in samples { sum += Double(sample) * Double(sample) }
    return (sum / Double(samples.count)).squareRoot()
  }
}

/// Watches the things that decide the effects level and publishes it.
@MainActor
final class EffectsMonitor: ObservableObject {
  @Published private(set) var level = Theme.Effects.full
  /// A level chosen under Settings > Developer, to compare them on the phone. Nil is automatic.
  @Published var pinned: Theme.Effects? = UserDefaults.standard.string(forKey: "effects.pin").flatMap(Theme.Effects.init(rawValue:)) {
    didSet {
      UserDefaults.standard.set(pinned?.rawValue, forKey: "effects.pin")
      refresh()
    }
  }
  private var watchers: [NSObjectProtocol] = []

  init() {
    UIDevice.current.isBatteryMonitoringEnabled = true
    let center = NotificationCenter.default
    let names: [Notification.Name] = [
      .NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
      UIDevice.batteryLevelDidChangeNotification, UIAccessibility.reduceMotionStatusDidChangeNotification,
    ]
    for name in names {
      watchers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          Task { @MainActor in self?.refresh() }
        })
    }
    refresh()
  }

  func refresh() {
    let next = Theme.Effects.resolve(
      lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled, thermal: ProcessInfo.processInfo.thermalState,
      battery: UIDevice.current.batteryLevel, reduceMotion: UIAccessibility.isReduceMotionEnabled, pinned: pinned)
    if next != level { level = next }
  }
}

// MARK: - Small pieces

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
      .lineLimit(2)
      .minimumScaleFactor(0.8)
      .accessibilityAddTraits(.isHeader)
  }
}

struct SectionLabel: View {
  let text: String
  init(_ text: String) { self.text = text }

  var body: some View {
    Text(text)
      .font(Theme.Font.label)
      .foregroundStyle(Theme.Palette.text3)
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
        Text("of budget").font(.caption2).foregroundStyle(Theme.Palette.text3)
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
      .background(Theme.Palette.void.ignoresSafeArea(edges: .top))
    }
    .toolbar(.hidden, for: .navigationBar)
  }

  /// Hides the content behind the floating tab bar: a solid band where the bar is, with a
  /// short fade above it. Give the scrolling content a bottom inset as well.
  func tabBarFade(_ fade: CGFloat = 28) -> some View {
    overlay(alignment: .bottom) {
      GeometryReader { box in
        VStack(spacing: 0) {
          Spacer(minLength: 0)
          LinearGradient(
            colors: [Theme.Palette.void.opacity(0), Theme.Palette.void], startPoint: .top, endPoint: .bottom
          )
          .frame(height: fade)
          Theme.Palette.void.frame(height: box.safeAreaInsets.bottom)
        }
        .ignoresSafeArea(edges: .bottom)
      }
      .allowsHitTesting(false)
    }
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
