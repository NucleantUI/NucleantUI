//
//  Sheet.swift
//  NucleantUI
//
//  `.sheet(isPresented:onDismiss:content:)` and
//  `.sheet(item:onDismiss:content:)`. While the binding says so the host
//  draws the content on a card over its window, on a scrim that dims what
//  is under it: across the bottom of a narrow window, at the heights its
//  `.presentationDetents` give, up to near the window's top; in the middle
//  of a wider one, as large as the content asks to be within a form's size.
//  The card comes up from the bottom edge and leaves the same way. A press
//  outside it dismisses it, and so does Escape, and so does dragging it
//  down (SheetInteraction.swift), unless the content has
//  `.interactiveDismissDisabled()`. The content can give the card a
//  `.presentationBackground` and a `.presentationCornerRadius` of its own.
//

extension View {

    /// Presents a sheet when a binding to a Boolean value that you
    /// provide is true.
    ///
    /// Use this method when you want to present a modal view to the
    /// user when a Boolean value you provide is true. The example
    /// below displays a modal view of the mockup for a software license
    /// agreement when the user toggles the `isShowingSheet` variable by
    /// clicking or tapping on the "Show License Agreement" button:
    ///
    /// ```swift
    /// @View
    /// struct ShowLicenseAgreement {
    ///     @State private var isShowingSheet = false
    ///
    ///     var body: some View {
    ///         Button("Show License Agreement") {
    ///             isShowingSheet.toggle()
    ///         }
    ///         .sheet(isPresented: $isShowingSheet, onDismiss: didDismiss) {
    ///             VStack {
    ///                 Text("License Agreement")
    ///                     .font(.title)
    ///                     .padding(50)
    ///                 Button("Dismiss") { isShowingSheet.toggle() }
    ///             }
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
    /// `dismiss` and `isPresented` set for the sheet. While the sheet is
    /// up, nothing under it takes input.
    ///
    /// - Parameters:
    ///   - isPresented: A binding to a Boolean value that determines whether
    ///     to present the sheet that you create in the modifier's
    ///     `content` closure.
    ///   - onDismiss: The closure to execute when dismissing the sheet.
    ///   - content: A closure that returns the content of the sheet.
    public func sheet<Content: View>(
        isPresented: Binding<Bool>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        SheetModifier(presenter: self, isPresented: isPresented, onDismiss: onDismiss, sheet: content)
    }

    /// Presents a sheet using the given item as a data source
    /// for the sheet's content.
    ///
    /// Use this method when you need to present a modal view with content
    /// from a custom data source. The example below shows a custom data
    /// source `InventoryItem` that the `content` closure uses to populate
    /// the display the action sheet shows to the user:
    ///
    /// ```swift
    /// @View
    /// struct ShowPartDetail {
    ///     @State private var sheetDetail: InventoryItem?
    ///
    ///     var body: some View {
    ///         Button("Show Part Details") {
    ///             sheetDetail = InventoryItem(
    ///                 id: "0123456789",
    ///                 partNumber: "Z-1234A",
    ///                 quantity: 100,
    ///                 name: "Widget")
    ///         }
    ///         .sheet(item: $sheetDetail, onDismiss: didDismiss) { detail in
    ///             VStack(alignment: .leading, spacing: 20) {
    ///                 Text("Part Number: \(detail.partNumber)")
    ///                 Text("Name: \(detail.name)")
    ///                 Text("Quantity On-Hand: \(detail.quantity)")
    ///             }
    ///             .onTapGesture { sheetDetail = nil }
    ///         }
    ///     }
    ///
    ///     func didDismiss() {
    ///         // Handle the dismissing action.
    ///     }
    /// }
    ///
    /// struct InventoryItem: Identifiable {
    ///     var id: String
    ///     let partNumber: String
    ///     let quantity: Int
    ///     let name: String
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - item: A binding to an optional source of truth for the sheet.
    ///     When `item` is non-`nil`, the system passes the item's content to
    ///     the modifier's closure. You display this content in a sheet that
    ///     you create that the system displays to the user. If `item`
    ///     changes, the system dismisses the sheet and replaces it with a
    ///     new one using the same process.
    ///   - onDismiss: The closure to execute when dismissing the sheet.
    ///   - content: A closure returning the content of the sheet.
    public func sheet<Item: Identifiable, Content: View>(
        item: Binding<Item?>,
        onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Content
    ) -> some View {
        ItemSheetModifier(presenter: self, item: item, onDismiss: onDismiss, sheet: content)
    }
}

