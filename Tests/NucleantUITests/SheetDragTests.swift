//
//  SheetDragTests.swift
//  NucleantUITests
//
//  `.presentationDetents`: the heights a sheet along the bottom of a narrow
//  window rests at, the one it opens at and the one its selection picks;
//  and dragging a sheet — between its detents, down to dismiss it, a
//  flick, `.interactiveDismissDisabled()`, a press that starts on a button
//  or on something that takes drags itself, a sheet in the middle of a
//  wide window, and a scroll view inside on a touch host, which keeps the
//  drags it can still scroll by. `.presentationDragIndicator`: when the
//  card has its indicator; `.presentationContentInteraction`: which goes
//  first pushing up on a scroll view, and the indicator dragging the sheet
//  whatever is under it.
//

import Observation
import Testing
@testable import NucleantUI

/// A test's sheet: whether it is up, its detents, and how its content is
/// made.
@MainActor
@Observable
final class DetentModel {
    var isShown = true
    var detents: Set<PresentationDetent> = [.medium, .large]
    var detent = PresentationDetent.medium
    var usesSelection = true
    var isDismissDisabled = false
    /// The content is a scroll view of rows, rather than a button over a
    /// filler.
    var scrolls = false
    /// How many 30-point rows the scroll view has.
    var rows = 40
    var dragIndicator = Visibility.automatic
    var contentInteraction = PresentationContentInteraction.automatic
}

/// The top of a detent sheet's content, its first row when it scrolls, and
/// the sheet's `dismiss`, which leads to the sheet.
@MainActor
final class DetentProbe {
    var frame = Rect.zero
    var firstRow = Rect.zero
    var dismiss: DismissAction?

    /// Whether the sheet's card has its drag indicator.
    var showsIndicator: Bool? {
        dismiss?.source?.interaction?.showsDragIndicator
    }
}

/// A custom detent: a tenth of the height there is.
struct TenthDetent: CustomPresentationDetent {
    static func height(in context: Context) -> Double? {
        context.maxDetentValue * 0.1
    }
}

/// A custom detent that is never active.
struct InactiveDetent: CustomPresentationDetent {
    static func height(in context: Context) -> Double? {
        nil
    }
}

/// A custom detent that reads the environment of the sheet's content.
struct PresentedDetent: CustomPresentationDetent {
    static func height(in context: Context) -> Double? {
        context.isPresented ? context.maxDetentValue * 0.2 : context.maxDetentValue * 0.9
    }
}

/// The window's content, with the sheet on it.
@View
struct DetentScreen {
    @Bindable var model: DetentModel
    let log: Log
    let probe: DetentProbe

    var body: some View {
        Color.gray
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $model.isShown, onDismiss: { log("dismissed") }) {
                DetentContent(model: model, log: log, probe: probe)
            }
    }
}

/// What the sheet holds: filling the card, a button along its top over a
/// filler, or a scroll view of rows.
@View
struct DetentContent {
    @Bindable var model: DetentModel
    let log: Log
    let probe: DetentProbe
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let content = DetentFiller(model: model, log: log, probe: probe)
            .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { probe.frame = $0 }
            .onAppear { probe.dismiss = dismiss }
            .interactiveDismissDisabled(model.isDismissDisabled)
            .presentationDragIndicator(model.dragIndicator)
            .presentationContentInteraction(model.contentInteraction)
        if model.usesSelection {
            content.presentationDetents(model.detents, selection: $model.detent)
        } else {
            content.presentationDetents(model.detents)
        }
    }
}

@View
struct DetentFiller {
    let model: DetentModel
    let log: Log
    let probe: DetentProbe

