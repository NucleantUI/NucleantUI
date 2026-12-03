//
//  RenderTextureNodesTests.swift
//  NucleantUITests
//
//  A `RenderTexture` whose tree has render nodes of its own — a `Shader`, a
//  `.shader` effect, another texture shown inside.
//
//  The nodes are drawn and composited on a window's GPU
//  (`RenderTextureTarget`), and this target has no `NucleantRenderEngine`:
//  Backdrops' lock screen is that, running. What is covered here is what
//  decides the composite — where a node lands in the texture's image, the
//  rule a window follows for its swapchain — and what a texture with such a
//  tree does while there is no window to draw it on.
//

import CVulkan
import Testing
@testable import NucleantUI

@MainActor
@Suite(.serialized)
struct RenderTextureNodes {

    private typealias Target = RenderTextureTarget<NucleantRenderNode>

    private let words: [UInt32] = [0x0723_0203, 1, 2, 3, 4]

    // MARK: Where a node composites

    /// A node with a frame inside the image is mapped to that frame, and cut
    /// to it.
    @Test
    func aNodeCompositesIntoItsFrame() throws {
        let area = try #require(Target.compositeArea(
            rect: SIMD4(50, 30, 100, 60), clip: nil, width: 200, height: 120
        ))
        #expect(area.viewport.x == 50)
        #expect(area.viewport.y == 30)
        #expect(area.viewport.width == 100)
        #expect(area.viewport.height == 60)
        #expect(area.scissor.offset.x == 50)
        #expect(area.scissor.offset.y == 30)
        #expect(area.scissor.extent.width == 100)
        #expect(area.scissor.extent.height == 60)
    }

    /// The texture's canvas has no frame: it fills the image.
    @Test
    func aNodeWithNoFrameFillsTheImage() throws {
        let area = try #require(Target.compositeArea(rect: nil, clip: nil, width: 200, height: 120))
        #expect(area.viewport.x == 0)
        #expect(area.viewport.width == 200)
        #expect(area.viewport.height == 120)
        #expect(area.scissor.extent.width == 200)
        #expect(area.scissor.extent.height == 120)
    }

    /// A node hanging past an edge keeps its whole frame as the viewport, so
    /// its image is not squeezed, and is cut where the image ends.
    @Test
    func aNodePastTheEdgeIsCutNotSqueezed() throws {
        let area = try #require(Target.compositeArea(
            rect: SIMD4(-20, 100, 100, 60), clip: nil, width: 200, height: 120
        ))
        #expect(area.viewport.x == -20)
        #expect(area.viewport.width == 100)
        #expect(area.viewport.height == 60)
        #expect(area.scissor.offset.x == 0)
        #expect(area.scissor.offset.y == 100)
        #expect(area.scissor.extent.width == 80)
        #expect(area.scissor.extent.height == 20)
    }

    /// What clips the view — a scroll view, `.clipped()` — narrows where the
    /// node may draw and leaves where its image is mapped alone.
    @Test
    func aClipNarrowsTheScissorOnly() throws {
        let area = try #require(Target.compositeArea(
            rect: SIMD4(50, 30, 100, 60), clip: SIMD4(60, 40, 30, 20), width: 200, height: 120
        ))
        #expect(area.viewport.x == 50)
        #expect(area.viewport.width == 100)
        #expect(area.scissor.offset.x == 60)
        #expect(area.scissor.offset.y == 40)
        #expect(area.scissor.extent.width == 30)
        #expect(area.scissor.extent.height == 20)
    }

    /// A node that reaches no pixel of the image is not drawn at all: off
    /// the image, clipped to nothing, or mapped wholly outside its clip.
    @Test
    func aNodeThatReachesNoPixelIsNotDrawn() {
        #expect(Target.compositeArea(rect: SIMD4(300, 0, 50, 50), clip: nil, width: 200, height: 120) == nil)
        #expect(Target.compositeArea(rect: SIMD4(0, -80, 50, 50), clip: nil, width: 200, height: 120) == nil)
        #expect(Target.compositeArea(
            rect: SIMD4(50, 30, 100, 60), clip: SIMD4(60, 40, 0, 20), width: 200, height: 120
        ) == nil)
        #expect(Target.compositeArea(
            rect: SIMD4(50, 30, 20, 20), clip: SIMD4(120, 80, 30, 20), width: 200, height: 120
        ) == nil)
    }

    // MARK: With no window

    /// With no window there is no GPU to draw a shader on. The texture keeps
    /// what its views draw themselves, and nothing crashes for the rest.
    @Test
    func aShaderInsideDrawsNothingWithNoWindow() {
        let words = self.words
        let size = Size(width: 20, height: 10)
        let tex = renderTexture(size: size) {
            ZStack {
                Color(red: 0, green: 0, blue: 1)
                Shader(SpirvFunction(spirv: words))
                    .frame(width: 10, height: 6)
            }
        }
        #expect(tex.gpuImage == nil)
        #expect(tex.hasContent == false)
        // The colour is in the list; the shader is a node's, and has none.
        let drawn = OffscreenRaster.image(of: tex.content, size: size, scale: 1)
        #expect(drawn.pixels == renderImage(size: size) { Color(red: 0, green: 0, blue: 1) }.pixels)
    }

    /// The same for an effect: with no window the view under it is drawn as
    /// it is.
    @Test
    func anEffectInsideLeavesItsViewAsItIsWithNoWindow() {
        let words = self.words
        let size = Size(width: 12, height: 12)
        let tex = renderTexture(size: size) {
            Color(red: 1, green: 0, blue: 0)
                .shader(SpirvFunction(spirv: words))
        }
        let drawn = OffscreenRaster.image(of: tex.content, size: size, scale: 1)
        #expect(drawn.pixels == renderImage(size: size) { Color(red: 1, green: 0, blue: 0) }.pixels)
    }

    /// A texture whose window has gone is as one made before any was up: it
    /// holds its content, has no image, and renders as before.
    @Test
    func aDetachedTextureKeepsItsContentAndRendersAgain() {
        let level = Level(value: 2)
        let size = Size(width: 8, height: 8)
        let tex = renderTexture(size: size) { Color(red: Float(level.value) / 10, green: 0, blue: 0) }
        let before = tex.content
        tex.detach()
        #expect(tex.content == before)
        #expect(tex.gpuImage == nil)
        #expect(tex.hasContent == false)
        #expect(tex.image() == nil)

        level.value = 9
        tex.render()
        #expect(tex.content != before)
        // No window to give it a canvas, so asking for an image is harmless.
        tex.prepareImage()
        #expect(tex.gpuImage == nil)
    }

    /// Taking the render nodes out of a texture that has none — what a
    /// shader rendered into it asks for first — changes nothing.
    @Test
    func droppingNodesWithNoWindowIsHarmless() {
        let tex = renderTexture(size: Size(width: 8, height: 8)) { Color.clear }
        let before = tex.content
        tex.dropNodes()
        #expect(tex.content == before)
    }
}

