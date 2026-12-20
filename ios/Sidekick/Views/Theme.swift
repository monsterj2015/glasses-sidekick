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

  /// The speed bars' parts, told apart by colour and by their order (photo, upload, PC,
  /// sound), never by colour alone: each bar is also read out with its numbers.
  enum Chart {
    static let photo = Color(hex: 0x7C9CFF)
    static let upload = Color(hex: 0xC28BFF)
    static let pc = Palette.accent
    static let sound = Palette.ok
    /// The empty track behind a bar.
    static let track = Palette.raised
  }

  /// Each kind of saved thing has its own colour for its icon tile, on the Brain tab and in
  /// Home's mode tags alike. None is red, amber or the aqua accent: those mean an error, a
  /// warning and something to press. The glyph differs too, so colour is never the only sign.
  enum Kind {
    static let note = Color(hex: 0xD08CFF)
    static let reminder = Color(hex: 0x7CB4FF)
    static let promise = Color(hex: 0x9C8CFF)
    static let spot = Color(hex: 0xFF8AC8)
    static let receipt = Color(hex: 0x7FD99A)
    static let inventory = Color(hex: 0xD9C3A0)
    /// Something Sidekick says by itself, like the morning brief: its own pale aqua.
    static let brief = Color(hex: 0xA6E4DC)
    static let other = Palette.text3
  }

  /// The bars at the top and bottom of a screen: content scrolling under them is blurred, not
  /// shown through, and their inner edge fades out instead of ending in a line.
  enum Bar {
    /// The night colour over the blur, so a bright card passing under stays dark.
    static let tint = 0.72
    /// How far the soft edge reaches past the bar.
    static let fade: CGFloat = 24
  }

  /// A tag's fill: its colour, faint, so the tag reads without shouting.
  static let tagFill = 0.16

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
    /// A tick box being ticked: a short spring, so it reads as done.
    static let tick = Animation.spring(duration: 0.30, bounce: 0.30)

    /// The animation, or none when Reduce Motion is on or Visual effects is pinned at Still:
    /// everything that moves goes through this (or reads `accessibilityReduceMotion` itself).
    @MainActor static func unlessReduced(_ animation: Animation) -> Animation? {
      let still = UserDefaults.standard.string(forKey: "effects.pin") == Effects.still.rawValue
      return UIAccessibility.isReduceMotionEnabled || still ? nil : animation
    }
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
    /// Ready breathes only at Full: with Low Power Mode on (Calm) or below, a Ready lens is
    /// drawn once and then costs nothing.
    var breathes: Bool { self == .full }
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
  private var top = 0.0

  /// The loudest level since the last call, in decibels (-50 for silence), and starts again.
  /// Conversation mode compares a follow-up's loudness with the command that started it.
  func takePeak() -> Float {
    lock.lock()
    defer {
      top = 0
      lock.unlock()
    }
    return Float(top * 40 - 50)
  }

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
    let level = Self.level(rms: Self.rms(samples))
    lock.lock()
    value = level
    top = max(top, level)
    lock.unlock()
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
