//
//  TabViewTests.swift
//  NucleantUITests
//
//  `TabView`: which views in its content are tabs and what each is known
//  by, which tab shows for a selection, and — hosted — that a press on a tab
//  shows its page, that a page is built when first shown and keeps its
//  state after, and where the bar and the pages are.
//

import Observation
import Testing
@testable import NucleantUI

// MARK: - The tabs in a content

@MainActor
@Suite
struct TabViewTabs {

    /// The tabs of `content`, as "key label?" strings.
    private func tabs<Content: View, SelectionValue: Hashable>(
        as type: SelectionValue.Type = Int.self,
        @ViewBuilder _ content: () -> Content
    ) -> [String] {
        tabViewEntries(of: content(), as: SelectionValue.self).map { tab in
            let key = switch tab.key {
            case .tag(let tag): "tag \(tag)"
            case .place(let place): "place \(place)"
            }
            return tab.label == nil ? key : key + " labelled"
        }
    }

    @Test
    func eachViewIsATabKnownByItsTag() {
        let found = tabs {
            Text("one").tabItem { Text("One") }.tag(1)
            Text("two").tabItem { Text("Two") }.tag(2)
        }
        #expect(found == ["tag 1 labelled", "tag 2 labelled"])
    }

    /// The label and the tag are found whichever is outside the other, and
    /// through the modifiers around them.
    @Test
    func theLabelAndTheTagAreFoundInAnyOrder() {
        let found = tabs {
            Text("one").tag(1).tabItem { Text("One") }
            Text("two").tabItem { Text("Two") }.padding(4).tag(2)
            Text("three").padding(4).tabItem { Text("Three") }.tag(3).opacity(0.5)
        }
        #expect(found == ["tag 1 labelled", "tag 2 labelled", "tag 3 labelled"])
    }

    @Test
    func aViewWithNoTagIsKnownByItsPlace() {
        let found = tabs {
            Text("one").tabItem { Text("One") }
            Text("two")
            Text("three").tabItem { Text("Three") }.tag(3)
        }
        #expect(found == ["place 0 labelled", "place 1", "tag 3 labelled"])
    }

    /// A tag of another type is not this selection's.
    @Test
    func aTagOfAnotherTypeIsNoTag() {
        let found = tabs {
            Text("one").tabItem { Text("One") }.tag("one")
            Text("two").tabItem { Text("Two") }.tag(2)
        }
        #expect(found == ["place 0 labelled", "tag 2 labelled"])
    }

    /// An optional selection takes the plain tags.
    @Test
    func anOptionalSelectionTakesPlainTags() {
        let found = tabs(as: Int?.self) {
            Text("one").tabItem { Text("One") }.tag(1)
        }
        #expect(found == ["tag Optional(1) labelled"])
    }

    /// The second of two tabs with one tag can still be chosen, by its
    /// place.
    @Test
    func aTagUsedTwiceIsTheFirstTabs() {
        let found = tabs {
            Text("one").tag(1)
            Text("again").tag(1)
        }
        #expect(found == ["tag 1", "place 1"])
    }

    @Test
    func aForEachMakesATabPerElementTaggedWithItsID() {
        let found = tabs {
            Text("first").tabItem { Text("First") }.tag(0)
            ForEach([10, 20], id: \.self) { value in
                Text("page \(value)").tabItem { Text("\(value)") }
            }
        }
        #expect(found == ["tag 0 labelled", "tag 10 labelled", "tag 20 labelled"])
    }

    /// A tag of its own wins over the element's id.
    @Test
    func aTagInsideAForEachWinsOverTheID() {
        let found = tabs {
            ForEach([10, 20], id: \.self) { value in
                Text("page \(value)").tag(value + 1)
            }
        }
        #expect(found == ["tag 11", "tag 21"])
    }

    @Test
    func groupsAndConditionsAreLookedInto() {
        let showsThird = false
        let found = tabs {
            Group {
                Text("one").tag(1)
                Text("two").tag(2)
            }
            if showsThird {
                Text("three").tag(3)
            } else {
                Text("four").tag(4)
            }
            EmptyView()
        }
        #expect(found == ["tag 1", "tag 2", "tag 4"])
    }
}

// MARK: - Tabs written as `Tab`s

/// Tab content of its own: two tabs in its `body`.
private struct LibraryTabs: TabContent {
    var body: some TabContent<Int> {
        Tab(value: 10) { Text("albums") } label: { Text("Albums") }
        Tab(value: 20) { Text("artists") } label: { Text("Artists") }
    }
}

@MainActor
@Suite
struct TabViewTabContent {

