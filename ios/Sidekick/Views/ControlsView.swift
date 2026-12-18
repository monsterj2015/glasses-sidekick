import SwiftUI

/// Settings > Controls: which input does what, separately for when Sidekick is idle and when it
/// is waiting on an answer. The mapping is kept on the backend, so it can also be edited from
/// the dashboard, and the list of actions comes from there too.
struct ControlsView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var controls: GlassesControls
  @State private var learning: String?
  /// Which group of inputs is listed. "All" lists every group.
  @State private var group = "All"
  /// Kept as ListeningSettings stores it, so the picker redraws when it changes.
  @AppStorage("listening.engine") private var engine = ListeningSettings.Engine.automatic.rawValue

  var body: some View {
    Form {
      Section {
        Text("Experimental features. Each one is off until you turn it on.")
          .font(.footnote)
          .foregroundStyle(Theme.Palette.text2)
          .listRowBackground(Color.clear)
      }
      Section {
        flag(
          "Capture button and touchpad", "Presses and swipes on the glasses run a command.", $model.flags.inputs,
          "flag_inputs")
        flag("Nod and head shake", "Answer yes or no without speaking.", $model.flags.headGestures, "flag_head")
        flag(
          "Brief when I put the glasses on", "A short spoken summary, at most once in a while.",
          $model.flags.wearBrief, "flag_wear")
        flag(
          "High-quality photos", "Uses DAT's photo capture, and the video stream if that fails within 10 seconds.",
          $model.flags.hqPhoto, "flag_hq_photo")
        flag(
          "Wi-Fi Aware pairing", "Only in the entitled build: shows a pairing code to confirm. Other builds ignore it.",
          $model.flags.wifiAware, "flag_wifi_aware")
      } header: {
        Text("Glasses")
      } footer: {
        Text("The first two need Inputs and Motion switched on for Sidekick in Meta's Developer Center.")
      }
      Section {
        flag(
          "Camera on", "You start the camera for a short while so hand signs are read. No frame is kept.",
          $model.flags.cameraOn, "flag_camera")
        flag("Hand signs", "A held sign runs a command while the camera is on.", $model.flags.handSigns, "flag_hands")
      } header: {
        Text("Hands")
      } footer: {
        Text("Start it with a capture-button press, the chip on the main screen or the words \"camera on\". An open palm ends it. The glasses' capture light is on throughout.")
      }
      Section {
        flag(
          "Listening",
          "While Sidekick is open: answers \"Sidekick, ...\" and keeps the last two minutes as text, in memory only, for \"save that\". Audio is never kept or sent.",
          $model.listeningOn, "flag_listening")
        Picker("Recogniser", selection: $engine) {
          ForEach(ListeningSettings.Engine.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .accessibilityIdentifier("listening_engine")
      } header: {
        Text("Listening")
      } footer: {
        Text("A new recogniser choice is used the next time listening starts. \"Sidekick, pause\" turns the microphone off until you resume.")
      }
      Section {
        flag(
          "Pocket mode", "Listens for \"Sidekick\" with the phone locked. Audio is never saved or sent.",
          $model.flags.pocketMode, "flag_pocket")
        if model.flags.pocketMode {
          LabeledContent("Pocket mode now", value: model.pocketText).accessibilityIdentifier("pocket_state")
        }
        flag(
          "iPhone Action Button", "Choose Sidekick under iPhone Settings > Action Button > Shortcut.",
          $model.flags.actionButton, "flag_action")
      } header: {
        Text("Phone")
      } footer: {
        Text("Under 20% battery, pocket mode keeps the wake word only.")
      }

      if let bundle = model.controlsBundle {
        if let error = model.controlsError {
          Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.Palette.bad) }
        }
        if !bundle.conflicts.isEmpty {
          Section("Check these") {
            ForEach(bundle.conflicts, id: \.self) { warning in
              Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.Palette.warn)
            }
          }
        }

        Section {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
              ForEach(["All"] + bundle.groups, id: \.self) { name in
                Button {
                  group = name
                } label: {
                  Text(name)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(group == name ? Theme.Palette.accentInk : Theme.Palette.text2)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(group == name ? Theme.Palette.accent : Theme.Palette.surface, in: Capsule())
                    .overlay { Capsule().strokeBorder(group == name ? Color.clear : Theme.Palette.hairline) }
                }
                .buttonStyle(.borderless)
                .accessibilityAddTraits(group == name ? [.isSelected] : [])
                .accessibilityIdentifier("group_\(name)")
              }
            }
          }
          .listRowInsets(EdgeInsets())
          .listRowBackground(Color.clear)
        } header: {
          Text("What each input does")
        }

        ForEach(bundle.groups.filter { group == "All" || $0 == group }, id: \.self) { name in
          Section(name) {
            if name == "Hand signs" { TryItCard(bundle: bundle) }
            ForEach(bundle.inputs.filter { $0.group == name }) { input in
              InputRow(input: input, bundle: bundle)
            }
          }
        }

        Section {
          Stepper(
            "Hold a sign for \(bundle.mapping.hold_seconds, specifier: "%.1f") s",
            value: number(\.hold_seconds), in: 0.2...3, step: 0.1)
          if model.flags.cameraOn {
            Stepper(
              "Camera on ends after \(Int(CameraOnRules.seconds(bundle.mapping.camera_seconds))) s with no sign",
              value: Binding(
                get: { CameraOnRules.seconds(bundle.mapping.camera_seconds) },
                set: { value in model.editControls { $0.camera_seconds = value } }),
              in: CameraOnRules.shortest...CameraOnRules.longest, step: 5)
            Text(CameraOnRules.batteryNote(seconds: CameraOnRules.seconds(bundle.mapping.camera_seconds)))
              .font(.footnote).foregroundStyle(.secondary)
              .accessibilityIdentifier("camera_battery_note")
          }
          Stepper(
            "Put-on brief at most every \(bundle.mapping.brief_hours, specifier: "%g") h",
            value: number(\.brief_hours), in: 0.5...48, step: 0.5)
          Toggle(
            "Silent mode",
            isOn: Binding(
              get: { bundle.mapping.silent_mode },
              set: { on in model.editControls { $0.silent_mode = on } }))
          Button("Reset to defaults", role: .destructive) { Task { await model.resetControls() } }
            .accessibilityIdentifier("controls_reset")
        } header: {
          Text("Timing and silent mode")
        } footer: {
          Text("In silent mode Sidekick buzzes the phone instead of speaking: one buzz for yes or done, two for no or an error. \"Say the last reply again\" still speaks it.")
        }
      } else {
        Section {
          Text("The mapping lives on the backend and hasn't been downloaded yet. Set up the backend under Settings, and it appears here.")
            .accessibilityIdentifier("controls_missing")
        }
      }

      Section {
        Slider(value: $model.speechVolume, in: SpeechVolume.lowest...1)
          .accessibilityIdentifier("speech_volume")
        Toggle("Listening paused", isOn: Binding(get: { model.micPaused }, set: { model.setPaused($0) }))
      } header: {
        Text("Speech volume: \(Int(model.speechVolume * 100))%")
      } footer: {
        Text("This is how loud Sidekick itself speaks. The glasses' own volume belongs to the glasses, and apps can neither read nor change it.")
      }

      Section {
        Picker("A nod moves axis", selection: $model.nodAxis) {
          ForEach(GyroAxis.allCases) { Text($0.rawValue).tag($0) }
        }
        Picker("A shake moves axis", selection: $model.shakeAxis) {
          ForEach(GyroAxis.allCases) { Text($0.rawValue).tag($0) }
        }
        Button("Learn from my nod (nod for 4 seconds)") { learn(.nod) }
        Button("Learn from my head shake (shake for 4 seconds)") { learn(.shake) }
      } header: {
        Text("Head movement axes")
      } footer: {
        Text(learning ?? "Meta's current software reports head movement turned by 90 degrees on glasses without a display, so the axes can be set here or learned from one nod and one shake.")
      }

      if model.selectedSource == .mockGlasses, let bundle = model.controlsBundle {
        Section {
          ForEach(bundle.inputs.filter { Self.mockCanDo.contains($0.id) }) { input in
            Button("\(input.group): \(input.title)") {
              Task { await model.tryOnMock(input.id) }
            }
            .accessibilityIdentifier("try_\(input.id)")
          }
          // Not an input: the glasses keep a single tap for themselves. It pauses their
          // session, and Sidekick must leave it paused. A second tap resumes it.
          Button("Touchpad: single tap (the glasses pause)") {
            Task { await model.tryOnMock("touch_tap") }
          }
          .accessibilityIdentifier("try_pause_tap")
        } header: {
          Text("Try it on the mock glasses")
        } footer: {
          Text("Each button makes the simulated glasses do that input. Its switch at the top must be on. What happened shows under Diagnostics.")
        }
      }

      Section {
        LabeledContent("Buttons and touchpad", value: controls.inputsText)
        LabeledContent("Head movement", value: controls.motionText)
        LabeledContent("Last input", value: controls.lastGesture)
        if !model.controlNote.isEmpty {
          Text(model.controlNote).font(.footnote).foregroundStyle(Theme.Palette.text2)
        }
      } header: {
        Text("Diagnostics")
      }
    }
    .listRowBackground(Theme.Palette.surface)
    .themedList()
    .contentMargins(.bottom, 40, for: .scrollContent)
    .navigationTitle("Silent controls")
    .navigationBarTitleDisplayMode(.inline)
  }

  /// One switch with a short line under it saying what it does.
  private func flag(_ title: String, _ help: String, _ isOn: Binding<Bool>, _ id: String) -> some View {
    Toggle(isOn: isOn) {
      VStack(alignment: .leading, spacing: 2) {
        Text(title).foregroundStyle(Theme.Palette.text)
        Text(help).font(.footnote).foregroundStyle(Theme.Palette.text2)
      }
    }
    .accessibilityIdentifier(id)
  }

  private static let mockCanDo: Set<String> = [
    "capture_short", "capture_double", "capture_hold", "touch_double", "swipe_up", "swipe_down", "swipe_left",
    "swipe_right", "nod", "shake", "donned",
  ]

  private func number(_ field: WritableKeyPath<ControlsMapping, Double>) -> Binding<Double> {
    Binding(
      get: { model.controlsBundle?.mapping[keyPath: field] ?? 0 },
      set: { value in model.editControls { $0[keyPath: field] = (value * 100).rounded() / 100 } })
  }

  private func learn(_ gesture: HeadGesture) {
    learning = "Watching…"
    Task { learning = await model.learnAxis(for: gesture) }
  }
}

