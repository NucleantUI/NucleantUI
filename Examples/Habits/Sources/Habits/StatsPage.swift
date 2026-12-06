//
//  StatsPage.swift
//  Habits
//
//  The week in numbers. A tab only while Settings has it switched on.
//

import NucleantUI

@View
struct StatsPage {
    let tracker: Tracker

    var body: some View {
        PageLayout("Stats", subtitle: "\(tracker.onTarget) of \(tracker.habits.count) habits on target") {
            Card {
                Text("Habits done each day").font(.headline)
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(0..<7, id: \.self) { day in
                        DayBar(
                            name: Tracker.dayNames[day],
                            count: tracker.doneCount(on: day),
                            of: tracker.habits.count,
                            isToday: day == tracker.today
                        )
                    }
                }
            }
            Card {
                Text("Toward each target").font(.headline)
                ForEach(tracker.habits) { habit in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(habit.name)
                            Spacer()
                            Text("\(Int((habit.progress * 100).rounded()))%")
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .trailing)
                        }
                        ProgressBar(value: habit.progress, color: habit.tint.color)
                    }
                }
            }
        }
    }
}

/// One day's bar: as tall as the share of the habits done that day.
@View
struct DayBar {
    static var height: Double { 96 }

    let name: String
    let count: Int
    let of: Int
    let isToday: Bool

    var body: some View {
        let share = Double(count) / Double(max(1, of))
        VStack(spacing: 6) {
            Text("\(count)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 24)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 4).fill(.fill)
                RoundedRectangle(cornerRadius: 4)
                    .fill(.tint)
                    .frame(height: Self.height * share)
            }
            .frame(height: Self.height)
            Text(name)
                .font(.system(size: 12, weight: isToday ? .bold : .regular))
        }
        .frame(maxWidth: .infinity)
    }
}
