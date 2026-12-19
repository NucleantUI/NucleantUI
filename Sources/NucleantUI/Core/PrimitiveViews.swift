//
//  PrimitiveViews.swift
//  NucleantUI
//
//  The structural views `@ViewBuilder` produces, plus type erasure. None of
//  them draw anything themselves — each contributes children to the layout
//  tree, transparently where a stack should treat those children as its own
//  (see `ViewNode.isTransparent`).
//

import NucleantWindow

/// A view that displays nothing.
public struct EmptyView: View, Equatable {
    public init() {}
    public var body: Never { bodyUnavailable() }
}

extension EmptyView: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        ContentNode(content: GroupContent(), children: [])
    }
}

/// Several child views produced by one `@ViewBuilder` block.
public struct TupleView<each T: View>: View {
    public let value: (repeat each T)

    public init(_ value: (repeat each T)) {
        self.value = (repeat each value)
    }

    public var body: Never { bodyUnavailable() }
}

extension TupleView: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        var children: [ViewNode] = []
        var index = 0
        for view in repeat (each value) {
            children.append(context.child(index) { ctx in buildNode(view, &ctx) })
            index += 1
        }
        return ContentNode(content: GroupContent(), children: children)
    }
}

/// `@ViewBuilder`'s `for` loop support.
public struct _ViewArray<Content: View>: View {
    public let elements: [Content]

    public init(_ elements: [Content]) {
        self.elements = elements
    }

    public var body: Never { bodyUnavailable() }
}

extension _ViewArray: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        let built = elements.enumerated().map { index, element in
            let isNew = context.isNewChild(at: index)
            let node = context.child(index) { ctx in buildNode(element, &ctx) }
            return (index: index, node: node, isNew: isNew)
        }
        return ContentNode(content: GroupContent(), children: context.transitionChildren(built))
    }
}

/// One of two branches of an `if`/`else` in a builder. A view when both
/// branches are views; `Commands.swift` makes it commands the same way.
@MainActor
public struct _ConditionalContent<TrueContent, FalseContent> {
    @frozen
    public enum Storage {
        case trueContent(TrueContent)
        case falseContent(FalseContent)
    }

    public let storage: Storage

    public init(storage: Storage) {
        self.storage = storage
    }
}

extension _ConditionalContent: ViewInput where TrueContent: View, FalseContent: View {}
extension _ConditionalContent: View where TrueContent: View, FalseContent: View {
    public var body: Never { bodyUnavailable() }
}

extension _ConditionalContent: BuiltinView where TrueContent: View, FalseContent: View {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        // Each branch gets its own path slot, so flipping the condition
        // discards the other branch's `@State` instead of aliasing onto it.
        let index: Int
        let node: ViewNode
        let isNew: Bool
        switch storage {
        case .trueContent(let content):
            index = 0
            isNew = context.isNewChild(at: 0)
            node = context.child(0) { ctx in buildNode(content, &ctx) }
        case .falseContent(let content):
            index = 1
            isNew = context.isNewChild(at: 1)
            node = context.child(1) { ctx in buildNode(content, &ctx) }
        }
        // The branch — or the slot its transition stands on it in — stands
        // for this view as long as nothing is leaving beside it; while the
        // other branch transitions out, the two share a group.
        let children = context.transitionChildren([(index, node, isNew)])
        guard children.count > 1 else { return children.first ?? node }
        return ContentNode(content: GroupContent(), children: children)
    }
}

/// `Optional` is a view when its wrapped type is — a bare `if` in a builder.
extension Optional: ViewInput where Wrapped: View {}
extension Optional: View where Wrapped: View {
    public var body: Never { bodyUnavailable() }
}

extension Optional: BuiltinView where Wrapped: View {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        switch self {
        case .some(let wrapped):
            let isNew = context.isNewChild(at: 0)
            let node = context.child(0) { ctx in buildNode(wrapped, &ctx) }
            // One slot: a view back in it takes over whatever was leaving
            // it, so there is only ever the one child — the view, or the
            // slot its transition stands on it in.
            return context.transitionChildren([(0, node, isNew)]).first ?? node
        case .none:
            return ContentNode(content: GroupContent(), children: context.transitionChildren([]))
        }
    }
}

