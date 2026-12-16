import SwiftUI

/// Loads what the Brain tab shows from the PC and keeps the last good copy, so the tab still
/// has something to show when the PC cannot be reached.
@MainActor
final class BrainStore: ObservableObject {
  @Published private(set) var timeline: BrainTimeline?
  @Published private(set) var reminders: BrainReminders?
  @Published private(set) var error: String?
  @Published private(set) var loading = false
  @Published private(set) var loadedAt: Date?
  /// True when the last try failed and what is shown is an earlier copy.
  @Published private(set) var stale = false

  func load(_ client: BackendClient?, search: String) async {
    guard let client else {
      error = "The backend isn't set up yet."
      return
    }
    loading = timeline == nil
    defer { loading = false }
    do {
      async let days = client.timeline(search: search)
      async let list = client.reminders()
      let (newTimeline, newReminders) = try await (days, list)
      timeline = newTimeline
      reminders = newReminders
      loadedAt = Date()
      stale = false
      error = nil
    } catch {
      stale = timeline != nil
      self.error = error.localizedDescription
    }
  }

  func setDone(_ client: BackendClient?, _ reminder: BrainReminders.Reminder, _ done: Bool) async {
    guard let client else { return }
    do {
      reminders = try await client.setReminder(reminder.id, done: done)
    } catch {
      self.error = error.localizedDescription
    }
  }
}

/// The second brain: what the nightly review found, the things saved on purpose by day, the
/// reminders, and search over all of it.
struct BrainView: View {
  @EnvironmentObject private var model: AppModel
  @StateObject private var store = BrainStore()
  @State private var search = ""
  @State private var showing = Part.timeline
  @State private var opened: BrainTimeline.Item?
  @State private var newReminder = ""
  @State private var justDone: BrainReminders.Reminder?
  @State private var showDone = false

  enum Part: Hashable { case timeline, reminders }

