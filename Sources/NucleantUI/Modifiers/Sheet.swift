//
//  Sheet.swift
//  NucleantUI
//
//  `.sheet(isPresented:onDismiss:content:)` and
//  `.sheet(item:onDismiss:content:)`. While the binding says so the host
//  draws the content on a card over its window, on a scrim that dims what
//  is under it: across the bottom of a narrow window, up to near its top;
//  in the middle of a wider one, as large as the content asks to be within
//  a form's size. The card comes up from the bottom edge and leaves the
//  same way. A press outside it dismisses it, and so does Escape, unless
//  the content has `.interactiveDismissDisabled()`.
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
/// sheet goes.
@View
struct SheetLayer<Content: View> {
    let content: Content

    /// What the placement tells the card it places.
    @State private var geometry = SheetGeometry()

    var body: some View {
        content
            ._sheetCard(geometry)
            ._sheetPlaced(geometry)
    }
}

/// What a sheet's placement works out for its card to draw by.
@MainActor
final class SheetGeometry {
    /// How far the card's shape goes on past its bottom edge: its corner
    /// radius where the card sits on the window's bottom edge — only the
    /// top corners then show rounded — and nothing where it floats.
    var overhang = 0.0

    init() {}
}

extension View {
    /// Places this view — a sheet's card — where a sheet goes in the
    /// window this fills.
    func _sheetPlaced(_ geometry: SheetGeometry) -> some View {
        _ModifierView(content: self, modifier: SheetPlacementModifier(geometry: geometry))
    }

    /// Draws this view — a sheet's content — on a sheet's card.
    func _sheetCard(_ geometry: SheetGeometry) -> some View {
        _ModifierView(content: self, modifier: SheetCardModifier(geometry: geometry))
    }
}

/// `_sheetPlaced(_:)`.
struct SheetPlacementModifier: PrimitiveModifier {
    let geometry: SheetGeometry

    func makeContent(_ context: inout BuildContext) -> SheetPlacementContent {
        SheetPlacementContent(geometry: geometry)
    }

    func _isEquivalent(to other: SheetPlacementModifier) -> Bool {
        geometry === other.geometry
    }
}

/// Fills the window, and puts its child — the card — where a sheet goes.
///
/// In a window narrower than `compactWidth` the card is as wide as the
/// window and runs from near its top down to its bottom edge, its content
/// kept clear of the safe area at the bottom and the sides. In a wider one
/// the card is in the middle of the safe area, the size its content asks
/// for when offered a form's size: content that takes what it is offered
/// gets the form, content with a size of its own gets a card that fits it.
struct SheetPlacementContent: NodeContent {
    let geometry: SheetGeometry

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
        let safeArea = context.safeArea
        let insets = safeArea.total
        var inside = context
        let frame: Rect
        if rect.width < Self.compactWidth {
            let top = min(rect.minY + insets.top + Self.topGap, rect.maxY)
            frame = Rect(x: rect.minX, y: top, width: rect.width, height: rect.maxY - top)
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
            geometry.overhang = SheetCardContent.cornerRadius
        } else {
            let area = rect.insetBy(insets).insetBy(Self.margin)
            let offered = Size(
                width: max(0, min(Self.formSize.width, area.width)),
                height: max(0, min(Self.formSize.height, area.height))
            )
            var size = card.sizeThatFits(ProposedSize(offered))
            size.width = max(0, min(size.width, area.width))
            size.height = max(0, min(size.height, area.height))
            frame = Rect(
                x: (area.midX - size.width / 2).rounded(),
                y: (area.midY - size.height / 2).rounded(),
                width: size.width,
                height: size.height
            )
            // Inside the safe area on every side: none of it is the card's.
            inside.safeArea = .none
            geometry.overhang = 0
        }
        card.place(in: frame, proposal: ProposedSize(frame.size), context: inside, into: &list)
    }
}

/// `_sheetCard(_:)`. Built again whenever its parent is — the card's
/// colors are resolved where it is built.
struct SheetCardModifier: PrimitiveModifier {
    let geometry: SheetGeometry

    func makeContent(_ context: inout BuildContext) -> SheetCardContent {
        SheetCardContent(
            geometry: geometry,
            fill: BackgroundStyle.secondaryBackground.paint(in: context.environment),
            stroke: SeparatorShapeStyle().paint(in: context.environment)
        )
    }

    func _isEquivalent(to other: SheetCardModifier) -> Bool { false }
}

/// A sheet's card: a rounded panel the size it is placed at, with the
/// content in the middle of what the safe area leaves of it, cut to the
/// panel. A press on the card stops there — it is not a press outside the
/// sheet.
struct SheetCardContent: NodeContent {
    let geometry: SheetGeometry
    let fill: _ResolvedPaint
    let stroke: _ResolvedPaint
    let target = HitTarget(onPress: { _ in })

    static let cornerRadius = 14.0

    var hitTarget: HitTarget? { target }
    var clipsChildren: Bool { true }

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        node.singleChild?.sizeThatFits(proposal) ?? proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        let radius = Self.cornerRadius
        let floats = geometry.overhang == 0
        let shape = Rect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height + geometry.overhang)
        list.append(.shape(ShapeDraw(
            path: Path(roundedRect: shape, cornerRadius: radius),
            bounds: shape,
            fill: context.resolve(fill)
        )), under: context.drawState)

        if let child = node.singleChild {
            let inner = rect.insetBy(context.safeArea.total)
            let offered = ProposedSize(inner.size)
            var size = child.sizeThatFits(offered)
            size.width = max(0, min(size.width, inner.width))
            size.height = max(0, min(size.height, inner.height))
            let frame = Rect(
                x: inner.midX - size.width / 2,
                y: inner.midY - size.height / 2,
                width: size.width,
                height: size.height
            )
            child.place(
                in: frame,
                proposal: offered,
                context: context.clipped(to: shape, cornerRadius: radius),
                into: &list
            )
        }

        // A floating card is outlined, as a popover's panel is.
        if floats {
            list.append(.shape(ShapeDraw(
                path: Path(roundedRect: shape, cornerRadius: radius),
                bounds: shape,
                stroke: context.resolve(stroke),
                strokeStyle: StrokeStyle(lineWidth: 1)
            )), under: context.drawState)
        }
    }
}
