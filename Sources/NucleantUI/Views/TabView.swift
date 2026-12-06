//
//  TabView.swift
//  NucleantUI
//
//  `TabView` and `.tabItem(_:)`.
//

/// A view that shows one of several child views at a time, with a bar of
/// tabs to switch between them.
///
/// ```swift
/// TabView(selection: $page) {
///     ControlsPage()
///         .tabItem { Text("Controls") }
///         .tag(Page.controls)
///     PhysicsPage()
///         .tabItem { Text("Physics") }
///         .tag(Page.physics)
/// }
/// ```
///
/// Each view in `content` is a tab: what `.tabItem(_:)` gave it is its label
/// in the bar, and its `.tag(_:)` the value the selection takes when it is
/// chosen. A `ForEach` makes a tab per element, tagged with the element's
/// id when that id is a selection value. Setting the selection to a tab's
/// tag shows that tab.
///
/// A tab with no tag of the selection's type is chosen by its place in the
/// bar instead, which the tab view keeps itself: a tab view needs no
/// selection at all —
///
/// ```swift
/// TabView {
///     Inbox().tabItem { Text("Inbox") }
///     Sent().tabItem { Text("Sent") }
/// }
/// ```
///
/// The tabs are found in `content` as written — through groups, `ForEach`,
/// `if` and modifiers, but not into the `body` of a view of your own or into
/// an `AnyView`: put `.tabItem` and `.tag` on the view you pass, not inside
/// it.
///
/// A tab is built the first time it is shown and stays in the tree from
/// then on: its `@State`, scroll offsets and text are still there when its
/// tab is chosen again. While another tab shows it is neither laid out,
/// drawn nor hit tested.
///
/// The bar is along the top of the tab view on the desktop and along the
/// bottom on a phone. The tab view takes all the space it is offered.
@View
public struct TabView<SelectionValue: Hashable, Content: View> {
    let selection: Binding<SelectionValue>?
    let content: Content

    /// The tab chosen by its place, and what the selection was when it was.
    @State private var placeChoice: _TabPlaceChoice<SelectionValue>?
    /// The tabs shown so far.
    @State private var pages = _TabPages<SelectionValue>()

    @Environment(\.tabBarEdge) private var barEdge

    /// A tab view whose chosen tab is `selection`'s — or its own to keep,
    /// when there is none.
    public init(
        selection: Binding<SelectionValue>?,
        _viewID: ViewID = #viewID,
        @ViewBuilder content: () -> Content
    ) {
        self.selection = selection
        self.content = content()
        self._viewID = _viewID
    }

    /// A tab view over content already made — the tabs a `TabContentBuilder`
    /// block gave.
    init(tabs content: Content, selection: Binding<SelectionValue>?, _viewID: ViewID) {
        self.selection = selection
        self.content = content
        self._viewID = _viewID
    }

