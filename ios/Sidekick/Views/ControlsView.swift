import SwiftUI

/// Settings > Controls: which input does what, separately for when Sidekick is idle and when it
/// is waiting on an answer. The mapping is kept on the backend, so it can also be edited from
/// the dashboard, and the list of actions comes from there too.
struct ControlsView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var controls: GlassesControls
  @State private var learning: String?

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

        ForEach(bundle.groups, id: \.self) { group in
          Section(group) {
            ForEach(bundle.inputs.filter { $0.group == group }) { input in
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

/// One input: a switch and an action for each of the two contexts. Each part is its own row
/// of the list, so a tap on one control never sets off another.
private struct InputRow: View {
  @EnvironmentObject private var model: AppModel
  let input: ControlInput
  let bundle: ControlsBundle

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(input.title).font(.headline).accessibilityIdentifier("input_\(input.id)")
      if input.via == "unverified" {
        Text("Not yet seen arriving from real glasses.")
          .font(.footnote).foregroundStyle(Theme.Palette.warn)
      }
      if let note = input.note {
        Text(note).font(.footnote).foregroundStyle(.secondary)
      }
    }
    ForEach(ControlContext.allCases) { context in
      let binding = bundle.mapping.binding(input.id, context)
      Toggle(
        "\(context.title): on",
        isOn: Binding(
          get: { binding.on },
          set: { on in model.editBinding(input.id, context) { $0.on = on } })
      )
      .accessibilityIdentifier("on_\(input.id)_\(context.rawValue)")
      Picker(
        "\(context.title): does",
        selection: Binding(
          get: { binding.action },
          set: { action in
            model.editBinding(input.id, context) {
              $0.action = action
              // A custom command needs its words before it can be switched on.
              if action == "say", $0.text.isEmpty { $0.on = false }
            }
          })
      ) {
        ForEach(bundle.actions) { Text($0.title).tag($0.id) }
      }
      .accessibilityIdentifier("action_\(input.id)_\(context.rawValue)")
      if binding.action == "say" {
        CustomCommandField(input: input.id, context: context, binding: binding)
      }
    }
    if input.group == "Hand signs" {
      NavigationLink("Try \"\(input.title)\" with the phone camera") { TryItView(input: input) }
    }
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

/// A live test of one hand sign with the phone's own camera: what was recognised, and how sure
/// Apple Vision was. Nothing is recorded or sent.
private struct TryItView: View {
  @EnvironmentObject private var model: AppModel
  let input: ControlInput
  @StateObject private var tester = SignTester()
  @State private var front = true

  var body: some View {
    Form {
      Section {
        CameraPreview(session: tester.feed.session)
          .frame(height: 360)
          .listRowInsets(EdgeInsets())
        Toggle("Use the front camera", isOn: $front)
      } footer: {
        Text("The front camera lets you watch the screen while you make the sign. The glasses see your hand from behind, like the back camera does.")
      }
      Section {
        LabeledContent("Looking for", value: input.title)
        LabeledContent("Seeing now", value: tester.seen)
        LabeledContent("Confidence", value: "\(Int(tester.confidence * 100))%")
        LabeledContent("Held long enough", value: tester.held)
        if let error = tester.error { Text(error).foregroundStyle(Theme.Palette.bad) }
        if tester.held == input.title {
          Label("Recognised", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.Palette.ok)
        }
      }
    }
    .themedList()
    .navigationTitle("Try: \(input.title)")
    .onAppear { start() }
    .onChange(of: front) { _, _ in start() }
    .onDisappear { tester.stop() }
  }

  private func start() {
    let bundle = model.controlsBundle
    tester.start(front: front, holdSeconds: bundle?.mapping.hold_seconds ?? 0.5) { bundle?.title($0) ?? $0 }
  }
}

@MainActor
private final class SignTester: ObservableObject {
  @Published var seen = "nothing yet"
  @Published var confidence: Float = 0
  @Published var held = "not yet"
  @Published var error: String?
  let feed = PhoneFrameFeed()
  private var watcher: HandSignWatcher?

  func start(front: Bool, holdSeconds: Double, title: @escaping (String) -> String) {
    feed.stop()
    held = "not yet"
    let made = HandSignWatcher(
      onReading: { [weak self] reading in
        Task { @MainActor in
          self?.seen = reading.sign.map { title($0.rawValue) } ?? "no sign"
          self?.confidence = reading.confidence
        }
      },
      onSign: { [weak self] sign, _ in
        Task { @MainActor in
          self?.held = title(sign.rawValue)
          // Keep watching, so several tries can be made in a row.
          self?.watcher?.arm(holdSeconds: holdSeconds)
        }
      })
    watcher = made
    made.arm(holdSeconds: holdSeconds)
    Task {
      do {
        try await feed.start(front: front, watcher: made)
        error = nil
      } catch {
        self.error = error.localizedDescription
      }
    }
  }

  func stop() {
    watcher?.disarm()
    feed.stop()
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