/// One input: its symbol and name with one switch, then what it does when Sidekick is idle
/// and while it is answering, side by side. The switch and the two menus are separate rows
/// of the list, so a tap on one never sets off another.
private struct InputRow: View {
  @EnvironmentObject private var model: AppModel
  let input: ControlInput
  let bundle: ControlsBundle

  var body: some View {
    let on = GestureLook.isOn(bundle.mapping, input.id)
    // The name is its own element (not the switch's label), so it can be found by its id.
    HStack(spacing: 12) {
        Image(systemName: GestureLook.symbol(input.id))
          .font(.system(size: 18, weight: .medium))
          .foregroundStyle(on ? Theme.Palette.accent : Theme.Palette.text3)
          .frame(width: 40, height: 40)
          .background(Theme.Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        VStack(alignment: .leading, spacing: 2) {
          Text(input.title).font(.headline).foregroundStyle(Theme.Palette.text)
            .accessibilityIdentifier("input_\(input.id)")
          if input.via == "unverified" {
            Text("Not yet seen arriving from real glasses.").font(.footnote).foregroundStyle(Theme.Palette.warn)
          }
          if let note = input.note {
            Text(note).font(.footnote).foregroundStyle(Theme.Palette.text3)
          }
        }
      Spacer(minLength: 8)
      Toggle(
        input.title,
        isOn: Binding(
          get: { on },
          set: { value in model.editControls { GestureLook.set(on: value, input: input.id, in: &$0) } })
      )
      .labelsHidden()
      .accessibilityIdentifier("on_\(input.id)")
    }
    .listRowSeparator(.hidden, edges: .bottom)

    HStack(spacing: 8) {
      ForEach(ControlContext.allCases) { context in
        ActionPicker(input: input, context: context, bundle: bundle)
      }
    }
    .listRowSeparator(.hidden, edges: .top)

    ForEach(ControlContext.allCases) { context in
      let binding = bundle.mapping.binding(input.id, context)
      if binding.action == "say" {
        CustomCommandField(input: input.id, context: context, binding: binding)
      }
    }
  }
}

/// What an input does in one context: a menu on a raised block, with the context's name
/// over the current choice.
private struct ActionPicker: View {
  @EnvironmentObject private var model: AppModel
  let input: ControlInput
  let context: ControlContext
  let bundle: ControlsBundle

