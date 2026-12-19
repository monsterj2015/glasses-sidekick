import PhotosUI
import SwiftUI

// Settings > Developer's pages, and Status's spending line.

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
      .listRowBackground(Theme.Palette.surface)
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
      .listRowBackground(Theme.Palette.surface)
    }
    .themedList()
    .navigationTitle("Mock glasses")
    .themedNavigationBar()
    .onChange(of: picked) { _, item in
      guard let item else { return }
      Task {
        // A picture that can't be loaded leaves the mock's photo as it was; the picker shows it.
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
    .themedNavigationBar()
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
