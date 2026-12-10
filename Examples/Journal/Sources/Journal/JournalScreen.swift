//
//  JournalScreen.swift
//  Journal
//
//  The root, which owns the journal, and the list of entries everything
//  else is presented over.
//

import NucleantUI
import Observation

/// Owns the journal.
@View
struct JournalRoot {
    @State private var journal = Journal()

    var body: some View {
        JournalScreen(journal: journal)
    }
}

/// The entries, newest first, with the three presentations the list sets
/// off: the compose form, an entry's sheet, and the reader.
///
/// The presentations hang off the screen under its `.colorScheme`, so what
/// they present is built with the appearance the app is set to.
@View
struct JournalScreen {
    let journal: Journal
    @Environment(\.colorScheme) private var system

    /// Which presentation is up is this screen's own state, not the
    /// journal's.
    @State private var isComposing = false
    @State private var opened: Entry?
    @State private var reading: Entry?
    /// What the reader's `onDismiss` leaves for the header to say.
    @State private var notice = ""

    var body: some View {
        let journal = self.journal
        VStack(spacing: 0) {
            JournalHeader(journal: journal, notice: notice) {
                isComposing = true
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(journal.entries) { entry in
                        EntryRow(entry: entry) {
                            opened = entry
                        } read: {
                            notice = ""
                            reading = entry
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
            }
        }
        .background(.background)
        // The form is put away by its own Cancel and Save. Whatever draft
        // is left when it has gone — however it went — is thrown away.
        .sheet(isPresented: $isComposing, onDismiss: { journal.discardDraft() }) {
            ComposeSheet(journal: journal)
        }
        // One sheet per entry: the item is which.
        .sheet(item: $opened) { entry in
            EntrySheet(journal: journal, id: entry.id)
        }
        .fullScreenCover(item: $reading, onDismiss: { notice = "Back from the reader" }) { entry in
            Reader(journal: journal, start: entry.id)
        }
        .colorScheme(AppearanceModel.shared.appearance.scheme ?? system)
    }
}

/// The title, how many entries there are, and "New Entry".
@View
struct JournalHeader {
    let journal: Journal
    let notice: String
    let compose: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Journal").font(.title2)
                // Counts that change keep their width, so nothing beside
                // them moves.
                Text("\(journal.entries.count) entries · \(journal.unreadCount) unread")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .frame(width: 180, alignment: .leading)
            }
            Spacer()
            Text(notice)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(width: 170, alignment: .trailing)
            Button("New Entry", action: compose)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }
}

/// One entry in the list: press it to open its sheet, or "Read" to go
/// straight to the reader.
@View
struct EntryRow {
    let entry: Entry
    let open: () -> Void
    let read: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    MoodMark(mood: entry.mood, isUnread: entry.isUnread)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.title)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text(entry.text)
                            .lineLimit(1)
                            .foregroundStyle(.secondary)
                        Text(entry.day)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            Button("Read", action: read)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 10).fill(.secondaryBackground))
    }
}

/// An entry's mood as a dot: filled while the entry is unread, a ring once
/// the reader has shown it.
@View
struct MoodMark {
    let mood: Mood
    let isUnread: Bool

    var body: some View {
        ZStack {
            Circle().stroke(mood.color, lineWidth: 2)
            if isUnread {
                Circle().fill(mood.color).padding(3)
            }
        }
        .frame(width: 16, height: 16)
    }
}
