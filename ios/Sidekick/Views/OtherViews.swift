import PhotosUI
import SwiftUI

/// First launch: where the backend is, and the token. Both go into the Keychain.
struct SetupView: View {
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 18) {
        StateOrb(state: .listening, size: 84)
          .padding(.top, 24)
          .accessibilityHidden(true)
        Text("Connect Sidekick to your PC")
          .font(.system(.title, weight: .bold).width(.expanded))
          .foregroundStyle(Theme.Palette.text)
        Text("Sidekick thinks on your PC and reaches it over Tailscale. It needs the PC\u{2019}s address and the token from its .env file.")
          .foregroundStyle(Theme.Palette.text2)
        BackendFields()
        Label("Nothing is sent anywhere except your own PC. You can change both later in Settings.", systemImage: "lock")
          .font(.footnote)
          .foregroundStyle(Theme.Palette.text3)
      }
      .padding(.horizontal, 24)
      .padding(.bottom, 24)
    }
    .background(Theme.Palette.void.ignoresSafeArea())
  }
}

/// The address, the token and "Save and test", used on first run and again from Settings.
struct BackendFields: View {
  @EnvironmentObject private var model: AppModel
  @State private var url = ""
  @State private var token = ""
  @State private var reveal = false
  @State private var message: String?
  @State private var failed = false
  @State private var saving = false
  private enum Field { case url, token }
  @FocusState private var focus: Field?

  private var ready: Bool { !saving && !url.isEmpty && !token.isEmpty }

  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      ThemedField(label: "Backend address", focused: focus == .url) {
        TextField("https://your-pc.your-tailnet.ts.net", text: $url)
          .textInputAutocapitalization(.never)
          .autocorrectionDisabled()
          .keyboardType(.URL)
          .focused($focus, equals: .url)
          .accessibilityIdentifier("backend_url_field")
      }
      ThemedField(label: "Bearer token", focused: focus == .token) {
        HStack {
          Group {
            if reveal {
              TextField("Bearer token", text: $token)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            } else {
              SecureField("Bearer token", text: $token)
            }
          }
          .focused($focus, equals: .token)
          .accessibilityIdentifier("backend_token_field")
          Button {
            reveal.toggle()
          } label: {
            Image(systemName: reveal ? "eye.slash" : "eye").foregroundStyle(Theme.Palette.text3)
              .frame(width: 44, height: 44)
          }
          .accessibilityLabel(reveal ? "Hide the token" : "Show the token")
        }
      }
      Text("Paste it from the SIDEKICK_BEARER_TOKEN line. Both are stored in this iPhone\u{2019}s Keychain.")
        .font(.footnote)
        .foregroundStyle(Theme.Palette.text3)
      Button {
        saving = true
        focus = nil
        Task {
          let problem = await model.saveConfig(url: url, token: token)
          failed = problem != nil
          message = problem ?? "Connected."
          saving = false
        }
      } label: {
        HStack(spacing: 8) {
          if saving { Spinner().tint(Theme.Palette.text3) }
          Text(saving ? "Checking" : "Save and test").font(.system(.body, weight: .bold))
        }
        .foregroundStyle(ready ? Theme.Palette.accentInk : Theme.Palette.text3)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background(
          ready ? Theme.Palette.accent : Theme.Palette.raised,
          in: RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
      }
      .buttonStyle(.plain)
      .disabled(!ready)
      .accessibilityIdentifier("backend_save_button")
      if let message {
        Label(message, systemImage: failed ? "exclamationmark.triangle" : "checkmark")
          .font(.subheadline)
          .foregroundStyle(failed ? Theme.Palette.bad : Theme.Palette.ok)
          .accessibilityIdentifier("backend_result")
      }
    }
    .onAppear {
      if url.isEmpty { url = model.config?.baseURL.absoluteString ?? "" }
    }
  }
}

