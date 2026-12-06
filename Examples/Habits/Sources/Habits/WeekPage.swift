//
//  WeekPage.swift
//  Habits
//
//  This week, one habit at a time: a tab view inside a tab of the app's.
//

import NucleantUI

/// A tab view of its own, with a tab per habit.
///
/// This one is given no selection: it keeps which habit is shown itself.
/// Its tabs are views with a `.tabItem`, made by a `ForEach` over the
/// habits — a habit added on the Habits page is a tab here, and one deleted
/// is gone from the bar.
@View
struct WeekPage {
    let tracker: Tracker

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("This week").font(.title2)
                Text("\(tracker.onTarget) of \(tracker.habits.count) habits on target")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 24)
            .padding(.top, 16)
            TabView {
                ForEach(tracker.habits) { habit in
                    HabitWeek(tracker: tracker, habit: habit)
                        .tabItem {
                            // Ringed in white, to stand out on the chosen
                            // tab's tint.
                            Circle()
                                .fill(habit.tint.color)
                                .overlay(Circle().stroke(.white, lineWidth: 1))
                                .frame(width: 9, height: 9)
                            Text(habit.name)
                        }
                }
            }
        }
    }
}

/// One habit's week: a mark per day, pressed to set or clear it.
@View
struct HabitWeek {
    let tracker: Tracker
    let habit: Habit

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Card {
                HStack(spacing: 0) {
                    ForEach(0..<7, id: \.self) { day in
                        DayMark(tracker: tracker, habit: habit, day: day)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            Card {
                HStack {
                    Text("\(habit.doneDays.count) of \(habit.weeklyTarget) this week")
                        .fixedSize()
                    Spacer()
                    Text(habit.doneDays.count >= habit.weeklyTarget ? "On target" : "\(habit.weeklyTarget - habit.doneDays.count) to go")
                        .foregroundStyle(.secondary)
                        .frame(width: 90, alignment: .trailing)
                }
                ProgressBar(value: habit.progress, color: habit.tint.color)
            }
            Spacer()
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 8)
    }
}

/// A day of a habit's week. The days still to come can't be marked.
@View
struct DayMark {
    let tracker: Tracker
    let habit: Habit
    let day: Int

    var body: some View {
        let isToday = day == tracker.today
        Button {
            tracker.toggle(habit.id, on: day)
        } label: {
            VStack(spacing: 8) {
                Text(Tracker.dayNames[day])
                    .font(.system(size: 12, weight: isToday ? .bold : .regular))
                    .foregroundStyle(isToday ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                DoneMark(isDone: habit.doneDays.contains(day), color: habit.tint.color, size: 28)
            }
        }
        .disabled(day > tracker.today)
    }
}
