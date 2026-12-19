import SwiftUI

/// The moving parts of the lens: how much of each state is showing, the colour, and the 72
/// tick levels. Kept apart from the drawing so that it can be unit tested.
///
/// States blend instead of switching. Each has a weight from 0 to 1 that moves toward 1 for
/// the current state and 0 for the others, so one state fades into the next and nothing pops.
final class OrbSim {
  static let ticks = 72
  /// How fast weights and colour follow the state, as a time constant in seconds.
  static let follow = 0.15

  private(set) var weights: [SidekickState: Double] = [:]
  private(set) var red = 0.54
  private(set) var green = 0.58
  private(set) var blue = 0.66
  private(set) var levels = [Double](repeating: 0, count: OrbSim.ticks)
  private(set) var time = 0.0
  /// The thinking arc's angle. Integrated, not worked out from the time, so slowing it for a
  /// "think hard" question doesn't make it jump.
  private(set) var spin = 0.0
  /// 0 to 1: how much of "thinking hard" is showing (a slower spin, a deeper glow).
  private(set) var depth = 0.0
  private var last: Date?
  private var pulseKind: Pulse?
  private var pulseAt: Double?
  private var pulseWaiting: Pulse?

  /// One ring sent out from the lens when a reply lands: mint, or amber when it was kept for
  /// the PC because the PC can't be reached.
  enum Pulse: Equatable { case reply, offline }
  static let pulseLength = 0.9
  /// How long after a change the lens keeps drawing at full rate before it may stop: the
  /// blend (time constant 0.15 s) and a pulse are both over by then.
  static let settle = 1.5
  /// One turn of the thinking arc, in seconds; thinking hard turns at half that speed.
  static let turn = 1.6

  /// The pulse for a change of state, if any: a reply arriving, or a command kept for later.
  static func pulse(from before: SidekickState, to now: SidekickState) -> Pulse? {
    switch (before, now) {
    case (.thinking, .speaking), (.thinking, .idle): return .reply
    case (.thinking, .offline), (.listening, .offline): return .offline
    default: return nil
    }
  }

  /// Starts a pulse on the next frame.
  func pulse(_ kind: Pulse) { pulseWaiting = kind }

  /// The pulse being shown, and how far through it it is (0 to 1); nil when none is.
  var pulseNow: (kind: Pulse, progress: Double)? {
    guard let kind = pulseKind, let at = pulseAt else { return nil }
    let progress = (time - at) / Self.pulseLength
    return progress < 1 ? (kind: kind, progress: max(0, progress)) : nil
  }

  func weight(_ state: SidekickState) -> Double { weights[state] ?? 0 }

  /// Moves everything one step toward `state`. With `snap` (reduced motion) it arrives at once.
  /// `deep`: the question being answered is a "think hard" one.
  func step(to state: SidekickState, mic: Double, at date: Date, snap: Bool = false, deep: Bool = false) {
    let dt = min(0.25, max(0, last.map { date.timeIntervalSince($0) } ?? 0))
    let first = last == nil
    last = date
    time += dt
    let k = snap || first ? 1 : 1 - exp(-dt / Self.follow)
    if let waiting = pulseWaiting {
      pulseKind = waiting
      pulseAt = time
      pulseWaiting = nil
    }
    // Reduce Motion: nothing is sent out from the lens.
    if snap { pulseKind = nil }
    depth += ((deep && state == .thinking ? 1.0 : 0.0) - depth) * k
    spin += dt * 2 * .pi / (Self.turn * (1 + depth))
    for each in SidekickState.allCases {
      let goal = each == state ? 1.0 : 0.0
      let now = weights[each] ?? 0
      weights[each] = now + (goal - now) * k
    }
    let hex = state.hex
    red += (Double((hex >> 16) & 0xFF) / 255 - red) * k
    green += (Double((hex >> 8) & 0xFF) / 255 - green) * k
    blue += (Double(hex & 0xFF) / 255 - blue) * k

    // The ticks are the meter while listening. There is one loudness, not a spectrum: each
    // tick follows it with its own slow wobble so the ring looks alive, mirrored left and
    // right. A tick jumps up quickly and falls back slowly, like a real meter.
    let listening = weight(.listening)
    for index in 0..<Self.ticks {
      let band = Double(min(index, Self.ticks - index))
      let wobble = snap ? 0.8 : 0.55 + 0.45 * sin(time * (3.1 + band * 0.37) + band * 1.7)
      let target = mic * wobble * listening
      let now = levels[index]
      let rate = snap ? 1 : (target > now ? 0.5 : 0.1) * min(1, dt * 60)
      levels[index] = now + (target - now) * rate
    }
  }

  var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: 1) }
}

