//
//  ComposeSheet.swift
//  Journal
//
//  The compose form, presented in a sheet: a new entry's title, mood and
//  text, written into the journal's draft.
//

import NucleantUI
import Observation

/// What "New Entry" presents.
///
/// `dismiss` is the sheet's own: read here, in the sheet's content, it puts
/// this sheet away. Save keeps the draft as an entry first; Cancel asks
/// before losing anything written.
@View
struct ComposeSheet {
    @Bindable var journal: Journal
    @Environment(\.dismiss) private var dismiss

    @State private var isAskingToDiscard = false

    var body: some View {
        let journal = self.journal
        let dismiss = self.dismiss
        let hasText = !journal.draft.isEmpty
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button("Cancel") {
                    if hasText {
                        isAskingToDiscard = true
                    } else {
                        dismiss()
                    }
                }
                Spacer()
                Text("New Entry").font(.headline).fixedSize()
                Spacer()
                Button("Save") {
                    journal.saveDraft()
                    dismiss()
                }
                .disabled(!hasText)
            }
            TextField("Title", text: $journal.draft.title)
                .textFieldStyle(.roundedBorder)
            Picker("Mood", selection: $journal.draft.mood) {
                ForEach(Mood.allCases) { mood in
                    Text(mood.name).tag(mood)
                }
            }
            .pickerStyle(.segmented)
            TextEditor(text: $journal.draft.text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            // A line that changes keeps its place and its height.
            Text(hasText
                 ? "Unsaved. A press outside the sheet no longer closes it."
                 : "Nothing written yet: a press outside the sheet, or Escape, closes it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, minHeight: 18, alignment: .leading)
        }
        .padding(20)
        // With something written, only Cancel and Save put the form away.
        .interactiveDismissDisabled(hasText)
        // One height, so the card has no drag indicator of its own: it is
        // shown while dragging the form down still puts it away.
        .presentationDragIndicator(hasText ? .hidden : .visible)
        // A sheet over the sheet. Its content has a size of its own, so in
        // a wide window its card fits it.
        .sheet(isPresented: $isAskingToDiscard) {
            DiscardSheet {
                dismiss()
            }
        }
    }
}

/// "Discard this entry?", over the compose form.
@View
struct DiscardSheet {
    /// Puts the compose form away.
    let discard: () -> Void

    /// This sheet's own.
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Text("Discard this entry?").font(.headline)
            Text("What you have written will be lost.")
                .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Button("Keep Writing") { dismiss() }
                Button("Discard") {
                    dismiss()
                    discard()
                }
                .tint(.red)
            }
        }
        .padding(24)
        .frame(width: 300)
        // Along the bottom of a narrow window, no taller than it needs.
        .presentationDetents([.height(170)])
        // A question, not a page: on the window's own background rather
        // than a sheet's, with rounder corners.
        .presentationBackground(.background)
        .presentationCornerRadius(24)
    }
}
