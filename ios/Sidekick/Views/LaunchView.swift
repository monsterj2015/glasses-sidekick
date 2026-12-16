import SwiftUI

/// The moment shown over the app on a cold start: the lens assembles itself, then the app is
/// there. About 1.8 seconds; any touch skips it. With Reduce Motion the finished mark fades
/// in and hands over.
struct LaunchView: View {
  let done: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var started = Date()
  @State private var popped = false
  @State private var leaving = false

  var body: some View {
    ZStack {
      Theme.Palette.void.ignoresSafeArea()
      if reduceMotion {
        LaunchMark(progress: 1).transition(.opacity)
      } else {
        TimelineView(.animation) { timeline in
          LaunchMark(progress: min(1, timeline.date.timeIntervalSince(started) / LaunchTiming.length))
        }
      }
    }
    .opacity(leaving ? 0 : 1)
    .contentShape(Rectangle())
    .onTapGesture { leave() }
    .accessibilityElement()
    .accessibilityLabel("Sidekick is starting")
    // Modal: VoiceOver stays on this until it is gone, instead of reaching the screens under it.
    .accessibilityAddTraits([.isButton, .isModal])
    .sensoryFeedback(.impact(weight: .light), trigger: popped)
    .task {
      started = Date()
      // The centre dot lands at 1.45 s; the whole thing is over a little after the title.
      try? await Task.sleep(nanoseconds: UInt64((reduceMotion ? 0.5 : 1.45) * 1_000_000_000))
      popped = true
      try? await Task.sleep(nanoseconds: UInt64((reduceMotion ? 0.2 : 0.85) * 1_000_000_000))
      leave()
    }
  }

  private func leave() {
    guard !leaving else { return }
    withAnimation(.easeOut(duration: 0.3)) { leaving = true }
    Task {
      try? await Task.sleep(nanoseconds: 300_000_000)
      done()
    }
  }
}

enum LaunchTiming {
  /// Seconds from the first tick to the name being fully there.
  static let length = 2.25
}

/// The lens mark at one point of the launch, 0 to 1. One value drives every stage, so the
/// stages can be tested and the drawing has no state of its own.
struct LaunchMark: View {
  let progress: Double

  /// How far along one stage is, 0 to 1, given the stage's start and end in seconds.
  nonisolated static func stage(_ progress: Double, from: Double, to: Double) -> Double {
    let seconds = progress * LaunchTiming.length
    guard to > from else { return seconds >= to ? 1 : 0 }
    return min(1, max(0, (seconds - from) / (to - from)))
  }

  /// One of the 72 ticks: it starts 11 ms after the one before and takes 0.7 s to land.
  nonisolated static func tick(_ index: Int, progress: Double) -> Double {
    let start = Double(index) * 0.011
    return easeOut(stage(progress, from: start, to: start + 0.7))
  }

  nonisolated static func easeOut(_ t: Double) -> Double { 1 - pow(1 - t, 3) }

  /// The centre dot grows past its size and settles: 0, up to 1.5, back to 1.
  nonisolated static func dot(_ progress: Double) -> Double {
    let t = stage(progress, from: 1.45, to: 1.8)
    if t <= 0 { return 0 }
    return t < 0.5 ? 1.5 * (t / 0.5) : 1.5 - 0.5 * ((t - 0.5) / 0.5)
  }

  var body: some View {
    VStack(spacing: 28) {
      Canvas { context, size in
        let centre = CGPoint(x: size.width / 2, y: size.height / 2)
        let radius = min(size.width, size.height) * 0.27
        let accent = Theme.Palette.accent

        // The lens fill.
        let fill = Self.stage(progress, from: 1.2, to: 1.8)
        if fill > 0 {
          let disc = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
          context.fill(disc, with: .color(accent.opacity(0.10 * fill)))
        }

        // 72 ticks fly in from outside, stretched at first.
        for index in 0..<72 {
          let landed = Self.tick(index, progress: progress)
          if landed <= 0 { continue }
          let angle = Double(index) / 72 * 2 * Double.pi - Double.pi / 2
          let major = index % 6 == 0
          let length = (major ? 12.0 : 7.0) * (1 + 1.4 * (1 - landed))
          let inner = Double(radius) + 12 + 46 * (1 - landed)
          var tick = Path()
          tick.move(to: CGPoint(x: centre.x + cos(angle) * inner, y: centre.y + sin(angle) * inner))
          tick.addLine(
            to: CGPoint(x: centre.x + cos(angle) * (inner + length), y: centre.y + sin(angle) * (inner + length)))
          context.stroke(
            tick, with: .color((major ? accent : Theme.Palette.outline).opacity(landed)),
            style: StrokeStyle(lineWidth: major ? 2 : 1.2, lineCap: .round))
        }

        // The ring draws clockwise from 12 o'clock.
        let drawn = Self.easeOut(Self.stage(progress, from: 0.75, to: 1.55))
        if drawn > 0 {
          var ring = Path()
          ring.addArc(
            center: centre, radius: radius, startAngle: .degrees(-90), endAngle: .degrees(-90 + 360 * drawn),
            clockwise: false)
          var glow = context
          glow.addFilter(.shadow(color: accent.opacity(0.7), radius: 10))
          glow.stroke(ring, with: .color(accent), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        }

        // The centre dot pops.
        let dot = Self.dot(progress) * 7
        if dot > 0 {
          context.fill(
            Path(ellipseIn: CGRect(x: centre.x - dot, y: centre.y - dot, width: dot * 2, height: dot * 2)),
            with: .color(.white))
        }
      }
      .frame(width: 300, height: 300)
      .accessibilityHidden(true)

      // The name resolves from wide letter-spacing and a slight blur.
      let title = Self.stage(progress, from: 1.55, to: 2.25)
      Text("Sidekick")
        .font(Theme.Font.title)
        .tracking(14 * (1 - title))
        .foregroundStyle(Theme.Palette.text)
        .blur(radius: 6 * (1 - title))
        .opacity(title)
    }
  }
}
