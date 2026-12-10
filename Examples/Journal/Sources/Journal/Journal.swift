//
//  Journal.swift
//  Journal
//
//  The journal: its entries, and the draft being written.
//

import NucleantUI
import Observation

/// How a day felt.
enum Mood: String, CaseIterable, Identifiable {
    case calm, bright, restless, low

    var id: String { rawValue }

    var name: String {
        switch self {
        case .calm:     return "Calm"
        case .bright:   return "Bright"
        case .restless: return "Restless"
        case .low:      return "Low"
        }
    }

    var color: Color {
        switch self {
        case .calm:     return .teal
        case .bright:   return .orange
        case .restless: return .purple
        case .low:      return .indigo
        }
    }
}

/// One day's entry.
struct Entry: Identifiable, Equatable {
    let id: Int
    var day: String
    var title: String
    var text: String
    var mood: Mood
    /// Not opened in the reader since it was written.
    var isUnread: Bool
}

/// An entry being written.
struct Draft: Equatable {
    var title = ""
    var text = ""
    var mood = Mood.calm

    /// Nothing written yet: nothing to lose by putting the form away.
    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespaces).isEmpty
            && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

@MainActor
@Observable
final class Journal {

    /// Newest first.
    private(set) var entries: [Entry] = [
        Entry(
            id: 4,
            day: "Wednesday 9 December",
            title: "First frost",
            text: "The pond had a skin of ice this morning, thin enough that the ducks "
                + "walked through it rather than on it. I stood there longer than I meant "
                + "to. The bakery had run out of rye by the time I got in.\n\n"
                + "Afternoon went to the garden fence. Two posts are sound, the third "
                + "wants replacing before the wind does it for me.",
            mood: .calm,
            isUnread: true
        ),
        Entry(
            id: 3,
            day: "Monday 7 December",
            title: "A long call with Ines",
            text: "She is moving in the spring after all. We talked for two hours and "
                + "solved nothing, which was exactly what was needed.\n\n"
                + "I should write letters again. A call ends; a letter can be read twice.",
            mood: .bright,
            isUnread: true
        ),
        Entry(
            id: 2,
            day: "Friday 4 December",
            title: "Could not settle",
            text: "Started four things and finished none. The kind of day where the "
                + "kettle boils three times for one cup of tea.\n\n"
                + "Went for a walk at dusk and that, at least, I finished.",
            mood: .restless,
            isUnread: false
        ),
        Entry(
            id: 1,
            day: "Tuesday 1 December",
            title: "Grey all through",
            text: "Rain from the first light to the last. Read by the window, mostly "
                + "the same page.\n\n"
                + "Tomorrow the fence, if it is dry.",
            mood: .low,
            isUnread: false
        ),
    ]

    /// What the compose form is writing.
    var draft = Draft()

    private var nextID = 5

    var unreadCount: Int {
        entries.count(where: \.isUnread)
    }

    func entry(_ id: Entry.ID) -> Entry? {
        entries.first { $0.id == id }
    }

    /// Where `id` is among the entries, newest first.
    func index(of id: Entry.ID) -> Int? {
        entries.firstIndex { $0.id == id }
    }

    /// The draft becomes the newest entry.
    func saveDraft() {
        guard !draft.isEmpty else { return }
        let title = draft.title.trimmingCharacters(in: .whitespaces)
        entries.insert(
            Entry(
                id: nextID,
                day: "Today",
                title: title.isEmpty ? "Untitled" : title,
                text: draft.text.trimmingCharacters(in: .whitespacesAndNewlines),
                mood: draft.mood,
                isUnread: false
            ),
            at: 0
        )
        nextID += 1
        draft = Draft()
    }

    func discardDraft() {
        draft = Draft()
    }

    func delete(_ id: Entry.ID) {
        entries.removeAll { $0.id == id }
    }

    /// The reader showed it.
    func markRead(_ id: Entry.ID) {
        guard let index = index(of: id), entries[index].isUnread else { return }
        entries[index].isUnread = false
    }
}
