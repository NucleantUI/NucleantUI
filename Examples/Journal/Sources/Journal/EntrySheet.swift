//
//  EntrySheet.swift
//  Journal
//
//  One entry, presented in a sheet from the list, and the reader — the
//  entries one at a time over the whole window.
//

import NucleantUI
import Observation

/// What pressing an entry presents: the entry, with Done, Delete, and a
/// way into the reader.
@View
struct EntrySheet {
    let journal: Journal
    let id: Entry.ID

    @Environment(\.dismiss) private var dismiss
    @State private var isReading = false

    var body: some View {
        let journal = self.journal
        let id = self.id
        let dismiss = self.dismiss
        // Deleted from under the sheet: nothing to show while it leaves.
        if let entry = journal.entry(id) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    MoodMark(mood: entry.mood, isUnread: entry.isUnread)
                    Text("\(entry.mood.name) · \(entry.day)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Done") { dismiss() }
                }
                Text(entry.title).font(.title2)
                ScrollView {
                    Text(entry.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                HStack {
                    Button("Read Full Screen") { isReading = true }
                    Spacer()
                    Button("Delete") {
                        journal.delete(id)
                        dismiss()
                    }
                    .tint(.red)
                }
            }
            .padding(20)
            // A cover presented from inside a sheet comes up over the
            // sheet, which is still there when the cover has gone.
            .fullScreenCover(isPresented: $isReading) {
                Reader(journal: journal, start: id)
            }
        }
    }
}

/// The reader: one entry at a time, large, over the whole window, with
/// Previous and Next through the journal. Only Close puts it away — a
/// full-screen cover has no press outside it, and Escape does not close
/// it.
@View
struct Reader {
    let journal: Journal
    /// The entry it opens on.
    let start: Entry.ID

    @Environment(\.dismiss) private var dismiss
    /// The entry it has moved to since, if it has.
    @State private var moved: Entry.ID?

    var body: some View {
        let journal = self.journal
        let dismiss = self.dismiss
        let id = moved ?? start
        if let entry = journal.entry(id), let index = journal.index(of: id) {
            let count = journal.entries.count
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    Button("Close") { dismiss() }
                    Spacer()
                    // The place changes as the reader moves: a fixed width
                    // keeps the buttons beside it still.
                    Text("\(index + 1) of \(count)")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 70)
                    Spacer()
                    Button("Newer") { moved = journal.entries[index - 1].id }
                        .disabled(index == 0)
                    Button("Older") { moved = journal.entries[index + 1].id }
                        .disabled(index == count - 1)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 14)
                Rectangle()
                    .fill(entry.mood.color)
                    .frame(maxWidth: .infinity)
                    .frame(height: 3)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        Text("\(entry.mood.name) · \(entry.day)")
                            .foregroundStyle(.secondary)
                        Text(entry.title).font(.largeTitle)
                        Text(entry.text)
                            .font(.title3)
                            .lineSpacing(8)
                    }
                    .frame(maxWidth: 620, alignment: .leading)
                    .padding(32)
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Shown in the reader is read: the list's dot empties.
            .onChange(of: id, initial: true) { _, shown in
                journal.markRead(shown)
            }
        }
    }
}
