import SwiftUI

// The main screen's parts: the talk button, the mode tag and a reply's card.

/// Hold to talk, let go to send. It sits in the pinned bar, outside the scrolling content, so
/// holding it never scrolls. While paused it becomes the way to resume.
struct TalkButton: View {
  @EnvironmentObject private var model: AppModel
  let state: SidekickState
  @State private var held = false

  private var title: String {
    switch state {
    case .listening: return "Let go to send"
    case .thinking: return "Working"
    case .paused: return "Resume listening"
    default: return "Hold to talk"
    }
  }

  private var fill: Color {
    switch state {
    case .listening: return Theme.Palette.surface
    case .thinking: return Theme.Palette.raised
    case .paused: return Theme.Palette.warn
    default: return Theme.Palette.accent
    }
  }

  private var ink: Color {
    switch state {
    case .listening: return Theme.Palette.accent
    case .thinking: return Theme.Palette.text3
    default: return Theme.Palette.accentInk
    }
  }

  var body: some View {
    Label(title, systemImage: state == .paused ? "play.fill" : "mic.fill")
      .font(.system(.body, weight: .bold))
      .foregroundStyle(ink)
      .frame(maxWidth: .infinity, minHeight: 64)
      .background(fill, in: RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous)
          .strokeBorder(state == .listening ? Theme.Palette.accent : .clear, lineWidth: 2)
      }
      .shadow(color: Theme.Palette.accent.opacity(state == .listening ? 0.35 : 0), radius: 28)
      .contentShape(Rectangle())
      .gesture(
        DragGesture(minimumDistance: 0)
          .onChanged { _ in
            guard !held else { return }
            held = true
            if state != .paused { model.talkPressed() }
          }
          .onEnded { _ in
            held = false
            if state == .paused { model.setPaused(false) } else { model.talkReleased() }
          }
      )
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(title)
      .accessibilityAddTraits(.isButton)
      .accessibilityHint("Hold to talk, let go to send. Or double tap to start, double tap again to send.")
      .accessibilityAction {
        if state == .paused {
          model.setPaused(false)
        } else if state == .listening {
          model.talkReleased()
        } else {
          model.talkPressed()
        }
      }
      .accessibilityIdentifier("talk_button")
  }
}

/// A small tag: what kind of command it was.
struct ModeTag: View {
  let mode: String

  nonisolated static func symbol(for mode: String) -> String {
    switch mode {
    case "receipt": return "receipt"
    case "find": return "mappin.and.ellipse"
    case "inventory": return "shippingbox"
    case "compare": return "tag"
    case "plant": return "leaf"
    case "pet": return "pawprint"
    case "games": return "gamecontroller"
    case "brain": return "brain"
    case "glance": return "rectangle.inset.filled"
    case "note": return "note.text"
    case "forget": return "trash"
    case "translate": return "character.bubble"
    case "live": return "dot.radiowaves.left.and.right"
    case "spend": return "dollarsign.circle"
    case "deep": return "sparkles"
    default: return "questionmark.bubble"
    }
  }

  /// The tag's word: the mode's name, except "deep", which says what happened.
  nonisolated static func title(for mode: String) -> String {
    if mode == "deep" { return "Thought hard" }
    return mode.prefix(1).uppercased() + mode.dropFirst()
  }

  var body: some View {
    let kind = ItemKind(mode: mode)
    Label {
      Text(Self.title(for: mode)).foregroundStyle(Theme.Palette.text2)
    } icon: {
      // The same colour as the kind's tile on the Brain tab.
      Image(systemName: Self.symbol(for: mode)).foregroundStyle(kind == .other ? Theme.Palette.text2 : kind.color)
    }
    .font(.caption.weight(.semibold))
    .padding(.horizontal, 7)
    .padding(.vertical, 3)
    .background(Theme.Palette.raised, in: RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous))
  }
}

/// One command and its reply. The newest is shown in full; earlier ones in a compact form.
/// The spoken reply and the words you said stay separate pieces of text, each readable on
/// its own.
struct ReplyCard: View {
  @EnvironmentObject private var model: AppModel
  @Environment(\.dynamicTypeSize) private var textSize
  let item: HistoryItem
  let compact: Bool

  /// At the accessibility text sizes the pieces of a row go one above the other: side by side,
  /// "You said" and the words became two narrow columns that read as one garbled sentence, and
  /// the footer cut the cost to "<" (Dec 19 phone test, largest text with Bold Text).
  private var stacked: Bool { textSize.isAccessibilitySize }

