//
//  StackLayoutTests.swift
//  NucleantUITests
//
//  How a stack shares its length, as SwiftUI's do: the least flexible child
//  first — a fixed frame, then the text that can shrink least, then what
//  stretches without end — each offered an equal share of what the ones
//  before it left. The same for the stack views and the stack `Layout`s.
//
//  And how long a stack is when its children cannot get as short as what it
//  is offered: as long as they are at their shortest, so the stack around it
//  shares its length knowing that.
//

import Testing
@testable import NucleantUI

@MainActor
@Suite
struct StackLayoutTests {

    private func commands<V: View>(_ view: V, width: Double, height: Double = 200) -> [DrawCommand] {
        OffscreenRender(environment: EnvironmentValues()).list(of: view, size: Size(width: width, height: height)).commands
    }

    private func shapes<V: View>(_ view: V, width: Double, height: Double = 200) -> [Rect] {
        commands(view, width: width, height: height).compactMap {
            if case .shape(let draw) = $0 { return draw.bounds }
            return nil
        }
    }

    /// Where each shape is in the window: its box moved to where its own
    /// space starts.
    private func placedShapes<V: View>(_ view: V, width: Double, height: Double = 200) -> [Rect] {
        commands(view, width: width, height: height).compactMap {
            guard case .shape(let draw) = $0 else { return nil }
            let start = draw.origin ?? .zero
            return Rect(
                origin: Point(x: draw.bounds.minX + start.x, y: draw.bounds.minY + start.y),
                size: draw.bounds.size
            )
        }
    }

    private func texts<V: View>(_ view: V, width: Double, height: Double = 200) -> [TextDraw] {
        commands(view, width: width, height: height).compactMap {
            if case .text(let draw) = $0 { return draw }
            return nil
        }
    }

    private func ideal(_ string: String, font: Font = .body) -> Double {
        TextMeasurer.width(of: string, font: font)
    }

    static let long = "A label long enough to need two lines here"
    static let short = "Short"

    // MARK: - Order

    @Test func aFixedFrameIsSizedBeforeAColor() {
        #expect(shapes(HStack(spacing: 0) { Color.red; Color.blue.frame(width: 50) }, width: 200).map(\.width) == [150, 50])
        #expect(shapes(HStack(spacing: 0) { Color.blue.frame(width: 50); Color.red }, width: 200).map(\.width) == [50, 150])
    }

    @Test func colorsShareEqually() {
        #expect(shapes(HStack(spacing: 0) { Color.red; Color.blue }, width: 200).map(\.width) == [100, 100])
        #expect(shapes(HStack(spacing: 0) { Color.red; Spacer(); Color.blue }, width: 300).map(\.width) == [100, 100])
    }

    @Test func aSpacerGetsWhatTheTextsLeave() {
        let frames = texts(HStack(spacing: 0) { Text("a"); Spacer(); Text("b") }, width: 300).map(\.frame)
        #expect(frames.map(\.width) == [ideal("a"), ideal("b")])
        #expect(frames.first?.minX == 0)
        #expect(frames.last?.maxX == 300)
    }

    @Test func aRowThatFitsPutsEachTextAtItsNaturalWidth() {
        let strings = ["One", "Two words", "And then a third"]
        let width = strings.map { ideal($0) }.reduce(0, +) + 1
        let draws = texts(HStack(spacing: 0) { Text(strings[0]); Text(strings[1]); Text(strings[2]) }, width: width)
        #expect(draws.map(\.string) == strings)
        #expect(draws.map(\.frame.width) == strings.map { ideal($0) })
    }

    @Test func theTextThatCanGiveMostIsSqueezed() {
        // The short text is sized first, whole; the long one wraps into what
        // is left — whichever comes first in the row.
        let width = ideal(Self.long) * 0.75 + ideal(Self.short)
        let longFirst = texts(HStack(spacing: 0) { Text(Self.long); Text(Self.short) }, width: width)
        let shortFirst = texts(HStack(spacing: 0) { Text(Self.short); Text(Self.long) }, width: width)
        for draws in [longFirst, shortFirst] {
            let long = draws.first { $0.string.hasPrefix("A label") }
            let short = draws.first { $0.string == Self.short }
            #expect(short?.frame.width == ideal(Self.short))
            #expect(long?.string.contains("\n") == true)
            // More than an equal half of the row.
            #expect((long?.frame.width ?? 0) > width / 2)
            #expect((long?.frame.width ?? .infinity) <= width - ideal(Self.short))
        }
    }

    @Test func squeezedChipsKeepTheShortLabelsWhole() {
        // The row SwiftUI renders: "Dark", then "Light" sized first, whole,
        // and "Follow the system" wrapped into what they leave. The row is
        // as narrow as keeps the two whole, an equal share each in turn —
        // where sizing in the row's own order cuts "Light".
        let font = Font.system(size: 15)
        let row = HStack(spacing: 8) {
            Text("Follow the system").font(font).padding(horizontal: 10, vertical: 8)
            Text("Light").font(font).padding(horizontal: 10, vertical: 8)
            Text("Dark").font(font).padding(horizontal: 10, vertical: 8)
        }
        let light = ideal("Light", font: font) + 20
        let dark = ideal("Dark", font: font) + 20
        let width = 2 * 8 + max(3 * dark, dark + 2 * light) + 1
        let draws = texts(row, width: width).sorted { $0.frame.minX < $1.frame.minX }
        #expect(draws.map(\.string).dropFirst() == ["Light", "Dark"])
        #expect(draws.first?.string.contains("\n") == true)
        let left = width - 2 * 8 - light - dark
        #expect((draws.first?.frame.width ?? .infinity) <= left - 20)
    }