    public var body: some View {
        let tabs = tabViewEntries(of: content, as: SelectionValue.self)
        let chosen = _TabPlaceChoice<SelectionValue>.chosen(
            among: tabs, selection: selection?.wrappedValue, place: placeChoice
        )
        let shown = pages.show(chosen, among: tabs)
        VStack(spacing: 0) {
            if barEdge == .top {
                _TopTabBar(tabs: tabs, chosen: chosen, selection: selection, placeChoice: $placeChoice)
            }
            // Every tab shown so far stays in the tree; only the chosen one
            // is on screen. The others are parked — never laid out, drawn
            // or hit tested — but keep their identity, so their `@State` is
            // still there when their tab is chosen again.
            ZStack {
                ForEach(shown, id: \.key) { tab in
                    tab.content
                        ._parked(tab.key != chosen)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if barEdge == .bottom {
                _BottomTabBar(tabs: tabs, chosen: chosen, selection: selection, placeChoice: $placeChoice)
            }
        }
    }
}

@MainActor
extension TabView where SelectionValue == Int {
    /// A tab view that keeps which tab is chosen itself.
    public init(_viewID: ViewID = #viewID, @ViewBuilder content: () -> Content) {
        self.init(selection: nil, _viewID: _viewID, content: content)
    }
}

// MARK: - Tab items

extension View {
    /// Sets the label this view has in the bar of the `TabView` it is a tab
    /// of.
    ///
    /// ```swift
    /// Library()
    ///     .tabItem { Text("Library") }
    /// ```
    ///
    /// The label is any views: a `Text`, an `Image`, or one of each, which
    /// the bar puts side by side along the top and one over the other along
    /// the bottom.
    public func tabItem<V: View>(@ViewBuilder _ label: () -> V) -> some View {
        _TabItemView(content: self, label: label())
    }
}

/// A view with a `.tabItem(_:)`. Draws as its content; the label is only
/// read by the tab view around it.
@View
public struct _TabItemView<Content: View, Label: View> {
    let content: Content
    let label: Label

    public var body: some View {
        content
    }
}

// MARK: - Finding the tabs

/// What a tab is known by: the tag it carries, when that is a selection
/// value, and its place among the tabs otherwise.
enum TabViewKey<SelectionValue: Hashable>: Hashable {
    case tag(SelectionValue)
    case place(Int)
}

/// One tab of a tab view: its page, its label in the bar — `nil` for a view
/// with no `.tabItem` — and what it is known by.
struct TabViewEntry<SelectionValue: Hashable> {
    var key: TabViewKey<SelectionValue>
    var label: AnyView?
    var content: AnyView
}

/// The tabs in a tab view's content, in order.
///
/// Nothing is built or laid out: this reads stored fields of the
/// structural views and the modifiers, and never asks a view for its
/// `body`. Each tab's page and label are then built where the tab view
/// places them, as `AnyView`s — the tabs are views of any types, as many as
/// a `ForEach` has elements.
@MainActor
func tabViewEntries<Content: View, SelectionValue: Hashable>(
    of content: Content,
    as type: SelectionValue.Type
) -> [TabViewEntry<SelectionValue>] {
    var found: [FoundTab<SelectionValue>] = []
    tabViewEntries(of: content, into: &found, implicitTag: nil)
    // A tag two tabs carry is the first one's: the second is known by its
    // place, so every tab can still be chosen from the bar.
    var tags: Set<SelectionValue> = []
    return found.enumerated().map { place, tab in
        if let tag = tab.tag, tags.insert(tag).inserted {
            return TabViewEntry(key: .tag(tag), label: tab.label, content: tab.content)
        }
        return TabViewEntry(key: .place(place), label: tab.label, content: tab.content)
    }
}

/// A tab as the walk finds it, before it is given its key.
struct FoundTab<SelectionValue: Hashable> {
    var tag: SelectionValue?
    var label: AnyView?
    var content: AnyView
}

/// Adds the tabs in `view` to `tabs`. `implicitTag` is the id of the
/// `ForEach` element `view` was built for, when that id is a selection
/// value — the tag of a tab in it that has none of its own.
@MainActor
func tabViewEntries<V: View, SelectionValue: Hashable>(
    of view: V,
    into tabs: inout [FoundTab<SelectionValue>],
    implicitTag: SelectionValue?
) {
    if let source = view as? TabViewContentSource {
        source._tabViewEntries(into: &tabs, implicitTag: implicitTag)
    } else {
        // Any other view is a tab as it stands, with no label.
        tabs.append(FoundTab(tag: implicitTag, label: nil, content: AnyView(view)))
    }
}

/// A view the tab-finding walk looks into, or that says something about
/// the tab it is.
@MainActor
protocol TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    )
}

/// A view wrapped in something that is not a tab of its own — a label, a
/// tag, a modifier: the tab is the whole of `view`, so it is drawn with
/// everything around it, and `change` adds what the wrapper says about it.
/// A wrapper over several tabs at once (`Group { … }.padding()`) is left
/// out, and the tabs inside stand as they are.
@MainActor
private func wrappedTabViewEntries<V: View, Content: View, SelectionValue: Hashable>(
    _ view: V,
    content: Content,
    into tabs: inout [FoundTab<SelectionValue>],
    implicitTag: SelectionValue?,
    change: (inout FoundTab<SelectionValue>) -> Void = { _ in }
) {
    var inner: [FoundTab<SelectionValue>] = []
    tabViewEntries(of: content, into: &inner, implicitTag: implicitTag)
    guard inner.count == 1, var tab = inner.first else {
        tabs += inner
        return
    }
    tab.content = AnyView(view)
    change(&tab)
    tabs.append(tab)
}

