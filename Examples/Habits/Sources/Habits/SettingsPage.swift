//
//  SettingsPage.swift
//  Habits
//
//  The settings, one of which decides whether the app has a Stats tab.
//

import NucleantUI
import Observation

@View
struct SettingsPage {
    @Bindable var tracker: Tracker

    var body: some View {
        PageLayout("Settings", subtitle: "What the app shows") {
            Card {
                // The Stats tab is in the tab view under an `if` on this.
                Toggle("Stats tab", isOn: $tracker.showsStats)
                Toggle("Hide done habits on Today", isOn: $tracker.hidesDone)
            }
            Card {
                Picker("Appearance", selection: Binding(
                    get: { AppearanceModel.shared.appearance },
                    set: { AppearanceModel.shared.appearance = $0 }
                )) {
                    ForEach(Appearance.allCases, id: \.self) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
                .pickerStyle(.segmented)
            }
            Card {
                HStack {
                    Text("Start the week over")
                        .fixedSize()
                    Spacer()
                    Button("Clear this week") { tracker.clearWeek() }
                        .tint(.red)
                }
            }
        }
    }
}
