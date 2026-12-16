import SwiftUI

/// The Glance tab: the newest "show me" reply as full-screen cards. The glasses have no
/// display, so the phone is the screen. With nothing asked for yet it shows the "now" card.
struct GlanceView: View {
  @EnvironmentObject private var model: AppModel
  @State private var page = 0
  @State private var now: NowDeck?
  @State private var nowFailed = false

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
    .background(Self.lens.ignoresSafeArea())
    .onChange(of: model.deck) { _, _ in page = 0 }
    .task(id: model.tab) {
      // The "now" card is read again each time the tab is opened with no deck showing.
      guard model.tab == .glance, model.deck == nil else { return }
      await loadNow()
    }
    .sensoryFeedback(.success, trigger: model.deck?.started)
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

  private var nowCard: some View {
    let hour = card.hour ?? 0
    return VStack(alignment: .leading, spacing: 18) {
      kicker("clock", card.date)
      HStack(alignment: .firstTextBaseline, spacing: 12) {
        Text(card.time ?? "").font(.system(size: 150, weight: .bold).width(.expanded)).foregroundStyle(.white)
          .lineLimit(1).minimumScaleFactor(0.5)
        Text(card.ampm ?? "").font(.system(size: 40, weight: .semibold)).foregroundStyle(Theme.Palette.text2)
      }
      // The day as 24 segments, one an hour: gone, now, still to come.
      HStack(alignment: .bottom, spacing: 5) {
        ForEach(0..<24, id: \.self) { index in
          RoundedRectangle(cornerRadius: 3)
            .fill(index < hour ? Theme.Palette.accent : (index == hour ? Color.white : Self.track))
            .frame(height: index == hour ? 44 : 28)
        }
      }
      .frame(height: 44)
      .accessibilityHidden(true)
      Rectangle().fill(Self.edge).frame(height: 1.5)
      if let reminder = card.reminder {
        Label(card.reminder_due.map { "\(reminder), due \($0)" } ?? reminder, systemImage: "bell")
          .font(.system(size: 30)).foregroundStyle(.white).lineLimit(2)
      } else {
        Label("No open reminders", systemImage: "bell").font(.system(size: 30)).foregroundStyle(Theme.Palette.text2)
      }
      Label(
        String(format: "$%.2f spent today, %.0f%% of the month's budget", card.spend_today_usd ?? 0, card.budget_percent ?? 0),
        systemImage: "sparkle"
      )
      .font(.system(size: 30)).foregroundStyle(Theme.Palette.text2).lineLimit(2)
      Spacer(minLength: 0)
    }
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
    .task {
      guard let id = card.capture_id else {
        gone = true
        return
      }
      if let data = try? await model.backend?.captureImage(id), let image = UIImage(data: data) {
        photo = image
      } else {
        gone = true
      }
    }
  }
}