    /// The tabs of a tab view, as "key label?" strings.
    private func tabs<SelectionValue: Hashable, Content: View>(
        of view: TabView<SelectionValue, Content>
    ) -> [String] {
        tabViewEntries(of: view.content, as: SelectionValue.self).map { tab in
            let key = switch tab.key {
            case .tag(let tag): "tag \(tag)"
            case .place(let place): "place \(place)"
            }
            return tab.label == nil ? key : key + " labelled"
        }
    }

    @Test
    func eachTabIsKnownByItsValue() {
        let view = TabView(selection: .constant(1)) {
            Tab(value: 1) { Text("one") } label: { Text("One") }
            Tab(value: 2) { Text("two") } label: { Text("Two") }
        }
        #expect(tabs(of: view) == ["tag 1 labelled", "tag 2 labelled"])
    }

    /// A tab made without a label has none in the bar.
    @Test
    func aTabWithoutALabelHasNone() {
        let view = TabView(selection: .constant(1)) {
            Tab(value: 1) { Text("one") }
        }
        #expect(tabs(of: view) == ["tag 1"])
    }

    @Test
    func anOptionalSelectionTakesPlainValues() {
        let selection: Binding<Int?> = .constant(nil)
        let view = TabView(selection: selection) {
            Tab(value: 1) { Text("one") } label: { Text("One") }
            Tab(value: 2) { Text("two") }
        }
        #expect(tabs(of: view) == ["tag Optional(1) labelled", "tag Optional(2)"])
    }

    /// With no selection the tabs have no values, and are known by place.
    @Test
    func tabsWithNoSelectionAreKnownByTheirPlace() {
        let view = TabView {
            Tab { Text("one") } label: { Text("One") }
            Tab { Text("two") }
        }
        #expect(tabs(of: view) == ["place 0 labelled", "place 1"])
    }

    @Test
    func conditionsAmongTheTabsAreLookedInto() {
        let showsSecond = false, showsThird = true
        let view = TabView(selection: .constant(1)) {
            Tab(value: 1) { Text("one") } label: { Text("One") }
            if showsSecond {
                Tab(value: 2) { Text("two") } label: { Text("Two") }
            }
            if showsThird {
                Tab(value: 3) { Text("three") } label: { Text("Three") }
            } else {
                Tab(value: 4) { Text("four") } label: { Text("Four") }
            }
        }
        #expect(tabs(of: view) == ["tag 1 labelled", "tag 3 labelled"])
    }

    /// A `TabContent` of one's own gives the tabs in its `body`.
    @Test
    func tabContentOfOnesOwnGivesItsBodysTabs() {
        let view = TabView(selection: .constant(1)) {
            Tab(value: 1) { Text("one") } label: { Text("One") }
            LibraryTabs()
        }
        #expect(tabs(of: view) == ["tag 1 labelled", "tag 10 labelled", "tag 20 labelled"])
    }
}

// MARK: - Which tab shows

@MainActor
@Suite
struct TabViewChoice {
    private typealias Choice = _TabPlaceChoice<Int>

    private let tabs = tabViewEntries(
        of: TupleView((Text("one").tag(1), Text("two").tag(2), Text("three"))),
        as: Int.self
    )

    @Test
    func theSelectionsTabShows() {
        #expect(Choice.chosen(among: tabs, selection: 2, place: nil) == .tag(2))
    }

    /// No selection, or one that is no tab's tag: the first tab.
    @Test
    func theFirstTabShowsWhenTheSelectionIsNoTabs() {
        #expect(Choice.chosen(among: tabs, selection: nil, place: nil) == .tag(1))
        #expect(Choice.chosen(among: tabs, selection: 9, place: nil) == .tag(1))
        #expect(Choice.chosen(among: [], selection: 1, place: nil) == nil)
    }

    /// A tab chosen by its place shows over the selection's, until the
    /// selection changes or the tab goes.
    @Test
    func aTabChosenByItsPlaceStandsUntilTheSelectionChanges() {
        let place = Choice(key: .place(2), selection: 1)
        #expect(Choice.chosen(among: tabs, selection: 1, place: place) == .place(2))
        #expect(Choice.chosen(among: tabs, selection: 2, place: place) == .tag(2))
        #expect(Choice.chosen(among: Array(tabs.prefix(2)), selection: 1, place: place) == .tag(1))
    }