/// Read-only, and ordered by how often it matters: spending, the four things that can be
/// wrong, the signature's days, then the details.
struct StatusView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var glasses: GlassesCamera
  @State private var showDetails = false
  @State private var showAddress = false
  @State private var history: DayStats?

  /// Where the month's spending ends up if every day costs what the days so far did.
  nonisolated static func onPace(spent: Double, day: Int, daysInMonth: Int) -> Double {
    guard day > 0 else { return spent }
    return spent / Double(day) * Double(daysInMonth)
  }

  nonisolated static func signingLine(daysLeft: Int?) -> String {
    guard let daysLeft else { return "No signing profile (simulator)" }
    if daysLeft <= 0 { return "Signature expired. Sideload a new build." }
    return "Signature expires in \(daysLeft) day\(daysLeft == 1 ? "" : "s")"
  }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 10) {
          spendCard
          tiles
          if glasses.pausedOnGlasses {
            // A pause made on the glasses is only undone here or by another tap on them.
            Button("Resume glasses") { glasses.resumeSession() }
              .font(.headline)
              .frame(maxWidth: .infinity, minHeight: 48)
              .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
              .accessibilityIdentifier("resume_glasses")
          }
          signingCard
          NavigationLink { PhoneTestView() } label: {
            GlassCard {
              HStack {
                Label("Phone test", systemImage: "checklist").foregroundStyle(Theme.Palette.text)
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Theme.Palette.text3)
              }
            }
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("phone_test_link")
          GlassesCheckCard(
            check: model.glassesCheck, mock: model.selectedSource == .mockGlasses,
            onMock: { model.checkMockInput($0) })
          ListeningCard()
          if model.brain.whatLeft { WhatLeftCard() }
          LatencyCard(records: model.latency)
          GlassesFactsCard(glasses: glasses)
          if model.flags.pocketMode { pocketCard }
          GlassCard {
            DisclosureGroup("Details", isExpanded: $showDetails) {
              VStack(spacing: 0) {
                StatRow(label: "Waiting to send", value: "\(model.queued)")
                StatRow(label: "Session", value: StatusWords.session(glasses.sessionText), id: "status_session")
                StatRow(label: "Camera", value: StatusWords.stream(glasses.streamText))
                StatRow(label: "Glasses nearby", value: glasses.hasActiveDevice ? "Yes" : "No")
                StatRow(label: "Meta AI app", value: StatusWords.registration(glasses.registrationText))
                StatRow(label: "Last error", value: model.lastError ?? glasses.lastError ?? "None")
                if let status = model.backendStatus, let spent = status.live_today_usd, let cap = status.live_cap_usd {
                  StatRow(label: "Live lookups today", value: String(format: "$%.2f of $%.2f", spent, cap), mono: true)
                }
                if let status = model.backendStatus, status.features?.deep == true, let spent = status.deep_today_usd,
                  let cap = status.deep_cap_usd
                {
                  StatRow(
                    label: "Thinking hard today", value: String(format: "$%.2f of $%.2f", spent, cap), mono: true,
                    id: "status_deep_spend")
                }
                StatRow(label: "Backend version", value: model.backendStatus?.version ?? "Unknown")
              }
            }
            .font(.headline)
            .foregroundStyle(Theme.Palette.text)
            .accessibilityIdentifier("status_details")
          }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 40)
      }
      .background(Theme.Palette.void.ignoresSafeArea())
      .refreshable {
        await model.refresh()
        history = try? await model.backend?.dayStats()
      }
      .task(id: model.tab) {
        guard model.tab == .status else { return }
        history = try? await model.backend?.dayStats()
      }
      .screenHeader("Status") {
        Button {
          Task { await model.refresh() }
        } label: {
          Image(systemName: "arrow.clockwise")
            .foregroundStyle(Theme.Palette.text2)
            .frame(width: 44, height: 44)
            .background(Theme.Palette.surface, in: Circle())
            .overlay { Circle().strokeBorder(Theme.Palette.hairline) }
        }
        .accessibilityLabel("Refresh")
      }
      .tabBarFade()
    }
  }

  @ViewBuilder private var spendCard: some View {
    GlassCard(padding: 16) {
      if let status = model.backendStatus {
        let fraction = BudgetBar.fraction(spent: status.spend_month_usd, cap: status.budget_usd)
        let color = BudgetBar.color(fraction: fraction)
        let calendar = Calendar.current
        let day = calendar.component(.day, from: Date())
        let days = calendar.range(of: .day, in: .month, for: Date())?.count ?? 30
        VStack(alignment: .leading, spacing: 10) {
          HStack(alignment: .center, spacing: 16) {
            RingGauge(fraction: fraction)
            VStack(alignment: .leading, spacing: 4) {
              Text(fraction >= 1 ? "Budget reached" : (fraction >= 0.8 ? "Close to your budget" : "Spent this month"))
                .font(Theme.Font.label).foregroundStyle(fraction >= 0.8 ? color : Theme.Palette.text3)
              Text(String(format: "$%.2f", status.spend_month_usd))
                .font(.system(.largeTitle, weight: .semibold)).monospacedDigit()
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(1).minimumScaleFactor(0.6)
              Text(String(format: "of $%.2f, warns at $%.0f", status.budget_usd, status.budget_usd * 0.8))
                .font(.footnote).foregroundStyle(Theme.Palette.text2)
            }
            Spacer(minLength: 0)
          }
          Divider().overlay(Theme.Palette.hairline)
          HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
              Text("Today").font(.footnote).foregroundStyle(Theme.Palette.text3)
              Text(String(format: "$%.4f", status.spend_today_usd)).font(Theme.Font.mono)
                .foregroundStyle(Theme.Palette.text)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: "Spent today: $%.4f", status.spend_today_usd))
            .accessibilityIdentifier("status_spend_today")
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
              Text("On pace for this month").font(.footnote).foregroundStyle(Theme.Palette.text3)
              Text(String(format: "$%.2f", Self.onPace(spent: status.spend_month_usd, day: day, daysInMonth: days)))
                .monospacedDigit().foregroundStyle(Theme.Palette.text)
            }
            .accessibilityElement(children: .combine)
          }
          if let history { SpendChart(stats: history) }
        }
        .opacity(model.backendOK == false ? 0.6 : 1)
      } else {
        Text("Connect to your PC to see spending.").foregroundStyle(Theme.Palette.text2)
      }
    }
  }

  private var tiles: some View {
    let backend: (String, Color) =
      model.backendOK == nil
      ? ("Not checked", Theme.Palette.text3)
      : (model.backendOK == true ? ("Connected", Theme.Palette.ok) : ("Unreachable", Theme.Palette.bad))
    // The PC is shown by its short name; a tap shows the full address, and another hides it.
    let host = model.config?.baseURL.host
    let place = showAddress ? (host ?? "Not set") : StatusWords.pcName(host: host)
    return Grid(horizontalSpacing: 10, verticalSpacing: 10) {
      GridRow {
        Button {
          showAddress.toggle()
        } label: {
          StatTile(
            title: "Backend", symbol: "server.rack", value: backend.0, detail: place, dot: backend.1,
            id: "status_backend")
        }
        .buttonStyle(.plain)
        .accessibilityHint("Shows the full address")
        StatTile(
          title: "Glasses", symbol: "eyeglasses",
          value: StatusWords.glasses(source: model.selectedSource, deviceActive: glasses.hasActiveDevice),
          detail: model.selectedSource == .glasses
            ? StatusWords.registration(glasses.registrationText) : "Standing in for real glasses")
      }
      GridRow {
        // Battery and heat come from real hardware and are wired up in Phase 3.
        StatTile(title: "Battery", symbol: "battery.75percent", value: "No data yet", detail: "Comes with real glasses")
        StatTile(title: "Heat", symbol: "thermometer.medium", value: "No data yet", detail: "Comes with real glasses")
      }
    }
  }

  private var signingCard: some View {
    let left = SigningInfo.daysLeft()
    return GlassCard(padding: 16) {
      VStack(alignment: .leading, spacing: 10) {
        HStack(alignment: .firstTextBaseline) {
          Text(Self.signingLine(daysLeft: left)).font(.headline).foregroundStyle(Theme.Palette.text)
          Spacer()
          Text(AppModel.build).font(Theme.Font.mono).foregroundStyle(Theme.Palette.text2)
            .accessibilityLabel("Build \(AppModel.build)")
            .accessibilityIdentifier("status_build")
        }
        DaysBar(left: left)
        // What the Developer Center needs, as the phone really has it.
        StatRow(label: "Bundle ID", value: SigningInfo.bundleID, id: "status_bundle_id")
        StatRow(label: "Team ID", value: SigningInfo.teamID() ?? "No profile (simulator)", id: "status_team_id")
        StatRow(label: "Variant", value: SigningInfo.isReleaseVariant ? "Release channel" : "Developer Mode", id: "status_variant")
        StatRow(label: "Tuning", value: model.tuningText, id: "status_tuning")
        AppHealthRow(health: AppHealth.shared)
        if let left, left > 0, left <= 2 {
          // From two days left: the steps, so they are at hand. A notification comes too, at
          // 9 AM the day before.
          Text("Sideload a fresh build now:").font(.footnote.weight(.semibold)).foregroundStyle(Theme.Palette.warn)
          ForEach(Array(SigningReminder.steps.enumerated()), id: \.offset) { index, step in
            Text("\(index + 1). \(step)").font(.footnote).foregroundStyle(Theme.Palette.text2)
              .fixedSize(horizontal: false, vertical: true)
          }
        } else if let left, left > 0 {
          Text("Sideload a fresh build before then, or the app stops opening. You'll get a reminder the day before.")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
      }
    }
  }

  private var pocketCard: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 0) {
        Text("Pocket mode").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        StatRow(label: "State", value: model.pocketText, id: "pocket_status")
        StatRow(label: "Microphone", value: model.pocketRoute)
        StatRow(label: "Lock Screen", value: model.pocketLockScreen)
        StatRow(label: "Hey Meta", value: model.invocations.text)
        StatRow(label: "Phone battery use", value: model.pocketDrain)
        Text("Finished while locked: \(model.pocketDone)")
          .foregroundStyle(Theme.Palette.text2).frame(minHeight: 36)
        Text("Came back after a drop: \(model.pocketReturns)")
          .foregroundStyle(Theme.Palette.text2).frame(minHeight: 36)
      }
    }
  }
}

