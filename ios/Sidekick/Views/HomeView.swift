import SwiftUI

/// The live screen: the lens, what Sidekick is doing in a word, the last reply, and the
/// command bar. Everything used with the glasses on is here.
struct HomeView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var phone: PhoneCameraSource
  @ObservedObject var talk: PushToTalk
  @State private var text = ""
  @FocusState private var typing: Bool
  @Environment(\.dynamicTypeSize) private var typeSize

  private var state: SidekickState { model.state }
  private var offline: Bool { model.backendOK == false || model.queued > 0 }

  @State private var choosingSource = false

  /// Changes when the newest reply changes, so the screen can bring it into view.
  private var latestMark: String {
    guard let item = model.history.first else { return "" }
    return "\(item.id)|\(item.state.rawValue)|\(item.speech.count)"
  }

  var body: some View {
    NavigationStack {
      ScrollViewReader { scroller in
        ScrollView {
          VStack(spacing: 10) {
            sourceRow
            // Above the lens, so they are on screen without scrolling: one says a camera is
            // running, the other waits for a tap.
            GlassesWarningSlot(glasses: model.glasses)
            if model.cameraOn { cameraCard }
            if let tap = model.pendingTap { tapCard(tap) }
            lens
            stateLine
            if offline { offlineBanner }
            if let error = model.lastError { errorBanner(error) }
            replies
            if model.flags.anyOn {
              ControlsStatusRow(controls: model.controls, flags: model.flags)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
          }
          .padding(.horizontal, 16)
          .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        // The newest reply is brought fully into view, clear of the command bar.
        .onChange(of: latestMark) { _, _ in
          withAnimation(Theme.Motion.base) { scroller.scrollTo("latest_reply", anchor: .bottom) }
        }
      }
      .background(Theme.Palette.void.ignoresSafeArea())
      .safeAreaInset(edge: .bottom, spacing: 0) { commandBar }
      .screenHeader("Sidekick") { headerButtons }
      .tabBarFade(0)
      .sheet(isPresented: $choosingSource) { sourceSheet }
      .fullScreenCover(isPresented: $phone.isPresenting) {
        CameraPicker { phone.finish($0) }.ignoresSafeArea()
      }
      .onAppear {
        if text.isEmpty { text = model.prefill }
      }
      // Another tab can hand over a command to finish here ("Log a receipt").
      .onChange(of: model.draft) { _, draft in
        guard !draft.isEmpty else { return }
        text = draft
        model.draft = ""
      }
      .sensoryFeedback(trigger: state) { before, now in Self.feedback(from: before, to: now) }
      .sensoryFeedback(.selection, trigger: model.attachPhoto)
      .sensoryFeedback(.selection, trigger: model.selectedSource)
    }
  }

  /// The haptic for a change of state (design section 2.7). Pausing and resuming are a
  /// privacy control, so they get the heaviest one.
  nonisolated static func feedback(from before: SidekickState, to now: SidekickState) -> SensoryFeedback? {
    if now == .paused || before == .paused { return .impact(weight: .heavy) }
    switch now {
    case .listening: return .impact(weight: .medium)
    case .thinking: return before == .listening ? .impact(weight: .light) : nil
    case .speaking, .idle: return before == .thinking ? .success : nil
    case .offline: return .warning
    case .error: return .error
    case .paused: return nil
    }
  }

  // MARK: Top

  @ViewBuilder private var headerButtons: some View {
    if model.queued > 0 {
      Label("\(model.queued)", systemImage: "tray.full")
        .font(.subheadline.weight(.medium))
        .foregroundStyle(Theme.Palette.warn)
        .padding(.horizontal, 10)
        .frame(minHeight: 36)
        .background(Theme.Palette.surface, in: Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(model.queued) commands are waiting")
        .accessibilityIdentifier("queue_count")
    }
    Button {
      model.setPaused(!model.micPaused)
    } label: {
      Image(systemName: model.micPaused ? "play.fill" : "pause.fill")
        .font(.system(size: 17, weight: .medium))
        .foregroundStyle(model.micPaused ? Theme.Palette.warn : Theme.Palette.text2)
        .frame(width: 44, height: 44)
        .background(Theme.Palette.surface, in: Circle())
        .overlay { Circle().strokeBorder(Theme.Palette.hairline) }
    }
    .accessibilityLabel(model.micPaused ? "Resume listening" : "Pause listening")
    .accessibilityIdentifier("pause_button")
  }

  /// One row above the lens: where photos come from and whether one is taken, as one chip.
  private var sourceRow: some View {
    HStack(spacing: 8) {
      Button {
        choosingSource = true
      } label: {
        Chip(
          title: model.attachPhoto ? model.selectedSource.title : "\(model.selectedSource.title), no photo",
          symbol: model.attachPhoto ? sourceSymbol : "camera.badge.ellipsis",
          tint: model.attachPhoto ? Theme.Palette.accent : Theme.Palette.text3, showsMenuCaret: true)
      }
      .accessibilityLabel("Photo source, \(model.selectedSource.title), photo \(model.attachPhoto ? "on" : "off")")
      .accessibilityIdentifier("source_picker")
      if model.flags.anyOn {
        NavigationLink {
          ControlsView(controls: model.controls)
        } label: {
          Chip(title: "Controls on", symbol: "hand.raised", tint: Theme.Palette.accent)
        }
        .accessibilityIdentifier("controls_chip")
      }
      Spacer(minLength: 0)
    }
    .buttonStyle(.plain)
  }

  private var sourceSheet: some View {
    NavigationStack {
      Form {
        Section {
          ForEach(model.sources) { kind in
            Button {
              model.selectedSource = kind
            } label: {
              HStack {
                Text(kind.title).foregroundStyle(Theme.Palette.text)
                Spacer()
                if kind == model.selectedSource {
                  Image(systemName: "checkmark").foregroundStyle(Theme.Palette.accent)
                }
              }
            }
            .accessibilityIdentifier("source_\(kind.rawValue)")
          }
        } header: {
          Text("Photos come from")
        }
        .listRowBackground(Theme.Palette.surface)
        Section {
          Toggle("Take a photo with each command", isOn: $model.attachPhoto)
            .accessibilityIdentifier("photo_toggle")
        } footer: {
          Text("Off: only your words are sent.")
        }
        .listRowBackground(Theme.Palette.surface)
      }
      .themedList()
      .navigationTitle("Photo")
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { choosingSource = false } }
      }
    }
    .presentationDetents([.medium])
    .preferredColorScheme(.dark)
  }

  private var sourceSymbol: String {
    switch model.selectedSource {
    case .mockGlasses, .glasses: return "eyeglasses"
    case .phoneCamera: return "iphone"
    case .testImage: return "photo"
    }
  }

  // MARK: The lens and the state line

  private var lens: some View {
    Button {
      // A tap stops speech, or resumes from a pause. Otherwise the lens only shows.
      if model.speaking {
        model.stopSpeaking()
      } else if model.micPaused {
        model.setPaused(false)
      }
    } label: {
      StateOrb(state: state, size: typeSize.isAccessibilitySize ? 140 : 236)
    }
    .buttonStyle(.plain)
    .accessibilityHint(model.speaking ? "Double tap to stop speaking" : (model.micPaused ? "Double tap to resume" : ""))
    .padding(.vertical, 6)
  }

  private var stateDetail: String {
    switch state {
    case .idle:
      return model.listeningLive
        ? "Say \u{201C}Sidekick\u{201D}, or hold the button." : "Hold the button and ask about what you see."
    case .listening:
      // The words as they are said: from the listener, or from the talk button's recogniser.
      let words = model.liveWords.isEmpty ? talk.partial : model.liveWords
      return words.isEmpty ? "Go ahead." : "\u{201C}\(words)\u{201D}"
    case .thinking: return "Usually takes a few seconds."
    case .speaking: return "Tap the lens to stop."
    case .paused: return "The microphone is off until you resume."
    case .offline: return "Commands are saved and sent later."
    case .error: return "Nothing was lost. See below, then try again."
    }
  }

  private var stateLine: some View {
    VStack(spacing: 4) {
      Text(state.word)
        .font(Theme.Font.state)
        .foregroundStyle(state.wordColor)
        .lineLimit(2)
        .minimumScaleFactor(0.8)
        .accessibilityIdentifier("state_word")
      if state == .paused {
        Text(stateDetail)
          .accessibilityLabel("Listening is paused")
          .accessibilityIdentifier("mic_paused")
      } else {
        Text(stateDetail).lineLimit(3)
      }
    }
    .font(.subheadline)
    .foregroundStyle(Theme.Palette.text2)
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, minHeight: 58, alignment: .top)
    .animation(Theme.Motion.base, value: state)
  }

  // MARK: Cards

  private var cameraCard: some View {
    GlassCard(tint: Theme.Palette.bad) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("Camera on for hand signs", systemImage: "video.fill").foregroundStyle(Theme.Palette.bad)
          Spacer()
          Text("\(model.cameraLeft) s").monospacedDigit().foregroundStyle(Theme.Palette.text2)
        }
        .font(.headline)
        .accessibilityIdentifier("camera_on_banner")
        Text("Frames are read on this phone for hand signs and dropped. Nothing is stored or sent unless a sign asks for a photo. Show an open palm to turn it off.")
          .font(.footnote).foregroundStyle(Theme.Palette.text2)
        Button("Turn the camera off") { model.stopCamera("you turned it off") }
          .font(.subheadline.weight(.semibold))
          .frame(minHeight: 44)
          .accessibilityIdentifier("camera_off_button")
      }
    }
  }

  private func tapCard(_ tap: PendingTap) -> some View {
    GlassCard(tint: Theme.Palette.accent) {
      VStack(alignment: .leading, spacing: 8) {
        Text("Waiting for your tap").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
        Button {
          model.confirmTap()
        } label: {
          VStack(alignment: .leading, spacing: 2) {
            Text(tap.title).font(.headline)
            Text(tap.detail).font(.footnote).foregroundStyle(Theme.Palette.text2).lineLimit(3)
          }
          .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        }
        .accessibilityIdentifier("confirm_tap")
        Button("Cancel", role: .cancel) { model.dismissTap() }
          .frame(minHeight: 44)
          .accessibilityIdentifier("cancel_tap")
      }
    }
  }

  private var offlineBanner: some View {
    Banner(
      symbol: "icloud.slash", tint: Theme.Palette.warn,
      message: "Your PC isn\u{2019}t reachable. What you save is kept on this phone and sent when it is back.",
      actionTitle: "Try now", action: { Task { await model.refresh() } }
    ) {
      if model.queued > 0 {
        Text("\(model.queued) waiting to send")
      } else {
        Text("Offline")
      }
    }
  }

  private func errorBanner(_ error: String) -> some View {
    Banner(
      symbol: "exclamationmark.triangle", tint: Theme.Palette.bad, message: "Nothing was lost.",
      actionTitle: "Dismiss", action: { model.clearError() }
    ) {
      Text(error).accessibilityIdentifier("last_error")
    }
  }

  @ViewBuilder private var replies: some View {
    if let latest = model.history.first {
      ReplyCard(item: latest, compact: false).id("latest_reply")
      let earlier = model.history.dropFirst().prefix(20)
      if !earlier.isEmpty {
        SectionLabel("Earlier")
        ForEach(Array(earlier)) { item in
          ReplyCard(item: item, compact: true)
        }
      }
    } else {
      VStack(alignment: .leading, spacing: 4) {
        Text("Nothing yet.").font(.headline).foregroundStyle(Theme.Palette.text)
        Text("Try holding the button and saying \u{201C}log this receipt\u{201D}.")
          .font(.subheadline).foregroundStyle(Theme.Palette.text2)
      }
      .padding(16)
      .frame(maxWidth: .infinity, alignment: .leading)
      .overlay {
        RoundedRectangle(cornerRadius: Theme.Radius.m, style: .continuous)
          .strokeBorder(Theme.Palette.outline, style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
      }
    }
  }

  // MARK: Command bar

  private var canSend: Bool { !model.busy && !text.trimmingCharacters(in: .whitespaces).isEmpty }

  private var commandBar: some View {
    VStack(spacing: 10) {
      // The quick-mode chips sit just above the typing box, within reach of a thumb.
      if (model.extras.chips && !model.chips.isEmpty) || model.flags.cameraOn {
        ChipsRow().padding(.horizontal, -16)
      }
      if model.extras.interrupt, model.speaking {
        Button {
          model.interrupt()
        } label: {
          Label("Stop and listen", systemImage: "hand.raised.fill").frame(maxWidth: .infinity, minHeight: 44)
        }
        .accessibilityIdentifier("interrupt_button")
      }
      HStack(spacing: 4) {
        TextField("Type a command", text: $text)
          .focused($typing)
          .submitLabel(.send)
          .onSubmit(sendTyped)
          .foregroundStyle(Theme.Palette.text)
          .accessibilityIdentifier("command_field")
        Button(action: sendTyped) {
          Image(systemName: "arrow.up")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(canSend ? Theme.Palette.accentInk : Theme.Palette.text3)
            .frame(width: 34, height: 34)
            .background(canSend ? Theme.Palette.accent : Theme.Palette.raised, in: Circle())
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .disabled(!canSend)
        .accessibilityLabel("Send")
        .accessibilityIdentifier("send_button")
      }
      .padding(.leading, 14)
      .frame(minHeight: 46)
      .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
      .overlay {
        RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous).strokeBorder(Theme.Palette.hairline)
      }
      TalkButton(state: state)
    }
    .padding(.horizontal, 16)
    .padding(.top, 4)
    .padding(.bottom, 10)
    // No panel behind the bar: the page's own colour, with a soft fade where the scrolling
    // content meets it.
    .background {
      VStack(spacing: 0) {
        LinearGradient(
          colors: [Theme.Palette.void.opacity(0), Theme.Palette.void], startPoint: .top, endPoint: .bottom
        )
        .frame(height: 24)
        Theme.Palette.void
      }
      .padding(.top, -24)
      .allowsHitTesting(false)
    }
  }

  private func sendTyped() {
    let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
    // An empty box sends nothing. Photo-only commands were easy to send by accident.
    guard !command.isEmpty else { return }
    text = ""
    typing = false
    Task { await model.send(command) }
  }
}

