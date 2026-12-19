import SwiftUI

/// Status: the glasses check. One button runs the Dec 25 hardware test in order.
struct GlassesCheckCard: View {
  @ObservedObject var check: GlassesCheck
  /// Mock glasses: the step that waits for an input shows buttons that make it.
  var mock = false
  var onMock: (String) -> Void = { _ in }
  /// A check where every step passed folds to its one-line summary; this opens it.
  @State private var showSteps = false

  /// Finished, and every step passed: nothing to read but the summary.
  nonisolated static func allPassed(_ steps: [CheckStep], finished: Bool) -> Bool {
    finished && !steps.isEmpty && steps.allSatisfy { $0.result == .pass }
  }

  var body: some View {
    let folded = Self.allPassed(check.steps, finished: !check.running && !check.summary.isEmpty) && !showSteps
    GlassCard {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Text("Glasses check").font(.headline).foregroundStyle(Theme.Palette.text)
          Spacer()
          if check.running {
            Button("Stop") { check.stop() }
              .buttonStyle(.borderless)
              .frame(minHeight: 44)
              .accessibilityIdentifier("glasses_check_stop")
          }
        }
        if !check.running, check.summary.isEmpty {
          Text("Runs every hardware step in order and says each one. The results go to your PC: sidekick logs --check.")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
        Button {
          check.start()
        } label: {
          Text(check.running ? "Running\u{2026}" : "Run the glasses check")
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(check.running ? Theme.Palette.text3 : Theme.Palette.accentInk)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
              check.running ? Theme.Palette.raised : Theme.Palette.accent,
              in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(check.running)
        .accessibilityIdentifier("glasses_check_run")
        if let offer = check.offer {
          // A step needs a switch that is off: turn it on for this run, or skip the step.
          VStack(alignment: .leading, spacing: 8) {
            Text(offer.question).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.Palette.text)
              .accessibilityIdentifier("check_offer_question")
            Text("It goes back off when the check ends. Skipped by itself after \(Int(check.offerSeconds)) seconds.")
              .font(.footnote).foregroundStyle(Theme.Palette.text3)
            HStack(spacing: 12) {
              Button("Turn on") { check.answerOffer(true) }
                .buttonStyle(.borderedProminent)
                .frame(minHeight: 44)
                .accessibilityIdentifier("check_offer_on")
              Button("Skip") { check.answerOffer(false) }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)
                .accessibilityIdentifier("check_offer_skip")
            }
          }
          .padding(10)
          .background(Theme.Palette.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
        }
        if check.running || (!check.summary.isEmpty && !folded) {
          ForEach(check.steps) { step in
            row(step)
            if mock, check.offer == nil, step.result == .running {
              let inputs = CheckStep.mockInputs(for: step.id)
              if !inputs.isEmpty {
                HStack(spacing: 10) {
                  Text("Mock:").font(.footnote).foregroundStyle(Theme.Palette.text3)
                  ForEach(inputs, id: \.input) { item in
                    Button(item.label) { onMock(item.input) }
                      .buttonStyle(.bordered)
                      .frame(minHeight: 44)
                      .accessibilityIdentifier("check_mock_\(item.input)")
                  }
                }
              }
            }
          }
        }
        if !check.summary.isEmpty {
          // The glasses' facts are on the Glasses card below, said once (Round B.3 Part C);
          // the check still sends them to the PC's log.
          Text(check.summary).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.Palette.text)
            .accessibilityIdentifier("glasses_check_summary")
          if Self.allPassed(check.steps, finished: !check.running) {
            Button(showSteps ? "Hide the steps" : "Show the steps") {
              withAnimation(Theme.Motion.unlessReduced(Theme.Motion.base)) { showSteps.toggle() }
            }
              .buttonStyle(.borderless)
              .frame(minHeight: 44)
              .accessibilityIdentifier("glasses_check_steps")
          }
        }
      }
    }
  }

  private func row(_ step: CheckStep) -> some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      Image(systemName: Self.symbol(step.result)).foregroundStyle(Self.color(step.result))
      VStack(alignment: .leading, spacing: 2) {
        Text(step.title).foregroundStyle(Theme.Palette.text)
        if !step.detail.isEmpty {
          Text(step.detail).font(.footnote).foregroundStyle(Theme.Palette.text2)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      Spacer()
      Text(step.result.word).font(.footnote).foregroundStyle(Theme.Palette.text3)
    }
    .frame(minHeight: 36)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("check_\(step.id)")
  }

  nonisolated static func symbol(_ result: CheckResult) -> String {
    switch result {
    case .waiting: return "circle"
    case .running: return "circle.dotted"
    case .pass: return "checkmark.circle.fill"
    case .fail: return "xmark.circle.fill"
    case .skipped: return "minus.circle"
    }
  }

  static func color(_ result: CheckResult) -> Color {
    switch result {
    case .pass: return Theme.Palette.ok
    case .fail: return Theme.Palette.bad
    default: return Theme.Palette.text3
    }
  }
}