    /// A tab shown once is kept; one that is no longer a tab is let go.
    @Test
    func aTabShownOnceIsKeptWhileItIsATab() {
        let pages = _TabPages<Int>()
        #expect(pages.show(.tag(1), among: tabs).map(\.key) == [.tag(1)])
        #expect(pages.show(.place(2), among: tabs).map(\.key) == [.tag(1), .place(2)])
        #expect(pages.show(.tag(1), among: tabs).map(\.key) == [.tag(1), .place(2)])
        #expect(pages.show(.tag(1), among: Array(tabs.prefix(2))).map(\.key) == [.tag(1)])
    }
}

// MARK: - Hosted

/// What a tab probe's selection is, set from the test as well as by the
/// tab view.
@MainActor @Observable
final class TabSelection {
    var page = 1
}

/// Where the probe's views are in the window, by name.
@MainActor
final class TabFrames {
    var labels: [String: Rect] = [:]
    var pages: [String: Rect] = [:]
}

/// A tab's label, noting where it is.
@View
struct TabProbeLabel {
    let title: String
    let frames: TabFrames

    var body: some View {
        Text(title)
            .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { frames.labels[title] = $0 }
    }
}

/// A page that counts the presses on it, logging each build, each press
/// and where it is.
@View
struct TabProbePage {
    let name: String
    let log: Log
    let frames: TabFrames

    @State private var count = 0

    var body: some View {
        let _ = log("build \(name)")
        Color.gray
            .onTapGesture {
                count += 1
                log("\(name) \(count)")
            }
            .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { frames.pages[name] = $0 }
    }
}

/// Three tabs over a selection: two tagged, the third known by its place.
@View
struct TabProbe {
    let log: Log
    let frames: TabFrames
    @Bindable var selection: TabSelection

    var body: some View {
        TabView(selection: $selection.page) {
            TabProbePage(name: "one", log: log, frames: frames)
                .tabItem { TabProbeLabel(title: "One", frames: frames) }
                .tag(1)
            TabProbePage(name: "two", log: log, frames: frames)
                .tabItem { TabProbeLabel(title: "Two", frames: frames) }
                .tag(2)
            TabProbePage(name: "three", log: log, frames: frames)
                .tabItem { TabProbeLabel(title: "Three", frames: frames) }
        }
    }
}

/// Two `Tab`s over a selection.
@View
struct TabProbeOfTabs {
    let log: Log
    let frames: TabFrames
    @Bindable var selection: TabSelection

    var body: some View {
        TabView(selection: $selection.page) {
            Tab(value: 1) {
                TabProbePage(name: "one", log: log, frames: frames)
            } label: {
                TabProbeLabel(title: "One", frames: frames)
            }
            Tab(value: 2) {
                TabProbePage(name: "two", log: log, frames: frames)
            } label: {
                TabProbeLabel(title: "Two", frames: frames)
            }
        }
    }
}

/// Two tabs with no selection and no tags.
@View
struct TabProbeWithoutSelection {
    let log: Log
    let frames: TabFrames

    var body: some View {
        TabView {
            TabProbePage(name: "one", log: log, frames: frames)
                .tabItem { TabProbeLabel(title: "One", frames: frames) }
            TabProbePage(name: "two", log: log, frames: frames)
                .tabItem { TabProbeLabel(title: "Two", frames: frames) }
        }
    }
}

extension HostedViews {
    @MainActor
    @Suite
    struct TabViewTests {
        private static let window = Size(width: 300, height: 200)

        private func middle(_ rect: Rect) -> Point {
            Point(x: rect.midX, y: rect.midY)
        }

        @Test func onlyTheChosenTabIsBuiltAtFirst() {
            let log = Log(), frames = TabFrames()
            _ = Harness(TabProbe(log: log, frames: frames, selection: TabSelection()), size: Self.window)
            #expect(log.take() == ["build one"])
            #expect(frames.pages["two"] == nil)
        }

