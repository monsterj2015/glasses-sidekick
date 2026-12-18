import SwiftUI

/// The Glance tab: the newest "show me" reply as full-screen cards. The glasses have no
/// display, so the phone is the screen. With nothing asked for yet it shows the "now" card.
struct GlanceView: View {
  @EnvironmentObject private var model: AppModel
  @State private var page = 0
  @State private var now: NowDeck?
  @State private var nowFailed = false
  @Environment(\.scenePhase) private var scenePhase

  static let lens = Color.black
  static let examples = ["my last receipt", "my reminders", "a 10 minute timer"]

  var body: some View {
    VStack(spacing: 12) {
      if let deck = model.deck {
        deckView(deck)
      } else {
        idleView
      }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    // The page is the app's background; only the card itself is true black, like a lens.
    .background(Theme.Palette.void.ignoresSafeArea())
    .onChange(of: model.deck) { _, _ in page = 0 }
    // The "now" card is read again each time the tab is opened with no deck showing, when a
    // deck is closed, and when the app comes back to the front.
    .task(id: "\(model.tab == .glance)|\(model.deck == nil)|\(scenePhase == .active)") {
      guard model.tab == .glance, model.deck == nil, scenePhase == .active else { return }
      await loadNow()
    }
    // For a deck arriving, not for one being closed.
    .sensoryFeedback(.success, trigger: model.deck?.started) { _, new in new != nil }
  }

  private func loadNow() async {
    do {
      now = try await model.backend?.nowDeck()
      nowFailed = now == nil
    } catch {
      nowFailed = true
    }
  }

  // MARK: A deck

  private func deckView(_ deck: GlanceDeck) -> some View {
    VStack(spacing: 12) {
      HStack {
        Text("\u{201C}\(deck.asked)\u{201D}")
          .font(.subheadline)
          .foregroundStyle(Theme.Palette.text2)
          .lineLimit(2)
        Spacer()
        Button {
          model.closeDeck()
        } label: {
          Image(systemName: "xmark")
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(Theme.Palette.text2)
            .frame(width: 44, height: 44)
            .background(Theme.Palette.surface, in: Circle())
        }
        .accessibilityLabel("Close")
      }
      .frame(minHeight: 52)

      TabView(selection: $page) {
        ForEach(Array(deck.cards.enumerated()), id: \.offset) { index, card in
          GlanceCardView(card: card, started: deck.started).tag(index)
        }
      }
      .tabViewStyle(.page(indexDisplayMode: .never))
      .aspectRatio(1, contentMode: .fit)
      .frame(maxWidth: 600)

      if deck.cards.count > 1 {
        HStack(spacing: 7) {
          ForEach(0..<deck.cards.count, id: \.self) { index in
            Circle().fill(index == page ? Theme.Palette.text : Theme.Palette.outline).frame(width: 7, height: 7)
          }
        }
        .accessibilityElement()
        .accessibilityLabel("Card \(page + 1) of \(deck.cards.count)")
      }
      if page < deck.cards.count, deck.cards[page].type == "map", let place = deck.cards[page].query,
        let url = Self.mapsURL(place)
      {
        // Opened only by a tap, never by itself.
        Link(destination: url) { Label("Open in Maps", systemImage: "map").frame(minHeight: 44) }
      }
      if !deck.speech.isEmpty {
        Label(deck.speech, systemImage: "speaker.wave.2")
          .font(.subheadline)
          .foregroundStyle(Theme.Palette.text2)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      Spacer(minLength: 0)
      HStack(spacing: 10) {
        Button {
          model.sayAgain(deck.speech)
        } label: {
          Text("Say it again").frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
        }
        .accessibilityIdentifier("glance_again")
        Button {
          model.closeDeck()
        } label: {
          Text("Done").fontWeight(.bold).foregroundStyle(Theme.Palette.accentInk)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Theme.Palette.accent, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
        }
        .accessibilityIdentifier("glance_done")
      }
      .buttonStyle(.plain)
    }
  }

  nonisolated static func mapsURL(_ place: String) -> URL? {
    var parts = URLComponents(string: "https://maps.apple.com/")
    parts?.queryItems = [URLQueryItem(name: "q", value: place)]
    return parts?.url
  }

  // MARK: Nothing asked for yet

  private var idleView: some View {
    VStack(spacing: 14) {
      HStack {
        ScreenTitle("Glance")
        Spacer()
      }
      .frame(minHeight: 52)
      if let card = now?.cards.first {
        GlanceCardView(card: card, started: Date()).frame(maxWidth: 600)
      } else {
        VStack(spacing: 8) {
          Text(nowFailed && model.backendOK == false ? "Offline." : "Nothing to show yet.")
            .font(.headline).foregroundStyle(Theme.Palette.text)
          Text(
            nowFailed && model.backendOK == false
              ? "Cards show here when your PC is reachable."
              : "Say \u{201C}Sidekick, show me my shopping list\u{201D}."
          )
          .font(.subheadline).foregroundStyle(Theme.Palette.text2).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: 600)
        .aspectRatio(1, contentMode: .fit)
        .overlay {
          RoundedRectangle(cornerRadius: Theme.Radius.l, style: .continuous)
            .strokeBorder(Theme.Palette.outline, style: StrokeStyle(lineWidth: 1.5, dash: [6, 6]))
        }
      }
      if let last = model.lastDeck {
        Button {
          model.reopenDeck()
        } label: {
          Label("Show \u{201C}\(last.asked)\u{201D} again", systemImage: "arrow.counterclockwise")
            .font(.subheadline.weight(.semibold)).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("glance_reopen")
      }
      Text("Try").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        .frame(maxWidth: .infinity, alignment: .leading)
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 8) {
          ForEach(Self.examples, id: \.self) { example in
            Button {
              Task { await model.send("show me \(example)", photo: false) }
            } label: {
              Chip(title: example, symbol: "rectangle.inset.filled", tint: Theme.Palette.accent)
            }
            .disabled(model.busy)
            .accessibilityIdentifier("glance_example_\(example)")
          }
        }
        .padding(.trailing, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
      }
      // Starts at the first chip; only the far edge fades, to show there is more.
      .defaultScrollAnchor(.leading)
      .mask {
        HStack(spacing: 0) {
          Color.black
          LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: 24)
        }
      }
      .buttonStyle(.plain)
      if model.busy { ProgressView().tint(Theme.Palette.text3) }
      Spacer(minLength: 0)
    }
  }
}

/// One card. It is laid out on a fixed 600 by 600 surface and scaled to fit, so the same
/// layout can move to an in-lens display. Sizes inside are card units, not Dynamic Type.
struct GlanceCardView: View {
  let card: GlanceCard
  let started: Date

