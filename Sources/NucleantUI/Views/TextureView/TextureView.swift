//
//  TextureView.swift
//  NucleantUI
//
//  A view whose pixels come from a `TextureSource` — written into its own
//  GPU texture from outside the view tree, composited into its frame.
//

/// A view that shows what its `source` writes into it.
///
/// ```swift
/// TextureView(source: player)
///     .frame(width: 640, height: 360)
/// ```
///
/// The view gets a texture of its own, the size of its frame in pixels, and
/// tells `source` about it (`textureDidChange`) — again whenever the frame
/// or the display scale changes, `textureDidMove` when the view only moves
/// or is clipped differently, and `textureDidDisappear` when the view
/// leaves the tree. The source writes frames into the texture whenever it has
/// them; nothing in the view tree has to rebuild for a new frame to show.
///
/// Pointer and key input over the view goes to the source as well
/// (`TextureSource.textureInput`), so a source that is interactive — a web
/// page — can be driven through it. The secondary button is the source's
/// when it says so (`TextureSource.textureSecondaryDown`), for a menu of
/// its own; otherwise a `.contextMenu` around the view opens as around any
/// view.
///
/// It takes whatever space it is offered, so give it a `.frame`. `id` is the
/// "start over" handle, as for `ThorCanvas`: a different value is a new
/// texture.
@View
public struct TextureView<Source: TextureSource> {
    let nodeID: Int
    let source: Source

    public init(source: Source, _viewID: ViewID = #viewID) {
        self.nodeID = _viewID.hash
        self.source = source
        self._viewID = _viewID
    }

    public init<ID: Hashable>(id: ID, source: Source, _viewID: ViewID = #viewID) {
        self.nodeID = id.hashValue
        self.source = source
        self._viewID = _viewID
    }

    public var body: Never { bodyUnavailable() }
}

extension TextureView: BuiltinView where Source.Node == NucleantRenderNode {
    func makeNode(_ context: inout BuildContext) -> ViewNode {
        let source = self.source
        let send: @MainActor (TextureInputEvent) -> Void = { source.textureInput($0) }
        return ContentNode(content: TextureContent(
            key: RenderNodeKey(slot: context.position.renderSlot, identity: context.viewIdentity, id: nodeID),
            sourceID: ObjectIdentifier(source),
            didChange: { source.textureDidChange($0) },
            didMove: { source.textureDidMove($0) },
            didDisappear: { source.textureDidDisappear($0) },
            input: TextureInputTarget(
                owner: context.position.handle,
                send: send,
                secondaryDown: { source.textureSecondaryDown(at: $0) },
                secondaryUp: { source.textureSecondaryUp(at: $0) }
            ),
            focus: FocusTarget(
                owner: context.position.handle,
                isEnabled: context.environment.isEnabled,
                onFocusChange: { send(.focusChanged($0)) },
                onKeyDown: { send(.keyDown(keyCode: $0.keyCode, characters: $0.characters, modifiers: $0.modifiers)) },
                onKeyUp: { send(.keyUp(keyCode: $0.keyCode, characters: $0.characters, modifiers: $0.modifiers)) },
                editCommands: Set(EditCommand.allCases),
                onEditCommand: { send(.edit($0)) }
            ),
            hitTarget: HitTarget(
                isEnabled: context.environment.isEnabled,
                minimumDragDistance: 0,
                onPress: { send(.pointerDown($0)) },
                onRelease: { send(.pointerUp($0, inside: $1)) },
                onScroll: { send(.scroll(dx: $0.x, dy: $0.y)) },
                onDragChanged: { send(.pointerDragged($0.location)) }
            )
        ))
    }
}

/// Where the hover moves a `TextureView` takes are sent — found by the same
/// back-to-front walk as `hoverTarget`, and compared by path, since a
/// rebuild replaces the object. (Keys come through its `FocusTarget`.) And
/// where its source is asked about the secondary button.
@MainActor
final class TextureInputTarget {
    /// The view it belongs to, by its position.
    let owner: PositionHandle
    let send: @MainActor (TextureInputEvent) -> Void
    /// `TextureSource.textureSecondaryDown(at:)`.
    let secondaryDown: @MainActor (Point) -> Bool
    /// `TextureSource.textureSecondaryUp(at:)`.
    let secondaryUp: @MainActor (Point) -> Void

    init(
        owner: PositionHandle,
        send: @escaping @MainActor (TextureInputEvent) -> Void,
        secondaryDown: @escaping @MainActor (Point) -> Bool,
        secondaryUp: @escaping @MainActor (Point) -> Void
    ) {
        self.owner = owner
        self.send = send
        self.secondaryDown = secondaryDown
        self.secondaryUp = secondaryUp
    }
}

/// Reserves the view's texture node at `place` and hands the source its
/// callbacks. Emits no draw commands of its own — its pixels arrive through
/// the engine, not the canvas.
struct TextureContent: NodeContent {
    let key: RenderNodeKey
    let sourceID: ObjectIdentifier
    let didChange: @MainActor (ViewTexture<NucleantRenderNode>) -> Void
    let didMove: @MainActor (ViewTexture<NucleantRenderNode>) -> Void
    let didDisappear: @MainActor (ViewTexture<NucleantRenderNode>) -> Void
    let input: TextureInputTarget
    let focus: FocusTarget
    let hitTarget: HitTarget?

    var textureInput: TextureInputTarget? { input }
    var focusTarget: FocusTarget? { focus }

    func sizeThatFits(_ proposal: ProposedSize, node: ViewNode) -> Size {
        proposal.replacingUnspecifiedDimensions()
    }

    func place(node: ViewNode, in rect: Rect, proposal: ProposedSize, context: DrawContext, into list: inout DisplayList) {
        guard rect.width > 0, rect.height > 0, let host = ShaderHost.current else { return }
        let clip = context.compositeClip
        // Written at the frame's size, composited where the transform shows
        // the frame — a stack's slide moves it with the screen.
        let shown = context.compositeFrame(of: rect)
        host.textures.place(
            key: key,
            rect: rect,
            shown: shown,
            clip: clip,
            sourceID: sourceID,
            didChange: didChange,
            didMove: didMove,
            didDisappear: didDisappear
        )
        host.boundaries.noteNested(at: list.commands.count, rect: clip.map { shown.intersection($0) } ?? shown)
    }
}
