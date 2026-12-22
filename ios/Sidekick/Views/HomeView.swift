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
  /// The PC can't be reached. Commands held because the PC answered with an error show the
  /// error banner instead, not this card.
  private var offline: Bool { model.backendOK == false || (model.queued > 0 && model.lastError == nil) }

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
            if offline { OfflineCard(held: model.held) { Task { await model.refresh() } } }
            if let error = model.lastError { errorBanner(error) }
            replies
            if model.flags.anyOn {
              ControlsStatusRow(controls: model.controls, flags: model.flags)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
            }
          }
          .padding(.horizontal, 16)
          // Clear of the header's soft edge, so the chips are never cut off under the title.
          .padding(.top, Theme.Space.s)
          .padding(.bottom, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        // The newest reply is brought fully into view, clear of the command bar.
        .onChange(of: latestMark) { _, _ in
          withAnimation(Theme.Motion.unlessReduced(Theme.Motion.base)) { scroller.scrollTo("latest_reply", anchor: .bottom) }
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
      .sensoryFeedback(trigger: state) { before, now in Haptics.forState(from: before, to: now) }
      // Success means saved: the newest reply, once it says it stored something.
      .sensoryFeedback(Haptics.saved, trigger: savedMark) { _, now in now != nil }
      .sensoryFeedback(Haptics.picked, trigger: model.attachPhoto)
      .sensoryFeedback(Haptics.picked, trigger: model.selectedSource)
    }
  }

  /// A "think hard" question the PC's deep tier is answering: the lens slows and glows deeper.
  private var thinkingHard: Bool {
    guard state == .thinking, model.backendStatus?.features?.deep == true, let item = model.history.first,
      item.state == .working
    else { return false }
    return ThinkHard.asked(item.transcript)
  }

  /// The newest reply's id once it saved something; nil otherwise.
  private var savedMark: String? {
    // Only a save that just happened: the history restored at launch doesn't buzz.
    guard let item = model.history.first, item.saved == true, item.date.timeIntervalSinceNow > -120 else {
      return nil
    }
    return item.id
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
  /// At the largest text sizes the chips stack instead of running off the screen.
  private var sourceRow: some View {
    ViewThatFits(in: .horizontal) {
      HStack(spacing: Theme.Space.s) {
        sourceChips
        Spacer(minLength: 0)
      }
      VStack(alignment: .leading, spacing: Theme.Space.xs) { sourceChips }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
    .buttonStyle(.plain)
  }

  @ViewBuilder private var sourceChips: some View {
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
      .themedNavigationBar()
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
      StateOrb(state: state, size: typeSize.isAccessibilitySize ? 140 : 236, deep: thinkingHard)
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
    case .thinking: return model.arriving.title.isEmpty ? "Usually takes a few seconds." : model.arriving.title
    case .speaking: return "Tap the lens to stop."
    case .paused: return "The microphone is off until you resume."
    case .offline: return "Your PC can\u{2019}t be reached. The card below says what waits."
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
    .animation(Theme.Motion.unlessReduced(Theme.Motion.base), value: state)
    .animation(Theme.Motion.unlessReduced(Theme.Motion.base), value: model.arriving.title)
  }

  // MARK: Cards

  // Amber: a running camera is worth noticing, but it isn't an error (red is kept for those).
  private var cameraCard: some View {
    GlassCard(tint: Theme.Palette.warn) {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Label("Camera on for hand signs", systemImage: "video.fill").foregroundStyle(Theme.Palette.warn)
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
      EmptyState(
        symbol: "text.bubble", title: "Nothing yet.",
        hint: "Hold the button and say \u{201C}log this receipt\u{201D}. Your last replies show up here.")
      .padding(.horizontal, Theme.Space.l)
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
          .fieldTextSize()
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
