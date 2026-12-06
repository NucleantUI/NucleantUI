//
//  TextureSecondaryButtonTests.swift
//  NucleantUITests
//
//  The secondary button over a `TextureView`: its source's when the source
//  takes it (`TextureSource.textureSecondaryDown`), and otherwise a
//  `.contextMenu`'s around the view, as around any view.
//

import Testing
@testable import NucleantUI

/// A source that notes what it is told, and takes the secondary button or
/// not as it was made to.
@MainActor
final class SecondaryButtonSource: TextureSource {
    typealias Node = NucleantRenderNode

    let log: Log
    let takes: Bool

    init(log: Log, takes: Bool) {
        self.log = log
        self.takes = takes
    }

    func textureDidChange(_ texture: ViewTexture<NucleantRenderNode>) {}
    func textureDidDisappear(_ texture: ViewTexture<NucleantRenderNode>) {}

    func textureInput(_ event: TextureInputEvent) {
        switch event {
        case .focusChanged(let focused): log(focused ? "keys" : "no keys")
        case .keyDown(_, let characters, _): log("key \(characters ?? "")")
        default: break
        }
    }

    func textureSecondaryDown(at point: Point) -> Bool {
        log("down \(Int(point.x)),\(Int(point.y))")
        return takes
    }

    func textureSecondaryUp(at point: Point) {
        log("up \(Int(point.x)),\(Int(point.y))")
    }
}

/// A source with nothing to say about the secondary button: the defaults.
@MainActor
final class PlainTextureSource: TextureSource {
    typealias Node = NucleantRenderNode
    func textureDidChange(_ texture: ViewTexture<NucleantRenderNode>) {}
    func textureDidDisappear(_ texture: ViewTexture<NucleantRenderNode>) {}
}

/// A 100×100 texture view with a menu around it, centred in the 200×200
/// host: its own origin is (50, 50) in window coordinates.
@View
struct MenuedTexture<Source: TextureSource> where Source.Node == NucleantRenderNode {
    let source: Source
    let log: Log

    var body: some View {
        TextureView(source: source)
            .contextMenu {
                Button("Inspect") { log("inspect") }
            }
            .frame(width: 100, height: 100)
    }
}

/// The same, with a button over the texture's top left quarter.
@View
struct CoveredTexture {
    let source: SecondaryButtonSource
    let log: Log

    var body: some View {
        ZStack(alignment: .topLeading) {
            TextureView(source: source)
            Button("Cover") { log("cover") }
                .frame(width: 50, height: 50)
        }
        .frame(width: 100, height: 100)
    }
}

extension HostedViews {
    @MainActor
    @Suite
    struct TextureSecondaryButtonTests {

        @Test func aSourceThatTakesTheButtonHasThePressAndTheKeys() async {
            let log = Log()
            let source = SecondaryButtonSource(log: log, takes: true)
            let harness = Harness(MenuedTexture(source: source, log: log))
            await harness.settle()

            // In the view's own space, and with the keys, as a press of the
            // primary button gives them.
            harness.host.secondaryClick(at: Point(x: 70, y: 60))
            #expect(log.take() == ["down 20,10", "keys"])
            await harness.key(0, "a")
            #expect(log.take() == ["key a"])

            // The release is the source's too, wherever it is.
            harness.host.secondaryRelease(at: Point(x: 190, y: 160))
            #expect(log.take() == ["up 140,110"])
            // And only once.
            harness.host.secondaryRelease(at: Point(x: 190, y: 160))
            #expect(log.take() == [])

            // No menu of the view's opened: nothing is where its row would be.
            await harness.settle()
            await harness.tap(ContextMenuTests.firstRow(of: Point(x: 70, y: 60)))
            #expect(!log.take().contains("inspect"))
        }

        @Test func aSourceThatLeavesTheButtonLeavesItToTheMenu() async {
            let log = Log()
            let source = SecondaryButtonSource(log: log, takes: false)
            let harness = Harness(MenuedTexture(source: source, log: log))
            await harness.settle()

            let click = Point(x: 70, y: 60)
            harness.host.secondaryClick(at: click)
            // Asked, and given neither the keys nor the release.
            #expect(log.take() == ["down 20,10"])
            harness.host.secondaryRelease(at: click)
            #expect(log.take() == [])
            await harness.settle()
            await harness.tap(ContextMenuTests.firstRow(of: click))
            #expect(log.take().contains("inspect"))
        }

        @Test func aSourceThatSaysNothingLeavesItToTheMenu() async {
            let log = Log()
            let harness = Harness(MenuedTexture(source: PlainTextureSource(), log: log))
            await harness.settle()

            let click = Point(x: 70, y: 60)
            harness.host.secondaryClick(at: click)
            harness.host.secondaryRelease(at: click)
            await harness.settle()
            await harness.tap(ContextMenuTests.firstRow(of: click))
            #expect(log.take() == ["inspect"])
        }

        @Test func aSourceUnderAnotherViewIsNotAsked() async {
            let log = Log()
            let source = SecondaryButtonSource(log: log, takes: true)
            let harness = Harness(CoveredTexture(source: source, log: log))
            await harness.settle()

            // On the button that covers it, in the middle of its 50×50
            // corner: not the texture's press.
            harness.host.secondaryClick(at: Point(x: 75, y: 75))
            #expect(log.take() == [])
            // Beside the button, it is.
            harness.host.secondaryClick(at: Point(x: 130, y: 130))
            #expect(log.take() == ["down 80,80", "keys"])
        }
    }
}