/// A type-erased view.
public struct AnyView: View {
    /// The erased view, in one object that knows its type: builds it, lowers
    /// it into menu rows (see `MenuItems.swift`), and compares it with
    /// another erased view.
    let storage: AnyViewStorage

    /// The erased view's call site, carried through the erasure.
    ///
    /// Not this `AnyView`'s own: nothing in the framework builds one where
    /// the author wrote the view. Every `AnyView(…)` is plumbing — the one
    /// in `Popover.swift`, the one in `ContextMenu.swift`, the handful in
    /// `Form.swift` — so a `#viewID` default here would give every popover
    /// in the program the identity of one line in `Popover.swift`. The site
    /// that means something is the one the view being erased already
    /// carries, stamped by `ViewBuilder` at the expression the author wrote
    /// or by that view's own initializer.
    ///
    /// Settable like any view's, so an `AnyView` written directly in a body
    /// around a view with no site of its own still gets the builder's stamp.
    /// That stamp stops here: the erased value is already captured in the
    /// closures above and is built with whatever site it had.
    public var _viewID: ViewID

    public init<V: View>(_ view: V) {
        self.storage = AnyViewStorageOf(view)
        self._viewID = view._viewID
    }

    public var body: Never { bodyUnavailable() }
}

extension AnyView: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        storage.makeNode(&context)
    }
}

/// The view an `AnyView` erases, with what is done with it.
@MainActor
class AnyViewStorage {
    func makeNode(_ context: inout BuildContext) -> ViewNode { fatalError("AnyViewStorage is abstract") }

    func lowerMenuItems(_ lowering: inout MenuLowering) -> [MenuBar.Item] { fatalError("AnyViewStorage is abstract") }

    func isEquivalent(to other: AnyViewStorage) -> Bool { fatalError("AnyViewStorage is abstract") }
}

@MainActor
final class AnyViewStorageOf<V: View>: AnyViewStorage {
    let view: V

    init(_ view: V) {
        self.view = view
    }

    override func makeNode(_ context: inout BuildContext) -> ViewNode {
        // Slot `[0]`, like every other pass-through wrapper (`Group`,
        // `_ConditionalContent`, `Optional`, `_HostRoot`). Building the
        // erased view at the *same* path as the `AnyView` put two views'
        // records on one path: the inner one filed its state keys, reads and
        // boundary flag, the `AnyView`'s overwrote them a moment later, and
        // the next pass found an identity that could not match — so the
        // erased view was rebuilt from nothing every pass, its `@State`
        // released under it, and an ancestor holding its node could be
        // repointed at a subtree that was never its own.
        context.child(0) { ctx in buildNode(view, &ctx) }
    }

    override func lowerMenuItems(_ lowering: inout MenuLowering) -> [MenuBar.Item] {
        menuItems(of: view, &lowering)
    }

    /// The same view: of the same type, and equivalent as that type's
    /// values are.
    override func isEquivalent(to other: AnyViewStorage) -> Bool {
        guard let other = other as? AnyViewStorageOf<V> else { return false }
        return _areEquivalent(view, other.view)
    }
}

/// What `ViewHost` actually builds: the app's root, and over it whatever
/// the host is presenting — sheets, covers, popovers, a context menu. Two
/// fixed slots, so
/// the root keeps its path (`[0]`) whether or not anything is over it, and
/// a presentation coming and going only rebuilds slot `[1]`.
@View
struct _HostRoot {
    let content: AnyView
    let overlay: AnyView?
    /// Where slot `[1]` paints — read by the host after the pass.
    let capture: OverlayCapture
    /// What slot `[0]` is laid out clear of.
    let safeArea: SafeArea
    /// The sheets and covers open: while there are any, slot `[0]` takes
    /// no input.
    let presentations: PresentationPresenter