  private var openCount: Int { store.reminders?.open.count ?? 0 }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 10) {
          searchField
          Picker("Show", selection: $showing) {
            Text("Timeline").tag(Part.timeline)
            Text(openCount > 0 ? "Reminders (\(openCount))" : "Reminders").tag(Part.reminders)
          }
          .pickerStyle(.segmented)
          .accessibilityIdentifier("brain_part")
          if store.stale { staleStrip }
          if let undo = justDone { undoRow(undo) }
          content
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 40)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Theme.Palette.void.ignoresSafeArea())
      .refreshable { await store.load(model.backend, search: search) }
      .screenHeader("Brain") {}
      .tabBarFade()
      // Loads when the tab opens, and again a moment after the search words stop changing.
      .task(id: search) {
        if !search.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
        guard !Task.isCancelled else { return }
        await store.load(model.backend, search: search)
      }
      .sheet(item: $opened) { item in BrainDetail(item: item) }
      .sensoryFeedback(.selection, trigger: showing)
    }
  }

  private var searchField: some View {
    HStack(spacing: 8) {
      Image(systemName: "magnifyingglass").foregroundStyle(Theme.Palette.text3)
      TextField("Search what you saved", text: $search)
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .foregroundStyle(Theme.Palette.text)
        .accessibilityIdentifier("brain_search")
      if !search.isEmpty {
        Button {
          search = ""
        } label: {
          Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.Palette.text3)
        }
        .accessibilityLabel("Clear search")
      }
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 44)
    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous).strokeBorder(Theme.Palette.hairline)
    }
  }

  private var staleStrip: some View {
    let at = store.loadedAt.map { $0.formatted(date: .omitted, time: .shortened) } ?? "earlier"
    return Label("Offline. Showing what was loaded at \(at).", systemImage: "icloud.slash")
      .font(.footnote)
      .foregroundStyle(Theme.Palette.warn)
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, 4)
  }

  private func undoRow(_ reminder: BrainReminders.Reminder) -> some View {
    HStack {
      Text("Done: \(reminder.text)").lineLimit(1).foregroundStyle(Theme.Palette.text2)
      Spacer()
      Button("Undo") {
        justDone = nil
        Task { await store.setDone(model.backend, reminder, false) }
      }
      .font(.subheadline.weight(.semibold))
      .frame(minHeight: 44)
    }
    .font(.subheadline)
    .padding(.horizontal, 4)
  }

  @ViewBuilder private var content: some View {
    if store.timeline == nil {
      if store.loading || store.error == nil {
        ProgressView().tint(Theme.Palette.text3).frame(maxWidth: .infinity, minHeight: 160)
      } else {
        Banner(
          symbol: "exclamationmark.triangle", tint: Theme.Palette.bad, message: store.error ?? "",
          actionTitle: "Try again", action: { Task { await store.load(model.backend, search: search) } }
        ) {
          Text("Couldn\u{2019}t load your timeline.")
        }
      }
    } else if showing == .reminders {
      remindersPart
    } else {
      timelinePart
    }
  }

  // MARK: Timeline

  @ViewBuilder private var timelinePart: some View {
    if let timeline = store.timeline {
      if !search.isEmpty {
        if timeline.isEmpty {
          Text("Nothing matches \u{201C}\(search)\u{201D}.")
            .foregroundStyle(Theme.Palette.text2)
            .frame(maxWidth: .infinity, minHeight: 120)
        } else {
          ForEach(timeline.days.flatMap(\.items)) { item in row(item) }
        }
      } else {
        if let found = store.reminders?.headsUp, !found.isEmpty { headsUp(found) }
        if timeline.isEmpty {
          emptyState
        } else {
          WeekStrip(week: timeline.week, total: timeline.savedThisWeek)
          ForEach(timeline.days) { day in
            HStack {
              Text(day.label).font(Theme.Font.label).foregroundStyle(Theme.Palette.text2)
              Spacer()
              Text("\(day.items.count) saved").font(.footnote).foregroundStyle(Theme.Palette.text3)
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            ForEach(day.items) { item in row(item) }
          }
        }
      }
    }
  }

  private func row(_ item: BrainTimeline.Item) -> some View {
    Button {
      opened = item
    } label: {
      GlassCard(padding: 12) {
        HStack(alignment: .top, spacing: 12) {
          Image(systemName: ModeTag.symbol(for: item.mode))
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(Theme.Palette.accent)
            .frame(width: 32, height: 32)
            .background(Theme.Palette.raised, in: Circle())
          VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline) {
              Text(item.headline).font(.headline).foregroundStyle(Theme.Palette.text).lineLimit(2)
              Spacer(minLength: 8)
              Text(item.time).font(.footnote).foregroundStyle(Theme.Palette.text3)
            }
            if !item.detail.isEmpty {
              Text(item.detail).font(.subheadline).foregroundStyle(Theme.Palette.text2).lineLimit(2)
            }
          }
          if item.has_image {
            Image(systemName: "photo").foregroundStyle(Theme.Palette.text3)
              .accessibilityLabel("Has a photo")
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("brain_item_\(item.mode)")
  }

  private func headsUp(_ found: [BrainReminders.Reminder]) -> some View {
    GlassCard(tint: Theme.Palette.accent) {
      VStack(alignment: .leading, spacing: 4) {
        HStack {
          Label("You might have missed", systemImage: "sparkle").font(.headline).foregroundStyle(Theme.Palette.text)
          Spacer()
          Text("From the nightly review").font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
        ForEach(found.prefix(3)) { reminder in reminderRow(reminder) }
        if found.count > 3 {
          Button("See all \(found.count)") { showing = .reminders }
            .font(.subheadline.weight(.semibold))
            .frame(minHeight: 44)
        }
      }
    }
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "brain")
        .font(.system(size: 26))
        .foregroundStyle(Theme.Palette.text2)
        .frame(width: 64, height: 64)
        .background(Theme.Palette.raised, in: Circle())
      Text("Nothing saved yet.").font(.headline).foregroundStyle(Theme.Palette.text)
      Text("Receipts, notes, spots and reminders you save on purpose show up here.")
        .font(.subheadline).foregroundStyle(Theme.Palette.text2).multilineTextAlignment(.center)
      Button("Log a receipt") { model.startCommand("log this receipt") }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: 44)
        .accessibilityIdentifier("brain_log_receipt")
    }
    .frame(maxWidth: .infinity)
    .padding(.vertical, 32)
  }

  // MARK: Reminders

  @ViewBuilder private var remindersPart: some View {
    HStack(spacing: 8) {
      Image(systemName: "plus").foregroundStyle(Theme.Palette.accent)
      TextField("Remind me about\u{2026}", text: $newReminder)
        .submitLabel(.done)
        .foregroundStyle(Theme.Palette.text)
        .onSubmit(addReminder)
        .accessibilityIdentifier("brain_new_reminder")
    }
    .padding(.horizontal, 12)
    .frame(minHeight: 48)
    .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
    if let reminders = store.reminders {
      if reminders.open.isEmpty {
        Text("No open reminders.").foregroundStyle(Theme.Palette.text2).frame(maxWidth: .infinity, minHeight: 80)
      }
      ForEach(BrainReminders.Group.allCases, id: \.self) { group in
        let rows = reminders.open(in: group)
        if !rows.isEmpty {
          SectionLabel(group.rawValue)
          GlassCard(padding: 12) {
            VStack(spacing: 0) { ForEach(rows) { reminder in reminderRow(reminder) } }
          }
        }
      }
      if !reminders.done.isEmpty {
        GlassCard(padding: 12) {
          DisclosureGroup("Done (\(reminders.done.count))", isExpanded: $showDone) {
            VStack(spacing: 0) { ForEach(reminders.done) { reminder in reminderRow(reminder) } }
          }
          .foregroundStyle(Theme.Palette.text2)
        }
      }
    }
  }

  private func reminderRow(_ reminder: BrainReminders.Reminder) -> some View {
    Button {
      // Ticking is a change on the PC, so it waits until the PC can be reached.
      guard !store.stale else { return }
      justDone = reminder.done ? nil : reminder
      Task { await store.setDone(model.backend, reminder, !reminder.done) }
    } label: {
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
        }
        Spacer(minLength: 0)
      }
      .frame(minHeight: 44)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .disabled(store.stale)
    .accessibilityLabel("\(reminder.text)\(reminder.due_words.map { ", due \($0)" } ?? "")")
    .accessibilityValue(reminder.done ? "done" : "open")
    .accessibilityHint(reminder.done ? "Double tap to put it back" : "Double tap to mark it done")
  }

  private func addReminder() {
    let text = newReminder.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { return }
    newReminder = ""
    Task {
      await model.send("remind me \(text)", photo: false)
      await store.load(model.backend, search: search)
    }
  }
}

