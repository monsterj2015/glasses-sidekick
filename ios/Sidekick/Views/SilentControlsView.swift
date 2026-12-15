import SwiftUI

/// Settings for silent controls: the feature flags, which gesture does what, and a way to try
/// each gesture on the mock glasses.
struct SilentControlsView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var controls: GlassesControls
  @State private var learning: String?

  var body: some View {
    Form {
      Section {
        Toggle("Capture button and touchpad", isOn: $model.flags.inputs)
          .accessibilityIdentifier("flag_inputs")
        Toggle("Nod and head shake", isOn: $model.flags.headGestures)
          .accessibilityIdentifier("flag_head")
        Toggle("Hand signs", isOn: $model.flags.handSigns)
          .accessibilityIdentifier("flag_hands")
        LabeledContent("Buttons and touchpad", value: controls.inputsText)
        LabeledContent("Head movement", value: controls.motionText)
        LabeledContent("Last gesture", value: controls.lastGesture)
      } header: {
        Text("Experimental features")
      } footer: {
        Text(
          model.controlNote.isEmpty
            ? "All three are off until you turn them on. The first two use experimental glasses features that must also be switched on for Sidekick in Meta's Developer Center (Inputs and Motion). Hand signs are read on the phone from camera frames, and only while the glasses camera is already running for a photo."
            : model.controlNote)
      }

      ForEach(SilentGesture.Group.allCases, id: \.self) { group in
        Section {
          ForEach(SilentGesture.allCases.filter { $0.group == group }) { gesture in
            Picker(gesture.title, selection: binding(for: gesture)) {
              ForEach(SilentAction.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("map_\(gesture.rawValue)")
          }
        } header: {
          Text(group.rawValue)
        } footer: {
          Text(Self.footer(for: group))
        }
      }

      Section {
        TextField("What am I looking at?", text: $model.snapQuestion)
        Button("Use the default mapping") { model.mapping = .defaults }
      } header: {
        Text("\"Take a photo and ask\" asks")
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

      if model.selectedSource == .mockGlasses {
        Section {
          ForEach(SilentGesture.allCases.filter { $0.group != .hands }) { gesture in
            Button("\(gesture.group.rawValue): \(gesture.title)") {
              Task { await model.tryOnMock(gesture) }
            }
            .accessibilityIdentifier("try_\(gesture.rawValue)")
          }
        } header: {
          Text("Try it on the mock glasses")
        } footer: {
          Text("Each button makes the simulated glasses do that gesture. The matching switch above must be on. What happened shows under the switches.")
        }
      }
    }
    .navigationTitle("Silent controls")
  }

  private func binding(for gesture: SilentGesture) -> Binding<SilentAction> {
    Binding(get: { model.mapping[gesture] }, set: { model.mapping[gesture] = $0 })
  }

  private func learn(_ gesture: HeadGesture) {
    learning = "Watching…"
    Task { learning = await model.learnAxis(for: gesture) }
  }

  private static func footer(for group: SilentGesture.Group) -> String {
    switch group {
    case .buttons:
      return "A short press waits about half a second before it acts, in case a second press follows. Ray-Ban Meta has no action button; it is listed for glasses that do."
    case .touchpad:
      return "The glasses keep a single tap for themselves: it pauses their connection to Sidekick, and tapping again resumes it. Sidekick can't change that, only react to it. Swipes may be kept by the glasses for their own volume and never arrive."
    case .head:
      return "A nod or shake only counts as yes or no for 30 seconds after Sidekick asks something, such as during a game. A head shake while Sidekick is talking stops it."
    case .hands:
      return "Hold the sign steady in front of the glasses for about a second."
    }
  }
}

/// One line on the main screen while silent controls are switched on.
struct ControlsStatusRow: View {
  @ObservedObject var controls: GlassesControls
  let flags: FeatureFlags

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      if flags.inputs {
        Text("Silent controls: \(controls.inputsText)").accessibilityIdentifier("controls_state")
      }
      if flags.headGestures { Text("Head gestures: \(controls.motionText)") }
      if controls.lastGesture != "none yet" { Text("Last gesture: \(controls.lastGesture)") }
    }
    .font(.footnote)
    .foregroundStyle(.secondary)
  }
}
