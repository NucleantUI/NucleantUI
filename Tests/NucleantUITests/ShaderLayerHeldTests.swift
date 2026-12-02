//
//  ShaderLayerHeldTests.swift
//  NucleantUITests
//
//  What a `.shader` layer is compared by (`DisplayList.heldByLayer(at:)`):
//  a view that only moved on the window, by whole pixels, drew what its
//  layer already holds — whether its frame moved or an `.offset` above it
//  did — and is not drawn again.
//

import Testing
import NucleantSkia
@testable import NucleantUI

@MainActor
private final class Nothing: @MainActor SkiaRenderContext {
    func onAppear(context: borrowing SkCanvas, size: SIMD2<Float>) {}
    func update(context: borrowing SkCanvas, size: SIMD2<Float>) {}
}

@MainActor
@Suite
struct ShaderLayerHeldTests {

    /// Pixels per point in these tests: a pixel is half a point.
    private let scale = 2.0

    /// A `SkiaCanvasView` as it stands in the tree: placed again, it is the
    /// same canvas; made again, another.
    private func canvas() -> SkiaCanvasContent {
        let context = Nothing()
        let reader = ViewPosition(parent: nil, key: 0).handle
        return SkiaCanvasContent(
            key: RenderNodeKey(
                slot: RenderSlot(position: reader),
                identity: ViewIdentity(type: ObjectIdentifier(Int.self), viewID: .unknown)
            ),
            reader: reader,
            onAppear: { canvas, size in context.onAppear(context: canvas, size: size) },
            update: { canvas, size in context.update(context: canvas, size: size) }
        )
    }

    /// What a view at `frame`, under an `.offset` of `offset`, draws: its
    /// canvas, and a square two points in from its corner.
    private func drawn(_ canvas: SkiaCanvasContent, frame: Rect, offset: Point = .zero) -> DisplayList {
        var context = DrawContext()
        context.transform = .translation(x: offset.x, y: offset.y)
        var list = DisplayList()
        canvas.place(node: ContentNode(content: canvas), in: frame, proposal: ProposedSize(frame.size), context: context, into: &list)
        let square = Rect(x: frame.minX + 2, y: frame.minY + 2, width: 4, height: 4)
        list.append(
            .shape(ShapeDraw(path: Path { $0.addRect(square) }, bounds: square, fill: .color(.red))),
            under: context.drawState
        )
        return list
    }

    /// The whole pixel a layer has its corner on when its view shows at
    /// `shown`, in points — as a shader slot is placed.
    private func origin(_ shown: Point) -> Point {
        Point(
            x: (shown.x * scale).rounded(.down) / scale,
            y: (shown.y * scale).rounded(.down) / scale
        )
    }

    /// What the layer of a view at `frame` under `offset` holds.
    private func held(_ canvas: SkiaCanvasContent, frame: Rect, offset: Point = .zero) -> DisplayList {
        let shown = Point(x: frame.minX + offset.x, y: frame.minY + offset.y)
        return drawn(canvas, frame: frame, offset: offset).heldByLayer(at: origin(shown))
    }

    private let size = Size(width: 16, height: 16)

    @Test func aViewWhoseOffsetMovedByWholePixelsIsHeld() {
        // A view on a plane the camera moves: where it stands on the plane
        // is any number, the camera's shift whole pixels.
        let view = canvas()
        let frame = Rect(origin: .zero, size: size)
        let stands = Point(x: 1000.3, y: 37.7)
        let first = held(view, frame: frame, offset: Point(x: stands.x - 900.5, y: stands.y))
        let second = held(view, frame: frame, offset: Point(x: stands.x - 412, y: stands.y - 12.5))
        #expect(first == second)
    }

    @Test func aViewWhoseFrameMovedByWholePixelsIsHeld() {
        // A quarter of a point — half a pixel — into its pixel, both times.
        let view = canvas()
        let first = held(view, frame: Rect(origin: Point(x: 10.25, y: 20), size: size))
        let second = held(view, frame: Rect(origin: Point(x: 41.75, y: 7.5), size: size))
        #expect(first == second)
    }

    @Test func aFrameAndAnOffsetThatShowTheSameAreHeldTheSame() {
        let view = canvas()
        let byFrame = held(view, frame: Rect(origin: Point(x: 10, y: 20), size: size))
        let byOffset = held(view, frame: Rect(origin: .zero, size: size), offset: Point(x: 10, y: 20))
        let byBoth = held(view, frame: Rect(origin: Point(x: 4, y: 20), size: size), offset: Point(x: 6, y: 0))
        #expect(byFrame == byOffset)
        #expect(byFrame == byBoth)
    }

    @Test func aViewThatMovedByPartOfAPixelIsDrawnAgain() {
        // Its pixels land elsewhere in the layer.
        let view = canvas()
        let frame = Rect(origin: .zero, size: size)
        let first = held(view, frame: frame, offset: Point(x: 10, y: 20))
        let second = held(view, frame: frame, offset: Point(x: 10.25, y: 20))
        #expect(first != second)
    }

    @Test func aViewThatDrewSomethingElseIsDrawnAgain() {
        let frame = Rect(origin: Point(x: 10, y: 20), size: size)
        #expect(held(canvas(), frame: frame) != held(canvas(), frame: frame), "a canvas made again draws again")
        let view = canvas()
        var more = drawn(view, frame: frame)
        more.append(.shape(ShapeDraw(
            path: Path { $0.addRect(frame) }, bounds: frame, fill: .color(.red)
        )))
        #expect(held(view, frame: frame) != more.heldByLayer(at: origin(frame.origin)))
    }

    @Test func aClipThatStayedWhileTheViewMovedIsDrawnAgain() {
        // A backdrop layer holds what is under the view as well, cut where
        // it was on the window: move the view and the layer shows another
        // part of it.
        let view = canvas()
        let clip = DrawState(clip: Rect(x: 0, y: 0, width: 100, height: 100))
        func under(_ frame: Rect) -> DisplayList {
            var list = DisplayList()
            list.append(.shape(ShapeDraw(
                path: Path { $0.addRect(Rect(x: 0, y: 0, width: 200, height: 200)) },
                bounds: Rect(x: 0, y: 0, width: 200, height: 200),
                fill: .color(.red)
            )), under: clip)
            list.append(contentsOf: drawn(view, frame: frame))
            return list.heldByLayer(at: origin(frame.origin))
        }
        let first = under(Rect(origin: Point(x: 10, y: 20), size: size))
        let second = under(Rect(origin: Point(x: 30, y: 20), size: size))
        #expect(first != second)
    }

    @Test func aTurnedViewKeepsItsTurn() {
        // A transform that does more than move stays a transform, about the
        // same point of the layer.
        let turn = Transform.around(Point(x: 18, y: 28), .rotation(.degrees(90)))
        let state = DrawState(transform: turn).heldByLayer(at: Point(x: 10, y: 20))
        #expect(state.dx == -10 && state.dy == -20)
        let corner = state.state.transform.apply(to: Point(x: 0, y: 0))
        // The view's corner (10, 20) turned about its center (18, 28) is
        // (26, 20): 16 points along in the layer.
        #expect(abs(corner.x - 16) < 1e-9 && abs(corner.y) < 1e-9)
    }
}
