//
//  Tab.swift
//  NucleantUI
//
//  `Tab`, `TabContent` and `TabContentBuilder`: a tab view's tabs written
//  as tabs, each with its value, its page and its label.
//

/// A tab of a `TabView`: its page, its label in the bar, and the value the
/// selection takes when it is chosen.
///
/// ```swift
/// TabView(selection: $page) {
///     Tab(value: Page.controls) {
///         ControlsPage()
///     } label: {
///         Text("Controls")
///     }
///     Tab(value: Page.physics) {
///         PhysicsPage()
///     } label: {
///         Text("Physics")
///     }
/// }
/// ```
///
/// A tab made without a value is for a tab view with no selection, which
/// keeps which tab is chosen itself.
public struct Tab<Value, Content, Label> {
    /// `nil` for a tab with no value: one whose `Value` is `Never`.
    let value: Value?
    let content: Content
    let label: Label
}

@MainActor
extension Tab: TabContent where Value: Hashable, Content: View, Label: View {
    public typealias TabValue = Value

    /// A tab the tab view shows when its selection is `value`.
    public init(
        value: Value,
        @ViewBuilder content: () -> Content,
        @ViewBuilder label: () -> Label
    ) {
        self.value = value
        self.content = content()
        self.label = label()
    }

    /// A tab the tab view shows when its optional selection is `value`.
    public init<V: Hashable>(
        value: V,
        @ViewBuilder content: () -> Content,
        @ViewBuilder label: () -> Label
    ) where Value == V? {
        self.value = value
        self.content = content()
        self.label = label()
    }

    /// A tab the tab view shows when its selection is `value`, with nothing
    /// in the bar for a label.
    public init(value: Value, @ViewBuilder content: () -> Content) where Label == EmptyView {
        self.value = value
        self.content = content()
        self.label = EmptyView()
    }

    /// A tab the tab view shows when its optional selection is `value`,
    /// with nothing in the bar for a label.
    public init<V: Hashable>(value: V, @ViewBuilder content: () -> Content) where Value == V?, Label == EmptyView {
        self.value = value
        self.content = content()
        self.label = EmptyView()
    }

    public var body: Tab<Value, Content, Label> { self }
}

@MainActor
extension Tab where Value == Never, Content: View, Label: View {
    /// A tab of a tab view with no selection.
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.value = nil
        self.content = content()
        self.label = label()
    }

    /// A tab of a tab view with no selection, with nothing in the bar for a
    /// label.
    public init(@ViewBuilder content: () -> Content) where Label == EmptyView {
        self.value = nil
        self.content = content()
        self.label = EmptyView()
    }
}

// MARK: - Tab content

/// The tabs of a `TabView`, as `TabContentBuilder` collects them.
///
/// A `Tab` is one; so are several of them in a builder block, and an `if`
/// between them. A type of your own is one by giving its tabs in `body`:
///
/// ```swift
/// struct LibraryTabs: TabContent {
///     var body: some TabContent<Page> {
///         Tab(value: Page.albums) { Albums() } label: { Text("Albums") }
///         Tab(value: Page.artists) { Artists() } label: { Text("Artists") }
///     }
/// }
/// ```
@MainActor
public protocol TabContent<TabValue> {
    /// The type of the selection the tabs are chosen by.
    associatedtype TabValue: Hashable where TabValue == Body.TabValue
    associatedtype Body: TabContent

    @TabContentBuilder<TabValue> var body: Body { get }
}

/// Builds the tabs of a `TabView` from a block of `Tab`s, each with a value
/// of the tab view's selection type.
@resultBuilder
public struct TabContentBuilder<TabValue: Hashable> {

    /// The tabs a builder block made, as the content of a `TabView`. It is
    /// never drawn itself: the tab view reads the tabs out of it.
    @View
    public struct Content<C: TabContent> {
        let content: C

        init(content: C, _viewID: ViewID) {
            self.content = content
            self._viewID = _viewID
        }

        public var body: Never { bodyUnavailable() }
    }

    @MainActor
    public static func buildExpression<C: TabContent>(_ content: C) -> C where C.TabValue == TabValue {
        content
    }

    /// One piece of tab content is the block's content as it is.
    @MainActor
    public static func buildBlock<C: TabContent>(_ content: C) -> C where C.TabValue == TabValue {
        content
    }

    @MainActor
    public static func buildBlock<each C: TabContent>(_ content: repeat each C) -> _TabContentTuple<TabValue, repeat each C> {
        _TabContentTuple(content: (repeat each content))
    }

    @MainActor
    public static func buildIf<C: TabContent>(_ content: C?) -> C? where C.TabValue == TabValue {
        content
    }