    var body: Never { bodyUnavailable() }
}

/// What the overlay slot drew this pass, kept apart from the window's list:
/// the host composites it as the topmost render node, so a menu opened over
/// a `.drawingGroup()` or a `Shader` is over it, not under it. `order` is
/// the paint position reserved for that node as the slot began — so a node
/// *inside* the overlay (a shader in a popover) composites over it.
@MainActor
final class OverlayCapture {
    var list = DisplayList()
    var order: Int?
    /// The nodes placed inside the overlay, for the host to file its
    /// images around — see `RenderBoundaries.Frame`.
    var frame: RenderBoundaries<NucleantRenderNode>.Frame?
}

/// Slot `[1]`: the open sheets and covers, over them the open popovers,
/// and over those the context menu if one is open — a popover opened from
/// a sheet's content sits above the sheet, a menu opened from a popover's
/// above the popover.
@View
struct _HostOverlay {
    let presentations: PresentationPresenter
    /// What the sheets and covers lay their content out clear of.
    let safeArea: SafeArea
    let popovers: PopoverPresenter
    let contextMenu: ContextMenuOverlay?

    var body: some View {
        ZStack(alignment: .topLeading) {
            PresentationOverlay(presenter: presentations, safeArea: safeArea)
            PopoverOverlay(presenter: popovers)
            if let contextMenu {
                contextMenu
            }
        }
    }
}

extension _HostRoot: BuiltinView {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        let content = context.child(0) { ctx in buildNode(self.content, &ctx) }
        let overlay = context.child(1) { ctx in buildNode(self.overlay, &ctx) }
        return ContentNode(
            content: HostRootContent(capture: capture, safeArea: safeArea, presentations: presentations),
            children: [content, overlay]
        )
    }
}

/// Slot `[0]` gets the window inside its safe area, and the safe area with
/// it, for `.ignoresSafeArea` to reach back out into; slot `[1]` gets the
/// whole window. By `children`, not `layoutChildren`: an empty overlay is a
/// transparent group that flattening would drop, shifting the slots. Slot
/// `[0]` paints into the window's list; slot `[1]` into the capture, for
/// the host to composite last.
///
/// While a sheet or a cover is open only slot `[1]` is hit tested: the
/// views under a presentation are out of reach of every press, hover,
/// wheel and drop, wherever on the window it lands.
struct HostRootContent: NodeContent {
    let capture: OverlayCapture
    let safeArea: SafeArea
    let presentations: PresentationPresenter

    func hitTestOrder(node: ViewNode) -> [ViewNode]? {
        guard presentations.isPresenting, node.children.count == 2 else { return nil }
        return [node.children[1]]
    }

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        guard node.children.count == 2 else {
            for child in node.children {
                child.place(in: rect, proposal: proposal, context: context, into: &list)
            }
            return
        }
        let insets = safeArea.total
        let safe = rect.insetBy(insets)
        var inside = context
        inside.safeArea = safeArea
        node.children[0].place(
            in: safe,
            proposal: ProposedSize(
                width: proposal.width.map { max(0, $0 - insets.horizontal) },
                height: proposal.height.map { max(0, $0 - insets.vertical) }
            ),
            context: inside,
            into: &list
        )
        capture.list = DisplayList()
        capture.frame = nil
        let host = ShaderHost.current
        capture.order = host?.renderNodes.nextPaintOrder()
        if let order = capture.order {
            host?.boundaries.beginFrame(primaryOrder: order)
        }
        node.children[1].place(in: rect, proposal: proposal, context: context, into: &capture.list)
        if capture.order != nil {
            capture.frame = host?.boundaries.endFrame()
        }
    }
}

extension View {
    /// The failure a primitive view's `body` raises. Spelled out once rather
    /// than repeated at every call site.
    func bodyUnavailable() -> Never {
        preconditionFailure("\(Self.self) is a primitive view — its body is never evaluated.")
    }
}
