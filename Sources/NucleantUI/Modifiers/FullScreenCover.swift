//
//  FullScreenCover.swift
//  NucleantUI
//
//  `.fullScreenCover(isPresented:onDismiss:content:)` and
//  `.fullScreenCover(item:onDismiss:content:)`. While the binding says so
//  the host draws the content over the whole of its window, on a page of
//  the window's own background, laid out inside the safe area as the app's
//  root is. The page comes up from the bottom edge and leaves the same way.
//  Only the content puts it away — by its binding, or with `dismiss`. The
//  content can give the page a `.presentationBackground` of its own.
//

extension View {

    /// Presents a modal view that covers as much of the screen as
    /// possible when binding to a Boolean value you provide is true.
    ///
    /// Use this method to show a modal view that covers as much of the
    /// screen as possible. The example below displays a custom view when
    /// the user toggles the value of the `isPresenting` binding:
    ///
    /// ```swift
    /// @View
    /// struct FullScreenCoverPresentedOnDismiss {
    ///     @State private var isPresenting = false
    ///
    ///     var body: some View {
    ///         Button("Present Full-Screen Cover") {
    ///             isPresenting.toggle()
    ///         }
    ///         .fullScreenCover(isPresented: $isPresenting, onDismiss: didDismiss) {
    ///             VStack {
    ///                 Text("A full-screen modal view.")
    ///                     .font(.title)
    ///                 Text("Tap to Dismiss")
    ///             }
    ///             .onTapGesture { isPresenting.toggle() }
    ///             .foregroundColor(.white)
    ///             .frame(maxWidth: .infinity, maxHeight: .infinity)
    ///             .background(Color.blue)
    ///             .ignoresSafeArea(edges: .all)
    ///         }
    ///     }
    ///
    ///     func didDismiss() {
    ///         // Handle the dismissing action.
    ///     }
    /// }
    /// ```
    ///
    /// The content is built in the environment of this view, with
    /// `dismiss` and `isPresented` set for the cover. While the cover is
    /// up, nothing under it takes input.
    ///
    /// - Parameters:
    ///   - isPresented: A binding to a Boolean value that determines whether
    ///     to present the sheet.
    ///   - onDismiss: The closure to execute when dismissing the modal view.
    ///   - content: A closure that returns the content of the modal view.
    public func fullScreenCover<Content: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        FullScreenCoverModifier(presenter: self, isPresented: isPresented, onDismiss: onDismiss, cover: content)
    }

    /// Presents a modal view that covers as much of the screen as
    /// possible using the binding you provide as a data source for the
    /// sheet's content.
    ///
    /// Use this method to display a modal view that covers as much of the
    /// screen as possible. In the example below a custom structure —
    /// `CoverData` — provides data for the full-screen view to display in
    /// the `content` closure when the user clicks or taps the
    /// "Present Full-Screen Cover With Data" button:
    ///
    /// ```swift
    /// @View
    /// struct FullScreenCoverItemOnDismissContent {
    ///     @State private var coverData: CoverData?
    ///
    ///     var body: some View {
    ///         Button("Present Full-Screen Cover With Data") {
    ///             coverData = CoverData(body: "Custom Data")
    ///         }
    ///         .fullScreenCover(item: $coverData, onDismiss: didDismiss) { details in
    ///             VStack(spacing: 20) {
    ///                 Text("\(details.body)")
    ///             }
    ///             .onTapGesture { coverData = nil }
    ///         }
    ///     }
    ///
    ///     func didDismiss() {
    ///         // Dismissing action.
    ///     }
    /// }
    ///
    /// struct CoverData: Identifiable {
    ///     var id: String { body }
    ///     let body: String
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - item: A binding to an optional source of truth for the sheet.
    ///     When `item` is non-`nil`, the system passes the contents to
    ///     the modifier's closure. You display this content in a sheet that
    ///     you create that the system displays to the user. If `item`
    ///     changes, the system dismisses the currently displayed sheet and
    ///     replaces it with a new one using the same process.
    ///   - onDismiss: The closure to execute when dismissing the modal view.
    ///   - content: A closure returning the content of the modal view.
    public func fullScreenCover<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        ItemFullScreenCoverModifier(presenter: self, item: item, onDismiss: onDismiss, cover: content)
    }
}

/// `.fullScreenCover(isPresented:onDismiss:content:)`: keeps the host's
/// stack in step with the binding.
@View
struct FullScreenCoverModifier<Presenter: View, Cover: View> {
    let presenter: Presenter
    let isPresented: Binding<Bool>
    let onDismiss: (() -> Void)?
    let cover: () -> Cover

    /// Identity across rebuilds — see `PresentationSource`.
    @State private var source = PresentationSource()