/// The last seven days, one cell a day, with how much was saved on each.
struct WeekStrip: View {
  let week: [BrainTimeline.WeekDay]
  let total: Int

  var body: some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("This week").font(Theme.Font.label).foregroundStyle(Theme.Palette.text3)
          Spacer()
          Text("\(total) saved").font(.footnote).foregroundStyle(Theme.Palette.text2)
        }
        HStack(spacing: 6) {
          ForEach(Array(week.enumerated()), id: \.element.id) { index, day in
            VStack(spacing: 4) {
              Text(day.letter).font(.caption2).foregroundStyle(Theme.Palette.text3)
              Text("\(day.count)")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(
                  day.count == 0 ? Theme.Palette.text3 : (day.count >= 4 ? Theme.Palette.accentInk : Theme.Palette.text)
                )
                .frame(maxWidth: .infinity, minHeight: 36)
                .background {
                  RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.Palette.raised)
                  RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Theme.Palette.accent.opacity(WeekTint.level(day.count)))
                }
                .overlay {
                  // Today is ringed.
                  if index == week.count - 1 {
                    RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.Palette.text, lineWidth: 1.5)
                  }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(DayStats.shortDate(day.date)), \(day.count) saved")
          }
        }
      }
    }
  }
}

/// One saved thing in full: its photo, if it has one, and everything that was read from it.
struct BrainDetail: View {
  @EnvironmentObject private var model: AppModel
  @Environment(\.dismiss) private var dismiss
  let item: BrainTimeline.Item
  @State private var photo: UIImage?
  @State private var photoGone = false

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 12) {
          if item.has_image {
            if let photo {
              Image(uiImage: photo).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
                .accessibilityLabel("The photo saved with this")
            } else if photoGone {
              Text("The photo is gone, but here\u{2019}s what I saved.")
                .font(.footnote).foregroundStyle(Theme.Palette.text3)
            } else {
              ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
          }
          Text(item.headline).font(.title3.weight(.semibold)).foregroundStyle(Theme.Palette.text)
          Text(Linkified.text(item.display)).foregroundStyle(Theme.Palette.text2).tint(Theme.Palette.accent)
          Text("To delete it, say \u{201C}Sidekick, forget that\u{201D} right after saving, or use the dashboard on your PC.")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
      }
      .background(Theme.Palette.void.ignoresSafeArea())
      .navigationTitle(item.mode.prefix(1).uppercased() + item.mode.dropFirst())
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .task {
        guard item.has_image, photo == nil else { return }
        if let data = try? await model.backend?.captureImage(item.id), let image = UIImage(data: data) {
          photo = image
        } else {
          photoGone = true
        }
      }
    }
    .preferredColorScheme(.dark)
  }
}
