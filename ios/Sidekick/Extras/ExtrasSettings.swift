import SwiftUI

/// Settings > New features: one switch per feature, all off to begin with.
struct ExtrasSettingsView: View {
  @EnvironmentObject private var model: AppModel
  @State private var showTradeOff = false
  @State private var keyText = ""
  @State private var keyNote = ""
  @State private var cap = DirectMode.dailyCap

  /// Direct mode is only switched on from the sheet that explains it.
  private var directMode: Binding<Bool> {
    Binding(
      get: { model.extras.directMode },
      set: { wanted in
        if wanted { showTradeOff = true } else { model.extras.directMode = false }
      })
  }

  var body: some View {
    Form {
      Section {
        Toggle("Quick-mode chips", isOn: $model.extras.chips).accessibilityIdentifier("extra_chips")
        if model.extras.chips {
          NavigationLink("Edit the chips") { ChipsEditor() }.accessibilityIdentifier("chips_edit_link")
        }
      } footer: {
        Text("A row of one-tap commands on the main screen.")
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Read QR codes and barcodes", isOn: $model.extras.codes).accessibilityIdentifier("extra_codes")
      } footer: {
        Text("Say \"scan this code\". The code is read on this phone with no model. A link is read out by its site name and shown in full, and is never opened. A shop barcode is also passed along with \"price check\".")
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Phone actions", isOn: $model.extras.phoneActions).accessibilityIdentifier("extra_phone_actions")
      } footer: {
        Text("Done by the phone itself, with no model: \"set a timer for 10 minutes\", \"set an alarm for 7 am\", \"remind me to stretch at 3 pm\", \"add dentist to my calendar tomorrow at 2 pm\", \"navigate to the library\", \"where am I\". \"Call Sam\" and \"text Sam saying on my way\" only prepare the call or message: nothing happens until you tap on this screen. iOS asks for each permission the first time.")
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Interrupt", isOn: $model.extras.interrupt).accessibilityIdentifier("extra_interrupt")
      } footer: {
        Text("While Sidekick is talking, the Stop and listen button, a capture-button press or a double tap on the touchpad stops it at once and listens for your next command. The button and touchpad need the Inputs switch in Controls.")
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Offline copy on this phone", isOn: $model.extras.phoneCopy).accessibilityIdentifier("extra_phone_copy")
        if model.extras.phoneCopy, !model.phoneCopyNote.isEmpty {
          Text(model.phoneCopyNote).font(.footnote).foregroundStyle(.secondary)
            .accessibilityIdentifier("phone_copy_note")
        }
      } footer: {
        Text("Keeps an encrypted copy of where your things are, your open reminders and your shopping list, so \"where are my keys\" still works when the PC can't be reached. Turning this off deletes the copy and its key.")
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Direct mode", isOn: directMode).accessibilityIdentifier("extra_direct_mode")
        if model.extras.directMode {
          SecureField(DirectMode.key == nil ? "Separate, low-limit API key" : "Key saved. Paste a new one to replace it", text: $keyText)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .accessibilityIdentifier("direct_key_field")
          Button("Save key") {
            DirectMode.key = keyText
            keyText = ""
            keyNote = DirectMode.key == nil ? "No key saved." : "Key saved in the Keychain on this phone."
          }
          .disabled(keyText.trimmingCharacters(in: .whitespaces).isEmpty)
          if DirectMode.key != nil {
            Button("Delete the key", role: .destructive) {
              DirectMode.key = nil
              keyNote = "Key deleted."
            }
          }
          Stepper(
            String(format: "Daily limit: $%.2f", cap), value: $cap, in: 0.05...2.0, step: 0.05
          )
          .onChange(of: cap) { _, value in DirectMode.dailyCap = value }
          LabeledContent("Spent today", value: DisplayNames.money(model.directSpent))
          if !keyNote.isEmpty { Text(keyNote).font(.footnote).foregroundStyle(.secondary) }
        }
      } footer: {
        Text("When the PC can't be reached, the phone asks Claude itself with its own key. Questions only, nothing is saved. Read the trade-off before turning it on.")
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        LabeledContent("Translator", value: onOff(model.backendStatus?.features?.translator))
        LabeledContent("Cheapest route first", value: onOff(model.backendStatus?.features?.cost_routing))
        PCSetupRow(switches: ["SIDEKICK_TRANSLATOR=1", "SIDEKICK_COST_ROUTING=1"])
      } header: {
        Text("Switched on the PC")
      }
      .listRowBackground(Theme.Palette.surface)
    }
    .themedList()
    .navigationTitle("New features")
    .themedNavigationBar()
    .sheet(isPresented: $showTradeOff) {
      NavigationStack {
        ScrollView {
          Text(DirectMode.tradeOff).padding()
        }
        .navigationTitle("Before you turn on direct mode")
        .themedNavigationBar()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) {
            Button("Cancel") { showTradeOff = false }
          }
          ToolbarItem(placement: .confirmationAction) {
            Button("Turn on") {
              model.extras.directMode = true
              showTradeOff = false
            }
            .accessibilityIdentifier("direct_mode_confirm")
          }
        }
      }
    }
  }

  private func onOff(_ value: Bool?) -> String {
    guard let value else { return "unknown" }
    return value ? "on" : "off"
  }
}