/// The lens: a round dial that shows what Sidekick is doing through colour, shape and motion
/// together. A plain circle with tick marks; it has no face and no name.
struct StateOrb: View {
  let state: SidekickState
  var size: CGFloat = 236
  /// A "think hard" question is being answered: the arc turns slower and the glow deepens.
  var deep = false
  @State private var sim = OrbSim()
  /// Until when the lens keeps drawing after a change, even in a state that doesn't move.
  @State private var settleUntil = Date.distantPast
  /// Drawn only while on screen: another tab, or the app in the background, costs nothing.
  @State private var visible = false
  @EnvironmentObject private var effects: EffectsMonitor
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.colorSchemeContrast) private var contrast

  /// The drawing is laid out on a 300 pt square, the 236 pt lens plus room for the meter.
  private var canvas: CGFloat { size * 300 / 236 }

  var body: some View {
    let level = effects.level
    let still = level == .still
    // Listening, thinking and speaking move all the time; Ready only breathes at the Full
    // level; every other state is drawn until it has settled, and then not at all.
    let breathes = level.breathes && state == .idle
    let schedule = LensSchedule(
      fast: 1 / level.lensRate(active: true), slow: breathes ? 1 / level.lensRate(active: false) : nil,
      busyUntil: state.isActive ? .distantFuture : settleUntil, paused: scenePhase != .active || !visible)
    TimelineView(schedule) { timeline in
      Canvas { context, box in
        sim.step(to: state, mic: LevelMeter.shared.mic, at: timeline.date, snap: still, deep: deep)
        draw(&context, box, still: still, glow: level.glow, breathes: level.breathes)
      }
    }
    // A new schedule starts a new timeline, so a stopped lens wakes up for the next change.
    .id(schedule)
    .onChange(of: state) { before, now in
      settleUntil = Date().addingTimeInterval(OrbSim.settle)
      // A pulse nobody sees is not sent: it would be caught half-way when the lens is back.
      if !still, visible, scenePhase == .active, let kind = OrbSim.pulse(from: before, to: now) { sim.pulse(kind) }
    }
    .onChange(of: deep) { _, _ in settleUntil = Date().addingTimeInterval(OrbSim.settle) }
    // Back on screen or in the foreground: draw until settled, so a change made while hidden
    // is finished instead of being left half-blended on one frame.
    .onChange(of: scenePhase) { _, phase in
      if phase == .active { settleUntil = Date().addingTimeInterval(OrbSim.settle) }
    }
    .frame(width: canvas, height: canvas)
    .overlay {
      Image(systemName: state.symbol)
        .font(.system(size: size * 0.19, weight: .medium))
        .foregroundStyle(state.color)
        .contentTransition(.symbolEffect(.replace))
    }
    .frame(width: size, height: size)
    .accessibilityElement()
    .accessibilityLabel("Sidekick is \(state.word.lowercased())")
    .accessibilityAddTraits(.updatesFrequently)
    .accessibilityIdentifier("state_orb")
    // On the outermost view, whose identity never changes (the timeline's does).
    .onAppear {
      visible = true
      settleUntil = Date().addingTimeInterval(OrbSim.settle)
    }
    .onDisappear { visible = false }
  }

  private func point(_ center: CGPoint, _ radius: Double, _ angle: Double) -> CGPoint {
    CGPoint(x: center.x + CGFloat(radius * cos(angle)), y: center.y + CGFloat(radius * sin(angle)))
  }

  private func circle(_ center: CGPoint, _ radius: Double) -> Path {
    let r = CGFloat(radius)
    return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
  }

  private func arc(_ center: CGPoint, _ radius: Double, from: Double, to: Double) -> Path {
    var path = Path()
    path.addArc(center: center, radius: CGFloat(radius), startAngle: .radians(from), endAngle: .radians(to), clockwise: false)
    return path
  }

  private func draw(_ g: inout GraphicsContext, _ box: CGSize, still: Bool, glow: Bool, breathes: Bool) {
    let k = Double(box.width) / 300
    let c = CGPoint(x: box.width / 2, y: box.height / 2)
    let t = sim.time
    let color = sim.color
    let idle = sim.weight(.idle)
    let listening = sim.weight(.listening)
    let thinking = sim.weight(.thinking)
    let speaking = sim.weight(.speaking)
    let paused = sim.weight(.paused)
    let offline = sim.weight(.offline)
    let failed = sim.weight(.error)
    // Ready breathes only at the Full level: below it the lens stops drawing once settled.
    let breath = still || !breathes ? 0.5 : 0.5 + 0.5 * sin(2 * .pi * t / 4)
    // Thinking hard: a slower swell (five seconds) on top of a deeper glow.
    let depth = sim.depth * thinking
    let swell = still ? 0.5 : 0.5 + 0.5 * sin(2 * .pi * t / 5)
    let mic = LevelMeter.shared.mic
    // There is no level for the reply's audio yet, so the speaking ring moves on a fixed curve.
    let talk = still ? 0.5 : 0.5 + 0.5 * sin(6.2 * t) * sin(1.7 * t)
    let top = -Double.pi / 2

    // Glow field.
    if glow {
      // Ready breathes in the accent colour, faintly, so the lens never looks switched off.
      g.fill(
        circle(c, 148 * k),
        with: .radialGradient(
          Gradient(colors: [Theme.Palette.accent.opacity((0.08 + 0.12 * breath) * idle), Theme.Palette.accent.opacity(0)]),
          center: c, startRadius: 60 * k, endRadius: 148 * k))
      var alpha = 0.13 + 0.10 * idle * breath + 0.20 * listening * mic + 0.14 * speaking * talk + 0.10 * thinking
      alpha += depth * (0.10 + 0.14 * swell)
      alpha *= max(0, 1 - 0.65 * paused - 0.75 * offline - 0.3 * failed)
      g.fill(
        circle(c, 148 * k),
        with: .radialGradient(
          Gradient(colors: [color.opacity(alpha), color.opacity(0)]), center: c, startRadius: 60 * k, endRadius: 148 * k))
      if depth > 0.01 {
        // The deeper glow starts closer in, so the whole lens seems lit from inside.
        g.fill(
          circle(c, 148 * k),
          with: .radialGradient(
            Gradient(colors: [color.opacity(depth * (0.12 + 0.12 * swell)), color.opacity(0)]), center: c,
            startRadius: 30 * k, endRadius: 148 * k))
      }
    }

    // Bezel ticks. While listening each one is a meter bar; while thinking a comet runs round.
    let head = sim.spin
    for index in 0..<OrbSim.ticks {
      let major = index % 6 == 0
      let angle = top + Double(index) / Double(OrbSim.ticks) * 2 * .pi
      var length = major ? 10.0 : 6.0
      // While ready, the small ticks are lit as well.
      var lit = major ? 0.7 + 0.3 * idle : 0.45 * idle
      length += 20 * sim.levels[index]
      lit = max(lit, min(1, sim.levels[index] * 2.2))
      if major { length += 2 * idle * breath }
      if thinking > 0.01, !still {
        let behind = (head - angle).truncatingRemainder(dividingBy: 2 * .pi)
        let gap = behind < 0 ? behind + 2 * .pi : behind
        if gap < 0.9 * .pi {
          let comet = (1 - gap / (0.9 * .pi)) * thinking
          length += 6 * comet
          lit = max(lit, comet)
        }
      }
      let inner = major ? 102.0 : 106.0
      var tick = Path()
      tick.move(to: point(c, inner * k, angle))
      tick.addLine(to: point(c, (inner + length) * k, angle))
      let width = (major ? 2.0 : 1.5) * k
      g.stroke(tick, with: .color(Theme.Palette.hairline), style: StrokeStyle(lineWidth: width, lineCap: .round))
      let dim = 1 - 0.6 * paused - 0.6 * offline
      if lit > 0.01 {
        g.stroke(
          tick, with: .color(color.opacity(lit * dim)), style: StrokeStyle(lineWidth: width, lineCap: .round))
      }
    }

    // Idle halo.
    // Without breathing (below Full) the halo holds still at its middle size.
    if idle > 0.01, !still {
      g.stroke(
        circle(c, (84 + 5 * breath) * k), with: .color(Theme.Palette.accent.opacity((0.20 + 0.40 * breath) * idle)),
        lineWidth: 1.5 * k)
    }

    // Thinking: an arc that fades to its tail, and a fainter one going the other way.
    if thinking > 0.01 {
      let lead = still ? top : head
      for segment in 0..<14 {
        let from = lead - 1.7 * Double(segment + 1) / 14
        let to = lead - 1.7 * Double(segment) / 14
        let fade = 1 - Double(segment) / 14
        g.stroke(
          arc(c, 90 * k, from: from, to: to), with: .color(color.opacity(fade * thinking)),
          style: StrokeStyle(lineWidth: 3 * k, lineCap: .round))
      }
      g.fill(circle(point(c, 90 * k, lead), 3.2 * k), with: .color(color.opacity(thinking)))
      let other = still ? top + .pi : -sim.spin * OrbSim.turn / 2.6
      g.stroke(
        arc(c, 98 * k, from: other, to: other + 0.7), with: .color(color.opacity(0.45 * thinking)),
        style: StrokeStyle(lineWidth: 2 * k, lineCap: .round))
    }

    // Speaking: a ring that ripples with the voice, a fainter one outside it, and one ripple.
    if speaking > 0.01 {
      for (radius, amount, alpha) in [(89.0, 1.0, 1.0), (99.0, 0.5, 0.45)] {
        if still {
          g.stroke(circle(c, radius * k), with: .color(color.opacity(alpha * speaking)), lineWidth: 2.2 * k)
          continue
        }
        var ring = Path()
        for step in 0...120 {
          let theta = Double(step) / 120 * 2 * .pi
          let wave = 4.4 * sin(6 * theta + 5 * t) * (0.45 + 0.55 * talk) + 2.4 * sin(11 * theta - 7 * t) * talk
          let spot = point(c, (radius + wave * amount) * k, theta)
          if step == 0 { ring.move(to: spot) } else { ring.addLine(to: spot) }
        }
        ring.closeSubpath()
        g.stroke(ring, with: .color(color.opacity(alpha * speaking)), lineWidth: 2.2 * k)
      }
      if !still {
        let grow = (t / 2.1).truncatingRemainder(dividingBy: 1)
        g.stroke(
          circle(c, (78 + 34 * grow) * k), with: .color(color.opacity((1 - grow) * 0.5 * speaking)), lineWidth: 1.5 * k)
      }
    }

    // Lens body: a dark disc with a wash of the state colour, lit from a little above centre.
    g.fill(circle(c, 76 * k), with: .color(Color(.sRGB, red: 8 / 255, green: 12 / 255, blue: 22 / 255, opacity: 0.72)))
    let glint = CGPoint(x: c.x, y: c.y - CGFloat(14 * k))
    g.fill(
      circle(c, 76 * k),
      with: .radialGradient(
        Gradient(colors: [color.opacity(0.36), color.opacity(0.04)]), center: glint, startRadius: 0, endRadius: 80 * k))

    // Glass highlight: two short arcs.
    func degrees(_ value: Double) -> Double { value * .pi / 180 }
    g.stroke(
      arc(c, 69 * k, from: degrees(202), to: degrees(256)), with: .color(.white.opacity(0.13)),
      style: StrokeStyle(lineWidth: 2 * k, lineCap: .round))
    g.stroke(
      arc(c, 69 * k, from: degrees(27), to: degrees(63)), with: .color(.white.opacity(0.05)),
      style: StrokeStyle(lineWidth: 2 * k, lineCap: .round))

    // Main ring. Dotted when offline; with a gap at the lower right after an error.
    var ringPath = circle(c, 76 * k)
    // While listening the ring itself follows your voice, thickening as you speak up.
    let width = (contrast == .increased ? 3.5 : 2.5) + 3 * mic * listening
    var style = StrokeStyle(lineWidth: width * k, lineCap: .round)
    if offline > 0.5 {
      style.dash = [CGFloat(3 * k), CGFloat(9 * k)]
    } else if failed > 0.5 {
      ringPath = arc(c, 76 * k, from: degrees(45) + 0.31, to: degrees(45) - 0.31 + 2 * .pi)
    }
    if glow {
      var lifted = g
      lifted.addFilter(.shadow(color: color.opacity(0.8), radius: (4 + 14 * (listening + thinking + speaking)) * k))
      lifted.stroke(ringPath, with: .color(color), style: style)
    } else {
      g.stroke(ringPath, with: .color(color), style: style)
    }

    // A reply landing: one ring goes out from the lens and fades (amber when kept for the PC).
    if let pulse = sim.pulseNow {
      let p = pulse.progress
      let tint = pulse.kind == .reply ? Theme.Palette.accent : Theme.Palette.warn
      let out = 1 - pow(1 - p, 3)
      g.stroke(
        circle(c, (78 + 60 * out) * k), with: .color(tint.opacity(0.85 * (1 - p))), lineWidth: (3.5 - 2 * p) * k)
      if glow {
        g.fill(
          circle(c, 148 * k),
          with: .radialGradient(
            Gradient(colors: [tint.opacity(0.26 * (1 - p)), tint.opacity(0)]), center: c, startRadius: 70 * k,
            endRadius: 148 * k))
      }
    }
  }
}

/// When the lens draws: every `fast` seconds until `busyUntil`, then every `slow` seconds, or
/// not at all when `slow` is nil. Paused (off screen, app in the background, the always-on
/// display) it draws one frame and stops. Pure, so it is unit tested.
struct LensSchedule: TimelineSchedule, Hashable {
  var fast: TimeInterval
  var slow: TimeInterval?
  var busyUntil: Date
  var paused: Bool

  func entries(from start: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
    if paused { return AnySequence([start]) }
    if case .lowFrequency = mode { return AnySequence([start]) }
    let fast = fast
    let slow = slow
    let end = busyUntil
    return AnySequence(
      sequence(first: start) { last in
        if last < end { return last.addingTimeInterval(fast) }
        guard let slow else { return nil }
        return last.addingTimeInterval(slow)
      })
  }
}