    var body: some View {
        if model.scrolls {
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(0..<model.rows, id: \.self) { row in
                        Text("Row \(row)")
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { frame in
                                if row == 0 { probe.firstRow = frame }
                            }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 0) {
                Button {
                    log("pressed")
                } label: {
                    Color.blue.frame(maxWidth: .infinity).frame(height: 40)
                }
                Color.green.frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// A sheet whose content takes drags itself.
@View
struct DragTakingSheet {
    @Bindable var model: DetentModel
    let log: Log

    var body: some View {
        Color.gray
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .sheet(isPresented: $model.isShown) {
                Color.orange
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .gesture(DragGesture().onChanged { _ in log("dragged") })
                    .presentationDetents([.medium, .large])
            }
    }
}

extension Harness {
    /// A press at `from` moved in steps to `to`, held there, and let go at
    /// rest; then whatever that set off, played out.
    func slowDrag(from: Point, to: Point) async {
        host.pointerDown(id: 0, at: from)
        let steps = 6
        for step in 1...steps {
            let t = Double(step) / Double(steps)
            host.pointerMoved(id: 0, to: Point(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t))
            await settle()
        }
        await settle(0.15)
        host.pointerUp(id: 0, at: to)
        await settlePresentation()
    }

    /// A press at `from` moved quickly to `to` and let go while moving.
    func flick(from: Point, to: Point) async {
        host.pointerDown(id: 0, at: from)
        host.pointerMoved(id: 0, to: Point(x: from.x, y: from.y + (to.y > from.y ? 12 : -12)))
        await settle(1.0 / 60)
        host.pointerMoved(id: 0, to: to)
        host.pointerUp(id: 0, at: to)
        await settlePresentation()
    }
}

extension HostedViews {
    @MainActor
    @Suite
    struct SheetDragTests {

        /// Narrow: the sheet runs along the bottom and rests at detents.
        /// Its largest is the window less the gap left above it.
        static let size = Size(width: 400, height: 600)
        static let full = 600 - SheetPlacementContent.topGap
        static let wide = Size(width: 900, height: 700)

        func close(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }

        func presented(_ model: DetentModel, log: Log = Log(), probe: DetentProbe) async -> Harness {
            let harness = Harness(DetentScreen(model: model, log: log, probe: probe), size: Self.size)
            await harness.settlePresentation()
            return harness
        }

        // MARK: Detents

        @Test func aSheetOpensAtItsSmallestDetent() async {
            let model = DetentModel()
            model.usesSelection = false
            let probe = DetentProbe()
            _ = await presented(model, probe: probe)

            #expect(close(probe.frame.height, Self.full / 2))
            #expect(close(probe.frame.maxY, 600))
        }

        @Test func withNoDetentsASheetIsAtItsLargest() async {
            let model = DetentModel()
            model.usesSelection = false
            model.detents = []
            let probe = DetentProbe()
            _ = await presented(model, probe: probe)

            #expect(close(probe.frame.height, Self.full))
        }

        @Test func eachKindOfDetentHasItsHeight() async {
            let cases: [(PresentationDetent, Double)] = [
                (.large, Self.full),
                (.fraction(0.25), Self.full * 0.25),
                (.height(200), 200),
                (.height(2000), Self.full),
                (.custom(TenthDetent.self), Self.full * 0.1),
                (.custom(PresentedDetent.self), Self.full * 0.2),
            ]
            for (detent, height) in cases {
                let model = DetentModel()
                model.usesSelection = false
                model.detents = [detent]
                let probe = DetentProbe()
                _ = await presented(model, probe: probe)
                #expect(close(probe.frame.height, height), "\(detent.kind)")
            }
        }

        @Test func anInactiveDetentIsLeftOut() async {
            let model = DetentModel()
            model.usesSelection = false
            model.detents = [.custom(InactiveDetent.self), .height(150), .large]
            let probe = DetentProbe()
            _ = await presented(model, probe: probe)

            #expect(close(probe.frame.height, 150))
        }

        @Test func theSelectionPicksTheDetentAndMovesTheSheet() async {
            let model = DetentModel()
            model.detent = .large
            let probe = DetentProbe()
            let harness = await presented(model, probe: probe)
            #expect(close(probe.frame.height, Self.full))

            model.detent = .medium
            await harness.settlePresentation()
            #expect(close(probe.frame.height, Self.full / 2))
        }

        // MARK: Dragging between detents

        @Test func draggingUpGoesToTheLargerDetent() async {
            let model = DetentModel()
            let probe = DetentProbe()
            let harness = await presented(model, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 470), to: Point(x: 200, y: 220))
            #expect(model.detent == .large, "the drag set the selection")
            #expect(close(probe.frame.height, Self.full))

            await harness.slowDrag(from: Point(x: 200, y: 300), to: Point(x: 200, y: 520))
            #expect(model.detent == .medium)
            #expect(model.isShown)
            #expect(close(probe.frame.height, Self.full / 2))
        }

        @Test func withNoSelectionTheSheetKeepsItsOwnDetent() async {
            let model = DetentModel()
            model.usesSelection = false
            let probe = DetentProbe()
            let harness = await presented(model, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 470), to: Point(x: 200, y: 220))
            #expect(close(probe.frame.height, Self.full))
        }

        @Test func aShortDragDownSpringsBack() async {
            let model = DetentModel()
            let log = Log()
            let probe = DetentProbe()
            let harness = await presented(model, log: log, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 470), to: Point(x: 200, y: 530))
            #expect(model.isShown)
            #expect(model.detent == .medium)
            #expect(close(probe.frame.height, Self.full / 2))
            #expect(log.take() == [])
        }

        // MARK: Dismissing

        @Test func draggingFarDownDismissesTheSheet() async {
            let model = DetentModel()
            let log = Log()
            let harness = await presented(model, log: log, probe: DetentProbe())

            await harness.slowDrag(from: Point(x: 200, y: 400), to: Point(x: 200, y: 600))
            #expect(model.isShown == false)
            #expect(log.take() == ["dismissed"])
        }

        @Test func aFlickDownDismissesTheSheet() async {
            let model = DetentModel()
            let log = Log()
            let harness = await presented(model, log: log, probe: DetentProbe())

            await harness.flick(from: Point(x: 200, y: 400), to: Point(x: 200, y: 480))
            #expect(model.isShown == false)
            #expect(log.take() == ["dismissed"])
        }

        @Test func aFlickDownFromTheLargestGoesToTheNextDetent() async {
            let model = DetentModel()
            model.detent = .large
            let probe = DetentProbe()
            let harness = await presented(model, probe: probe)

            await harness.flick(from: Point(x: 200, y: 200), to: Point(x: 200, y: 280))
            #expect(model.isShown)
            #expect(model.detent == .medium)
        }

        @Test func interactiveDismissDisabledKeepsADraggedSheet() async {
            let model = DetentModel()
            model.isDismissDisabled = true
            let log = Log()
            let probe = DetentProbe()
            let harness = await presented(model, log: log, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 400), to: Point(x: 200, y: 600))
            await harness.flick(from: Point(x: 200, y: 400), to: Point(x: 200, y: 480))
            #expect(model.isShown)
            #expect(close(probe.frame.height, Self.full / 2), "back where it rests")
            #expect(log.take() == [])
        }

        // MARK: What the press is on

        @Test func aDragFromAButtonDragsTheSheetWithoutPressingIt() async {
            let model = DetentModel()
            let log = Log()
            let probe = DetentProbe()
            let harness = await presented(model, log: log, probe: probe)
            let button = Point(x: 200, y: probe.frame.minY + 20)

            await harness.slowDrag(from: button, to: Point(x: 200, y: button.y + 220))
            #expect(model.isShown == false)
            #expect(log.take() == ["dismissed"], "the button was not pressed")
        }

        @Test func aTapOnAButtonInTheSheetIsATap() async {
            let model = DetentModel()
            let log = Log()
            let probe = DetentProbe()
            let harness = await presented(model, log: log, probe: probe)

            await harness.tap(Point(x: 200, y: probe.frame.minY + 20))
            #expect(log.take() == ["pressed"])
            #expect(model.isShown)
        }

        @Test func contentThatTakesDragsKeepsThem() async {
            let model = DetentModel()
            let log = Log()
            let harness = Harness(DragTakingSheet(model: model, log: log), size: Self.size)
            await harness.settlePresentation()

            await harness.slowDrag(from: Point(x: 200, y: 450), to: Point(x: 200, y: 600))
            #expect(model.isShown)
            #expect(log.take().contains("dragged"))
        }

        // MARK: In the middle of a wide window

        @Test func aSheetInTheMiddleIsDismissedByDraggingItDown() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(FixedSheetOverButton(presenting: presenting, log: log, probe: probe), size: Self.wide)
            await harness.settlePresentation()
            let card = Point(x: probe.frame.minX - 20, y: probe.frame.midY)

            await harness.slowDrag(from: card, to: Point(x: card.x, y: card.y + 20))
            #expect(presenting.isSheetShown, "a short drag springs back")
            #expect(probe.center == Point(x: 450, y: 350))

            await harness.slowDrag(from: card, to: Point(x: card.x, y: card.y + 200))
            #expect(presenting.isSheetShown == false)
            #expect(log.take() == ["dismissed"])
        }