/// `renderImage` draws on the window's GPU while one is up, through a
/// `RenderTexture` made for the image. This target has no window, which is
/// the other half: it draws on a device of its own, as it always has.
@MainActor
@Suite(.serialized)
struct RenderImageWithNoWindow {

    /// No window, no texture to draw through: the caller is told so, and
    /// falls back.
    @Test
    func thereIsNoTextureToDrawThrough() {
        let image = RenderTexture.image(
            of: Color(red: 1, green: 0, blue: 0), size: Size(width: 4, height: 4), scale: 1
        )
        #expect(image == nil)
    }

    /// The image is still drawn, by Skia on the windowless device.
    @Test
    func theImageIsDrawnWithoutOne() {
        let image = renderImage(size: Size(width: 4, height: 2), scale: 2) {
            Color(red: 1, green: 0, blue: 0)
        }
        #expect(image.width == 8)
        #expect(image.height == 4)
        #expect(image.pixels.allSatisfy { $0 == 0xFFFF_0000 })
    }

    /// A shader inside is left out rather than crashed on: there is no
    /// engine to run it.
    @Test
    func aShaderInsideIsLeftOut() {
        let words: [UInt32] = [0x0723_0203, 1, 2, 3, 4]
        let size = Size(width: 8, height: 8)
        let image = renderImage(size: size) {
            ZStack {
                Color(red: 0, green: 0, blue: 1)
                Shader(SpirvFunction(spirv: words)).frame(width: 4, height: 4)
            }
        }
        #expect(image.pixels == renderImage(size: size) { Color(red: 0, green: 0, blue: 1) }.pixels)
    }

    /// An empty size gives an empty image, window or none.
    @Test
    func anEmptySizeGivesAnEmptyImage() {
        let image = renderImage(size: .zero) { Color.clear }
        #expect(image.width == 0)
        #expect(image.height == 0)
    }
}
