//
//  HabitsApp.swift
//  Habits
//
//  A habit tracker whose pages are the tabs of a `TabView`:
//
//  * `HabitsScreen` is the tab view: `TabView(selection:)` over `Tab`s,
//    each with the `Page` it stands for, a page and a label. The selection
//    is the tracker's `page`, so the bar and the app change it alike —
//    "Edit habits" on Today writes it to go to the Habits tab.
//  * A tab's label is any views: Today's is its name and a count that
//    follows the habits still to do.
//  * Stats is a tab under an `if`: Settings switches it on and off, and
//    the bar follows.
//  * A page keeps its state while another tab is shown: a name half typed
//    on Habits, and how far a page is scrolled, are still there on the way
//    back.
//  * The Week tab holds a tab view of its own, written the other way:
//    views with a `.tabItem`, one per habit from a `ForEach`, and no
//    selection — it keeps which habit is shown itself.
//
//  The tracker is an `@Observable` class the root owns in `@State`; every
//  page is handed it and changes it through its methods.
//

import NucleantUI

@main
struct HabitsApp: NucleantApp {
    var body: some Scene {
        WindowGroup("Habits") {
            HabitsRoot()
        }
        .defaultSize(width: 640, height: 720)
        .commands { AppearanceCommands() }
    }
}