        @Test func aCoverIsNotDragged() async {
            let presenting = Presenting()
            presenting.isCoverShown = true
            let probe = PresentedProbe()
            let harness = Harness(FixedCoverOverButton(presenting: presenting, log: Log(), probe: probe), size: Self.size)
            await harness.settlePresentation()

            await harness.slowDrag(from: Point(x: 200, y: 150), to: Point(x: 200, y: 550))
            #expect(presenting.isCoverShown)
            #expect(probe.center == Point(x: 200, y: 300))
        }

        // MARK: A scroll view inside, on a touch host

        func scrolling(_ model: DetentModel, probe: DetentProbe) async -> Harness {
            model.scrolls = true
            let harness = Harness(DetentScreen(model: model, log: Log(), probe: probe), size: Self.size)
            harness.host.scrollsOnDrag = true
            await harness.settlePresentation()
            return harness
        }

        @Test func pushingUpGrowsTheSheetBeforeItScrolls() async {
            let model = DetentModel()
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 450), to: Point(x: 200, y: 200))
            #expect(model.detent == .large)
            #expect(close(probe.firstRow.minY, SheetPlacementContent.topGap), "the rows did not scroll")
        }

        @Test func atTheLargestDetentPushingUpScrolls() async {
            let model = DetentModel()
            model.detent = .large
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 450), to: Point(x: 200, y: 250))
            #expect(model.detent == .large)
            #expect(probe.firstRow.minY < 0, "the rows scrolled up")
        }

        @Test func aScrolledViewTakesAPullDownBeforeTheSheet() async {
            let model = DetentModel()
            model.detent = .large
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)
            await harness.slowDrag(from: Point(x: 200, y: 500), to: Point(x: 200, y: 150))
            let scrolled = probe.firstRow.minY

            await harness.slowDrag(from: Point(x: 200, y: 200), to: Point(x: 200, y: 300))
            #expect(model.isShown)
            #expect(model.detent == .large)
            #expect(probe.firstRow.minY > scrolled, "the rows scrolled back down")
        }

        @Test func atItsTopAPullDownDragsTheSheet() async {
            let model = DetentModel()
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 400), to: Point(x: 200, y: 600))
            #expect(model.isShown == false)
        }

        // MARK: The drag indicator

        /// Where the card at the medium detent has its top.
        static let mediumTop = 600 - full / 2

        @Test func automaticallyTheIndicatorShowsWithMoreThanOneDetent() async {
            let twoDetents = DetentProbe()
            let first = await presented(DetentModel(), probe: twoDetents)
            withExtendedLifetime(first) {
                #expect(twoDetents.showsIndicator == true)
            }

            let model = DetentModel()
            model.usesSelection = false
            model.detents = [.medium]
            let oneDetent = DetentProbe()
            let second = await presented(model, probe: oneDetent)
            withExtendedLifetime(second) {
                #expect(oneDetent.showsIndicator == false)
            }
        }

        @Test func hiddenAndVisibleOverrideIt() async {
            let model = DetentModel()
            model.dragIndicator = .hidden
            let probe = DetentProbe()
            let harness = await presented(model, probe: probe)
            #expect(probe.showsIndicator == false, "two detents, hidden")

            model.detents = [.medium]
            model.dragIndicator = .visible
            await harness.settlePresentation()
            #expect(probe.showsIndicator == true, "one detent, visible")
        }

        @Test func aSheetInTheMiddleHasItOnlyWhenVisible() async {
            let model = DetentModel()
            let probe = DetentProbe()
            let harness = Harness(DetentScreen(model: model, log: Log(), probe: probe), size: Self.wide)
            await harness.settlePresentation()
            #expect(probe.showsIndicator == false)

            model.dragIndicator = .visible
            await harness.settlePresentation()
            #expect(probe.showsIndicator == true)
        }

        // MARK: Content interaction

        @Test func withScrollsTheContentScrollsToItsEndBeforeTheSheetGrows() async {
            let model = DetentModel()
            model.contentInteraction = .scrolls
            model.rows = 12
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)
            #expect(close(probe.firstRow.minY, Self.mediumTop))

            await harness.slowDrag(from: Point(x: 200, y: 560), to: Point(x: 200, y: 360))
            #expect(model.detent == .medium, "the sheet did not grow")
            #expect(probe.firstRow.minY < Self.mediumTop - 50, "the rows scrolled to their end")

            await harness.slowDrag(from: Point(x: 200, y: 560), to: Point(x: 200, y: 300))
            #expect(model.detent == .large, "at their end, the sheet grows")
        }

        @Test func resizesGrowsTheSheetFirst() async {
            let model = DetentModel()
            model.contentInteraction = .resizes
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)

            await harness.slowDrag(from: Point(x: 200, y: 450), to: Point(x: 200, y: 200))
            #expect(model.detent == .large)
            #expect(close(probe.firstRow.minY, SheetPlacementContent.topGap), "the rows did not scroll")
        }

        @Test func theIndicatorAlwaysDragsTheSheet() async {
            let model = DetentModel()
            model.contentInteraction = .scrolls
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)
            let indicator = Point(x: 200, y: Self.mediumTop + 8)

            await harness.slowDrag(from: indicator, to: Point(x: 200, y: indicator.y - 250))
            #expect(model.detent == .large)
            #expect(close(probe.firstRow.minY, SheetPlacementContent.topGap), "the rows did not scroll")
        }

        @Test func withNoIndicatorItsPlaceIsTheContents() async {
            let model = DetentModel()
            model.contentInteraction = .scrolls
            model.dragIndicator = .hidden
            let probe = DetentProbe()
            let harness = await scrolling(model, probe: probe)
            let top = Point(x: 200, y: Self.mediumTop + 8)

            await harness.slowDrag(from: top, to: Point(x: 200, y: top.y - 250))
            #expect(model.detent == .medium)
            #expect(probe.firstRow.minY < Self.mediumTop - 50, "the rows scrolled")
        }
    }
}
