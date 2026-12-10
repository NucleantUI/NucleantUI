//
//  SheetTests.swift
//  NucleantUITests
//
//  `.sheet(isPresented:)` and `.sheet(item:)`: the content shown on a card
//  over the window while the binding says so — along the bottom of a narrow
//  window, in the middle of a wide one — put away by its binding, by
//  `dismiss`, by a press outside it and by Escape, unless
//  `.interactiveDismissDisabled()`; the views under it taking no input
//  meanwhile; and the content built in the environment of the view that
//  presented it.
//

import Observation
import Testing
@testable import NucleantUI

/// What a test presents, changed by the tests and by the presentations'
/// bindings.
@MainActor
@Observable
final class Presenting {
    var isSheetShown = false
    var isInnerShown = false
    var isCoverShown = false
    var part: InventoryPart?
    var isDismissDisabled = false
    /// Whether the view that presents is in the tree at all.
    var hasPresenter = true
}

/// What a sheet is presented from, in the item tests.
struct InventoryPart: Identifiable, Equatable {
    let id: String
    let name: String
}

/// Set in the environment above a presenting view, for what it presents to
/// find.
@MainActor
@Observable
final class Workshop {
    let name = "Bench 4"
}

/// Where a presented view was placed, and what it found in its environment.
@MainActor
final class PresentedProbe {
    var frame = Rect.zero
    var isPresented = false
    var workshop: String?

    var center: Point { Point(x: frame.midX, y: frame.midY) }
}

extension Harness {
    /// A presentation changed: run the frame its modifier is built in, the
    /// one that starts it moving and the one after, on time — a move's
    /// clock starts from that one — let it play out, and run the frame
    /// after: what was presented is in place, what was dismissed is gone.
    func settlePresentation() async {
        await settle()
        await settle()
        await settle(1.0 / 60)
        await settle(0.7)
        await settle()
    }
}

/// A presented view: a button, filling what it is given, that calls
/// `dismiss`. It logs when it appears and when it goes.
@View
struct DismissingContent {
    let name: String
    let log: Log
    let probe: PresentedProbe

    @Environment(\.dismiss) private var dismiss
    @Environment(\.isPresented) private var isPresented
    @Environment(Workshop.self) private var workshop: Workshop?

    var body: some View {
        Button {
            log("done \(name)")
            dismiss()
        } label: {
            Color.blue.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { probe.frame = $0 }
        .onAppear {
            probe.isPresented = isPresented
            probe.workshop = workshop?.name
            log("shown \(name)")
        }
        .onDisappear { log("gone \(name)") }
    }
}

/// A presented view with a size of its own: a 100 × 50 button in 40 points
/// of padding. It does not dismiss itself.
@View
struct FixedContent {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Button {
            log("pressed")
        } label: {
            Color.blue.frame(width: 100, height: 50)
        }
        .onGeometryChange(for: Rect.self) { $0.frame(in: .global) } action: { probe.frame = $0 }
        .padding(40)
        .interactiveDismissDisabled(presenting.isDismissDisabled)
    }
}

/// A button over the whole window that logs, with a sheet on it.
@View
struct SheetOverButton {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Button {
            log("under")
        } label: {
            Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $presenting.isSheetShown, onDismiss: { log("dismissed") }) {
            DismissingContent(name: "sheet", log: log, probe: probe)
        }
        .environment(Workshop())
    }
}

/// A button over the whole window that logs, with a sheet of fixed-size
/// content on it.
@View
struct FixedSheetOverButton {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Button {
            log("under")
        } label: {
            Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .sheet(isPresented: $presenting.isSheetShown, onDismiss: { log("dismissed") }) {
            FixedContent(presenting: presenting, log: log, probe: probe)
        }
    }
}

/// A square that takes the keys and keeps Escape, with a sheet on it.
@View
struct SheetOverKeeper {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Color.orange
            .frame(width: 40, height: 40)
            .focusable()
            .onKeyPress(.escape) {
                log("kept")
                return .handled
            }
            .sheet(isPresented: $presenting.isSheetShown) {
                FixedContent(presenting: presenting, log: log, probe: probe)
            }
    }
}

/// A sheet presented from an item.
@View
struct ItemSheet {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Color.gray
            .frame(width: 40, height: 40)
            .sheet(item: $presenting.part, onDismiss: { log("dismissed") }) { part in
                DismissingContent(name: part.name, log: log, probe: probe)
            }
    }
}

/// A sheet whose content presents a sheet of its own.
@View
struct NestedSheets {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Color.gray
            .frame(width: 40, height: 40)
            .sheet(isPresented: $presenting.isSheetShown) {
                Color.green
                    .frame(width: 60, height: 60)
                    .sheet(isPresented: $presenting.isInnerShown) {
                        FixedContent(presenting: presenting, log: log, probe: probe)
                    }
            }
    }
}