struct SettingsView: View {
  @EnvironmentObject private var model: AppModel
  @EnvironmentObject private var effects: EffectsMonitor
  @ObservedObject var mock: MockGlassesSource
  @State private var voiceMessage: String?

  var body: some View {
    NavigationStack {
      Form {
        Section {
          NavigationLink {
            ScrollView { BackendFields().padding(20) }
              .background(Theme.Palette.void.ignoresSafeArea())
              .navigationTitle("Backend")
          } label: {
            LabeledContent("Address", value: model.config?.baseURL.host ?? "Not set")
          }
          .accessibilityIdentifier("backend_link")
          LabeledContent("Token", value: model.config == nil ? "Not set" : "Saved in Keychain")
        } header: {
          Text("Backend")
        }
        .listRowBackground(Theme.Palette.surface)
        Section {
          if model.voices.isEmpty {
            LabeledContent("Voice", value: "Phone voice only")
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
          if let hint = StatusWords.voiceHint(for: model.builtInVoiceName) {
            Text(hint).font(.footnote).foregroundStyle(Theme.Palette.text2)
              .accessibilityIdentifier("voice_hint")
          }
        } header: {
          Text("Voice")
        } footer: {
          Text(
            voiceMessage
              ?? (model.voices.isEmpty
                ? "Your PC has no voice set up."
                : "Replies are spoken by your PC. Offline, the phone\u{2019}s best US English voice is used."))
        }
        .listRowBackground(Theme.Palette.surface)
        Section {
          LabeledContent("Wake word", value: "\u{201C}Sidekick\u{201D}")
          NavigationLink("Silent controls") { ControlsView(controls: model.controls) }
            .accessibilityIdentifier("silent_controls_link")
          NavigationLink("New features") { ExtrasSettingsView() }
            .accessibilityIdentifier("extras_link")
          NavigationLink("Brain 2.0") { BrainSettingsView() }
            .accessibilityIdentifier("brain_link")
          Toggle("Show glances on the Lock Screen", isOn: $model.lockScreenGlance)
            .accessibilityIdentifier("lock_screen_glance")
          if !model.lockScreenNote.isEmpty {
            Text(model.lockScreenNote).font(.footnote).foregroundStyle(Theme.Palette.text2)
          }
        } header: {
          Text("Listening and controls")
        } footer: {
          // No colon after "Silent controls" anywhere on this screen: a UI test checks that
          // the live status line ("Silent controls: active") is absent while the flags are off.
          Text("Control Sidekick without speaking: hand signs, the capture button, the touchpad, a nod or a head shake, each off until you turn it on. The Lock Screen glance is a trial and needs the build that includes the widget.")
        }
        .listRowBackground(Theme.Palette.surface)
        Section {
          NavigationLink("Mock glasses") { MockGlassesScreen(mock: mock) }
          NavigationLink("Log") { LogScreen() }
          Picker("Visual effects", selection: $effects.pinned) {
            Text("Automatic (\(effects.level.title.lowercased()) now)").tag(Theme.Effects?.none)
            ForEach(Theme.Effects.allCases) { Text($0.title).tag(Theme.Effects?.some($0)) }
          }
          .accessibilityIdentifier("effects_picker")
        } header: {
          Text("Developer")
        } footer: {
          Text("Visual effects step down by themselves in Low Power Mode, when the phone is warm or its battery is low, and with Reduce Motion.")
        }
        .listRowBackground(Theme.Palette.surface)
        // Below the existing sections, so the links the UI tests tap stay where they were.
        SoundAndVoiceSettings(
          previewSounds: { model.previewSounds() },
          previewVoice: { model.previewPhoneVoice($0) })
        Section {
          Text("Sidekick \(AppModel.build)")
            .font(.footnote)
            .foregroundStyle(Theme.Palette.text3)
            .frame(maxWidth: .infinity)
            .listRowBackground(Color.clear)
        }
      }
      .themedList()
      .contentMargins(.bottom, 40, for: .scrollContent)
      // The app draws the title itself, as on the other tabs; the system's is not used.
      .screenHeader("Settings") {}
      .tabBarFade()
    }
  }
}

/// What the mock glasses see. Pushed from Settings > Developer.
struct MockGlassesScreen: View {
  @ObservedObject var mock: MockGlassesSource
  @State private var picked: PhotosPickerItem?