    var body: some View {
        let isPresented = self.isPresented
        let isShown = isPresented.wrappedValue
        presenter._presents(
            isShown ? AnyView(FullScreenCoverLayer(content: cover())) : nil,
            id: isShown ? PresentationID(source: ObjectIdentifier(source), item: nil) : nil,
            from: source,
            dismissesInteractively: false,
            dismiss: { isPresented.wrappedValue = false },
            onDismiss: onDismiss
        )
    }
}

/// `.fullScreenCover(item:onDismiss:content:)`: keeps the host's stack in
/// step with the binding's item — one presentation for each item, by its
/// id.
@View
struct ItemFullScreenCoverModifier<Presenter: View, Item: Identifiable, Cover: View> {
    let presenter: Presenter
    let item: Binding<Item?>
    let onDismiss: (() -> Void)?
    let cover: (Item) -> Cover

    /// Identity across rebuilds — see `PresentationSource`.
    @State private var source = PresentationSource()

    var body: some View {
        let item = self.item
        let shown = item.wrappedValue
        presenter._presents(
            shown.map { AnyView(FullScreenCoverLayer(content: cover($0))) },
            id: shown.map { PresentationID(source: ObjectIdentifier(source), item: AnyHashable($0.id)) },
            from: source,
            dismissesInteractively: false,
            dismiss: { item.wrappedValue = nil },
            onDismiss: onDismiss
        )
    }
}

// MARK: - The layer

/// A full-screen cover over the window: the content on its page.
@View
struct FullScreenCoverLayer<Content: View> {
    let content: Content

    /// Where the content files a `.presentationBackground` view.
    @State private var background = PresentationBackgroundSlot()

    var body: some View {
        FullScreenCoverPage(
            content: content._presentationBackgroundSlot(background),
            backdrop: PresentationBackdrop(slot: background)
        )
    }
}

/// A full-screen cover's page, with the content — child `[0]` — and behind
/// it what the content gave as its `.presentationBackground` view — child
/// `[1]`, built after the content so it finds what the content filed.
/// Built again whenever its parent is: the page's color is resolved where
/// it is built.
@View
struct FullScreenCoverPage<Content: View> {
    let content: Content
    let backdrop: PresentationBackdrop

    var body: Never { bodyUnavailable() }

    func _isEquivalent(to other: FullScreenCoverPage<Content>) -> Bool { false }
}

extension FullScreenCoverPage: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        let fill = BackgroundStyle().paint(in: context.environment)
        let content = context.child(0) { ctx in buildNode(self.content, &ctx) }
        let backdrop = context.child(1) { ctx in buildNode(self.backdrop, &ctx) }
        return ContentNode(content: FullScreenCoverPageContent(fill: fill), children: [content, backdrop])
    }
}

/// A full-screen cover's page over all of the window, filled with the
/// content's `.presentationBackground` — a style, a view over all of it,
/// or both — or the window's background when it has none; the content in
/// the middle of its safe area — which is the content's to reach out into
/// with `.ignoresSafeArea`, as the root view's is. A press anywhere on the
/// page stops there.
struct FullScreenCoverPageContent: NodeContent {
    /// The window's background, for a page the content gives none.
    let fill: _ResolvedPaint
    let target = HitTarget(onPress: { _ in })

    var hitTarget: HitTarget? { target }
    var clipsChildren: Bool { true }

    /// The background view first: it is drawn under the content, and the
    /// content is hit first.
    func hitTestOrder(node: ViewNode) -> [ViewNode]? {
        guard node.children.count == 2 else { return nil }
        return [node.children[1], node.children[0]]
    }

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        guard node.children.count == 2 else { return }
        let content = node.children[0]
        let backdrop = node.children[1]
        let cut = context.clipped(to: rect)

        // What the content gave as its background; the window's when it
        // gave nothing.
        let style = content.preference(PresentationBackgroundStyleKey.self) ?? nil
        let hasView = backdrop.singleChild != nil
        if let paint = style ?? (hasView ? nil : fill) {
            list.append(.shape(ShapeDraw(
                path: Path(rect),
                bounds: rect,
                fill: context.resolve(paint)
            )), under: context.drawState)
        }
        if hasView {
            backdrop.place(in: rect, proposal: ProposedSize(rect.size), context: cut, into: &list)
        }

        let safe = rect.insetBy(context.safeArea.total)
        let offered = ProposedSize(safe.size)
        var size = content.sizeThatFits(offered)
        size.width = max(0, min(size.width, safe.width))
        size.height = max(0, min(size.height, safe.height))
        let frame = Rect(
            x: safe.midX - size.width / 2,
            y: safe.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        content.place(in: frame, proposal: offered, context: cut, into: &list)
    }
}
