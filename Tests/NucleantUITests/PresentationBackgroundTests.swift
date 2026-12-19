//
//  PresentationBackgroundTests.swift
//  NucleantUITests
//
//  `.presentationBackground(_:)`, `.presentationBackground(alignment:content:)`
//  and `.presentationCornerRadius(_:)`: what a sheet's card and a
//  full-screen cover's page are filled with, the background view filling
//  the whole presentation under the content and pressed after it, and how
//  round the card is — read from what the window drew.
//

import Observation
import Testing
@testable import NucleantUI

/// A test's presentation: which is up, and what its content gives.
@MainActor
@Observable
final class BackdropModel {
    var isSheetShown = true
    var isCoverShown = false
    var hasView = true
    var viewColor = Color.orange
    /// The background view's fixed size; nil to take what it is offered.
    var viewSize: Size?
    var alignment = Alignment.center
    var cornerRadius: Double?
}

/// Where the background view and the content were placed.
@MainActor
final class BackdropProbe {
    var background = Rect.zero
    var content = Rect.zero
}

/// A window with a sheet and a cover, presenting `content`.
@View
struct BackdropScreen<Content: View> {
    @Bindable var model: BackdropModel
    let content: Content

    var body: some View {
        Color.gray
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $model.isSheetShown) { content }
            .fullScreenCover(isPresented: $model.isCoverShown) { content }
    }
}

/// What every test presents: a 100-point button.
@View
struct BackdropButton {
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        Button {
            log("pressed")
        } label: {
            Color.blue.frame(width: 100, height: 100)
        }
        .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { probe.content = $0 }
    }
}

/// The button, nothing more.
@View
struct PlainBackdrop {
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        BackdropButton(log: log, probe: probe)
    }
}

/// The button on a style.
@View
struct StyledBackdrop {
    let style: Color
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        BackdropButton(log: log, probe: probe)
            .presentationBackground(style)
    }
}

/// The button with a style written twice: yellow inside, red outside.
@View
struct NestedStyles {
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        BackdropButton(log: log, probe: probe)
            .presentationBackground(Color.yellow)
            .presentationBackground(Color.red)
    }
}

/// The button on a view, while the model says so.
@View
struct ViewBackdrop {
    let model: BackdropModel
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        if model.hasView {
            BackdropButton(log: log, probe: probe)
                .presentationBackground(alignment: model.alignment) {
                    BackdropView(model: model, log: log, probe: probe)
                }
        } else {
            BackdropButton(log: log, probe: probe)
        }
    }
}

/// The background view: a color that can be tapped.
@View
struct BackdropView {
    let model: BackdropModel
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        model.viewColor
            .frame(width: model.viewSize?.width, height: model.viewSize?.height)
            .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { probe.background = $0 }
            .onTapGesture { log("background") }
    }
}

/// The button with the model's corner radius.
@View
struct RoundedBackdrop {
    let model: BackdropModel
    let log: Log
    let probe: BackdropProbe

    var body: some View {
        BackdropButton(log: log, probe: probe)
            .presentationCornerRadius(model.cornerRadius)
    }
}

extension HostedViews {
    @MainActor
    @Suite
    struct PresentationBackgroundTests {

        /// Narrow: the sheet runs along the bottom at its largest, its
        /// shape going on under the window's bottom edge by its radius.
        static let size = Size(width: 400, height: 600)
        static let window = Rect(x: 0, y: 0, width: 400, height: 600)
        static let cardShape = Rect(x: 0, y: 24, width: 400, height: 576 + SheetCardContent.cornerRadius)

        /// Every shape the window drew, in the order drawn: where it is,
        /// its fill and its path.
        func shapes(_ harness: Harness) -> [(bounds: Rect, fill: _ResolvedPaint?, path: Path)] {
            guard let list = harness.host.windowContent else { return [] }
            return list.commands.compactMap { command in
                guard case .shape(let draw) = command else { return nil }
                let origin = draw.origin ?? .zero
                return (draw.bounds.offsetBy(dx: origin.x, dy: origin.y), draw.fill, draw.path)
            }
        }

        func paint(_ color: Color) -> _ResolvedPaint {
            color.paint(in: EnvironmentValues())
        }

        func presented<Content: View>(_ model: BackdropModel, _ content: Content, size: Size = size) async -> Harness {
            let harness = Harness(BackdropScreen(model: model, content: content), size: size)
            await harness.settlePresentation()
            return harness
        }

        // MARK: A style

        @Test func withoutOneTheCardHasTheSystemsBackground() async {
            let harness = await presented(BackdropModel(), PlainBackdrop(log: Log(), probe: BackdropProbe()))
            let card = shapes(harness).filter { $0.bounds == Self.cardShape }
            #expect(card.map(\.fill) == [BackgroundStyle.secondaryBackground.paint(in: harness.host.environment)])
        }

        @Test func aStyleFillsTheCardInPlaceOfTheSystems() async {
            let harness = await presented(BackdropModel(), StyledBackdrop(style: .yellow, log: Log(), probe: BackdropProbe()))
            let card = shapes(harness).filter { $0.bounds == Self.cardShape }
            #expect(card.map(\.fill) == [paint(.yellow)])
        }