        @Test func aPressOnATabSetsTheSelectionAndShowsItsPage() async throws {
            let log = Log(), frames = TabFrames(), selection = TabSelection()
            let harness = Harness(TabProbe(log: log, frames: frames, selection: selection), size: Self.window)
            _ = log.take()

            await harness.tap(middle(try #require(frames.labels["Two"])))
            #expect(selection.page == 2)
            #expect(log.take().contains("build two"))

            // The press lands on the page that shows.
            await harness.tap(middle(try #require(frames.pages["two"])))
            #expect(log.take() == ["two 1"])
        }

        @Test func aPageKeepsItsStateWhileAnotherShows() async throws {
            let log = Log(), frames = TabFrames(), selection = TabSelection()
            let harness = Harness(TabProbe(log: log, frames: frames, selection: selection), size: Self.window)
            let page = middle(try #require(frames.pages["one"]))

            await harness.tap(page)
            await harness.tap(page)
            await harness.tap(middle(try #require(frames.labels["Two"])))
            _ = log.take()
            await harness.tap(page)
            #expect(log.take() == ["two 1"])

            await harness.tap(middle(try #require(frames.labels["One"])))
            _ = log.take()
            await harness.tap(page)
            #expect(log.take() == ["one 3"])
        }

        @Test func settingTheSelectionShowsItsTab() async throws {
            let log = Log(), frames = TabFrames(), selection = TabSelection()
            let harness = Harness(TabProbe(log: log, frames: frames, selection: selection), size: Self.window)
            _ = log.take()

            selection.page = 2
            await harness.settle()
            #expect(log.take().contains("build two"))
            await harness.tap(middle(try #require(frames.pages["two"])))
            #expect(log.take() == ["two 1"])
        }

        /// The third tab has no tag: it shows without the selection
        /// changing, and gives way when the selection does.
        @Test func aTabWithNoTagIsChosenByItsPlace() async throws {
            let log = Log(), frames = TabFrames(), selection = TabSelection()
            let harness = Harness(TabProbe(log: log, frames: frames, selection: selection), size: Self.window)
            let page = middle(try #require(frames.pages["one"]))

            await harness.tap(middle(try #require(frames.labels["Three"])))
            #expect(selection.page == 1)
            _ = log.take()
            await harness.tap(page)
            #expect(log.take() == ["three 1"])

            selection.page = 2
            await harness.settle()
            _ = log.take()
            await harness.tap(page)
            #expect(log.take() == ["two 1"])
        }

        @Test func aTabViewWithNoSelectionKeepsItsOwn() async throws {
            let log = Log(), frames = TabFrames()
            let harness = Harness(TabProbeWithoutSelection(log: log, frames: frames), size: Self.window)
            #expect(log.take() == ["build one"])
            let page = middle(try #require(frames.pages["one"]))

            await harness.tap(middle(try #require(frames.labels["Two"])))
            _ = log.take()
            await harness.tap(page)
            #expect(log.take() == ["two 1"])

            await harness.tap(middle(try #require(frames.labels["One"])))
            _ = log.take()
            await harness.tap(page)
            #expect(log.take() == ["one 1"])
        }

        @Test func aPressOnATabOfTabsSetsTheSelectionToItsValue() async throws {
            let log = Log(), frames = TabFrames(), selection = TabSelection()
            let harness = Harness(TabProbeOfTabs(log: log, frames: frames, selection: selection), size: Self.window)
            #expect(log.take() == ["build one"])

            await harness.tap(middle(try #require(frames.labels["Two"])))
            #expect(selection.page == 2)
            _ = log.take()
            await harness.tap(middle(try #require(frames.pages["two"])))
            #expect(log.take() == ["two 1"])
        }

        /// The bar is across the top, the tabs in its middle, and the page
        /// has everything under it.
        @Test func theBarIsAlongTheTopAndThePageFillsTheRest() throws {
            let log = Log(), frames = TabFrames()
            _ = Harness(
                TabProbe(log: log, frames: frames, selection: TabSelection())
                    .environment(\.tabBarEdge, .top),
                size: Self.window
            )
            let page = try #require(frames.pages["one"])
            let first = try #require(frames.labels["One"])
            let last = try #require(frames.labels["Three"])
            #expect(page.minX == 0 && page.width == Self.window.width)
            #expect(page.maxY == Self.window.height)
            #expect(page.minY > 0)
            #expect(first.maxY <= page.minY)
            // Centred: as far from the leading edge as from the trailing one.
            #expect(abs(first.minX - (Self.window.width - last.maxX)) <= 1)
        }

        /// Along the bottom the tabs share the width, and the page has
        /// everything over them.
        @Test func alongTheBottomTheTabsShareTheWidth() async throws {
            let log = Log(), frames = TabFrames(), selection = TabSelection()
            let harness = Harness(
                TabProbe(log: log, frames: frames, selection: selection)
                    .environment(\.tabBarEdge, .bottom),
                size: Self.window
            )
            let page = try #require(frames.pages["one"])
            let bar = _BottomTabBar<Int>.height
            #expect(page.minY == 0)
            #expect(page.height == Self.window.height - bar)
            let third = Self.window.width / 3
            for (index, title) in ["One", "Two", "Three"].enumerated() {
                let label = try #require(frames.labels[title])
                #expect(abs(label.midX - (Double(index) + 0.5) * third) <= 1)
                #expect(label.minY >= page.maxY)
            }

            // Anywhere in a tab's third of the bar chooses it.
            await harness.tap(Point(x: third * 1.1, y: Self.window.height - 4))
            #expect(selection.page == 2)
        }
    }
}
