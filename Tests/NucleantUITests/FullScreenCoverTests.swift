//
//  FullScreenCoverTests.swift
//  NucleantUITests
//
//  `.fullScreenCover(isPresented:)` and `.fullScreenCover(item:)`: the
//  content shown over the whole window while the binding says so, put away
//  only by its binding or by `dismiss` — not by Escape — with nothing under
//  it taking input meanwhile.
//

import Observation
import Testing
@testable import NucleantUI

/// A button over the whole window that logs, with a full-screen cover on
/// it.
@View
struct CoverOverButton {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Button {
            log("under")
        } label: {
            Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fullScreenCover(isPresented: $presenting.isCoverShown, onDismiss: { log("dismissed") }) {
            DismissingContent(name: "cover", log: log, probe: probe)
        }
        .environment(Workshop())
    }
}

/// A button over the whole window that logs, with a full-screen cover of
/// fixed-size content on it.
@View
struct FixedCoverOverButton {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Button {
            log("under")
        } label: {
            Color.gray.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .fullScreenCover(isPresented: $presenting.isCoverShown) {
            FixedContent(presenting: presenting, log: log, probe: probe)
        }
    }
}

/// A full-screen cover presented from an item.
@View
struct ItemCover {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Color.gray
            .frame(width: 40, height: 40)
            .fullScreenCover(item: $presenting.part, onDismiss: { log("dismissed") }) { part in
                DismissingContent(name: part.name, log: log, probe: probe)
            }
    }
}

/// A full-screen cover whose content presents a sheet.
@View
struct SheetOverCover {
    @Bindable var presenting: Presenting
    let log: Log
    let probe: PresentedProbe

    var body: some View {
        Color.gray
            .frame(width: 40, height: 40)
            .fullScreenCover(isPresented: $presenting.isCoverShown) {
                Color.green
                    .frame(width: 60, height: 60)
                    .sheet(isPresented: $presenting.isSheetShown) {
                        FixedContent(presenting: presenting, log: log, probe: probe)
                    }
            }
    }
}

extension HostedViews {
    @MainActor
    @Suite
    struct FullScreenCoverTests {

        static let size = Size(width: 400, height: 500)
        static let window = Rect(x: 0, y: 0, width: 400, height: 500)

        @Test func aCoverIsOverTheWholeWindow() async {
            let presenting = Presenting()
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(CoverOverButton(presenting: presenting, log: log, probe: probe), size: Self.size)
            #expect(log.take() == [], "nothing is presented yet")

            presenting.isCoverShown = true
            await harness.settlePresentation()

            #expect(log.take() == ["shown cover"])
            #expect(probe.frame == Self.window)
            #expect(probe.isPresented)
            #expect(probe.workshop == "Bench 4", "built in the environment of the view that presents it")
        }

        @Test func contentWithASizeOfItsOwnIsInTheMiddle() async {
            let presenting = Presenting()
            presenting.isCoverShown = true
            let probe = PresentedProbe()
            let harness = Harness(
                FixedCoverOverButton(presenting: presenting, log: Log(), probe: probe),
                size: Self.size
            )
            await harness.settlePresentation()

            #expect(probe.frame.size == Size(width: 100, height: 50))
            #expect(probe.center == Point(x: 200, y: 250))
        }

        @Test func dismissPutsTheCoverAway() async {
            let presenting = Presenting()
            presenting.isCoverShown = true
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(CoverOverButton(presenting: presenting, log: log, probe: probe), size: Self.size)
            await harness.settlePresentation()
            _ = log.take()

            await harness.tap(probe.center)
            #expect(presenting.isCoverShown == false)
            await harness.settlePresentation()
            #expect(log.take() == ["done cover", "dismissed", "gone cover"])

            // And the views under it have their input back.
            await harness.tap(Point(x: 200, y: 250))
            #expect(log.take() == ["under"])
        }

        @Test func neitherEscapeNorAPressBesideTheContentDismissesACover() async {
            let presenting = Presenting()
            presenting.isCoverShown = true
            let log = Log()
            let harness = Harness(
                FixedCoverOverButton(presenting: presenting, log: log, probe: PresentedProbe()),
                size: Self.size
            )
            await harness.settlePresentation()

            await harness.key(KeyCode.escape)
            await harness.tap(Point(x: 20, y: 20))
            #expect(presenting.isCoverShown == true)
            #expect(log.take() == [], "nor did the press reach the button under the cover")
        }

        @Test func aCoverIsPresentedFromItsItem() async {
            let presenting = Presenting()
            let probe = PresentedProbe()
            let log = Log()
            let harness = Harness(ItemCover(presenting: presenting, log: log, probe: probe), size: Self.size)

            presenting.part = InventoryPart(id: "z-1234a", name: "widget")
            await harness.settlePresentation()
            #expect(log.take() == ["shown widget"])
            #expect(probe.frame == Self.window)

            await harness.tap(probe.center)
            #expect(presenting.part == nil, "dismiss sets the item nil")
            await harness.settlePresentation()
            #expect(log.take() == ["done widget", "dismissed", "gone widget"])
        }

        @Test func aSheetOverACoverIsDismissedAndTheCoverStays() async {
            let presenting = Presenting()
            presenting.isCoverShown = true
            presenting.isSheetShown = true
            let harness = Harness(
                SheetOverCover(presenting: presenting, log: Log(), probe: PresentedProbe()),
                size: Self.size
            )
            await harness.settle()
            await harness.settle()

            await harness.key(KeyCode.escape)
            #expect(presenting.isSheetShown == false)
            #expect(presenting.isCoverShown == true)

            await harness.key(KeyCode.escape)
            #expect(presenting.isCoverShown == true, "Escape is nothing to a cover")
        }
    }
}