/// `.sheet(isPresented:onDismiss:content:)`: keeps the host's stack in step
/// with the binding.
@View
struct SheetModifier<Presenter: View, Sheet: View> {
    let presenter: Presenter
    let isPresented: Binding<Bool>
    let onDismiss: (() -> Void)?
    let sheet: () -> Sheet

    /// Identity across rebuilds — see `PresentationSource`.
    @State private var source = PresentationSource()

    var body: some View {
        let isPresented = self.isPresented
        let isShown = isPresented.wrappedValue
        presenter._presents(
            isShown ? AnyView(SheetLayer(content: sheet())) : nil,
            id: isShown ? PresentationID(source: ObjectIdentifier(source), item: nil) : nil,
            from: source,
            dismissesInteractively: true,
            dismiss: { isPresented.wrappedValue = false },
            onDismiss: onDismiss
        )
    }
}

/// `.sheet(item:onDismiss:content:)`: keeps the host's stack in step with
/// the binding's item — one presentation for each item, by its id.
@View
struct ItemSheetModifier<Presenter: View, Item: Identifiable, Sheet: View> {
    let presenter: Presenter
    let item: Binding<Item?>
    let onDismiss: (() -> Void)?
    let sheet: (Item) -> Sheet

    /// Identity across rebuilds — see `PresentationSource`.
    @State private var source = PresentationSource()

    var body: some View {
        let item = self.item
        let shown = item.wrappedValue
        presenter._presents(
            shown.map { AnyView(SheetLayer(content: sheet($0))) },
            id: shown.map { PresentationID(source: ObjectIdentifier(source), item: AnyHashable($0.id)) },
            from: source,
            dismissesInteractively: true,
            dismiss: { item.wrappedValue = nil },
            onDismiss: onDismiss
        )
    }
}

// MARK: - The layer

/// A sheet over the window: the content on its card, the card where a
/// sheet goes, moved by the drag.
@View
struct SheetLayer<Content: View> {
    let content: Content

    /// Where the sheet rests and how far it is dragged; what the
    /// placement tells the card it places.
    @State private var interaction = SheetInteraction()

    /// Where the content files a `.presentationBackground` view.
    @State private var background = PresentationBackgroundSlot()

    var body: some View {
        SheetCard(
            content: content._presentationBackgroundSlot(background),
            backdrop: PresentationBackdrop(slot: background),
            interaction: interaction
        )
            ._sheetPlaced(
                interaction,
                dragOffset: interaction.dragOffset,
                ownSelection: interaction.ownSelection
            )
    }
}

extension View {
    /// Places this view — a sheet's card — where a sheet goes in the
    /// window this fills: at the detent the sheet rests at, dragged
    /// `dragOffset` from there.
    func _sheetPlaced(
        _ interaction: SheetInteraction,
        dragOffset: Double,
        ownSelection: PresentationDetent?
    ) -> some View {
        _ModifierView(content: self, modifier: SheetPlacementModifier(
            interaction: interaction,
            dragOffset: dragOffset,
            ownSelection: ownSelection
        ))
    }
}

/// `_sheetPlaced(_:dragOffset:ownSelection:)`.
struct SheetPlacementModifier: PrimitiveModifier {
    let interaction: SheetInteraction
    let dragOffset: Double
    let ownSelection: PresentationDetent?

    func makeContent(_ context: inout BuildContext) -> SheetPlacementContent {
        // The sheet is built inside its presentation's environment, whose
        // `dismiss` is that presentation's.
        let source = context.environment.dismiss.source
        interaction.source = source
        source?.interaction = interaction
        return SheetPlacementContent(
            interaction: interaction,
            dragOffset: dragOffset,
            ownSelection: ownSelection
        )
    }

