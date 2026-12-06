//
//  HabitsPage.swift
//  Habits
//
//  The habits themselves: adding one, and each one's colour and weekly
//  target.
//

import NucleantUI

@View
struct HabitsPage {
    let tracker: Tracker

    /// What is typed so far. It is this page's own state, and the tab view
    /// keeps the page while another tab is shown: a name half typed is
    /// still here on the way back.
    @State private var newName = ""

    var body: some View {
        PageLayout("Habits", subtitle: "\(tracker.habits.count) habits") {
            HStack(spacing: 10) {
                TextField("New habit", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { add() }
                Button("Add") { add() }
                    .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            ForEach(tracker.habits) { habit in
                HabitEditor(tracker: tracker, habit: habit)
            }
        }
    }

    private func add() {
        tracker.add(named: newName)
        newName = ""
    }
}

/// One habit's settings.
@View
struct HabitEditor {
    let tracker: Tracker
    let habit: Habit

    var body: some View {
        let tracker = self.tracker
        let id = habit.id
        Card {
            HStack(spacing: 10) {
                Circle().fill(habit.tint.color).frame(width: 12, height: 12)
                Text(habit.name).font(.headline)
                Spacer()
                Button("Delete") { tracker.remove(id) }
                    .tint(.red)
            }
            HStack(spacing: 8) {
                ForEach(HabitTint.allCases) { tint in
                    Button {
                        tracker.setTint(tint, of: id)
                    } label: {
                        DoneMark(isDone: habit.tint == tint, color: tint.color, size: 20)
                    }
                }
                Spacer()
                Stepper(
                    value: Binding(
                        get: { habit.weeklyTarget },
                        set: { tracker.setWeeklyTarget($0, of: id) }
                    ),
                    in: 1...7
                ) {
                    Text("\(habit.weeklyTarget)× a week")
                        .foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                }
            }
        }
    }
}