/// A view with a sheet on it that is only sometimes in the tree.
@View
struct LeavingPresenter {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        if presenting.hasPresenter {
            Color.gray
                .frame(width: 40, height: 40)
                .sheet(isPresented: $presenting.isSheetShown) {
                    DismissingContent(name: "sheet", log: log, probe: probe)
                }
        }
    }
}

extension HostedViews {
    @MainActor
    @Suite
    struct SheetTests {

        /// Narrower than a sheet's compact width: the card is along the
        /// bottom.
        static let narrow = Size(width: 400, height: 500)
        /// Wide enough for the card to be in the middle.
        static let wide = Size(width: 900, height: 700)

        // MARK: Where it goes

        @Test func aSheetIsAlongTheBottomOfANarrowWindow() async {
            let presenting = Presenting()
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(SheetOverButton(presenting: presenting, log: log, probe: probe), size: Self.narrow)
            #expect(log.take() == [], "nothing is presented yet")

            presenting.isSheetShown = true
            await harness.settlePresentation()

            #expect(log.take() == ["shown sheet"])
            let top = SheetPlacementContent.topGap
            #expect(probe.frame == Rect(x: 0, y: top, width: 400, height: 500 - top))
        }

        @Test func aSheetInAWideWindowIsAFormInTheMiddle() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let harness = Harness(SheetOverButton(presenting: presenting, log: Log(), probe: probe), size: Self.wide)
            await harness.settlePresentation()

            // Content that takes what it is offered gets the form's size.
            let form = SheetPlacementContent.formSize
            #expect(probe.frame.size == form)
            #expect(probe.center == Point(x: 450, y: 350))
        }

        @Test func aSheetFitsContentWithASizeOfItsOwn() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let harness = Harness(FixedSheetOverButton(presenting: presenting, log: Log(), probe: probe), size: Self.wide)
            await harness.settlePresentation()

