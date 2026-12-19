import SwiftUI

/// What kind of thing a saved item, a reminder or a reply is, for its icon and its colour.
enum ItemKind: String, CaseIterable {
  case note, reminder, promise, spot, receipt, inventory, brief, other

  /// From a command's mode ("find" is a spot, the nightly review's "brain" a reminder).
  init(mode: String) {
    switch mode {
    case "note": self = .note
    case "brain", "remind", "trigger": self = .reminder
    case "promise": self = .promise
    case "find": self = .spot
    case "receipt", "spend": self = .receipt
    case "inventory": self = .inventory
    default: self = .other
    }
  }

  var color: Color {
    switch self {
    case .note: return Theme.Kind.note
    case .reminder: return Theme.Kind.reminder
    case .promise: return Theme.Kind.promise
    case .spot: return Theme.Kind.spot
    case .receipt: return Theme.Kind.receipt
    case .inventory: return Theme.Kind.inventory
    case .brief: return Theme.Kind.brief
    case .other: return Theme.Kind.other
    }
  }

  var symbol: String {
    switch self {
    case .note: return "note.text"
    case .reminder: return "bell"
    case .promise: return "hand.raised"
    case .spot: return "mappin.and.ellipse"
    case .receipt: return "receipt"
    case .inventory: return "shippingbox"
    case .brief: return "sun.horizon"
    case .other: return "questionmark.bubble"
    }
  }
}

/// A kind's icon on a tile of its own colour. `quiet` greys it, for activity that saved nothing.
struct KindTile: View {
  let kind: ItemKind
  var symbol: String?
  var quiet = false

  var body: some View {
    let color = quiet ? Theme.Palette.text3 : kind.color
    Image(systemName: symbol ?? kind.symbol)
      .font(.system(size: 14, weight: .medium))
      .foregroundStyle(color)
      .frame(width: 32, height: 32)
      .background(quiet ? Theme.Palette.raised : color.opacity(Theme.tagFill), in: RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous))
      .accessibilityHidden(true)
  }
}
