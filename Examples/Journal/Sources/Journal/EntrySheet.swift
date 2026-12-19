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
///
/// Along the bottom of a narrow window it rests at half height or full,
/// `.presentationDetents` with a selection: dragging it sets the
/// selection, and Expand and Collapse set it to move the sheet. Dragged
/// down past half height, it is dismissed. On a touch screen the text
/// scrolls first — `.presentationContentInteraction(.scrolls)` — so pushed
/// up it scrolls to its end before the sheet grows, and pulled down at its
/// top the sheet comes down instead. The drag indicator along the top
/// always moves the sheet.
@View
struct EntrySheet {
    let journal: Journal
    let id: Entry.ID

    @Environment(\.dismiss) private var dismiss
    @State private var isReading = false
    /// Which height the sheet rests at: this view's own state, which the
    /// sheet and its buttons both write.
    @State private var detent = PresentationDetent.medium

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
                    Button(detent == .large ? "Collapse" : "Expand") {
                        withAnimation(.spring(duration: 0.35, bounce: 0)) {
                            detent = detent == .large ? .medium : .large
                        }
                    }
                    .frame(width: 80, alignment: .trailing)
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
            .presentationDetents([.medium, .large], selection: $detent)
            .presentationContentInteraction(.scrolls)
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
/// it. Its page is the entry's: `.presentationBackground` with a glow of
/// the entry's mood along the top, under the bars' safe area too.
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
            .presentationBackground(alignment: .top) {
                MoodGlow(color: entry.mood.color)
            }
            // Shown in the reader is read: the list's dot empties.
            .onChange(of: id, initial: true) { _, shown in
                journal.markRead(shown)
            }
        }
    }
}

/// The reader's page: the window's background, with the mood's color
/// fading down from the top. Opaque — a view as a presentation's
/// background replaces the page, and whatever it leaves clear shows the
/// list under the cover.
@View
struct MoodGlow {
    let color: Color

    var body: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.background)
            Rectangle()
                .fill(LinearGradient(
                    colors: [color.opacity(0.35), color.opacity(0)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .frame(height: 320)
        }
    }
}