extension _TabItemView: TabViewContentSource {
    /// The outermost `.tabItem` is the tab's label.
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        wrappedTabViewEntries(self, content: content, into: &tabs, implicitTag: implicitTag) { tab in
            tab.label = AnyView(label)
        }
    }
}

extension _TagView: TabViewContentSource {
    /// The outermost `.tag` of the selection's type is the tab's. A tag of
    /// another type says nothing here.
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        let tag = tag(as: SelectionValue.self)
        wrappedTabViewEntries(self, content: content, into: &tabs, implicitTag: implicitTag) { tab in
            if let tag { tab.tag = tag }
        }
    }
}

extension EmptyView: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {}
}

extension TupleView: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        for view in repeat (each value) {
            tabViewEntries(of: view, into: &tabs, implicitTag: implicitTag)
        }
    }
}

extension _ViewArray: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        for element in elements {
            tabViewEntries(of: element, into: &tabs, implicitTag: implicitTag)
        }
    }
}

extension _ConditionalContent: TabViewContentSource where TrueContent: View, FalseContent: View {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        switch storage {
        case .trueContent(let content): tabViewEntries(of: content, into: &tabs, implicitTag: implicitTag)
        case .falseContent(let content): tabViewEntries(of: content, into: &tabs, implicitTag: implicitTag)
        }
    }
}

extension Optional: TabViewContentSource where Wrapped: View {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        if case .some(let wrapped) = self {
            tabViewEntries(of: wrapped, into: &tabs, implicitTag: implicitTag)
        }
    }
}

extension Group: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        tabViewEntries(of: content, into: &tabs, implicitTag: implicitTag)
    }
}

extension ForEach: TabViewContentSource {
    /// A tab per element's view, tagged with the element's id when that id
    /// is a selection value and the view carries no tag of its own.
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        for element in data {
            let id = identify(element) as? SelectionValue
            tabViewEntries(of: build(element), into: &tabs, implicitTag: id ?? implicitTag)
        }
    }
}

extension _ModifierView: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        wrappedTabViewEntries(self, content: content, into: &tabs, implicitTag: implicitTag)
    }
}

extension _DecoratedView: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        wrappedTabViewEntries(self, content: content, into: &tabs, implicitTag: implicitTag)
    }
}

extension ModifiedContent: TabViewContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        wrappedTabViewEntries(self, content: content, into: &tabs, implicitTag: implicitTag)
    }
}

// MARK: - The chosen tab

/// A tab chosen by its place in the bar, for a tab with no tag to set the
/// selection to. It stands until the selection changes: `selection` is what
/// the selection was when the tab was chosen, and a different one now means
/// something set it since, which is the newer choice.
struct _TabPlaceChoice<SelectionValue: Hashable>: Equatable {
    var key: TabViewKey<SelectionValue>
    var selection: SelectionValue?

    /// The tab that shows: the one chosen by its place, while that choice
    /// stands; the one tagged with the selection; the first one otherwise.
    static func chosen(
        among tabs: [TabViewEntry<SelectionValue>],
        selection: SelectionValue?,
        place: _TabPlaceChoice?
    ) -> TabViewKey<SelectionValue>? {
        if let place, place.selection == selection, tabs.contains(where: { $0.key == place.key }) {
            return place.key
        }
        if let selection, tabs.contains(where: { $0.key == .tag(selection) }) {
            return .tag(selection)
        }
        return tabs.first?.key
    }

    /// Choose `key`, as a press on its tab does: a tagged tab sets the
    /// selection, when there is one to set, and any other is kept by its
    /// place.
    @MainActor
    static func choose(
        _ key: TabViewKey<SelectionValue>,
        selection: Binding<SelectionValue>?,
        place: Binding<_TabPlaceChoice?>
    ) {
        if case .tag(let tag) = key, let selection {
            place.wrappedValue = nil
            selection.wrappedValue = tag
        } else {
            place.wrappedValue = _TabPlaceChoice(key: key, selection: selection?.wrappedValue)
        }
    }
}

