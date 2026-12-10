//
//  JournalApp.swift
//  Journal
//
//  A journal whose every screen past the list is presented over it:
//
//  * "New Entry" presents the compose form with `.sheet(isPresented:)`. The
//    form reads `dismiss` from its environment for Cancel and Save. Until
//    something is written it has `.presentationDragIndicator(.visible)`.
//    Once something is, it has `.interactiveDismissDisabled()` and no
//    indicator, so a press outside it, Escape or dragging it down no
//    longer puts it away, and Cancel asks first — in a small sheet of its
//    own, presented over the form, one `.height` detent tall along the
//    bottom of a narrow window, on the window's background with rounder
//    corners: `.presentationBackground(.background)` and
//    `.presentationCornerRadius(24)`.
//    The sheet's `onDismiss` throws away whatever draft is left.
//  * Pressing an entry presents it with `.sheet(item:)`: the item is the
//    entry, and setting it to another entry would present that one's sheet
//    in its place. Along the bottom of a narrow window it rests at half
//    height or full — `.presentationDetents([.medium, .large], selection:)`
//    — and is dragged between them, or down to dismiss it. Its Expand
//    button moves it by writing the selection. Its text scrolls before the
//    sheet grows: `.presentationContentInteraction(.scrolls)`.
//  * "Read" on a row presents the reader with `.fullScreenCover(item:)`,
//    over the whole window. Only its own Close button puts it away. The
//    cover's `onDismiss` is where the list learns the reader is gone. Its
//    page is a view, `.presentationBackground(alignment:content:)`: the
//    entry's mood glowing down from the top.
//  * The entry's sheet has "Read Full Screen" as well: a
//    `.fullScreenCover(isPresented:)` presented from inside a sheet, which
//    comes up over it and leaves it standing underneath.
//
//  What is presented is built in the environment of the view that presents
//  it: the appearance the root applies with `.colorScheme` reaches every
//  sheet and the reader. A sheet is a card in the middle of a wide window
//  and runs along the bottom of a narrow one — drag the window narrower
//  than 600 points to see it change.
//
//  The journal is an `@Observable` class the root owns in `@State`; which
//  sheet is up is the list screen's own `@State`.
//

import NucleantUI

@main
struct JournalApp: NucleantApp {
    var body: some Scene {
        WindowGroup("Journal") {
            JournalRoot()
        }
        .defaultSize(width: 760, height: 640)
        .commands { AppearanceCommands() }
    }
}
