import PhotosUI
import SwiftUI

/// First launch: where the backend is, and the token. Both go into the Keychain.
struct SetupView: View {
  var body: some View {
    NavigationStack {
      Form { BackendForm() }
        .navigationTitle("Set up Sidekick")
    }
  }
}

struct BackendForm: View {
  @EnvironmentObject private var model: AppModel
  @State private var url = ""
  @State private var token = ""
  @State private var message: String?
  @State private var saving = false

  var body: some View {
    Section {
      TextField("https://your-pc.your-tailnet.ts.net", text: $url)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .keyboardType(.URL)
        .accessibilityIdentifier("backend_url_field")
      SecureField("Bearer token", text: $token)
        .accessibilityIdentifier("backend_token_field")
      Button(saving ? "Checking…" : "Save and test") {
        saving = true
        Task {
          message = await model.saveConfig(url: url, token: token) ?? "Connected."
          saving = false
        }
      }
      .disabled(saving || url.isEmpty || token.isEmpty)
      .accessibilityIdentifier("backend_save_button")
    } header: {
      Text("Backend")
    } footer: {
      Text(message ?? "The address of your PC on Tailscale and the token from its .env file. Both are stored in the iPhone's Keychain.")
    }
    .onAppear {
      if url.isEmpty { url = model.config?.baseURL.absoluteString ?? "" }
    }
  }
}

struct StatusView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var glasses: GlassesCamera

  var body: some View {
    NavigationStack {
      List {
        Section("Backend") {
          row("Connection", model.backendOK == nil ? "not checked" : (model.backendOK == true ? "connected" : "unreachable"), id: "status_backend")
          row("Address", model.config?.baseURL.host ?? "not set")
          if let status = model.backendStatus {
            row("Spent today", String(format: "$%.4f", status.spend_today_usd), id: "status_spend_today")
            row("Spent this month", String(format: "$%.2f of $%.0f", status.spend_month_usd, status.budget_usd))
            row("Backend version", status.version)
          }
          row("Waiting to send", "\(model.queued)")
        }
        Section("Glasses") {
          row("Photo source", model.selectedSource.title)
          row("Registration", glasses.registrationText)
          row("Device", glasses.hasActiveDevice ? "active" : "none")
          row("Session", glasses.sessionText, id: "status_session")
          if glasses.pausedOnGlasses {
            // A pause made on the glasses is only undone here or by another tap on them.
            Button("Resume glasses") { glasses.resumeSession() }
              .accessibilityIdentifier("resume_glasses")
          }
          row("Stream", glasses.streamText)
          // Battery and thermal warnings come from real hardware and are wired up in Phase 3.
          row("Battery and heat", "from Phase 3")
        }
        Section("Last error") {
          Text(model.lastError ?? glasses.lastError ?? "none")
        }
        if model.flags.pocketMode {
          Section("Pocket mode") {
            row("State", model.pocketText, id: "pocket_status")
            row("Microphone", model.pocketRoute)
            row("Lock Screen", model.pocketLockScreen)
            row("Hey Meta", model.invocations.text)
            row("Phone battery use", model.pocketDrain)
            Text("Finished while locked: \(model.pocketDone)")
            Text("Came back after a drop: \(model.pocketReturns)")
          }
        }
        Section("App") {
          row("Build", AppModel.build, id: "status_build")
          row("Signature", SigningInfo.daysLeft().map { "\($0) days left" } ?? "no profile (simulator)")
        }
      }
      .navigationTitle("Status")
      .refreshable { await model.refresh() }
    }
  }

  private func row(_ label: String, _ value: String, id: String? = nil) -> some View {
    LabeledContent(label, value: value).accessibilityIdentifier(id ?? label)
  }
}

struct SettingsView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var mock: MockGlassesSource
  @ObservedObject private var logger = RemoteLogger.shared
  @State private var picked: PhotosPickerItem?
  @State private var voiceMessage: String?

  var body: some View {
    NavigationStack {
      Form {
        BackendForm()
        Section {
          if model.voices.isEmpty {
            Text("The backend has no voice set up, so the phone's own voice is used.")
              .foregroundStyle(.secondary)
          } else {
            Picker("Voice", selection: $model.voiceID) {
              Text("Backend default").tag("")
              ForEach(model.voices) { Text($0.label).tag($0.id) }
            }
            .accessibilityIdentifier("voice_picker")
            Button("Play a sample") {
              Task { voiceMessage = await model.playVoiceSample() }
            }
          }
          LabeledContent("Offline voice", value: model.builtInVoiceName)
        } header: {
          Text("Voice")
        } footer: {
          Text(voiceMessage ?? "Replies are spoken by the backend. Offline, the phone uses its best installed US English voice; Premium and Enhanced voices are a free download in the iPhone's Settings under Accessibility, in the spoken content voices list.")
        }
        Section {
          NavigationLink("Controls") { ControlsView(controls: model.controls) }
            .accessibilityIdentifier("silent_controls_link")
        } footer: {
          Text("Control Sidekick without speaking: hand signs, the capture button, the touchpad, a nod or a head shake. Choose what each one does. Experimental, and off until you turn it on.")
        }
        Section {
          NavigationLink("New features") { ExtrasSettingsView() }
            .accessibilityIdentifier("extras_link")
        } footer: {
          Text("Quick-mode chips, QR and barcode reading, phone actions, interrupt, an offline copy and direct mode. Each has its own switch and is off until you turn it on.")
        }
        Section {
          Toggle("Show glances on the Lock Screen", isOn: $model.lockScreenGlance)
            .accessibilityIdentifier("lock_screen_glance")
          if !model.lockScreenNote.isEmpty {
            Text(model.lockScreenNote).font(.footnote).foregroundStyle(.secondary)
          }
        } footer: {
          Text("A trial. After a \"show me\u{2026}\" command the answer also appears on the Lock Screen for 15 minutes. It needs the build that includes the widget.")
        }
        Section {
          Toggle("See through the phone's camera", isOn: $mock.liveCamera)
          if !mock.liveCamera {
            PhotosPicker("Choose what the mock glasses see", selection: $picked, matching: .images)
            if mock.customPhoto != nil {
              Button("Use the built-in sample receipt") { mock.setCustomPhoto(nil) }
            }
          }
        } header: {
          Text("Mock glasses")
        } footer: {
          Text(mock.liveCamera ? "Photos are whatever the phone's back camera sees." : (mock.customPhoto == nil ? "Photos are the built-in sample receipt." : "Photos are your chosen picture."))
        }
        Section("Log (newest first)") {
          ForEach(Array(logger.recent.reversed().prefix(60).enumerated()), id: \.offset) { _, entry in
            VStack(alignment: .leading) {
              Text("\(entry.source)/\(entry.event)").font(.caption).bold()
                .foregroundStyle(entry.level == "error" ? .red : .primary)
              if !entry.message.isEmpty { Text(entry.message).font(.caption2) }
            }
          }
        }
      }
      .navigationTitle("Settings")
      .onChange(of: picked) { _, item in
        guard let item else { return }
        Task {
          if let data = try? await item.loadTransferable(type: Data.self) {
            mock.setCustomPhoto(data)
          }
        }
      }
    }
  }
}
