import SwiftUI

/// Status: the glasses check. One button runs the Dec 25 hardware test in order.
struct GlassesCheckCard: View {
  @ObservedObject var check: GlassesCheck
  /// Mock glasses: the step that waits for an input shows buttons that make it.
  var mock = false
  var onMock: (String) -> Void = { _ in }

  var body: some View {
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
        if check.running || !check.summary.isEmpty {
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
          Text(check.summary).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.Palette.text)
            .accessibilityIdentifier("glasses_check_summary")
          ForEach(check.facts, id: \.0) { fact in
            StatRow(label: Self.factName(fact.0), value: fact.1)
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

  nonisolated static func factName(_ key: String) -> String {
    switch key {
    case "device": return "Glasses"
    case "compatibility": return "Compatibility"
    case "sdk": return "DAT SDK in this build"
    case "min_app": return "Meta AI app needed"
    case "min_firmware": return "Glasses firmware needed"
    case "photo_path": return "Last photo by"
    case "firmware": return "Glasses firmware"
    case "glasses_app": return "DAT app on the glasses"
    case "battery": return "Glasses battery"
    case "thermal": return "Glasses temperature"
    default: return key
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
        StatRow(label: "Recogniser", value: model.listeningEngine)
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

/// Status: the last ten commands, split into the phone's part and the PC's part.
struct LatencyCard: View {
  let records: [LatencyRecord]

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 6) {
        Text("Speed, last \(records.count) commands").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        if records.isEmpty {
          Text("Give a command and its timings show here.").font(.footnote).foregroundStyle(Theme.Palette.text3)
        } else {
          Grid(alignment: .trailing, horizontalSpacing: 10, verticalSpacing: 6) {
            GridRow {
              Text("How").gridColumnAlignment(.leading)
              Text("Photo")
              Text("Upload")
              Text("PC")
              Text("Sound")
              Text("Total")
            }
            .font(.caption).foregroundStyle(Theme.Palette.text3)
            ForEach(records) { record in
              GridRow {
                Text(record.kind).gridColumnAlignment(.leading).lineLimit(1)
                Text(LatencyRecord.seconds(record.capture))
                Text(LatencyRecord.seconds(record.upload))
                Text(LatencyRecord.seconds(record.server))
                Text(LatencyRecord.seconds(record.firstAudio))
                Text(LatencyRecord.seconds(record.total)).fontWeight(.semibold)
              }
              .font(.caption.monospacedDigit())
              .foregroundStyle(Theme.Palette.text)
              if let line = record.pcLine {
                GridRow {
                  Text(line).font(.caption2.monospacedDigit()).foregroundStyle(Theme.Palette.text3)
                    .gridCellColumns(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
          }
          .accessibilityIdentifier("latency_table")
          Text("Photo, upload and sound are the phone's share; PC is the backend's own time: picking the mode, the model's first sentence, and the voice.")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
      }
    }
  }
}

/// Status: what DAT says about the glasses, and the versions they need for this build.
struct GlassesFactsCard: View {
  @ObservedObject var glasses: GlassesCamera

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 0) {
        Text("Glasses").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        let info = glasses.deviceInfo
        if !info.name.isEmpty || !info.model.isEmpty {
          StatRow(label: "Model", value: [info.name, info.model].filter { !$0.isEmpty }.joined(separator: ", "))
        }
        StatRow(label: "Compatibility", value: info.compatibility)
        if let battery = info.battery {
          StatRow(label: "Battery", value: "\(battery)%\(info.charging ? ", charging" : "")")
        }
        StatRow(label: "Temperature", value: info.thermal)
        StatRow(label: "Last glasses photo", value: glasses.lastPhotoPath)
          .accessibilityLabel("Last glasses photo: \(glasses.lastPhotoPath)")
          .accessibilityIdentifier("last_photo_path")
        if let reason = glasses.streamStopReason {
          StatRow(label: "Camera stopped", value: reason)
        }
        StatRow(label: "Needs Meta AI app", value: "\(DATVersions.metaAIApp) or newer")
        StatRow(label: "Needs glasses firmware", value: "\(DATVersions.rayBanFirmware) or newer")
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
