import SwiftUI

/// One one-tap command on the main screen.
struct QuickChip: Codable, Equatable, Identifiable {
  var id = UUID()
  var title: String
  /// The words sent, exactly as if they had been spoken.
  var say: String
  /// Whether a photo goes with it.
  var photo: Bool

  static let defaults: [QuickChip] = [
    QuickChip(title: "What is this", say: "What is this?", photo: true),
    QuickChip(title: "Log receipt", say: "log this receipt", photo: true),
    QuickChip(title: "Save that", say: "save that", photo: false),
    QuickChip(title: "Translate", say: "translate this", photo: true),
    QuickChip(title: "Price check", say: "price check", photo: true),
  ]

  static let key = "quickChips"

  /// Each chip's icon, so every chip in the row looks alike (Round B.3 Part C): the built-in
  /// ones by their words, a chip of your own by whether it takes a photo.
  var symbol: String {
    switch say.lowercased().trimmingCharacters(in: .punctuationCharacters.union(.whitespaces)) {
    case "what is this": return "questionmark.circle"
    case "log this receipt": return "receipt"
    case "save that": return "square.and.arrow.down"
    case "translate this": return "character.bubble"
    case "price check": return "tag"
    default: return photo ? "camera" : "text.bubble"
    }
  }

  static func load(from store: UserDefaults = .standard) -> [QuickChip] {
    guard let data = store.data(forKey: key),
      let saved = try? JSONDecoder().decode([QuickChip].self, from: data)
    else { return defaults }
    return saved
  }

  static func save(_ chips: [QuickChip], to store: UserDefaults = .standard) {
    store.set(try? JSONEncoder().encode(chips), forKey: key)
  }

  /// A chip with no title or no words does nothing, so it is not kept.
  static func cleaned(_ chips: [QuickChip]) -> [QuickChip] {
    chips.compactMap { chip in
      var tidy = chip
      tidy.title = chip.title.trimmingCharacters(in: .whitespacesAndNewlines)
      tidy.say = chip.say.trimmingCharacters(in: .whitespacesAndNewlines)
      return tidy.title.isEmpty || tidy.say.isEmpty ? nil : tidy
    }
  }
}

/// The row of chips on the main screen. It scrolls sideways when there are many.
struct ChipsRow: View {
  @EnvironmentObject private var model: AppModel

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: Theme.Space.s) {
        if model.flags.cameraOn {
          // Starts and stops "camera on". Shown only while that switch is on in Controls.
          // A running camera is worth noticing, not an error: amber, not red.
          Button {
            model.toggleCamera()
          } label: {
            Chip(
              title: model.cameraOn ? "Camera off" : "Camera on", symbol: model.cameraOn ? "video.slash" : "video",
              tint: model.cameraOn ? Theme.Palette.warn : Theme.Palette.accent)
          }
          .buttonStyle(.plain)
          .accessibilityIdentifier("chip_camera")
        }
        ForEach(model.extras.chips ? model.chips : []) { chip in
          Button {
            Task { await model.send(chip.say, photo: chip.photo) }
          } label: {
            Chip(title: chip.title, symbol: chip.symbol, tint: Theme.Palette.accent)
          }
          .buttonStyle(.plain)
          .disabled(model.busy)
          .accessibilityIdentifier("chip_\(chip.title)")
        }
      }
      .padding(.vertical, 2)
      // Room at both ends, so the first and last chip rest clear of the fade.
      .padding(.horizontal, 16)
    }
    .fadedEdges()
    .accessibilityIdentifier("chips_row")
  }
}

/// Settings: rename, reorder, add and remove chips.
struct ChipsEditor: View {
  @EnvironmentObject private var model: AppModel

  var body: some View {
    Form {
      Section {
        ForEach($model.chips) { $chip in
          VStack(alignment: .leading) {
            TextField("Name on the chip", text: $chip.title)
              .font(.headline)
            TextField("What it says", text: $chip.say)
              .textInputAutocapitalization(.never)
            Toggle("Take a photo", isOn: $chip.photo)
          }
        }
        .onDelete { model.chips.remove(atOffsets: $0) }
        .onMove { model.chips.move(fromOffsets: $0, toOffset: $1) }
        Button("Add a chip") {
          model.chips.append(QuickChip(title: "New", say: "what is this?", photo: true))
        }
        .accessibilityIdentifier("chip_add")
      } footer: {
        Text("A chip sends its words as if you had said them. Swipe a chip left to delete it; use Edit to reorder. A chip with no name or no words is dropped.")
      }
      .listRowBackground(Theme.Palette.surface)
      Section {
        Button("Reset to the five standard chips") { model.chips = QuickChip.defaults }
          .accessibilityIdentifier("chip_reset")
      }
      .listRowBackground(Theme.Palette.surface)
    }
    .themedList()
    .navigationTitle("Quick modes")
    .themedNavigationBar()
    .toolbar { EditButton() }
    .onDisappear { model.chips = QuickChip.cleaned(model.chips) }
  }
}