        @Test func theOutermostStyleWins() async {
            let harness = await presented(BackdropModel(), NestedStyles(log: Log(), probe: BackdropProbe()))
            let card = shapes(harness).filter { $0.bounds == Self.cardShape }
            #expect(card.map(\.fill) == [paint(.red)])
        }

        // MARK: A view

        @Test func aViewFillsTheWholeCardUnderTheContent() async {
            let model = BackdropModel()
            let probe = BackdropProbe()
            let harness = await presented(model, ViewBackdrop(model: model, log: Log(), probe: probe))

            #expect(probe.background == Self.cardShape)
            let drawn = shapes(harness)
            #expect(drawn.filter { $0.bounds == Self.cardShape }.map(\.fill) == [paint(.orange)], "no system background under it")
            let background = drawn.firstIndex { $0.fill == paint(.orange) }
            let content = drawn.firstIndex { $0.bounds == probe.content }
            #expect(background != nil && content != nil && background! < content!, "drawn under the content")
        }

        @Test func aViewIsPlacedByItsAlignment() async {
            let model = BackdropModel()
            model.viewSize = Size(width: 100, height: 50)
            model.alignment = .top
            let probe = BackdropProbe()
            _ = await presented(model, ViewBackdrop(model: model, log: Log(), probe: probe))

            #expect(probe.background == Rect(x: 150, y: 24, width: 100, height: 50))
        }

        @Test func theContentIsPressedBeforeTheBackground() async {
            let model = BackdropModel()
            let log = Log()
            let probe = BackdropProbe()
            let harness = await presented(model, ViewBackdrop(model: model, log: log, probe: probe))

            await harness.tap(Point(x: probe.content.midX, y: probe.content.midY))
            #expect(log.take() == ["pressed"])
            await harness.tap(Point(x: 50, y: 500))
            #expect(log.take() == ["background"])
            #expect(model.isSheetShown, "a press on the card is not a press outside it")
        }

        @Test func aChangedViewIsDrawnAndARemovedOneGoes() async {
            let model = BackdropModel()
            let harness = await presented(model, ViewBackdrop(model: model, log: Log(), probe: BackdropProbe()))

            model.viewColor = .green
            await harness.settlePresentation()
            #expect(shapes(harness).filter { $0.bounds == Self.cardShape }.map(\.fill) == [paint(.green)])

            model.hasView = false
            await harness.settlePresentation()
            #expect(
                shapes(harness).filter { $0.bounds == Self.cardShape }.map(\.fill)
                    == [BackgroundStyle.secondaryBackground.paint(in: harness.host.environment)]
            )
        }

        // MARK: A cover

        @Test func aCoverTakesAStyleInPlaceOfItsPage() async {
            let model = BackdropModel()
            let baseline = await presented(model, PlainBackdrop(log: Log(), probe: BackdropProbe()))
            model.isSheetShown = false
            model.isCoverShown = true
            await baseline.settlePresentation()
            let page = BackgroundStyle().paint(in: baseline.host.environment)
            #expect(shapes(baseline).contains { $0.bounds == Self.window && $0.fill == page })

            let styled = BackdropModel()
            styled.isSheetShown = false
            styled.isCoverShown = true
            let harness = await presented(styled, StyledBackdrop(style: .clear, log: Log(), probe: BackdropProbe()))
            let window = shapes(harness).filter { $0.bounds == Self.window }
            #expect(window.contains { $0.fill == paint(.clear) })
            #expect(!window.contains { $0.fill == page })
        }

        @Test func aCoversViewFillsTheWholeWindowAroundTheSafeArea() async {
            let model = BackdropModel()
            model.isSheetShown = false
            model.isCoverShown = true
            let probe = BackdropProbe()
            let harness = Harness(BackdropScreen(model: model, content: ViewBackdrop(model: model, log: Log(), probe: probe)), size: Self.size)
            harness.host.setSafeAreaInsets(EdgeInsets(top: 50, bottom: 30))
            await harness.settlePresentation()

            #expect(probe.background == Self.window)
            #expect(probe.content == Rect(x: 150, y: 260, width: 100, height: 100), "the content stays inside the safe area")
        }

        // MARK: Corner radius

        @Test func theCornerRadiusRoundsTheCardAlongTheBottom() async {
            let model = BackdropModel()
            model.cornerRadius = 30
            let harness = await presented(model, RoundedBackdrop(model: model, log: Log(), probe: BackdropProbe()))
            let rounded = Rect(x: 0, y: 24, width: 400, height: 576 + 30)
            #expect(shapes(harness).contains { $0.path == Path(roundedRect: rounded, cornerRadius: 30) })

            model.cornerRadius = nil
            await harness.settlePresentation()
            #expect(shapes(harness).contains {
                $0.path == Path(roundedRect: Self.cardShape, cornerRadius: SheetCardContent.cornerRadius)
            })
        }

        @Test func aCardInTheMiddleTakesItToo() async {
            let model = BackdropModel()
            model.cornerRadius = 30
            let harness = await presented(
                model,
                RoundedBackdrop(model: model, log: Log(), probe: BackdropProbe()),
                size: Size(width: 900, height: 700)
            )
            let card = Rect(x: 400, y: 300, width: 100, height: 100)
            #expect(shapes(harness).contains { $0.path == Path(roundedRect: card, cornerRadius: 30) })
        }
    }
}