    func _isEquivalent(to other: SheetPlacementModifier) -> Bool {
        interaction === other.interaction
            && dragOffset == other.dragOffset
            && ownSelection == other.ownSelection
    }
}

/// Fills the window, and puts its child — the card — where a sheet goes.
///
/// In a window narrower than `compactWidth` the card is as wide as the
/// window and runs up from its bottom edge to the detent it rests at — the
/// detents the content gives with `.presentationDetents`, or the largest,
/// near the window's top — its content kept clear of the safe area at the
/// bottom and the sides. In a wider one the card is in the middle of the
/// safe area, the size its content asks for when offered a form's size:
/// content that takes what it is offered gets the form, content with a
/// size of its own gets a card that fits it.
///
/// Either way the drag moves it, as `SheetInteraction` works out.
struct SheetPlacementContent: NodeContent {
    let interaction: SheetInteraction
    let dragOffset: Double
    let ownSelection: PresentationDetent?

    /// A window at least this wide has its sheets in the middle.
    static let compactWidth = 600.0
    /// What the content of a sheet in the middle is offered.
    static let formSize = Size(width: 540, height: 620)
    /// Kept between a sheet in the middle and the safe area's edges.
    static let margin = 24.0
    /// Left above a sheet along the bottom, under the top safe area.
    static let topGap = 24.0

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        guard let card = node.singleChild else { return }
        let asked = card.preference(PresentationCornerRadiusKey.self) ?? nil
        interaction.cornerRadius = max(0, asked ?? SheetCardContent.cornerRadius)
        let safeArea = context.safeArea
        let insets = safeArea.total
        var inside = context
        let frame: Rect
        if rect.width < Self.compactWidth {
            frame = interaction.placeAlongBottom(
                in: rect,
                top: min(rect.minY + insets.top + Self.topGap, rect.maxY),
                bottomInset: insets.bottom,
                detents: card.preference(PresentationDetentsKey.self) ?? nil,
                dragIndicator: card.preference(PresentationDragIndicatorKey.self) ?? .automatic,
                contentInteraction: card.preference(PresentationContentInteractionKey.self) ?? .automatic,
                dragOffset: dragOffset,
                ownSelection: ownSelection
            )
            // The card is under the top safe area, and on the others.
            inside.safeArea = SafeArea(
                container: frame,
                elements: safeArea.elements.map { element in
                    var element = element
                    element.insets.top = 0
                    return element
                },
                tolerance: safeArea.tolerance
            )
            interaction.overhang = interaction.cornerRadius
        } else {
            let area = rect.insetBy(insets).insetBy(Self.margin)
            let offered = Size(
                width: max(0, min(Self.formSize.width, area.width)),
                height: max(0, min(Self.formSize.height, area.height))
            )
            var size = card.sizeThatFits(ProposedSize(offered))
            size.width = max(0, min(size.width, area.width))
            size.height = max(0, min(size.height, area.height))
            let resting = Rect(
                x: (area.midX - size.width / 2).rounded(),
                y: (area.midY - size.height / 2).rounded(),
                width: size.width,
                height: size.height
            )
            frame = interaction.placeFloating(
                resting,
                dragIndicator: card.preference(PresentationDragIndicatorKey.self) ?? .automatic,
                dragOffset: dragOffset
            )
            // Inside the safe area on every side: none of it is the card's.
            inside.safeArea = .none
            interaction.overhang = 0
        }
        interaction.cardFrame = frame
        card.place(in: frame, proposal: ProposedSize(frame.size), context: inside, into: &list)
    }
}

/// A sheet's card, with the content — child `[0]` — and behind it what the
/// content gave as its `.presentationBackground` view — child `[1]`, built
/// after the content so it finds what the content filed. Built again
/// whenever its parent is: the card's colors are resolved where it is
/// built.
@View
struct SheetCard<Content: View> {
    let content: Content
    let backdrop: PresentationBackdrop
    let interaction: SheetInteraction

    var body: Never { bodyUnavailable() }

    func _isEquivalent(to other: SheetCard<Content>) -> Bool { false }
}