  var body: some View {
    Form {
      Section {
        Toggle("See through the phone's camera", isOn: $mock.liveCamera)
        if !mock.liveCamera {
          PhotosPicker("Choose what the mock glasses see", selection: $picked, matching: .images)
          if mock.customPhoto != nil {
            Button("Use the built-in sample receipt") { mock.setCustomPhoto(nil) }
          }
        }
      } footer: {
        Text(mock.liveCamera ? "Photos are whatever the phone's back camera sees." : (mock.customPhoto == nil ? "Photos are the built-in sample receipt." : "Photos are your chosen picture."))
      }
      Section {
        HStack {
          Button("Low battery") { _ = mock.simulate("battery_low", nodAxis: .x, shakeAxis: .y) }
            .accessibilityIdentifier("mock_battery_low")
          Spacer()
          Button("Too hot") { _ = mock.simulate("too_hot", nodAxis: .x, shakeAxis: .y) }
            .accessibilityIdentifier("mock_too_hot")
        }
        .buttonStyle(.borderless)
        Button("Back to normal") {
          _ = mock.simulate("battery_ok", nodAxis: .x, shakeAxis: .y)
          _ = mock.simulate("cool", nodAxis: .x, shakeAxis: .y)
        }
      } header: {
        Text("Warnings")
      } footer: {
        Text("Sidekick says and shows each warning at most once every ten minutes.")
      }
    }
    .themedList()
    .navigationTitle("Mock glasses")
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

/// What the app logged, newest first. Pushed from Settings > Developer.
struct LogScreen: View {
  @ObservedObject private var logger = RemoteLogger.shared

  var body: some View {
    List {
      ForEach(Array(logger.recent.reversed().prefix(120).enumerated()), id: \.offset) { _, entry in
        VStack(alignment: .leading, spacing: 2) {
          Text("\(entry.source)/\(entry.event)")
            .font(.system(.caption, design: .monospaced).bold())
            .foregroundStyle(
              entry.level == "error" ? Theme.Palette.bad : (entry.level == "warning" ? Theme.Palette.warn : Theme.Palette.text))
          if !entry.message.isEmpty {
            Text(entry.message).font(.system(.caption2, design: .monospaced)).foregroundStyle(Theme.Palette.text2)
          }
        }
        .listRowBackground(Theme.Palette.surface)
      }
    }
    .themedList()
    .navigationTitle("Log")
  }
}

/// Spending on each of the last 14 days as a small line. Straight segments between the real
/// values: nothing is smoothed, because smoothing would draw values that never happened.
struct SpendChart: View {
  let stats: DayStats

  var body: some View {
    let points = DayStats.points(stats.days.map(\.spend_usd))
    VStack(alignment: .leading, spacing: 6) {
      Divider().overlay(Theme.Palette.hairline)
      HStack {
        Text("Last \(stats.days.count) days").font(.footnote).foregroundStyle(Theme.Palette.text3)
        Spacer()
        if let peak = stats.peak {
          Text("most on \(DayStats.shortDate(peak.date)), \(String(format: "$%.2f", peak.spend_usd))")
            .font(.footnote).foregroundStyle(Theme.Palette.text2)
        }
      }
      if points.isEmpty {
        Rectangle().fill(Theme.Palette.hairline).frame(height: 1).padding(.vertical, 10)
        Text("Spending shows here after your first command.").font(.footnote).foregroundStyle(Theme.Palette.text3)
      } else {
        GeometryReader { box in
          let spots = points.map { CGPoint(x: $0.x * box.size.width, y: 3 + $0.y * (box.size.height - 6)) }
          Path { path in
            path.addLines(spots)
          }
          .stroke(Theme.Palette.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
          if let last = spots.last {
            Circle().fill(Theme.Palette.text).frame(width: 7, height: 7).position(last)
          }
        }
        .frame(height: 46)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Daily spend, last \(stats.days.count) days")
    .accessibilityValue(
      stats.peak.map { "Highest \(String(format: "$%.2f", $0.spend_usd)) on \(DayStats.shortDate($0.date))" } ?? "Nothing yet")
  }
}
