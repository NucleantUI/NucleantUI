//
//  HabitsScreen.swift
//  Habits
//
//  The root, which owns the tracker, and the tab view every page is a tab
//  of.
//

import NucleantUI
import Observation

/// Owns the tracker.
@View
struct HabitsRoot {
    @State private var tracker = Tracker()

    var body: some View {
        HabitsScreen(tracker: tracker)
    }
}

/// The app's pages as the tabs of a `TabView`, each a `Tab` with the `Page`
/// it stands for. The selection is the tracker's `page`: the bar writes it
/// when a tab is pressed, and anything else that writes it — "Edit habits"
/// on Today — changes the page the same way.
///
/// Stats is a tab only while the setting for it is on: an `if` among the
/// tabs, which the bar follows.
@View
struct HabitsScreen {
    @Bindable var tracker: Tracker
    @Environment(\.colorScheme) private var system

    var body: some View {
        TabView(selection: $tracker.page) {
            Tab(value: Page.today) {
                TodayPage(tracker: tracker)
            } label: {
                // A label is any views: the bar puts these side by side
                // along the top and one over the other along the bottom.
                Text("Today")
                LeftTodayCount(tracker: tracker)
            }
            Tab(value: Page.habits) {
                HabitsPage(tracker: tracker)
            } label: {
                Text("Habits")
            }
            Tab(value: Page.week) {
                WeekPage(tracker: tracker)
            } label: {
                Text("Week")
            }
            if tracker.showsStats {
                Tab(value: Page.stats) {
                    StatsPage(tracker: tracker)
                } label: {
                    Text("Stats")
                }
            }
            Tab(value: Page.settings) {
                SettingsPage(tracker: tracker)
            } label: {
                Text("Settings")
            }
        }
        .background(.background)
        .colorScheme(AppearanceModel.shared.appearance.scheme ?? system)
    }
}

/// How many habits are still to do today, in the Today tab's label. It
/// reads the tracker itself, so checking a habit off rebuilds this and not
/// the tab view.
@View
struct LeftTodayCount {
    let tracker: Tracker

    var body: some View {
        Text("\(tracker.leftToday)")
            .opacity(0.6)
            .frame(width: 14)
    }
}

// MARK: - Shared pieces

/// A page: a title, a line under it, and the content below, scrolling.
@View
struct PageLayout<Content: View> {
    let title: String
    let subtitle: String
    let content: Content

    init(_ title: String, subtitle: String, _viewID: ViewID = #viewID, @ViewBuilder content: () -> Content) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
        self._viewID = _viewID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.title2)
                    Text(subtitle)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                content
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
    }
}

/// A rounded panel around a group of controls.
@View
struct Card<Content: View> {
    let content: Content

    init(_viewID: ViewID = #viewID, @ViewBuilder content: () -> Content) {
        self.content = content()
        self._viewID = _viewID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.secondaryBackground))
    }
}

/// How far along something is, as a bar.
@View
struct ProgressBar {
    let value: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(.fill)
                Capsule()
                    .fill(color)
                    .frame(width: proxy.size.width * min(1, max(0, value)))
            }
        }
        .frame(height: 6)
    }
}

/// A round mark, filled when the thing it stands for is done.
@View
struct DoneMark {
    let isDone: Bool
    let color: Color
    var size: Double = 22

    var body: some View {
        ZStack {
            Circle().stroke(color, lineWidth: 2)
            if isDone {
                Circle().fill(color).padding(4)
            }
        }
        .frame(width: size, height: size)
    }
}