  var body: some View {
    let binding = bundle.mapping.binding(input.id, context)
    let chosen = GestureLook.chosen(binding)
    Menu {
      Picker(
        context.title,
        selection: Binding(
          get: { chosen },
          set: { action in model.editBinding(input.id, context) { GestureLook.choose(action, for: &$0) } })
      ) {
        ForEach(bundle.actions) { Text($0.title).tag($0.id) }
      }
    } label: {
      HStack(spacing: 6) {
        VStack(alignment: .leading, spacing: 2) {
          Text(context.title).font(.caption).foregroundStyle(Theme.Palette.text3)
          Text(bundle.action(chosen)?.title ?? "Nothing")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(chosen == "none" ? Theme.Palette.text3 : Theme.Palette.text)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.Palette.text3)
      }
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
      .background(Theme.Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.borderless)
    .accessibilityIdentifier("action_\(input.id)_\(context.rawValue)")
  }
}

/// The words of a custom spoken command. Saved when Return is pressed, not on every letter.
private struct CustomCommandField: View {
  @EnvironmentObject private var model: AppModel
  let input: String
  let context: ControlContext
  let binding: ControlBinding
  @State private var words = ""

  var body: some View {
    TextField("Command to send, then Return", text: $words)
      .textInputAutocapitalization(.never)
      .onAppear { words = binding.text }
      .onSubmit {
        let text = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.editBinding(input, context) { $0.text = text }
      }
    Toggle(
      "Take a photo with it",
      isOn: Binding(
        get: { binding.photo },
        set: { on in model.editBinding(input, context) { $0.photo = on } }))
  }
}

/// A live test of the hand signs with the phone's own camera: what Sidekick sees, how sure
/// Apple Vision is, how long the sign has been held, and what it would do right now.
/// Nothing is recorded or sent. It stops by itself after 30 seconds or when the screen is left.
private struct TryItCard: View {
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
    .sensoryFeedback(.success, trigger: tester.recognised)
    .accessibilityIdentifier("try_it_card")
  }

  private var preview: some View {
    ZStack(alignment: .topLeading) {
      RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.Palette.raised)
      if tester.running {
        CameraPreview(session: tester.feed.session)
        HandSkeletonOverlay(hands: tester.hands, mirrored: front)
        HStack(spacing: 5) {
          Circle().fill(Theme.Palette.bad).frame(width: 7, height: 7)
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
