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
      .listRowBackground(Theme.Palette.surface)
      Section {
        flag(
          "Capture button and touchpad", "Presses and swipes on the glasses run a command.", $model.flags.inputs,
          "flag_inputs")
        flag("Nod and head shake", "Answer yes or no without speaking.", $model.flags.headGestures, "flag_head")
        flag(
          "Brief when I put the glasses on", "A short spoken summary, at most once in a while.",
          $model.flags.wearBrief, "flag_wear")
        flag(
          "High-quality photos", "Uses the glasses' photo mode, and a frame from video if that fails within 10 seconds.",
          $model.flags.hqPhoto, "flag_hq_photo")
        flag(
          "Wi-Fi Aware pairing", "Only in the entitled build: shows a pairing code to confirm. Other builds ignore it.",
          $model.flags.wifiAware, "flag_wifi_aware")
      } header: {
        Text("Glasses")
      } footer: {
        Text("The first two need Inputs and Motion switched on for Sidekick in Meta's Developer Center.")
      }
      .listRowBackground(Theme.Palette.surface)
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
      .listRowBackground(Theme.Palette.surface)
      Section {
        flag(
          "Always listening",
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
      .listRowBackground(Theme.Palette.surface)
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
      .listRowBackground(Theme.Palette.surface)

      if let bundle = model.controlsBundle {
        if let error = model.controlsError {
          Section { Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.Palette.bad) }
          .listRowBackground(Theme.Palette.surface)
        }
        if bundle.inputs.contains(where: { $0.via == "unverified" }) {
          // Said once here; each such input has an "Untested" chip (Round B.3 Part C).
          Section {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
              UntestedChip()
              Text("Listed in Meta's docs but not yet seen arriving from real glasses. On Ray-Ban Meta a swipe also changes the glasses' own volume, so it may never reach Sidekick.")
                .font(.footnote)
                .foregroundStyle(Theme.Palette.text2)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("untested_explained")
          }
          .listRowBackground(Theme.Palette.surface)
        }
        if !bundle.conflicts.isEmpty {
          Section("Check these") {
            ForEach(bundle.conflicts, id: \.self) { warning in
              Label(warning, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.Palette.warn)
            }
          }
          .listRowBackground(Theme.Palette.surface)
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
        .listRowBackground(Theme.Palette.surface)

        ForEach(bundle.groups.filter { group == "All" || $0 == group }, id: \.self) { name in
          Section(name) {
            if name == "Hand signs" { TryItCard(bundle: bundle) }
            ForEach(bundle.inputs.filter { $0.group == name }) { input in
              InputRow(input: input, bundle: bundle)
            }
          }
          .listRowBackground(Theme.Palette.surface)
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
        .listRowBackground(Theme.Palette.surface)
      } else {
        Section {
          Text("The mapping lives on the backend and hasn't been downloaded yet. Set up the backend under Settings, and it appears here.")
            .accessibilityIdentifier("controls_missing")
        }
        .listRowBackground(Theme.Palette.surface)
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
      .listRowBackground(Theme.Palette.surface)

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
      .listRowBackground(Theme.Palette.surface)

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
        .listRowBackground(Theme.Palette.surface)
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
      .listRowBackground(Theme.Palette.surface)
    }
    .listRowBackground(Theme.Palette.surface)
    .themedList()
    .contentMargins(.bottom, 40, for: .scrollContent)
    .navigationTitle("Silent controls")
    .themedNavigationBar()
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
  /// Switched on before anything was chosen: an input with no action can't be on yet, so the
  /// switch shows the pickers, and picking an action turns it on.
  @State private var revealed = false

  var body: some View {
    let on = GestureLook.isOn(bundle.mapping, input.id) || revealed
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
            // The note says the same as the one explanation at the top, so only the chip shows.
            UntestedChip()
          } else if let note = input.note {
            Text(note).font(.footnote).foregroundStyle(Theme.Palette.text3)
          }
        }
      Spacer(minLength: 8)
      Toggle(
        input.title,
        isOn: Binding(
          get: { on },
          set: { value in
            // The pickers slide in under the row, or out (none of it with Reduce Motion).
            withAnimation(Theme.Motion.unlessReduced(Theme.Motion.base)) { revealed = value }
            model.editControls { GestureLook.set(on: value, input: input.id, in: &$0) }
          })
      )
      .labelsHidden()
      .accessibilityIdentifier("on_\(input.id)")
    }
    .listRowSeparator(on ? .hidden : .visible, edges: .bottom)
    // Once the mapping itself changes (an action picked, "Nothing" picked twice, an edit on
    // the dashboard), it decides again.
    .onChange(of: GestureLook.isOn(bundle.mapping, input.id)) { _, _ in revealed = false }

    // Switched off, an input does nothing, so its choices are hidden until it is on again.
    if on {
      ViewThatFits(in: .horizontal) {
        HStack(spacing: Theme.Space.s) {
          ForEach(ControlContext.allCases) { context in
            ActionPicker(input: input, context: context, bundle: bundle)
          }
        }
        // At the largest text sizes the two pickers stack instead of squeezing.
        VStack(spacing: Theme.Space.s) {
          ForEach(ControlContext.allCases) { context in
            ActionPicker(input: input, context: context, bundle: bundle)
          }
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
          Text(bundle.action(chosen).map { $0.short ?? $0.title } ?? "Nothing")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(chosen == "none" ? Theme.Palette.text3 : Theme.Palette.text)
            .lineLimit(1)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(Theme.Palette.text3)
      }
      .padding(.horizontal, 10)
      .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
      .background(Theme.Palette.raised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.borderless)
    .accessibilityLabel("\(input.title), \(context.title)")
    .accessibilityValue(bundle.action(chosen)?.title ?? "Nothing")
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
    TextField("Command to send", text: $words)
      .fieldTextSize()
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