/// Which of a tab view's tabs have been shown. A tab is built the first
/// time it is chosen and kept from then on, for as long as it is one of
/// the tabs. Held in the tab view's `@State` and written while its body
/// runs, which changes nothing anyone observes: the body that wrote it is
/// the one that reads it.
@MainActor
final class _TabPages<SelectionValue: Hashable> {
    private var shown: Set<TabViewKey<SelectionValue>> = []

    /// The tabs to keep in the tree, now that `chosen` shows.
    func show(
        _ chosen: TabViewKey<SelectionValue>?,
        among tabs: [TabViewEntry<SelectionValue>]
    ) -> [TabViewEntry<SelectionValue>] {
        shown.formIntersection(tabs.map(\.key))
        if let chosen { shown.insert(chosen) }
        return tabs.filter { shown.contains($0.key) }
    }
}

// MARK: - The bar

private struct TabBarEdgeKey: EnvironmentKey {
    /// Along the top on the desktop, along the bottom on a phone.
    static var defaultValue: VerticalEdge {
        #if os(iOS) || os(Android)
        .bottom
        #else
        .top
        #endif
    }
}

extension EnvironmentValues {
    /// The edge of a tab view its bar is along.
    var tabBarEdge: VerticalEdge {
        get { self[TabBarEdgeKey.self] }
        set { self[TabBarEdgeKey.self] = newValue }
    }
}

/// The bar along the top: the tabs side by side on one track in the
/// middle, the chosen one on the tint. A press on a tab chooses it.
@View
struct _TopTabBar<SelectionValue: Hashable> {
    let tabs: [TabViewEntry<SelectionValue>]
    let chosen: TabViewKey<SelectionValue>?
    let selection: Binding<SelectionValue>?
    @Binding var placeChoice: _TabPlaceChoice<SelectionValue>?

    @Environment(\.tint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let selection = self.selection
        let placeChoice = $placeChoice
        let isEnabled = self.isEnabled
        HStack(spacing: 2) {
            ForEach(tabs, id: \.key) { tab in
                let isChosen = tab.key == chosen
                HStack(spacing: 5) {
                    if let label = tab.label {
                        label
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isChosen ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .frame(minWidth: 44, minHeight: 26)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isChosen ? tint : AnyShapeStyle(.clear))
                )
                .onTapGesture {
                    guard isEnabled else { return }
                    _TabPlaceChoice<SelectionValue>.choose(tab.key, selection: selection, place: placeChoice)
                }
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 8).fill(.tertiaryBackground))
        .opacity(isEnabled ? 1 : 0.4)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
    }
}

/// The bar along the bottom: the tabs across the whole width, each as
/// wide as the next, the chosen one in the tint. A press on a tab chooses
/// it.
@View
struct _BottomTabBar<SelectionValue: Hashable> {
    static var height: Double { 49 }

    let tabs: [TabViewEntry<SelectionValue>]
    let chosen: TabViewKey<SelectionValue>?
    let selection: Binding<SelectionValue>?
    @Binding var placeChoice: _TabPlaceChoice<SelectionValue>?

    @Environment(\.tint) private var tint
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        let selection = self.selection
        let placeChoice = $placeChoice
        let isEnabled = self.isEnabled
        HStack(spacing: 0) {
            ForEach(tabs, id: \.key) { tab in
                let isChosen = tab.key == chosen
                VStack(spacing: 2) {
                    if let label = tab.label {
                        label
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isChosen ? tint : AnyShapeStyle(.secondary))
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: Self.height, maxHeight: Self.height)
                .contentShape(Rectangle())
                .onTapGesture {
                    guard isEnabled else { return }
                    _TabPlaceChoice<SelectionValue>.choose(tab.key, selection: selection, place: placeChoice)
                }
            }
        }
        .opacity(isEnabled ? 1 : 0.4)
        .background(.secondaryBackground, ignoresSafeAreaEdges: .bottom)
        .overlay(alignment: .top) {
            Rectangle().fill(.separator).frame(height: 1)
        }
    }
}
