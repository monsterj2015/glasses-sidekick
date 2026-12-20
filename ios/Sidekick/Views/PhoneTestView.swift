import SwiftUI

/// Status > Phone test: the round's steps from the PC, each with Pass / Fail and a note.
struct PhoneTestView: View {
  @EnvironmentObject private var model: AppModel
  @StateObject private var test = PhoneTest()
  @FocusState private var editing: Int?

  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        if let plan = test.plan {
          Text(plan.round).font(.headline).foregroundStyle(Theme.Palette.text)
          Text(test.summary).font(.footnote).foregroundStyle(Theme.Palette.text3)
            .accessibilityIdentifier("phone_test_summary")
          Text("When something is off, add a note, before or after tapping Pass or Fail.")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
          if plan.steps.isEmpty {
            Text("No steps yet: the PC's PHONE_TEST.md has none.").foregroundStyle(Theme.Palette.text3)
          }
          ForEach(plan.steps) { step in stepCard(step) }
        } else if let problem = test.problem {
          Text(problem).foregroundStyle(Theme.Palette.warn)
        } else {
          ProgressView()
        }
      }
      .padding(16)
    }
    .background(Theme.Palette.void.ignoresSafeArea())
    // Leaving a note field (another field, a button, or the screen) sends a note typed late.
    .onChange(of: editing) { left, _ in if let left { test.noteDone(left) } }
    .onDisappear { if let step = editing { test.noteDone(step) } }
    .navigationTitle("Phone test")
    .themedNavigationBar()
    .task {
      guard let client = model.client else { return await test.load { throw URLError(.cannotConnectToHost) } }
      await test.load({ try await client.phoneTest() }, send: { try await client.sendLogs($0) })
    }
  }

  private func stepCard(_ step: PhoneTestPlan.Step) -> some View {
    GlassCard {
      VStack(alignment: .leading, spacing: 8) {
        Text("\(step.n). \(step.text)").font(.subheadline).foregroundStyle(Theme.Palette.text)
          .fixedSize(horizontal: false, vertical: true)
        // The note goes with the next Pass or Fail, or on its own once typed after one.
        TextField("Note (optional)", text: Binding(get: { test.notes[step.n] ?? "" }, set: { test.notes[step.n] = $0 }))
          .fieldTextSize()
          .textFieldStyle(.roundedBorder)
          .focused($editing, equals: step.n)
          .onSubmit { test.noteDone(step.n) }
          .accessibilityIdentifier("phone_test_note_\(step.n)")
        HStack(spacing: 8) {
          choice(step.n, .pass, "Pass", Theme.Palette.ok)
          choice(step.n, .fail, "Fail", Theme.Palette.bad)
        }
        if test.waiting.contains(step.n) {
          Label("Waiting to reach the PC; it is kept and sent again.", systemImage: "clock.arrow.circlepath")
            .font(.footnote).foregroundStyle(Theme.Palette.warn)
            .accessibilityIdentifier("phone_test_waiting_\(step.n)")
        } else if test.answers[step.n] != nil {
          Label("On the PC", systemImage: "checkmark.circle")
            .font(.footnote).foregroundStyle(Theme.Palette.text3)
            .accessibilityIdentifier("phone_test_sent_\(step.n)")
        }
      }
    }
  }

  private func choice(_ step: Int, _ answer: PhoneTest.Answer, _ title: String, _ color: Color) -> some View {
    let chosen = test.answers[step] == answer
    return Button {
      test.answer(step, answer)
    } label: {
      Text(title).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 40)
        .foregroundStyle(chosen ? Theme.Palette.accentInk : color)
        .background(
          chosen ? color : Theme.Palette.raised,
          in: RoundedRectangle(cornerRadius: Theme.Radius.s, style: .continuous))
    }
    .buttonStyle(.plain)
    .accessibilityIdentifier("phone_test_\(answer.rawValue)_\(step)")
    .accessibilityAddTraits(chosen ? .isSelected : [])
  }
}