  static let edge = Color(hex: 0x2B3852)
  static let track = Color(hex: 0x1C2538)

  var body: some View {
    GeometryReader { box in
      let side = min(box.size.width, box.size.height)
      content
        .padding(44)
        .frame(width: 600, height: 600, alignment: .topLeading)
        .background(Color.black)
        .clipShape(RoundedRectangle(cornerRadius: 54, style: .continuous))
        .overlay {
          RoundedRectangle(cornerRadius: 54, style: .continuous).strokeBorder(Self.edge, lineWidth: 2.5)
        }
        .scaleEffect(side / 600, anchor: .topLeading)
        .frame(width: side, height: side, alignment: .topLeading)
    }
    .aspectRatio(1, contentMode: .fit)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("glance_card_\(card.type)")
  }

  @ViewBuilder private var content: some View {
    switch card.type {
    case "list": list
    case "timer": timer
    case "now": nowCard
    case "image": GlanceImageCard(card: card)
    default: text
    }
  }

  private func kicker(_ symbol: String, _ right: String? = nil) -> some View {
    HStack {
      Label(card.title, systemImage: symbol)
        .font(.system(size: 28, weight: .semibold))
        .foregroundStyle(Theme.Palette.accent)
        .lineLimit(1)
      Spacer()
      if let right { Text(right).font(.system(size: 28)).foregroundStyle(Theme.Palette.text2) }
    }
  }

  private var text: some View {
    VStack(alignment: .leading, spacing: 24) {
      kicker(card.type == "map" ? "map" : "text.alignleft")
      Text(card.type == "map" ? (card.query ?? card.body ?? "") : (card.body ?? ""))
        .font(.system(size: 40, weight: .medium))
        .foregroundStyle(.white)
        .lineLimit(7)
        .minimumScaleFactor(0.7)
      Spacer(minLength: 0)
    }
  }

