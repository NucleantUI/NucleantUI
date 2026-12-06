//
//  Tracker.swift
//  Habits
//
//  The app's model: the habits, the days of this week each was done on,
//  the settings, and the page the tab view shows.
//

import Foundation
import NucleantUI
import Observation

/// The pages of the app: the values the tab view's selection takes.
enum Page: Hashable {
    case today, habits, week, stats, settings
}

/// The colours a habit can have.
enum HabitTint: Int, CaseIterable, Identifiable {
    case blue, green, orange, pink, purple, teal

    var id: Int { rawValue }

    var name: String {
        switch self {
        case .blue:   return "Blue"
        case .green:  return "Green"
        case .orange: return "Orange"
        case .pink:   return "Pink"
        case .purple: return "Purple"
        case .teal:   return "Teal"
        }
    }

    var color: Color {
        switch self {
        case .blue:   return .blue
        case .green:  return .green
        case .orange: return .orange
        case .pink:   return .pink
        case .purple: return .purple
        case .teal:   return .teal
        }
    }
}

/// One habit: what it is, how often it is meant to be done, and the days of
/// this week it was. Days count from Monday, 0, to Sunday, 6.
struct Habit: Identifiable {
    let id: Int
    var name: String
    var tint: HabitTint
    var weeklyTarget: Int
    var doneDays: Set<Int> = []

    /// How far this week is toward the target, 0 to 1.
    var progress: Double {
        min(1, Double(doneDays.count) / Double(max(1, weeklyTarget)))
    }
}

@MainActor @Observable
final class Tracker {
    static let dayNames = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    /// The page the tab view shows. The bar writes it, and so does the app:
    /// "Edit habits" on Today, and the Stats tab going away.
    var page = Page.today

    private(set) var habits: [Habit]

    /// Today, as a day of this week.
    let today: Int

    /// Whether the tab view has a Stats tab.
    var showsStats = false {
        didSet {
            // The tab being shown is the one going away: show another.
            if !showsStats, page == .stats { page = .settings }
        }
    }

    /// Whether Today leaves out the habits already done.
    var hidesDone = false

    private var nextID: Int

    init(today: Int? = nil) {
        // Foundation's weekday is 1 for Sunday; here Monday is 0.
        let weekday = Calendar.current.component(.weekday, from: Date())
        let day = today ?? (weekday + 5) % 7
        self.today = day
        // A week already under way: each habit done on some of the days
        // before today.
        let seeds: [(String, HabitTint, Int, Set<Int>)] = [
            ("Read", .blue, 5, [0, 1, 2, 4, 5]),
            ("Stretch", .green, 7, [0, 1, 2, 3, 4, 5]),
            ("Guitar", .orange, 4, [1, 3, 5]),
            ("Walk", .teal, 6, [0, 2, 3, 4]),
            ("Journal", .purple, 3, [2, 5]),
        ]
        habits = seeds.enumerated().map { index, seed in
            Habit(id: index, name: seed.0, tint: seed.1, weeklyTarget: seed.2, doneDays: seed.3.filter { $0 < day })
        }
        nextID = seeds.count
    }

    // MARK: Reading

    var doneToday: Int { habits.count(where: { $0.doneDays.contains(today) }) }
    var leftToday: Int { habits.count - doneToday }

    /// The habits that reached their target this week.
    var onTarget: Int { habits.count(where: { $0.doneDays.count >= $0.weeklyTarget }) }

    /// How many habits were done on `day`.
    func doneCount(on day: Int) -> Int {
        habits.count(where: { $0.doneDays.contains(day) })
    }

    // MARK: Changing

    func toggle(_ id: Habit.ID, on day: Int) {
        guard let index = habits.firstIndex(where: { $0.id == id }) else { return }
        if habits[index].doneDays.contains(day) {
            habits[index].doneDays.remove(day)
        } else {
            habits[index].doneDays.insert(day)
        }
    }

    func add(named name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return }
        let tint = HabitTint.allCases[nextID % HabitTint.allCases.count]
        habits.append(Habit(id: nextID, name: trimmed, tint: tint, weeklyTarget: 3))
        nextID += 1
    }

    func remove(_ id: Habit.ID) {
        habits.removeAll { $0.id == id }
    }

    func setTint(_ tint: HabitTint, of id: Habit.ID) {
        guard let index = habits.firstIndex(where: { $0.id == id }) else { return }
        habits[index].tint = tint
    }

    func setWeeklyTarget(_ target: Int, of id: Habit.ID) {
        guard let index = habits.firstIndex(where: { $0.id == id }) else { return }
        habits[index].weeklyTarget = min(7, max(1, target))
    }

    func clearWeek() {
        for index in habits.indices { habits[index].doneDays = [] }
    }
}
