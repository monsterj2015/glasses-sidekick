import SwiftUI

/// Settings > Brain 2.0: one section per feature, each with its switch and what it does.
struct BrainSettingsView: View {
  @EnvironmentObject private var model: AppModel
  @StateObject private var check = OfflineBrainCheck()

  var body: some View {
    Form {
      Section {
        Toggle("Offline brain", isOn: $model.brain.offlineBrain).accessibilityIdentifier("brain_offline")
        LabeledContent("Apple\u{2019}s model", value: model.offlineBrainState)
          .accessibilityIdentifier("offline_brain_state")
        Button("Try the offline questions") { Task { await check.run(model.offlineBrain) } }
          .disabled(check.running)
          .accessibilityIdentifier("offline_brain_check")
        if !check.result.isEmpty {
          Text(check.result).font(.footnote).foregroundStyle(Theme.Palette.text3)
            .accessibilityIdentifier("offline_brain_check_result")
        }
      } footer: {
        Text(
          "When the PC can't be reached, Apple's on-device model answers plain questions, on this phone only. Nothing leaves the phone and nothing is saved. It can't see a photo, so questions about what's in view, receipts and reminders still wait for the PC. Needs Apple Intelligence on iOS 26. \u{201C}Try the offline questions\u{201D} asks it twelve general-knowledge questions, each twice, and says how many it answered itself and whether any came out differently the second time; the PC's log gets the counts, not the answers."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Morning brief", isOn: $model.brain.morningBrief).accessibilityIdentifier("brain_morning_brief")
        LabeledContent("On the PC", value: onOff(model.backendStatus?.features?.morning_brief))
          .accessibilityIdentifier("morning_brief_pc")
        PCSetupRow(switches: ["SIDEKICK_MORNING_BRIEF=1"])
      } footer: {
        Text(
          "The first time the glasses go on between 5 AM and noon, Sidekick says what is due today, what comes next, the shopping list, yesterday's saves and the month's spend. Built on the PC from saved data; no model is called."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        LabeledContent("Think hard, on the PC", value: onOff(model.backendStatus?.features?.deep))
          .accessibilityIdentifier("deep_pc")
        if let status = model.backendStatus, status.features?.deep == true, let spent = status.deep_today_usd,
          let cap = status.deep_cap_usd
        {
          LabeledContent("Today", value: String(format: "$%.2f of $%.2f", spent, cap))
        }
        PCSetupRow(switches: ["SIDEKICK_DEEP=1"])
      } footer: {
        Text(
          "\u{201C}Sidekick, think hard about \u{2026}\u{201D} sends that one question to Claude Fable, the deep model. It says \u{201C}Thinking hard, this takes a bit\u{201D} first, and the answer's cost is on its card. Only that phrase reaches it, and it stops for the day at its own limit (75 cents by default). With it on, the nightly review runs on the deep model too, at the batch price."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        LabeledContent("Promises, on the PC", value: onOff(model.backendStatus?.features?.promises))
          .accessibilityIdentifier("promises_pc")
        LabeledContent("Story reminders, on the PC", value: onOff(model.backendStatus?.features?.stories))
          .accessibilityIdentifier("stories_pc")
        PCSetupRow(switches: ["SIDEKICK_PROMISES=1", "SIDEKICK_STORIES=1"])
      } footer: {
        Text(
          "When a note is saved (\u{201C}Sidekick, save that\u{201D}, \u{201C}remember that \u{2026}\u{201D}), the PC reads its words once for promises: who, what and by when. Each becomes a reminder on the Brain tab marked as a promise. \u{201C}I sent Priya the report\u{201D} or \u{201C}mark \u{2026} done\u{201D} closes one; \u{201C}what did I promise\u{201D} lists them. Sunday evening the PC counts the week's kept and missed promises and says so at the next command. Only the saved words are read; no audio exists on the PC. With story reminders on as well, each reminder also says when, and in what words, it was made (\u{201C}You said that today at 12:03 PM, to Priya: \u{2026}\u{201D}), on this tab and with the first finding of a heads-up."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Next time, at a place or a thing", isOn: $model.brain.triggers).accessibilityIdentifier("brain_triggers")
        LabeledContent("On the PC", value: onOff(model.backendStatus?.features?.triggers))
          .accessibilityIdentifier("triggers_pc")
        TriggerRows(watcher: model.triggerWatcher, location: model.triggerLocationWords)
        PCSetupRow(switches: ["SIDEKICK_TRIGGERS=1"])
      } footer: {
        Text(
          "\u{201C}Next time I'm at Costco, remind me to buy batteries.\u{201D} The PC keeps the reminder; this phone finds the place nearby with Apple Maps and has iOS watch a circle around it, so it speaks up when you arrive, also with the phone in your pocket. That needs Location set to Always, which iOS asks for when this is switched on. The PC is told only that the reminder fired, never where you are. \u{201C}Next time I see a bicycle \u{2026}\u{201D} is checked against what Apple's on-device classifier names in photos Sidekick takes anyway (kinds of things, never people). \u{201C}Next time I'm with Jake \u{2026}\u{201D} waits until you say \u{201C}I'm with Jake\u{201D}; no face is ever recognised."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Wait for a quiet moment", isOn: $model.brain.quietMoments).accessibilityIdentifier("brain_quiet")
      } footer: {
        Text(
          "Things Sidekick says without being asked (the morning brief, a review quiz) wait until nobody has spoken for 20 seconds, so they don't cut into a conversation; after 20 minutes they are said anyway. It goes by speech heard on this phone while listening is on; with the microphone off they are said at once. A \u{201C}next time\u{201D} reminder is urgent and never waits. Once the glasses' motion sensor works, a nudge will also wait for walking or standing still."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("Review quizzes", isOn: $model.brain.review).accessibilityIdentifier("brain_review")
        LabeledContent("On the PC", value: onOff(model.backendStatus?.features?.review))
          .accessibilityIdentifier("review_pc")
        PCSetupRow(switches: ["SIDEKICK_REVIEW=1"])
      } footer: {
        Text(
          "After saving something (\u{201C}remember that the gate code is 4412\u{201D}), say \u{201C}keep this\u{201D}. The PC turns it into one question and brings it back as a short spoken quiz: the question, six seconds to think, the answer. First the next day, then after 3, 7, 16, 35 and 90 days; \u{201C}I missed that one\u{201D} starts it over, \u{201C}stop quizzing me on that\u{201D} drops it, \u{201C}review me\u{201D} asks the next one now. At most three a day, and none in silent mode."
        )
      }
      .listRowBackground(Theme.Palette.surface)

      Section {
        Toggle("What left my phone", isOn: $model.brain.whatLeft).accessibilityIdentifier("brain_what_left")
      } footer: {
        Text(
          "Adds a card to the Status tab that counts what this phone sent and where: commands and photos to your PC, questions to Anthropic and requests to the weather service while the PC was off, place searches and \u{201C}where am I\u{201D} to Apple. Counts and sizes only, for today and the last seven days; switching it off clears them. Audio is not on the list because it never leaves the phone."
        )
      }
      .listRowBackground(Theme.Palette.surface)
    }
    .themedList()
    .navigationTitle("Brain 2.0")
    .themedNavigationBar()
    .onAppear { model.refreshOfflineBrainState() }
  }

  /// The two rows that change by themselves: redrawn when the watcher's list does.
  private struct TriggerRows: View {
    @ObservedObject var watcher: TriggerWatcher
    let location: String

    var body: some View {
      LabeledContent("Location", value: location).accessibilityIdentifier("triggers_location")
      LabeledContent("Waiting", value: "\(watcher.list.count)").accessibilityIdentifier("triggers_waiting")
    }
  }

  private func onOff(_ value: Bool?) -> String {
    guard let value else { return "unknown" }
    return value ? "on" : "off"
  }
}