  private var list: some View {
    let items = card.items ?? []
    let shown = items.count > 6 ? Array(items.prefix(5)) : items
    return VStack(alignment: .leading, spacing: 0) {
      kicker("list.bullet", "\(items.count)")
        .padding(.bottom, 16)
      ForEach(Array(shown.enumerated()), id: \.offset) { _, item in
        HStack(spacing: 20) {
          Circle().strokeBorder(Theme.Palette.accent, lineWidth: 3).frame(width: 30, height: 30)
          Text(item).font(.system(size: 40, weight: .medium)).foregroundStyle(.white).lineLimit(1)
            .minimumScaleFactor(0.6)
        }
        .frame(height: 74)
        Rectangle().fill(Self.edge).frame(height: 1.5)
      }
      if items.count > 6 {
        Text("and \(items.count - 5) more").font(.system(size: 30)).foregroundStyle(Theme.Palette.text2)
          .frame(height: 70)
      }
      Spacer(minLength: 0)
    }
  }

  private var timer: some View {
    let total = Double(max(1, card.seconds ?? 60))
    let end = started.addingTimeInterval(total)
    return VStack(spacing: 16) {
      kicker("timer", "ends \(end.formatted(date: .omitted, time: .shortened))")
      TimelineView(.periodic(from: .now, by: 1)) { timeline in
        let left = max(0, end.timeIntervalSince(timeline.date))
        ZStack {
          Circle().stroke(Self.track, lineWidth: 15)
          Circle().trim(from: 0, to: left / total)
            .stroke(
              left > 0 ? Theme.Palette.accent : Theme.Palette.ok, style: StrokeStyle(lineWidth: 15, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
          VStack(spacing: 6) {
            if left > 0 {
              Text(timerInterval: timeline.date...end, countsDown: true)
                .font(.system(size: 96, weight: .semibold)).monospacedDigit()
                .multilineTextAlignment(.center)
            } else {
              Text("Done").font(.system(size: 96, weight: .semibold))
            }
            Text("of \(Self.length(total))").font(.system(size: 27)).foregroundStyle(Theme.Palette.text2)
          }
          .foregroundStyle(.white)
        }
        .frame(width: 370, height: 370)
      }
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity)
  }

  /// "30 min", "45 sec", "2 hr".
  nonisolated static func length(_ seconds: Double) -> String {
    if seconds >= 3600 { return "\(Int((seconds / 3600).rounded())) hr" }
    if seconds >= 60 { return "\(Int((seconds / 60).rounded())) min" }
    return "\(Int(seconds)) sec"
  }

  /// The time comes from the phone's own clock and moves with it; the reminders and the
  /// spending are what the PC last sent.
  private var nowCard: some View {
    TimelineView(.everyMinute) { timeline in
      let clock = NowClock.parts(timeline.date)
      let lines = NowClock.reminders(card)
      VStack(alignment: .leading, spacing: 0) {
        kicker("clock", clock.date)
        Spacer(minLength: 8)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
          Text(clock.time).font(.system(size: 132, weight: .bold).width(.expanded)).foregroundStyle(.white)
            .lineLimit(1).minimumScaleFactor(0.5)
          Text(clock.ampm).font(.system(size: 40, weight: .semibold)).foregroundStyle(Theme.Palette.text2)
        }
        Spacer(minLength: 8)
        dayBar(hour: clock.hour)
        Spacer(minLength: 12)
        Rectangle().fill(Self.edge).frame(height: 1.5)
        Spacer(minLength: 12)
        VStack(alignment: .leading, spacing: 12) {
          if lines.isEmpty {
            Label("No open reminders", systemImage: "bell").foregroundStyle(Theme.Palette.text2)
          }
          ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
            Label(line, systemImage: index == 0 ? "bell.fill" : "bell")
              .foregroundStyle(index == 0 ? Color.white : Theme.Palette.text2)
              .lineLimit(1)
          }
        }
        .font(.system(size: 30))
        Spacer(minLength: 12)
        Label(
          String(
            format: "$%.2f spent today, %.0f%% of the month's budget", card.spend_today_usd ?? 0, card.budget_percent ?? 0),
          systemImage: "sparkle"
        )
        .font(.system(size: 26)).foregroundStyle(Theme.Palette.text2).lineLimit(1).minimumScaleFactor(0.7)
      }
    }
  }