/// Status: crashes, hangs and errors in the last 24 hours, counted on the phone. The
/// reports themselves are in the PC's log, as `health` lines.
struct AppHealthRow: View {
  @ObservedObject var health: AppHealth

  var body: some View {
    // The 24 hours slide, so the counts are worked out again every minute while this shows.
    TimelineView(.everyMinute) { context in
      let counts = health.counts(now: context.date)
      VStack(alignment: .leading, spacing: 0) {
        StatRow(label: "App health", value: counts.line, id: "app_health_row")
        if let latest = counts.latest {
          Text("Last crash or hang: \(latest.formatted(date: .abbreviated, time: .shortened)). Its report is in your PC's log.")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityIdentifier("app_health_latest")
        }
      }
    }
  }
}

/// Status: listening, what it holds, and how fast the wake word is answered.
struct ListeningCard: View {
  @EnvironmentObject private var model: AppModel

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 0) {
        Text("Listening").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        StatRow(label: "State", value: model.listeningText, id: "listening_state")
        StatRow(label: "Microphone", value: model.listeningLive ? AudioRoute.text : "off")
        StatRow(
          label: "Last two minutes",
          value: model.heardWords == 0
            ? "Nothing held"
            : "\(model.heardWords) words, \(ListeningRules.duration(model.heardSeconds)), in memory only",
          id: "listening_buffer")
        StatRow(label: "Recogniser", value: DisplayNames.recogniser(model.listeningEngine))
        StatRow(label: "Speech model", value: model.listeningModel)
        StatRow(label: "Wake word answer", value: Self.wakeLine(model.latency), id: "wake_answer")
        Text("Audio is never kept. Only the words stay, for two minutes, until \u{201C}Sidekick, save that\u{201D}.")
          .font(.footnote).foregroundStyle(Theme.Palette.text3).padding(.vertical, 6)
      }
    }
  }

  /// "Last 1.3 s, typical 1.4 s (target 1.6 s)".
  nonisolated static func wakeLine(_ list: [LatencyRecord]) -> String {
    guard let last = list.first(where: { $0.kind == "wake word" })?.total else { return "Not measured yet" }
    let median = LatencyLog.wakeMedian(list) ?? last
    return "Last \(LatencyRecord.seconds(last)), typical \(LatencyRecord.seconds(median)) (target 1.6 s)"
  }
}

/// Status: what DAT says about the glasses, and the versions they need for this build.
struct GlassesFactsCard: View {
  @ObservedObject var glasses: GlassesCamera

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 0) {
        // Every fact about the glasses is here once; the glasses check doesn't repeat them.
        Text("Glasses").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        let info = glasses.deviceInfo
        if !info.name.isEmpty || !info.model.isEmpty {
          StatRow(label: "Model", value: DisplayNames.glasses(name: info.name, model: info.model))
        }
        StatRow(label: "Compatibility", value: info.compatibility)
        if let battery = info.battery {
          StatRow(label: "Battery", value: "\(battery)%\(info.charging ? ", charging" : "")")
        }
        StatRow(label: "Temperature", value: info.thermal)
        StatRow(label: "Last photo", value: DisplayNames.photoPath(glasses.lastPhotoPath))
          .accessibilityLabel("Last photo: \(DisplayNames.photoPath(glasses.lastPhotoPath))")
          .accessibilityIdentifier("last_photo_path")
        if let reason = glasses.streamStopReason {
          StatRow(label: "Camera stopped", value: reason)
        }
        StatRow(label: "Meta AI app needed", value: "\(DATVersions.metaAIApp) or newer")
        StatRow(label: "Firmware needed", value: "\(DATVersions.rayBanFirmware) or newer")
        StatRow(label: "DAT SDK in this build", value: DATVersions.sdk)
        if info.firmwareUpdateRequired {
          Button("Update the glasses") { Task { _ = await glasses.openFirmwareUpdate() } }
            .frame(minHeight: 44)
        }
        if info.glassesAppUpdateRequired {
          Button("Update the app on the glasses") { Task { _ = await glasses.openGlassesAppUpdate() } }
            .frame(minHeight: 44)
        }
      }
    }
  }
}
