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
          .contentTransition(.symbolEffect(.replace))
        VStack(alignment: .leading, spacing: 2) {
          Text(reminder.text)
            .font(.callout.weight(.medium))
            .foregroundStyle(reminder.done ? Theme.Palette.text3 : Theme.Palette.text)
            .strikethrough(reminder.done)
            .multilineTextAlignment(.leading)
          if let why = reminder.why, !why.isEmpty, !reminder.done {
            Text(why).font(.footnote).foregroundStyle(Theme.Palette.text2)
              .multilineTextAlignment(.leading)
              .accessibilityIdentifier("reminder_why")
          }
          if let due = BrainReminders.dueLine(reminder) {
            Text(due.text).font(.footnote).foregroundStyle(due.warn ? Theme.Palette.warn : Theme.Palette.text3)
              .accessibilityIdentifier("reminder_due")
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
      .animation(Theme.Motion.unlessReduced(Theme.Motion.tick), value: reminder.done)
    }
    .buttonStyle(.plain)
    .disabled(disabled)
    .accessibilityLabel(
      [reminder.text, reminder.why, BrainReminders.dueLine(reminder)?.text].compactMap { $0 }.filter { !$0.isEmpty }
        .joined(separator: ", "))
    .accessibilityValue(reminder.done ? "done" : "open")
    .accessibilityHint(reminder.done ? "Double tap to put it back" : "Double tap to mark it done")
  }
}
