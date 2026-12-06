//
//  TodayPage.swift
//  Habits
//
//  Today's habits, to check off.
//

import NucleantUI

@View
struct TodayPage {
    let tracker: Tracker

    var body: some View {
        let listed = tracker.habits.filter { !tracker.hidesDone || !$0.doneDays.contains(tracker.today) }
        PageLayout("Today", subtitle: "\(tracker.doneToday) of \(tracker.habits.count) done") {
            ProgressBar(
                value: Double(tracker.doneToday) / Double(max(1, tracker.habits.count)),
                color: .green
            )
            if listed.isEmpty {
                Card {
                    Text(tracker.habits.isEmpty ? "No habits yet." : "Everything is done for today.")
                        .foregroundStyle(.secondary)
                }
            } else {
                VStack(spacing: 8) {
                    ForEach(listed) { habit in
                        TodayRow(tracker: tracker, habit: habit)
                    }
                }
            }
            // Choosing a tab from code: writing the selection is all it
            // takes.
            Button("Edit habits") { tracker.page = .habits }
        }
    }
}

/// One habit today: press it to check it off, and again to take that back.
@View
struct TodayRow {
    let tracker: Tracker
    let habit: Habit

    var body: some View {
        let isDone = habit.doneDays.contains(tracker.today)
        Button {
            tracker.toggle(habit.id, on: tracker.today)
        } label: {
            HStack(spacing: 12) {
                DoneMark(isDone: isDone, color: habit.tint.color)
                VStack(alignment: .leading, spacing: 2) {
                    Text(habit.name)
                        .foregroundStyle(.primary)
                        .strikethrough(isDone)
                    Text("\(habit.doneDays.count) of \(habit.weeklyTarget) this week")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).fill(.secondaryBackground))
        }
    }
}