  var body: some View {
    GlassCard(tint: item.state == .failed ? Theme.Palette.bad : nil, padding: compact ? 12 : 14) {
      VStack(alignment: .leading, spacing: compact ? 6 : 10) {
        HStack(spacing: 6) {
          if let mode = item.mode, !mode.isEmpty { ModeTag(mode: mode) }
          if item.saved == true {
            Label("Saved", systemImage: "checkmark")
              .font(.caption.weight(.semibold))
              .foregroundStyle(Theme.Palette.ok)
          }
          switch item.state {
          case .working: Spinner().controlSize(.small)
          case .queued:
            Label("Waiting", systemImage: "clock").font(.caption.weight(.semibold)).foregroundStyle(Theme.Palette.warn)
          case .failed:
            Label("Failed", systemImage: "exclamationmark.triangle")
              .font(.caption.weight(.semibold)).foregroundStyle(Theme.Palette.bad)
          case .unsent:
            Label("Not sent", systemImage: "arrow.up.circle")
              .font(.caption.weight(.semibold)).foregroundStyle(Theme.Palette.warn)
          case .done: EmptyView()
          }
          Spacer()
          Text(Clock.short(item.date)).font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
        HStack(alignment: .top, spacing: 12) {
          if !compact, let photo = item.photo {
            PhotoPreview(data: photo, width: 60, height: 76)
              .accessibilityLabel("Photo for this command")
              .accessibilityIdentifier("reply_photo")
          } else if !compact, let saved = item.photoID {
            // "Where are my keys?": the photo of where they were seen.
            CaptureThumb(id: saved, side: 76)
              .accessibilityIdentifier("reply_found_photo")
          }
          VStack(alignment: .leading, spacing: 4) {
            if !item.speech.isEmpty {
              Text(item.speech)
                .font(compact ? .subheadline : .headline)
                .foregroundStyle(Theme.Palette.text)
                .lineLimit(compact ? 2 : nil)
                .accessibilityIdentifier("reply_speech")
            } else if item.state == .working {
              Text("Working on it\u{2026}").font(.subheadline).foregroundStyle(Theme.Palette.text3)
            }
            if !compact, item.state == .working, !model.arriving.title.isEmpty {
              Label(model.arriving.title, systemImage: "sparkle")
                .font(.subheadline)
                .foregroundStyle(Theme.Palette.text2)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
                .animation(Theme.Motion.unlessReduced(Theme.Motion.base), value: model.arriving.title)
                .accessibilityIdentifier("thinking_title")
            }
            if !compact, let body = ReplyText.body(speech: item.speech, display: item.display) {
              // Web addresses in the reply can be tapped. Nothing opens without a tap.
              Text(Linkified.text(body)).font(.subheadline).foregroundStyle(Theme.Palette.text2)
                .tint(Theme.Palette.accent)
                .accessibilityIdentifier("reply_display")
            }
            let saidRow =
              stacked
              ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
              : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 4))
            saidRow {
              Text("You said").foregroundStyle(Theme.Palette.text3)
                .accessibilityIdentifier("reply_you_said")
              Text(item.transcript.isEmpty ? "(photo only)" : item.transcript).foregroundStyle(Theme.Palette.text2)
                .accessibilityIdentifier("reply_said")
            }
            .font(.footnote)
          }
        }
        if item.state == .done {
          let footer =
            stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 12))
          footer {
            if let cost = item.cost {
              Label(DisplayNames.money(cost), systemImage: "sparkle").font(Theme.Font.mono)
            }
            if let seconds = item.seconds {
              Label(String(format: "%.1f s", seconds), systemImage: "clock").monospacedDigit()
            }
            if let route = item.route {
              Text(route).accessibilityIdentifier("reply_route")
            }
            if !compact, item.mode != "glance", item.glanceDeck != nil {
              if !stacked { Spacer() }
              Button {
                model.showOnGlance(item)
              } label: {
                Label("Show on Glance", systemImage: "rectangle.inset.filled").frame(minHeight: 36)
              }
              .buttonStyle(.borderless)
              .accessibilityIdentifier("reply_show_glance")
            }
          }
          .font(.footnote)
          .foregroundStyle(Theme.Palette.text3)
          if let heard = item.heard {
            Text("Heard: \(heard)")
              .font(.footnote)
              .foregroundStyle(Theme.Palette.text3)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("reply_heard")
          }
          if item.correctedBy != nil {
            Text("Said again with the words put right")
              .font(.footnote)
              .foregroundStyle(Theme.Palette.text3)
              .accessibilityIdentifier("reply_corrected")
          }
          if let why = item.routeReason {
            Text("Why this model: \(why)")
              .font(.footnote)
              .foregroundStyle(Theme.Palette.text3)
              .fixedSize(horizontal: false, vertical: true)
              .accessibilityIdentifier("reply_route_reason")
          }
        }
        if item.state == .unsent {
          // It needed a live answer and the PC wasn't reachable. Nothing is sent without this tap.
          Button {
            model.sendUnsent(item.id)
          } label: {
            Label("Send", systemImage: "arrow.up.circle.fill").frame(minHeight: 44)
          }
          .buttonStyle(.borderless)
          .disabled(model.busy)
          .accessibilityIdentifier("reply_send")
          .accessibilityHint("Sends this command to your PC now")
        }
      }
    }
  }
}
