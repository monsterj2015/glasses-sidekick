import SwiftUI

// Silent controls: the live hand-sign test and the main screen's status lines.

/// A live test of the hand signs with the phone's own camera: what Sidekick sees, how sure
/// Apple Vision is, how long the sign has been held, and what it would do right now.
/// Nothing is recorded or sent. It stops by itself after 30 seconds or when the screen is left.
struct TryItCard: View {
  @EnvironmentObject private var model: AppModel
  let bundle: ControlsBundle
  @StateObject private var tester = SignTester()
  @State private var front = true

  static let seconds = 30.0

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      HStack(alignment: .top, spacing: 14) {
        preview
        if tester.running { reading } else { intro }
      }
      if tester.running {
        Toggle("Use the front camera", isOn: $front).font(.footnote)
      }
      if let error = tester.error {
        Text(error).font(.footnote).foregroundStyle(Theme.Palette.bad)
      }
    }
    .padding(.vertical, 4)
    .onChange(of: front) { _, _ in if tester.running { start() } }
    .onDisappear { tester.stop() }
    .sensoryFeedback(Haptics.heard, trigger: tester.recognised)
    .accessibilityIdentifier("try_it_card")
  }

  private var preview: some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Palette.raised)
      if tester.running {
        CameraPreview(session: tester.feed.session)
        HandSkeletonOverlay(hands: tester.hands, mirrored: front)
        HStack(spacing: 5) {
          Circle().fill(Theme.Palette.warn).frame(width: 7, height: 7)
          Text("Try it").font(.caption2.weight(.semibold)).foregroundStyle(.white)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.black.opacity(0.55), in: Capsule())
        .padding(6)
      } else {
        Image(systemName: "hand.raised").font(.system(size: 30)).foregroundStyle(Theme.Palette.text3)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .frame(width: 132, height: 176)
    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 14, style: .continuous)
        .strokeBorder(tester.recognised != nil ? Theme.Palette.ok : Theme.Palette.hairline, lineWidth: tester.recognised != nil ? 2 : 1)
    }
    .accessibilityHidden(true)
  }

  private var intro: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Try your hand signs").font(.headline).foregroundStyle(Theme.Palette.text)
      Text("Uses the phone camera. Nothing is stored.").font(.footnote).foregroundStyle(Theme.Palette.text3)
      Button {
        start()
      } label: {
        Text("Start the camera test")
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Theme.Palette.accentInk)
          .padding(.horizontal, 14)
          .frame(minHeight: 44)
          .background(Theme.Palette.accent, in: Capsule())
      }
      .buttonStyle(.borderless)
      .accessibilityIdentifier("try_it_start")
    }
  }

  private var reading: some View {
    let sign = tester.recognised ?? tester.seen
    let name = sign.map { bundle.title($0) } ?? "No hand yet"
    return VStack(alignment: .leading, spacing: 8) {
      Text("Sidekick sees").font(.caption).foregroundStyle(Theme.Palette.text3)
      Text(name).font(.title3.weight(.bold))
        .foregroundStyle(sign == nil ? Theme.Palette.text3 : Theme.Palette.text)
        .lineLimit(2).minimumScaleFactor(0.8)
      HStack(spacing: 12) {
        HoldRing(progress: tester.recognised != nil ? 1 : tester.progress, done: tester.recognised != nil)
        VStack(alignment: .leading, spacing: 2) {
          Text("\(Int((tester.confidence * 100).rounded()))% sure").font(.subheadline.weight(.semibold))
            .monospacedDigit().foregroundStyle(Theme.Palette.text)
          Text("needs 30%").font(.caption).foregroundStyle(Theme.Palette.text3)
        }
      }
      Text(GestureLook.wouldDo(sign, bundle: bundle)).font(.footnote).foregroundStyle(Theme.Palette.text2)
        .fixedSize(horizontal: false, vertical: true)
      Button("Stop") { tester.stop() }
        .font(.footnote.weight(.semibold))
        .buttonStyle(.borderless)
        .frame(minHeight: 32)
    }
  }

  private func start() {
    tester.start(front: front, holdSeconds: bundle.mapping.hold_seconds, limit: Self.seconds)
  }
}

/// The hand's joints and bones, drawn over the camera preview as Vision finds them. The phone
/// camera's frames are upright (see PhoneFrameFeed) and 3 by 4, like the preview.
struct HandSkeletonOverlay: View {
  let hands: [[CGPoint?]]
  let mirrored: Bool
  static let frameAspect: CGFloat = 480.0 / 640.0

