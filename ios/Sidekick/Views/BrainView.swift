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

  func load(_ client: BackendClient?, search: String, everything: Bool = false) async {
    guard let client else {
      error = "The backend isn't set up yet."
      return
    }
    loading = timeline == nil
    defer { loading = false }
    do {
      async let days = client.timeline(search: search, everything: everything)
      async let list = client.reminders()
      let (newTimeline, newReminders) = try await (days, list)
      timeline = newTimeline
      reminders = newReminders
      loadedAt = Date()
      stale = false
      error = nil
    } catch {
      // Typing another letter cancels the load in flight. That is not the PC being offline.
      if Task.isCancelled { return }
      stale = timeline != nil
      self.error = error.localizedDescription
    }
  }

  /// "Forget this": deletes one saved thing on the PC. True when it is gone.
  func forget(_ client: BackendClient?, _ item: BrainTimeline.Item) async -> Bool {
    guard let client else { return false }
    do {
      // A row can stand for several saves of the same thing; all of them go.
      for id in item.allIDs {
        do {
          try await client.forget(id)
        } catch let error where ThumbCache.isGone(error) {
          // Already gone, for instance from a try that was cut off half-way. That is the goal.
        }
        ThumbCache.shared.forget(id)
      }
      return true
    } catch {
      self.error = error.localizedDescription
      return false
    }
  }

  /// True when the PC took the change.
  @discardableResult
  func setDone(_ client: BackendClient?, _ reminder: BrainReminders.Reminder, _ done: Bool) async -> Bool {
    guard let client else { return false }
    do {
      reminders = try await client.setReminder(reminder.id, done: done)
      notice = nil
      return true
    } catch {
      notice = "Couldn\u{2019}t change that reminder. Is your PC reachable?"
      return false
    }
  }

  /// A short line about something that just failed, shown above the list.
  @Published var notice: String?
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
  /// Off: only what was really saved. On: every command, including the ones that saved nothing.
  @State private var everything = false

  enum Part: Hashable { case timeline, reminders }

  private var openCount: Int { store.reminders?.open.count ?? 0 }

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(spacing: 10) {
          searchField
          ThemedSegments(
            options: [
              (Part.timeline, "Timeline"),
              (Part.reminders, openCount > 0 ? "Reminders (\(openCount))" : "Reminders"),
            ], selection: $showing
          )
          if store.stale { staleStrip }
          if let undo = justDone { undoRow(undo) }
          if let notice = store.notice {
            Label(notice, systemImage: "exclamationmark.triangle")
              .font(.footnote).foregroundStyle(Theme.Palette.warn)
              .frame(maxWidth: .infinity, alignment: .leading)
              .padding(.horizontal, 4)
          }
          content
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 40)
      }
      .scrollDismissesKeyboard(.interactively)
      .background(Theme.Palette.void.ignoresSafeArea())
      .refreshable { await store.load(model.backend, search: search, everything: everything) }
      .screenHeader("Brain") {}
      .tabBarFade()
      // Loads when the tab opens, and again a moment after the search words stop changing.
      .task(id: "\(everything)|\(search)") {
        if !search.isEmpty { try? await Task.sleep(nanoseconds: 350_000_000) }
        guard !Task.isCancelled else { return }
        await store.load(model.backend, search: search, everything: everything)
      }
      .sheet(item: $opened) { item in
        BrainDetail(item: item) {
          let forgotten = await store.forget(model.backend, item)
          if forgotten { model.forgetLocally(item.allIDs) }
          // Reload either way: after a failure part-way, the list shows what is really left.
          await store.load(model.backend, search: search, everything: everything)
          return forgotten
        }
      }
      .sensoryFeedback(.selection, trigger: showing)
      .onChange(of: showing) { _, _ in justDone = nil }
      // "Undo" is offered for a few seconds, then goes.
      .task(id: justDone?.id) {
        guard justDone != nil else { return }
        try? await Task.sleep(nanoseconds: 6_000_000_000)
        if !Task.isCancelled { justDone = nil }
      }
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
          actionTitle: "Try again", action: { Task { await store.load(model.backend, search: search, everything: everything) } }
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
        headsUp(store.reminders?.headsUp ?? [])
        WeekStrip(week: timeline.week, total: timeline.savedThisWeek)
        filterRow
        if timeline.isEmpty {
          emptyState
        } else {
          ForEach(timeline.days) { day in
            HStack {
              Text(day.label).font(Theme.Font.label).foregroundStyle(Theme.Palette.text2)
              Spacer()
              if day.savedCount > 0 {
                Text("\(day.savedCount) saved").font(.footnote).foregroundStyle(Theme.Palette.text3)
              }
            }
            .padding(.horizontal, 4)
            .padding(.top, 8)
            ForEach(day.items) { item in row(item) }
          }
        }
      }
    }
  }

  /// "Saved" shows what was kept. "All activity" adds the commands that kept nothing.
  private var filterRow: some View {
    HStack(spacing: 8) {
      ForEach([false, true], id: \.self) { all in
        Button {
          everything = all
        } label: {
          Text(all ? "All activity" : "Saved")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(everything == all ? Theme.Palette.accent : Theme.Palette.text2)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(Theme.Palette.surface, in: Capsule())
            .overlay {
              Capsule().strokeBorder(everything == all ? Theme.Palette.accent : Theme.Palette.hairline)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(everything == all ? [.isSelected] : [])
        .accessibilityIdentifier(all ? "brain_all_activity" : "brain_saved_only")
      }
      Spacer()
    }
  }

  private func row(_ item: BrainTimeline.Item) -> some View {
    let saved = item.isSaved
    return Button {
      opened = item
    } label: {
      GlassCard(padding: 12) {
        HStack(alignment: .center, spacing: 12) {
          Image(systemName: ModeTag.symbol(for: item.mode))
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(saved ? Theme.Palette.accent : Theme.Palette.text3)
            .frame(width: 32, height: 32)
            .background(Theme.Palette.raised, in: Circle())
          VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
              Text(item.headline)
                .font(saved ? .headline : .subheadline)
                .foregroundStyle(saved ? Theme.Palette.text : Theme.Palette.text2)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
              if let times = item.repeats, times > 1 {
                Text("\u{00D7}\(times)")
                  .font(.caption.weight(.semibold))
                  .foregroundStyle(Theme.Palette.text2)
                  .padding(.horizontal, 6)
                  .padding(.vertical, 2)
                  .background(Theme.Palette.raised, in: Capsule())
                  .accessibilityLabel("saved \(times) times")
              }
            }
            Text(BrainView.subtitle(item)).font(.footnote).foregroundStyle(Theme.Palette.text3).lineLimit(2)
              .multilineTextAlignment(.leading)
          }
          Spacer(minLength: 0)
          if item.has_image {
            CaptureThumb(id: item.id, symbol: ModeTag.symbol(for: item.mode))
          }
        }
      }
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("brain_item_\(item.mode)")
  }

  /// "Receipt · “log this receipt” · 2:14 PM"
  nonisolated static func subtitle(_ item: BrainTimeline.Item) -> String {
    item.detail.isEmpty ? item.time : "\(item.detail) \u{00B7} \(item.time)"
  }

  /// What the nightly review found. Always shown, so it is clear whether there is anything.
  private func headsUp(_ found: [BrainReminders.Reminder]) -> some View {
    GlassCard(tint: found.isEmpty ? nil : Theme.Palette.accent) {
      VStack(alignment: .leading, spacing: 4) {
        Label("You might have missed", systemImage: "sparkle")
          .font(.headline)
          .foregroundStyle(found.isEmpty ? Theme.Palette.text2 : Theme.Palette.text)
        if found.isEmpty {
          Text(BrainView.reviewLine(store.reminders?.reviewed))
            .font(.subheadline)
            .foregroundStyle(Theme.Palette.text3)
        } else {
          ForEach(found.prefix(3)) { reminder in reminderRow(reminder) }
          if found.count > 3 {
            Button("See all \(found.count)") { showing = .reminders }
              .font(.subheadline.weight(.semibold))
              .frame(minHeight: 44)
          }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
    }
    .accessibilityIdentifier("brain_heads_up")
  }

  nonisolated static func reviewLine(_ reviewed: String?) -> String {
    if let reviewed { return "Nothing new. The nightly review last ran \(reviewed)." }
    return "Nothing yet. The nightly review runs overnight while your PC is on."
  }

  private var emptyState: some View {
    VStack(spacing: 10) {
      Image(systemName: "brain")
        .font(.system(size: 26))
        .foregroundStyle(Theme.Palette.text2)
        .frame(width: 64, height: 64)
        .background(Theme.Palette.raised, in: Circle())
      Text(everything ? "Nothing yet." : "Nothing saved yet.").font(.headline).foregroundStyle(Theme.Palette.text)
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
      Task {
        let changed = await store.setDone(model.backend, reminder, !reminder.done)
        justDone = changed && !reminder.done ? reminder : nil
      }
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
    // While another command is being answered a new one would be dropped; keep the words.
    guard !text.isEmpty, !model.busy else { return }
    newReminder = ""
    Task {
      await model.send("remind me \(text)", photo: false)
      await store.load(model.backend, search: search, everything: everything)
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
              ZStack {
                if day.count == 0 {
                  Circle().fill(Theme.Palette.outline.opacity(0.55)).frame(width: 5, height: 5)
                } else {
                  Text("\(day.count)")
                    .font(.subheadline.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(day.count >= 4 ? Theme.Palette.accentInk : Theme.Palette.text)
                }
              }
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
            .accessibilityLabel("\(DayStats.shortDate(day.date)), \(day.count == 0 ? "nothing" : "\(day.count)") saved")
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
  /// Deletes the item on the PC. True when it is gone.
  let forget: () async -> Bool
  @State private var photo: UIImage?
  @State private var photoGone = false
  @State private var photoFailed = false
  @State private var asking = false
  @State private var forgetting = false
  @State private var failed = false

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
            } else if photoFailed {
              Text("Couldn\u{2019}t load the photo right now.")
                .font(.footnote).foregroundStyle(Theme.Palette.text3)
            } else {
              ProgressView().frame(maxWidth: .infinity, minHeight: 120)
            }
          }
          Text(item.headline).font(.title3.weight(.semibold)).foregroundStyle(Theme.Palette.text)
          Text(Linkified.text(item.display)).foregroundStyle(Theme.Palette.text2).tint(Theme.Palette.accent)
          Text(BrainView.subtitle(item)).font(.footnote).foregroundStyle(Theme.Palette.text3)
          Button(role: .destructive) {
            asking = true
          } label: {
            Label(forgetting ? "Forgetting\u{2026}" : "Forget this", systemImage: "trash")
              .frame(maxWidth: .infinity, minHeight: 48)
              .background(Theme.Palette.surface, in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
          }
          .tint(Theme.Palette.bad)
          .disabled(forgetting)
          .padding(.top, 8)
          .accessibilityIdentifier("brain_forget")
          if failed {
            Text("Couldn\u{2019}t forget it. Is your PC reachable?").font(.footnote).foregroundStyle(Theme.Palette.bad)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
      }
      .background(Theme.Palette.void.ignoresSafeArea())
      .navigationTitle(item.kind ?? item.mode.capitalized)
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
      }
      .confirmationDialog(
        item.allIDs.count > 1
          ? "Forget this? All \(item.allIDs.count) copies, with their photos, are deleted from your PC."
          : "Forget this? Its photo and everything saved from it are deleted from your PC.", isPresented: $asking,
        titleVisibility: .visible
      ) {
        Button("Forget", role: .destructive) {
          forgetting = true
          Task {
            if await forget() { dismiss() } else { failed = true }
            forgetting = false
          }
        }
        .accessibilityIdentifier("brain_forget_confirm")
        Button("Keep", role: .cancel) {}
      }
      .task {
        guard item.has_image, photo == nil else { return }
        switch await ThumbCache.fetch(item.id, with: model.backend) {
        case .photo(let data):
          if let image = UIImage(data: data) { photo = image } else { photoGone = true }
        case .gone: photoGone = true
        case .failed: photoFailed = true
        }
      }
    }
    .preferredColorScheme(.dark)
  }
}