/// Hold to talk, let go to send. It sits in the pinned bar, outside the scrolling content, so
/// holding it never scrolls. While paused it becomes the way to resume.
private struct TalkButton: View {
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
    default: return "questionmark.bubble"
    }
  }

  var body: some View {
    Label(mode.prefix(1).uppercased() + mode.dropFirst(), systemImage: Self.symbol(for: mode))
      .font(.caption.weight(.semibold))
      .foregroundStyle(Theme.Palette.text2)
      .padding(.horizontal, 7)
      .padding(.vertical, 3)
      .background(Theme.Palette.raised, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
  }
}

/// One command and its reply. The newest is shown in full; earlier ones in a compact form.
/// The spoken reply and the words you said stay separate pieces of text, each readable on
/// its own.
struct ReplyCard: View {
  @EnvironmentObject private var model: AppModel
  let item: HistoryItem
  let compact: Bool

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
          case .working: ProgressView().controlSize(.small)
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
          Text(item.date, style: .time).font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
        HStack(alignment: .top, spacing: 12) {
          if !compact, let photo = item.photo, let image = UIImage(data: photo) {
            Image(uiImage: image).resizable().scaledToFill()
              .frame(width: 60, height: 76)
              .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.xs, style: .continuous))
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
            if !compact, let body = ReplyText.body(speech: item.speech, display: item.display) {
              // Web addresses in the reply can be tapped. Nothing opens without a tap.
              Text(Linkified.text(body)).font(.subheadline).foregroundStyle(Theme.Palette.text2)
                .tint(Theme.Palette.accent)
                .accessibilityIdentifier("reply_display")
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
              Text("You said").foregroundStyle(Theme.Palette.text3)
              Text(item.transcript.isEmpty ? "(photo only)" : item.transcript).foregroundStyle(Theme.Palette.text2)
            }
            .font(.footnote)
          }
        }
        if item.state == .done {
          HStack(spacing: 12) {
            if let cost = item.cost {
              Label(String(format: "$%.4f", cost), systemImage: "sparkle").font(Theme.Font.mono)
            }
            if let seconds = item.seconds {
              Label(String(format: "%.1f s", seconds), systemImage: "clock").monospacedDigit()
            }
            if let route = item.route {
              Text(route).accessibilityIdentifier("reply_route")
            }
            if !compact, item.mode != "glance", item.glanceDeck != nil {
              Spacer()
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