            #expect(probe.frame.size == Size(width: 100, height: 50))
            #expect(probe.center == Point(x: 450, y: 350))
        }

        // MARK: The environment

        @Test func theContentIsBuiltInTheEnvironmentOfTheViewThatPresentsIt() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let harness = Harness(SheetOverButton(presenting: presenting, log: Log(), probe: probe), size: Self.narrow)
            await harness.settle()

            #expect(probe.isPresented, "isPresented is true in what is presented")
            #expect(probe.workshop == "Bench 4", "the object set above the presenting view is there")
        }

        // MARK: Dismissing

        @Test func dismissPutsTheSheetAway() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(SheetOverButton(presenting: presenting, log: log, probe: probe), size: Self.narrow)
            await harness.settlePresentation()
            _ = log.take()

            await harness.tap(probe.center)
            #expect(presenting.isSheetShown == false)
            await harness.settlePresentation()
            #expect(log.take() == ["done sheet", "dismissed", "gone sheet"])
        }

        @Test func settingTheBindingFalsePutsTheSheetAway() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(SheetOverButton(presenting: presenting, log: log, probe: probe), size: Self.narrow)
            await harness.settlePresentation()
            _ = log.take()

            presenting.isSheetShown = false
            await harness.settlePresentation()
            #expect(log.take() == ["dismissed", "gone sheet"])

            // And the views under it have their input back.
            await harness.tap(Point(x: 200, y: 250))
            #expect(log.take() == ["under"])
        }

        @Test func aPressOutsideDismissesTheSheet() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let log = Log()
            let harness = Harness(
                FixedSheetOverButton(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.wide
            )
            await harness.settlePresentation()

            await harness.tap(Point(x: 20, y: 20))
            #expect(presenting.isSheetShown == false)
            #expect(log.take() == ["dismissed"], "and the press went no further")
        }

        @Test func aPressOnTheCardStaysOnTheCard() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(FixedSheetOverButton(presenting: presenting, log: log, probe: probe), size: Self.wide)
            await harness.settlePresentation()

            // In the padding around the button: on the card, on no control.
            await harness.tap(Point(x: probe.frame.minX - 20, y: probe.frame.midY))
            #expect(presenting.isSheetShown == true)
            #expect(log.take() == [])

            await harness.tap(probe.center)
            #expect(log.take() == ["pressed"], "the content's own controls are pressed as ever")
        }

        @Test func escapeDismissesTheSheet() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let log = Log()
            let harness = Harness(
                FixedSheetOverButton(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.wide
            )
            await harness.settle()

            await harness.key(KeyCode.escape)
            #expect(presenting.isSheetShown == false)
            #expect(log.take() == ["dismissed"])
        }

        @Test func interactiveDismissDisabledLeavesOnlyTheContentToDismiss() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            presenting.isDismissDisabled = true
            let log = Log()
            let harness = Harness(
                FixedSheetOverButton(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.wide
            )
            await harness.settlePresentation()

            await harness.key(KeyCode.escape)
            await harness.tap(Point(x: 20, y: 20))
            #expect(presenting.isSheetShown == true)
            #expect(log.take() == [], "nor did the press reach the button under the sheet")

            // Allowed again, without the sheet having gone in between.
            presenting.isDismissDisabled = false
            await harness.settle()
            await harness.settle()
            await harness.key(KeyCode.escape)
            #expect(presenting.isSheetShown == false)
        }

        // MARK: What is under it

        @Test func theViewsUnderASheetTakeNoPress() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            presenting.isDismissDisabled = true
            let log = Log()
            let harness = Harness(
                FixedSheetOverButton(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.wide
            )
            await harness.settlePresentation()

            #expect(harness.host.takesPress(at: Point(x: 20, y: 20)), "the scrim takes it")
            await harness.tap(Point(x: 20, y: 20))
            await harness.tap(Point(x: 880, y: 680))
            #expect(log.take() == [])
        }

        @Test func tabDoesNotReachTheViewsUnderASheet() async {
            let presenting = Presenting()
            let log = Log()
            let harness = Harness(
                SheetOverKeeper(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.wide
            )

            // With nothing presented Tab gives the square the keys.
            await harness.key(KeyCode.tab)
            await harness.key(KeyCode.escape)
            #expect(log.take() == ["kept"])

            // A sheet takes them from it, and Tab does not give them back.
            presenting.isSheetShown = true
            presenting.isDismissDisabled = true
            await harness.settle()
            await harness.settle()
            await harness.key(KeyCode.tab)
            await harness.key(KeyCode.escape)
            #expect(log.take() == [])
        }

        @Test func aSheetTakesTheKeysFromTheViewUnderIt() async {
            let presenting = Presenting()
            let log = Log()
            let harness = Harness(
                SheetOverKeeper(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.wide
            )
            await harness.key(KeyCode.tab)

            presenting.isSheetShown = true
            await harness.settle()
            await harness.settle()
            await harness.key(KeyCode.escape)
            #expect(log.take() == [], "the square no longer has the keys to keep Escape with")
            #expect(presenting.isSheetShown == false, "so Escape dismissed the sheet")
        }

        // MARK: From an item

        @Test func aSheetIsPresentedFromItsItem() async {
            let presenting = Presenting()
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(ItemSheet(presenting: presenting, log: log, probe: probe), size: Self.narrow)

            presenting.part = InventoryPart(id: "z-1234a", name: "widget")
            await harness.settlePresentation()
            #expect(log.take() == ["shown widget"])

            await harness.tap(probe.center)
            #expect(presenting.part == nil, "dismiss sets the item nil")
            await harness.settlePresentation()
            #expect(log.take() == ["done widget", "dismissed", "gone widget"])
        }

        @Test func anotherItemIsAnotherSheet() async {
            let presenting = Presenting()
            let log = Log()
            let harness = Harness(
                ItemSheet(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.narrow
            )
            presenting.part = InventoryPart(id: "z-1234a", name: "widget")
            await harness.settlePresentation()
            _ = log.take()

            presenting.part = InventoryPart(id: "q-77", name: "sprocket")
            await harness.settlePresentation()
            let entries = log.take()
            #expect(entries.contains("shown sprocket"))
            #expect(entries.contains("gone widget"))
            #expect(entries.contains("dismissed"), "the widget's sheet was dismissed for the sprocket's")
        }

        // MARK: More than one

        @Test func escapeDismissesTheSheetOnTopFirst() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            presenting.isInnerShown = true
            let harness = Harness(
                NestedSheets(presenting: presenting, log: Log(), probe: PresentedProbe()),
                size: Self.wide
            )
            await harness.settle()
            await harness.settle()

            await harness.key(KeyCode.escape)
            #expect(presenting.isInnerShown == false)
            #expect(presenting.isSheetShown == true)

            await harness.key(KeyCode.escape)
            #expect(presenting.isSheetShown == false)
        }

        // MARK: The presenting view leaving

        @Test func aViewThatLeavesTakesItsSheetWithIt() async {
            let presenting = Presenting()
            presenting.isSheetShown = true
            let log = Log()
            let harness = Harness(
                LeavingPresenter(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.narrow
            )
            await harness.settlePresentation()
            #expect(log.take() == ["shown sheet"])

            presenting.hasPresenter = false
            await harness.settlePresentation()
            #expect(log.take() == ["gone sheet"])
        }
    }
}