    @MainActor
    public static func buildEither<T: TabContent, F: TabContent>(
        first: T
    ) -> _ConditionalContent<T, F> where T.TabValue == TabValue, F.TabValue == TabValue {
        _ConditionalContent(storage: .trueContent(first))
    }

    @MainActor
    public static func buildEither<T: TabContent, F: TabContent>(
        second: F
    ) -> _ConditionalContent<T, F> where T.TabValue == TabValue, F.TabValue == TabValue {
        _ConditionalContent(storage: .falseContent(second))
    }
}

/// The tabs of one builder block, in order.
public struct _TabContentTuple<TabValue: Hashable, each C: TabContent>: TabContent {
    let content: (repeat each C)

    public var body: _TabContentTuple<TabValue, repeat each C> { self }
}

/// An `if` with no `else` among the tabs.
extension Optional: TabContent where Wrapped: TabContent {
    public typealias TabValue = Wrapped.TabValue

    public var body: Wrapped? { self }
}

/// An `if` … `else` among the tabs.
extension _ConditionalContent: TabContent
where TrueContent: TabContent, FalseContent: TabContent, TrueContent.TabValue == FalseContent.TabValue {
    public typealias TabValue = TrueContent.TabValue

    public var body: _ConditionalContent<TrueContent, FalseContent> { self }
}

// MARK: - Finding the tabs

/// Adds the tabs `content` gives to `tabs`: its own when it is one of the
/// kinds here, its `body`'s otherwise.
@MainActor
func tabViewEntries<C: TabContent, SelectionValue: Hashable>(
    ofTabs content: C,
    into tabs: inout [FoundTab<SelectionValue>]
) {
    if let source = content as? TabContentSource {
        source._tabViewEntries(into: &tabs)
    } else {
        tabViewEntries(ofTabs: content.body, into: &tabs)
    }
}

/// Tab content that is tabs itself, not something with a `body` of them.
@MainActor
protocol TabContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(into tabs: inout [FoundTab<SelectionValue>])
}

extension Tab: TabContentSource where Value: Hashable, Content: View, Label: View {
    /// A label of nothing is no label.
    func _tabViewEntries<SelectionValue: Hashable>(into tabs: inout [FoundTab<SelectionValue>]) {
        tabs.append(FoundTab(
            tag: value.flatMap { $0 as? SelectionValue },
            label: Label.self == EmptyView.self ? nil : AnyView(label),
            content: AnyView(content)
        ))
    }
}

extension _TabContentTuple: TabContentSource {
    func _tabViewEntries<SelectionValue: Hashable>(into tabs: inout [FoundTab<SelectionValue>]) {
        for tab in repeat (each content) {
            tabViewEntries(ofTabs: tab, into: &tabs)
        }
    }
}

extension Optional: TabContentSource where Wrapped: TabContent {
    func _tabViewEntries<SelectionValue: Hashable>(into tabs: inout [FoundTab<SelectionValue>]) {
        if case .some(let wrapped) = self {
            tabViewEntries(ofTabs: wrapped, into: &tabs)
        }
    }
}

extension _ConditionalContent: TabContentSource
where TrueContent: TabContent, FalseContent: TabContent, TrueContent.TabValue == FalseContent.TabValue {
    func _tabViewEntries<SelectionValue: Hashable>(into tabs: inout [FoundTab<SelectionValue>]) {
        switch storage {
        case .trueContent(let content): tabViewEntries(ofTabs: content, into: &tabs)
        case .falseContent(let content): tabViewEntries(ofTabs: content, into: &tabs)
        }
    }
}

extension TabContentBuilder.Content: TabViewContentSource {
    /// The tabs the builder block made.
    func _tabViewEntries<SelectionValue: Hashable>(
        into tabs: inout [FoundTab<SelectionValue>],
        implicitTag: SelectionValue?
    ) {
        tabViewEntries(ofTabs: content, into: &tabs)
    }
}

// MARK: - A tab view of tabs

@MainActor
extension TabView {
    /// A tab view of `Tab`s, showing the one whose value `selection` is.
    public init<C: TabContent>(
        selection: Binding<SelectionValue>,
        _viewID: ViewID = #viewID,
        @TabContentBuilder<SelectionValue> content: () -> C
    ) where Content == TabContentBuilder<SelectionValue>.Content<C> {
        self.init(tabs: TabContentBuilder<SelectionValue>.Content(content: content(), _viewID: _viewID), selection: selection, _viewID: _viewID)
    }

    /// A tab view of `Tab`s that keeps which one is chosen itself.
    public init<C: TabContent>(
        _viewID: ViewID = #viewID,
        @TabContentBuilder<Never> content: () -> C
    ) where SelectionValue == Never, Content == TabContentBuilder<Never>.Content<C> {
        self.init(tabs: TabContentBuilder<Never>.Content(content: content(), _viewID: _viewID), selection: nil, _viewID: _viewID)
    }
}
