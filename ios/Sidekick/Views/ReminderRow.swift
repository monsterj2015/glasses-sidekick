import SwiftUI

/// One reminder on the Brain tab: a tick box, the words, when it is due, and for a promise the
/// commitment catcher caught, whom it was made to. Tapping ticks it or puts it back.
struct ReminderRow: View {
  let reminder: BrainReminders.Reminder
  /// True while the PC can't be reached: ticking is a change on the PC, so it waits.
  let disabled: Bool
  let tap: () -> Void

  var body: some View {
    Button(action: tap) {
      HStack(alignment: .top, spacing: 10) {
        Image(systemName: reminder.done ? "checkmark.square.fill" : "square")
          .font(.system(size: 20))
          .foregroundStyle(reminder.done ? Theme.Palette.accent : Theme.Palette.outline)
        VStack(alignment: .leading, spacing: 2) {
          Text(reminder.text)
            .font(.callout.weight(.medium))
            .foregroundStyle(reminder.done ? Theme.Palette.text3 : Theme.Palette.text)
            .strikethrough(reminder.done)
            .multilineTextAlignment(.leading)
          if let due = reminder.due_words, !reminder.done {
            let soon = (reminder.days_left ?? 99) <= 3
            Text("Due \(due)").font(.footnote).foregroundStyle(soon ? Theme.Palette.warn : Theme.Palette.text3)
          }
          if let promise = reminder.promiseLabel {
            Text(promise).font(.footnote).foregroundStyle(Theme.Palette.text3)
              .accessibilityIdentifier("reminder_promise")
          }
          if let trigger = reminder.trigger, !trigger.isEmpty {
            Text(trigger).font(.footnote).foregroundStyle(Theme.Palette.text3)
              .accessibilityIdentifier("reminder_trigger")
          }
          if let story = reminder.story, !story.isEmpty {
            Text(story).font(.footnote).foregroundStyle(Theme.Palette.text3)
              .multilineTextAlignment(.leading)
              .accessibilityIdentifier("reminder_story")
          }
        }
        Spacer(minLength: 0)
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .accessibilityLabel("\(reminder.text)\(reminder.due_words.map { ", due \($0)" } ?? "")")
    .accessibilityValue(reminder.done ? "done" : "open")
    .accessibilityHint(reminder.done ? "Double tap to put it back" : "Double tap to mark it done")
  }
}
