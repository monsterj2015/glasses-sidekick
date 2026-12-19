import SwiftUI

/// Settings > Sounds and phone voice: the earcon set, with a preview, and the installed iPhone
/// voice used when the PC's voice can't be reached, with a preview. Goes inside a Form.
///
/// The choices are kept in UserDefaults ("sound.set" and "voice.local"); EarconPlayer and
/// Speaker read them each time they play, so nothing else needs telling.
struct SoundAndVoiceSettings: View {
  /// Plays listening, done and error in the chosen set.
  var previewSounds: () -> Void
  /// Says the preview line with this voice identifier; empty is the automatic choice.
  var previewVoice: (String) -> Void

  @AppStorage(SoundSet.key) private var soundSet: SoundSet = .soft
  @AppStorage(LocalVoice.key) private var localVoice = ""
  @State private var voices: [LocalVoice] = []
  @State private var loaded = false

  static let tip =
    "For a more natural phone voice, download one: iPhone Settings > Accessibility > Spoken Content > Voices > English, then pick a voice marked Enhanced or Premium."

  /// "Automatic: Lee", and each voice by its plain name (DisplayNames).
  private var automaticTitle: String {
    DisplayNames.automaticVoice(LocalVoice.automatic(voices, preferred: LocalVoice.preferredLanguage()))
  }

  var body: some View {
    Group {
      Section {
        // The section is "Sounds"; the row says which set (no label said twice).
        Picker("Sound set", selection: $soundSet) {
          ForEach(SoundSet.allCases) { set in
            Text(set.title).tag(set)
          }
        }
        .accessibilityIdentifier("sound_set")
        Button {
          previewSounds()
        } label: {
          Label("Play listening, done and error", systemImage: "play.circle")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("sound_preview")
      } header: {
        Text("Sounds")
      } footer: {
        Text(
          "\(soundSet.detail) Sounds are short and kept quieter than speech, so they sit gently in the glasses' open-ear speakers."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Picker("Voice", selection: $localVoice) {
          Text(automaticTitle).tag("")
          let titles = DisplayNames.voiceTitles(voices)
          ForEach(voices) { voice in
            Text(titles[voice.id] ?? voice.name).tag(voice.id)
          }
        }
        .accessibilityIdentifier("local_voice")
        Button {
          previewVoice(localVoice)
        } label: {
          Label("Preview voice", systemImage: "speaker.wave.2")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("voice_preview")
        if loaded, LocalVoice.needsTip(voices) {
          Text(Self.tip)
            .font(.footnote)
            .foregroundStyle(Theme.Palette.warn)
            .accessibilityIdentifier("voice_tip")
        }
      } header: {
        Text("Phone voice")
      } footer: {
        Text(
          "Sidekick speaks with your PC's voice when it can reach the PC. When it can't, this iPhone voice is used."
        )
      }
      .listRowBackground(Theme.Palette.surface)
    }
    .onAppear(perform: load)
  }

  private func load() {
    voices = LocalVoice.choices(LocalVoice.installed(), preferred: LocalVoice.preferredLanguage())
    // A voice deleted from the phone since it was picked: back to automatic.
    if !localVoice.isEmpty, !voices.contains(where: { $0.id == localVoice }) { localVoice = "" }
    loaded = true
  }
}