extension SheetCard: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        let environment = context.environment
        let content = context.child(0) { ctx in buildNode(self.content, &ctx) }
        let backdrop = context.child(1) { ctx in buildNode(self.backdrop, &ctx) }
        return ContentNode(
            content: SheetCardContent(
                interaction: interaction,
                fill: BackgroundStyle.secondaryBackground.paint(in: environment),
                stroke: SeparatorShapeStyle().paint(in: environment),
                indicator: HierarchicalShapeStyle.tertiary.paint(in: environment)
            ),
            children: [content, backdrop]
        )
    }
}

/// A sheet's card: a rounded panel the size it is placed at, filled with
/// the content's `.presentationBackground` — a style, a view over all of
/// it, or both — or the system's background when it has none; the content
/// in the middle of what the safe area leaves of it, cut to the panel;
/// and — when it rests at more than one detent, or the content asks for
/// it — a drag indicator along its top. A press on the card stops there:
/// it is not a press outside the sheet.
struct SheetCardContent: NodeContent {
    let interaction: SheetInteraction
    /// The system's background, for a card the content gives none.
    let fill: _ResolvedPaint
    let stroke: _ResolvedPaint
    let indicator: _ResolvedPaint
    let target = HitTarget(onPress: { _ in })

    /// The radius a card has unless its content asks for another.
    static let cornerRadius = 14.0
    static let indicatorSize = Size(width: 36, height: 5)
    /// From the card's top edge to the indicator's.
    static let indicatorInset = 5.0
    /// Where a press is on the indicator: this much of the card's top,
    /// around its middle.
    static let indicatorReach = Size(width: 80, height: 22)

    var hitTarget: HitTarget? { target }
    var clipsChildren: Bool { true }

    /// The background view first: it is drawn under the content, and the
    /// content is hit first.
    func hitTestOrder(node: ViewNode) -> [ViewNode]? {
        guard node.children.count == 2 else { return nil }
        return [node.children[1], node.children[0]]
    }

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        node.children.first?.sizeThatFits(proposal) ?? proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        guard node.children.count == 2 else { return }
        let content = node.children[0]
        let backdrop = node.children[1]
        let radius = interaction.cornerRadius
        let floats = interaction.overhang == 0
        let shape = Rect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + interaction.overhang)
        let cut = context.clipped(to: shape, cornerRadius: radius)

        // What the content gave as its background; the system's when it
        // gave nothing.
        let style = content.preference(PresentationBackgroundStyleKey.self) ?? nil
        let hasView = backdrop.singleChild != nil
        if let paint = style ?? (hasView ? nil : fill) {
            list.append(.shape(ShapeDraw(
                path: Path(roundedRect: shape, cornerRadius: radius),
                bounds: shape,
                fill: context.resolve(paint)
            )), under: context.drawState)
        }
        if hasView {
            backdrop.place(in: shape, proposal: ProposedSize(shape.size), context: cut, into: &list)
        }

        let inner = rect.insetBy(context.safeArea.total)
        let offered = ProposedSize(inner.size)
        var size = content.sizeThatFits(offered)
        size.width = max(0, min(size.width, inner.width))
        size.height = max(0, min(size.height, inner.height))
        let frame = Rect(
            x: inner.midX - size.width / 2,
            y: inner.midY - size.height / 2,
            width: size.width,
            height: size.height
        )
        content.place(in: frame, proposal: offered, context: cut, into: &list)

        // Over the content, as the system's is.
        if interaction.showsDragIndicator {
            let size = Self.indicatorSize
            let bar = Rect(
                x: rect.midX - size.width / 2,
                y: rect.minY + Self.indicatorInset,
                width: size.width,
                height: size.height
            )
            list.append(.shape(ShapeDraw(
                path: Path(roundedRect: bar, cornerRadius: size.height / 2),
                bounds: bar,
                fill: context.resolve(indicator)
            )), under: context.drawState)
        }

        // A floating card of the system's background is outlined, as a
        // popover's panel is; one the content fills is all the content's.
        if floats, style == nil, !hasView {
            list.append(.shape(ShapeDraw(
                path: Path(roundedRect: shape, cornerRadius: radius),
                bounds: shape,
                stroke: context.resolve(stroke),
                strokeStyle: StrokeStyle(lineWidth: 1)
            )), under: context.drawState)
        }
    }
}