    @Test func aVStackSizesByFlexibilityToo() {
        #expect(shapes(VStack(spacing: 0) { Color.red; Color.blue.frame(height: 30) }, width: 100, height: 100).map(\.height) == [70, 30])
        let lineHeight = TextMeasurer.lineMetrics(for: .body).lineHeight
        let draws = texts(VStack(spacing: 0) { Color.red; Text("one line") }, width: 100, height: 100)
        #expect(draws.first?.frame.height == lineHeight)
    }

    // MARK: - A stack that cannot get shorter

    /// Two fixed frames with the least a spacer can be between them: a row
    /// that is 188 long at its shortest.
    private var stiffRow: some View {
        HStack(spacing: 0) {
            Color.red.frame(width: 100)
            Spacer(minLength: 8)
            Color.blue.frame(width: 80)
        }
    }

    @Test func aRowThatCannotGetShorterIsSizedBeforeASpacer() {
        // 200 left after the green: the row needs 188 of it, and the spacer
        // gets the 12 that leaves — not half, with the row spilling.
        let frames = placedShapes(HStack(spacing: 0) { Color.green.frame(width: 100); Spacer(); stiffRow }, width: 300)
        #expect(frames.map(\.minX) == [0, 112, 220])
        #expect(frames.map(\.maxX) == [100, 212, 300])
    }

    @Test func aRowWithRoomToSpareStillSharesWithASpacer() {
        // 400 left after the green: half each, and the row's own spacer
        // takes what its frames leave of its half.
        let frames = placedShapes(HStack(spacing: 0) { Color.green.frame(width: 100); Spacer(); stiffRow }, width: 500)
        #expect(frames.map(\.minX) == [0, 300, 420])
        #expect(frames.map(\.maxX) == [100, 400, 500])
    }

    @Test func aColumnThatCannotGetShorterIsSizedBeforeASpacer() {
        let column = VStack(spacing: 0) {
            Color.red.frame(height: 100)
            Spacer(minLength: 8)
            Color.blue.frame(height: 80)
        }
        let frames = placedShapes(
            VStack(spacing: 0) { Color.green.frame(height: 100); Spacer(); column },
            width: 100, height: 300
        )
        #expect(frames.map(\.minY) == [0, 112, 220])
        #expect(frames.map(\.maxY) == [100, 212, 300])
    }

    @Test func aStackOfferedLessThanItsShortestIsItsShortest() {
        // In a frame of 100 in the middle of the window, 100 to 200: the
        // row is its 188, centred on the frame as anything wider than its
        // frame is.
        let frames = placedShapes(stiffRow.frame(width: 100), width: 300)
        #expect(frames.map(\.minX) == [56, 164])
        #expect(frames.map(\.maxX) == [156, 244])
    }

    @Test func aStepperWithAFixedLabelAfterASpacerStaysInItsRow() {
        // The label, the room after it and the buttons need more than half
        // of what the green leaves.
        let row = HStack(spacing: 0) {
            Color.green.frame(width: 100, height: 20)
            Spacer()
            Stepper(value: .constant(3), in: 1...7) {
                Color.red.frame(width: 100, height: 20)
            }
        }
        let drawn = commands(row, width: 320)
        let edges: [Double] = drawn.compactMap {
            switch $0 {
            case .shape(let draw): return draw.bounds.maxX + (draw.origin?.x ?? 0)
            case .text(let draw): return draw.frame.maxX
            default: return nil
            }
        }
        #expect(!edges.isEmpty)
        #expect((edges.max() ?? .infinity) <= 320)
    }

    // MARK: - The stack layouts

    @Test func theLayoutValueOfARowThatCannotGetShorterIsSizedBeforeASpacer() {
        let row = HStackLayout(spacing: 0) {
            Color.red.frame(width: 100)
            Spacer(minLength: 8)
            Color.blue.frame(width: 80)
        }
        let frames = placedShapes(HStackLayout(spacing: 0) { Color.green.frame(width: 100); Spacer(); row }, width: 300)
        #expect(frames.map(\.minX) == [0, 112, 220])
        #expect(frames.map(\.maxX) == [100, 212, 300])
    }

    @Test func theLayoutValueSizesAsTheStackDoes() {
        let width = ideal(Self.long) * 0.75 + ideal(Self.short)
        let view = texts(HStack(spacing: 0) { Text(Self.long); Text(Self.short) }, width: width)
        let layout = texts(HStackLayout(spacing: 0) { Text(Self.long); Text(Self.short) }, width: width)
        #expect(layout.map(\.string) == view.map(\.string))
        #expect(layout.map(\.frame) == view.map(\.frame))
        #expect(
            shapes(VStackLayout(spacing: 0) { Color.red; Color.blue.frame(height: 30) }, width: 100, height: 100).map(\.height)
                == [70, 30]
        )
    }
}
