import SwiftUI

/// The Visual Coach's cube, as the PC numbers its squares: 54 of them, nine per face in the
/// order top, right, front, bottom, left, back (kociemba's), each face row by row. Pure, so
/// the unit tests can check it.
enum CubeFix {
  /// The faces in the order the coach scans them, with the name the wearer knows.
  static let faces: [(letter: String, name: String)] = [
    ("F", "Front"), ("R", "Right"), ("B", "Back"), ("L", "Left"), ("U", "Top"), ("D", "Bottom"),
  ]
  private static let pcOrder = ["U", "R", "F", "D", "L", "B"]
  /// The order a tap steps through.
  static let colours = ["white", "yellow", "red", "orange", "blue", "green"]

  /// The PC's number for a square of a face (`square` 0-8, row by row).
  static func index(face: String, square: Int) -> Int {
    (pcOrder.firstIndex(of: face) ?? 0) * 9 + square
  }

  /// The colour a tap turns `colour` into.
  static func next(after colour: String?) -> String {
    guard let colour, let at = colours.firstIndex(of: colour) else { return colours[0] }
    return colours[(at + 1) % colours.count]
  }

  /// The centre squares are known from how the cube is held, so they can't be changed.
  static func canFix(square: Int) -> Bool { square != 4 }

  /// What to show when a fix didn't take: the PC's own reason when it gave one ("No cube is
  /// being scanned."), otherwise that the PC couldn't be reached.
  static func problem(_ error: Error) -> String {
    if case BackendError.rejected(_, let body) = error,
      let data = body.data(using: .utf8),
      let reply = try? JSONDecoder().decode([String: String].self, from: data),  // not JSON: the general line
      let detail = reply["detail"], !detail.isEmpty
    {
      return detail
    }
    return "Couldn't reach the PC, so that square wasn't changed."
  }

  static func color(_ name: String?) -> Color {
    switch name {
    case "white": return Color(red: 0.94, green: 0.94, blue: 0.92)
    case "yellow": return Color(red: 0.98, green: 0.84, blue: 0.16)
    case "red": return Color(red: 0.84, green: 0.16, blue: 0.18)
    case "orange": return Color(red: 0.98, green: 0.53, blue: 0.12)
    case "blue": return Color(red: 0.12, green: 0.36, blue: 0.86)
    case "green": return Color(red: 0.16, green: 0.67, blue: 0.31)
    default: return Color(white: 0.25)
    }
  }
}

/// "Fix colours": opened by a tap on the cube's diagram on Glance. One face at a time, big
/// squares; each tap steps a square to the next colour and tells the PC, which checks the cube
/// again (and solves it once every face is in). Squares the PC wasn't sure of are outlined.
struct CubeFixView: View {
  @EnvironmentObject private var model: AppModel
  @Environment(\.dismiss) private var dismiss
  @State private var stickers: [String?]
  @State private var unsure: Set<Int>
  @State private var face = "F"
  @State private var status = "Tap a square to change its colour."
  /// Taps are sent one after another, in the order they were made.
  @State private var sending: Task<Void, Never>?

  init(card: GlanceCard) {
    _stickers = State(initialValue: card.stickers ?? Array(repeating: nil, count: 54))
    _unsure = State(initialValue: Set(card.unsure ?? []))
  }

  var body: some View {
    NavigationStack {
      VStack(spacing: 24) {
        Picker("Face", selection: $face) {
          ForEach(CubeFix.faces, id: \.letter) { Text($0.name).tag($0.letter) }
        }
        .pickerStyle(.segmented)
        grid
        Text(status).font(.title3).foregroundStyle(Theme.Palette.text2)
          .frame(maxWidth: .infinity, alignment: .leading)
          .accessibilityIdentifier("cubeFix.status")
        Spacer(minLength: 0)
      }
      .padding(24)
      .navigationTitle("Fix colours")
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }

  private var grid: some View {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
      ForEach(0..<9, id: \.self) { square in
        let index = CubeFix.index(face: face, square: square)
        let colour = stickers[index]
        RoundedRectangle(cornerRadius: 14, style: .continuous)
          .fill(CubeFix.color(colour))
          .aspectRatio(1, contentMode: .fit)
          .overlay {
            if unsure.contains(index) {
              RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(.white, style: StrokeStyle(lineWidth: 4, dash: [8, 6]))
            }
          }
          .overlay {
            if !CubeFix.canFix(square: square) {
              Image(systemName: "lock.fill").foregroundStyle(.black.opacity(0.35))
            }
          }
          .onTapGesture { tap(index, square: square) }
          .accessibilityLabel("\(colour ?? "not scanned"), square \(square + 1)")
          .accessibilityIdentifier("cubeFix.square.\(square)")
      }
    }
  }

  private func tap(_ index: Int, square: Int) {
    guard CubeFix.canFix(square: square), stickers[index] != nil else { return }
    let before = stickers[index]
    let colour = CubeFix.next(after: before)
    stickers[index] = colour
    unsure.remove(index)
    let previous = sending
    sending = Task {
      await previous?.value
      do {
        guard let backend = model.backend else { throw BackendError.unreachable("No PC is set up") }
        let reply = try await backend.fixSticker(index: index, colour: colour)
        status = reply.speech
        if let card = reply.cards.first(where: { $0.stickers != nil }) {
          stickers = card.stickers ?? stickers
          unsure = Set(card.unsure ?? [])
        }
        model.updateDeck(speech: reply.speech, cards: reply.cards)
      } catch {
        // The square goes back, so what's shown is what the PC has (unless it was tapped
        // again since: that tap's own answer decides).
        if stickers[index] == colour { stickers[index] = before }
        status = CubeFix.problem(error)
        Log.warn("coach", "sticker_fix_failed", error.localizedDescription)
      }
    }
  }
}