  /// The day as 24 segments: gone, now, still to come. The current hour stands taller, is
  /// white and has a marker over it; the ends and the middle are labelled.
  private func dayBar(hour: Int) -> some View {
    VStack(spacing: 6) {
      HStack(alignment: .bottom, spacing: 5) {
        ForEach(0..<24, id: \.self) { index in
          VStack(spacing: 4) {
            Image(systemName: "arrowtriangle.down.fill")
              .font(.system(size: 13))
              .foregroundStyle(Theme.Palette.accent)
              .opacity(index == hour ? 1 : 0)
            RoundedRectangle(cornerRadius: 3)
              .fill(index < hour ? Theme.Palette.accent.opacity(0.55) : (index == hour ? Color.white : Self.track))
              .frame(height: index == hour ? 46 : 24)
              .shadow(color: index == hour ? Theme.Palette.accent : .clear, radius: 8)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        }
      }
      .frame(height: 66)
      HStack {
        Text("12 AM")
        Spacer()
        Text("Noon")
        Spacer()
        Text("12 AM")
      }
      .font(.system(size: 20, weight: .medium))
      .foregroundStyle(Theme.Palette.text3)
    }
    .accessibilityHidden(true)
  }
}

/// The parts of the "now" card that the phone works out itself.
enum NowClock {
  struct Parts: Equatable {
    var time: String
    var ampm: String
    var date: String
    var hour: Int
  }

  static func parts(_ date: Date, zone: TimeZone = .current) -> Parts {
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.timeZone = zone
    format.dateFormat = "h:mm"
    let time = format.string(from: date)
    format.dateFormat = "a"
    let ampm = format.string(from: date)
    format.dateFormat = "EEE, MMM d"
    let day = format.string(from: date)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = zone
    return Parts(time: time, ampm: ampm, date: day, hour: calendar.component(.hour, from: date))
  }

  /// Up to three open reminders: the list the PC sent, or the single one from an older PC.
  static func reminders(_ card: GlanceCard) -> [String] {
    if let items = card.items, !items.isEmpty { return Array(items.prefix(3)) }
    guard let one = card.reminder else { return [] }
    return [card.reminder_due.map { "\(one), due \($0)" } ?? one]
  }
}

/// A saved photo with its caption. The photo comes from the PC and was face-blurred when taken.
private struct GlanceImageCard: View {
  @EnvironmentObject private var model: AppModel
  let card: GlanceCard
  @State private var photo: UIImage?
  @State private var gone = false

  var body: some View {
    VStack(alignment: .leading, spacing: 20) {
      Label(card.title, systemImage: "photo").font(.system(size: 28, weight: .semibold))
        .foregroundStyle(Theme.Palette.accent).lineLimit(1)
      if let photo {
        Image(uiImage: photo).resizable().scaledToFit()
          .frame(maxWidth: .infinity, maxHeight: 330)
          .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
      } else if gone {
        Text("The photo is gone, but here\u{2019}s what I saved.").font(.system(size: 30))
          .foregroundStyle(Theme.Palette.text2)
      } else {
        RoundedRectangle(cornerRadius: 24, style: .continuous).fill(GlanceCardView.track).frame(height: 300)
      }
      Text(card.body ?? "").font(.system(size: 36, weight: .medium)).foregroundStyle(.white).lineLimit(3)
        .minimumScaleFactor(0.7)
      Spacer(minLength: 0)
    }
    // Keyed by the capture: a new deck with a photo card in the same place loads its own photo.
    .task(id: card.capture_id) {
      photo = nil
      gone = false
      guard let id = card.capture_id else {
        gone = true
        return
      }
      switch await ThumbCache.fetch(id, with: model.backend) {
      case .photo(let data):
        if let image = UIImage(data: data) { photo = image } else { gone = true }
      case .gone: gone = true
      case .failed: break  // The grey block stays; the card's words are still there.
      }
    }
  }
}