  var body: some View {
    Canvas { context, size in
      for hand in hands where hand.count == HandSkeleton.joints.count {
        let spots = hand.map { point in
          point.map { HandSkeleton.place($0, in: size, aspect: Self.frameAspect, mirrored: mirrored) }
        }
        var bones = Path()
        for (from, to) in HandSkeleton.bones {
          guard let a = spots[from], let b = spots[to] else { continue }
          bones.move(to: a)
          bones.addLine(to: b)
        }
        context.stroke(bones, with: .color(Theme.Palette.accent.opacity(0.9)), lineWidth: 2)
        for spot in spots.compactMap({ $0 }) {
          let dot = Path(ellipseIn: CGRect(x: spot.x - 2.5, y: spot.y - 2.5, width: 5, height: 5))
          context.fill(dot, with: .color(.white))
        }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The ring that fills while a sign is held, and turns green with a check when it is recognised.
struct HoldRing: View {
  let progress: Double
  let done: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      Circle().stroke(Theme.Palette.raised, lineWidth: 5)
      Circle().trim(from: 0, to: progress)
        .stroke(done ? Theme.Palette.ok : Theme.Palette.accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
        .rotationEffect(.degrees(-90))
        .animation(reduceMotion ? nil : .linear(duration: 0.25), value: progress)
      if done {
        Image(systemName: "checkmark").font(.system(size: 20, weight: .bold)).foregroundStyle(Theme.Palette.ok)
          .transition(.scale.combined(with: .opacity))
      } else {
        Text("hold").font(.caption2).foregroundStyle(Theme.Palette.text3)
      }
    }
    .frame(width: 60, height: 60)
    .animation(reduceMotion ? nil : .spring(duration: 0.3), value: done)
    .accessibilityElement()
    .accessibilityLabel(done ? "Recognised" : "Held \(Int(progress * 100)) percent")
  }
}

@MainActor
private final class SignTester: ObservableObject {
  /// The sign in the newest frame, as an input id.
  @Published var seen: String?
  @Published var confidence: Float = 0
  /// How far the hold has come, 0 to 1.
  @Published var progress = 0.0
  /// The sign that was just held long enough. Cleared after a moment.
  @Published var recognised: String?
  @Published var running = false
  @Published var error: String?
  /// The joints of the hands in the newest frame, for the skeleton drawn over the preview.
  @Published var hands: [[CGPoint?]] = []
  let feed = PhoneFrameFeed()
  private var watcher: HandSignWatcher?
  private var meter = HoldMeter(seconds: 0.5)
  private var timeout: Task<Void, Never>?
  private var run: UUID?

  func start(front: Bool, holdSeconds: Double, limit: Double) {
    feed.stop()
    meter = HoldMeter(seconds: holdSeconds)
    seen = nil
    progress = 0
    recognised = nil
    // Marks this start, so a late callback from an earlier one can tell it is stale.
    let run = UUID()
    self.run = run
    let made = HandSignWatcher(
      onReading: { [weak self] reading in
        Task { @MainActor in
          guard let self else { return }
          self.seen = reading.sign?.rawValue
          self.confidence = reading.confidence
          self.hands = reading.hands
          self.progress = self.meter.add(reading.sign?.rawValue, at: Date().timeIntervalSinceReferenceDate)
        }
      },
      onSign: { [weak self] sign, _ in
        Task { @MainActor in
          guard let self else { return }
          self.recognised = sign.rawValue
          // Show the result for a moment, then watch again so several tries can be made.
          try? await Task.sleep(nanoseconds: 1_300_000_000)
          // Stopped, or started again with another camera, while the result was showing.
          guard self.running, self.run == run else { return }
          self.recognised = nil
          self.meter = HoldMeter(seconds: holdSeconds)
          self.progress = 0
          self.watcher?.arm(holdSeconds: holdSeconds)
        }
      })
    watcher = made
    made.arm(holdSeconds: holdSeconds)
    running = true
    timeout?.cancel()
    timeout = Task { [weak self] in
      try? await Task.sleep(nanoseconds: UInt64(limit * 1_000_000_000))
      guard !Task.isCancelled else { return }
      self?.stop()
    }
    Task {
      do {
        try await feed.start(front: front, watcher: made)
        error = nil
        // "Stop" was tapped while the camera was still starting: it must not stay on.
        if !running || self.run != run { feed.stop() }
      } catch {
        self.error = error.localizedDescription
        running = false
      }
    }
  }

  func stop() {
    run = nil
    timeout?.cancel()
    watcher?.disarm()
    feed.stop()
    running = false
    hands = []
    seen = nil
    progress = 0
    recognised = nil
  }
}

/// A few lines on the main screen while silent controls are switched on.
struct ControlsStatusRow: View {
  @ObservedObject var controls: GlassesControls
  let flags: FeatureFlags

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if flags.inputs {
        Text("Silent controls: \(controls.inputsText)").accessibilityIdentifier("controls_state")
      }
      if flags.headGestures { Text("Head gestures: \(controls.motionText)") }
      if controls.lastGesture != "none yet" { Text("Last input: \(controls.lastGesture)") }
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
  }
}
