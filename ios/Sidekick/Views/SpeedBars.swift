import SwiftUI

/// The parts of a command's time, for the speed bars: photo, upload, PC and sound, in order.
/// Pure, so it is unit tested.
enum SpeedBars {
  enum Kind: String, CaseIterable {
    case photo = "Photo", upload = "Upload", pc = "PC", sound = "Sound"

    var color: Color {
      switch self {
      case .photo: return Theme.Chart.photo
      case .upload: return Theme.Chart.upload
      case .pc: return Theme.Chart.pc
      case .sound: return Theme.Chart.sound
      }
    }
  }

  struct Part: Equatable {
    let kind: Kind
    let ms: Int
  }

  /// The parts a record has, longer than nothing, in order.
  static func parts(_ record: LatencyRecord) -> [Part] {
    let all: [(Kind, Int?)] = [
      (.photo, record.capture), (.upload, record.upload), (.pc, record.server), (.sound, record.firstAudio),
    ]
    return all.compactMap { kind, ms in ms.flatMap { $0 > 0 ? Part(kind: kind, ms: $0) : nil } }
  }

  /// How long a record took: its total, or its parts added up when it has no total.
  static func length(_ record: LatencyRecord) -> Int {
    max(record.total ?? 0, parts(record).reduce(0) { $0 + $1.ms })
  }

  /// The longest command, which fills a bar's width; every bar is drawn to the same scale.
  static func scale(_ records: [LatencyRecord]) -> Int {
    max(1, records.map(length).max() ?? 1)
  }

  /// "Photo 0.4 s, upload 0.3 s, PC 1.2 s, sound 0.2 s. Total 2.1 s", for VoiceOver.
  static func spoken(_ record: LatencyRecord) -> String {
    let pieces = parts(record).map { "\($0.kind.rawValue) \(LatencyRecord.seconds($0.ms))" }
    let total = "Total \(LatencyRecord.seconds(record.total ?? length(record)))"
    return pieces.isEmpty ? total : pieces.joined(separator: ", ") + ". " + total
  }
}

/// Status: the last commands, each as one small stacked bar with its total at the end. A tap
/// on a command shows each part's time and the PC's own split.
struct LatencyCard: View {
  let records: [LatencyRecord]
  @State private var open: String?

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: Theme.Space.s) {
        Text("Speed, last \(records.count) commands").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        if records.isEmpty {
          Text("Give a command and its timings show here.").font(.footnote).foregroundStyle(Theme.Palette.text3)
        } else {
          legend
          let scale = SpeedBars.scale(records)
          VStack(spacing: Theme.Space.s) {
            ForEach(records) { record in
              row(record, scale: scale)
            }
          }
          .accessibilityElement(children: .contain)
          .accessibilityIdentifier("latency_table")
        }
      }
    }
  }

  private var legend: some View {
    // Wraps to a second line at large text sizes rather than squeezing.
    ViewThatFits(in: .horizontal) {
      HStack(spacing: Theme.Space.m) { legendItems }
      VStack(alignment: .leading, spacing: Theme.Space.xs) { legendItems }
    }
    .font(.caption)
    .foregroundStyle(Theme.Palette.text2)
    .accessibilityHidden(true)
  }

  @ViewBuilder private var legendItems: some View {
    ForEach(SpeedBars.Kind.allCases, id: \.self) { kind in
      HStack(spacing: Theme.Space.xs) {
        RoundedRectangle(cornerRadius: 2).fill(kind.color).frame(width: 10, height: 10)
        Text(kind.rawValue)
      }
    }
  }

  private func row(_ record: LatencyRecord, scale: Int) -> some View {
    let isOpen = open == record.id
    return Button {
      withAnimation(Theme.Motion.unlessReduced(Theme.Motion.fast)) { open = isOpen ? nil : record.id }
    } label: {
      VStack(alignment: .leading, spacing: Theme.Space.xs) {
        HStack(alignment: .firstTextBaseline) {
          Text(record.kind).font(.footnote).foregroundStyle(Theme.Palette.text2).lineLimit(1)
          Spacer(minLength: Theme.Space.s)
          Text(LatencyRecord.seconds(record.total ?? SpeedBars.length(record)))
            .font(.footnote.weight(.semibold).monospacedDigit())
            .foregroundStyle(Theme.Palette.text)
        }
        StackedBar(parts: SpeedBars.parts(record), scale: scale)
        if isOpen {
          VStack(alignment: .leading, spacing: 2) {
            Text(SpeedBars.parts(record).map { "\($0.kind.rawValue) \(LatencyRecord.seconds($0.ms))" }
              .joined(separator: " \u{00B7} "))
            if let line = record.pcLine { Text(line) }
          }
          .font(.caption.monospacedDigit())
          .foregroundStyle(Theme.Palette.text3)
          .fixedSize(horizontal: false, vertical: true)
        }
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(record.kind)
    .accessibilityValue(SpeedBars.spoken(record) + (isOpen ? (record.pcLine.map { ". " + $0 } ?? "") : ""))
    .accessibilityHint(record.pcLine == nil ? "" : "Shows the PC's split")
  }
}

/// One command's parts side by side, each as wide as its share of the longest command.
private struct StackedBar: View {
  let parts: [SpeedBars.Part]
  let scale: Int

  var body: some View {
    Canvas { context, size in
      let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2)
      context.fill(track, with: .color(Theme.Chart.track))
      context.clip(to: track)
      var x: CGFloat = 0
      for part in parts {
        let width = size.width * CGFloat(part.ms) / CGFloat(scale)
        // A hairline gap between parts, so two neighbours never read as one.
        context.fill(Path(CGRect(x: x, y: 0, width: max(0, width - 1), height: size.height)), with: .color(part.kind.color))
        x += width
      }
    }
    .frame(height: 8)
  }
}
