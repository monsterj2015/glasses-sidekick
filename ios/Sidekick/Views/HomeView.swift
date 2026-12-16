import SwiftUI

struct HomeView: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var phone: PhoneCameraSource
  @State private var text = ""
  @FocusState private var typing: Bool

  var body: some View {
    NavigationStack {
      List {
        Section {
          Picker("Photo from", selection: $model.selectedSource) {
            ForEach(model.sources) { Text($0.title).tag($0) }
          }
          .accessibilityIdentifier("source_picker")
          Toggle("Take a photo with each command", isOn: $model.attachPhoto)
        }

        Section {
          HStack {
            TextField("Type a command", text: $text)
              .focused($typing)
              .submitLabel(.send)
              .onSubmit(sendTyped)
              .accessibilityIdentifier("command_field")
            Button("Send", action: sendTyped)
              .disabled(model.busy || text.trimmingCharacters(in: .whitespaces).isEmpty)
              .accessibilityIdentifier("send_button")
          }
          TalkButton(talk: model.talk, busy: model.busy)
          if (model.extras.chips && !model.chips.isEmpty) || model.flags.cameraOn { ChipsRow() }
          if model.extras.interrupt, model.speaking {
            Button {
              model.interrupt()
            } label: {
              Label("Stop and listen", systemImage: "hand.raised.fill").frame(maxWidth: .infinity)
            }
            .accessibilityIdentifier("interrupt_button")
          }
        } footer: {
          if let error = model.lastError {
            Text(error).foregroundStyle(.red).accessibilityIdentifier("last_error")
          }
        }

        if model.cameraOn {
          Section {
            HStack {
              Label("Camera on for hand signs", systemImage: "video.fill").foregroundStyle(.red)
              Spacer()
              Text("\(model.cameraLeft) s").monospacedDigit().foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("camera_on_banner")
            Button("Turn the camera off") { model.stopCamera("you turned it off") }
              .accessibilityIdentifier("camera_off_button")
          } footer: {
            Text("Frames are read on this phone for hand signs and dropped. Nothing is stored or sent unless a sign asks for a photo. Show an open palm to turn it off.")
          }
        }

        if let tap = model.pendingTap {
          Section {
            Button {
              model.confirmTap()
            } label: {
              VStack(alignment: .leading, spacing: 2) {
                Text(tap.title).bold()
                Text(tap.detail).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
              }
            }
            .accessibilityIdentifier("confirm_tap")
            Button("Cancel", role: .cancel) { model.dismissTap() }
              .accessibilityIdentifier("cancel_tap")
          } header: {
            Text("Waiting for your tap")
          }
        }

        if model.flags.anyOn || model.micPaused {
          Section {
            ControlsStatusRow(controls: model.controls, flags: model.flags)
            if model.micPaused {
              Label("Listening is paused", systemImage: "mic.slash").accessibilityIdentifier("mic_paused")
            }
          }
        }

        if model.queued > 0 {
          Section {
            Label("\(model.queued) waiting to send", systemImage: "tray.full")
              .accessibilityIdentifier("queue_count")
          }
        }

        Section("Recent") {
          if model.history.isEmpty {
            Text("Nothing yet. Try \"log this receipt\".").foregroundStyle(.secondary)
          }
          ForEach(model.history) { item in
            HistoryRow(item: item)
          }
        }
      }
      .navigationTitle("Sidekick")
      .fullScreenCover(isPresented: $phone.isPresenting) {
        CameraPicker { phone.finish($0) }.ignoresSafeArea()
      }
      .onAppear {
        if text.isEmpty { text = model.prefill }
      }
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

/// Hold to talk, let go to send. Listening happens only while it is held.
private struct TalkButton: View {
  @EnvironmentObject private var model: AppModel
  @ObservedObject var talk: PushToTalk
  let busy: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Label(talk.isListening ? "Listening… let go to send" : "Hold to talk", systemImage: "mic.fill")
        .frame(maxWidth: .infinity)
        .padding(.vertical, 14)
        .background(talk.isListening ? Color.red.opacity(0.2) : Color.accentColor.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .gesture(
          DragGesture(minimumDistance: 0)
            .onChanged { _ in model.talkPressed() }
            .onEnded { _ in model.talkReleased() }
        )
        .opacity(busy ? 0.5 : 1)
        .accessibilityIdentifier("talk_button")
      if !talk.partial.isEmpty {
        Text(talk.partial).font(.footnote).foregroundStyle(.secondary)
      }
    }
  }
}

private struct HistoryRow: View {
  let item: HistoryItem

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Text(item.transcript.isEmpty ? "(photo only)" : item.transcript).font(.subheadline).bold()
        Spacer()
        switch item.state {
        case .working: ProgressView()
        case .queued: Image(systemName: "clock").foregroundStyle(.orange)
        case .failed: Image(systemName: "exclamationmark.triangle").foregroundStyle(.red)
        case .done:
          VStack(alignment: .trailing) {
            if let cost = item.cost {
              Text(String(format: "$%.4f", cost)).font(.caption).foregroundStyle(.secondary)
            }
            if let route = item.route {
              Text(route).font(.caption2).foregroundStyle(.secondary).accessibilityIdentifier("reply_route")
            }
          }
        }
      }
      if !item.speech.isEmpty {
        Text(item.speech).accessibilityIdentifier("reply_speech")
      }
      if !item.display.isEmpty, item.display != item.speech {
        Text(item.display).font(.footnote).foregroundStyle(.secondary)
          .accessibilityIdentifier("reply_display")
      }
      if let photo = item.photo, let image = UIImage(data: photo) {
        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 160)
          .clipShape(RoundedRectangle(cornerRadius: 8))
          .accessibilityIdentifier("reply_photo")
      }
    }
    .padding(.vertical, 4)
  }
}
